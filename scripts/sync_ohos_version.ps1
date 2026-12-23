# sync_ohos_version.ps1 - sync pubspec version into ohos AppScope/app.json5
# Called by scripts/build.bat before ohos builds (leyi-gd version alignment practice)
$root = Split-Path -Parent $PSScriptRoot
$pubspec = Join-Path $root 'app\pubspec.yaml'
$appJson = Join-Path $root 'app\ohos\AppScope\app.json5'

$verLine = Get-Content $pubspec | Where-Object { $_ -match '^version:\s*(.+)$' } | Select-Object -First 1
if (-not $verLine) {
    Write-Error 'version not found in pubspec.yaml'
    exit 1
}
$ver = $Matches[1].Trim()
$name, $code = $ver -split '\+'
if (-not $code) { $code = '1' }

$raw = Get-Content $appJson -Raw
$raw = $raw -replace '"versionCode"\s*:\s*\d+', ('"versionCode": ' + [int]$code)
$raw = $raw -replace '"versionName"\s*:\s*"[^"]*"', ('"versionName": "' + $name + '"')
Set-Content -Path $appJson -Value $raw -NoNewline -Encoding ascii

Write-Host ("[INFO] ohos version synced: {0}+{1}" -f $name, $code)
exit 0
