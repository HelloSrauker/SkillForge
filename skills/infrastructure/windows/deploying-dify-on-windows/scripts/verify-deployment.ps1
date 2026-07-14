[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$DockerExe,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ComposeRoot,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$DockerRoot,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$DifyRoot,

    [string]$ComposeFile,

    [uri]$InstallUri = 'http://localhost/install',

    [uri]$SetupUri = 'http://localhost/console/api/setup'
)

$ErrorActionPreference = 'Continue'
$errors = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]
$containers = New-Object System.Collections.Generic.List[object]

function Get-NormalizedPath {
    param([string]$Path)
    return [IO.Path]::GetFullPath($Path).TrimEnd('\')
}

function Test-PathWithin {
    param([string]$Path, [string]$Root)
    $pathFull = Get-NormalizedPath $Path
    $rootFull = Get-NormalizedPath $Root
    return $pathFull.Equals($rootFull, [StringComparison]::OrdinalIgnoreCase) -or
        $pathFull.StartsWith($rootFull + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Invoke-HttpCheck {
    param([uri]$Uri)
    try {
        $response = Invoke-WebRequest -Uri $Uri -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        if ($response.StatusCode -ne 200) {
            $errors.Add("HTTP $Uri returned $($response.StatusCode); expected 200.")
        }
        return [ordered]@{ Uri = $Uri.AbsoluteUri; StatusCode = $response.StatusCode }
    }
    catch {
        $errors.Add("HTTP check failed for ${Uri}: $($_.Exception.Message)")
        return [ordered]@{ Uri = $Uri.AbsoluteUri; Error = $_.Exception.Message }
    }
}

try {
    $dockerFull = Get-NormalizedPath $DockerExe
    $composeFull = Get-NormalizedPath $ComposeRoot
    $dockerRootFull = Get-NormalizedPath $DockerRoot
    $difyRootFull = Get-NormalizedPath $DifyRoot
}
catch {
    throw "Path resolution failed: $($_.Exception.Message)"
}

if (-not (Test-Path -LiteralPath $dockerFull -PathType Leaf)) { throw "docker.exe does not exist: $dockerFull" }
if (-not (Test-Path -LiteralPath $composeFull -PathType Container)) { throw "Compose directory does not exist: $composeFull" }
if (-not $ComposeFile) { $ComposeFile = Join-Path $composeFull 'docker-compose.yaml' }
$composeFileFull = Get-NormalizedPath $ComposeFile
if (-not (Test-Path -LiteralPath $composeFileFull -PathType Leaf)) { throw "Compose file does not exist: $composeFileFull" }

if (-not (Test-PathWithin -Path $dockerFull -Root $dockerRootFull)) {
    $errors.Add("Docker CLI is outside DockerRoot: $dockerFull")
}

& $dockerFull version --format '{{.Server.Version}}' *> $null
if ($LASTEXITCODE -ne 0) { $errors.Add('Docker Server is unavailable.') }
& $dockerFull compose --project-directory $composeFull -f $composeFileFull config --quiet *> $null
if ($LASTEXITCODE -ne 0) { $errors.Add('docker compose config --quiet failed.') }

$ids = @(& $dockerFull compose --project-directory $composeFull -f $composeFileFull ps -aq 2>$null |
    Where-Object { $_ -and $_.Trim() })
if ($ids.Count -eq 0) { $errors.Add('The Compose project has no containers.') }

foreach ($id in $ids) {
    try {
        $inspect = @((& $dockerFull inspect $id 2>$null | Out-String | ConvertFrom-Json -ErrorAction Stop))[0]
        if (-not $inspect) { throw 'docker inspect returned no data.' }
        $service = $inspect.Config.Labels.'com.docker.compose.service'
        if (-not $service) { $service = $inspect.Name.TrimStart('/') }
        $status = $inspect.State.Status
        $health = $null
        if ($inspect.State.Health) { $health = $inspect.State.Health.Status }
        $restartCount = [int]$inspect.RestartCount
        $exitCode = [int]$inspect.State.ExitCode

        if ($restartCount -ne 0) { $errors.Add("Container $service has restart count $restartCount.") }
        if ($status -eq 'running') {
            if ($health -and $health -ne 'healthy') { $errors.Add("Container $service health is $health.") }
        }
        elseif ($status -eq 'exited' -and $exitCode -eq 0 -and $service -match '^init(_|-)') {
            # One-shot initialization services may exit successfully.
        }
        else {
            $errors.Add("Container $service has invalid state: status=$status exitCode=$exitCode.")
        }

        foreach ($mount in @($inspect.Mounts)) {
            if ($mount.Type -eq 'bind' -and $mount.Source -match '^[A-Za-z]:\\') {
                if (-not (Test-PathWithin -Path $mount.Source -Root $difyRootFull)) {
                    $errors.Add("Container $service has a bind mount outside DifyRoot: $($mount.Source)")
                }
            }
        }

        $containers.Add([ordered]@{
            Service = $service
            Status = $status
            Health = $health
            ExitCode = $exitCode
            RestartCount = $restartCount
        })
    }
    catch {
        $errors.Add("Container $id inspection failed: $($_.Exception.Message)")
    }
}

$targetVhdx = @()
if (Test-Path -LiteralPath $dockerRootFull) {
    $targetVhdx = @(Get-ChildItem -LiteralPath $dockerRootFull -Recurse -Filter *.vhdx -File -ErrorAction SilentlyContinue |
        Select-Object FullName,Length,LastWriteTime)
}
if ($targetVhdx.Count -eq 0) { $errors.Add('No Docker WSL VHDX was found under DockerRoot.') }

$systemRoots = @(
    (Join-Path $env:LOCALAPPDATA 'Docker'),
    (Join-Path $env:LOCALAPPDATA 'DockerDesktop'),
    (Join-Path $env:ProgramData 'Docker'),
    (Join-Path $env:ProgramData 'DockerDesktop'),
    (Join-Path $env:ProgramFiles 'Docker')
)
$systemVhdx = New-Object System.Collections.Generic.List[string]
foreach ($root in $systemRoots | Sort-Object -Unique) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    Get-ChildItem -LiteralPath $root -Recurse -Filter *.vhdx -File -ErrorAction SilentlyContinue |
        ForEach-Object {
            if (-not (Test-PathWithin -Path $_.FullName -Root $dockerRootFull)) {
                $systemVhdx.Add($_.FullName)
            }
        }
}
if ($systemVhdx.Count -gt 0) {
    $errors.Add("Docker VHDX found in a common system-drive location: $($systemVhdx -join '; ')")
}

$httpChecks = @(
    (Invoke-HttpCheck $InstallUri),
    (Invoke-HttpCheck $SetupUri)
)

$logText = (& $dockerFull compose --project-directory $composeFull -f $composeFileFull logs --no-color --tail 200 2>$null | Out-String)
$logMatches = @($logText -split "`r?`n" | Where-Object { $_ -match 'FATAL|PANIC|Traceback|ValidationError' })
if ($logMatches.Count -gt 0) {
    $warnings.Add("Recent logs contain $($logMatches.Count) high-risk keyword lines; inspect whether they persist.")
}

$summary = [ordered]@{
    Timestamp = (Get-Date).ToString('s')
    Passed = ($errors.Count -eq 0)
    Errors = @($errors | ForEach-Object { $_ })
    Warnings = @($warnings | ForEach-Object { $_ })
    DockerExe = $dockerFull
    ComposeRoot = $composeFull
    DockerRoot = $dockerRootFull
    DifyRoot = $difyRootFull
    Containers = @($containers | ForEach-Object { $_ })
    TargetVhdx = @($targetVhdx)
    SystemLocationVhdx = @($systemVhdx | ForEach-Object { $_ })
    Http = $httpChecks
}

$summary | ConvertTo-Json -Depth 10
if ($errors.Count -gt 0) { exit 1 }
