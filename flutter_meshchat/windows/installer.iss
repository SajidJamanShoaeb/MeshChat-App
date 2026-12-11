; Inno Setup Script for MeshChat Windows One-Click Installer (.exe)
[Setup]
AppName=MeshChat
AppVersion=1.0.0
DefaultDirName={autopf}\MeshChat
DefaultGroupName=MeshChat
OutputDir=..\Output
OutputBaseFilename=MeshChatSetup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\MeshChat"; Filename: "{app}\meshchat.exe"
Name: "{autodesktop}\MeshChat"; Filename: "{app}\meshchat.exe"

[Run]
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MeshChat Wi-Fi Mesh TCP"" dir=in action=allow protocol=TCP localport=45454"; Flags: runhidden
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MeshChat Wi-Fi Mesh UDP"" dir=in action=allow protocol=UDP localport=45454"; Flags: runhidden
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MeshChat Voice UDP"" dir=in action=allow protocol=UDP localport=45455"; Flags: runhidden
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""MeshChat mDNS"" dir=in action=allow protocol=UDP localport=5353"; Flags: runhidden
Filename: "{app}\meshchat.exe"; Description: "Launch MeshChat"; Flags: nowait postinstall skipifsilent
