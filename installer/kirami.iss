; Kirami Windows installer (Inno Setup 6)
; AppVersion is injected by scripts/build_installer.ps1:
;   ISCC.exe /DAppVersion=1.2.3 installer\kirami.iss
; The complete Simplified Chinese language file is bundled in
; installer\Languages\ChineseSimplified.isl. Both this script and the language
; file are stored as UTF-8 with BOM.

#ifndef AppVersion
  #define AppVersion "0.0.0"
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
OutputDir={#SourcePath}\..\dist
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
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "smoke-temp\*,*.pdb,KiramiData\*,BiliPureData\*"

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

{ Preserve user data by default. The prompt defaults to "No"; only remove the
  Roaming profile and the exe-adjacent fallback when explicitly confirmed. }
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    DataDir := ExpandConstant('{userappdata}\com.bilipure\Kirami');
    if DirExists(DataDir) then
      if MsgBox('是否同时删除 Kirami 的用户数据（设置、登录态、观看历史）？' + #13#10 +
                DataDir, mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
        DelTree(DataDir, True, True, True);

    DataDir := ExpandConstant('{app}\KiramiData');
    if DirExists(DataDir) then
      if MsgBox('是否同时删除安装目录中的本地数据？' + #13#10 +
                DataDir, mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
        DelTree(DataDir, True, True, True);
  end;
end;
