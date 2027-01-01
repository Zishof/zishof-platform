import 'dart:io';

import 'package:core_auth/core_auth.dart';
import 'package:core_device/core_device.dart';
import 'package:core_hw/core_hw.dart';
import 'package:core_update/core_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_setting.dart';
import '../app_variant.dart';
import '../api_client.dart';
import '../services/master_offline.dart';
import '../services/bluetooth_printer_service.dart';
import '../services/pengaturan_laci.dart';
import '../services/print_util.dart';
import '../services/pengaturan_nomor_struk.dart';
import '../services/pengaturan_pembayaran.dart';
import '../services/pengaturan_struk.dart';
import '../services/pengaturan_sesi_lokal.dart';
import '../services/pengaturan_update.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/app_components.dart';
import '../widgets/app_shell.dart';
import '../widgets/proses_simpan_master.dart';
import 'login_screen.dart';
import 'pengaturan_server_screen.dart';
import 'hak_akses_screen.dart';
import 'konfigurasi/tab_screensaver.dart';
import 'konfigurasi/tab_impor_dbf.dart';
import 'konfigurasi/tab_riwayat_cetak.dart';
import 'konfigurasi/tab_sesi_kasir.dart';
import '../product_profile.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';

/// Layar Konfigurasi (padanan konfigurasi.html/konfigurasi-renderer.js
/// Electron) -- 5 sub-tab: Identitas Mesin (lokal, core_device), Profil Toko
/// (server, `toko_profil_ambil`/`_simpan`), Akun Pengguna (server,
/// `pedagang_list`/`pedagang_ubah`/`akun_tambah`), Screensaver (server,
/// `layar_pelanggan_slide_*`/`layar_pelanggan_screensaver_config_*` --
/// slideshow gambar di Layar Pelanggan saat idle, lihat
/// `screens/konfigurasi/tab_screensaver.dart`), Alamat Server (lokal,
/// `FormAlamatServer` yg sama dgn `PengaturanServerScreen` -- bisa diubah
/// dari DALAM aplikasi tanpa perlu logout dulu). Bagian "Tampilan Aplikasi"
/// Electron (judul window/logo) sengaja TIDAK diporting -- itu chrome desktop,
/// tak ada padanan di HP. Tab ke-6 kondisional "Impor DBF" (migrasi legacy
/// INVENTORY CONTROL, `screens/konfigurasi/tab_impor_dbf.dart`) hanya muncul
/// di varian Inventory & Sales saat login sbg Pemilik Usaha Sales/Inventory.
class KonfigurasiScreen extends StatefulWidget {
  const KonfigurasiScreen({super.key});
  @override
  State<KonfigurasiScreen> createState() => _KonfigurasiScreenState();
}

class _KonfigurasiScreenState extends State<KonfigurasiScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  // Tab ke-6 "Impor DBF" (migrasi legacy INVENTORY CONTROL) HANYA untuk
  // varian Inventory & Sales DAN login sebagai Pemilik Usaha Sales/Inventory
  // (permintaan eksplisit; server tetap menegakkan ulang di si_import_legacy).
  // Dihitung sekali di initState -- actorType terikat sesi login, tidak
  // berubah selama layar ini hidup.
  late final bool _tampilkanImporDbf;
  late final bool _tampilkanRiwayatCetak;

  @override
  void initState() {
    super.initState();
    _tampilkanImporDbf = AppProductProfile.aktif.isInventorySales &&
        Sesi.instance.isPemilikSalesInventory;
    _tampilkanRiwayatCetak = AppProductProfile.aktif.isInventorySales &&
        (Sesi.instance.isPemilikSalesInventory || Sesi.instance.isAdmin);
    _tab = TabController(
        length:
            6 + (_tampilkanRiwayatCetak ? 1 : 0) + (_tampilkanImporDbf ? 1 : 0),
        vsync: this);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _logout() async {
    // Sesi perangkat dibersihkan oleh hapusToken(): token, catatan aktif,
    // bukti sandi lokal, dan basis data luring. Riwayat akun yang pernah
    // masuk di perangkat ini SENGAJA tidak ikut dihapus (lihat
    // [RiwayatAkunLokal]) supaya layar login dapat menyarankan username tanpa
    // menanyakan lagi.
    await ApiClient.instance.hapusToken(tutupBasisData: true);
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    final tombolLogout = IconButton(
        icon: const Icon(Icons.logout), onPressed: _logout, tooltip: 'Keluar');
    final warnaTeksSekunder = AppColors.textSecondaryOf(context);
    return AppShell(
      menuAktif: MenuEBisnis.konfigurasi,
      judul: 'Konfigurasi',
      subjudul:
          'Identitas mesin, profil toko, akun pengguna, dan alamat server',
      aksiHeader: tombolLogout,
      actionsAppBar: [tombolLogout],
      scrollable: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            controller: _tab,
            isScrollable: true,
            labelColor: AppColors.primary,
            unselectedLabelColor: warnaTeksSekunder,
            indicatorColor: AppColors.primary,
            tabs: [
              const Tab(text: 'Identitas Mesin'),
              const Tab(text: 'Profil Toko'),
              const Tab(text: 'Akun Pengguna'),
              const Tab(text: 'Screensaver'),
              const Tab(text: 'Alamat Server'),
              const Tab(text: 'Sesi Kasir'),
              if (_tampilkanRiwayatCetak) const Tab(text: 'Riwayat Cetak'),
              if (_tampilkanImporDbf) const Tab(text: 'Impor DBF'),
            ],
          ),
          Expanded(
            child: TabBarView(controller: _tab, children: [
              const _TabIdentitasMesin(),
              const _TabProfilToko(),
              const _TabAkunPengguna(),
              const TabScreensaver(),
              _TabAlamatServer(onUbah: _logout),
              const TabSesiKasir(),
              if (_tampilkanRiwayatCetak) const TabRiwayatCetak(),
              if (_tampilkanImporDbf) const TabImporDbf(),
            ]),
          ),
        ],
      ),
    );
  }
}

/// Tab "Alamat Server" -- reuse [FormAlamatServer], TAPI "Simpan" di sini
/// (beda dari PengaturanServerScreen) memaksa keluar (logout) sekaligus
/// membersihkan seluruh stack navigasi ke LoginScreen, krn seluruh layar di
/// belakangnya (Kasir/Konfigurasi/dst) sudah terikat sesi server LAMA yang
/// baru saja diganti.
class _TabAlamatServer extends StatelessWidget {
  final Future<void> Function() onUbah;
  const _TabAlamatServer({required this.onUbah});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const AppInfoBanner(
          icon: Icons.logout_outlined,
          color: AppColors.warning,
          text:
              'Mengubah alamat server akan mengeluarkan Anda dari akun saat ini. Setelah tersimpan, masuk kembali di server yang baru.',
        ),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Alamat Server',
          deskripsi:
              'Atur host, context path, dan protokol koneksi aplikasi POS ini.',
          children: [
            FormAlamatServer(labelSimpan: 'Simpan & Keluar', onSelesai: onUbah),
          ],
        ),
      ],
    );
  }
}

class _TabIdentitasMesin extends StatefulWidget {
  const _TabIdentitasMesin();
  @override
  State<_TabIdentitasMesin> createState() => _TabIdentitasMesinState();
}

class _TabIdentitasMesinState extends State<_TabIdentitasMesin> {
  final _namaController = TextEditingController();
  final _timeoutSesiController = TextEditingController();
  final _kodeDeviceStrukController = TextEditingController();
  bool _memuat = true;
  bool _menyimpan = false;

  // Cash Drawer (Windows-only) -- lihat services/pengaturan_laci.dart.
  List<Printer> _daftarPrinter = [];
  String? _printerLaci;
  bool _pinAlternatif = false;
  bool _menyimpanLaci = false;
  bool _tesLaciBerjalan = false;
  String _modePrinterMobile = 'bluetooth';
  String _alamatBluetooth = '';
  String _namaBluetooth = '';
  List<PerangkatBluetoothPrinter> _daftarBluetooth = const [];
  bool _memuatBluetooth = false;
  String? _infoBluetooth;
  bool _ujiKoneksiBerjalan = false;
  final _ipPrinterMobileCtrl = TextEditingController();
  final _portPrinterMobileCtrl = TextEditingController(text: '9100');
  bool _bukaLaciMobile = false;
  double _lebarKertasMobile = 58;
  String _ukuranFontStruk = 'normal';
  bool _tesStrukWindowsBerjalan = false;
  int? _caraBayarDefaultId;
  FormatNomorStruk _formatNomorStruk = FormatNomorStruk.defaultPos;
  bool _menyimpanPembayaran = false;
  bool _updateOtomatis = true;
  bool _memeriksaUpdateAplikasi = false;
  bool _izinkanEditTransaksi = false;
  bool _bolehUbahEditTransaksiGlobal = false;
  bool _menyimpanEditTransaksiGlobal = false;

  // Konfigurasi ON/OFF Otorisasi Setujui Dokumen Sendiri (default OFF / false).
  bool _bolehUbahSetujuiSendiri = false;
  bool _menyimpanSetujuiSendiri = false;
  bool _setujuiSendiriSemua = false;
  bool _setujuiSendiriBast = false;
  bool _setujuiSendiriPr = false;
  bool _setujuiSendiriPo = false;
  bool _setujuiSendiriPembayaranVendor = false;
  bool _setujuiSendiriUangMuka = false;
  bool _setujuiSendiriLpj = false;
  bool _setujuiSendiriKas = false;
  bool _setujuiSendiriReimbursement = false;

  @override
  void initState() {
    super.initState();
    _kodeDeviceStrukController.addListener(_segarkanContohNomorStruk);
    _muat();
  }

  @override
  void dispose() {
    _namaController.dispose();
    _timeoutSesiController.dispose();
    _kodeDeviceStrukController.removeListener(_segarkanContohNomorStruk);
    _kodeDeviceStrukController.dispose();
    _ipPrinterMobileCtrl.dispose();
    _portPrinterMobileCtrl.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    await IdentitasMesin.instance.muat();
    await PengaturanPembayaran.instance.muat();
    await PengaturanNomorStruk.instance.muat();
    await PengaturanSesiLokal.instance.muat();
    await PengaturanUpdate.instance.muat();
    Map<String, dynamic> pengaturanEdit = const <String, dynamic>{};
    try {
      pengaturanEdit = await ApiClient.instance
          .aksi('pengaturan_edit_transaksi_ambil', const {});
    } catch (_) {
      // Pengaturan keamanan tidak boleh diasumsikan aktif ketika server tidak
      // dapat dimintai keputusan. Detail transaksi tetap dapat dibaca offline.
    }
    Map<String, dynamic> pengaturanSetujuiSendiri = const <String, dynamic>{};
    try {
      pengaturanSetujuiSendiri = await ApiClient.instance
          .aksi('pengaturan_setujui_sendiri_ambil', const {});
    } catch (_) {
      // Default aman OFF (false) bila server belum dapat dihubungi.
    }
    await PengaturanLaci.instance.muat();
    await PengaturanStruk.instance.muat();
    if (defaultTargetPlatform == TargetPlatform.windows) {
      try {
        _daftarPrinter = await Printing.listPrinters();
      } catch (_) {
        _daftarPrinter = [];
      }
    } else if (BluetoothPrinterService.didukung) {
      try {
        _daftarBluetooth =
            await BluetoothPrinterService.daftarPerangkatTerpasang();
      } catch (e) {
        _infoBluetooth = '$e'.replaceFirst('Exception: ', '');
      }
    }
    if (mounted) {
      setStateIfMounted(() {
        _namaController.text = IdentitasMesin.instance.namaMesin;
        _printerLaci = PengaturanLaci.instance.namaPrinter;
        _pinAlternatif = PengaturanLaci.instance.pinAlternatif;
        _modePrinterMobile = PengaturanLaci.instance.modePrinterMobile;
        _alamatBluetooth = PengaturanLaci.instance.alamatBluetooth;
        _namaBluetooth = PengaturanLaci.instance.namaBluetooth;
        _ipPrinterMobileCtrl.text = PengaturanLaci.instance.ipPrinterMobile;
        _portPrinterMobileCtrl.text =
            PengaturanLaci.instance.portPrinterMobile.toString();
        _bukaLaciMobile = PengaturanLaci.instance.bukaLaciMobile;
        _lebarKertasMobile = PengaturanStruk.instance.lebarKertasMm;
        _ukuranFontStruk = PengaturanStruk.instance.ukuranFont;
        _caraBayarDefaultId = PengaturanPembayaran.instance.caraBayarDefaultId;
        _formatNomorStruk = PengaturanNomorStruk.instance.format;
        _kodeDeviceStrukController.text =
            PengaturanNomorStruk.instance.kodeDeviceKustom ??
                PengaturanNomorStruk.kodeDeviceDariId(
                    IdentitasMesin.instance.idMesin);
        _timeoutSesiController.text =
            PengaturanSesiLokal.instance.timeoutMenit.toString();
        _updateOtomatis = PengaturanUpdate.instance.otomatis;
        _izinkanEditTransaksi = pengaturanEdit['global'] == true;
        _bolehUbahEditTransaksiGlobal =
            pengaturanEdit['bolehUbahGlobal'] == true;
        _bolehUbahSetujuiSendiri =
            pengaturanSetujuiSendiri['bolehUbah'] == true ||
                Sesi.instance.isAdmin;
        _setujuiSendiriSemua = pengaturanSetujuiSendiri['semua'] == true;
        _setujuiSendiriBast = pengaturanSetujuiSendiri['bast'] == true;
        _setujuiSendiriPr = pengaturanSetujuiSendiri['pr'] == true;
        _setujuiSendiriPo = pengaturanSetujuiSendiri['po'] == true;
        _setujuiSendiriPembayaranVendor =
            pengaturanSetujuiSendiri['pembayaranVendor'] == true;
        _setujuiSendiriUangMuka = pengaturanSetujuiSendiri['uangMuka'] == true;
        _setujuiSendiriLpj = pengaturanSetujuiSendiri['lpj'] == true;
        _setujuiSendiriKas = pengaturanSetujuiSendiri['kas'] == true;
        _setujuiSendiriReimbursement =
            pengaturanSetujuiSendiri['reimbursement'] == true;
        _memuat = false;
      });
    }
  }

  void _segarkanContohNomorStruk() {
    if (mounted) setStateIfMounted(() {});
  }

  String _contohNomorStruk(FormatNomorStruk format) {
    if (format != FormatNomorStruk.deviceTanggalUrut) return format.contoh;
    final kodeDevice = _kodeDeviceStrukController.text
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final kode = kodeDevice.isEmpty
        ? PengaturanNomorStruk.kodeDeviceDariId(IdentitasMesin.instance.idMesin)
        : kodeDevice;
    return '${kode}0608202600001';
  }

  Future<void> _simpan() async {
    setStateIfMounted(() => _menyimpan = true);
    await IdentitasMesin.instance.simpanNamaMesin(_namaController.text.trim());
    if (mounted) {
      setStateIfMounted(() => _menyimpan = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Nama mesin tersimpan.')));
    }
  }

  Future<void> _simpanLaci() async {
    setStateIfMounted(() => _menyimpanLaci = true);
    try {
      await PengaturanStruk.instance.simpanKertasDanFont(
        lebarMm: _lebarKertasMobile,
        ukuranFont: _ukuranFontStruk,
      );
      await PengaturanLaci.instance
          .simpan(namaPrinter: _printerLaci, pinAlternatif: _pinAlternatif);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Pengaturan printer struk, ukuran font & laci kasir tersimpan.'),
        ));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpanLaci = false);
    }
  }

  Future<void> _tesCetakStrukWindows() async {
    setStateIfMounted(() => _tesStrukWindowsBerjalan = true);
    try {
      await PengaturanStruk.instance.simpanKertasDanFont(
        lebarMm: _lebarKertasMobile,
        ukuranFont: _ukuranFontStruk,
      );
      await PengaturanLaci.instance
          .simpan(namaPrinter: _printerLaci, pinAlternatif: _pinAlternatif);
      final aktif = await printerKasirAktifTerdeteksi(namaPrinter: _printerLaci);
      if (!aktif) {
        throw Exception(
          'Printer kasir belum terdeteksi aktif di Windows. Pilih printer struk yang menyala terlebih dahulu.',
        );
      }
      final bytes = BluetoothPrinterService.buatBytesTesCetak(
        namaToko: Sesi.instance.tokoNama,
        namaPrinter: _printerLaci ?? '(Printer Default Windows)',
        alamatPrinter: 'USB / Spooler Windows',
        lebarKertasMm: _lebarKertasMobile,
        ukuranFont: _ukuranFontStruk,
        modeDotMatrixTanpaLogo: !Sesi.instance.cetakLogoStruk,
      );
      await cetakRawKasir(
        bytes,
        namaPrinter: _printerLaci,
        namaDokumen: 'Tes Ukuran Font Struk',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Tes cetak struk berhasil dikirim ke printer kasir Windows!'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tes cetak gagal: $e')),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _tesStrukWindowsBerjalan = false);
    }
  }

  Future<void> _simpanPembayaran() async {
    final menit = int.tryParse(_timeoutSesiController.text.trim());
    if (menit == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Timeout sesi wajib diisi dalam angka menit.')));
      return;
    }

    setStateIfMounted(() => _menyimpanPembayaran = true);
    await PengaturanPembayaran.instance
        .simpan(caraBayarDefaultId: _caraBayarDefaultId);
    await PengaturanNomorStruk.instance.simpan(
      format: _formatNomorStruk,
      kodeDevice: _kodeDeviceStrukController.text,
    );
    await PengaturanSesiLokal.instance.simpanTimeoutMenit(menit);
    if (mounted) {
      setStateIfMounted(() {
        _menyimpanPembayaran = false;
        _kodeDeviceStrukController.text =
            PengaturanNomorStruk.instance.kodeDeviceKustom ??
                PengaturanNomorStruk.kodeDeviceDariId(
                    IdentitasMesin.instance.idMesin);
        _timeoutSesiController.text =
            PengaturanSesiLokal.instance.timeoutMenit.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Preferensi POS tersimpan. Timeout sesi: ${PengaturanSesiLokal.instance.timeoutMenit} menit.')));
    }
  }

  Future<void> _segarkanBluetoothMobile() async {
    setStateIfMounted(() {
      _memuatBluetooth = true;
      _infoBluetooth = null;
    });
    try {
      final list = await BluetoothPrinterService.daftarPerangkatTerpasang();
      if (!mounted) return;
      setStateIfMounted(() {
        _daftarBluetooth = list;
        if (_alamatBluetooth.isEmpty) {
          final auto = BluetoothPrinterService.cariPrinterOtomatis(list);
          if (auto != null) {
            _alamatBluetooth = auto.alamat;
            _namaBluetooth = auto.nama;
          }
        }
      });
    } catch (e) {
      if (mounted) {
        setStateIfMounted(
          () => _infoBluetooth = '$e'.replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memuatBluetooth = false);
    }
  }

  /// Dialog bantuan langkah perbaikan printer (menggantikan snackbar mentah).
  void _tampilkanBantuanPrinter(String judul, String pesan) {
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(judul),
        content: SingleChildScrollView(
          child: Text('$pesan\n\nLangkah cepat:\n'
              '1. Pastikan printer menyala (lampu hijau) dan kertas terpasang.\n'
              '2. Ketuk "Pasang Printer" (PIN biasanya 0000 atau 1234).\n'
              '3. Matikan Bluetooth HP/tablet lain yang mungkin tersambung ke printer yang sama.\n'
              '4. Ketuk "Tes Koneksi Printer", lalu "Tes Cetak Struk".'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(d).pop(),
              child: const Text('Tutup')),
        ],
      ),
    );
  }

  /// Memasang (pair/bond) printer Bluetooth terpilih dari dalam aplikasi
  /// sehingga kasir tidak perlu keluar ke Pengaturan Bluetooth tablet.
  Future<void> _pasangPrinterBluetooth() async {
    final alamat = _alamatBluetooth.trim();
    if (alamat.isEmpty) return;
    setStateIfMounted(() => _memuatBluetooth = true);
    try {
      await BluetoothPrinterService.pasangPerangkat(alamat);
      await _segarkanBluetoothMobile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Printer berhasil dipasang (paired).')),
        );
      }
    } catch (e) {
      if (mounted) {
        _tampilkanBantuanPrinter(
            'Gagal memasang printer', BluetoothPrinterService.pesanRamah(e));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memuatBluetooth = false);
    }
  }

  /// Uji sambung ke printer tanpa mengirim data cetak.
  Future<void> _ujiKoneksiPrinterBluetooth() async {
    final alamat = _alamatBluetooth.trim();
    if (alamat.isEmpty) return;
    setStateIfMounted(() => _ujiKoneksiBerjalan = true);
    try {
      await BluetoothPrinterService.ujiKoneksi(alamat);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Printer tersambung dan siap mencetak struk.')),
        );
      }
    } catch (e) {
      if (mounted) {
        _tampilkanBantuanPrinter(
            'Printer belum tersambung', BluetoothPrinterService.pesanRamah(e));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _ujiKoneksiBerjalan = false);
    }
  }

  Future<void> _simpanPrinterMobile() async {
    setStateIfMounted(() => _menyimpanLaci = true);
    try {
      final port = int.tryParse(_portPrinterMobileCtrl.text.trim()) ?? 9100;
      await PengaturanStruk.instance.simpanKertasDanFont(
        lebarMm: _lebarKertasMobile,
        ukuranFont: _ukuranFontStruk,
      );
      await PengaturanLaci.instance.simpan(
        namaPrinter: _printerLaci,
        pinAlternatif: _pinAlternatif,
        modePrinterMobile: _modePrinterMobile,
        alamatBluetooth: _alamatBluetooth,
        namaBluetooth: _namaBluetooth,
        ipPrinterMobile: _ipPrinterMobileCtrl.text.trim(),
        portPrinterMobile: port,
        bukaLaciMobile: _bukaLaciMobile,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Pengaturan printer Tablet/Android tersimpan.'),
          ),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpanLaci = false);
    }
  }

  Future<void> _tesCetakPrinterMobile() async {
    setStateIfMounted(() => _tesLaciBerjalan = true);
    try {
      await _simpanPrinterMobile();
      final bytes = BluetoothPrinterService.buatBytesTesCetak(
        namaToko: Sesi.instance.tokoNama,
        namaPrinter:
            _namaBluetooth.isEmpty ? 'Thermal Printer' : _namaBluetooth,
        alamatPrinter: _modePrinterMobile == 'bluetooth'
            ? _alamatBluetooth
            : '${_ipPrinterMobileCtrl.text.trim()}:${_portPrinterMobileCtrl.text.trim()}',
        lebarKertasMm: _lebarKertasMobile,
        ukuranFont: _ukuranFontStruk,
        modeDotMatrixTanpaLogo: !Sesi.instance.cetakLogoStruk,
      );
      if (_modePrinterMobile == 'bluetooth') {
        if (_alamatBluetooth.trim().isEmpty) {
          throw Exception(
            'Pilih perangkat printer Bluetooth terlebih dahulu dari daftar.',
          );
        }
        await BluetoothPrinterService.cetakEscPosBluetooth(
          alamat: _alamatBluetooth,
          bytes: bytes,
          bukaLaci: _bukaLaciMobile,
          pinAlternatif: _pinAlternatif,
        );
      } else if (_modePrinterMobile == 'tcp') {
        await cetakEscPosViaTcp(
          host: _ipPrinterMobileCtrl.text.trim(),
          port: int.tryParse(_portPrinterMobileCtrl.text.trim()) ?? 9100,
          bytes: bytes,
          bukaLaci: _bukaLaciMobile,
          pinAlternatif: _pinAlternatif,
        );
      } else {
        throw Exception(
          'Untuk mode Layanan Cetak Sistem / PDF, silakan uji langsung lewat tombol Cetak Struk pada transaksi.',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tes cetak struk berhasil dikirim!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Tes cetak gagal: ${BluetoothPrinterService.pesanRamah(e)}')),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _tesLaciBerjalan = false);
    }
  }

  Future<void> _periksaDanPasangUpdateAplikasi() async {
    if (_memeriksaUpdateAplikasi || !mounted) return;
    setStateIfMounted(() => _memeriksaUpdateAplikasi = true);
    try {
      final infoPkg = await PackageInfo.fromPlatform();
      final hasil = await UpdateChecker.cekTerbaru(
        repoOwner: 'Zishof',
        repoName: 'zishof-platform',
        versiSaatIni: infoPkg.version,
        assetKeyword: AppProductProfile.aktif.updateAssetKeyword,
        tagPrefix: AppProductProfile.aktif.tagRilisPrefix,
      );
      if (!mounted) return;
      if (hasil == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Aplikasi sudah menggunakan versi terbaru (v${infoPkg.version}).'),
          ),
        );
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.android) {
        if (hasil.urlApk == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Versi ${hasil.versi} tersedia, namun paket APK untuk varian ini belum ditemukan.'),
            ),
          );
          return;
        }
        final dipasang = await PengaturanUpdate.instance
            .pasangUpdateAndroidInteraktif(
              context,
              hasil,
              assetKeyword: AppProductProfile.aktif.updateAssetKeyword,
            )
            .catchError((_) => false);
        if (!dipasang && mounted) {
          await launchUrl(Uri.parse(hasil.urlApk!),
              mode: LaunchMode.externalApplication);
        }
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.windows) {
        if (hasil.urlExe == null && hasil.urlPaketWindows == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Versi ${hasil.versi} tersedia, namun installer Windows untuk varian ini belum ditemukan.'),
            ),
          );
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Mengunduh dan memasang pembaruan v${hasil.versi}... Aplikasi akan terbuka kembali otomatis.'),
          ),
        );
        final dipasang = await PengaturanUpdate.instance
            .cobaPasangOtomatis(hasil, paksaKlikPengguna: true)
            .catchError((_) => false);
        if (!dipasang && mounted) {
          final url = hasil.urlExe ?? hasil.urlPaketWindows;
          if (url != null) {
            await launchUrl(Uri.parse(url),
                mode: LaunchMode.externalApplication);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memeriksa pembaruan: $e')),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memeriksaUpdateAplikasi = false);
    }
  }

  /// Kartu pengaturan Printer Struk & Laci Kasir khusus Tablet/HP Android.
  /// Menerapkan Responsive Width Containment memakai [Wrap] dan `isExpanded: true`.
  Widget _bangunKartuPrinterMobile(BuildContext context) {
    final adaTerpilihDiList =
        _daftarBluetooth.any((d) => d.alamat == _alamatBluetooth);
    return AppFormSection(
      judul: 'Printer Struk & Laci Kasir (Bluetooth / Tablet)',
      deskripsi:
          'Atur printer thermal Bluetooth atau jaringan untuk cetak struk langsung dari Tablet/HP Android tanpa aplikasi tambahan.',
      children: [
        DropdownButtonFormField<String>(
          value: const ['bluetooth', 'tcp', 'sistem']
                  .contains(_modePrinterMobile)
              ? _modePrinterMobile
              : 'bluetooth',
          isExpanded: true,
          decoration:
              const InputDecoration(labelText: 'Metode Koneksi Printer'),
          items: const [
            DropdownMenuItem(
              value: 'bluetooth',
              child: Text('Bluetooth Thermal Langsung (Rekomendasi Tablet)',
                  overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 'tcp',
              child: Text('Printer Thermal Jaringan LAN / Wi-Fi (Port 9100)',
                  overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 'sistem',
              child: Text('Layanan Cetak Sistem Android / Ekspor PDF',
                  overflow: TextOverflow.ellipsis),
            ),
          ],
          onChanged: (v) {
            if (v != null) setStateIfMounted(() => _modePrinterMobile = v);
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<double>(
          value: PengaturanStruk.opsiLebarKertasMm.contains(_lebarKertasMobile)
              ? _lebarKertasMobile
              : 58,
          isExpanded: true,
          decoration:
              const InputDecoration(labelText: 'Ukuran Kertas Struk Thermal'),
          items: PengaturanStruk.opsiLebarKertasMm
              .map(
                (mm) => DropdownMenuItem<double>(
                  value: mm,
                  child: Text(
                    mm == 58
                        ? '58 mm (Umum untuk Printer Bluetooth Portable/Tablet)'
                        : '${mm.toInt()} mm',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setStateIfMounted(() => _lebarKertasMobile = v);
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: PengaturanStruk.opsiUkuranFont.contains(_ukuranFontStruk)
              ? _ukuranFontStruk
              : 'normal',
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Ukuran Font Tulisan Struk',
          ),
          items: PengaturanStruk.opsiUkuranFont
              .map(
                (f) => DropdownMenuItem<String>(
                  value: f,
                  child: Text(
                    PengaturanStruk.labelUkuranFont(f),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setStateIfMounted(() => _ukuranFontStruk = v);
          },
        ),
        if (_modePrinterMobile == 'bluetooth') ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _alamatBluetooth.isEmpty ? '' : _alamatBluetooth,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Perangkat Printer Bluetooth (Paired)',
            ),
            items: [
              const DropdownMenuItem<String>(
                value: '',
                child: Text('(Otomatis deteksi / Tanya saat Cetak Struk)',
                    overflow: TextOverflow.ellipsis),
              ),
              if (_alamatBluetooth.isNotEmpty && !adaTerpilihDiList)
                DropdownMenuItem<String>(
                  value: _alamatBluetooth,
                  child: Text(
                    '${_namaBluetooth.isEmpty ? 'Printer Tersimpan' : _namaBluetooth} ($_alamatBluetooth)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ..._daftarBluetooth.map(
                (d) => DropdownMenuItem<String>(
                  value: d.alamat,
                  child: Text(d.labelTampil, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            onChanged: (v) {
              final addr = v ?? '';
              PerangkatBluetoothPrinter? match;
              for (final d in _daftarBluetooth) {
                if (d.alamat == addr) {
                  match = d;
                  break;
                }
              }
              setStateIfMounted(() {
                _alamatBluetooth = addr;
                if (match != null) _namaBluetooth = match.nama;
              });
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _memuatBluetooth ? null : _segarkanBluetoothMobile,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(
                  _memuatBluetooth
                      ? 'Memuat Bluetooth...'
                      : 'Muat / Izinkan Bluetooth',
                ),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    BluetoothPrinterService.bukaPengaturanBluetoothOs(),
                icon: const Icon(Icons.bluetooth_searching, size: 16),
                label: const Text('Buka Pengaturan Bluetooth Tablet'),
              ),
              OutlinedButton.icon(
                onPressed: (_alamatBluetooth.trim().isEmpty || _memuatBluetooth)
                    ? null
                    : _pasangPrinterBluetooth,
                icon: const Icon(Icons.link, size: 16),
                label: const Text('Pasang Printer'),
              ),
              OutlinedButton.icon(
                onPressed: (_alamatBluetooth.trim().isEmpty || _memuatBluetooth)
                    ? null
                    : _ujiKoneksiPrinterBluetooth,
                icon: const Icon(Icons.wifi_tethering, size: 16),
                label: Text(_ujiKoneksiBerjalan
                    ? 'Menguji...'
                    : 'Tes Koneksi Printer'),
              ),
            ],
          ),
          if (_infoBluetooth != null) ...[
            const SizedBox(height: 8),
            Text(
              _infoBluetooth!,
              style: const TextStyle(fontSize: 12, color: Colors.orange),
            ),
          ],
        ] else if (_modePrinterMobile == 'tcp') ...[
          const SizedBox(height: 12),
          AppFormTextField(
            label: 'Alamat IP Printer Thermal (mis. 192.168.1.200)',
            controller: _ipPrinterMobileCtrl,
          ),
          AppFormTextField(
            label: 'Port TCP (Default: 9100)',
            controller: _portPrinterMobileCtrl,
            keyboardType: TextInputType.number,
          ),
        ],
        const SizedBox(height: 10),
        AppFormSwitchTile(
          title: 'Buka Laci Kasir Otomatis Saat Cetak Struk',
          subtitle:
              'Aktifkan bila laci uang (RJ11) terhubung ke printer thermal ini.',
          value: _bukaLaciMobile,
          onChanged: (v) => setStateIfMounted(() => _bukaLaciMobile = v),
        ),
        if (_bukaLaciMobile)
          AppFormSwitchTile(
            title: 'Pin Alternatif Laci (Pin 5)',
            subtitle: 'Gunakan bila laci tidak terbuka dengan Pin 2 standar.',
            value: _pinAlternatif,
            onChanged: (v) => setStateIfMounted(() => _pinAlternatif = v),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            AppTombolAksi(
              icon: Icons.save_outlined,
              label: 'Simpan Pengaturan Printer',
              warna: AppColors.teal,
              onPressed: _menyimpanLaci ? null : _simpanPrinterMobile,
            ),
            if (_modePrinterMobile != 'sistem')
              AppTombolAksi(
                icon: Icons.print_outlined,
                label: _tesLaciBerjalan ? 'Mencetak...' : 'Tes Cetak Struk',
                warna: AppColors.warning,
                onPressed: _tesLaciBerjalan ? null : _tesCetakPrinterMobile,
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _tesLaci() async {
    setStateIfMounted(() => _tesLaciBerjalan = true);
    try {
      await bukaLaciKasir(
          pinAlternatif: _pinAlternatif, namaPrinter: _printerLaci);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Perintah buka laci terkirim.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _tesLaciBerjalan = false);
    }
  }

  /// Menyimpan perubahan sakelar ON/OFF izin menyetujui dokumen buatan sendiri
  /// ke server (`pengaturan_setujui_sendiri_simpan`). Seluruh opsi memiliki
  /// nilai default OFF (`false`) dan hanya dapat diubah oleh Administrator.
  Future<void> _ubahSetujuiSendiri(String kunci, bool nilai) async {
    if (!_bolehUbahSetujuiSendiri || _menyimpanSetujuiSendiri) return;
    final messenger = ScaffoldMessenger.of(context);
    setStateIfMounted(() => _menyimpanSetujuiSendiri = true);
    try {
      final hasil = await ApiClient.instance.aksi(
        'pengaturan_setujui_sendiri_simpan',
        {kunci: nilai},
      );
      if (!mounted) return;
      setStateIfMounted(() {
        _setujuiSendiriSemua = hasil['semua'] == true;
        _setujuiSendiriBast = hasil['bast'] == true;
        _setujuiSendiriPr = hasil['pr'] == true;
        _setujuiSendiriPo = hasil['po'] == true;
        _setujuiSendiriPembayaranVendor = hasil['pembayaranVendor'] == true;
        _setujuiSendiriUangMuka = hasil['uangMuka'] == true;
        _setujuiSendiriLpj = hasil['lpj'] == true;
        _setujuiSendiriKas = hasil['kas'] == true;
        _setujuiSendiriReimbursement = hasil['reimbursement'] == true;
      });
      messenger.showSnackBar(const SnackBar(
        content: Text(
            'Konfigurasi persetujuan dokumen sendiri berhasil disimpan di server.'),
      ));
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
            SnackBar(content: Text('Gagal menyimpan konfigurasi: $e')));
      }
    } finally {
      if (mounted) {
        setStateIfMounted(() => _menyimpanSetujuiSendiri = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_memuat) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AppFormSection(
          judul: 'Identitas Mesin',
          deskripsi:
              'Identitas fisik perangkat ini dikirim di setiap transaksi supaya laporan bisa membedakan mesin atau HP kasir yang dipakai.',
          children: [
            AppReadonlyField(
              label: 'ID Mesin',
              value: IdentitasMesin.instance.idMesin,
              helperText: 'Dibuat otomatis dan bersifat permanen.',
            ),
            AppFormTextField(
              label: 'Nama Mesin',
              controller: _namaController,
              hintText: 'mis. Kasir Depan',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: AppTombolAksi(
                icon: Icons.save_outlined,
                label: 'Simpan',
                onPressed: _menyimpan ? null : _simpan,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _pengaturanTema(context),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Preferensi POS',
          deskripsi:
              'Atur pilihan awal di panel pembayaran. Preferensi ini hanya berlaku untuk perangkat ini.',
          children: [
            DropdownButtonFormField<int?>(
              value: Sesi.instance.caraBayar
                      .any((c) => c.id == _caraBayarDefaultId)
                  ? _caraBayarDefaultId
                  : null,
              dropdownColor: AppColors.cardBgOf(context),
              style: TextStyle(color: AppColors.textPrimaryOf(context)),
              decoration:
                  const InputDecoration(labelText: 'Metode Pembayaran Default'),
              items: [
                const DropdownMenuItem<int?>(
                    value: null, child: Text('Otomatis (Tunai jika ada)')),
                ...Sesi.instance.caraBayar.map((c) =>
                    DropdownMenuItem<int?>(value: c.id, child: Text(c.nama))),
              ],
              onChanged: (v) => setStateIfMounted(() {
                _caraBayarDefaultId = v;
              }),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<FormatNomorStruk>(
              value: _formatNomorStruk,
              dropdownColor: AppColors.cardBgOf(context),
              style: TextStyle(color: AppColors.textPrimaryOf(context)),
              decoration:
                  const InputDecoration(labelText: 'Format Nomor Struk'),
              items: FormatNomorStruk.values
                  .map(
                    (format) => DropdownMenuItem(
                      value: format,
                      child: Text(
                          '${format.label} (${_contohNomorStruk(format)})'),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setStateIfMounted(() {
                _formatNomorStruk = v ?? FormatNomorStruk.defaultPos;
              }),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _kodeDeviceStrukController,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
                LengthLimitingTextInputFormatter(8),
              ],
              decoration: InputDecoration(
                labelText: 'Kode Device Struk',
                helperText:
                    'Default dari ID Mesin. Dipakai pada format kode device + tanggal + nomor urut.',
                suffixIcon: IconButton(
                  tooltip: 'Kembalikan ke kode dari ID Mesin',
                  icon: const Icon(Icons.restore_outlined),
                  onPressed: () => setStateIfMounted(() {
                    _kodeDeviceStrukController.text =
                        PengaturanNomorStruk.kodeDeviceDariId(
                            IdentitasMesin.instance.idMesin);
                  }),
                ),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _timeoutSesiController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Timeout Sesi Lokal (menit)',
                helperText:
                    'Setelah aplikasi ditutup/background melebihi nilai ini, pengguna wajib login ulang.',
                suffixText: 'menit',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: AppTombolAksi(
                icon: Icons.save_outlined,
                label: _menyimpanPembayaran
                    ? 'Menyimpan...'
                    : 'Simpan Preferensi POS',
                onPressed: _menyimpanPembayaran ? null : _simpanPembayaran,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Keamanan & Koreksi Transaksi',
          deskripsi:
              'Kebijakan global server. Jika aktif, seluruh toko mengizinkan koreksi; otorisasi admin/supervisor tetap wajib.',
          children: [
            AppFormSwitchTile(
              title: 'Izinkan Edit Transaksi dari Riwayat Penjualan',
              subtitle: _izinkanEditTransaksi
                  ? 'AKTIF GLOBAL — izin ini menang untuk seluruh toko.'
                  : 'NONAKTIF GLOBAL — keputusan mengikuti konfigurasi toko aktif.',
              value: _izinkanEditTransaksi,
              onChanged: _bolehUbahEditTransaksiGlobal &&
                      !_menyimpanEditTransaksiGlobal
                  ? (nilai) async {
                      final messenger = ScaffoldMessenger.of(context);
                      setStateIfMounted(
                          () => _menyimpanEditTransaksiGlobal = true);
                      try {
                        // ONLINE-ONLY: ini pengaturan GLOBAL lintas perangkat.
                        // Diantre, dua kasir dapat bekerja dengan aturan berbeda
                        // sampai antreannya terkirim -- dan tidak seorang pun
                        // tahu aturan mana yang sedang berlaku.
                        final hasil = await ApiClient.instance.aksi(
                            'pengaturan_edit_transaksi_global_simpan',
                            {'aktif': nilai});
                        if (!mounted) return;
                        setStateIfMounted(() =>
                            _izinkanEditTransaksi = hasil['global'] == true);
                        messenger.showSnackBar(const SnackBar(
                            content: Text(
                                'Kebijakan global edit transaksi tersimpan di server.')));
                      } catch (error) {
                        if (mounted) {
                          messenger.showSnackBar(SnackBar(
                              content: Text('Gagal menyimpan: $error')));
                        }
                      } finally {
                        if (mounted) {
                          setStateIfMounted(
                              () => _menyimpanEditTransaksiGlobal = false);
                        }
                      }
                    }
                  : null,
            ),
            const AppInfoBanner(
              icon: Icons.verified_user_outlined,
              color: AppColors.info,
              text:
                  'Sakelar ini tidak memberikan hak baru. Server memeriksa kebijakan global/per toko dan hak admin/supervisor ketika detail dibuka maupun saat koreksi disimpan.',
            ),
          ],
        ),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Otorisasi & Persetujuan Dokumen (Setujui Dokumen Sendiri)',
          deskripsi:
              'Atur apakah pembuat/pengaju dokumen yang memiliki hak persetujuan (Approve) diizinkan menyetujui dokumen yang dibuatnya sendiri. Secara bawaan (default) semua diatur OFF (Tidak Boleh Disetujui Sendiri).',
          children: [
            AppFormSwitchTile(
              title: 'Izinkan Setujui Dokumen Sendiri di Semua Modul (Master)',
              subtitle: _setujuiSendiriSemua
                  ? 'ON — Pembuat dokumen berhak approve dapat menyetujui dokumen buatannya sendiri di seluruh modul.'
                  : 'OFF (Default) — Mengikuti pengaturan ON/OFF masing-masing modul di bawah.',
              value: _setujuiSendiriSemua,
              onChanged: _bolehUbahSetujuiSendiri && !_menyimpanSetujuiSendiri
                  ? (v) => _ubahSetujuiSendiri('semua', v)
                  : null,
            ),
            const Divider(height: 16),
            AppFormSwitchTile(
              title: 'Penerimaan Barang / Jasa (BAST)',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriBast)
                  ? 'ON — Pembuat BAST diizinkan menyetujui Penerimaan Barang yang dibuatnya sendiri.'
                  : 'OFF (Default) — Pembuat BAST tidak boleh menyetujui Penerimaan Barang buatannya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriBast,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('bast', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Permintaan Pembelian (Purchase Request / PR)',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriPr)
                  ? 'ON — Pembuat PR diizinkan menyetujui Permintaan Pembelian buatannya sendiri.'
                  : 'OFF (Default) — Pembuat PR tidak boleh menyetujui Permintaan Pembelian buatannya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriPr,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('pr', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Pemesanan Pembelian (Purchase Order / PO)',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriPo)
                  ? 'ON — Pembuat PO diizinkan menyetujui Pemesanan Pembelian buatannya sendiri.'
                  : 'OFF (Default) — Pembuat PO tidak boleh menyetujui Pemesanan Pembelian buatannya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriPo,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('po', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Pembayaran Vendor (DPC) & Realisasi Transitori',
              subtitle: (_setujuiSendiriSemua ||
                      _setujuiSendiriPembayaranVendor)
                  ? 'ON — Pembuat dokumen pembayaran vendor diizinkan menyetujui/merealisasikan sendiri.'
                  : 'OFF (Default) — Pembuat dokumen pembayaran vendor tidak boleh menyetujui sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriPembayaranVendor,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('pembayaranVendor', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Pengajuan Uang Muka & Dana Talangan',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriUangMuka)
                  ? 'ON — Pemohon Uang Muka / Dana Talangan diizinkan menyetujui pengajuannya sendiri.'
                  : 'OFF (Default) — Pemohon tidak boleh menyetujui Uang Muka / Dana Talangan miliknya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriUangMuka,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('uangMuka', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Pertanggungjawaban (LPJ Uang Muka & Kas Besar)',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriLpj)
                  ? 'ON — Pembuat LPJ diizinkan menyetujui pertanggungjawabannya sendiri.'
                  : 'OFF (Default) — Pembuat LPJ tidak boleh menyetujui pertanggungjawabannya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriLpj,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('lpj', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Kas Besar, Kas Kecil & Penggantian Kas Kecil',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriKas)
                  ? 'ON — Pembuat dokumen kas diizinkan menyetujui pengajuannya sendiri.'
                  : 'OFF (Default) — Pembuat dokumen kas tidak boleh menyetujui pengajuannya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriKas,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('kas', v)
                  : null,
            ),
            AppFormSwitchTile(
              title: 'Reimbursement / Klaim Pegawai',
              subtitle: (_setujuiSendiriSemua || _setujuiSendiriReimbursement)
                  ? 'ON — Pengaju Reimbursement diizinkan menyetujui klaim miliknya sendiri.'
                  : 'OFF (Default) — Pengaju Reimbursement tidak boleh menyetujui klaim miliknya sendiri.',
              value: _setujuiSendiriSemua || _setujuiSendiriReimbursement,
              onChanged: _bolehUbahSetujuiSendiri &&
                      !_menyimpanSetujuiSendiri &&
                      !_setujuiSendiriSemua
                  ? (v) => _ubahSetujuiSendiri('reimbursement', v)
                  : null,
            ),
            const AppInfoBanner(
              icon: Icons.admin_panel_settings_outlined,
              color: AppColors.info,
              text:
                  'Seluruh opsi di atas secara bawaan bernilai OFF (Tidak Boleh Disetujui oleh Pengaju Sendiri). Hanya Administrator yang dapat mengubah pengaturan ini.',
            ),
          ],
        ),
        if (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.android) ...[
          const SizedBox(height: 16),
          AppFormSection(
            judul: 'Pembaruan Aplikasi',
            deskripsi: defaultTargetPlatform == TargetPlatform.android
                ? 'Unduh dan pasang pembaruan APK terbaru langsung dari dalam aplikasi tablet tanpa perlu membuka browser.'
                : 'Paket komponen diperiksa dan diverifikasi dari GitHub Releases. Aplikasi akan dibuka kembali setelah pemasangan.',
            children: [
              if (defaultTargetPlatform == TargetPlatform.windows)
                AppFormSwitchTile(
                  title: 'Silent update otomatis',
                  subtitle:
                      'Aktif secara default. Windows mungkin tetap meminta konfirmasi UAC jika aplikasi terpasang di Program Files.',
                  value: _updateOtomatis,
                  onChanged: (v) async {
                    await PengaturanUpdate.instance.simpanOtomatis(v);
                    if (mounted) setStateIfMounted(() => _updateOtomatis = v);
                  },
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: AppTombolAksi(
                  icon: Icons.system_update_alt,
                  label: _memeriksaUpdateAplikasi
                      ? 'Memeriksa Pembaruan...'
                      : 'Cek & Perbarui Aplikasi Sekarang',
                  onPressed: _memeriksaUpdateAplikasi
                      ? null
                      : _periksaDanPasangUpdateAplikasi,
                ),
              ),
            ],
          ),
        ],
        if (defaultTargetPlatform == TargetPlatform.windows) ...[
          const SizedBox(height: 16),
          AppFormSection(
            judul: 'Printer Struk, Ukuran Font & Cash Drawer',
            deskripsi:
                'Atur printer struk thermal/dot-matrix, lebar kertas (58mm/80mm), ukuran font tulisan struk (Normal seperti KantinQu atau Kecil/Ramping), serta laci kasir.',
            children: [
              DropdownButtonFormField<String?>(
                value: _daftarPrinter.any((p) => p.name == _printerLaci)
                    ? _printerLaci
                    : null,
                isExpanded: true,
                dropdownColor: AppColors.cardBgOf(context),
                style: TextStyle(color: AppColors.textPrimaryOf(context)),
                decoration:
                    const InputDecoration(labelText: 'Printer Struk & Laci'),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('(Ikut printer default Windows)',
                          overflow: TextOverflow.ellipsis)),
                  ..._daftarPrinter.map((p) => DropdownMenuItem<String?>(
                      value: p.name,
                      child: Text(p.name + (p.isDefault ? ' (default)' : ''),
                          overflow: TextOverflow.ellipsis))),
                ],
                onChanged: (v) => setStateIfMounted(() => _printerLaci = v),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<double>(
                value: PengaturanStruk.opsiLebarKertasMm
                        .contains(_lebarKertasMobile)
                    ? _lebarKertasMobile
                    : 58,
                isExpanded: true,
                dropdownColor: AppColors.cardBgOf(context),
                style: TextStyle(color: AppColors.textPrimaryOf(context)),
                decoration:
                    const InputDecoration(labelText: 'Ukuran Kertas Struk'),
                items: PengaturanStruk.opsiLebarKertasMm
                    .map(
                      (mm) => DropdownMenuItem<double>(
                        value: mm,
                        child: Text(
                          mm == 58
                              ? '58 mm (Standar Printer Thermal Kecil / KantinQu / TokoQu)'
                              : '${mm.toInt()} mm',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setStateIfMounted(() => _lebarKertasMobile = v);
                  }
                },
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                value: PengaturanStruk.opsiUkuranFont.contains(_ukuranFontStruk)
                    ? _ukuranFontStruk
                    : 'normal',
                isExpanded: true,
                dropdownColor: AppColors.cardBgOf(context),
                style: TextStyle(color: AppColors.textPrimaryOf(context)),
                decoration: const InputDecoration(
                  labelText: 'Ukuran Font Tulisan Struk',
                ),
                items: PengaturanStruk.opsiUkuranFont
                    .map(
                      (f) => DropdownMenuItem<String>(
                        value: f,
                        child: Text(
                          PengaturanStruk.labelUkuranFont(f),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setStateIfMounted(() => _ukuranFontStruk = v);
                  }
                },
              ),
              const SizedBox(height: 14),
              AppFormSwitchTile(
                title: 'Pin Alternatif (Pin 5)',
                subtitle:
                    'Aktifkan kalau laci tidak terbuka dengan pengaturan pin biasa (Pin 2).',
                value: _pinAlternatif,
                onChanged: (v) => setStateIfMounted(() => _pinAlternatif = v),
              ),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.start,
                children: [
                  AppTombolAksi(
                    icon: Icons.save_outlined,
                    label: 'Simpan Printer & Ukuran Font',
                    warna: AppColors.teal,
                    onPressed: _menyimpanLaci ? null : _simpanLaci,
                  ),
                  AppTombolAksi(
                    icon: Icons.print_outlined,
                    label: _tesStrukWindowsBerjalan
                        ? 'Mencetak...'
                        : 'Tes Cetak Struk',
                    warna: AppColors.primary,
                    onPressed:
                        _tesStrukWindowsBerjalan ? null : _tesCetakStrukWindows,
                  ),
                  AppTombolAksi(
                    icon: Icons.point_of_sale_outlined,
                    label: 'Tes Buka Laci',
                    warna: AppColors.warning,
                    onPressed: _tesLaciBerjalan ? null : _tesLaci,
                  ),
                ],
              ),
            ],
          ),
        ],
        if (defaultTargetPlatform != TargetPlatform.windows) ...[
          const SizedBox(height: 16),
          _bangunKartuPrinterMobile(context),
        ],
      ],
    );
  }
}

/// Pemilih warna aksen aplikasi -- berlaku langsung (tanpa restart) krn
/// [AppThemeController.ubahWarna] mengubah [AppColors.primary] sekaligus
/// memberitahu `ValueListenableBuilder` di main.dart utk membangun ulang
/// `MaterialApp` dgn `ColorScheme.fromSeed` yang baru.
Widget _pengaturanTema(BuildContext context) {
  return ValueListenableBuilder<AppThemeWarna>(
    valueListenable: AppThemeController.instance.warna,
    builder: (context, warnaAktif, _) {
      return AppFormSection(
        judul: 'Tampilan',
        deskripsi:
            'Pilih warna aksen aplikasi untuk perangkat ini. Berlaku langsung di semua layar.',
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: AppThemeWarna.values.map((w) {
              final terpilih = w == warnaAktif;
              return InkWell(
                onTap: () => AppThemeController.instance.ubahWarna(w),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 84,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: terpilih ? w.warna : AppColors.borderOf(context),
                      width: terpilih ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: w.warna,
                          shape: BoxShape.circle,
                        ),
                        child: terpilih
                            ? const Icon(Icons.check,
                                color: Colors.white, size: 18)
                            : null,
                      ),
                      const SizedBox(height: 6),
                      Text(w.label,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight:
                                  terpilih ? FontWeight.w700 : FontWeight.w500,
                              color: AppColors.textPrimaryOf(context))),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      );
    },
  );
}

class _TabProfilToko extends StatefulWidget {
  const _TabProfilToko();
  @override
  State<_TabProfilToko> createState() => _TabProfilTokoState();
}

class _TabProfilTokoState extends State<_TabProfilToko> with JejakGalat {
  /// Pilihan tri-state untuk satu perlakuan otomatis.
  ///
  /// "Ikut pengaturan global" sengaja dibuat pilihan tersendiri, bukan sekadar
  /// sakelar mati: tanpa itu, toko yang belum pernah disentuh tidak dapat
  /// dibedakan dari toko yang sengaja mematikannya, sehingga akan ikut menyala
  /// begitu global dinyalakan -- justru kebalikan dari maksud pengaturan per
  /// toko.
  Widget _pilihanOtomatis({
    required String label,
    required String keterangan,
    required bool? nilai,
    required bool global,
    required void Function(bool?)? onUbah,
  }) {
    final efektif = nilai ?? global;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(keterangan, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: Text('Ikut global (${global ? 'aktif' : 'nonaktif'})'),
              selected: nilai == null,
              onSelected: onUbah == null ? null : (_) => onUbah(null),
            ),
            ChoiceChip(
              label: const Text('Aktifkan'),
              selected: nilai == true,
              onSelected: onUbah == null ? null : (_) => onUbah(true),
            ),
            ChoiceChip(
              label: const Text('Matikan'),
              selected: nilai == false,
              onSelected: onUbah == null ? null : (_) => onUbah(false),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          efektif
              ? 'Berlaku sekarang: AKTIF untuk toko ini.'
              : 'Berlaku sekarang: NONAKTIF untuk toko ini.',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: efektif ? AppColors.warning : AppColors.textSecondary,
          ),
        ),
      ],
    );
  }

  /// Simpan pengaturan GLOBAL. Terpisah dari tombol Simpan profil toko karena
  /// cakupannya beda -- satu menyentuh semua toko, satunya hanya toko ini.
  Future<void> _simpanGlobalOtomatis({bool? bayar, bool? layani}) async {
    setStateIfMounted(() => _menyimpanGlobal = true);
    try {
      // Lokal dulu lalu dikirim; saat offline saklar tetap berubah dan
      // dikirim otomatis nanti. Kuncinya tetap supaya klik berulang hanya
      // menyisakan keadaan terakhir di antrean.
      final res = await prosesSimpanMaster(
        context,
        aksi: 'otomatis_pesanan_global_simpan',
        body: {
          if (bayar != null) 'bayar': bayar,
          if (layani != null) 'layani': layani,
        },
        kunci: 'otomatis_pesanan_global',
      );
      setStateIfMounted(() {
        // Saat terkirim, server yang menentukan; saat masih terantre, pakai
        // nilai yang baru saja dipilih pengguna supaya saklar tidak melompat
        // balik ke keadaan lama.
        final terantre = res['offline'] == true;
        _globalOtomatisBayar =
            terantre ? (bayar ?? _globalOtomatisBayar) : res['bayar'] == true;
        _globalOtomatisLayani = terantre
            ? (layani ?? _globalOtomatisLayani)
            : res['layani'] == true;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Pengaturan global tersimpan.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal menyimpan: $e')));
      }
    } finally {
      setStateIfMounted(() => _menyimpanGlobal = false);
    }
  }

  bool _memuat = true;
  bool _menyimpan = false;
  bool _memilihLogo = false;
  bool _memilihLogoPriceTag = false;
  String? _error;
  bool _bolehUbah = false;
  bool _bolehTransaksiStokHabis = false;
  bool _cetakLogoStruk = true;
  bool _globalIzinkanEditTransaksi = false;
  bool _izinkanEditTransaksiToko = false;

  /// Kebijakan UBAH HARGA per toko. Default AKTIF = semua pengguna boleh
  /// mengubah harga (perilaku lama). Bila dimatikan, hanya akun pada
  /// [_userBolehUbahHarga] yang boleh -- ditegakkan di server.
  /// Proses otomatis setelah lewat jam 24. Nilai per toko tri-state:
  /// null = ikut global, true/false = toko menentukan sendiri.
  bool? _otomatisBayarToko;
  bool? _otomatisLayaniToko;
  bool _globalOtomatisBayar = false;
  bool _globalOtomatisLayani = false;
  bool _menyimpanGlobal = false;

  bool _semuaBolehUbahHarga = true;
  final Set<String> _userBolehUbahHarga = <String>{};
  List<Map<String, dynamic>> _daftarPenggunaToko = [];
  bool _memuatPenggunaToko = false;

  /// Grup pengguna (Tbmrole / Hak Akses) yang boleh mengubah harga. Sifatnya
  /// ATAU terhadap [_userBolehUbahHarga]: pengguna lolos bila role-nya terpilih
  /// ATAU akunnya dipilih satu per satu.
  final Set<String> _roleBolehUbahHarga = <String>{};
  List<Map<String, dynamic>> _daftarHakAkses = [];
  bool _memuatHakAkses = false;
  String _cariHakAkses = '';

  /// Daftar Hak Akses (Tbmrole) utk pemilih grup pengguna
  /// (aksi server: hak_akses_list).
  Future<void> _muatHakAkses() async {
    if (_memuatHakAkses) return;
    setStateIfMounted(() => _memuatHakAkses = true);
    try {
      // ONLINE-ONLY: daftar hak akses menentukan siapa boleh apa. Salinan cache
      // yang basi akan menampilkan peran dengan wewenang yang sudah dicabut --
      // dan admin mengambil keputusan berdasarkan layar itu. Sama untuk daftar
      // pengguna toko dan pedagang di bawah.
      final hasil = await ApiClient.instance.aksi('hak_akses_list', {});
      if (!mounted) return;
      setStateIfMounted(() {
        _daftarHakAkses =
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memuat daftar hak akses: $e')));
      }
    } finally {
      setStateIfMounted(() => _memuatHakAkses = false);
    }
  }

  /// Daftar akun pengguna toko utk pemilih "boleh mengubah harga"
  /// (aksi server: pengguna_toko_list).
  Future<void> _muatPenggunaToko() async {
    if (_memuatPenggunaToko) return;
    setStateIfMounted(() => _memuatPenggunaToko = true);
    try {
      final hasil = await ApiClient.instance.aksi('pengguna_toko_list', {});
      if (!mounted) return;
      setStateIfMounted(() {
        _daftarPenggunaToko =
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memuat daftar pengguna: $e')));
      }
    } finally {
      setStateIfMounted(() => _memuatPenggunaToko = false);
    }
  }

  bool _tokoDemo = false;
  bool _bolehUbahTokoDemo = false;
  String _cakupanPejuangMode = 'SEMUA';
  final _cakupanPejuangCabang = TextEditingController();
  bool _cakupanHanyaPejuang = false;
  String? _logoStrukPath;
  String? _logoPriceTagPath;
  String _logoStrukMode = 'persegi';
  double _logoStrukSkala = 1;
  double _lebarKertasStrukMm = 58;
  String _ukuranFontStrukProfil = 'normal';
  double _marginKotakPriceTagMm = 2;
  final _kode = TextEditingController();
  final _nama = TextEditingController();
  final _alamat = TextEditingController();
  final _kota = TextEditingController();
  final _kodePos = TextEditingController();
  final _telp = TextEditingController();
  final _email = TextEditingController();
  final _picNama = TextEditingController();
  final _picHp = TextEditingController();
  final _npwp = TextEditingController();
  final _jamOperasional = TextEditingController();
  final _keterangan = TextEditingController();
  final _pesanTerimaKasih = TextEditingController();
  final _alasanTahan = TextEditingController();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    for (final c in [
      _kode,
      _nama,
      _alamat,
      _kota,
      _kodePos,
      _telp,
      _email,
      _picNama,
      _picHp,
      _npwp,
      _jamOperasional,
      _keterangan,
      _pesanTerimaKasih,
      _alasanTahan,
      _cakupanPejuangCabang
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      await PengaturanStruk.instance.muat();
      // Akun admin tidak terikat ke satu toko (tidak punya Pedagang), jadi
      // server TIDAK bisa menyimpulkan toko mana yang dimaksud -- toko harus
      // ikut dikirim. Selama ini tidak dikirim sama sekali, sehingga tab ini
      // selalu gagal untuk akun admin.
      final idToko = Sesi.instance.idTokoTerpilih;
      if (idToko == null) {
        throw Exception(
            'Belum ada toko yang dipilih. Pilih satu toko lewat kotak toko di '
            'kiri atas (sekarang masih "Semua Toko"), lalu buka tab ini lagi.');
      }
      // Dicatat SEBELUM permintaan dikirim, bukan sesudah. Kalau dicatat setelah
      // berhasil, permintaan yang gagal membuat penjaga di build() menganggap
      // toko masih belum termuat dan memanggil ulang tanpa henti.
      _idTokoDimuat = idToko;
      final hasil = await MasterOffline.objekDenganCache('toko_profil_ambil',
          {'toko_id': idToko}, 'toko_profil_ambil:$idToko');
      final d = (hasil['data'] as Map<String, dynamic>?) ?? {};
      _kode.text = '${d['kode'] ?? ''}';
      _nama.text = '${d['nama'] ?? ''}';
      _alamat.text = '${d['alamat'] ?? ''}';
      _kota.text = '${d['kota'] ?? ''}';
      _kodePos.text = '${d['kodePos'] ?? ''}';
      _telp.text = '${d['telp'] ?? ''}';
      _email.text = '${d['email'] ?? ''}';
      _picNama.text = '${d['picNama'] ?? ''}';
      _picHp.text = '${d['picHp'] ?? ''}';
      _npwp.text = '${d['npwp'] ?? ''}';
      _jamOperasional.text = '${d['jamOperasional'] ?? ''}';
      _keterangan.text = '${d['keterangan'] ?? ''}';
      _pesanTerimaKasih.text = '${d['pesanTerimaKasih'] ?? ''}';
      _alasanTahan.text =
          ((d['alasanTahan'] as List?) ?? []).map((e) => '$e').join('\n');
      _bolehTransaksiStokHabis = d['bolehTransaksiStokHabis'] == true;
      _cetakLogoStruk = d['cetakLogoStruk'] != false;
      _semuaBolehUbahHarga = d['semuaBolehUbahHarga'] != false;
      // null WAJIB dipertahankan sbg null (ikut global), bukan dijadikan false.
      _otomatisBayarToko = d['otomatisBayarSetelahJam24'] is bool
          ? d['otomatisBayarSetelahJam24'] as bool
          : null;
      _otomatisLayaniToko = d['otomatisLayaniSetelahJam24'] is bool
          ? d['otomatisLayaniSetelahJam24'] as bool
          : null;
      _globalOtomatisBayar = d['globalOtomatisBayarSetelahJam24'] == true;
      _globalOtomatisLayani = d['globalOtomatisLayaniSetelahJam24'] == true;
      _globalIzinkanEditTransaksi = d['globalIzinkanEditTransaksi'] == true;
      _izinkanEditTransaksiToko = d['izinkanEditTransaksiToko'] == true;
      _userBolehUbahHarga
        ..clear()
        ..addAll(((d['userBolehUbahHarga'] as List?) ?? const [])
            .map((e) => '$e'.trim().toLowerCase())
            .where((e) => e.isNotEmpty));
      _roleBolehUbahHarga
        ..clear()
        ..addAll(((d['roleBolehUbahHarga'] as List?) ?? const [])
            .map((e) => '$e'.trim().toLowerCase())
            .where((e) => e.isNotEmpty));
      _tokoDemo = d['tokoDemo'] == true;
      final modeRaw = '${d['cakupanPejuangMode'] ?? 'SEMUA'}'.trim().toUpperCase();
      _cakupanPejuangMode = const [
        'SEMUA',
        'HANYA_PUTRI_CABANG',
        'HANYA_PUTRA_CABANG',
        'KECUALIKAN_PUTRI_CABANG',
        'KECUALIKAN_PUTRA_CABANG',
      ].contains(modeRaw)
          ? modeRaw
          : 'SEMUA';
      _cakupanPejuangCabang.text = '${d['cakupanPejuangCabang'] ?? ''}';
      _cakupanHanyaPejuang = d['cakupanHanyaPejuang'] == true;
      Sesi.instance
        ..tokoNama = _nama.text.trim().isEmpty
            ? Sesi.instance.tokoNama
            : _nama.text.trim()
        ..tokoAlamat = [
          if (_alamat.text.trim().isNotEmpty) _alamat.text.trim(),
          if (_kota.text.trim().isNotEmpty) _kota.text.trim(),
          if (_kodePos.text.trim().isNotEmpty) _kodePos.text.trim(),
        ].join(', ')
        ..tokoTelp =
            _telp.text.trim().isEmpty ? _picHp.text.trim() : _telp.text.trim();
      setStateIfMounted(() {
        _bolehUbah = hasil['bolehUbah'] == true;
        _bolehUbahTokoDemo = hasil['bolehUbahTokoDemo'] == true;
        _logoStrukPath = PengaturanStruk.instance.logoPath;
        _logoPriceTagPath = PengaturanStruk.instance.priceTagLogoPath;
        _logoStrukMode = PengaturanStruk.instance.logoMode;
        _logoStrukSkala = PengaturanStruk.instance.logoSkala;
        _lebarKertasStrukMm = PengaturanStruk.instance.lebarKertasMm;
        _ukuranFontStrukProfil = PengaturanStruk.instance.ukuranFont;
        _marginKotakPriceTagMm = PengaturanStruk.instance.priceTagMarginKotakMm;
      });
      // Kebijakan sudah nonaktif dari server -> daftar pilihannya ikut dimuat
      // supaya centang yang tersimpan langsung terlihat.
      if (!_semuaBolehUbahHarga) {
        _muatPenggunaToko();
        _muatHakAkses();
      }
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pilihLogoStruk() async {
    setStateIfMounted(() => _memilihLogo = true);
    try {
      final path = await PengaturanStruk.instance.pilihDanSimpanLogo();
      if (path != null && mounted) {
        setStateIfMounted(() => _logoStrukPath = path);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Logo struk tersimpan lokal.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal memilih logo: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memilihLogo = false);
    }
  }

  Future<void> _hapusLogoStruk() async {
    await PengaturanStruk.instance.hapusLogo();
    if (mounted) {
      setStateIfMounted(() => _logoStrukPath = null);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Logo struk dikembalikan ke logo aplikasi.')));
    }
  }

  Future<void> _pilihLogoPriceTag() async {
    setStateIfMounted(() => _memilihLogoPriceTag = true);
    try {
      final path = await PengaturanStruk.instance.pilihDanSimpanLogoPriceTag();
      if (path != null && mounted) {
        setStateIfMounted(() => _logoPriceTagPath = path);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Logo price tag tersimpan lokal.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal memilih logo: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memilihLogoPriceTag = false);
    }
  }

  Future<void> _hapusLogoPriceTag() async {
    await PengaturanStruk.instance.hapusLogoPriceTag();
    if (mounted) {
      setStateIfMounted(() => _logoPriceTagPath = null);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Logo price tag dikembalikan ke logo aplikasi.')));
    }
  }

  Future<void> _simpanMarginPriceTag() async {
    await PengaturanStruk.instance
        .simpanMarginKotakPriceTag(_marginKotakPriceTagMm);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Margin kotak price tag tersimpan.')),
      );
    }
  }

  Future<void> _simpanTampilanLogoStruk() async {
    await PengaturanStruk.instance.simpanTampilanLogo(
      mode: _logoStrukMode,
      skala: _logoStrukSkala,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tampilan logo struk tersimpan.')));
    }
  }

  Future<void> _simpanLebarKertasStruk() async {
    await PengaturanStruk.instance.simpanKertasDanFont(
      lebarMm: _lebarKertasStrukMm,
      ukuranFont: _ukuranFontStrukProfil,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Ukuran kertas dan ukuran font tulisan struk tersimpan di perangkat ini.'),
        ),
      );
    }
  }

  Future<void> _simpan() async {
    setStateIfMounted(() {
      _menyimpan = true;
      _error = null;
    });
    try {
      // Toko WAJIB ikut, dengan alasan yang sama seperti saat memuat: akun
      // admin tidak terikat ke satu toko. Yang dikirim persis toko yang tertera
      // di kotak toko kiri atas, supaya yang tersimpan tidak pernah berbeda
      // dari yang dibaca pengguna sesaat sebelum menekan Simpan.
      final idToko = Sesi.instance.idTokoTerpilih;
      if (idToko == null) {
        throw Exception(
            'Belum ada toko yang dipilih. Pilih satu toko lewat kotak toko di '
            'kiri atas, lalu simpan lagi.');
      }
      // Alur "lokal dulu" ber-indikator animasi (prosesSimpanMaster):
      // antre -> coba kirim -> tutup dialog (offline pun langsung lanjut).
      await prosesSimpanMaster(context,
          aksi: 'toko_profil_simpan',
          body: {
            'toko_id': idToko,
            'nama': _nama.text.trim(),
            'alamat': _alamat.text.trim(),
            'kota': _kota.text.trim(),
            'kode_pos': _kodePos.text.trim(),
            'telp': _telp.text.trim(),
            'email': _email.text.trim(),
            'pic_nama': _picNama.text.trim(),
            'pic_hp': _picHp.text.trim(),
            'npwp': _npwp.text.trim(),
            'jam_operasional': _jamOperasional.text.trim(),
            'keterangan': _keterangan.text.trim(),
            'pesan_terima_kasih': _pesanTerimaKasih.text.trim(),
            'boleh_transaksi_stok_habis': _bolehTransaksiStokHabis,
            'cetak_logo_struk': _cetakLogoStruk,
            'izinkan_edit_transaksi_toko': _izinkanEditTransaksiToko,
            'semua_boleh_ubah_harga': _semuaBolehUbahHarga,
            // Kunci SELALU dikirim, isinya boleh null -> server membedakan
            // "kembalikan ke ikut global" dari "jangan diubah".
            'otomatis_bayar_setelah_jam_24': _otomatisBayarToko,
            'otomatis_layani_setelah_jam_24': _otomatisLayaniToko,
            'user_boleh_ubah_harga': _userBolehUbahHarga.toList(),
            'role_boleh_ubah_harga': _roleBolehUbahHarga.toList(),
            'cakupan_pejuang_mode': _cakupanPejuangMode,
            'cakupan_pejuang_cabang': _cakupanPejuangCabang.text.trim(),
            'cakupan_hanya_pejuang': _cakupanHanyaPejuang,
            if (_bolehUbahTokoDemo) 'toko_demo': _tokoDemo,
            'alasan_tahan': _alasanTahan.text
                .split(RegExp(r'[\r\n]+'))
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList(),
          },
          kunci: 'toko_profil:${Sesi.instance.tokoId}');
      if (mounted) {
        Sesi.instance
          ..tokoNama = _nama.text.trim()
          ..tokoAlamat = [
            if (_alamat.text.trim().isNotEmpty) _alamat.text.trim(),
            if (_kota.text.trim().isNotEmpty) _kota.text.trim(),
            if (_kodePos.text.trim().isNotEmpty) _kodePos.text.trim(),
          ].join(', ')
          ..tokoTelp =
              _telp.text.trim().isEmpty ? _picHp.text.trim() : _telp.text.trim()
          ..pesanTerimaKasih = _pesanTerimaKasih.text.trim()
          ..bolehTransaksiStokHabis = _bolehTransaksiStokHabis
          ..cetakLogoStruk = _cetakLogoStruk
          ..tokoDemo = _tokoDemo
          ..alasanTahan = _alasanTahan.text
              .split(RegExp(r'[\r\n]+'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Profil dan kebijakan toko tersimpan.')));
      }
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  Widget _field(String label, TextEditingController c, {int maxLines = 1}) =>
      AppFormTextField(
        label: label,
        controller: c,
        maxLines: maxLines,
        enabled: _bolehUbah,
      );

  Widget _gridForm(List<Widget> children) {
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 720) return Column(children: children);
      return Wrap(
        spacing: 16,
        runSpacing: 0,
        children: children
            .map((child) => SizedBox(
                  width: (constraints.maxWidth - 16) / 2,
                  child: child,
                ))
            .toList(),
      );
    });
  }

  Widget _previewLogoStruk() {
    final path = _logoStrukPath;
    final logo = path != null
        ? Image.file(File(path), fit: BoxFit.contain)
        : Image.asset(AppVariant.logoAsset, fit: BoxFit.contain);
    final lebar = (_logoStrukMode == 'landscape' ? 180.0 : 96.0) *
        _logoStrukSkala.clamp(0.8, 1.8);
    final tinggi = (_logoStrukMode == 'landscape' ? 84.0 : 96.0) *
        _logoStrukSkala.clamp(0.8, 1.8);
    return Container(
      width: lebar,
      height: tinggi,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.pageBgOf(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderOf(context)),
      ),
      child: logo,
    );
  }

  Widget _previewLogoPriceTag() {
    final path = _logoPriceTagPath;
    final logo = path != null
        ? Image.file(File(path), fit: BoxFit.contain)
        : Image.asset(AppVariant.logoAsset, fit: BoxFit.contain);
    return Container(
      width: 140,
      height: 72,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.cardBgOf(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderOf(context)),
      ),
      child: logo,
    );
  }

  Widget _pengaturanPriceTag() {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.pageBgOf(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderOf(context)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _previewLogoPriceTag(),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Price Tag',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimaryOf(context),
                    )),
                const SizedBox(height: 4),
                Text(
                  _logoPriceTagPath == null
                      ? 'Logo price tag memakai logo aplikasi. Upload PNG/JPG jika price tag perlu logo khusus.'
                      : 'Memakai logo khusus lokal untuk semua model price tag.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    AppTombolAksi(
                      icon: Icons.upload_file_outlined,
                      label: _memilihLogoPriceTag
                          ? 'Memilih...'
                          : (_logoPriceTagPath == null
                              ? 'Upload Logo Price Tag'
                              : 'Ganti Logo Price Tag'),
                      warna: AppColors.teal,
                      onPressed:
                          _memilihLogoPriceTag ? null : _pilihLogoPriceTag,
                    ),
                    if (_logoPriceTagPath != null)
                      AppTombolAksi(
                        icon: Icons.restore_outlined,
                        label: 'Gunakan Logo Aplikasi',
                        warna: AppColors.warning,
                        onPressed: _hapusLogoPriceTag,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Margin Antar Kotak: ${_marginKotakPriceTagMm.toStringAsFixed(1)} mm',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimaryOf(context),
                  ),
                ),
                Slider(
                  value: _marginKotakPriceTagMm.clamp(0, 8),
                  min: 0,
                  max: 8,
                  divisions: 16,
                  label: '${_marginKotakPriceTagMm.toStringAsFixed(1)} mm',
                  onChanged: (v) =>
                      setStateIfMounted(() => _marginKotakPriceTagMm = v),
                ),
                Text(
                  'Default 2 mm. Naikkan jika hasil print masih terlalu rapat atau printer bergeser.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppTombolAksi(
                    icon: Icons.grid_view_outlined,
                    label: 'Simpan Margin Price Tag',
                    warna: AppColors.primary,
                    onPressed: _simpanMarginPriceTag,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pengaturanLogoStruk() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.pageBgOf(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderOf(context)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _previewLogoStruk(),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Logo Struk',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimaryOf(context),
                    )),
                const SizedBox(height: 4),
                Text(
                  _logoStrukPath == null
                      ? 'Saat ini memakai logo aplikasi. Pilih PNG/JPG jika struk perlu logo toko khusus di perangkat ini.'
                      : 'Memakai logo khusus lokal. File asli sudah disalin ke data aplikasi perangkat ini.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondaryOf(context),
                  ),
                ),
                // Sakelar per toko (tersimpan di server lewat "Simpan Profil"):
                // matikan untuk printer dot-matrix yang tidak bisa mencetak
                // gambar/barcode -> struk murni teks, nomor nota dicetak tebal.
                AppFormSwitchTile(
                  title: 'Tampilkan logo & barcode di struk',
                  subtitle: _cetakLogoStruk
                      ? 'AKTIF - logo & barcode ikut dicetak (printer thermal).'
                      : 'NONAKTIF - struk hanya teks, cocok untuk printer dot-matrix. Tekan "Simpan Profil".',
                  value: _cetakLogoStruk,
                  onChanged: _bolehUbah
                      ? (nilai) =>
                          setStateIfMounted(() => _cetakLogoStruk = nilai)
                      : null,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    AppTombolAksi(
                      icon: Icons.upload_file_outlined,
                      label: _memilihLogo
                          ? 'Memilih...'
                          : (_logoStrukPath == null
                              ? 'Upload Logo Struk'
                              : 'Ganti Logo Struk'),
                      warna: AppColors.teal,
                      onPressed: _memilihLogo ? null : _pilihLogoStruk,
                    ),
                    if (_logoStrukPath != null)
                      AppTombolAksi(
                        icon: Icons.restore_outlined,
                        label: 'Gunakan Logo Aplikasi',
                        warna: AppColors.warning,
                        onPressed: _hapusLogoStruk,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _logoStrukMode,
                  dropdownColor: AppColors.cardBgOf(context),
                  style: TextStyle(color: AppColors.textPrimaryOf(context)),
                  decoration:
                      const InputDecoration(labelText: 'Rasio Logo Struk'),
                  items: const [
                    DropdownMenuItem(
                        value: 'persegi', child: Text('1 x 1 / Persegi')),
                    DropdownMenuItem(
                        value: 'landscape',
                        child: Text('Persegi panjang / Landscape')),
                  ],
                  onChanged: (v) => setStateIfMounted(() {
                    _logoStrukMode = v ?? 'persegi';
                  }),
                ),
                const SizedBox(height: 10),
                Text(
                  'Ukuran Logo: ${(_logoStrukSkala * 100).round()}%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimaryOf(context),
                  ),
                ),
                Slider(
                  value: _logoStrukSkala.clamp(0.8, 1.8),
                  min: 0.8,
                  max: 1.8,
                  divisions: 10,
                  label: '${(_logoStrukSkala * 100).round()}%',
                  onChanged: (v) =>
                      setStateIfMounted(() => _logoStrukSkala = v),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppTombolAksi(
                    icon: Icons.tune_outlined,
                    label: 'Simpan Tampilan Logo',
                    warna: AppColors.primary,
                    onPressed: _simpanTampilanLogoStruk,
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<double>(
                  value: PengaturanStruk.opsiLebarKertasMm
                          .contains(_lebarKertasStrukMm)
                      ? _lebarKertasStrukMm
                      : 58,
                  isExpanded: true,
                  dropdownColor: AppColors.cardBgOf(context),
                  style: TextStyle(color: AppColors.textPrimaryOf(context)),
                  decoration:
                      const InputDecoration(labelText: 'Ukuran Kertas Struk'),
                  items: PengaturanStruk.opsiLebarKertasMm
                      .map(
                        (lebar) => DropdownMenuItem<double>(
                          value: lebar,
                          child: Text(
                            lebar == 58
                                ? '58 mm (Standar Printer Thermal Kecil / KantinQu / TokoQu)'
                                : '${lebar.toStringAsFixed(0)} mm',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setStateIfMounted(() {
                    _lebarKertasStrukMm = v ?? 58;
                  }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: PengaturanStruk.opsiUkuranFont
                          .contains(_ukuranFontStrukProfil)
                      ? _ukuranFontStrukProfil
                      : 'normal',
                  isExpanded: true,
                  dropdownColor: AppColors.cardBgOf(context),
                  style: TextStyle(color: AppColors.textPrimaryOf(context)),
                  decoration: const InputDecoration(
                    labelText: 'Ukuran Font Tulisan Struk',
                  ),
                  items: PengaturanStruk.opsiUkuranFont
                      .map(
                        (f) => DropdownMenuItem<String>(
                          value: f,
                          child: Text(
                            PengaturanStruk.labelUkuranFont(f),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setStateIfMounted(() {
                    _ukuranFontStrukProfil = v ?? 'normal';
                  }),
                ),
                const SizedBox(height: 8),
                Text(
                  'Pilih "Normal / Standar seperti KantinQu" (32 kolom) atau "Kecil / Ramping" (42 kolom) jika huruf printer masih tampak terlalu besar.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppTombolAksi(
                    icon: Icons.receipt_long_outlined,
                    label: 'Simpan Kertas & Ukuran Font',
                    warna: AppColors.teal,
                    onPressed: _simpanLebarKertasStruk,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Toko yang isian di layar ini berasal darinya.
  int? _idTokoDimuat;

  @override
  Widget build(BuildContext context) {
    // Kotak toko di kiri atas bisa diganti kapan saja, termasuk sewaktu tab ini
    // sedang terbuka. Tanpa pemeriksaan ini layar tetap menampilkan profil toko
    // LAMA di bawah nama toko BARU, dan tombol Simpan akan menuliskan isian lama
    // itu ke toko yang baru -- salah tulis yang tidak memunculkan galat apa pun.
    final idKini = Sesi.instance.idTokoTerpilih;
    if (!_memuat && idKini != null && idKini != _idTokoDimuat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _muat();
      });
    }
    if (_memuat) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!,
                style: TextStyle(color: AppColors.textPrimaryOf(context))),
            AppDetailGalatOpsional(detail: detailUntuk(_error)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _muat, child: const Text('Coba Lagi'))
          ]),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Formulir ini menulis ke SATU toko tertentu. Namanya ditulis di sini,
        // bukan hanya di kotak toko pojok kiri atas, supaya tidak ada keraguan
        // profil toko mana yang sedang disunting saat menekan Simpan.
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: AppInfoBanner(
            icon: Icons.storefront_outlined,
            color: AppColors.info,
            text: 'Profil toko: '
                '${Sesi.instance.bolehSemuaToko ? Sesi.instance.namaTokoFilter : Sesi.instance.tokoNama}',
          ),
        ),
        if (!_bolehUbah)
          const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: AppInfoBanner(
              icon: Icons.lock_outline,
              color: AppColors.warning,
              text:
                  'Hanya admin atau supervisor toko yang dapat mengubah profil ini.',
            ),
          ),
        AppFormSection(
          judul: 'Proses Otomatis Setelah Lewat Jam 24',
          deskripsi:
              'Pesanan yang belum diproses sampai berganti hari dapat ditandai '
              'otomatis. Keduanya MATI secara bawaan: menyalakannya berarti '
              'sistem menganggap uang sudah diterima atau barang sudah '
              'diserahkan tanpa ada orang yang mengonfirmasi.',
          children: [
            // ── Per toko ────────────────────────────────────────────────
            const Text('Toko ini',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            _pilihanOtomatis(
              label: 'Bayar otomatis',
              keterangan:
                  'Pesanan belum lunas dari hari sebelumnya ditandai terbayar.',
              nilai: _otomatisBayarToko,
              global: _globalOtomatisBayar,
              onUbah: _bolehUbah
                  ? (v) => setStateIfMounted(() => _otomatisBayarToko = v)
                  : null,
            ),
            const SizedBox(height: 10),
            _pilihanOtomatis(
              label: 'Layani otomatis',
              keterangan:
                  'Transaksi yang belum dilayani dari hari sebelumnya ditandai '
                  'terlayani.',
              nilai: _otomatisLayaniToko,
              global: _globalOtomatisLayani,
              onUbah: _bolehUbah
                  ? (v) => setStateIfMounted(() => _otomatisLayaniToko = v)
                  : null,
            ),

            // ── Global (admin saja) ─────────────────────────────────────
            if (Sesi.instance.isAdmin) ...[
              const Divider(height: 26),
              const Text('Global (semua toko)',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const Padding(
                padding: EdgeInsets.only(top: 2, bottom: 6),
                child: Text(
                  'Dipakai toko yang pilihannya masih "Ikut pengaturan global". '
                  'Toko yang menentukan sendiri TIDAK terpengaruh.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              AppFormSwitchTile(
                title: 'Bayar otomatis (global)',
                subtitle: _globalOtomatisBayar ? 'AKTIF' : 'NONAKTIF',
                value: _globalOtomatisBayar,
                onChanged: _menyimpanGlobal
                    ? null
                    : (v) => _simpanGlobalOtomatis(bayar: v),
              ),
              AppFormSwitchTile(
                title: 'Layani otomatis (global)',
                subtitle: _globalOtomatisLayani ? 'AKTIF' : 'NONAKTIF',
                value: _globalOtomatisLayani,
                onChanged: _menyimpanGlobal
                    ? null
                    : (v) => _simpanGlobalOtomatis(layani: v),
              ),
              if (_menyimpanGlobal)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ],
        ),
        AppFormSection(
          judul: 'Keamanan & Koreksi Transaksi Toko',
          deskripsi:
              'Berlaku untuk ${_nama.text.trim().isEmpty ? 'toko yang sedang dipilih' : _nama.text.trim()}. Global aktif selalu menang; jika global nonaktif, nilai toko ini yang menentukan.',
          children: [
            AppFormSwitchTile(
              title: 'Izinkan Edit Transaksi dari Riwayat Penjualan',
              subtitle: _globalIzinkanEditTransaksi
                  ? 'AKTIF karena kebijakan global — pilihan toko disimpan tetapi sementara tidak menentukan hasil.'
                  : (_izinkanEditTransaksiToko
                      ? 'AKTIF khusus toko ini.'
                      : 'NONAKTIF untuk toko ini.'),
              value: _globalIzinkanEditTransaksi || _izinkanEditTransaksiToko,
              onChanged: _bolehUbah && !_globalIzinkanEditTransaksi
                  ? (nilai) =>
                      setStateIfMounted(() => _izinkanEditTransaksiToko = nilai)
                  : null,
            ),
            if (_globalIzinkanEditTransaksi)
              const AppInfoBanner(
                icon: Icons.policy_outlined,
                color: AppColors.info,
                text:
                    'Kebijakan global sedang aktif. Matikan kebijakan global di tab Identitas Mesin agar pengaturan per toko kembali berlaku.',
              ),
          ],
        ),
        AppFormSection(
          judul: 'Kebijakan Ubah Harga',
          deskripsi:
              'Berlaku hanya untuk ${_nama.text.trim().isEmpty ? 'toko yang sedang dipilih' : _nama.text.trim()}. '
              'Aturan ini ditegakkan di server, sehingga berlaku sama di Desktop, Android, JSP, maupun ZKoss.',
          children: [
            AppFormSwitchTile(
              title: 'Semua pengguna boleh mengubah harga',
              subtitle: _semuaBolehUbahHarga
                  ? 'AKTIF — seluruh pengguna toko ini boleh mengubah harga jual dan harga beli (produk, kulakan, dan grup produk).'
                  : 'NONAKTIF — hanya pengguna terpilih di bawah yang boleh mengubah harga. Pengguna lain tetap dapat menyunting data non-harga.',
              value: _semuaBolehUbahHarga,
              onChanged: _bolehUbah
                  ? (nilai) {
                      setStateIfMounted(() => _semuaBolehUbahHarga = nilai);
                      if (!nilai) {
                        _muatPenggunaToko();
                        _muatHakAkses();
                      }
                    }
                  : null,
            ),
            if (!_semuaBolehUbahHarga) ...[
              const SizedBox(height: 8),
              Row(children: [
                const Expanded(
                  child: Text('Pengguna yang boleh mengubah harga',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                    onPressed: _memuatPenggunaToko ? null : _muatPenggunaToko,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Muat ulang')),
              ]),
              if (_memuatPenggunaToko)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              else if (_daftarPenggunaToko.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                      'Belum ada pengguna terdaftar pada toko ini. Tambahkan pengguna lewat menu Akun Pengguna, lalu muat ulang.',
                      style: TextStyle(fontSize: 12)),
                )
              else
                Column(
                  children: _daftarPenggunaToko.map((u) {
                    final id = '${u['userId'] ?? ''}'.trim().toLowerCase();
                    final terpilih = _userBolehUbahHarga.contains(id);
                    return CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: terpilih,
                      title: Text('${u['nama'] ?? id}'),
                      subtitle: Text(
                          '$id${u['supervisor'] == true ? '  ·  supervisor' : ''}',
                          style: const TextStyle(fontSize: 11)),
                      onChanged: _bolehUbah
                          ? (v) => setStateIfMounted(() {
                                if (v == true) {
                                  _userBolehUbahHarga.add(id);
                                } else {
                                  _userBolehUbahHarga.remove(id);
                                }
                              })
                          : null,
                    );
                  }).toList(),
                ),
              const Divider(height: 24),
              Row(children: [
                const Expanded(
                  child: Text(
                      'Grup pengguna (Hak Akses) yang boleh mengubah harga',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                    onPressed: _memuatHakAkses ? null : _muatHakAkses,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Muat ulang')),
              ]),
              const Text(
                  'Pengguna lolos bila grup hak aksesnya dipilih di sini ATAU akunnya dipilih di daftar atas.',
                  style: TextStyle(fontSize: 12)),
              if (_memuatHakAkses)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              else if (_daftarHakAkses.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                      'Belum ada data hak akses. Buat grup lewat menu Hak Akses, lalu muat ulang.',
                      style: TextStyle(fontSize: 12)),
                )
              else ...[
                if (_daftarHakAkses.length > 8)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    child: AppSearchField(
                      hintText: 'Cari hak akses...',
                      debounce: Duration.zero,
                      onChanged: (v) => setStateIfMounted(
                          () => _cariHakAkses = v.trim().toLowerCase()),
                    ),
                  ),
                Column(
                  children: _daftarHakAkses.where((r) {
                    if (_cariHakAkses.isEmpty) return true;
                    final id = '${r['roleId'] ?? ''}'.toLowerCase();
                    // Yang sudah dicentang tetap terlihat agar tidak "hilang"
                    // saat menyaring dan tanpa sadar dilepas.
                    if (_roleBolehUbahHarga.contains(id)) return true;
                    return id.contains(_cariHakAkses) ||
                        '${r['nama'] ?? ''}'
                            .toLowerCase()
                            .contains(_cariHakAkses);
                  }).map((r) {
                    final id = '${r['roleId'] ?? ''}'.trim().toLowerCase();
                    return CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _roleBolehUbahHarga.contains(id),
                      title: Text('${r['nama'] ?? id}'),
                      subtitle: Text(id, style: const TextStyle(fontSize: 11)),
                      onChanged: _bolehUbah
                          ? (v) => setStateIfMounted(() {
                                if (v == true) {
                                  _roleBolehUbahHarga.add(id);
                                } else {
                                  _roleBolehUbahHarga.remove(id);
                                }
                              })
                          : null,
                    );
                  }).toList(),
                ),
              ],
              if (!_semuaBolehUbahHarga &&
                  _userBolehUbahHarga.isEmpty &&
                  _roleBolehUbahHarga.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                      'Belum ada pengguna maupun grup dipilih — untuk sementara tidak ada yang dapat mengubah harga selain admin.',
                      style: TextStyle(fontSize: 12, color: Colors.orange)),
                ),
            ],
          ],
        ),
        AppFormSection(
          judul: 'Cakupan Member & Voucher Pejuang per Toko',
          deskripsi:
              'Isolasi otomatis daftar Member, Pencarian Kasir, Saldo Voucher, Mutasi Voucher, Topup, Penyesuaian Saldo, dan Laporan Keuangan khusus untuk ${_nama.text.trim().isEmpty ? 'toko yang sedang dipilih' : _nama.text.trim()}.',
          children: [
            DropdownButtonFormField<String>(
              value: _cakupanPejuangMode,
              isExpanded: true,
              dropdownColor: AppColors.cardBgOf(context),
              style: TextStyle(color: AppColors.textPrimaryOf(context)),
              decoration: const InputDecoration(
                labelText: 'Mode Cakupan Member & Voucher',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'SEMUA',
                  child: Text('Semua Member & Voucher (Tanpa Pembatasan)',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'HANYA_PUTRI_CABANG',
                  child: Text(
                      'Hanya Banat / Putri pada Cabang Tertentu (mis. TokoQu Banat Dalam)',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'HANYA_PUTRA_CABANG',
                  child: Text('Hanya Banin / Putra pada Cabang Tertentu',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'KECUALIKAN_PUTRI_CABANG',
                  child: Text(
                      'Kecualikan Pejuang Banat / Putri Cabang Tertentu (mis. Toko Depan)',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'KECUALIKAN_PUTRA_CABANG',
                  child: Text(
                      'Kecualikan Pejuang Banin / Putra Cabang Tertentu',
                      overflow: TextOverflow.ellipsis),
                ),
              ],
              onChanged: _bolehUbah
                  ? (v) {
                      if (v != null) {
                        setStateIfMounted(() => _cakupanPejuangMode = v);
                      }
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            AppFormTextField(
              label: 'Filter Nama Cabang / Unit Induk (contoh: CIREBON 1)',
              controller: _cakupanPejuangCabang,
              enabled: _bolehUbah,
            ),
            AppFormSwitchTile(
              title: 'Khusus Pejuang / Pegawai Saja',
              subtitle: _cakupanHanyaPejuang
                  ? 'AKTIF — sembunyikan Santri/Siswa/Mahasiswa di toko ini agar hanya Pejuang sesuai cakupan yang muncul.'
                  : 'NONAKTIF — tetap sertakan Santri/Siswa/Mahasiswa dan member umum di luar pengecualian.',
              value: _cakupanHanyaPejuang,
              onChanged: _bolehUbah
                  ? (v) => setStateIfMounted(() => _cakupanHanyaPejuang = v)
                  : null,
            ),
            if (_bolehUbah)
              Align(
                alignment: Alignment.centerLeft,
                child: AppTombolAksi(
                  icon: Icons.save_outlined,
                  label: _menyimpan
                      ? 'Menyimpan...'
                      : 'Simpan Cakupan Member & Voucher',
                  onPressed: _menyimpan ? null : _simpan,
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Kebijakan Stok Toko Aktif',
          deskripsi:
              'Berlaku hanya untuk ${_nama.text.trim().isEmpty ? 'toko yang sedang dipilih' : _nama.text.trim()}. Toko lain tidak ikut berubah.',
          children: [
            AppFormSwitchTile(
              title: 'Paksa semua produk boleh stok minus',
              subtitle: _bolehTransaksiStokHabis
                  ? 'AKTIF — seluruh produk di toko ini boleh dijual saat stok nol atau minus, walaupun izin pada produk tidak dicentang.'
                  : 'NONAKTIF — ikuti izin “Boleh dijual walau stok minus” pada masing-masing produk. Ini adalah pilihan default yang lebih aman.',
              value: _bolehTransaksiStokHabis,
              onChanged: _bolehUbah
                  ? (nilai) =>
                      setStateIfMounted(() => _bolehTransaksiStokHabis = nilai)
                  : null,
            ),
            if (_bolehUbahTokoDemo)
              AppFormSwitchTile(
                title: 'Toko Demo / UAT',
                subtitle: _tokoDemo
                    ? 'AKTIF — generator data contoh bervolume besar dapat dijalankan oleh administrator pada toko ini.'
                    : 'NONAKTIF — data contoh massal tidak dapat dibuat. Ini adalah nilai default yang aman.',
                value: _tokoDemo,
                onChanged: _bolehUbah && !_menyimpan
                    ? (nilai) => setStateIfMounted(() => _tokoDemo = nilai)
                    : null,
              ),
            if (_bolehUbah)
              Align(
                alignment: Alignment.centerLeft,
                child: AppTombolAksi(
                  icon: Icons.save_outlined,
                  label: _menyimpan ? 'Menyimpan...' : 'Simpan Kebijakan Stok',
                  onPressed: _menyimpan ? null : _simpan,
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Profil Toko',
          deskripsi:
              'Data ini dipakai untuk informasi operasional, laporan, dan teks pada struk.',
          children: [
            AppReadonlyField(label: 'Kode Toko', value: _kode.text),
            _gridForm([
              _field('Nama Toko', _nama),
              _field('Kota', _kota),
              _field('Kode Pos', _kodePos),
              _field('Telepon', _telp),
              _field('Email', _email),
              _field('PIC Nama', _picNama),
              _field('PIC HP', _picHp),
              _field('NPWP', _npwp),
              _field('Jam Operasional', _jamOperasional),
            ]),
            _field('Alamat', _alamat, maxLines: 2),
            _field('Keterangan', _keterangan, maxLines: 2),
            _field('Pesan Terima Kasih (di struk)', _pesanTerimaKasih,
                maxLines: 2),
            _field(
              'Pilihan Alasan Transaksi Ditahan (satu alasan per baris)',
              _alasanTahan,
              maxLines: 12,
            ),
            _pengaturanLogoStruk(),
            _pengaturanPriceTag(),
            if (_bolehUbah)
              Align(
                alignment: Alignment.centerLeft,
                child: AppTombolAksi(
                  icon: Icons.save_outlined,
                  label: _menyimpan ? 'Menyimpan...' : 'Simpan Profil',
                  onPressed: _menyimpan ? null : _simpan,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _TabAkunPengguna extends StatefulWidget {
  const _TabAkunPengguna();
  @override
  State<_TabAkunPengguna> createState() => _TabAkunPenggunaState();
}

class _TabAkunPenggunaState extends State<_TabAkunPengguna> with JejakGalat {
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  bool _bolehKelola = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('pedagang_list');
      setStateIfMounted(() {
        _data = ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        _bolehKelola = hasil['bolehKelola'] == true;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _bukaForm({Map<String, dynamic>? akun}) async {
    final tersimpan = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _FormAkun(akun: akun));
    if (tersimpan == true) await _muat();
  }

  @override
  Widget build(BuildContext context) {
    if (_memuat) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!,
                style: TextStyle(color: AppColors.textPrimaryOf(context))),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _muat, child: const Text('Coba Lagi'))
          ]),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: _bolehKelola
          ? FloatingActionButton.extended(
              onPressed: () => _bukaForm(),
              icon: const Icon(Icons.person_add),
              label: const Text('Tambah Akun'))
          : null,
      body: RefreshIndicator(
        onRefresh: _muat,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          children: [
            if (Sesi.instance.isAdmin)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: AppFormSection(
                  judul: 'Hak Akses',
                  deskripsi:
                      'Atur menu yang boleh diakses oleh setiap grup pengguna.',
                  aksiJudul: IconButton(
                    tooltip: 'Buka Hak Akses',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const HakAksesScreen())),
                  ),
                  children: [
                    AppInfoBanner(
                      icon: Icons.admin_panel_settings_outlined,
                      color: AppColors.primary,
                      text: 'Pengaturan hak akses hanya tersedia untuk admin.',
                    ),
                  ],
                ),
              ),
            if (_data.isEmpty)
              Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                      child: Text('Belum ada akun.',
                          style: TextStyle(
                              color: AppColors.textSecondaryOf(context)))))
            else
              AppFormSection(
                judul: 'Daftar Akun',
                deskripsi:
                    'Kelola akun pengguna POS dan status supervisor toko.',
                children: [
                  ..._data.map((a) {
                    final aktif = a['aktif'] == true;
                    final supervisor = a['supervisor'] == true;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Material(
                        color: AppColors.cardBgOf(context),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(color: AppColors.borderOf(context)),
                        ),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.latarLembut(
                                aktif ? AppColors.primary : AppColors.danger),
                            child: Icon(Icons.person_outline,
                                color: aktif
                                    ? AppColors.primary
                                    : AppColors.danger),
                          ),
                          title: Text('${a['nama']}',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimaryOf(context))),
                          subtitle: Text(
                              '${a['userid']} Ã‚Â· ${a['keterangan'] ?? ''}',
                              style: TextStyle(
                                  color: AppColors.textSecondaryOf(context))),
                          trailing: Wrap(
                            spacing: 6,
                            children: [
                              if (supervisor)
                                const StatusPill(
                                    label: 'Supervisor', warna: AppColors.info),
                              StatusPill(
                                label: aktif ? 'Aktif' : 'Nonaktif',
                                warna: aktif
                                    ? AppColors.success
                                    : AppColors.danger,
                              ),
                            ],
                          ),
                          onTap: _bolehKelola ? () => _bukaForm(akun: a) : null,
                        ),
                      ),
                    );
                  }),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _FormAkun extends StatefulWidget {
  final Map<String, dynamic>? akun;
  const _FormAkun({required this.akun});
  @override
  State<_FormAkun> createState() => _FormAkunState();
}

class _FormAkunState extends State<_FormAkun> with JejakGalat {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _userid;
  late final TextEditingController _password;
  late final TextEditingController _nama;
  late final TextEditingController _keterangan;
  bool _aktif = true;
  bool _supervisor = false;
  bool _menyimpan = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final a = widget.akun;
    _userid = TextEditingController(text: a?['userid'] ?? '');
    _password = TextEditingController();
    _nama = TextEditingController(text: a?['nama'] ?? '');
    _keterangan = TextEditingController(text: a?['keterangan'] ?? '');
    _aktif = a?['aktif'] ?? true;
    _supervisor = a?['supervisor'] ?? false;
  }

  @override
  void dispose() {
    _userid.dispose();
    _password.dispose();
    _nama.dispose();
    _keterangan.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    if (!_formKey.currentState!.validate()) return;
    setStateIfMounted(() {
      _menyimpan = true;
      _error = null;
    });
    try {
      final ubah = widget.akun != null;
      if (ubah) {
        if (_password.text.isNotEmpty) {
          // Ganti password = kredensial: online-only, tidak pernah diantre.
          await ApiClient.instance.aksi('pedagang_ubah', {
            'id': widget.akun!['id'],
            'nama': _nama.text.trim(),
            'keterangan': _keterangan.text.trim(),
            'aktif': _aktif,
            'supervisor': _supervisor,
            'password_baru': _password.text,
          });
          final uidTarget = (widget.akun!['userid'] ?? '').toString().trim();
          if (uidTarget.isNotEmpty &&
              uidTarget.toLowerCase() ==
                  Sesi.instance.userId.trim().toLowerCase()) {
            await VerifikatorSandiLokal.instance
                .simpan(uidTarget, _password.text);
          }
        } else {
          // Alur "lokal dulu" ber-indikator animasi (prosesSimpanMaster).
          await prosesSimpanMaster(context,
              aksi: 'pedagang_ubah',
              body: {
                'id': widget.akun!['id'],
                'nama': _nama.text.trim(),
                'keterangan': _keterangan.text.trim(),
                'aktif': _aktif,
                'supervisor': _supervisor,
              },
              kunci: 'pedagang:${widget.akun!['id']}');
        }
      } else {
        // Offline-first (pola master, lihat MasterOffline): akun baru diantre
        // saat offline lalu dikirim otomatis. TANPA cacheKey -- daftar akun
        // (pedagang_list) & dropdown akun layar lain punya cache terpisah.
        await prosesSimpanMaster(
          context,
          aksi: 'akun_tambah',
          body: {
            'userid': _userid.text.trim(),
            'password': _password.text,
            'nama': _nama.text.trim(),
            'toko_id': Sesi.instance.tokoId,
            'keterangan': _keterangan.text.trim(),
            'supervisor': _supervisor,
          },
          kunci: 'akun:baru:${DateTime.now().microsecondsSinceEpoch}',
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ubah = widget.akun != null;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => Form(
          key: _formKey,
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(20),
            children: [
              if (_error != null)
                AppInfoBanner(
                  icon: Icons.error_outline,
                  color: AppColors.danger,
                  text: _error!,
                ),
              if (_error != null) const SizedBox(height: 12),
              AppFormSection(
                judul: ubah ? 'Ubah Akun' : 'Tambah Akun',
                deskripsi:
                    'Lengkapi identitas pengguna dan peran operasionalnya.',
                children: [
                  if (!ubah)
                    AppFormTextField(
                      label: 'User ID',
                      controller: _userid,
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Wajib diisi'
                          : null,
                    ),
                  AppFormTextField(
                    label: 'Nama',
                    controller: _nama,
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                  ),
                  AppFormTextField(
                    label: ubah ? 'Password Baru' : 'Password',
                    helperText: ubah
                        ? 'Kosongkan jika password tidak diubah (minimal 6 karakter bila diisi).'
                        : 'Minimal 6 karakter.',
                    controller: _password,
                    obscureText: true,
                    validator: (v) {
                      final teks = v ?? '';
                      if (!ubah && teks.length < 6) {
                        return 'Minimal 6 karakter';
                      }
                      if (ubah && teks.isNotEmpty && teks.length < 6) {
                        return 'Minimal 6 karakter';
                      }
                      return null;
                    },
                  ),
                  AppFormTextField(
                    label: 'Keterangan',
                    controller: _keterangan,
                  ),
                  AppFormSwitchTile(
                    title: 'Supervisor',
                    subtitle:
                        'Supervisor dapat mengakses fitur pengelolaan tertentu sesuai izin server.',
                    value: _supervisor,
                    onChanged: (v) => setStateIfMounted(() => _supervisor = v),
                  ),
                  if (ubah)
                    AppFormSwitchTile(
                      title: 'Aktif',
                      subtitle: 'Nonaktifkan untuk mencegah akun digunakan.',
                      value: _aktif,
                      onChanged: (v) => setStateIfMounted(() => _aktif = v),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: AppTombolAksi(
                      icon: Icons.save_outlined,
                      label: _menyimpan ? 'Menyimpan...' : 'Simpan',
                      onPressed: _menyimpan ? null : _simpan,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
