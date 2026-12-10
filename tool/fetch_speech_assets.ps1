# Acquisizione dei file del motore vocale (Kokoro-82M + ONNX Runtime) per il pacchetto Windows.
# Ogni file e' verificato contro tool/speech/speech-runtime-lock.json (dimensione e hash): qualsiasi
# differenza interrompe lo script (fail-closed). Non preleva mai file dalla macchina di build: i soli
# file riusati sono quelli della cache di download, e solo se il loro hash corrisponde al lock.
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$CacheDir = ""
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$projectRoot = Resolve-Path "$PSScriptRoot\.."
$lockPath = "$projectRoot\tool\speech\speech-runtime-lock.json"
if (-not (Test-Path $lockPath)) {
    throw "[FAIL-CLOSED] Lock del motore vocale non trovato: $lockPath"
}
$lock = Get-Content -Path $lockPath -Raw | ConvertFrom-Json
if ($lock.schemaVersion -ne "1.0") {
    throw "[FAIL-CLOSED] Versione di schema del lock vocale non supportata: $($lock.schemaVersion)"
}
if ([string]::IsNullOrWhiteSpace($CacheDir)) {
    $CacheDir = "$projectRoot\build\downloads_temp\speech"
}
New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null

# Restituisce vero se il file esiste con la dimensione e l'hash attesi.
function Test-PinnedFile([string]$path, $pin) {
    if (-not (Test-Path $path)) { return $false }
    if ((Get-Item $path).Length -ne [long]$pin.sizeBytes) { return $false }
    if ($pin.sha256) {
        return (Get-FileHash -Path $path -Algorithm SHA256).Hash.ToLower() -eq $pin.sha256
    }
    if ($pin.sha512) {
        return (Get-FileHash -Path $path -Algorithm SHA512).Hash.ToLower() -eq $pin.sha512
    }
    throw "[FAIL-CLOSED] L'asset $($pin.id) non dichiara alcun hash"
}

# Valida un percorso di destinazione relativo: niente percorsi assoluti ne' risalite.
function Get-SafeDestination([string]$relative) {
    if ([string]::IsNullOrWhiteSpace($relative) -or [System.IO.Path]::IsPathRooted($relative) -or
        ($relative -split '[\\/]' | Where-Object { $_ -eq '..' -or $_ -eq '' })) {
        throw "[FAIL-CLOSED] Destinazione non valida nel lock vocale: '$relative'"
    }
    $target = Join-Path $OutDir ($relative -replace '/', '\')
    New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force | Out-Null
    return $target
}

if (Test-Path $OutDir) {
    Remove-Item -Path $OutDir -Recurse -Force
}
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$installed = @()
foreach ($asset in $lock.assets) {
    $fileName = [System.IO.Path]::GetFileName(([Uri]$asset.url).AbsolutePath)
    $cached = Join-Path $CacheDir $fileName
    if (Test-PinnedFile $cached $asset) {
        Write-Host "Asset vocale in cache verificato: $($asset.id)" -ForegroundColor Green
    } else {
        Write-Host "Download asset vocale $($asset.id) ($([math]::Round($asset.sizeBytes / 1MB, 1)) MB)..." -ForegroundColor Yellow
        $partial = "$cached.part"
        $previousProgress = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $asset.url -OutFile $partial -Headers @{ "User-Agent" = "AURA-Speech-Fetcher" }
        } finally {
            $ProgressPreference = $previousProgress
        }
        if (-not (Test-PinnedFile $partial $asset)) {
            Remove-Item -Path $partial -Force -ErrorAction SilentlyContinue
            throw "[FAIL-CLOSED] Dimensione o hash non corrispondenti per $($asset.id)"
        }
        Move-Item -Path $partial -Destination $cached -Force
    }

    if ($asset.extract) {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($cached)
        try {
            foreach ($item in $asset.extract) {
                $entry = $zip.Entries | Where-Object { $_.FullName -eq $item.entry } | Select-Object -First 1
                if (-not $entry) {
                    throw "[FAIL-CLOSED] Voce '$($item.entry)' assente in $($asset.id)"
                }
                $target = Get-SafeDestination $item.dest
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
                if ($item.sha256 -and -not (Test-PinnedFile $target $item)) {
                    throw "[FAIL-CLOSED] Hash non corrispondente per $($item.entry) estratto da $($asset.id)"
                }
                $installed += $item.dest
            }
        } finally {
            $zip.Dispose()
        }
    } else {
        $target = Get-SafeDestination $asset.dest
        Copy-Item -Path $cached -Destination $target -Force
        if (-not (Test-PinnedFile $target $asset)) {
            throw "[FAIL-CLOSED] Copia non integra per $($asset.id)"
        }
        $installed += $asset.dest
    }
}

foreach ($required in @("model.onnx", "onnxruntime.dll", "voices/im_nicola.bin")) {
    if (-not (Test-Path (Join-Path $OutDir ($required -replace '/', '\')))) {
        throw "[FAIL-CLOSED] File vocale richiesto mancante dopo l'acquisizione: $required"
    }
}
Write-Host "Motore vocale pronto in ${OutDir}: $($installed -join ', ')" -ForegroundColor Green
