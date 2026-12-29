; Inno Setup script for the Pondok Pesantren Mabda Al-Bahjah Bogor POS variant.
; Build first:
;   flutter build windows --release -t lib/main_mabda.dart --dart-define=EBISNIS_VARIANT=mabda

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{A11BAA7A-4E41-4A41-8A11-202608250042}
AppName=TokoQu & KantinQu Mabda
AppVersion={#AppVersion}
AppPublisher=Zishof
DefaultDirName={autopf}\TokoQu & KantinQu Mabda
DefaultGroupName=TokoQu & KantinQu Mabda
UninstallDisplayIcon={app}\ebisnis_mabda.exe
OutputBaseFilename=TokoQu-KantinQu-Mabda-Setup-{#AppVersion}
OutputDir=dist
Compression=lzma2
SolidCompression=yes
SetupIconFile=..\windows\runner\resources\icon_mabda.ico
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
AppMutex=Local\ZishofPosAppMutex_Mabda
CloseApplications=force
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Buat ikon di Desktop"; GroupDescription: "Ikon tambahan:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; Excludes: "ebisnis*.exe,abchicken.exe,dkb.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\build\windows\x64\runner\Release\ebisnis_mabda.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Icons]
Name: "{group}\TokoQu & KantinQu Mabda"; Filename: "{app}\ebisnis_mabda.exe"
Name: "{group}\TokoQu & KantinQu Mabda (Mode Kompatibilitas Grafis)"; Filename: "{app}\ebisnis_mabda.exe"; Parameters: "--warp"
Name: "{group}\Uninstall TokoQu & KantinQu Mabda"; Filename: "{uninstallexe}"
Name: "{autodesktop}\TokoQu & KantinQu Mabda"; Filename: "{app}\ebisnis_mabda.exe"; Tasks: desktopicon

[Run]
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Memasang komponen Microsoft Visual C++ Runtime..."; Check: VCRedistNeeded; Flags: waituntilterminated
Filename: "{app}\ebisnis_mabda.exe"; Description: "Jalankan TokoQu & KantinQu Mabda sekarang"; Flags: nowait postinstall skipifsilent

[Code]
procedure ForceCloseRunningApp;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM ebisnis_mabda.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  if ResultCode = 0 then
    Sleep(800);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  ForceCloseRunningApp;
  Result := '';
end;

function InitializeUninstall(): Boolean;
begin
  ForceCloseRunningApp;
  Result := True;
end;

function VCRedistNeeded: Boolean;
var
  installed: Cardinal;
begin
  Result := True;
  if RegQueryDWordValue(HKLM, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64', 'Installed', installed) then
  begin
    if installed = 1 then
      Result := False;
  end;
end;
