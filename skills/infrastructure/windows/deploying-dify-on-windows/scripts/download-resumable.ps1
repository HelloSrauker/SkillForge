[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNull()]
    [uri]$Uri,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Destination,

    [ValidatePattern('^[A-Fa-f0-9]{64}$')]
    [string]$ExpectedSha256,

    [uri]$Proxy
)

$ErrorActionPreference = 'Stop'
if ($Uri.Scheme -ne 'https') { throw 'Only HTTPS download URLs are allowed.' }

$curl = Get-Command curl.exe -ErrorAction SilentlyContinue
if (-not $curl) { throw 'curl.exe is unavailable. Restore it from a trusted Windows component first.' }

$destinationFull = [IO.Path]::GetFullPath($Destination)
$parent = Split-Path -Parent $destinationFull
if (-not $parent) { throw "Cannot resolve destination directory: $Destination" }
New-Item -ItemType Directory -Force -Path $parent | Out-Null

function Test-ExpectedHash {
    param([string]$Path)
    if (-not $ExpectedSha256) { return $true }
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    return $actual.Equals($ExpectedSha256, [StringComparison]::OrdinalIgnoreCase)
}

if (Test-Path -LiteralPath $destinationFull) {
    if (-not (Test-ExpectedHash $destinationFull)) {
        throw "Destination exists but SHA-256 does not match; it was not overwritten: $destinationFull"
    }
    [ordered]@{
        Status = 'AlreadyComplete'
        Path = $destinationFull
        Bytes = (Get-Item -LiteralPath $destinationFull).Length
        SHA256 = (Get-FileHash -LiteralPath $destinationFull -Algorithm SHA256).Hash
    } | ConvertTo-Json -Compress
    exit 0
}

$partial = $destinationFull + '.part'
$arguments = @(
    '--fail'
    '--location'
    '--retry'; '5'
    '--retry-delay'; '3'
    '--retry-all-errors'
    '--connect-timeout'; '30'
    '--continue-at'; '-'
    '--output'; $partial
)
if ($Proxy) { $arguments += @('--proxy', $Proxy.AbsoluteUri) }
$arguments += $Uri.AbsoluteUri

& $curl.Source @arguments
$curlExit = $LASTEXITCODE

if ($curlExit -eq 33 -and (Test-Path -LiteralPath $partial)) {
    # Preserve the old partial file if the server rejects Range, then retry from zero.
    $noRangeBackup = $partial + '.range-unsupported.' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    Move-Item -LiteralPath $partial -Destination $noRangeBackup
    $retryArguments = @(
        '--fail'
        '--location'
        '--retry'; '5'
        '--retry-delay'; '3'
        '--retry-all-errors'
        '--connect-timeout'; '30'
        '--output'; $partial
    )
    if ($Proxy) { $retryArguments += @('--proxy', $Proxy.AbsoluteUri) }
    $retryArguments += $Uri.AbsoluteUri
    & $curl.Source @retryArguments
    $curlExit = $LASTEXITCODE
}

if ($curlExit -ne 0) {
    throw "Download failed with curl exit code $curlExit. Partial file retained: $partial"
}
if (-not (Test-Path -LiteralPath $partial)) { throw "Downloader did not create a file: $partial" }
if ((Get-Item -LiteralPath $partial).Length -le 0) { throw "Downloaded file is empty: $partial" }
if (-not (Test-ExpectedHash $partial)) {
    $actual = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash
    throw "SHA-256 mismatch. Expected=$ExpectedSha256 Actual=$actual. The .part file was retained."
}

Move-Item -LiteralPath $partial -Destination $destinationFull
[ordered]@{
    Status = 'Downloaded'
    Path = $destinationFull
    Bytes = (Get-Item -LiteralPath $destinationFull).Length
    SHA256 = (Get-FileHash -LiteralPath $destinationFull -Algorithm SHA256).Hash
} | ConvertTo-Json -Compress
