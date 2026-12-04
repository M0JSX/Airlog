; Inno Setup script for Airlog. Built by build_windows.ps1 after PyInstaller:
;   iscc /DAppVersion=1.7.1 packaging\installer.iss
; Output: dist\Airlog-Setup-<version>.exe
;
; Installs to Program Files and registers the "Airlog Recorder" Windows service
; (Airlog.exe --install-service), which records from boot whether or not the UI is open.
; Running a newer Setup over an existing install upgrades it in place.

#ifndef AppVersion
  #define AppVersion "1.7.1"
#endif

[Setup]
AppId={{6F1E4C2A-9B7D-4E21-A3C5-2D8F0B7A41E9}
AppName=Airlog
AppVersion={#AppVersion}
AppVerName=Airlog {#AppVersion}
AppPublisher=Airlog
VersionInfoVersion={#AppVersion}
; Must match INSTALL_DIR in airlog\winservice.py
DefaultDirName={autopf}\Airlog
DisableDirPage=yes
DefaultGroupName=Airlog
DisableProgramGroupPage=yes
UninstallDisplayName=Airlog
UninstallDisplayIcon={app}\Airlog.exe
SetupIconFile=airlog.ico
OutputDir=..\dist
OutputBaseFilename=Airlog-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
; A Windows service needs an all-users, admin install.
PrivilegesRequired=admin
CloseApplications=yes
; Always keep a log (%TEMP%\Setup Log <date> #nnn.txt): what was running, what was closed, what was in use.
SetupLogging=yes

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[InstallDelete]
; Shortcuts made by a manual "Airlog.exe --install-service"; Setup makes its own below.
Type: files; Name: "{commonprograms}\Airlog.lnk"
Type: files; Name: "{commondesktop}\Airlog.lnk"
; The classic desktop window was removed in 1.6.17: its shortcut from older versions.
Type: files; Name: "{group}\Airlog (classic desktop window).lnk"

[Files]
Source: "..\dist\Airlog\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\Airlog"; Filename: "{app}\Airlog.exe"; Comment: "Open the Airlog recorder"
Name: "{group}\Airlog service log"; Filename: "{commonappdata}\Airlog\logs\service.log"
Name: "{group}\Uninstall Airlog"; Filename: "{uninstallexe}"
Name: "{commondesktop}\Airlog"; Filename: "{app}\Airlog.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Airlog.exe"; Description: "Open Airlog"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{app}\Airlog.exe"; Parameters: "--uninstall-service"; RunOnceId: "RemoveService"; Flags: waituntilterminated

[UninstallDelete]
; Anything a manual install copied in that Setup didn't. Settings and recordings live elsewhere and are kept.
Type: filesandordirs; Name: "{app}"

[Messages]
FinishedLabel=Airlog is installed and the Airlog Recorder service is running. It records in the background from startup, whether or not the Airlog window is open.%n%nOther computers on your network can use http://<this-pc>:8080/

[Code]
// Setup runs no PowerShell and never waits without a limit: antivirus software (AVG, Avast) can hold a
// hidden PowerShell script or an unfamiliar exe while it checks it, and an endless silent wait looked
// like Setup had hung. Stopping uses sc.exe, WMI and taskkill; installing the service runs Airlog.exe
// without waiting on it, and this page says what's happening while Setup watches for it to finish.

const
  ServiceName = 'AirlogRecorder';
  StepMs = 250;

var
  WorkPage: TOutputProgressWizardPage;

// Real time, not loop counts: each WMI process listing takes a second or two.
function GetTickCount: DWord; external 'GetTickCount@kernel32.dll stdcall';

function SecondsSince(Start: DWord): Integer;
begin
  Result := (GetTickCount - Start) div 1000;
end;

procedure InitializeWizard;
begin
  WorkPage := CreateOutputProgressPage('Airlog Recorder service', '');
end;

// Updating the page also keeps the window responsive.
procedure Tick(N: Integer);
begin
  WorkPage.SetProgress(N mod 41, 40);
end;

function Wmi: Variant;
var
  Locator: Variant;
begin
  Locator := CreateOleObject('WbemScripting.SWbemLocator');
  Result := Locator.ConnectServer('.', 'root\CIMV2');
end;

procedure KillTree(Pid: Integer; const What: String);
var
  Code: Integer;
begin
  Log(Format('Closing %s (%d) and anything it started', [What, Pid]));
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /PID ' + IntToStr(Pid), '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

// The recorder service's process, if it's still running (0 if not). Found from the service itself, so it
// doesn't depend on being able to read the process's path.
function ServicePid: Integer;
var
  Svc, Svcs, S: Variant;
begin
  Result := 0;
  try
    Svc := Wmi;
    Svcs := Svc.ExecQuery('SELECT ProcessId FROM Win32_Service WHERE Name=''' + ServiceName + '''');
    if Svcs.Count > 0 then
    begin
      S := Svcs.ItemIndex(0);
      if not VarIsNull(S.ProcessId) then
        Result := S.ProcessId;
    end;
  except
    Log('Could not query the service: ' + GetExceptionMessage);
  end;
end;

// Processes running from the install folder (only those whose command line contains Match, if given).
// Kill: close them too. A process whose path Windows won't show is counted if it's called Airlog.exe.
function FromApp(const Match: String; Kill: Boolean): Integer;
var
  Svc, Procs, P: Variant;
  I, Pid: Integer;
  Prefix, Path, Cmd: String;
begin
  Result := 0;
  Prefix := Lowercase(AddBackslash(ExpandConstant('{app}')));
  try
    Svc := Wmi;
    Procs := Svc.ExecQuery('SELECT ProcessId, Name, ExecutablePath, CommandLine FROM Win32_Process');
    for I := 0 to Procs.Count - 1 do
    begin
      P := Procs.ItemIndex(I);
      if VarIsNull(P.ExecutablePath) then
      begin
        if VarIsNull(P.Name) then
          Continue;
        Path := P.Name;
        if CompareText(Path, 'Airlog.exe') <> 0 then
          Continue;
      end
      else
      begin
        Path := P.ExecutablePath;
        if Pos(Prefix, Lowercase(Path)) <> 1 then
          Continue;
      end;
      if Match <> '' then
      begin
        if VarIsNull(P.CommandLine) then
          Continue;
        Cmd := P.CommandLine;
        if Pos(Lowercase(Match), Lowercase(Cmd)) = 0 then
          Continue;
      end;
      Result := Result + 1;
      if Kill then
      begin
        Pid := P.ProcessId;
        KillTree(Pid, Path);
      end;
    end;
  except
    Log('Could not list processes: ' + GetExceptionMessage);
  end;
end;

var
  MovedCount: Integer;

// Remove the previous version's program files before the new ones are copied. A file that can't be
// deleted because something still has it open (antivirus scanning it, a process Setup couldn't close) is
// renamed into _old instead: Windows allows renaming a DLL that's in use, so the new copy can go in
// without the "DeleteFile failed; code 5" prompt. _old is emptied on the next upgrade or uninstall.
procedure ClearFolder(const Dir, Trash: String);
var
  F: TFindRec;
  P, Dest: String;
begin
  if not FindFirst(Dir + '\*', F) then
    Exit;
  try
    repeat
      if (F.Name = '.') or (F.Name = '..') then
        Continue;
      P := Dir + '\' + F.Name;
      if (F.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
      begin
        if CompareText(P, Trash) = 0 then
          Continue;
        ClearFolder(P, Trash);
        RemoveDir(P);
      end
      else if (CompareText(Copy(F.Name, 1, 5), 'unins') = 0) and (CompareText(Dir, ExpandConstant('{app}')) = 0) then
        Continue                                   // the uninstaller and its log: Setup updates them
      else if not DeleteFile(P) then
      begin
        ForceDirectories(Trash);
        MovedCount := MovedCount + 1;
        Dest := Trash + '\' + IntToStr(GetTickCount) + '-' + IntToStr(MovedCount) + '-' + F.Name;
        if RenameFile(P, Dest) then
          Log('In use, moved aside: ' + P)
        else
          Log('In use and could not be moved aside: ' + P);
      end;
    until not FindNext(F);
  finally
    FindClose(F);
  end;
end;

// Upgrade: stop the service and wait (up to 20 s) until it and everything running from the install folder
// have gone, then close whatever is left, so no file is locked. The service can report "stopped" before
// its process has exited, and an archive encoder may still be finishing its file.
function StillRunning: Boolean;
begin
  Result := (ServicePid <> 0) or (FromApp('', False) > 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code, I, Pid: Integer;
  Start: DWord;
  Trash: String;
begin
  Result := '';
  WorkPage.SetText('Stopping the Airlog Recorder service...', '');
  Tick(0);
  WorkPage.Show;
  try
    Exec(ExpandConstant('{sys}\sc.exe'), 'stop ' + ServiceName, '', SW_HIDE, ewWaitUntilTerminated, Code);
    I := 0;
    Start := GetTickCount;
    while (SecondsSince(Start) < 20) and StillRunning do
    begin
      Sleep(StepMs);
      I := I + 1;
      Tick(I);
    end;
    if StillRunning then
    begin
      WorkPage.SetText('Closing what is still running from the Airlog folder...', '');
      Pid := ServicePid;
      if Pid <> 0 then
        KillTree(Pid, 'the Airlog Recorder service');
      FromApp('', True);
      Sleep(1500);
      if StillRunning then
        Log('Still running after closing: Setup carries on and moves aside any file in use');
    end;
    if DirExists(ExpandConstant('{app}')) then
    begin
      WorkPage.SetText('Removing the previous version...', '');
      Trash := ExpandConstant('{app}\_old');
      DelTree(Trash, True, True, True);              // what an earlier upgrade moved aside, if it's free now
      MovedCount := 0;
      ClearFolder(ExpandConstant('{app}'), Trash);
      if MovedCount > 0 then
        Log(Format('%d file(s) were in use and were moved aside to %s', [MovedCount, Trash]));
    end;
  finally
    WorkPage.Hide;
  end;
end;

// Register (or re-register) and start the service once the files are in place. Airlog.exe writes
// install.result (its exit code) when it's done; install.log has the details.
function InstallService: String;
var
  Code, I, LastCheck: Integer;
  ResultFile: String;
  Res: AnsiString;
  Warned, TimedOut: Boolean;
  Start: DWord;
begin
  Result := '';
  ResultFile := ExpandConstant('{commonappdata}\Airlog\logs\install.result');
  DeleteFile(ResultFile);
  WorkPage.SetText('Installing and starting the Airlog Recorder service...', '');
  Tick(0);
  WorkPage.Show;
  try
    if not Exec(ExpandConstant('{app}\Airlog.exe'), '--install-service --no-shortcuts', '', SW_HIDE,
                ewNoWait, Code) then
    begin
      Result := 'Windows could not run Airlog.exe: ' + SysErrorMessage(Code);
      Exit;
    end;
    I := 0;
    LastCheck := 0;
    Warned := False;
    TimedOut := False;
    Start := GetTickCount;
    while not FileExists(ResultFile) do
    begin
      if SecondsSince(Start) >= 300 then     // 5 minutes
      begin
        TimedOut := True;
        Break;
      end;
      Sleep(StepMs);
      I := I + 1;
      Tick(I);
      if (not Warned) and (SecondsSince(Start) >= 15) then
      begin
        WorkPage.SetText('Still installing the Airlog Recorder service...',
                         'If antivirus software is checking Airlog.exe, allow it to run.');
        Warned := True;
      end;
      // Every 5 s after the first 10: did it stop without finishing (blocked or killed)?
      if (SecondsSince(Start) >= 10) and (SecondsSince(Start) - LastCheck >= 5) then
      begin
        LastCheck := SecondsSince(Start);
        if (FromApp('--install-service', False) = 0) and not FileExists(ResultFile) then
          Break;
      end;
    end;
    if FileExists(ResultFile) then
    begin
      LoadStringFromFile(ResultFile, Res);
      if Trim(String(Res)) <> '0' then
        Result := 'Airlog.exe reported an error.';
    end
    else if TimedOut then
      Result := 'Airlog.exe was still going after 5 minutes.'
    else
      Result := 'Airlog.exe stopped before finishing (antivirus software may have blocked it).';
  finally
    WorkPage.Hide;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Failed: String;
begin
  if CurStep = ssPostInstall then
  begin
    Failed := InstallService;
    if Failed = '' then
      Log('Airlog Recorder service installed and running')
    else
    begin
      Log('Airlog Recorder service install failed: ' + Failed);
      SuppressibleMsgBox('The Airlog Recorder service could not be installed or started.' + #13#10#13#10 +
                         Failed + #13#10#13#10 +
                         'Details: ' + ExpandConstant('{commonappdata}\Airlog\logs\install.log') + #13#10#13#10 +
                         'If antivirus software blocked Airlog, allow it, then run Setup again.',
                         mbError, MB_OK, IDOK);
    end;
  end;
end;
