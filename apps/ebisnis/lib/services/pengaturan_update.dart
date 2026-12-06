import 'dart:io';

import 'package:core_update/core_update.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferensi dan pemasang pembaruan komponen Windows.
///
/// Mendukung dua jalur instalasi otomatis tanpa meninggalkan aplikasi:
/// 1. Paket ZIP komponen (`urlPaketWindows` + SHA-256).
/// 2. Installer InnoSetup `.exe` (`urlExe` + verifikasi SHA-256 dari digest
///    GitHub atau berkas pendamping `.sha256.txt`) yang dijalankan dengan flag
///    silent `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS`
///    setelah proses POS ditutup, lalu membuka kembali aplikasi secara otomatis.
/// Data pengguna tetap berada di AppData dan tidak pernah ditimpa.
class PengaturanUpdate {
  PengaturanUpdate._();
  static final instance = PengaturanUpdate._();

  static const _kOtomatis = 'update_komponen_otomatis';
  static const _kPercobaanVersi = 'update_percobaan_versi';
  static const _kPercobaanWaktu = 'update_percobaan_waktu';

  bool otomatis = true;

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    otomatis = sp.getBool(_kOtomatis) ?? true;
  }

  Future<void> simpanOtomatis(bool nilai) async {
    otomatis = nilai;
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kOtomatis, nilai);
  }

  Future<bool> cobaPasangOtomatis(
    InfoUpdate info, {
    bool paksaKlikPengguna = false,
  }) async {
    await muat();
    if (!Platform.isWindows || (!otomatis && !paksaKlikPengguna)) return false;

    final sp = await SharedPreferences.getInstance();
    if (!paksaKlikPengguna) {
      final terakhirVersi = sp.getString(_kPercobaanVersi);
      final terakhirMs = sp.getInt(_kPercobaanWaktu) ?? 0;
      final baruSajaDicoba = terakhirVersi == info.versi &&
          DateTime.now().millisecondsSinceEpoch - terakhirMs <
              const Duration(hours: 6).inMilliseconds;
      if (baruSajaDicoba) return false;
    }

    final urlZip = info.urlPaketWindows;
    final shaZip = info.sha256PaketWindows;
    if (urlZip != null && shaZip != null && shaZip.length == 64) {
      await sp.setString(_kPercobaanVersi, info.versi);
      await sp.setInt(_kPercobaanWaktu, DateTime.now().millisecondsSinceEpoch);
      final paket = await WindowsUpdatePackage.unduhDanVerifikasi(
        url: urlZip,
        sha256Diharapkan: shaZip,
        versi: info.versi,
      );
      await _jalankanHelper(paket, info.versi);
      return true;
    }

    final urlExe = info.urlExe;
    if (urlExe != null && urlExe.toLowerCase().endsWith('.exe')) {
      await sp.setString(_kPercobaanVersi, info.versi);
      await sp.setInt(_kPercobaanWaktu, DateTime.now().millisecondsSinceEpoch);
      final setupExe = await WindowsUpdatePackage.unduhDanVerifikasiSetupExe(
        urlExe: urlExe,
        sha256Diharapkan: info.sha256Exe,
        versi: info.versi,
      );
      await _jalankanHelperSetupExe(setupExe);
      return true;
    }
    return false;
  }

  Future<void> _jalankanHelperSetupExe(File setupExe) async {
    final exe = File(Platform.resolvedExecutable);
    final direktoriInstalasi = exe.parent.path;
    final temp = Directory.systemTemp.path;
    final worker =
        File('$temp${Platform.pathSeparator}pos-setup-update-worker.ps1');

    await worker.writeAsString(r'''
param(
  [Parameter(Mandatory=$true)][string]$SetupExe,
  [Parameter(Mandatory=$true)][string]$InstallDir,
  [Parameter(Mandatory=$true)][string]$ExePath,
  [Parameter(Mandatory=$true)][int]$ParentPid
)
$ErrorActionPreference = 'Continue'
try {
  Wait-Process -Id $ParentPid -Timeout 30 -ErrorAction SilentlyContinue
  Start-Process -FilePath $SetupExe -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CLOSEAPPLICATIONS' -Wait
} finally {
  if (Test-Path -LiteralPath $ExePath) {
    Start-Process -FilePath $ExePath -WorkingDirectory $InstallDir -ErrorAction SilentlyContinue
  }
  Remove-Item -LiteralPath $SetupExe -Force -ErrorAction SilentlyContinue
}
''');

    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        worker.path,
        '-SetupExe',
        setupExe.path,
        '-InstallDir',
        direktoriInstalasi,
        '-ExePath',
        exe.path,
        '-ParentPid',
        '$pid',
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  Future<void> _jalankanHelper(File paket, String versi) async {
    final exe = File(Platform.resolvedExecutable);
    final direktoriInstalasi = exe.parent.path;
    final temp = Directory.systemTemp.path;
    final worker = File('$temp${Platform.pathSeparator}pos-update-worker.ps1');
    final launcher =
        File('$temp${Platform.pathSeparator}pos-update-launch.ps1');

    await worker.writeAsString(r'''
param(
  [Parameter(Mandatory=$true)][string]$Package,
  [Parameter(Mandatory=$true)][string]$InstallDir,
  [Parameter(Mandatory=$true)][string]$ExePath,
  [Parameter(Mandatory=$true)][int]$ParentPid
)
$ErrorActionPreference = 'Stop'
$stage = Join-Path $env:TEMP ('pos-update-stage-' + [guid]::NewGuid())
$backup = Join-Path $env:TEMP ('pos-update-backup-' + [guid]::NewGuid())
try {
  Wait-Process -Id $ParentPid -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Path $stage -Force | Out-Null
  New-Item -ItemType Directory -Path $backup -Force | Out-Null
  Expand-Archive -LiteralPath $Package -DestinationPath $stage -Force
  Copy-Item -Path (Join-Path $InstallDir '*') -Destination $backup -Recurse -Force
  Copy-Item -Path (Join-Path $stage '*') -Destination $InstallDir -Recurse -Force
  Start-Process -FilePath $ExePath -WorkingDirectory $InstallDir
  Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
} catch {
  if (Test-Path -LiteralPath $backup) {
    Copy-Item -Path (Join-Path $backup '*') -Destination $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
  }
  Start-Process -FilePath $ExePath -WorkingDirectory $InstallDir -ErrorAction SilentlyContinue
  throw
} finally {
  Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $Package -Force -ErrorAction SilentlyContinue
}
''');

    final workerArgs = [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      worker.path,
      '-Package',
      paket.path,
      '-InstallDir',
      direktoriInstalasi,
      '-ExePath',
      exe.path,
      '-ParentPid',
      '$pid',
    ];

    var perluElevasi = false;
    final tes = File(
        '$direktoriInstalasi${Platform.pathSeparator}.pos-update-write-test');
    try {
      await tes.writeAsString(versi);
      await tes.delete();
    } catch (_) {
      perluElevasi = true;
    }

    if (perluElevasi) {
      String kutipArgumen(String nilai) => '"${nilai.replaceAll('"', r'\"')}"';
      String literalPowerShell(String nilai) =>
          "'${nilai.replaceAll("'", "''")}'";
      final barisArgumen = workerArgs.map(kutipArgumen).join(' ');
      await launcher.writeAsString(
          "Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList ${literalPowerShell(barisArgumen)}");
      await Process.start(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', launcher.path],
        mode: ProcessStartMode.detached,
      );
    } else {
      await Process.start('powershell.exe', workerArgs,
          mode: ProcessStartMode.detached);
    }
    exit(0);
  }
}
