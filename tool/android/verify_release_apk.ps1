<#
Controlla un APK di rilascio: firma, identità, versione, architettura e licenze.
#>
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$Apk
)
. "$PSScriptRoot/android_common.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem
if (-not (Test-Path $Apk)) { throw "[FAIL-CLOSED] APK non trovato: $Apk" }
if (-not (Test-Path $AuraCertificateFile)) {
    throw "[FAIL-CLOSED] Impronta della chiave assente: $AuraCertificateFile (vedi create_release_key.ps1)"
}
$Apk = (Resolve-Path $Apk).Path
$env:JAVA_HOME = Get-JavaHome

$expected = (Get-Content $AuraCertificateFile -Raw).Trim()
$apksigner = Get-AndroidTool 'apksigner'
$signature = (Invoke-Checked "Verifica della firma" { & $apksigner verify --print-certs $Apk }) -join "`n"
$found = @([regex]::Matches($signature, 'certificate SHA-256 digest: ([0-9a-f]{64})') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
if ($found.Count -ne 1 -or $found[0] -ne $expected) {
    throw "[FAIL-CLOSED] L'APK non è firmato con la chiave di A.U.R.A."
}

$aapt = Get-AndroidTool 'aapt2'
$badging = (Invoke-Checked "Lettura dell'APK" { & $aapt dump badging $Apk }) -join "`n"
$code = Get-AndroidVersionCode $Version
if ($badging -notmatch "package: name='$([regex]::Escape($AuraPackageName))' versionCode='$code' versionName='$([regex]::Escape($Version))'") {
    throw "[FAIL-CLOSED] Nome o versione dell'APK diversi da $AuraPackageName $Version ($code)"
}
if ($badging -match 'application-debuggable') { throw "[FAIL-CLOSED] L'APK è una build di sviluppo" }

$zip = [System.IO.Compression.ZipFile]::OpenRead($Apk)
try { $names = @($zip.Entries.FullName) } finally { $zip.Dispose() }
$foreign = @($names | Where-Object { $_ -match '^lib/' -and $_ -notmatch '^lib/arm64-v8a/' })
if ($foreign) { throw "[FAIL-CLOSED] Librerie di altre architetture: $($foreign -join ', ')" }
$models = @($names | Where-Object { $_ -match '\.(gguf|litertlm|onnx|safetensors)$' })
if ($models) { throw "[FAIL-CLOSED] Modelli non ammessi nell'APK: $($models -join ', ')" }
foreach ($file in 'THIRD_PARTY_NOTICES.txt', 'Apache-2.0.txt', 'ONNX-Runtime-MIT.txt', 'LiteRT-LM-LICENSE.txt', 'LiteRT-LM-THIRD_PARTY_NOTICE.txt') {
    if ("assets/flutter_assets/licenses/$file" -notin $names) {
        throw "[FAIL-CLOSED] Licenza assente nell'APK: $file"
    }
}
Write-Host "✅ APK verificato: $AuraPackageName $Version ($code)" -ForegroundColor Green
