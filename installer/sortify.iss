; ============================================================================
; Sortify AI Assistant - Inno Setup 安裝腳本
; 請透過 installer\build.ps1 建置（會先準備 StageDir 並傳入參數）
; 需要 Inno Setup 6.3 以上
; ============================================================================

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef StageDir
  #define StageDir "build\stage"
#endif
#ifndef OutputDir
  #define OutputDir "output"
#endif

#define AppName "Sortify AI Assistant"
#define AppPort "8000"
#define MongoPort "27027"
#define PS "{sys}\WindowsPowerShell\v1.0\powershell.exe"
#define PSArgs "-NoProfile -ExecutionPolicy Bypass -File"

[Setup]
AppId={{7D3C2E7A-5B8F-4C2B-9A41-3F6E1C9D8B20}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Sortify
DefaultDirName={localappdata}\Programs\Sortify
DefaultGroupName=Sortify
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=SortifySetup-{#AppVersion}
SetupIconFile={#StageDir}\sortify.ico
UninstallDisplayIcon={app}\sortify.ico
LicenseFile={#StageDir}\LICENSE.txt
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Python 依賴（PyTorch 等）於安裝時下載，約需 6 GB 空間
ExtraDiskSpaceRequired=6442450944
CloseApplications=no

[Languages]
#if FileExists(SourcePath + "languages\ChineseTraditional.isl")
Name: "zh_TW"; MessagesFile: "languages\ChineseTraditional.isl"
#elif FileExists(CompilerPath + "Languages\ChineseTraditional.isl")
Name: "zh_TW"; MessagesFile: "compiler:Languages\ChineseTraditional.isl"
#endif
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "建立桌面捷徑"; GroupDescription: "其他選項:"

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Sortify"; Filename: "{#PS}"; Parameters: "{#PSArgs} ""{app}\scripts\start-sortify.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\sortify.ico"
Name: "{group}\停止 Sortify"; Filename: "{#PS}"; Parameters: "{#PSArgs} ""{app}\scripts\stop-sortify.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\sortify.ico"
Name: "{group}\Sortify 修復安裝"; Filename: "{#PS}"; Parameters: "{#PSArgs} ""{app}\scripts\post-install.ps1"" -Port {#AppPort} -MongoPort {#MongoPort} -Pause"; WorkingDir: "{app}"; IconFilename: "{app}\sortify.ico"
Name: "{group}\Sortify 資料與記錄檔"; Filename: "{localappdata}\Sortify"
Name: "{group}\解除安裝 Sortify"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Sortify"; Filename: "{#PS}"; Parameters: "{#PSArgs} ""{app}\scripts\start-sortify.ps1"""; WorkingDir: "{app}"; IconFilename: "{app}\sortify.ico"; Tasks: desktopicon

[Run]
Filename: "{#PS}"; Parameters: "{#PSArgs} ""{app}\scripts\start-sortify.ps1"""; Description: "立即啟動 Sortify"; Flags: postinstall nowait skipifsilent; Check: PostInstallSucceeded

[UninstallDelete]
; 安裝時產生的 Python、虛擬環境、快取與 .env
Type: filesandordirs; Name: "{app}"

[Code]
var
  ApiKeyPage: TInputQueryWizardPage;
  PostInstallOk: Boolean;

function PSExe: String;
begin
  Result := ExpandConstant('{#PS}');
end;

procedure RunScriptHidden(const Script, Args: String);
var
  ResultCode: Integer;
begin
  if FileExists(Script) then
    Exec(PSExe, '{#PSArgs} "' + Script + '" ' + Args, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure InitializeWizard;
begin
  ApiKeyPage := CreateInputQueryPage(wpSelectDir,
    'AI 服務設定',
    '設定 Google Gemini API Key',
    'Sortify 的 AI 分析與問答功能需要 Google Gemini API Key。' + #13#10 +
    '取得方式：https://aistudio.google.com/app/apikey' + #13#10#13#10 +
    '可先留空，之後再編輯安裝目錄下的 backend\.env（升級安裝時留空會保留原設定）。');
  ApiKeyPage.Add('Gemini API Key:', False);
  PostInstallOk := False;
end;

function PostInstallSucceeded: Boolean;
begin
  Result := PostInstallOk;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  KeyFile, Args: String;
begin
  if CurStep = ssInstall then
  begin
    { 升級時先停止正在執行的 Sortify }
    RunScriptHidden(ExpandConstant('{app}\scripts\stop-sortify.ps1'), '-Quiet');
  end
  else if CurStep = ssPostInstall then
  begin
    KeyFile := ExpandConstant('{tmp}\gemini_key.txt');
    SaveStringToFile(KeyFile, Trim(ApiKeyPage.Values[0]), False);
    Args := '{#PSArgs} "' + ExpandConstant('{app}\scripts\post-install.ps1') + '"' +
            ' -KeyFile "' + KeyFile + '" -Port {#AppPort} -MongoPort {#MongoPort}';

    WizardForm.StatusLabel.Caption := '正在下載並安裝 Python 依賴（可能需要 10~30 分鐘），請查看彈出的視窗…';
    WizardForm.ProgressGauge.Style := npbstMarquee;
    try
      if Exec(PSExe, Args, ExpandConstant('{app}'), SW_SHOW, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
        PostInstallOk := True
      else
        MsgBox('Python 依賴安裝未完成（代碼 ' + IntToStr(ResultCode) + '）。' + #13#10#13#10 +
               '請確認網路連線後，從開始功能表執行「Sortify 修復安裝」。' + #13#10 +
               '記錄檔：' + ExpandConstant('{localappdata}\Sortify\logs\install.log'),
               mbError, MB_OK);
    finally
      WizardForm.ProgressGauge.Style := npbstNormal;
      DeleteFile(KeyFile);
    end;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if CurUninstallStep = usUninstall then
    RunScriptHidden(ExpandConstant('{app}\scripts\stop-sortify.ps1'), '-Quiet')
  else if CurUninstallStep = usPostUninstall then
  begin
    DataDir := ExpandConstant('{localappdata}\Sortify');
    if DirExists(DataDir) and not UninstallSilent then
      if MsgBox('是否一併刪除 Sortify 的使用者資料？' + #13#10 +
                '（資料庫、上傳的文件、向量索引與記錄檔）' + #13#10#13#10 + DataDir,
                mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
        DelTree(DataDir, True, True, True);
  end;
end;
