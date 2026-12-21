import 'dart:async';
import 'dart:io';

import 'package:core_update/core_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../product_profile.dart';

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
  static const MethodChannel _apkChannel =
      MethodChannel('id.zishof.ebisnis/apk_updater');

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

  /// Mengunduh APK versi terbaru langsung di dalam aplikasi POS Android dengan
  /// indikator progres persentase real-time, memverifikasi SHA-256 & kesesuaian
  /// varian, lalu langsung membuka pemasang paket bawaan Android tanpa perlu
  /// berpindah ke browser atau mencari file di folder Downloads.
  Future<bool> pasangUpdateAndroidInteraktif(
    BuildContext context,
    InfoUpdate info, {
    String? assetKeyword,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final urlApk = info.urlApk;
    if (urlApk == null || urlApk.trim().isEmpty) return false;

    final progressNotifier = ValueNotifier<_StatusUnduhApk>(
      _StatusUnduhApk(
        tahap: 'Menyiapkan unduhan pembaruan v${info.versi}...',
        rasio: null,
      ),
    );

    if (!context.mounted) return false;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => PopScope(
          canPop: false,
          child: ValueListenableBuilder<_StatusUnduhApk>(
            valueListenable: progressNotifier,
            builder: (_, st, __) => AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.system_update, size: 22),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Memperbarui ke v${info.versi}')),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.tahap),
                  const SizedBox(height: 14),
                  LinearProgressIndicator(value: st.rasio),
                  if (st.detailUkuran.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      st.detailUkuran,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    File? fileApk;
    try {
      final cacheDir = await _apkChannel
              .invokeMethod<String>('getCacheUpdateDir') ??
          '${Directory.systemTemp.path}${Platform.pathSeparator}apk_updates';
      fileApk = await AndroidUpdatePackage.unduhDanVerifikasiApk(
        urlApk: urlApk,
        sha256Diharapkan: info.sha256Apk,
        versi: info.versi,
        direktoriTujuan: cacheDir,
        assetKeyword:
            assetKeyword ?? AppProductProfile.aktif.updateAssetKeyword,
        onProgress: (diterima, total) {
          final mbDiterima = (diterima / (1024 * 1024)).toStringAsFixed(1);
          if (total != null && total > 0) {
            final rasio = (diterima / total).clamp(0.0, 1.0);
            final persen = (rasio * 100).round();
            final mbTotal = (total / (1024 * 1024)).toStringAsFixed(1);
            progressNotifier.value = _StatusUnduhApk(
              tahap: 'Mengunduh pembaruan aplikasi... $persen%',
              rasio: rasio,
              detailUkuran: '$mbDiterima MB / $mbTotal MB',
            );
          } else {
            progressNotifier.value = _StatusUnduhApk(
              tahap: 'Mengunduh pembaruan aplikasi...',
              rasio: null,
              detailUkuran: '$mbDiterima MB terunduh',
            );
          }
        },
      );
      progressNotifier.value = const _StatusUnduhApk(
        tahap: 'Memverifikasi paket & menyiapkan pemasangan...',
        rasio: 1.0,
      );
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unduhan pembaruan belum berhasil: $e')),
        );
      }
      progressNotifier.dispose();
      return false;
    }

    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    progressNotifier.dispose();

    if (!context.mounted) return false;
    return _luncurkanInstallerAndroid(context, fileApk);
  }

  Future<bool> _luncurkanInstallerAndroid(
    BuildContext context,
    File fileApk,
  ) async {
    try {
      final bolehPasang =
          await _apkChannel.invokeMethod<bool>('canInstallPackages') ?? false;
      if (!bolehPasang) {
        if (!context.mounted) return false;
        final bukaPengaturan = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('Izinkan Pemasangan Update Sekali Saja'),
            content: const Text(
              'Paket pembaruan sudah selesai diunduh.\n\n'
              'Pada pengaturan tablet yang terbuka berikutnya, aktifkan sakelar '
              '"Izinkan dari sumber ini", lalu tekan tombol Kembali untuk langsung '
              'melanjutkan pemasangan otomatis.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Buka Pengaturan & Lanjutkan'),
              ),
            ],
          ),
        );
        if (bukaPengaturan != true) return false;

        final menantiResume = Completer<void>();
        final observer = _PengamatResumeIzinApk(() {
          if (!menantiResume.isCompleted) menantiResume.complete();
        });
        WidgetsBinding.instance.addObserver(observer);
        try {
          await _apkChannel.invokeMethod<bool>('openInstallPermissionSettings');
          await menantiResume.future.timeout(
            const Duration(minutes: 3),
            onTimeout: () {},
          );
        } finally {
          WidgetsBinding.instance.removeObserver(observer);
        }

        final sudahDiizinkan =
            await _apkChannel.invokeMethod<bool>('canInstallPackages') ?? false;
        if (!sudahDiizinkan) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Izin pemasangan aplikasi belum diaktifkan. Ketuk Perbarui Otomatis kembali setelah mengaktifkan izin.',
                ),
              ),
            );
          }
          return false;
        }
      }

      final ok = await _apkChannel.invokeMethod<bool>(
            'installApk',
            <String, Object?>{'filePath': fileApk.path},
          ) ??
          false;
      return ok;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal membuka pemasang pembaruan: $e')),
        );
      }
      return false;
    }
  }

  Future<void> _jalankanHelperSetupExe(File setupExe) async {
    final exe = File(Platform.resolvedExecutable);
    final direktoriInstalasi = exe.parent.path;
    final temp = Directory.systemTemp.path;
    final worker =
        File('$temp${Platform.pathSeparator}pos-setup-update-worker.ps1');

    var perluElevasi = false;
    final tes = File(
        '$direktoriInstalasi${Platform.pathSeparator}.pos-setup-write-test');
    try {
      await tes.writeAsString('ok');
      await tes.delete();
    } catch (_) {
      perluElevasi = true;
    }

    await worker.writeAsString(r'''
param(
  [Parameter(Mandatory=$true)][string]$SetupExe,
  [Parameter(Mandatory=$true)][string]$InstallDir,
  [Parameter(Mandatory=$true)][string]$ExePath,
  [Parameter(Mandatory=$true)][int]$ParentPid,
  [Parameter(Mandatory=$true)][string]$PerluElevasi
)
$ErrorActionPreference = 'Continue'
$exeName = [System.IO.Path]::GetFileName($ExePath)
try {
  Wait-Process -Id $ParentPid -Timeout 25 -ErrorAction SilentlyContinue
  if ($exeName) {
    $procName = [System.IO.Path]::GetFileNameWithoutExtension($exeName)
    Get-Process -Name $procName -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 700
  }
  $setupArgs = @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CLOSEAPPLICATIONS')
  if ($PerluElevasi -eq '1') {
    Start-Process -FilePath $SetupExe -Verb RunAs -ArgumentList $setupArgs -Wait
  } else {
    Start-Process -FilePath $SetupExe -ArgumentList $setupArgs -Wait
  }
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
        '-PerluElevasi',
        perluElevasi ? '1' : '0',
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

class _StatusUnduhApk {
  final String tahap;
  final double? rasio;
  final String detailUkuran;
  const _StatusUnduhApk({
    required this.tahap,
    required this.rasio,
    this.detailUkuran = '',
  });
}

class _PengamatResumeIzinApk with WidgetsBindingObserver {
  final VoidCallback onResumed;
  _PengamatResumeIzinApk(this.onResumed);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      onResumed();
    }
  }
}
