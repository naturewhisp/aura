; Script di configurazione Inno Setup per l'installer standalone di A.U.R.A. (Artificial Unbound Reasoning Arena)
#ifndef MyAppVersion
#define MyAppVersion "0.1.0"
#endif

// I valori con #ifndef si sostituiscono da ISCC con /D: li usa solo
// tool/tests/installer_update_test.ps1, per non toccare la copia vera.
#ifndef MyAppName
#define MyAppName "A.U.R.A."
#endif
#ifndef MyAppId
// La doppia parentesi e' l'escape di Inno Setup per "{".
#define MyAppId "{{D37E88A1-90B2-4A73-A882-C9F339891F84}"
#endif
#ifndef MyAppMutex
#define MyAppMutex "AURA_APPLICATION_SINGLE_INSTANCE_MUTEX"
#endif
#ifndef UpdateMutex
// Contratto tra versioni (lo cercano l'app e il runner): non rinominare.
#define UpdateMutex "AURA_UPDATE_IN_PROGRESS_MUTEX"
#endif
#ifndef SourceDir
#define SourceDir "..\release\aura-v" + MyAppVersion + "-win-x64"
#endif
#ifndef OutputDir
#define OutputDir "..\release"
#endif
#ifndef UpdatesDir
#define UpdatesDir "{localappdata}\AURA\updates"
#endif
#define MyAppPublisher "NatureWhisp"
#define MyAppURL "https://github.com/naturewhisp/aura"
#define MyAppExeName "aura_app.exe"

[Setup]
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
AppMutex={#MyAppMutex}
DefaultDirName={autopf}\AURA
DisableProgramGroupPage=yes
OutputBaseFilename=aura_setup_v{#MyAppVersion}
OutputDir={#OutputDir}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
// Controlla lo stato di esecuzione dell'applicazione A.U.R.A. e dei relativi processi nativi di inferenza posseduti
function CheckAuraRunning(): Boolean;
begin
  Result := CheckForMutexes('{#MyAppMutex}');
end;

// Modalita' aggiornamento: l'installer e' avviato da A.U.R.A. con
// /AURAUPDATE=1 /SILENT /DIR=<cartella dell'app>. Questi parametri e il nome di
// UpdateMutex sono un contratto tra versioni: l'app vecchia avvia l'installer nuovo.
function IsUpdate(): Boolean;
begin
  Result := ExpandConstant('{param:AURAUPDATE|0}') = '1';
end;

// Attesa massima di ciascuna fase (/AURAWAIT, in secondi), in passi da 200 ms.
function WaitSteps(): Integer;
begin
  Result := StrToIntDef(ExpandConstant('{param:AURAWAIT|60}'), 60) * 5;
end;

function InitializeSetup(): Boolean;
var
  Step: Integer;
begin
  if IsUpdate() then
  begin
    // Resta fino all'uscita dell'installer: l'app lo aspetta prima di chiudersi
    // e il runner, finche' esiste, non riparte sopra i file a meta'.
    CreateMutex('{#UpdateMutex}');
    // Si aspetta qui, prima del controllo di AppMutex fatto da Inno Setup.
    Step := 0;
    while CheckAuraRunning() and (Step < WaitSteps()) do
    begin
      if Step = 0 then
        Log('Aggiornamento: A.U.R.A. ancora aperta, attendo.');
      Sleep(200);
      Step := Step + 1;
    end;
    Result := not CheckAuraRunning();
    Exit;
  end;

  Result := True;
  if CheckAuraRunning() then
  begin
    SuppressibleMsgBox('A.U.R.A. o i relativi servizi di inferenza risultano attualmente in esecuzione.' + #13#10 +
                       'Si prega di chiudere l''applicazione prima di continuare con l''installazione.', mbInformation, MB_OK, IDOK);
    Result := False;
  end;
end;

// Primo file della cartella che non si apre in modo esclusivo (in uso, anche
// come eseguibile in esecuzione); vuoto se sono tutti liberi.
function FirstLockedFile(Dir: String): String;
var
  FindRec: TFindRec;
  Stream: TFileStream;
  Path: String;
begin
  Result := '';
  if FindFirst(Dir + '\*', FindRec) then
  try
    repeat
      if (FindRec.Name <> '.') and (FindRec.Name <> '..') then
      begin
        Path := Dir + '\' + FindRec.Name;
        if FindRec.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
          Result := FirstLockedFile(Path)
        else
          try
            Stream := TFileStream.Create(Path, fmOpenReadWrite or fmShareExclusive);
            Stream.Free;
          except
            Result := Path;
          end;
      end;
    until (Result <> '') or not FindNext(FindRec);
  finally
    FindClose(FindRec);
  end;
end;

// Un file bloccato durante la copia lascerebbe l'installazione a meta': si
// controlla prima, e rinunciando qui non cambia nessun file.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Step: Integer;
  Locked: String;
begin
  Result := '';
  if not IsUpdate() then
    Exit;

  Step := 0;
  Locked := FirstLockedFile(ExpandConstant('{app}'));
  while (Locked <> '') and (Step < WaitSteps()) do
  begin
    if Step = 0 then
      Log('Aggiornamento: file in uso, attendo: ' + ExtractFileName(Locked));
    Sleep(200);
    Step := Step + 1;
    Locked := FirstLockedFile(ExpandConstant('{app}'));
  end;
  if Locked <> '' then
    Result := 'Alcuni file di A.U.R.A. sono ancora in uso.';
end;

// Eseguita anche dopo una rinuncia o un errore: l'app si riapre comunque, con la
// versione che si trova sul disco. {app} qui puo' non essere definita.
procedure DeinitializeSetup();
var
  Dir: String;
  Exe: String;
  ResultCode: Integer;
begin
  if not IsUpdate() or CheckAuraRunning() then
    Exit;

  Dir := ExpandConstant('{param:DIR}');
  if Dir = '' then
    Exit;

  Exe := AddBackslash(Dir) + '{#MyAppExeName}';
  if FileExists(Exe) then
    Exec(Exe, '--after-update', Dir, SW_SHOWNORMAL, ewNoWait, ResultCode);
end;

function InitializeUninstall(): Boolean;
begin
  Result := True;
  if CheckAuraRunning() then
  begin
    MsgBox('A.U.R.A. risulta in esecuzione. Si prega di chiudere l''applicazione prima di procedere con la disinstallazione.', mbError, MB_OK);
    Result := False;
  end;
end;

// Gli installer scaricati per gli aggiornamenti si eliminano sempre, anche in
// modalita' silenziosa.
//
// Disinstallazione selettiva: i dati utente restano di default (risposta predefinita NO,
// e nessuna rimozione in modalita' silenziosa). Viene rimosso solo cio' che A.U.R.A.
// gestisce direttamente: lo store dei modelli gestiti e i dati applicativi. I modelli GGUF
// esterni scelti dall'utente (anche se collocati in %LOCALAPPDATA%\AURA\staging) non
// vengono mai toccati.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  ManagedStore: String;
  AppData: String;
begin
  if CurUninstallStep <> usPostUninstall then
    Exit;

  DelTree(ExpandConstant('{#UpdatesDir}'), True, True, True);

  if UninstallSilent() then
    Exit;

  ManagedStore := ExpandConstant('{localappdata}\AURA\store');
  AppData := ExpandConstant('{userappdata}\aura');

  if DirExists(ManagedStore) then
  begin
    if MsgBox('Rimuovere anche i modelli scaricati da A.U.R.A. e la configurazione del runtime?' + #13#10 +
              ManagedStore + #13#10#13#10 +
              'I modelli GGUF esterni selezionati manualmente non verranno eliminati.',
              mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(ManagedStore, True, True, True);
  end;

  if DirExists(AppData) then
  begin
    if MsgBox('Rimuovere anche salvataggi, replay delle partite, audio e preferenze?' + #13#10 +
              AppData + #13#10#13#10 +
              'Scegliendo No potrai ritrovarli reinstallando A.U.R.A.',
              mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(AppData, True, True, True);
  end;
end;
