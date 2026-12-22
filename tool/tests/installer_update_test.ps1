#!/usr/bin/env pwsh
# Prova della modalita' aggiornamento di tool/aura_installer.iss.
#
# Compila un installer di prova per ogni caso, con AppId, nome, mutex e cartelle
# propri: la copia vera di A.U.R.A. e i suoi dati non vengono toccati. Alla fine
# disinstalla cio' che ha installato ed elimina la cartella temporanea (che resta,
# per l'analisi, se un caso fallisce).

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$projectRoot = (Resolve-Path "$PSScriptRoot\..\..").Path
$issFile = "$projectRoot\tool\aura_installer.iss"

# Senza i valori sostituibili l'installer di prova userebbe l'AppId e i mutex veri.
$iss = Get-Content -Raw -Path $issFile
foreach ($name in 'MyAppId', 'MyAppName', 'MyAppMutex', 'UpdateMutex', 'SourceDir', 'OutputDir', 'UpdatesDir') {
    if ($iss -notmatch "(?m)^#ifndef $name\s*$") {
        Write-Host "FAIL: aura_installer.iss non permette di sostituire $name; nessun installer avviato."
        exit 1
    }
}

$iscc = Get-Command 'iscc' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
if (-not $iscc) {
    $iscc = @(
        "$env:LocalAppData\Programs\Inno Setup 6\ISCC.exe",
        'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
        'C:\Program Files\Inno Setup 6\ISCC.exe'
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $iscc) {
    Write-Host 'FAIL: ISCC.exe non trovato.'
    exit 1
}

$runId = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$root = Join-Path ([IO.Path]::GetTempPath()) "aura-installer-test-$runId"
$stopwatch = [Diagnostics.Stopwatch]::StartNew()

# Contenuto minimo: la finta app e qualche file, anche in sottocartelle.
New-Item -ItemType Directory -Path "$root\payload-nuovo", "$root\payload-vecchio" | Out-Null
$stub = "$root\payload-nuovo\aura_app.exe"
& dart compile exe "$PSScriptRoot\installer_stub.dart" -o $stub | Out-Null
if (-not (Test-Path $stub)) {
    Write-Host 'FAIL: compilazione della finta app non riuscita.'
    exit 1
}
Copy-Item $stub "$root\payload-vecchio\aura_app.exe"
foreach ($version in 'nuovo', 'vecchio') {
    foreach ($file in 'a.txt', 'data\flutter_assets\b.txt', 'runtime\bin\z.dll') {
        $path = "$root\payload-$version\$file"
        New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
        Set-Content -Path $path -Value "$file $version"
    }
}

$cases = @(
    @{ Key = 'chiusura'; Title = 'app aperta che si chiude dopo 4 s' }
    @{ Key = 'aperta'; Title = 'app che non si chiude' }
    @{ Key = 'bloccato'; Title = "un file tenuto aperto oltre l'attesa" }
    @{ Key = 'liberato'; Title = 'un file liberato dopo 2 s' }
    @{ Key = 'spazi'; Title = 'cartella con spazi' }
    @{ Key = 'manuale'; Title = 'senza /AURAUPDATE e app aperta' }
)
foreach ($case in $cases) {
    $case.Dir = "$root\$($case.Key)"
    $case.AppDir = if ($case.Key -eq 'spazi') { "$($case.Dir)\cartella con spazi" } else { "$($case.Dir)\app" }
    $case.AppId = "AuraTest-$runId-$($case.Key)"
    $case.AppName = "AURA prova $runId $($case.Key)"
    $case.AppMutex = "AURA_TEST_${runId}_$($case.Key)_APP"
    $case.UpdateMutex = "AURA_TEST_${runId}_$($case.Key)_UPDATE"
    $case.UpdatesDir = "$($case.Dir)\updates"
    $case.Setup = "$($case.Dir)\aura_setup_vtest.exe"
    New-Item -ItemType Directory -Path $case.AppDir | Out-Null
    Copy-Item "$root\payload-vecchio\*" $case.AppDir -Recurse
}

$compileFailures = @($cases | ForEach-Object -ThrottleLimit 6 -Parallel {
        $case = $_
        $output = & $using:iscc '/Qp' '/DMyAppVersion=test' `
            "/DMyAppId=$($case.AppId)" "/DMyAppName=$($case.AppName)" `
            "/DMyAppMutex=$($case.AppMutex)" "/DUpdateMutex=$($case.UpdateMutex)" `
            "/DSourceDir=$using:root\payload-nuovo" "/DOutputDir=$($case.Dir)" `
            "/DUpdatesDir=$($case.UpdatesDir)" $using:issFile 2>&1
        if (-not (Test-Path $case.Setup)) { "$($case.Key): $($output -join "`n")" }
    })
if ($compileFailures.Count -gt 0) {
    Write-Host "FAIL: compilazione ISCC.`n$($compileFailures -join "`n")"
    exit 1
}

$results = @($cases | ForEach-Object -ThrottleLimit 6 -Parallel {
        $case = $_
        $root = $using:root
        $ErrorActionPreference = 'Stop'

        function Get-Snapshot([string]$Dir) {
            (Get-ChildItem -Path $Dir -Recurse -File | Sort-Object FullName | ForEach-Object {
                    "$([IO.Path]::GetRelativePath($Dir, $_.FullName))=$((Get-FileHash $_.FullName).Hash)"
                }) -join "`n"
        }
        function Assert([bool]$Condition, [string]$Message) {
            if (-not $Condition) { throw $Message }
        }
        function Test-Mutex([string]$Name) {
            $mutex = $null
            if (-not [Threading.Mutex]::TryOpenExisting($Name, [ref]$mutex)) { return $false }
            $mutex.Dispose()
            return $true
        }
        function Read-Log {
            if (-not (Test-Path $log)) { return '' }
            $stream = [IO.FileStream]::new($log, 'Open', 'Read', 'ReadWrite, Delete')
            try { return [IO.StreamReader]::new($stream).ReadToEnd() } finally { $stream.Dispose() }
        }
        function Wait-Until([scriptblock]$Condition, [int]$Seconds, [string]$Message) {
            $timer = [Diagnostics.Stopwatch]::StartNew()
            while (-not (& $Condition)) {
                Assert ($timer.Elapsed.TotalSeconds -lt $Seconds) $Message
                Start-Sleep -Milliseconds 100
            }
        }
        function Start-Hidden([string]$Exe, [string[]]$Arguments) {
            $info = [Diagnostics.ProcessStartInfo]::new($Exe)
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            foreach ($argument in $Arguments) { $info.ArgumentList.Add($argument) }
            return [Diagnostics.Process]::Start($info)
        }
        function Start-Holder([int]$Seconds) {
            $holder = Start-Hidden "$root\payload-nuovo\aura_app.exe" @('--hold', $case.AppMutex, "$Seconds")
            Wait-Until { Test-Mutex $case.AppMutex } 10 'la finta app non ha preso il mutex'
            return $holder
        }
        # Il file e' tenuto da un processo a parte: se l'installer arrivasse alla
        # copia, il Restart Manager chiuderebbe chi lo blocca, cioe' la prova.
        function Start-Locker([string]$Path) {
            $info = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.RedirectStandardOutput = $true
            $info.Environment['AURA_TEST_LOCK'] = $Path
            $command = '$f = [IO.File]::Open($env:AURA_TEST_LOCK, "Open", "Read", "None"); "pronto"; Start-Sleep -Seconds 30'
            foreach ($argument in '-NoProfile', '-Command', $command) { $info.ArgumentList.Add($argument) }
            $process = [Diagnostics.Process]::Start($info)
            Assert ($process.StandardOutput.ReadLine() -ceq 'pronto') 'file non bloccato'
            return $process
        }
        function Stop-Own($Process) {
            if ($Process -and -not $Process.HasExited) { $Process.Kill($true); $Process.WaitForExit() }
        }
        function Start-Setup([string[]]$Extra) {
            $arguments = @('/SILENT', '/SUPPRESSMSGBOXES', '/NOCANCEL', '/NORESTART', '/SP-',
                "/DIR=$($case.AppDir)", "/LOG=$log") + $Extra
            return Start-Hidden $case.Setup $arguments
        }
        function Wait-Setup($Process) {
            if (-not $Process.WaitForExit(25000)) {
                $Process.Kill($true)
                throw "l'installer non e' terminato entro 25 s (finestra in attesa?)"
            }
            return $Process.ExitCode
        }
        function Assert-Updated([int]$ExitCode) {
            Assert ($ExitCode -eq 0) "codice di uscita $ExitCode invece di 0"
            foreach ($file in Get-ChildItem "$root\payload-nuovo" -Recurse -File) {
                $relative = [IO.Path]::GetRelativePath("$root\payload-nuovo", $file.FullName)
                $installed = Join-Path $case.AppDir $relative
                Assert ((Get-FileHash $installed).Hash -eq (Get-FileHash $file.FullName).Hash) "file non aggiornato: $relative"
            }
        }
        function Assert-Reopened {
            Wait-Until { (Test-Path $reopened) -and (Get-Content -Raw $reopened) } 10 'app non riaperta'
            $arguments = (Get-Content -Raw $reopened).Trim()
            Assert ($arguments -ceq '--after-update') "app riaperta con '$arguments'"
        }
        function Assert-NotReopened {
            # L'avvio e' senza attesa: si lascia il tempo di scrivere il file.
            Start-Sleep -Seconds 2
            Assert (-not (Test-Path $reopened)) 'app riaperta'
        }

        $log = "$($case.Dir)\setup.log"
        $reopened = "$($case.Dir)\avviata.log"
        $holder = $null
        $locker = $null
        $setup = $null
        try {
            $before = Get-Snapshot $case.AppDir
            $locked = "$($case.AppDir)\runtime\bin\z.dll"
            switch ($case.Key) {
                'chiusura' {
                    $holder = Start-Holder 4
                    $setup = Start-Setup '/AURAUPDATE=1'
                    Wait-Until { Test-Mutex $case.UpdateMutex } 10 'mutex di aggiornamento mai creato'
                    Assert-Updated (Wait-Setup $setup)
                    Assert ((Read-Log) -match 'ancora aperta') "l'installer non ha aspettato l'app"
                    Assert (-not (Test-Mutex $case.UpdateMutex)) "mutex di aggiornamento ancora presente dopo l'uscita"
                    Assert-Reopened
                }
                'aperta' {
                    $holder = Start-Holder 30
                    $setup = Start-Setup '/AURAUPDATE=1', '/AURAWAIT=3'
                    $code = Wait-Setup $setup
                    Assert ($code -ne 0) 'codice di uscita 0'
                    Assert ((Get-Snapshot $case.AppDir) -ceq $before) 'file cambiati'
                    Assert-NotReopened
                }
                'bloccato' {
                    $locker = Start-Locker $locked
                    $setup = Start-Setup '/AURAUPDATE=1', '/AURAWAIT=3'
                    $code = Wait-Setup $setup
                    Stop-Own $locker
                    Assert ($code -ne 0) 'codice di uscita 0'
                    Assert ((Get-Snapshot $case.AppDir) -ceq $before) 'file cambiati (installazione a meta'')'
                    Assert-Reopened
                }
                'liberato' {
                    $locker = Start-Locker $locked
                    $setup = Start-Setup '/AURAUPDATE=1'
                    Wait-Until { (Read-Log) -match 'file in uso' } 10 "l'installer non ha aspettato il file"
                    Start-Sleep -Seconds 2
                    Stop-Own $locker
                    Assert-Updated (Wait-Setup $setup)
                    Assert-Reopened
                }
                'spazi' {
                    $setup = Start-Setup '/AURAUPDATE=1'
                    Assert-Updated (Wait-Setup $setup)
                    Assert-Reopened
                }
                'manuale' {
                    $holder = Start-Holder 30
                    $setup = Start-Setup @()
                    $seen = $false
                    while (-not $setup.HasExited -and -not $seen) {
                        $seen = Test-Mutex $case.UpdateMutex
                        Assert ($setup.StartTime.AddSeconds(25) -gt [DateTime]::Now) "l'installer non e' terminato"
                        Start-Sleep -Milliseconds 20
                    }
                    Assert (-not $seen) 'mutex di aggiornamento creato'
                    $code = Wait-Setup $setup
                    Assert ($code -ne 0) 'codice di uscita 0'
                    Assert ((Read-Log) -notmatch 'Aggiornamento:') 'percorso di aggiornamento eseguito'
                    Assert ((Get-Snapshot $case.AppDir) -ceq $before) 'file cambiati'
                    Assert-NotReopened
                }
            }
            [pscustomobject]@{ Key = $case.Key; Title = $case.Title; Error = $null }
        } catch {
            [pscustomobject]@{ Key = $case.Key; Title = $case.Title; Error = $_.Exception.Message }
        } finally {
            # Solo processi avviati da questa prova.
            foreach ($process in $holder, $locker, $setup) { Stop-Own $process }
        }
    })

$failed = $false
foreach ($case in $cases) {
    $result = $results | Where-Object { $_.Key -eq $case.Key }
    if ($result -and -not $result.Error) {
        Write-Host "OK    $($case.Title)"
    } else {
        $failed = $true
        Write-Host "FAIL  $($case.Title): $(if ($result) { $result.Error } else { 'nessun esito' })"
    }
}

# Pulizia: disinstalla in silenzio cio' che e' stato installato. La cartella
# degli aggiornamenti e' quella di prova e deve sparire anche cosi'.
foreach ($case in $cases) {
    $uninstaller = "$($case.AppDir)\unins000.exe"
    $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$($case.AppId)_is1"
    $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) "$($case.AppName).lnk"
    if (Test-Path $uninstaller) {
        New-Item -ItemType Directory -Force -Path $case.UpdatesDir | Out-Null
        Set-Content -Path "$($case.UpdatesDir)\resto.txt" -Value 'resto'
        $process = Start-Process -FilePath $uninstaller -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru
        if (-not $process.WaitForExit(20000)) { $process.Kill($true) }
        # La disinstallazione prosegue in una copia temporanea: si aspetta l'esito.
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while (((Test-Path $key) -or (Test-Path $shortcut) -or (Test-Path $uninstaller) -or (Test-Path $case.UpdatesDir)) -and
            $timer.Elapsed.TotalSeconds -lt 15) {
            Start-Sleep -Milliseconds 100
        }
        if (Test-Path $case.UpdatesDir) {
            $failed = $true
            Write-Host "FAIL  disinstallazione ($($case.Key)): la cartella degli aggiornamenti e' rimasta"
        }
    }
    foreach ($leftover in $key, $shortcut) {
        if (Test-Path $leftover) {
            $failed = $true
            Write-Host "FAIL  disinstallazione ($($case.Key)): rimasta una voce di prova, rimossa ora"
            Remove-Item -Path $leftover -Recurse -Force
        }
    }
}

Write-Host ('Durata: {0:N0} s' -f $stopwatch.Elapsed.TotalSeconds)
if ($failed) {
    Write-Host "Cartella di prova conservata: $root"
    exit 1
}
Remove-Item -Path $root -Recurse -Force -ErrorAction SilentlyContinue
if (Test-Path $root) { Write-Host "Cartella di prova non eliminata: $root" }
exit 0
