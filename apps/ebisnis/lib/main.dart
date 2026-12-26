import 'dart:async';
import 'dart:convert';

import 'package:core_db/core_db.dart';
import 'package:core_device/core_device.dart';
import 'package:core_update/core_update.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'app_setting.dart';
import 'app_variant.dart';
import 'api_client.dart';
import 'product_profile.dart';
import 'screens/layar_kunci_screen.dart';
import 'screens/login_screen.dart';
import 'screens/layar_pelanggan_screen.dart';
import 'screens/pengaturan_server_screen.dart';
import 'services/face_onnx/pasang_provider_wajah.dart';
import 'services/pengaturan_update.dart';
import 'services/pengaturan_sesi_lokal.dart';
import 'services/transaksi_outbox_service.dart';
import 'services/master_offline.dart';
import 'services/prefs_guard.dart';
import 'services/server_config.dart';
import 'package:core_ui/core_ui.dart';
import 'theme/app_theme.dart';
import 'widgets/app_shell.dart';
import 'widgets/safe_state.dart';
import 'widgets/siap_bantu_fab.dart';

/// Penangkap error global (padanan error-capture.js Electron) -- setiap
/// exception Flutter tak tertangani (widget build error) DAN setiap error
/// async tak tertangani (Future/Stream/isolate) ditulis ke `error_log` lokal
/// yang sama dgn yang dipakai LogErrorScreen, supaya sebelumnya app diam-diam
/// menelan crash tanpa jejak sama sekali -- sekarang selalu ada catatannya.
///
/// `desktop_multi_window` (Windows) membuat jendela kedua (Layar Pelanggan)
/// DALAM PROSES yang sama (engine Flutter terpisah, BUKAN exe/proses baru --
/// dicek lewat native `multi_window_manager.cc`), jadi `main()` SELALU
/// dijalankan tanpa argumen pembeda apa pun; satu-satunya cara tiap
/// engine tahu "apakah aku jendela kedua" adalah bertanya ke native side lewat
/// `WindowController.fromCurrentEngine()` -- jendela utama mendapat
/// `arguments == ''`, jendela kedua mendapat JSON yg dikirim
/// `kasir_screen.dart._bukaLayarPelanggan`/`layar_kedua.dart`.
void main() {
  var adalahJendelaKedua = false;
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    CoreDb.configureStorage(AppVariant.storageNamespace);
    // HARUS paling awal, sebelum kode lain manapun menyentuh
    // SharedPreferences (langsung/tak langsung) -- lihat JavaDoc [PrefsGuard].
    await PrefsGuard.perbaikiJikaKorup();
    // Gap-closure "menu Mutasi Tabungan/Mutasi Hutang blank" -- keduanya
    // pakai DateFormat(pola, 'id_ID') dgn nama bulan (MMM), yang di paket
    // `intl` BUTUH data locale dimuat dulu lewat initializeDateFormatting
    // sebelum dipakai; tanpa ini, format tanggal pertama yg dirender
    // melempar LocaleDataException di tengah build() -> Flutter release
    // mode diam-diam menggantinya jadi kotak abu-abu kosong (ErrorWidget
    // default TANPA teks), terlihat spt menu "tidak muncul". Panggil SEKALI
    // di sini, sebelum layar mana pun dibangun.
    await initializeDateFormatting('id_ID', null);

    String argumenJendela = '';
    if (defaultTargetPlatform == TargetPlatform.windows) {
      // BUG (fixed): native `MultiWindowManager::Create` (desktop_multi_window
      // 0.3.0) mendaftarkan wrapper jendela baru DUA KALI -- sekali via
      // `AttachFlutterMainWindow` (arguments KOSONG, dipanggil otomatis saat
      // registrasi plugin standar di tengah `flutter_window->Create()`) lalu
      // sekali lagi dgn arguments YANG BENAR (setelah `Create()` kembali).
      // Dart `main()` jendela kedua bisa saja sempat memanggil
      // `fromCurrentEngine()` di ANTARA kedua pendaftaran itu dan dapat
      // arguments kosong -> keliru dianggap jendela utama, jadi malah
      // menjalankan `EBisnisApp` penuh di jendela Layar Pelanggan. Coba
      // ulang beberapa kali (jeda pendek) sampai arguments terisi ATAU
      // batas percobaan habis (jendela utama memang SELALU kosong).
      for (var percobaan = 0; percobaan < 4; percobaan++) {
        try {
          final controller = await WindowController.fromCurrentEngine();
          argumenJendela = controller.arguments;
        } catch (_) {
          // Gagal tanya (mis. platform tak dukung channel ini) -- anggap jendela utama.
        }
        if (argumenJendela.isNotEmpty) break;
        await Future.delayed(const Duration(milliseconds: 50));
      }
    }

    adalahJendelaKedua = argumenJendela.isNotEmpty;
    if (adalahJendelaKedua) {
      // Engine kedua (`desktop_multi_window` Layar Pelanggan) berjalan di dalam
      // proses `.exe` yang sama dengan jendela utama POS. Jangan pernah membuka
      // atau menjadwalkan `VACUUM INTO` pada SQLite utama dari jendela kedua.
      CoreDb.nonaktifkanCadanganOtomatis = true;
      FlutterError.onError = FlutterError.presentError;
      PlatformDispatcher.instance.onError = (error, stack) {
        if (kDebugMode) {
          debugPrint('LayarPelanggan error: $error\n$stack');
        }
        return true;
      };
      final argumen = jsonDecode(argumenJendela) as Map<String, dynamic>;
      runApp(_LayarPelangganWindowApp(argumen: argumen));
      return;
    }

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      unawaited(ApiClient.instance.catatError(details.exception,
          stack: details.stack, sumber: 'flutter'));
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(ApiClient.instance
          .catatError(error, stack: stack, sumber: 'platform'));
      return true;
    };

    await AppThemeController.instance.muat();
    MasterOffline.pastikanTimer();
    runApp(const EBisnisApp());
  }, (error, stack) {
    if (adalahJendelaKedua) {
      if (kDebugMode) {
        debugPrint('LayarPelanggan zone error: $error\n$stack');
      }
      return;
    }
    unawaited(
        ApiClient.instance.catatError(error, stack: stack, sumber: 'zone'));
  });
}

/// Aplikasi MINIMAL utk jendela desktop kedua (Layar Pelanggan) -- TIDAK
/// lewat gerbang login/Sesi spt `EBisnisApp` biasa (jendela ini bukan sesi
/// kasir baru, cuma menampilkan siaran dari jendela kasir yg sudah login).
/// Memuat ulang `ServerConfig`+token tersimpan sendiri (engine Flutter
/// terpisah tak mewarisi memori/isolate jendela utama) supaya
/// `ApiClient.aksi('layar_pelanggan_ambil')` tetap terautentikasi;
/// tokoId/tokoNama/pesanTerimaKasih dioper via `argumen` (JSON dari
/// `WindowConfiguration.arguments`) drpd via Sesi.instance.
class _LayarPelangganWindowApp extends StatefulWidget {
  final Map<String, dynamic> argumen;
  const _LayarPelangganWindowApp({required this.argumen});

  @override
  State<_LayarPelangganWindowApp> createState() =>
      _LayarPelangganWindowAppState();
}

class _LayarPelangganWindowAppState extends State<_LayarPelangganWindowApp> {
  bool _siap = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      await ServerConfig.instance.muat();
      await ApiClient.instance.muatTokenTersimpan();
      await IdentitasMesin.instance.muat();
    } catch (e, stack) {
      // Jangan biarkan jendela ini macet selamanya di spinner kalau ada apa
      // pun yg gagal (mis. token lokal korup) -- lanjut tanpa menyentuh CoreDb
      // jendela utama agar tidak membuka koneksi SQLite kedua di proses yang sama.
      if (kDebugMode) {
        debugPrint('Gagal muat konfigurasi jendela kedua: $e\n$stack');
      }
    } finally {
      if (mounted) setStateIfMounted(() => _siap = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorSchemeSeed: const Color(0xFF1E3A5F), useMaterial3: true),
      home: !_siap
          ? const Scaffold(
              backgroundColor: Color(0xFF0F1C2E),
              body: Center(child: CircularProgressIndicator()))
          : LayarPelangganScreen(
              jendelaKedua: true,
              tokoIdOverride: widget.argumen['tokoId'] as int?,
              tokoNamaOverride: widget.argumen['tokoNama'] as String?,
              pesanTerimaKasihOverride:
                  widget.argumen['pesanTerimaKasih'] as String?,
              idMesinOverride: widget.argumen['idMesin'] as String?,
            ),
    );
  }
}

class _DesktopFriendlyScrollBehavior extends MaterialScrollBehavior {
  const _DesktopFriendlyScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

class EBisnisApp extends StatefulWidget {
  const EBisnisApp({super.key});

  @override
  State<EBisnisApp> createState() => _EBisnisAppState();
}

class _EBisnisAppState extends State<EBisnisApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Provider wajah on-device (YuNet+SFace/ONNX) -- fail-closed bila model
    // belum diunduh; lihat pasang_provider_wajah.dart.
    pasangProviderWajahOnDevice();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      if (ApiClient.instance.sudahLogin) {
        unawaited(PengaturanSesiLokal.instance.catatAktifSekarang());
      }
      return;
    }
    // Kembali dari background: bila lewat batas sesi (bawaan 6 jam), kunci
    // layar sekarang juga seperti bootstrap.dart.
    if (state == AppLifecycleState.resumed && ApiClient.instance.sudahLogin) {
      unawaited(_periksaKedaluwarsaSesiSaatResume());
    }
  }

  /// Cegah dua push layar kunci bertumpuk saat beberapa event resume beruntun.
  bool _kunciResumeSedangDitampilkan = false;

  Future<void> _periksaKedaluwarsaSesiSaatResume() async {
    if (_kunciResumeSedangDitampilkan) return;
    try {
      final kedaluwarsa =
          await PengaturanSesiLokal.instance.perluKunciUlang();
      if (!kedaluwarsa) {
        await PengaturanSesiLokal.instance.catatAktifSekarang();
        return;
      }
      final nav = kunciNavigatorUtama.currentState;
      if (nav == null) return;
      _kunciResumeSedangDitampilkan = true;
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LayarKunciScreen()),
        (route) => false,
      ).whenComplete(() => _kunciResumeSedangDitampilkan = false);
    } catch (_) {
      // Gagal memeriksa tidak boleh mengganggu kasir.
    }
  }
  @override
  Widget build(BuildContext context) {
    DialogKesalahan.onTanyaBantuan = (ctx, judul, pesan) {
      SiapBantuFab.tanyaNotifikasi(
        ctx,
        judul: judul,
        pesan: pesan,
        fallbackNavigatorKey: kunciNavigatorUtama,
      );
    };
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppThemeController.instance.mode,
      builder: (context, mode, _) => ValueListenableBuilder<AppThemeWarna>(
        // Dengarkan warna tema JUGA (bukan cuma mode terang/gelap) --
        // AppColors.primary sudah diubah oleh AppThemeController.ubahWarna
        // sebelum notifier ini menyala, jadi AppTheme.light()/dark() yang
        // dipanggil ulang di sini otomatis memakai ColorScheme seed baru.
        valueListenable: AppThemeController.instance.warna,
        builder: (context, warna, __) => MaterialApp(
          navigatorKey: kunciNavigatorUtama,
          builder: (ctx, child) => OperatorSistemScaffoldMessenger(
            navigatorKey: kunciNavigatorUtama,
            child: child ?? const SizedBox.shrink(),
          ),
          title: AppVariant.namaAplikasi,
          debugShowCheckedModeBanner: false,
          scrollBehavior: const _DesktopFriendlyScrollBehavior(),
          themeMode: mode,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          home: const _GerbangAwal(),
        ),
      ),
    );
  }
}

/// Cek token tersimpan (login sebelumnya) sebelum menampilkan layar pertama --
/// kalau ada, langsung ke KasirScreen; kalau tidak, ke LoginScreen.
class _GerbangAwal extends StatefulWidget {
  const _GerbangAwal();

  @override
  State<_GerbangAwal> createState() => _GerbangAwalState();
}

class _GerbangAwalState extends State<_GerbangAwal> {
  bool _memeriksa = true;
  bool _perluSetupServer = false;

  /// Token masih ada tetapi sesi terkunci karena aplikasi lama tidak dipakai --
  /// lihat [LayarKunciScreen].
  bool _terkunci = false;
  InfoUpdate? _infoUpdate;
  StreamSubscription<void>? _sesiBerakhirSubscription;

  @override
  void initState() {
    super.initState();
    _sesiBerakhirSubscription = ApiClient.instance.sesiBerakhir.listen((_) {
      if (!mounted) return;
      setStateIfMounted(() => _terkunci = false);
    });
    _periksaToken();
    _cekUpdate();
  }

  @override
  void dispose() {
    _sesiBerakhirSubscription?.cancel();
    super.dispose();
  }

  Future<void> _periksaToken() async {
    try {
      // Alamat server WAJIB diatur dulu (sekali di awal) sebelum apa pun lain
      // -- padanan gerbang setup.html/main.js desktop-pos-electron: satu
      // APK/EXE eBisnis harus bisa dipakai institusi mana pun, jadi baseUrl
      // TIDAK BOLEH hardcode (lihat ServerConfig/ApiClient.baseUrl).
      await ServerConfig.instance.muat();
      if (!ServerConfig.instance.sudahDiatur) {
        if (mounted) setStateIfMounted(() => _perluSetupServer = true);
        return;
      }
      await ApiClient.instance.muatTokenTersimpan();
      if (ApiClient.instance.sudahLogin) {
        // Batas waktu lokal MENGUNCI, tidak menghapus token. Token perangkat
        // berlaku 30 hari di server (PosDeviceAuthApi.MASA_BERLAKU_HARI);
        // membuangnya karena aplikasi lama tidak dibuka memaksa login daring
        // pada saat yang paling buruk -- pagi hari saat server belum hidup --
        // padahal seluruh jalur luring (katalog, antrean transaksi) siap.
        // Token hanya dibuang bila pengguna keluar akun atau server menolaknya.
        final kedaluwarsa =
            await PengaturanSesiLokal.instance.sudahKedaluwarsa();
        if (kedaluwarsa) {
          setStateIfMounted(() => _terkunci = true);
        } else {
          await PengaturanSesiLokal.instance.catatAktifSekarang();
          await muatKonfigurasiSesiAwal();
          TransaksiOutboxService.instance.mulai();
        }
      }
      await IdentitasMesin.instance.muat();
    } catch (e, stack) {
      // Gap-closure "app tidak bisa dibuka lagi stlh mati listrik": kalau
      // ada apa pun yg gagal di sini (mis. data lokal korup), JANGAN biarkan
      // spinner macet selamanya -- jatuh ke LoginScreen (aman, user tinggal
      // login ulang) drpd macet total spt sebelumnya.
      unawaited(CoreDb.instance.catatErrorLog(
          sumber: 'startup',
          tingkat: 'ERROR',
          pesan: 'Gagal periksa token awal: $e',
          detail: stack.toString()));
    } finally {
      if (mounted) setStateIfMounted(() => _memeriksa = false);
    }
  }

  /// Cek rilis GitHub terbaru sekali per buka-app (non-blocking, tak
  /// menunda layar pertama) -- pola distribusi manual (bukan auto-install)
  /// krn Flutter di sini tak dijalankan lewat installer yg bisa mengganti
  /// dirinya sendiri, lihat JavaDoc [UpdateChecker].
  Future<void> _cekUpdate() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final hasil = await UpdateChecker.cekTerbaru(
        repoOwner: 'Zishof',
        repoName: 'zishof-platform',
        versiSaatIni: info.version,
        assetKeyword: AppVariant.updateAssetKeyword,
        tagPrefix: AppVariant.updateTagPrefix,
      );
      final tersediaUntukPerangkat = hasil != null &&
          (defaultTargetPlatform == TargetPlatform.android
              ? hasil.urlApk != null
              : (hasil.urlExe != null || hasil.urlPaketWindows != null));
      if (mounted && tersediaUntukPerangkat) {
        setStateIfMounted(() => _infoUpdate = hasil);
      }
    } catch (_) {
      // Gagal cek (offline/rate-limit) -- diam saja, bukan alasan mengganggu.
    }
  }

  Future<void> _bukaUnduhan() async {
    final info = _infoUpdate;
    if (info == null) return;
    if (defaultTargetPlatform == TargetPlatform.windows &&
        (info.urlPaketWindows != null || info.urlExe != null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Mengunduh dan memasang pembaruan otomatis. Aplikasi akan terbuka kembali sesaat lagi...')),
      );
      final dipasang = await PengaturanUpdate.instance
          .cobaPasangOtomatis(info, paksaKlikPengguna: true)
          .catchError((_) => false);
      if (dipasang) return;
    }
    final url = defaultTargetPlatform == TargetPlatform.android
        ? info.urlApk
        : (info.urlExe ?? info.urlPaketWindows);
    if (url == null) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    if (_perluSetupServer) {
      return const PengaturanServerScreen(pertamaKali: true);
    }
    if (_memeriksa) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final layar = !ApiClient.instance.sudahLogin
        ? const LoginScreen()
        : _terkunci
            ? const LayarKunciScreen()
            : AppProductProfile.aktif.buatLayarAwal();
    if (_infoUpdate == null) return layar;
    return Stack(
      children: [
        layar,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(
            child: Material(
              color: const Color(0xFF1E3A5F),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.system_update_alt,
                        color: Colors.white, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Versi ${_infoUpdate!.versi} tersedia',
                          style: const TextStyle(color: Colors.white)),
                    ),
                    TextButton(
                        onPressed: _bukaUnduhan,
                        child: Text(
                            defaultTargetPlatform == TargetPlatform.windows
                                ? 'Perbarui Otomatis'
                                : 'Unduh',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold))),
                    IconButton(
                        icon: const Icon(Icons.close,
                            color: Colors.white70, size: 18),
                        onPressed: () =>
                            setStateIfMounted(() => _infoUpdate = null)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
