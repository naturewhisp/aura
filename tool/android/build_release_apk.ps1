<#
Costruisce l'APK di rilascio. Non usa la chiave: la firma vera la mette sign_release_apk.ps1.

-DatasetSource vale human_playtest solo nei pacchetti distribuiti ai giocatori.
#>
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$OutFile,
    [ValidateSet('developer_evaluation', 'human_playtest')]
    [string]$DatasetSource = 'developer_evaluation'
)
. "$PSScriptRoot/android_common.ps1"
$projectRoot = (Resolve-Path "$PSScriptRoot/../..").Path
$versionCode = Get-AndroidVersionCode $Version
$commit = (Invoke-Checked "Lettura del commit" { git -C $projectRoot rev-parse HEAD }).Trim()
$env:JAVA_HOME = Get-JavaHome

Push-Location "$projectRoot/app"
try {
    flutter build apk --release --target-platform android-arm64 `
        "--build-name=$Version" "--build-number=$versionCode" `
        "--dart-define=AURA_APP_VERSION=$Version" `
        "--dart-define=AURA_GIT_COMMIT=$commit" `
        "--dart-define=AURA_DATASET_SOURCE=$DatasetSource"
    if ($LASTEXITCODE -ne 0) { throw "[FAIL-CLOSED] Build dell'APK non riuscita" }
} finally {
    Pop-Location
}
New-Item -ItemType Directory -Force (Split-Path $OutFile) | Out-Null
Copy-Item "$projectRoot/app/build/app/outputs/flutter-apk/app-release.apk" $OutFile -Force
Write-Host "APK da firmare: $OutFile (versione $Version, numero $versionCode)"
