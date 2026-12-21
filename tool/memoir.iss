[Setup]
AppId=Memoir.Desktop.x64
AppName=Memoir
AppVersion={#MemoirVersion}
AppPublisher=Memoir
DefaultDirName={autopf}\Memoir
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\secure_memo_app.exe
SetupIconFile=..\windows\runner\resources\app_icon.ico
OutputDir=..\build\installer
OutputBaseFilename=Memoir-Setup-{#MemoirVersion}-x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "zh"; MessagesFile: "..\build\ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Memoir"; Filename: "{app}\secure_memo_app.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\Memoir"; Filename: "{app}\secure_memo_app.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\secure_memo_app.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Memoir}"; Flags: nowait postinstall skipifsilent
