# Local preview for this Hugo site.
# Downloads the same Hugo version used by CI (see .github/workflows/deploy.yml)
# into .tools/hugo on first run, then starts `hugo server` with the production
# sub-path (/blog/) so relative links behave like the deployed site.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts/dev.ps1
#   powershell -ExecutionPolicy Bypass -File scripts/dev.ps1 -Port 1414 -Drafts

[CmdletBinding()]
param(
    [int]$Port = 1313,
    [switch]$Drafts
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$version = '0.171.0'
$root = Split-Path -Parent $PSScriptRoot
$toolDir = Join-Path $root '.tools\hugo'
$hugo = Join-Path $toolDir 'hugo.exe'

function Get-HugoVersion($path) {
    $out = (& $path version 2>$null | Out-String)
    if ($out -match 'v?(\d+\.\d+\.\d+)') { return $Matches[1] }
    return $null
}

if (-not (Test-Path $hugo)) {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
    $name = "hugo_${version}_windows-$arch.zip"
    $url = "https://github.com/gohugoio/hugo/releases/download/v$version/$name"
    $zip = Join-Path $env:TEMP $name

    Write-Host "Downloading Hugo $version ($arch) ..." -ForegroundColor Cyan
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing

    New-Item -ItemType Directory -Force -Path $toolDir | Out-Null
    Expand-Archive -Path $zip -DestinationPath $toolDir -Force
    Remove-Item $zip -Force
}

$found = Get-HugoVersion $hugo
if (-not $found) { throw "Hugo binary is not usable: $hugo" }
if ($found -ne $version) {
    Write-Host "Local Hugo $found differs from CI ($version). Delete .tools\hugo to re-download." -ForegroundColor Yellow
}

if (-not (Test-Path (Join-Path $root 'static\thumbs'))) {
    Write-Host "static\thumbs not found: grid images fall back to originals. Run scripts/thumbnails.sh (needs ImageMagick) to generate them." -ForegroundColor Yellow
}

$siteArgs = @(
    'server'
    '--bind', '0.0.0.0'
    '--port', "$Port"
    '--baseURL', "http://localhost:$Port/blog/"
    '--disableFastRender'
)
if ($Drafts) { $siteArgs += @('--buildDrafts', '--buildFuture') }

Write-Host "Preview: http://localhost:$Port/blog/ (Ctrl+C to stop)" -ForegroundColor Green

$lanIp = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
    Select-Object -First 1 -ExpandProperty IPAddress
if ($lanIp) {
    Write-Host "If localhost does not open, try: http://${lanIp}:$Port/blog/" -ForegroundColor Yellow
}

& $hugo @siteArgs
