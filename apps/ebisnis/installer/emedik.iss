; Inno Setup script for the eBisnis POS eMedik Windows variant.
; AppVersion is passed in via /DAppVersion=x.y.z on the ISCC command line.
;
; Build exe-nya lebih dulu (WAJIB kedua parameter, lihat lib/main_emedik.dart):
;   flutter build windows --release -t lib/main_emedik.dart --dart-define=EBISNIS_VARIANT=emedik
; Release/ akan berisi ebisnis.exe + salinan ebisnis_emedik.exe (pola sama albahjah.iss);
; installer ini meng-exclude ebisnis.exe + exe varian lain (sisa copy_if_different build
; varian sebelumnya) supaya folder instalasi hanya berisi exe varian ini.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{B6C9E2D4-6C3A-4B0E-9C0D-1E3A5F0EMDIK}
AppName=eBisnis POS eMedik
AppVersion={#AppVersion}
AppPublisher=Zishof
DefaultDirName={autopf}\eBisnis POS eMedik
DefaultGroupName=eBisnis POS eMedik
UninstallDisplayIcon={app}\ebisnis_emedik.exe
OutputBaseFilename=eBisnis-POS-eMedik-Setup-{#AppVersion}
OutputDir=dist
Compression=lzma2
SolidCompression=yes
SetupIconFile=..\windows\runner\resources\icon_emedik.ico
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
AppMutex=Local\ZishofPosAppMutex_Emedik
CloseApplications=force
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Buat ikon di Desktop"; GroupDescription: "Ikon tambahan:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; Excludes: "ebisnis.exe,ebisnis_albahjah.exe,ebisnis_inventory_sales.exe,ebisnis_apotik.exe,ebisnis_petra.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Icons]
Name: "{group}\eBisnis POS eMedik"; Filename: "{app}\ebisnis_emedik.exe"
Name: "{group}\Uninstall eBisnis POS eMedik"; Filename: "{uninstallexe}"
Name: "{autodesktop}\eBisnis POS eMedik"; Filename: "{app}\ebisnis_emedik.exe"; Tasks: desktopicon

[Run]
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Memasang komponen Microsoft Visual C++ Runtime..."; Check: VCRedistNeeded; Flags: waituntilterminated
Filename: "{app}\ebisnis_emedik.exe"; Description: "Jalankan eBisnis POS eMedik sekarang"; Flags: nowait postinstall skipifsilent

[Code]
procedure ForceCloseRunningApp;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM ebisnis_emedik.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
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
