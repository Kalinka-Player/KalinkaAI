; Inno Setup script for the Kalinka Windows installer.
; Built in CI (release.yml) with:
;   iscc /DAppVersion=X.Y.Z /DSourceDir=<Release bundle> \
;        /DOutputDir=<dist> /DOutputBaseFilename=kalinka-X.Y.Z-windows-x64-setup kalinka.iss
; Defaults below allow a local build from the repo root: iscc packaging\windows\kalinka.iss

#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef AppVersion
  ; Flutter's executable has four numeric components. The first three are
  ; the public version and the fourth is the pubspec build number.
  #define ExeVersion GetVersionNumbersString(AddBackslash(SourceDir) + "kalinka.exe")
  #if ExeVersion == ""
    #error Could not read the version from kalinka.exe
  #endif
  #define AppVersion RemoveFileExt(ExeVersion)
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "kalinka-windows-x64-setup"
#endif

; Released installers already use this ID in both install scopes.
#define KalinkaId "{B7C4D9E2-5A31-4F68-9D0C-1E8A72F3B654}"
[Setup]
AppId={{#KalinkaId}
AppName=Kalinka
AppVersion={#AppVersion}
AppVerName=Kalinka {#AppVersion}
VersionInfoVersion={#AppVersion}
UninstallDisplayName=Kalinka
DisableWelcomePage=no
AppPublisher=Kalinka
AppPublisherURL=https://kalinkaplayer.com
AppSupportURL=https://github.com/Kalinka-Player/KalinkaAI/issues
DefaultDirName={autopf}\Kalinka
UsePreviousAppDir=yes
DisableDirPage=auto
AlwaysShowDirOnReadyPage=yes
DisableProgramGroupPage=yes
; Per-user install by default (no UAC prompt); machine-wide offered via dialog.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
UsePreviousPrivileges=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
LicenseFile=..\..\LICENSE
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\kalinka.exe
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Kalinka"; Filename: "{app}\kalinka.exe"
Name: "{autodesktop}\Kalinka"; Filename: "{app}\kalinka.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\kalinka.exe"; Description: "{cm:LaunchProgram,Kalinka}"; Flags: nowait postinstall skipifsilent

[Code]
procedure InitializeWizard;
var
  InstalledVersion: String;
begin
  WizardForm.Caption := 'Kalinka {#AppVersion} Setup';
  if RegQueryStringValue(HKA,
    'Software\Microsoft\Windows\CurrentVersion\Uninstall\{#KalinkaId}_is1',
    'DisplayVersion', InstalledVersion) then
  begin
    WizardForm.WelcomeLabel1.Caption := 'Update Kalinka to {#AppVersion}';
    WizardForm.WelcomeLabel2.Caption :=
      'Setup will update your existing installation of Kalinka ' + InstalledVersion +
      ' to {#AppVersion} in its current folder.';
  end;
end;
