[Setup]
AppId={{8D6B2A1E-5E3A-4D7E-9B8B-4C7A1B3E9D2F}
AppName=POS & Stok Takip
AppVersion={#MyAppVersion}
AppPublisher=POS & Stok
DefaultDirName={autopf}\POS Stok Takip
DefaultGroupName=POS & Stok Takip
OutputDir=.
OutputBaseFilename=pos-stok-windows-setup
Compression=lzma
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
PrivilegesRequired=lowest

[Languages]
Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\POS & Stok Takip"; Filename: "{app}\pos_stok_app.exe"
Name: "{autodesktop}\POS & Stok Takip"; Filename: "{app}\pos_stok_app.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\pos_stok_app.exe"; Description: "{cm:LaunchProgram,POS & Stok Takip}"; Flags: nowait postinstall skipifsilent
