# Funzioni comuni agli script Android di rilascio (da includere con `. android_common.ps1`).
$ErrorActionPreference = "Stop"

$AuraPackageName = "io.github.naturewhisp.aura"
$AuraKeyAlias = "aura-release"
$AuraCertificateFile = "$PSScriptRoot/release-certificate.sha256"

# Numero di versione interno di Android, sempre crescente: 0.7.0-rc.1 -> 70061, 0.7.0 -> 70099.
function Get-AndroidVersionCode([string]$Version) {
    if ($Version -notmatch '^(\d+)\.(\d{1,2})\.(\d{1,2})(?:-(dev|beta|rc)\.(\d{1,2}))?$') {
        throw "[FAIL-CLOSED] Versione non adatta ad Android: $Version (esempi: 0.7.0, 0.7.0-rc.1)"
    }
    $base = [int]$Matches[1] * 1000000 + [int]$Matches[2] * 10000 + [int]$Matches[3] * 100
    if (-not $Matches[4]) { return $base + 99 }
    $number = [int]$Matches[5]
    if ($number -lt 1 -or $number -gt 29) {
        throw "[FAIL-CLOSED] Il numero di prova deve stare tra 1 e 29: $Version"
    }
    return $base + @{ dev = 0; beta = 30; rc = 60 }[$Matches[4]] + $number
}

function Get-JavaHome {
    foreach ($candidate in @($env:JAVA_HOME, "$env:ProgramFiles/Android/Android Studio/jbr")) {
        if ($candidate -and (Test-Path "$candidate/bin")) { return $candidate }
    }
    throw "Java non trovato: installa Android Studio o imposta JAVA_HOME."
}

# Percorso di uno strumento della versione più recente dei build-tools.
function Get-AndroidTool([string]$Name) {
    $roots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA/Android/Sdk")
    foreach ($root in $roots) {
        if (-not $root -or -not (Test-Path "$root/build-tools")) { continue }
        $versions = Get-ChildItem "$root/build-tools" -Directory |
            Where-Object { $_.Name -match '^\d+(\.\d+)+$' } |
            Sort-Object { [version]$_.Name } -Descending
        foreach ($version in $versions) {
            $tool = Get-ChildItem $version.FullName -File |
                Where-Object { $_.BaseName -eq $Name -and $_.Extension -in '', '.exe', '.bat' } |
                Select-Object -First 1
            if ($tool) { return $tool.FullName }
        }
    }
    throw "Strumento Android non trovato: $Name"
}

function Invoke-Checked([string]$Description, [scriptblock]$Command) {
    $output = & $Command
    if ($LASTEXITCODE -ne 0) { throw "[FAIL-CLOSED] $Description non riuscita (codice $LASTEXITCODE)" }
    return $output
}

function ConvertFrom-SecureText([securestring]$Text) {
    return [System.Net.NetworkCredential]::new('', $Text).Password
}
