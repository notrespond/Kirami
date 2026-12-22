; Kirami Windows installer (Inno Setup 6)
; AppVersion is injected by scripts/build_installer.ps1:
;   ISCC.exe /DAppVersion=1.2.3 installer\kirami.iss
; The complete Simplified Chinese language file is bundled in
; installer\Languages\ChineseSimplified.isl. Both this script and the language
; file are stored as UTF-8 with BOM.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

#ifndef OutputDir
  #define OutputDir "{#SourcePath}\..\dist"
#endif

#define AppName "Kirami"
#define AppExe "Kirami.exe"
#define AppPublisher "Kirami"
#define AppMutexName "Kirami_SingleInstance_Mutex"
#define ReleaseDir "..\build\windows\x64\runner\Release"

[Setup]
; Fixed AppId: upgrades replace the same uninstall entry.
AppId={{5E9C1B6A-3D4F-4A7B-9C21-8F6D2B0E4A73}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppVersion}
VersionInfoDescription={#AppName} installer
; Keep the legacy program folder and AppId so in-place upgrades and the
; exe-adjacent KiramiData fallback remain compatible. The executable and all
; visible shortcuts are Kirami.
DefaultDirName={autopf}\Kirami
DefaultGroupName={#AppName}
DisableDirPage=no
DisableWelcomePage=yes
DirExistsWarning=no
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
UsePreviousAppDir=yes
ShowLanguageDialog=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes
WizardStyle=modern dynamic
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
OutputDir={#OutputDir}
OutputBaseFilename={#AppName}-Setup-{#AppVersion}-x64
; Detect the running client (native runner creates this named mutex) and let
; Restart Manager close/restart it around the in-place upgrade.
AppMutex={#AppMutexName}
CloseApplications=yes
RestartApplications=yes
CloseApplicationsFilter=*.exe,*.dll
SetupLogging=yes

[Languages]
Name: "chinesesimplified"; MessagesFile: "Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式(&D)"; GroupDescription: "附加快捷方式："; Flags: checkedonce

[Files]
Source: "folder_picker.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "smoke-temp\*,*.pdb,KiramiData\*,BiliPureData\*,kirami-asr*,onnxruntime*.dll,sherpa-onnx*.dll,*.onnx,ggml*.dll,*.gguf,fsmn-vad*,silero*,plugins\*,models\zh_en\*,models\multi\*"

[InstallDelete]
; Remove the legacy PiliPala shortcuts on a per-user upgrade. A previous
; all-users install must be uninstalled first (the new per-user setup cannot
; delete its shortcuts).
Type: files; Name: "{autodesktop}\PiliPala.lnk"
Type: filesandordirs; Name: "{autoprograms}\PiliPala"
; Avoid leaving both runners after an in-place upgrade.
Type: files; Name: "{app}\PiliPala.exe"

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\卸载 {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "安装完成后运行 {#AppName}"; Flags: nowait postinstall skipifsilent

[Code]
function NearestExistingDir(Dir: String): String;
var
  Current: String;
  Parent: String;
begin
  Current := Trim(Dir);
  while (Current <> '') and (not DirExists(Current)) do
  begin
    Parent := ExtractFileDir(RemoveBackslashUnlessRoot(Current));
    if (Parent = '') or (CompareText(Parent, Current) = 0) then
      break;
    Current := Parent;
  end;
  if DirExists(Current) then
    Result := Current
  else
    Result := ExpandConstant('{autopf}');
end;

function NormalizeInstallDir(Dir: String): String;
var
  Clean: String;
  Leaf: String;
begin
  Clean := RemoveBackslashUnlessRoot(Trim(Dir));
  if Clean = '' then
  begin
    Result := ExpandConstant('{autopf}\Kirami');
    exit;
  end;
  Leaf := ExtractFileName(Clean);
  if (CompareText(Leaf, 'Kirami') = 0) or
     (CompareText(Leaf, 'PiliPala') = 0) or
     FileExists(AddBackslash(Clean) + '{#AppExe}') then
    Result := Clean
  else
    Result := AddBackslash(Clean) + 'Kirami';
end;

procedure OnDirBrowseClick(Sender: TObject);
var
  ExePath: String;
  OutFile: String;
  Params: String;
  ResultCode: Integer;
  RawBytes: AnsiString;
  Picked: String;
begin
  ExtractTemporaryFile('folder_picker.exe');
  ExePath := ExpandConstant('{tmp}\folder_picker.exe');
  OutFile := ExpandConstant('{tmp}\folder_picker_result.txt');
  DeleteFile(OutFile);
  Params := IntToStr(WizardForm.Handle) + ' "' + OutFile + '" "' +
    NearestExistingDir(WizardForm.DirEdit.Text) + '"';
  if Exec(ExePath, Params, '', SW_SHOW, ewWaitUntilTerminated, ResultCode) and
     (ResultCode = 0) and
     LoadStringFromFile(OutFile, RawBytes) then
  begin
    Picked := Trim(UTF8Decode(RawBytes));
    if Picked <> '' then
      WizardForm.DirEdit.Text := NormalizeInstallDir(Picked);
  end;
  DeleteFile(OutFile);
end;

procedure InitializeWizard;
begin
  WizardForm.DirBrowseButton.OnClick := @OnDirBrowseClick;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  if CurPageID = wpSelectDir then
    WizardForm.DirEdit.Text := NormalizeInstallDir(WizardForm.DirEdit.Text);
  Result := True;
end;

{ Quote a single-quoted PowerShell literal safely, including embedded quotes. }
function PSQuote(const S: String): String;
var
  Escaped: String;
begin
  Escaped := S;
  StringChangeEx(Escaped, #39, #39#39, True);
  Result := #39 + Escaped + #39;
end;

{ Inno Setup's Restart Manager based CloseApplications covers upgrades, but not
  the uninstaller. Close only processes belonging to this installation/data
  tree before uninstall files and user data are removed; WebView2 is shared, so
  it is matched by its user-data-dir command line instead of by image name. }
procedure CloseKiramiProcesses;
var
  Script: String;
  AppDir: String;
  RoamingDir: String;
  LocalDir: String;
  ResultCode: Integer;
begin
  AppDir := AddBackslash(ExpandConstant('{app}'));
  RoamingDir := AddBackslash(ExpandConstant('{userappdata}\com.bilipure'));
  LocalDir := AddBackslash(ExpandConstant('{localappdata}\com.bilipure'));
  Script :=
    '$ErrorActionPreference = ' + PSQuote('SilentlyContinue') + '; ' +
    '$app = ' + PSQuote(AppDir) + '; ' +
    '$roaming = ' + PSQuote(RoamingDir) + '; ' +
    '$local = ' + PSQuote(LocalDir) + '; ' +
    'Get-CimInstance Win32_Process | Where-Object { ' +
      '($_.Name -ieq ' + PSQuote('Kirami.exe') + ' -and $_.ExecutablePath -and ' +
        '$_.ExecutablePath.StartsWith($app, [System.StringComparison]::OrdinalIgnoreCase)) -or ' +
      '($_.Name -ieq ' + PSQuote('kirami-asr.exe') + ' -and $_.ExecutablePath -and (' +
        '$_.ExecutablePath.StartsWith($app, [System.StringComparison]::OrdinalIgnoreCase) -or ' +
        '$_.ExecutablePath.StartsWith($roaming, [System.StringComparison]::OrdinalIgnoreCase))) -or ' +
      '($_.Name -ieq ' + PSQuote('kirami-asr-sensevoice.exe') + ' -and $_.ExecutablePath -and (' +
        '$_.ExecutablePath.StartsWith($app, [System.StringComparison]::OrdinalIgnoreCase) -or ' +
        '$_.ExecutablePath.StartsWith($roaming, [System.StringComparison]::OrdinalIgnoreCase))) -or ' +
      '($_.Name -ieq ' + PSQuote('msedgewebview2.exe') + ' -and $_.CommandLine -and (' +
        '$_.CommandLine.IndexOf($roaming, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or ' +
        '$_.CommandLine.IndexOf($local, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) ' +
    '} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; ' +
    'Start-Sleep -Milliseconds 400';
  if Exec('powershell.exe',
          '-NoProfile -ExecutionPolicy Bypass -Command "' + Script + '"',
          '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    Log('Uninstall process cleanup completed (exit=' + IntToStr(ResultCode) + ').')
  else
  begin
    Log('PowerShell unavailable; falling back to taskkill for Kirami processes.');
    Exec('taskkill.exe', '/IM Kirami.exe /T /F', '', SW_HIDE,
         ewWaitUntilTerminated, ResultCode);
    Exec('taskkill.exe', '/IM kirami-asr.exe /T /F', '', SW_HIDE,
         ewWaitUntilTerminated, ResultCode);
    Exec('taskkill.exe', '/IM kirami-asr-sensevoice.exe /T /F', '', SW_HIDE,
         ewWaitUntilTerminated, ResultCode);
  end;
end;

function ExistingDataPaths: String;
var
  Paths: String;
begin
  Paths := '';
  if DirExists(ExpandConstant('{userappdata}\com.bilipure')) then
    Paths := Paths + #13#10 + '  ' + ExpandConstant('{userappdata}\com.bilipure');
  if DirExists(ExpandConstant('{localappdata}\com.bilipure')) then
    Paths := Paths + #13#10 + '  ' + ExpandConstant('{localappdata}\com.bilipure');
  if DirExists(ExpandConstant('{app}\KiramiData')) then
    Paths := Paths + #13#10 + '  ' + ExpandConstant('{app}\KiramiData');
  Result := Paths;
end;

function AnyUserDataExists: Boolean;
begin
  Result :=
    DirExists(ExpandConstant('{userappdata}\com.bilipure')) or
    DirExists(ExpandConstant('{localappdata}\com.bilipure')) or
    DirExists(ExpandConstant('{app}\KiramiData'));
end;

function HasPurgeArgument: Boolean;
var
  I: Integer;
  Arg: String;
begin
  Result := False;
  for I := 1 to ParamCount do
  begin
    Arg := Trim(ParamStr(I));
    if CompareText(Arg, '/PURGE') = 0 then
    begin
      Result := True;
      exit;
    end;
  end;
end;

function ConfirmPurgeUserData: Boolean;
var
  Paths: String;
  Prompt: String;
begin
  Paths := ExistingDataPaths;
  Prompt :=
    '是否同时删除 Kirami 的全部本地用户数据？' + #13#10#13#10 +
    '将删除：登录状态、观看历史、配置、缓存、离线字幕插件及本地下载内容。' + #13#10 +
    '以下目录将被彻底删除（无法恢复）：' + Paths + #13#10#13#10 +
    '默认选择“否”将保留这些数据。';
  Result := MsgBox(Prompt, mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
end;

procedure RemoveUserData;
var
  UserDir: String;
  LocalDir: String;
  AppDataDir: String;
  UserExisted: Boolean;
  LocalExisted: Boolean;
  AppDataExisted: Boolean;
  Residual: String;
  Message: String;
begin
  UserDir := ExpandConstant('{userappdata}\com.bilipure');
  LocalDir := ExpandConstant('{localappdata}\com.bilipure');
  AppDataDir := ExpandConstant('{app}\KiramiData');
  UserExisted := DirExists(UserDir);
  LocalExisted := DirExists(LocalDir);
  AppDataExisted := DirExists(AppDataDir);

  if UserExisted and not DelTree(UserDir, True, True, True) then
    Log('DelTree failed: ' + UserDir);
  if LocalExisted and not DelTree(LocalDir, True, True, True) then
    Log('DelTree failed: ' + LocalDir);
  if AppDataExisted and not DelTree(AppDataDir, True, True, True) then
    Log('DelTree failed: ' + AppDataDir);

  Residual := '';
  if UserExisted and (DirExists(UserDir) or FileExists(UserDir)) then
    Residual := Residual + #13#10 + '  ' + UserDir;
  if LocalExisted and (DirExists(LocalDir) or FileExists(LocalDir)) then
    Residual := Residual + #13#10 + '  ' + LocalDir;
  if AppDataExisted and (DirExists(AppDataDir) or FileExists(AppDataDir)) then
    Residual := Residual + #13#10 + '  ' + AppDataDir;

  if Residual <> '' then
  begin
    Message :=
      '以下本地用户数据未能完全删除（可能仍被其他进程占用）：' + Residual + #13#10#13#10 +
      '请关闭占用这些目录的程序后，手动删除上述路径。';
    Log('Residual user data after DelTree:' + Residual);
    MsgBox(Message, mbError, MB_OK);
  end
  else
    Log('All requested Kirami user data directories were removed.');
end;

{ Preserve user data by default. Interactive uninstall prompts once for all
  three data roots with default focus on "No"; silent uninstall keeps data
  unless the caller explicitly passes /PURGE. }
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    CloseKiramiProcesses
  else if CurUninstallStep = usPostUninstall then
  begin
    if not AnyUserDataExists then
      exit;
    if UninstallSilent then
    begin
      if HasPurgeArgument then
        RemoveUserData
      else
        Log('Silent uninstall without /PURGE: preserving local user data.');
    end
    else if ConfirmPurgeUserData then
      RemoveUserData;
  end;
end;

{ Data cleanup happens in usPostUninstall, after Inno's own empty-directory
  sweep. Remove the now-empty installation folder if nothing else remains
  there; RemoveDir is a no-op when user data or unrelated files were kept. }
procedure DeinitializeUninstall;
begin
  RemoveDir(ExpandConstant('{app}'));
end;
