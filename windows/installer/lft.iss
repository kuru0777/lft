; LFT Windows kurulumu. tool/release.ps1 derler; elle: ISCC.exe windows\installer\lft.iss

#define Root "..\.."
#define Build Root + "\build\windows\x64\runner\Release"
#define Version GetVersionNumbersString(Build + "\lft.exe")
#ifndef VCRedist
  #error VCRedist tanımlı değil. tool\release.ps1 kullan ya da /DVCRedist=<...\Microsoft.VC143.CRT> ver.
#endif

[Setup]
AppId={{7D1B6C52-0C6E-4B0B-9C55-5B0D0E9B7F31}
AppName=LFT
AppVersion={#Version}
AppVerName=LFT
AppPublisher=LFT
VersionInfoVersion={#Version}
DefaultDirName={autopf}\LFT
DisableProgramGroupPage=yes
; Yönetici izniyle kurulan program, her kullanıcının değiştirebildiği bir klasöre konmasın.
DisableDirPage=yes
; Güvenlik duvarı izni kurulumda verildiği için yönetici onayı gerekir.
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
AppMutex=LFT_SingleInstance
OutputDir={#Root}\dist
OutputBaseFilename=LFT-Kurulum
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern dynamic windows11
SetupIconFile={#Root}\windows\runner\resources\app_icon.ico
WizardImageFile=wizard.png
WizardSmallImageFile=wizard-small.png
UninstallDisplayIcon={app}\lft.exe
UninstallDisplayName=LFT

[Languages]
; Windows'un dili Türkçeyse Türkçe, değilse ilk sıradaki kullanılır.
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"

[CustomMessages]
en.ShareTask=Add LFT to the Windows Share window. For this, LFT's certificate is trusted on this computer.
tr.ShareTask=Windows'un Paylaş penceresine ekle. Bunun için LFT'nin sertifikası bu bilgisayarda güvenilir sayılır.
en.Firewall=Adding the firewall rule...
tr.Firewall=Güvenlik duvarı izni ekleniyor...
en.ShareFailed=LFT is installed but could not be added to the Windows Share window. Everything else works. Details: %TEMP%\LFT-Paylas.log
tr.ShareFailed=LFT kuruldu ama Windows'un Paylaş penceresine eklenemedi. Uygulamanın geri kalanı çalışır. Ayrıntı: %TEMP%\LFT-Paylas.log
en.DeleteSettings=Delete LFT's settings and identity on this computer for all users?%n%nChoose No if you will install it again: known devices and settings are kept. Received files stay in place either way.
tr.DeleteSettings=LFT'nin bu bilgisayardaki ayarları ve kimliği bütün kullanıcılar için silinsin mi?%n%nYeniden kuracaksan Hayır'ı seç: tanıdığı cihazlar ve ayarlar kalır. Alınan dosyalar her durumda yerinde kalır.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"
; Windows orada yalnızca imzasına güvendiği paketleri gösterir (bkz. tool/share_package.ps1).
Name: "share"; Description: "{cm:ShareTask}"; MinVersion: 10.0.19041

[InstallDelete]
; Eski sürümden kalan, artık kullanılmayan dosyalar birikmesin.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "{#Build}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
Source: "{#Root}\build\share\*"; DestDir: "{app}\share"; Flags: ignoreversion
Source: "{#Root}\windows\share\*.png"; DestDir: "{app}\share"; Flags: ignoreversion
Source: "{#Root}\windows\share\setup.ps1"; DestDir: "{app}\share"; Flags: ignoreversion
; Temiz bir Windows'ta bulunmayan C++ çalışma zamanı
Source: "{#VCRedist}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#VCRedist}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#VCRedist}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\LFT"; Filename: "{app}\lft.exe"
Name: "{autodesktop}\LFT"; Filename: "{app}\lft.exe"; Tasks: desktopicon

[Run]
; Yalnızca aynı ağdaki cihazlara izin verir. Önce silmek, güncellemede kuralın çoğalmasını önler.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=all dir=in program=""{app}\lft.exe"""; Flags: runhidden
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=LFT dir=in action=allow profile=any remoteip=localsubnet program=""{app}\lft.exe"""; Flags: runhidden; StatusMsg: "{cm:Firewall}"
Filename: "{app}\lft.exe"; Description: "{cm:LaunchProgram,LFT}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=all dir=in program=""{app}\lft.exe"""; Flags: runhidden; RunOnceId: "Firewall"
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\share\setup.ps1"" -Remove"; Flags: runhidden; RunOnceId: "Share"

[Code]
{ LFT penceresi kapalıyken saatin yanında çalışıyor olabilir. Kullanıcıya kapattırmak yerine
  uygulamadan kapanmasını isteriz; kapanmazsa AppMutex uyarısı devreye girer. }
procedure CloseRunningApp;
var
  Window: HWND;
  Attempt: Integer;
begin
  Window := FindWindowByClassName('LFT_WINDOW');
  if Window = 0 then Exit;
  PostMessage(Window, RegisterWindowMessage('LFT_QUIT'), 0, 0);
  for Attempt := 1 to 50 do begin
    if not CheckForMutexes('LFT_SingleInstance') then Exit;
    Sleep(100);
  end;
end;

{ Adımlar için bkz. windows\share\setup.ps1 }
function SetUpShare(const Step: String; const AsUser: Boolean): Boolean;
var
  Shell, Parameters: String;
  Code: Integer;
begin
  Shell := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'
    + ExpandConstant('{app}\share\setup.ps1') + '" ' + Step;
  if AsUser then
    Result := ExecAsOriginalUser(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, Code)
  else
    Result := Exec(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, Code);
  Result := Result and (Code = 0);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep <> ssPostInstall then Exit;
  if WizardIsTaskSelected('share') then
    if SetUpShare('-Trust', False) and SetUpShare('-Register', True) then Exit;
  { Paket yoksa sertifikaya güvenmek için de neden yok. }
  SetUpShare('-Remove', False);
  if WizardIsTaskSelected('share') then
    SuppressibleMsgBox(CustomMessage('ShareFailed'), mbInformation, MB_OK, IDOK);
end;

function InitializeSetup: Boolean;
begin
  CloseRunningApp;
  Result := True;
end;

{ Kaldırmayı onaylayan yönetici hesabı, LFT'yi kullanan hesap olmayabilir. Bu yüzden kullanıcıya
  özel ne varsa bütün hesaplarda aranır. Anahtarları uygulama yazar (shell.cpp, win32_window.cpp). }
procedure DeleteUserKeys;
var
  Users: TArrayOfString;
  Software: String;
  I: Integer;
begin
  if not RegGetSubkeyNames(HKEY_USERS, '', Users) then Exit;
  for I := 0 to GetArrayLength(Users) - 1 do begin
    Software := Users[I] + '\Software\';
    RegDeleteValue(HKEY_USERS, Software + 'Microsoft\Windows\CurrentVersion\Run', 'LFT');
    RegDeleteValue(HKEY_USERS, Software + 'Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'LFT');
    RegDeleteKeyIncludingSubkeys(HKEY_USERS, Software + 'Classes\*\shell\LFT');
    RegDeleteKeyIncludingSubkeys(HKEY_USERS, Software + 'Classes\*\shell\LFTQuick');
    RegDeleteKeyIncludingSubkeys(HKEY_USERS, Software + 'Classes\Directory\shell\LFT');
    RegDeleteKeyIncludingSubkeys(HKEY_USERS, Software + 'Classes\Directory\shell\LFTQuick');
    RegDeleteKeyIncludingSubkeys(HKEY_USERS, Software + 'LFT');
  end;
end;

procedure DeleteUserFiles(const Settings: Boolean);
var
  Users: TArrayOfString;
  List, Data: String;
  I: Integer;
begin
  List := 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList';
  if not RegGetSubkeyNames(HKEY_LOCAL_MACHINE, List, Users) then Exit;
  for I := 0 to GetArrayLength(Users) - 1 do begin
    if not RegQueryStringValue(HKEY_LOCAL_MACHINE, List + '\' + Users[I], 'ProfileImagePath', Data) then Continue;
    Data := Data + '\AppData\';
    { Paylaşılan dosyaların kopyaları (windows\share\main.cpp) }
    DelTree(Data + 'Local\Temp\LFT-Paylas', True, True, True);
    DeleteFile(Data + 'Local\Temp\LFT-Paylas.log');
    if Settings then DelTree(Data + 'Roaming\LFT', True, True, True);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  case CurUninstallStep of
    { Daha erken kapatılsaydı, onay penceresinde vazgeçen kullanıcının LFT'si kapanmış olurdu. }
    usAppMutexCheck: CloseRunningApp;
    usUninstall: begin
      DeleteUserKeys;
      DeleteUserFiles(SuppressibleMsgBox(CustomMessage('DeleteSettings'),
        mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES);
    end;
  end;
end;
