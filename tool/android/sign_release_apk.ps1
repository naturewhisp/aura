<#
Firma l'APK con la chiave di rilascio e lo controlla.

Sul PC chiede la password. Nella procedura di GitHub chiave e password arrivano dai segreti,
tramite AURA_ANDROID_KEYSTORE_BASE64 e AURA_ANDROID_KEY_PASSWORD.
#>
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$InFile,
    [Parameter(Mandatory)][string]$OutFile,
    [string]$KeyStore = "$HOME/.aura-android/aura-release.p12"
)
. "$PSScriptRoot/android_common.ps1"
$apksigner = Get-AndroidTool 'apksigner'
$env:JAVA_HOME = Get-JavaHome
$temporaryKey = $null
$askedPassword = $false
try {
    if ($env:AURA_ANDROID_KEYSTORE_BASE64) {
        $temporaryKey = [System.IO.Path]::GetTempFileName()
        [System.IO.File]::WriteAllBytes($temporaryKey,
            [Convert]::FromBase64String($env:AURA_ANDROID_KEYSTORE_BASE64.Trim()))
        $KeyStore = $temporaryKey
    }
    if (-not (Test-Path $KeyStore)) {
        throw "[FAIL-CLOSED] Chiave di rilascio non trovata: $KeyStore"
    }
    if (-not $env:AURA_ANDROID_KEY_PASSWORD) {
        if ($env:CI) { throw "[FAIL-CLOSED] Segreto ANDROID_KEY_PASSWORD assente" }
        $env:AURA_ANDROID_KEY_PASSWORD = ConvertFrom-SecureText (Read-Host "Password della chiave" -AsSecureString)
        $askedPassword = $true
    }
    New-Item -ItemType Directory -Force (Split-Path $OutFile) | Out-Null
    Invoke-Checked "Firma dell'APK" {
        & $apksigner sign --ks $KeyStore --ks-type PKCS12 --ks-key-alias $AuraKeyAlias `
            --ks-pass env:AURA_ANDROID_KEY_PASSWORD --v4-signing-enabled false `
            --out $OutFile $InFile
    } | Out-Null
} finally {
    if ($temporaryKey) { Remove-Item $temporaryKey -Force }
    if ($askedPassword) { $env:AURA_ANDROID_KEY_PASSWORD = $null }
}
& "$PSScriptRoot/verify_release_apk.ps1" -Version $Version -Apk $OutFile
