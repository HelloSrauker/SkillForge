[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$StateRoot,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[a-z0-9-]+$')]
    [string]$Stage,

    [ValidateSet('ready', 'blocked', 'failed')]
    [string]$Status = 'ready',

    [string]$Version,

    [string]$Path,

    [ValidatePattern('^$|^[A-Fa-f0-9]{7,64}$')]
    [string]$Commit,

    [int]$ExitCode = 0
)

$ErrorActionPreference = 'Stop'
$stateRootFull = [IO.Path]::GetFullPath($StateRoot)
New-Item -ItemType Directory -Force -Path $stateRootFull | Out-Null
$checkpoint = Join-Path $stateRootFull ($Stage + '.json')
$temporary = $checkpoint + '.tmp'

$payload = [ordered]@{
    Stage = $Stage
    Status = $Status
    VerifiedAt = (Get-Date).ToUniversalTime().ToString('o')
    Version = $Version
    Path = $Path
    Commit = $Commit
    ExitCode = $ExitCode
}

$payload | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $temporary -Encoding ASCII
Move-Item -LiteralPath $temporary -Destination $checkpoint -Force
$payload | ConvertTo-Json -Compress
