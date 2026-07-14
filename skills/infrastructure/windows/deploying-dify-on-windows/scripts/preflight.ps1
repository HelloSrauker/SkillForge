[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$DifyRoot,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$DockerRoot,

    [ValidateRange(1, 1024)]
    [int]$MinimumSystemDriveFreeGB = 15,

    [ValidateRange(1, 4096)]
    [int]$MinimumTargetDriveFreeGB = 20,

    [int[]]$Ports = @(80, 443, 5003)
)

$ErrorActionPreference = 'Continue'

function Get-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-FeatureState {
    param([string]$Name)
    try {
        return [ordered]@{
            State = (Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop).State.ToString()
            Error = $null
        }
    }
    catch {
        return [ordered]@{
            State = 'Unknown'
            Error = $_.Exception.Message
        }
    }
}

function Get-DriveSummary {
    param([string]$Path)
    try {
        $fullPath = [IO.Path]::GetFullPath($Path)
        $root = [IO.Path]::GetPathRoot($fullPath)
        if ([string]::IsNullOrWhiteSpace($root)) { throw "Cannot resolve drive root: $Path" }
        $name = $root.TrimEnd('\').TrimEnd(':')
        $drive = Get-PSDrive -Name $name -PSProvider FileSystem -ErrorAction Stop
        return [ordered]@{
            Path = $fullPath
            Root = $root
            DriveExists = $true
            PathExists = Test-Path -LiteralPath $fullPath
            FreeGB = [math]::Round($drive.Free / 1GB, 2)
            UsedGB = [math]::Round($drive.Used / 1GB, 2)
        }
    }
    catch {
        return [ordered]@{
            Path = $Path
            Root = $null
            DriveExists = $false
            PathExists = $false
            Error = $_.Exception.Message
        }
    }
}

function Get-PortState {
    param([int]$Port)
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
    return [ordered]@{
        Port = $Port
        Free = ($listeners.Count -eq 0)
        OwningProcesses = @($listeners.OwningProcess | Sort-Object -Unique)
    }
}

function Get-RebootPending {
    $reasons = New-Object System.Collections.Generic.List[string]
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $reasons.Add('ComponentBasedServicing')
    }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $reasons.Add('WindowsUpdate')
    }
    $sessionManager = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue
    if ($sessionManager.PendingFileRenameOperations) { $reasons.Add('PendingFileRenameOperations') }
    return [ordered]@{
        Pending = ($reasons.Count -gt 0)
        Reasons = @($reasons | ForEach-Object { $_ })
    }
}

function Get-VhdxSummary {
    param([string[]]$Roots)
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($root in @($Roots | Where-Object { $_ } | Sort-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        Get-ChildItem -LiteralPath $root -Recurse -Filter *.vhdx -File -ErrorAction SilentlyContinue |
            ForEach-Object {
                $items.Add([ordered]@{
                    Path = $_.FullName
                    SizeGB = [math]::Round($_.Length / 1GB, 3)
                    LastWriteTime = $_.LastWriteTime.ToString('s')
                })
            }
    }
    return @($items | ForEach-Object { $_ })
}

function Get-ProxyListeners {
    $proxyProcesses = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -match 'clash|mihomo'
    })
    $ids = @($proxyProcesses.Id)
    if ($ids.Count -eq 0) { return @() }
    return @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $ids -contains $_.OwningProcess } |
        Select-Object LocalAddress,LocalPort,OwningProcess)
}

$os = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$computer = Get-CimInstance Win32_ComputerSystem
$isAdmin = Get-IsAdministrator
$reboot = Get-RebootPending
$difyDrive = Get-DriveSummary $DifyRoot
$dockerDrive = Get-DriveSummary $DockerRoot
$systemDrive = Get-DriveSummary ($env:SystemDrive + '\')

$dockerCandidates = New-Object System.Collections.Generic.List[string]
$pathDocker = Get-Command docker.exe -ErrorAction SilentlyContinue
if ($pathDocker) { $dockerCandidates.Add($pathDocker.Source) }
$customDocker = Join-Path $DockerRoot 'app\resources\bin\docker.exe'
if (Test-Path -LiteralPath $customDocker) { $dockerCandidates.Add($customDocker) }
$dockerPath = @($dockerCandidates | Sort-Object -Unique | Select-Object -First 1)
if ($dockerPath.Count -gt 0) { $dockerPath = $dockerPath[0] } else { $dockerPath = $null }

$gitCandidates = New-Object System.Collections.Generic.List[string]
$pathGit = Get-Command git.exe -ErrorAction SilentlyContinue
if ($pathGit) { $gitCandidates.Add($pathGit.Source) }
$portableGit = Join-Path $DockerRoot 'tools\Git\cmd\git.exe'
if (Test-Path -LiteralPath $portableGit) { $gitCandidates.Add($portableGit) }
$gitPath = @($gitCandidates | Sort-Object -Unique | Select-Object -First 1)
if ($gitPath.Count -gt 0) { $gitPath = $gitPath[0] } else { $gitPath = $null }

$dockerClient = $null
$dockerServer = $null
$composeVersion = $null
if ($dockerPath) {
    $dockerClient = (& $dockerPath version --format '{{.Client.Version}}' 2>$null)
    $dockerServer = (& $dockerPath version --format '{{.Server.Version}}' 2>$null)
    $composeVersion = (& $dockerPath compose version --short 2>$null)
}

$targetVhdx = Get-VhdxSummary @($DockerRoot)
$systemVhdxRoots = @(
    (Join-Path $env:LOCALAPPDATA 'Docker'),
    (Join-Path $env:LOCALAPPDATA 'DockerDesktop'),
    (Join-Path $env:ProgramData 'Docker'),
    (Join-Path $env:ProgramData 'DockerDesktop'),
    (Join-Path $env:ProgramFiles 'Docker')
)
$systemVhdx = Get-VhdxSummary $systemVhdxRoots

$lxss = @()
if (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss') {
    $lxss = @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue |
        ForEach-Object {
            $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
            [ordered]@{ DistributionName = $p.DistributionName; BasePath = $p.BasePath }
        })
}

$proxy = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
$wslVersion = $null
if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
    $wslVersion = @(wsl.exe --version 2>$null)
}

$blockingIssues = New-Object System.Collections.Generic.List[string]
if (-not $systemDrive.DriveExists) { $blockingIssues.Add('Cannot read system drive free space.') }
elseif ($systemDrive.FreeGB -lt $MinimumSystemDriveFreeGB) {
    $blockingIssues.Add("System drive has $($systemDrive.FreeGB) GB free; threshold is $MinimumSystemDriveFreeGB GB.")
}
if (-not $difyDrive.DriveExists) { $blockingIssues.Add('Dify target drive does not exist or is inaccessible.') }
elseif ($difyDrive.FreeGB -lt $MinimumTargetDriveFreeGB) {
    $blockingIssues.Add("Dify target drive free space is below $MinimumTargetDriveFreeGB GB.")
}
if (-not $dockerDrive.DriveExists) { $blockingIssues.Add('Docker target drive does not exist or is inaccessible.') }
elseif ($dockerDrive.FreeGB -lt $MinimumTargetDriveFreeGB) {
    $blockingIssues.Add("Docker target drive free space is below $MinimumTargetDriveFreeGB GB.")
}
if ($reboot.Pending) { $blockingIssues.Add('A Windows reboot is pending.') }
if ($difyDrive.Root -and $difyDrive.Root -eq $systemDrive.Root) { $blockingIssues.Add('DifyRoot is on the system drive.') }
if ($dockerDrive.Root -and $dockerDrive.Root -eq $systemDrive.Root) { $blockingIssues.Add('DockerRoot is on the system drive.') }

$result = [ordered]@{
    Timestamp = (Get-Date).ToString('s')
    IsAdministrator = $isAdmin
    RebootPending = $reboot
    ReadyForLargeDownloads = ($blockingIssues.Count -eq 0)
    BlockingIssues = @($blockingIssues | ForEach-Object { $_ })
    OperatingSystem = [ordered]@{
        Caption = $os.Caption
        Version = $os.Version
        BuildNumber = $os.BuildNumber
        Architecture = $os.OSArchitecture
    }
    Hardware = [ordered]@{
        CPU = $cpu.Name
        LogicalProcessors = $computer.NumberOfLogicalProcessors
        MemoryGB = [math]::Round($computer.TotalPhysicalMemory / 1GB, 2)
        FirmwareVirtualization = [bool]$cpu.VirtualizationFirmwareEnabled
        SecondLevelAddressTranslation = [bool]$cpu.SecondLevelAddressTranslationExtensions
        HypervisorPresent = [bool]$computer.HypervisorPresent
        VirtualizationReady = [bool]($cpu.VirtualizationFirmwareEnabled -or $computer.HypervisorPresent)
    }
    WindowsFeatures = [ordered]@{
        VirtualMachinePlatform = Get-FeatureState 'VirtualMachinePlatform'
        WSL = Get-FeatureState 'Microsoft-Windows-Subsystem-Linux'
        HyperV = Get-FeatureState 'Microsoft-Hyper-V'
    }
    Commands = [ordered]@{
        WSL = [bool](Get-Command wsl.exe -ErrorAction SilentlyContinue)
        WSLVersion = $wslVersion
        GitPath = $gitPath
        WinGet = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
        Curl = [bool](Get-Command curl.exe -ErrorAction SilentlyContinue)
        DockerPath = $dockerPath
        DockerClient = $dockerClient
        DockerServer = $dockerServer
        Compose = $composeVersion
    }
    Storage = [ordered]@{
        SystemDrive = $systemDrive
        MinimumSystemDriveFreeGB = $MinimumSystemDriveFreeGB
        DifyRoot = $difyDrive
        DockerRoot = $dockerDrive
        MinimumTargetDriveFreeGB = $MinimumTargetDriveFreeGB
        DockerVhdxAtTarget = $targetVhdx
        DockerVhdxInCommonSystemLocations = $systemVhdx
        RegisteredWslDistributions = $lxss
    }
    Ports = @($Ports | ForEach-Object { Get-PortState $_ })
    Proxy = [ordered]@{
        SystemProxyEnabled = [bool]$proxy.ProxyEnable
        SystemProxyServer = $proxy.ProxyServer
        EnvironmentHttpProxy = $env:HTTP_PROXY
        EnvironmentHttpsProxy = $env:HTTPS_PROXY
        ClashOrMihomoListeners = @(Get-ProxyListeners)
    }
}

$result | ConvertTo-Json -Depth 10
