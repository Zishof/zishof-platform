import 'dart:async';
import 'dart:convert';

import 'package:core_db/core_db.dart';
import 'package:core_device/core_device.dart';
import 'package:core_hw/core_hw.dart';
import 'package:core_update/core_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api_client.dart';
import '../services/kompresi_gambar.dart';
import '../services/master_offline.dart';
import '../app_variant.dart';
import '../models.dart';
import '../sesi.dart';
import '../services/layar_pelanggan_broadcaster.dart';
import '../services/layar_pelanggan_launcher.dart';
import '../services/pengaturan_laci.dart';
import '../services/pengaturan_shift_otomatis.dart';
import '../services/pengaturan_update.dart';
import '../services/pesanan_poller.dart';
import '../services/simpan_gambar_local_first.dart';
import '../services/sinkron_stok_opname.dart';
import '../services/sinkronisasi_tabel_service.dart';
import '../services/status_jaringan.dart';
import '../services/toko_aktif_lokal.dart';
import '../services/transaksi_outbox_service.dart';
import '../services/url_media.dart';
import '../theme/app_colors.dart';
import '../widgets/app_shell.dart';
import '../widgets/pengaman_keranjang.dart';
import '../widgets/app_error_info.dart';
import '../widgets/proses_simpan_master.dart';
import 'foto_produk_camera_screen.dart';
import 'login_screen.dart';
import 'keranjang_screen.dart';
import 'bantuan_screen.dart';
import 'akun_saya_screen.dart';
import 'laporan_tutup_kas_dialog.dart';
import 'laporan_transaksi_screen.dart';
import 'rekap_penjualan_item_dialog.dart';
import '../widgets/safe_state.dart';
import '../widgets/laundry_pengambilan_dialog.dart';

final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

@visibleForTesting
bool konteksFokusAdalahInputTeks(BuildContext? konteks) {
  return konteks != null &&
      (konteks.widget is EditableText ||
          konteks.findAncestorWidgetOfExactType<EditableText>() != null);
}

@visibleForTesting
bool produkCocokKataKunci(Produk produk, String kataKunci) {
  final kata = kataKunci.trim().toLowerCase();
  return kata.isEmpty ||
      produk.nama.toLowerCase().contains(kata) ||
      produk.kode.toLowerCase().contains(kata) ||
      produk.barcode.toLowerCase().contains(kata) ||
      produk.kemasan.any((k) =>
          '${k['barcode'] ?? ''}'.toLowerCase().contains(kata) ||
          '${k['nama'] ?? ''}'.toLowerCase().contains(kata));
}

/// Satu sumber keputusan UI untuk kartu, pencarian, scan barcode, Desktop,
/// dan Android. Server tetap menjadi pemutus akhir saat pembayaran.
@visibleForTesting
bool produkBolehDijualMenurutStok(
  Produk produk, {
  required bool paksaStokMinusToko,
}) {
  return produk.stok > 0 || paksaStokMinusToko || produk.izinkanJualMinusStok;
}

/// Payload pemulihan transaksi tertahan (*Hold/Draft*) untuk dimuat langsung ke
/// instance [KasirScreen] utama di dalam `Multi-Tab Workspace` Desktop tanpa
/// menumpuk `MaterialPageRoute` baru di atas `AppShell` (sesuai **ATURAN MUTLAK 388**).
class PayloadDraftKasir {
  final List<ItemKeranjang> keranjang;
  final int? draftIdSumber;
  final String? draftKodeSumber;
  final Anggota? memberAwal;
  final DateTime? waktuTransaksiAwal;
  final bool semuaCaraBayarUntukMemberAwal;

  const PayloadDraftKasir({
    required this.keranjang,
    this.draftIdSumber,
    this.draftKodeSumber,
    this.memberAwal,
    this.waktuTransaksiAwal,
    this.semuaCaraBayarUntukMemberAwal = false,
  });
}

class KasirScreen extends StatefulWidget {
  final List<ItemKeranjang> keranjangAwal;
  final int? draftIdSumber;
  final String? draftKodeSumber;
  final Anggota? memberAwal;
  final DateTime? waktuTransaksiAwal;
  final bool semuaCaraBayarUntukMemberAwal;

  /// Notifier komunikasi langsung antara tab `Pesanan` dan host `KasirScreen`
  /// di dalam `IndexedStack` Desktop.
  static final ValueNotifier<PayloadDraftKasir?> draftDimuatNotifier =
      ValueNotifier<PayloadDraftKasir?>(null);

  /// Menyimpan referensi ke `_KasirScreenState` yang sedang aktif/terpasang
  /// paling akhir agar layar `Pesanan` dapat memeriksa apakah sudah ada host
  /// `KasirScreen` yang siap menerima pemulihan draft secara langsung.
  static _KasirScreenState? _instanceAktif;

  /// Mengembalikan `true` bila ada host [KasirScreen] yang sedang terpasang
  /// di pohon widget dan siap menerima pemulihan keranjang tertahan.
  static bool get punyaHostAktif =>
      _instanceAktif != null && _instanceAktif!.mounted;

  /// Memuat [payload] langsung ke host [KasirScreen] aktif dan mengaktifkan
  /// tab `Kasir/POS` di dalam `Multi-Tab Workspace`. Mengembalikan `true` bila
  /// berhasil ditangani langsung oleh host aktif.
  static bool muatDraftKeHostAktif(
    BuildContext context,
    PayloadDraftKasir payload,
  ) {
    final host = _instanceAktif;
    if (host == null || !host.mounted) return false;
    host._terimaDraftDariWorkspace(payload);
    aktifkanTabKasirEBisnis(context);
    return true;
  }

  const KasirScreen({
    super.key,
    this.keranjangAwal = const [],
    this.draftIdSumber,
    this.draftKodeSumber,
    this.memberAwal,
    this.waktuTransaksiAwal,
    this.semuaCaraBayarUntukMemberAwal = false,
  });

  @override
  State<KasirScreen> createState() => _KasirScreenState();
}

enum _AksiKasirMobile {
  transaksiBaru,
  kasKeluar,
  kas,
  rekapItem,
  riwayat,
  sinkron,
  muatUlang,
  akun,
  keluar
}


/// Apakah status `sesi_kas_status` berarti perangkat INI terkunci?
///
/// Server bisa mengirim `sesiDiPerangkatLain=true` karena sesi kas akun ini
/// terbuka di TOKO LAIN (mis. kasir pindah dari SHOPPING CENTER BANIN ke
/// TOKOQU SD BANIN — laporan grup WA "Bidang Ekopel C1", 24-12-2026). Sesi di
/// toko lain TIDAK boleh mengunci transaksi di toko yang sedang aktif, jadi
/// bila `tokoIdSesiLain` ada dan berbeda dari toko aktif → tidak mengunci.
/// (Perbaikan server juga sudah dilakukan: r123670.)
bool _sesiMengunciPerangkat(Map<String, dynamic> hasil, bool diPerangkatLain) {
  if (!diPerangkatLain) return false;
  final tokoSesiLain = hasil['tokoIdSesiLain'];
  final tokoAktif = Sesi.instance.tokoId ?? Sesi.instance.idTokoTerpilih;
  if (tokoSesiLain != null && tokoAktif != null) {
    final a = int.tryParse('$tokoSesiLain');
    final b = int.tryParse('$tokoAktif');
    if (a != null && b != null && a != b) return false;
  }
  return true;
}

class _KasirScreenState extends State<KasirScreen> {
  bool _memuat = true;
  String? _pesanError;
  bool _sinkronBerjalan = false;
  int _jumlahPending = 0;

  List<Produk> _semuaProduk = [];
  List<Kategori> _kategori = [];
  int? _kategoriTerpilih; // null = "Semua"

  /// Menentukan label kategori untuk ditampilkan di pojok kiri atas kartu produk.
  /// Mengutamakan `produk.kategoriNama`, dengan fallback otomatis ke daftar
  /// `_kategori` berdasarkan `produk.kategoriId` agar tetap tampil saat offline.
  String _namaKategoriUntukKartu(Produk p) {
    final langsung = p.kategoriNama.trim();
    if (langsung.isNotEmpty && langsung != '-') return langsung;
    final idKat = p.kategoriId;
    if (idKat != null) {
      for (final k in _kategori) {
        final nm = k.nama.trim();
        if (k.id == idKat && nm.isNotEmpty && nm != '-') {
          return nm;
        }
      }
    }
    return '';
  }

  final _scrollKategoriKasirCtrl = ScrollController();
  String _kataKunci = '';
  final _kataKunciController = TextEditingController();
  bool _sinkronProdukKasirBerjalan = false;
  final _fokusKataKunci = FocusNode();

  final List<ItemKeranjang> _keranjang = [];
  int? _draftIdSumber;
  String? _draftKodeSumber;
  Anggota? _memberAwal;
  DateTime? _waktuTransaksiAwal;
  bool _semuaCaraBayarUntukMemberAwal = false;
  int _versiTransaksi = 0;
  String _jenisPenjualan = 'TOKO';
  Map<int, double> _hargaKanal = {};

  /// Cache seluruh harga per Sales Type (`kanal -> {produkId: harga}`) beserta
  /// kamus cadangan berdasarkan `produkKode` (`kanal -> {kodeUpper: harga}`).
  ///
  /// **Mengapa perlu pencocokan berlapis (`produkId` lalu `produkKode`)?**
  /// Pada tenant multi-outlet seperti DKB/AB Chicken, aksi `katalog` melayani
  /// `koperasi.produk` per-toko (`id` lokal toko), sedangkan `harga_kanal_efektif`
  /// pada mode tenant melayani `<schema>.harga_jual_kanal` (`produk_id` master
  /// tenant) dengan `produkKode` (SKU kanonik seperti `MS01`, `MP01`, `PRQ1`)
  /// yang 100% identik di kedua bidang data! Mencocokkan `produkId` terlebih
  /// dahulu lalu jatuh-aman (*fallback*) ke `produkKode` menjamin 100% harga
  /// Sales Type terpetakan akurat baik pada mode single-schema maupun mode
  /// dual-plane tenant tanpa ketergantungan pada kesamaan primary key integer.
  Map<String, Map<int, double>> _semuaHargaKanal = {};
  Map<String, Map<String, double>> _semuaHargaKanalByKode = {};

  static const Map<String, String> _labelKanalPenjualan = {
    'TOKO': 'Toko (Standar)',
    'DINE_IN': 'Dine In',
    'TAKEAWAY': 'Take Away',
    'SATELIT': 'Satelit',
    'GOFOOD': 'GoFood',
    'GRABFOOD': 'GrabFood',
    'SHOPEEFOOD': 'ShopeeFood',
    'TIKTOK': 'TikTok',
    'QPON': 'QPON',
    'BAZAR_EVENT': 'Bazar Event',
    'BAZAR_MINGGUAN': 'Bazar Mingguan',
    'ONLINE_LAIN': 'Online Lain',
  };

  /// Kanal promo/event eksklusif yang hanya menampilkan produk yang memang
  /// didaftarkan memiliki harga pada Sales Type tersebut (sesuai matriks
  /// HARGA MENU PER SALES TYPE).
  static const Set<String> _kanalEksklusif = {
    'TIKTOK',
    'QPON',
    'BAZAR_EVENT',
    'BAZAR_MINGGUAN',
  };

  /// "Harga Coret" (preview katalog, gap-closure Fase 2 Stretch) -- peta
  /// produkId->nominal diskon dari evaluasi PUBLIK (`diskon_evaluasi` TANPA
  /// `id_member`, lihat JavaDoc [_evaluasiHargaCoret]). Hanya diisi utk
  /// produk dgn `diskon > 0` (potongan langsung nyata) -- produk dgn
  /// `cashback > 0` saja SENGAJA tidak masuk sini krn harga stiker tidak
  /// berubah. Dibaca [_KartuProduk] lewat `_diskonKatalog[produk.id]`.
  Map<int, double> _diskonKatalog = {};
  Map<int, double> _cashbackKatalog = {};
  Timer? _debounceHargaCoret;
  Timer? _debounceCariProduk;
  int _generasiCariProduk = 0;

  static const _batasProdukAwal = 300;
  static const _batasHasilPencarian = 300;

  /// Batas jumlah produk yg dievaluasi sekali panggil -- grid Kasir TIDAK
  /// paginasi sungguhan (GridView.builder lazy-build semua `_produkTersaring`),
  /// jadi batas ini berperan sbg pengganti "halaman aktif" spy panggilan
  /// tetap murah (spec: jangan evaluasi seluruh katalog sekaligus).
  static const _batasPreviewHargaCoret = 60;

  /// null = belum diketahui (masih memeriksa), false = kas tertutup (blokir
  /// layar), true = kas terbuka (boleh jualan) -- lihat _periksaSesiKas &
  /// _OverlayBukaKas. Sengaja gerbang KERAS spt versi Electron: kasir TIDAK
  /// BOLEH mulai transaksi apa pun sebelum kas dibuka.
  bool? _kasTerbuka;
  bool _sesiKasDiPerangkatLain = false;
  bool _bolehAmbilAlihSesiKas = false;
  String _namaPerangkatSesiLain = '';
  String _pesanSesiKas = '';
  double _modalAwalKas = 0;

  /// Pemeriksaan `sesi_kas_status` yang sedang berjalan (atau null bila belum).
  /// Dipakai agar tombol "Cek Kas" tidak mati ketika status belum terbaca dan
  /// agar tidak ada dua request status bersamaan (pemuatan awal + tap kasir).
  Future<void>? _cekKasSesiBerjalan;

  /// Sinkron latar BERKALA (30 detik, pola PERSIS `mulaiSinkronSesiKasBerkala`
  /// versi Electron main.js) selama layar Kasir terbuka -- gap-closure: SEBELUMNYA
  /// `_cobaSinkronBukaKasPending` cuma jalan sbg efek-samping transaksi selesai
  /// ([_muatKasSaatIni], via [_perbaruiJumlahPending]), jadi TRANSAKSI PERTAMA
  /// setelah gagal sinkron (belum pernah ada transaksi sukses sama sekali) tak
  /// pernah dapat kesempatan retry lebih dulu -- checkout tetap ditolak server
  /// walau topbar sudah "Kas Terbuka". Timer ini jalan independen dari
  /// transaksi/navigasi, persis spt versi Electron.
  Timer? _timerSinkronSesiKas;
  Timer? _timerShiftOtomatis;
  Timer? _timerStatusJaringan;
  String? _tanggalDialogTutupOtomatis;
  HasilStatusJaringan _statusJaringan = StatusJaringan.instance.terakhir;

  /// Kas Sekarang -- pil saldo kas berjalan di toolbar (padanan indikator
  /// "Rp 1.900.000" pada referensi Electron). `null` = belum diketahui/tak
  /// relevan (mis. toko belum wajib-sesi-kas) -- pil disembunyikan saat itu,
  /// BUKAN ditampilkan "Rp 0" yang menyesatkan.
  double? _kasSaatIni;

  /// "Fokus Keranjang" (F7, padanan PERSIS `elBtnToggleFullLayarHeader` di
  /// pos-renderer.js) -- BUKAN fullscreen level-OS (percobaan sebelumnya
  /// salah tafsir spec ini), melainkan menyembunyikan pencarian+kategori+grid
  /// produk supaya panel Keranjang melebar sendirian, dipakai saat kasir
  /// cuma perlu menuntaskan pembayaran tanpa godaan menambah produk lagi.
  /// Hanya relevan di Windows -- di Android, Kasir & Keranjang tetap 2 layar
  /// terpisah (lihat `_bodyMobile`), konsep ini tak berlaku di sana.
  ///
  /// Disimpan ke SharedPreferences (device-level, bukan per-sesi-login) --
  /// gap-closure: SEBELUMNYA kembali ke false setiap kali `KasirScreen`
  /// dibuat ulang (mis. tombol "Transaksi Baru" di StrukScreen memanggil
  /// `pushReplacement(KasirScreen())`, instance State lama dibuang total),
  /// jadi preferensi kasir seakan "lupa" walau baru saja dipilih. Bertahan
  /// lintas transaksi/logout/restart aplikasi sampai diubah manual.
  bool _fokusKeranjang = false;
  static const _kKunciFokusKeranjang = 'kasir_fokus_keranjang';

  /// Panel KERANJANG dilipat (mode ringkas) -- permintaan pengguna: "tampilan
  /// untuk menu kasir bisa disimpelkan kembali". Saat dilipat, katalog produk
  /// memakai seluruh lebar layar dan panel keranjang dikembalikan menjadi
  /// tombol kecil di kanan bawah (dengan jumlah item & total, ketuk untuk
  /// membuka). Tersimpan per perangkat.
  bool _keranjangDilipat = false;
  static const _kKunciKeranjangDilipat = 'kasir_keranjang_dilipat';

  /// Apakah pilihan "Jenis / Mode Transaksi" ditampilkan walau mode NORMAL --
  /// tersimpan per perangkat. Default false (ringkas).
  bool _tampilkanModeTransaksiKasir = false;
  static const _kKunciTampilModeTransaksi = 'kasir_tampilkan_mode_transaksi';

  Future<void> _toggleTampilModeTransaksi() async {
    setStateIfMounted(
        () => _tampilkanModeTransaksiKasir = !_tampilkanModeTransaksiKasir);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kKunciTampilModeTransaksi, _tampilkanModeTransaksiKasir);
  }

  Future<void> _toggleKeranjangDilipat() async {
    setStateIfMounted(() => _keranjangDilipat = !_keranjangDilipat);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kKunciKeranjangDilipat, _keranjangDilipat);
    _jadwalkanFokusCariItem();
  }

  Future<void> _toggleFokusKeranjang() async {
    setStateIfMounted(() => _fokusKeranjang = !_fokusKeranjang);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kKunciFokusKeranjang, _fokusKeranjang);
    _jadwalkanFokusCariItem();
  }

  @override
  void initState() {
    super.initState();
    KasirScreen._instanceAktif = this;
    KasirScreen.draftDimuatNotifier.addListener(_saatDraftWorkspaceDikirim);
    _keranjang.addAll(widget.keranjangAwal);
    _draftIdSumber = widget.draftIdSumber;
    _draftKodeSumber = widget.draftKodeSumber;
    _memberAwal = widget.memberAwal;
    _waktuTransaksiAwal = widget.waktuTransaksiAwal;
    _semuaCaraBayarUntukMemberAwal = widget.semuaCaraBayarUntukMemberAwal;
    _muatPreferensiTampilan();
    _muatAwal();
    if (_keranjang.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _siarkanKeranjangKasir();
      });
    }
    _jadwalkanFokusCariItem();
    _timerSinkronSesiKas = Timer.periodic(
        const Duration(seconds: 30), (_) => _cobaSinkronBukaKasPendingAman());
    _timerShiftOtomatis = Timer.periodic(
        const Duration(minutes: 1), (_) => _periksaJadwalTutupOtomatis());
    _perbaruiStatusJaringan();
    _timerStatusJaringan = Timer.periodic(
        const Duration(seconds: 45), (_) => _perbaruiStatusJaringan());
    TransaksiOutboxService.instance.mulai();
    MasterOffline.revisiBaris.addListener(_saatStokLokalBerubah);
    SinkronStokOpname.mulai();
  }

  void _saatDraftWorkspaceDikirim() {
    final payload = KasirScreen.draftDimuatNotifier.value;
    if (payload == null || !mounted) return;
    KasirScreen.draftDimuatNotifier.value = null;
    _terimaDraftDariWorkspace(payload);
  }

  /// Menerima pemulihan transaksi tertahan (*Hold/Draft*) dari tab `Pesanan`
  /// langsung ke instance `KasirScreen` aktif, menerapkan harga kanal aktif,
  /// menaikkan `_versiTransaksi` agar `PanelKeranjang` menyegarkan form member
  /// dan metode pembayaran, lalu menyiarkan keranjang ke Layar Pelanggan.
  void _terimaDraftDariWorkspace(PayloadDraftKasir payload) {
    if (!mounted) return;
    setStateIfMounted(() {
      _keranjang
        ..clear()
        ..addAll(payload.keranjang);
      for (final item in _keranjang) {
        item.hargaKanal = _hargaKanal[item.produk.id];
      }
      _draftIdSumber = payload.draftIdSumber;
      _draftKodeSumber = payload.draftKodeSumber;
      _memberAwal = payload.memberAwal;
      _waktuTransaksiAwal = payload.waktuTransaksiAwal;
      _semuaCaraBayarUntukMemberAwal = payload.semuaCaraBayarUntukMemberAwal;
      _versiTransaksi++;
      _kataKunciController.clear();
      _kataKunci = '';
    });
    _siarkanKeranjangKasir();
    _jadwalkanFokusCariItem();
    _jadwalkanEvaluasiHargaCoret();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _jadwalkanFokusCariItem();
  }

  Future<void> _muatPreferensiTampilan() async {
    final sp = await SharedPreferences.getInstance();
    final tersimpan = sp.getBool(_kKunciFokusKeranjang);
    final dilipat = sp.getBool(_kKunciKeranjangDilipat);
    final tampilMode = sp.getBool(_kKunciTampilModeTransaksi);
    if (mounted) {
      setStateIfMounted(() {
        if (tersimpan != null) _fokusKeranjang = tersimpan;
        if (dilipat != null) _keranjangDilipat = dilipat;
        if (tampilMode != null) _tampilkanModeTransaksiKasir = tampilMode;
      });
      _jadwalkanFokusCariItem();
    }
  }

  @override
  void dispose() {
    if (identical(KasirScreen._instanceAktif, this)) {
      KasirScreen._instanceAktif = null;
    }
    KasirScreen.draftDimuatNotifier.removeListener(_saatDraftWorkspaceDikirim);
    MasterOffline.revisiBaris.removeListener(_saatStokLokalBerubah);
    _debounceHargaCoret?.cancel();
    _debounceCariProduk?.cancel();
    _timerSinkronSesiKas?.cancel();
    _timerShiftOtomatis?.cancel();
    _timerStatusJaringan?.cancel();
    _kataKunciController.dispose();
    _fokusKataKunci.dispose();
    _scrollKategoriKasirCtrl.dispose();
    super.dispose();
  }

  Future<void> _perbaruiStatusJaringan() async {
    final hasil = await StatusJaringan.instance.periksaSekarang();
    if (!mounted) return;
    setStateIfMounted(() => _statusJaringan = hasil);
  }

  void _saatStokLokalBerubah() {
    if (!mounted) return;
    unawaited(_muatProdukDariCacheAktif());
    unawaited(_segarkanHargaKanalDariCacheLokal());
  }

  Future<void> _segarkanHargaKanalDariCacheLokal() async {
    final lokal =
        await MasterOffline.ambilObjekTersimpan(_kunciCacheHargaKanal());
    if (lokal == null || !mounted) return;
    _uraiSemuaHargaKanalDariRespons(lokal);
    if (_jenisPenjualan != 'TOKO') {
      _terapkanKanalKeState(_jenisPenjualan);
    }
  }

  Future<void> _muatProdukDariCacheAktif() async {
    final kata = _kataKunci.trim();
    final cache = await CoreDb.instance.produkCache(
      keyword: kata,
      tokoId: Sesi.instance.idTokoTerpilih,
      limit: kata.isEmpty ? _batasProdukAwal : _batasHasilPencarian,
    );
    if (!mounted) return;
    setStateIfMounted(() {
      _semuaProduk = cache.map(_produkDariCache).toList();
      if (_jenisPenjualan != 'TOKO') {
        _hargaKanal = _bangunPetaHargaKanalUntukProduk(_jenisPenjualan);
      }
    });
  }

  Future<void> _muatAwal() async {
    setStateIfMounted(() {
      _memuat = true;
      _pesanError = null;
    });

    // Baca hanya halaman kecil dari cache lokal. Katalog besar (50 ribu+
    // produk) tidak boleh menahan pembukaan layar Kasir.
    try {
      final cache = await CoreDb.instance.produkCache(
        tokoId: Sesi.instance.idTokoTerpilih,
        limit: _batasProdukAwal,
      );
      if (cache.isNotEmpty) {
        setStateIfMounted(
            () => _semuaProduk = cache.map(_produkDariCache).toList());
        _jadwalkanEvaluasiHargaCoret();
      }
    } catch (_) {
      // cache lokal gagal dibaca (mis. pertama kali install) -- lanjut ke jalur server saja.
    }

    try {
      await _perbaruiJumlahPending();
    } catch (_) {}

    if (mounted) {
      setStateIfMounted(() => _memuat = false);
      _jadwalkanFokusCariItem();
    }

    // Konfigurasi, status sesi, dan halaman pertama katalog server berjalan
    // setelah UI siap. Riwayat transaksi/outbox tetap ditangani service latar
    // dan tidak pernah dibaca seluruhnya oleh pembukaan layar ini.
    unawaited(_lanjutkanMuatAwalJaringan());
  }

  Future<void> _lanjutkanMuatAwalJaringan() async {
    try {
      await _sinkronKatalogDanKonfigurasi(
          tampilkanErrorJikaKosong: _semuaProduk.isEmpty);
      // Jika setelah sinkronisasi konfigurasi diketahui pengguna ini tidak
      // memiliki hak akses ke Kasir (mis. dialihkan sebelum sesi terhidrasi),
      // hentikan alur kasir (jangan periksa/buka sesi kas) dan alihkan ke
      // layar Dashboard / menu pertama yang diizinkan.
      if (!Sesi.instance.bolehMenu('kasir')) {
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => layarAwalPosSesuaiHakAkses()),
          );
        }
        return;
      }
      // Mulai pemeriksaan sesi sesudah akses Kasir dikonfirmasi, sebelum harga
      // dimuat: kasir tidak perlu menunggu harga untuk tahu status tombol Kas.
      // Future ini diawait sebelum buka shift otomatis supaya keputusan otomatis
      // memakai status server yang sudah final.
      final cekKasAwal = _periksaSesiKas();
      await _muatHargaKanal(_jenisPenjualan, paksaSegarkan: true);
      try {
        await cekKasAwal;
      } catch (e) {
        if (kDebugMode) debugPrint('Pemeriksaan sesi kas awal tertunda: $e');
      }
      await _terapkanBukaShiftOtomatis();
      await _periksaJadwalTutupOtomatis();
      PesananPoller.instance.mulai();
    } catch (e) {
      if (_semuaProduk.isEmpty && mounted) {
        setStateIfMounted(() => _pesanError = 'Gagal memuat data POS: $e');
      }
    }
  }

  String _kunciCacheHargaKanal() =>
      'pos:harga_kanal_semua:${Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId ?? 0}';

  void _uraiSemuaHargaKanalDariRespons(Map<String, dynamic> hasil) {
    final semua = <String, Map<int, double>>{};
    final semuaByKode = <String, Map<String, double>>{};
    for (final raw in (hasil['data'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final id = (row['produkId'] as num?)?.toInt();
      final kodeRow = '${row['produkKode'] ?? ''}'.trim().toUpperCase();
      final kanalRow = '${row['kanal'] ?? ''}'.trim().toUpperCase();
      final harga = (row['harga'] as num?)?.toDouble();
      if (kanalRow.isNotEmpty && harga != null && harga > 0) {
        if (id != null) {
          (semua[kanalRow] ??= <int, double>{})[id] = harga;
        }
        if (kodeRow.isNotEmpty) {
          (semuaByKode[kanalRow] ??= <String, double>{})[kodeRow] = harga;
        }
      }
    }
    _semuaHargaKanal = semua;
    _semuaHargaKanalByKode = semuaByKode;
  }

  /// Membangun peta `{produk.id: harga}` untuk `kanal` aktif dengan meresolusi
  /// baik lewat `produkId` langsung maupun `produkKode` (SKU kanonik).
  Map<int, double> _bangunPetaHargaKanalUntukProduk(String kanal) {
    if (kanal == 'TOKO') return const <int, double>{};
    final byId = _semuaHargaKanal[kanal] ?? const <int, double>{};
    final byKode = _semuaHargaKanalByKode[kanal] ?? const <String, double>{};
    if (byId.isEmpty && byKode.isEmpty) return const <int, double>{};
    final hasil = <int, double>{};
    for (final p in _semuaProduk) {
      final kd = p.kode.trim().toUpperCase();
      if (kd.isNotEmpty && byKode.containsKey(kd)) {
        hasil[p.id] = byKode[kd]!;
      } else if (byId.containsKey(p.id)) {
        hasil[p.id] = byId[p.id]!;
      }
    }
    for (final item in _keranjang) {
      final pid = item.produk.id;
      if (hasil.containsKey(pid)) continue;
      final kd = item.produk.kode.trim().toUpperCase();
      if (kd.isNotEmpty && byKode.containsKey(kd)) {
        hasil[pid] = byKode[kd]!;
      } else if (byId.containsKey(pid)) {
        hasil[pid] = byId[pid]!;
      }
    }
    return hasil;
  }

  void _terapkanKanalKeState(String kanal) {
    final peta = _bangunPetaHargaKanalUntukProduk(kanal);
    setStateIfMounted(() {
      _jenisPenjualan = kanal;
      _hargaKanal = peta;
      for (final item in _keranjang) {
        item.hargaKanal = peta[item.produk.id];
      }
      _versiTransaksi++;
    });
    _siarkanKeranjangKasir();
  }

  Future<void> _muatHargaKanal(String kanal,
      {bool paksaSegarkan = false}) async {
    final cacheKey = _kunciCacheHargaKanal();
    if (_semuaHargaKanal.isEmpty) {
      final lokal = await MasterOffline.ambilObjekTersimpan(cacheKey);
      if (lokal != null) {
        _uraiSemuaHargaKanalDariRespons(lokal);
      }
    }
    // Optimistic UI 0 ms: terapkan instan dari memori/cache sebelum validasi latar
    _terapkanKanalKeState(kanal);

    if (!paksaSegarkan && _semuaHargaKanal.isNotEmpty) {
      return;
    }
    // Ambil seluruh kanal sekaligus (`kanal` kosong) agar 100% kompatibel
    // dengan server lama maupun baru dan perpindahan Sales Type berikutnya 0 ms.
    final hasil = await MasterOffline.objekDenganCache(
      'harga_kanal_efektif',
      const <String, dynamic>{},
      cacheKey,
    );
    _uraiSemuaHargaKanalDariRespons(hasil);
    if (!mounted) return;
    _terapkanKanalKeState(_jenisPenjualan);
  }

  Future<void> _pilihKanalPenjualan(String kanal) async {
    try {
      await _muatHargaKanal(kanal);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Harga sales type memakai cache lokal: $e')));
    }
  }

  ItemKeranjang _itemDenganHargaKanal(Produk produk,
      {int jumlah = 1, List<ItemEkstra> ekstra = const []}) {
    return ItemKeranjang(produk: produk, jumlah: jumlah, ekstra: ekstra)
      ..hargaKanal = _hargaKanal[produk.id];
  }

  Future<void> _terapkanBukaShiftOtomatis() async {
    await PengaturanShiftOtomatis.instance.muat();
    final p = PengaturanShiftOtomatis.instance;
    if (!mounted ||
        !Sesi.instance.wajibSesiKas ||
        _kasTerbuka == true ||
        _sesiKasDiPerangkatLain ||
        !p.bukaOtomatis) {
      return;
    }
    await _bukaKas(p.modalAwal, 'Shift dibuka otomatis oleh POS Desktop.');
  }

  Future<void> _periksaJadwalTutupOtomatis() async {
    if (!mounted || _kasTerbuka != true) return;
    await PengaturanShiftOtomatis.instance.muat();
    final p = PengaturanShiftOtomatis.instance;
    if (!p.ingatkanTutupOtomatis) return;
    final sekarang = DateTime.now();
    final bagian = p.jamTutup.split(':');
    final menitTarget = (int.tryParse(bagian.first) ?? 22) * 60 +
        (bagian.length > 1 ? int.tryParse(bagian[1]) ?? 0 : 0);
    if (sekarang.hour * 60 + sekarang.minute < menitTarget) return;
    final tanggal = '${sekarang.year}-${sekarang.month}-${sekarang.day}';
    if (_tanggalDialogTutupOtomatis == tanggal) return;
    _tanggalDialogTutupOtomatis = tanggal;
    await _bukaDialogTutupKas();
  }

  /// Memastikan tab `Kasir/POS` benar-benar menjadi tab aktif pada
  /// `Multi-Tab Workspace` Desktop dan rute paling atas (tidak sedang tertutup
  /// tab lain seperti `Pelanggan` maupun dialog modal) sebelum mengarahkan
  /// fokus ke kolom cari barang atau menangkap pintasan keyboard kasir.
  bool _apakahTabKasirSedangAktif() {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      final tabAktif = workspaceTabController.activeId;
      if (tabAktif != null && tabAktif != MenuEBisnis.kasir) {
        return false;
      }
    }
    final rute = ModalRoute.of(context);
    if (rute != null && !rute.isCurrent) {
      return false;
    }
    return true;
  }

  /// Menjadwalkan fokus otomatis ke kolom cari/barcode barang di layar Kasir
  /// setelah klik pada area non-input di dalam panel Kasir.
  ///
  /// Pengaman berlapis (mencegah kursor hilang/tercuri pada kolom pencarian
  /// tab lain seperti `Pelanggan -> Saldo Voucher` maupun kolom input lain di
  /// panel Keranjang):
  /// 1. Hanya berjalan bila tab `Kasir/POS` benar-benar aktif dan bukan sedang
  ///    tertutup tab lain atau dialog/menu modal (`_apakahTabKasirSedangAktif`).
  /// 2. Memastikan `_fokusKataKunci.canRequestFocus` bernilai `true` (tab tidak
  ///    sedang dinonaktifkan oleh `ExcludeFocus` / `FocusScope` di `AppShell`).
  /// 3. Menggunakan [konteksFokusAdalahInputTeks] (yang memeriksa ancestor
  ///    `EditableText`, bukan sekadar `widget is EditableText` yang selalu salah
  ///    pada `TextField` karena `primaryFocus` milik widget `Focus` internal).
  void _jadwalkanFokusCariItem() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _memuat || _pesanError != null) return;
      if (!_apakahTabKasirSedangAktif()) return;
      if (Sesi.instance.wajibSesiKas && _kasTerbuka != true) return;
      if (!_fokusKataKunci.canRequestFocus) return;
      final fokusAktif = FocusManager.instance.primaryFocus;
      if (fokusAktif != null &&
          fokusAktif != _fokusKataKunci &&
          (konteksFokusAdalahInputTeks(fokusAktif.context) ||
              _sedangInputTeksAktif())) {
        return;
      }
      _fokusKataKunci.requestFocus();
      _kataKunciController.selection = TextSelection.collapsed(
        offset: _kataKunciController.text.length,
      );
    });
  }

  Produk _produkDariCache(Map<String, Object?> b) => Produk(
        id: b['id'] as int,
        kode: (b['kode'] ?? '') as String,
        barcode: (b['barcode'] ?? '') as String,
        nama: (b['nama'] ?? '') as String,
        hargaJual: (b['harga_jual'] as num?)?.toDouble() ?? 0,
        stok: (b['stok'] as num?)?.toInt() ?? 0,
        kategoriId: b['kategori_id'] as int?,
        kategoriNama: (b['kategori_nama'] ?? '') as String,
        gambarUrl: (b['gambar_url'] as String?)?.trim().isNotEmpty == true
            ? (b['gambar_url'] as String).trim()
            : Produk.fallbackAssetProduk(
                kode: (b['kode'] ?? '') as String,
                nama: (b['nama'] ?? '') as String,
                barcode: (b['barcode'] ?? '') as String,
              ),
        izinkanJualMinusStok:
            (b['izinkan_jual_minus_stok'] as num?)?.toInt() == 1,
        // Offline-first: gerbang "Pilih Ekstra" (_tambahKeKeranjang) harus
        // tetap aktif walau Kasir baru saja start dari cache lokal (belum
        // sempat sinkron katalog dari server) -- tanpa ini produk dgn ekstra
        // yang dimuat dari cache akan diam-diam kehilangan picker-nya.
        ekstraPilihan: _ekstraPilihanDariCache(b['ekstra_pilihan']),
        kemasan: _kemasanDariCache(b['kemasan']),
        fotoUrls: _daftarStringDariCache(b['foto_urls']),
      );

  List<int> _ekstraPilihanDariCache(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => (e as num).toInt()).toList();
      }
    } catch (_) {
      // Data cache lama/korup -- anggap tanpa ekstra, bukan error fatal.
    }
    return const [];
  }

  List<Map<String, dynamic>> _kemasanDariCache(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {
      // Cache lama/korup dianggap belum memiliki preset kemasan.
    }
    return const [];
  }

  /// Padanan [_ekstraPilihanDariCache] utk kolom `foto_urls` (JSON array
  /// String, bukan int) -- gap-closure "Foto Produk".
  List<String> _daftarStringDariCache(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => e as String).toList();
      }
    } catch (_) {
      // Data cache lama/korup -- anggap tanpa foto, bukan error fatal.
    }
    return const [];
  }

  // Pemetaan konfigurasi->Sesi dipindah ke Sesi.terapkanKonfig (dipakai juga
  // landing varian Inventory & Sales) -- wrapper tipis ini dipertahankan
  // supaya seluruh call-site lama di file ini tidak berubah.
  Future<void> _terapkanKonfig(Map<String, dynamic> konfig) async {
    Sesi.instance.terapkanKonfig(konfig);
    await ApiClient.instance.simpanUserIdAktif(Sesi.instance.userId);
  }

  /// Bungkus [_terapkanKonfig] dengan penjagaan toko-per-perangkat -- lihat
  /// JavaDoc [TokoAktifLokal]. Panggil ini (BUKAN [_terapkanKonfig] langsung)
  /// di setiap alur yang mengambil `konfigurasi` dari server.
  ///
  /// [klaimBaru] = true HANYA dari alur pemilihan toko EKSPLISIT oleh kasir
  /// di perangkat ini ([_gantiToko]/[_pastikanTokoDipilih]) -- perangkat ini
  /// "mengklaim" toko yang baru dipilih, menimpa klaim lama bila ada.
  ///
  /// [klaimBaru] = false (default, dipakai refresh biasa) -- kalau perangkat
  /// ini SUDAH punya klaim toko yang masih valid (ada di `daftarToko` toko
  /// yang boleh diakses akun ini), klaim lokal itu yang menang, BUKAN
  /// saran/perubahan dari server (yang bisa saja berasal dari jendela/mesin
  /// LAIN yang berbagi akun sama). Kalau belum punya klaim sama sekali
  /// (mis. baru pertama kali login di perangkat ini), saran server diterima
  /// APA ADANYA dan langsung dijadikan klaim baru perangkat ini.
  Future<void> _terapkanKonfigDenganGuardToko(Map<String, dynamic> konfig,
      {bool klaimBaru = false}) async {
    await _terapkanKonfig(konfig);
    final userId = Sesi.instance.userId;
    if (userId.isEmpty) return;
    if (!Sesi.instance.multiToko) {
      if (Sesi.instance.tokoId != null) {
        await TokoAktifLokal.instance.simpan(userId, Sesi.instance.tokoId!);
      }
      return;
    }

    if (klaimBaru) {
      if (Sesi.instance.tokoId != null) {
        await TokoAktifLokal.instance.simpan(userId, Sesi.instance.tokoId!);
      }
      return;
    }

    final idKlaimLokal = await TokoAktifLokal.instance.muat(userId);
    if (idKlaimLokal == null) {
      // Belum ada pilihan lokal: terima pilihan terakhir server. Jika server
      // juga belum pernah menyimpan pilihan, nilai ini adalah toko bawaan
      // Tbmuser/Pedagang yang dikirim konfigurasi. Simpan pada KEDUA sisi.
      if (Sesi.instance.tokoId != null) {
        await TokoAktifLokal.instance.simpan(userId, Sesi.instance.tokoId!);
        await ApiClient.instance
            .aksi('pilih_toko_aktif', {'id_toko': Sesi.instance.tokoId!});
      }
      return;
    }

    final tokoKlaim =
        Sesi.instance.daftarToko.where((t) => t['id'] == idKlaimLokal);
    if (tokoKlaim.isEmpty) {
      // Klaim lama sudah tak berlaku (mis. akses toko itu dicabut) -- lepas
      // klaim lama, terima saran server sbg klaim baru.
      if (Sesi.instance.tokoId != null) {
        await TokoAktifLokal.instance.simpan(userId, Sesi.instance.tokoId!);
        await ApiClient.instance
            .aksi('pilih_toko_aktif', {'id_toko': Sesi.instance.tokoId!});
      } else {
        await TokoAktifLokal.instance.hapus(userId);
      }
      return;
    }

    // Klaim lokal masih valid -- MENANG atas saran server, apa pun toko yang
    // server sarankan (bisa jadi hasil pilihan jendela/mesin lain).
    final idDariServer = Sesi.instance.tokoId;
    Sesi.instance.tokoId = idKlaimLokal;
    Sesi.instance.tokoNama = '${tokoKlaim.first['nama'] ?? ''}';
    if (idDariServer != idKlaimLokal) {
      // Pilihan lokal adalah pengalaman login terakhir pada instalasi ini;
      // sinkronkan kembali ke Tbmuser agar API server memakai toko yang sama.
      await ApiClient.instance
          .aksi('pilih_toko_aktif', {'id_toko': idKlaimLokal});
    }
  }

  /// Multi-toko -- gerbang "pilih toko" WAJIB sebelum apa pun lain kalau akun
  /// ini boleh akses >1 toko (`konfigurasi.multiToko`, lihat JavaDoc
  /// `Sesi.multiToko`) dan belum pernah memilih (`tokoAktifId` null). Reuse
  /// aksi `pilih_toko_aktif` yang SUDAH ADA server (padanan `konfigurasi.jsp`
  /// gate multi-toko) -- setelah dipilih, `konfigurasi` diambil ULANG supaya
  /// tokoId/tokoNama/dst mencerminkan toko yang baru dipilih.
  Future<Map<String, dynamic>> _pastikanTokoDipilih(
      Map<String, dynamic> konfig) async {
    if (konfig['multiToko'] != true || konfig['tokoAktifId'] != null) {
      return konfig;
    }
    final daftar =
        ((konfig['daftarToko'] as List?) ?? []).cast<Map<String, dynamic>>();
    if (daftar.isEmpty || !mounted) return konfig;
    final dipilih = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: const Text('Pilih Toko'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                      'Akun ini memiliki akses ke lebih dari satu toko. Pilih toko yang akan dioperasikan.')),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: daftar
                      .map((t) => ListTile(
                            title: Text('${t['nama']}'),
                            onTap: () =>
                                Navigator.of(context).pop(t['id'] as int?),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (dipilih == null) return konfig;
    try {
      await ApiClient.instance.aksi('pilih_toko_aktif', {'id_toko': dipilih});
      // SENGAJA tanpa fallback cache: konfigurasi di sini harus mencerminkan
      // toko yang BARU dipilih; snapshot lokal masih milik toko sebelumnya.
      return await ApiClient.instance.aksi('konfigurasi');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal memilih toko: $e')));
      }
      return konfig;
    }
  }

  /// Panggil lagi gerbang pilih-toko kapan saja (mis. dari Konfigurasi, saat
  /// kasir ingin PINDAH ke toko lain di tengah sesi -- bukan cuma sekali di
  /// awal login).
  Future<void> _gantiToko() async {
    final konfig = await MasterOffline.objekDenganCache(
        'konfigurasi', const {}, 'konfigurasi');
    final hasilBaru =
        await _pastikanTokoDipilih({...konfig, 'tokoAktifId': null});
    await _terapkanKonfigDenganGuardToko(hasilBaru, klaimBaru: true);
    if (mounted) setStateIfMounted(() {});
    await _muatAwal();
  }

  Future<void> _sinkronKatalogDanKonfigurasi(
      {bool tampilkanErrorJikaKosong = false}) async {
    try {
      var konfig = await MasterOffline.objekDenganCache(
          'konfigurasi', const {}, 'konfigurasi');
      konfig = await _pastikanTokoDipilih(konfig);
      await _terapkanKonfigDenganGuardToko(konfig);
      if (!Sesi.instance.bolehMenu('kasir')) {
        return;
      }

      await _muatKatalogLazy();
    } catch (e) {
      final off = e is ApiException && e.offline;
      if (tampilkanErrorJikaKosong && _semuaProduk.isEmpty) {
        setStateIfMounted(() => _pesanError = off
            ? 'Belum ada data katalog tersimpan & server tidak terjangkau. Sambungkan internet lalu coba lagi.'
            : e.toString());
      }
    }
  }

  Future<void> _muatKatalogLazy({
    String keyword = '',
    int? generasiCari,
  }) async {
    final kataPermintaan = keyword.trim();
    final targetMaks =
        kataPermintaan.isEmpty ? _batasProdukAwal : _batasHasilPencarian;
    final Map<String, dynamic> baseParams = {
      if (kataPermintaan.isNotEmpty) 'keyword': kataPermintaan,
      // Nyatakan lingkup secara eksplisit. Admin yang tidak terikat satu toko
      // akan mendapat 0 produk dari peladen bila `semuaToko` tidak dikirim.
      if (Sesi.instance.idTokoTerpilih != null)
        'toko_id': Sesi.instance.idTokoTerpilih,
      if (Sesi.instance.idTokoTerpilih == null && Sesi.instance.isAdmin)
        'semuaToko': true,
    };

    // Catatan arsitektur penting: PosApi.prosesKatalog di server menjepit
    // `pageSize = Math.min(100, page_size)`. Untuk gerai restoran ber-menu
    // banyak (mis. DR Semplak 257 menu & 13 kategori), ambil multi-halaman
    // ringan (maks. 4 halaman x 100 = 400 produk) dan gabungkan kategori
    // seluruh halaman supaya pill kategori & katalog kasir 100% utuh sejak
    // pemuatan pertama tanpa memicu OutOfMemory pada katalog 50.000 SKU.
    final semuaProdukJson = <Map<String, dynamic>>[];
    final petaKategori = <int, Kategori>{};
    int halaman = 1;
    const int ukuranHalamanServer = 100;
    while (semuaProdukJson.length < targetMaks && halaman <= 4) {
      final katalog = await ApiClient.instance.aksi('katalog', {
        ...baseParams,
        'page': halaman,
        'page_size': ukuranHalamanServer,
      });
      final batchProduk = ((katalog['produk'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      for (final rawKat in (katalog['kategori'] as List?) ?? const []) {
        if (rawKat is Map) {
          final kat = Kategori.fromJson(Map<String, dynamic>.from(rawKat));
          petaKategori[kat.id] = kat;
        }
      }
      semuaProdukJson.addAll(batchProduk);
      final totalServer = (katalog['total'] as num?)?.toInt() ?? 0;
      if (batchProduk.length < ukuranHalamanServer ||
          (totalServer > 0 && semuaProdukJson.length >= totalServer)) {
        break;
      }
      halaman++;
    }

    final produk = semuaProdukJson
        .map(Produk.fromJson)
        .where((p) => p.jenisItem != 'BAHAN' && p.jenisItem != 'EKSTRA')
        .toList();
    final kategori = petaKategori.values.toList()
      ..sort((a, b) => a.nama.toLowerCase().compareTo(b.nama.toLowerCase()));

    await CoreDb.instance.upsertProdukCache(
      semuaProdukJson.map(Produk.baseKeCacheRow).toList(),
      tokoId: Sesi.instance.idTokoTerpilih,
    );

    // Respons HTTP dapat datang tidak berurutan. Jangan biarkan hasil kata
    // lama menimpa hasil kata yang sedang terlihat di kotak pencarian.
    final generasiMasihAktif =
        generasiCari == null || generasiCari == _generasiCariProduk;
    if (mounted &&
        generasiMasihAktif &&
        _kataKunciController.text.trim() == kataPermintaan) {
      setStateIfMounted(() {
        _semuaProduk = produk;
        _kategori = kategori;
        if (_jenisPenjualan != 'TOKO') {
          _hargaKanal = _bangunPetaHargaKanalUntukProduk(_jenisPenjualan);
        }
      });
      _jadwalkanEvaluasiHargaCoret();
    }
  }

  Future<void> _muatKatalogPencarianAman(
      String keyword, int generasiCari) async {
    try {
      await _muatKatalogLazy(
        keyword: keyword,
        generasiCari: generasiCari,
      );
    } catch (_) {
      // Hasil cache lokal tetap dapat dipakai ketika jaringan putus. Error
      // jaringan pencarian tidak boleh menutup dropdown atau mengunci POS.
    }
  }

  void _cariProdukLazy(String nilai) {
    // Naikkan sebelum debounce. Dengan begitu respons yang SUDAH berjalan
    // langsung dianggap usang saat pengguna mengetik lagi, termasuk ketika
    // kata akhirnya sama (mis. ketik c, hapus, lalu c kembali).
    final generasiCari = ++_generasiCariProduk;
    setStateIfMounted(() => _kataKunci = nilai);
    _debounceCariProduk?.cancel();
    _debounceCariProduk = Timer(const Duration(milliseconds: 250), () async {
      final kata = nilai.trim();
      try {
        final cache = await CoreDb.instance.produkCache(
          keyword: kata,
          tokoId: Sesi.instance.idTokoTerpilih,
          limit: kata.isEmpty ? _batasProdukAwal : _batasHasilPencarian,
        );
        if (!mounted ||
            generasiCari != _generasiCariProduk ||
            _kataKunciController.text.trim() != kata) {
          return;
        }
        setStateIfMounted(
            () => _semuaProduk = cache.map(_produkDariCache).toList());
        _jadwalkanEvaluasiHargaCoret();
        // Cari ke server di belakang agar produk baru yang belum ada di cache
        // tetap ditemukan; hasil dibatasi, bukan seluruh katalog.
        unawaited(_muatKatalogPencarianAman(kata, generasiCari));
      } catch (_) {}
    });
  }

  /// Satu-satunya titik masuk pemeriksaan sesi kas. Bila sudah ada pemeriksaan
  /// berjalan (mis. pemuatan awal), panggilan berikutnya menunggu hasil yang
  /// sama -- mencegah dua request `sesi_kas_status` bersamaan dan membuat tombol
  /// "Cek Kas" tetap punya aksi saat status belum terbaca.
  Future<void> _periksaSesiKas() {
    final berjalan = _cekKasSesiBerjalan;
    if (berjalan != null) return berjalan;
    final future = _jalankanPemeriksaanKas();
    _cekKasSesiBerjalan = future;
    return future;
  }

  Future<void> _jalankanPemeriksaanKas() async {
    try {
      await _periksaSesiKasInternal();
    } finally {
      _cekKasSesiBerjalan = null;
    }
  }

  Future<void> _periksaSesiKasInternal() async {
    // Beri kesempatan sesi lokal yang masih pending (mis. baru dibuka di layar
    // Kasir SEBELUMNYA, gagal sinkron, lalu kasir pindah menu & kembali lagi)
    // utk sinkron DULU sebelum status "tertutup" dari server dipercaya --
    // gap-closure: SEBELUMNYA method ini langsung percaya jawaban server &
    // memanggil tutupSemuaSesiKasLokal() kalau server blm tahu, MENGHAPUS baris
    // pending itu SEBELUM ia pernah dapat kesempatan coba sinkron sama sekali
    // (retry lama cuma jalan lewat _muatKasSaatIni, yg no-op selama _kasTerbuka
    // masih null di pemuatan layar pertama) -- itulah sumber "Buka Kas muncul
    // lagi setiap ganti menu" walau baru saja dibuka.
    if (!await _cobaSinkronBukaKasPendingAman()) return;
    try {
      final hasil = await ApiClient.instance.aksi('sesi_kas_status', {
        'id_toko': Sesi.instance.tokoId,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
      });
      final terbuka = hasil['terbuka'] == true;
      final diPerangkatLain = _sesiMengunciPerangkat(hasil, hasil['sesiDiPerangkatLain'] == true);
      if (terbuka) {
        // disinkronkan:true -- ini status ASLI dari server (sudah terkonfirmasi),
        // bukan optimistic-write, jadi tak perlu masuk antrian retry.
        //
        // KE-FIX (61 transaksi tertahan di Toko Al Bahjah, 21-08-2026, ditolak
        // server dengan "Transaksi berasal dari sesi kas yang berbeda").
        // Baris ini DAHULU menyimpan kode KARANGAN 'sesi-<tokoId>' -- kode yang
        // tidak pernah ada di server. Setiap penjualan sesudahnya membawa
        // kode_sesi_kas itu pada payload-nya, server mencarinya, tidak ketemu,
        // lalu menolak seluruh transaksinya. Gejalanya baru muncul ketika status
        // kas datang dari server (mis. aplikasi baru dibuka) dan bukan dari layar
        // Buka Kas -- jalur Buka Kas memang sudah menyimpan kode yang benar,
        // itulah sebabnya sebagian transaksi berhasil dan sebagian tidak.
        //
        // Server SUDAH mengirim kode aslinya lewat `kodeSesiKas` sejak lama;
        // yang kurang hanyalah memakainya. Bila jawabannya tidak memuat kode itu
        // (server lama), kode lokal yang sudah ada dipertahankan apa adanya --
        // lebih baik daripada menimpanya dengan karangan.
        //
        // JANGAN PERNAH mengarang kode sesi di sini. Kode sesi yang disimpan
        // ke basis data lokal ikut pada payload SETIAP penjualan sesudahnya
        // sebagai `kode_sesi_kas`, dan server memakainya untuk menentukan
        // sesi kas mana yang menampung transaksi itu. Kode yang tidak ada di
        // server membuat SELURUH penjualan sesudahnya ditolak permanen.
        // Satu-satunya sumber yang sah adalah `kodeSesiKas` dari server, atau
        // kode yang memang sudah tersimpan lokal dari layar Buka Kas.
        final kodeServer = '${hasil['kodeSesiKas'] ?? ''}'.trim();
        final kodeLokalLama =
            '${(await CoreDb.instance.sesiKasAktif())?['kode'] ?? ''}'.trim();
        final kodeDipakai = kodeServer.isNotEmpty ? kodeServer : kodeLokalLama;
        if (kodeDipakai.isNotEmpty) {
          await CoreDb.instance.bukaSesiKasLokal(
            kodeDipakai,
            (hasil['modalAwal'] as num?)?.toDouble() ?? 0,
            disinkronkan: true,
          );
        }
      } else {
        await CoreDb.instance.tutupSemuaSesiKasLokal();
      }
      if (mounted) {
        setStateIfMounted(() {
          _kasTerbuka = terbuka;
          _sesiKasDiPerangkatLain = diPerangkatLain;
          _bolehAmbilAlihSesiKas =
              diPerangkatLain && hasil['bolehAmbilAlihSesi'] == true;
          _namaPerangkatSesiLain = '${hasil['namaPerangkatLain'] ?? ''}';
          _pesanSesiKas = '${hasil['description'] ?? ''}';
        });
      }
      if (mounted) {
        setStateIfMounted(() => _kasSaatIni =
            terbuka ? (hasil['kasSaatIni'] as num?)?.toDouble() ?? 0 : null);
        if (terbuka) _jadwalkanFokusCariItem();
      }
    } catch (_) {
      // Offline saat cek status -- pakai sumber lokal (local-first, sama spt Electron).
      final lokal = await CoreDb.instance.sesiKasAktif();
      if (mounted) {
        setStateIfMounted(
            () => _kasTerbuka = lokal != null || !Sesi.instance.wajibSesiKas);
        if (lokal != null || !Sesi.instance.wajibSesiKas) {
          _jadwalkanFokusCariItem();
        }
      }
    }
  }

  /// Menutup paksa sesi kas yang masih terbuka pada perangkat lain/kasir lain.
  /// Mendukung eksekusi langsung oleh Supervisor/Admin toko, maupun otorisasi
  /// kredensial Supervisor saat tablet sedang login menggunakan akun kasir shift
  /// berikutnya (mis. pergantian shift Niken / Hendar ketika kasir sebelumnya
  /// lupa menutup kas).
  Future<void> _tutupPaksaSesiKasLain() async {
    try {
      final status = await ApiClient.instance.aksi('sesi_kas_status', {
        'id_toko': Sesi.instance.tokoId,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
      });
      final kodeSesi =
          '${status['kodeSesiKas'] ?? status['kode'] ?? ''}'.trim();
      final idSesi = status['idSesiLain'] ?? status['idSesiKas'];
      final adaSesiAktif = kodeSesi.isNotEmpty ||
          idSesi != null ||
          status['sesiDiPerangkatLain'] == true ||
          status['terbuka'] == true;
      if (!adaSesiAktif) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Tidak ditemukan sesi kas aktif untuk ditutup.')));
        }
        return;
      }
      if (!mounted) return;
      final namaKasirSesi =
          '${status['kasirNamaLain'] ?? status['kasirNama'] ?? 'kasir sebelumnya'}';
      final kasEstimasi = ((status['kasSaatIniLain'] ?? status['kasSaatIni']) as num?)?.toDouble() ?? 0;
      final labelKode = kodeSesi.isNotEmpty
          ? 'Kode sesi: $kodeSesi'
          : (idSesi != null ? 'ID sesi: #$idSesi' : 'Sesi aktif perangkat/toko');
      final adalahSupervisorLangsung = status['bolehTutupPaksaLangsung'] == true ||
          Sesi.instance.supervisorPedagang ||
          Sesi.instance.isAdmin ||
          Sesi.instance.bolehKelola;

      final spvUserCtrl = TextEditingController();
      final spvPassCtrl = TextEditingController();
      final uangFisikCtrl =
          TextEditingController(text: kasEstimasi.round().toString());

      Map<String, String>? hasilDialog;
      try {
        hasilDialog = await showDialog<Map<String, String>>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Tutup Paksa Sesi Kas'),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sesi kas milik $namaKasirSesi akan ditutup agar shift baru dapat dimulai. '
                      'Tindakan ini dicatat di jejak audit sesi.\n\n$labelKode',
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: uangFisikCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: 'Uang Fisik Tunai di Laci (Rp)',
                        helperText:
                            'Kas seharusnya tercatat: ${_formatRupiah.format(kasEstimasi)}',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (!adalahSupervisorLangsung) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Verifikasi Akun Supervisor Outlet:',
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: spvUserCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Username Supervisor',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: spvPassCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Password Supervisor',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(d).pop(),
                  child: const Text('Batal')),
              FilledButton(
                  onPressed: () => Navigator.of(d).pop({
                        'uangFisik': uangFisikCtrl.text.trim(),
                        'spvUser': spvUserCtrl.text.trim(),
                        'spvPass': spvPassCtrl.text,
                      }),
                  child: const Text('Tutup Paksa Sesi')),
            ],
          ),
        );
      } finally {
        spvUserCtrl.dispose();
        spvPassCtrl.dispose();
        uangFisikCtrl.dispose();
      }
      if (hasilDialog == null) return;
      if (!adalahSupervisorLangsung &&
          (hasilDialog['spvUser']!.isEmpty ||
              hasilDialog['spvPass']!.isEmpty)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Masukkan username dan password Supervisor untuk menutup paksa sesi.')));
        }
        return;
      }
      final uangFisikPaksa =
          double.tryParse(hasilDialog['uangFisik'] ?? '') ?? kasEstimasi;
      final payloadPaksa = <String, dynamic>{
        'id_toko': Sesi.instance.tokoId,
        if (kodeSesi.isNotEmpty) 'kode': kodeSesi,
        if (idSesi != null) 'id_sesi': idSesi,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
        'uang_fisik': uangFisikPaksa,
        'keterangan': 'Ditutup paksa atas persetujuan Supervisor untuk pergantian shift.',
        'tutup_paksa': true,
        if (!adalahSupervisorLangsung) ...{
          'supervisor_user_id': hasilDialog['spvUser'],
          'supervisor_password': hasilDialog['spvPass'],
        },
      };
      await ApiClient.instance.aksi('sesi_kas_tutup', payloadPaksa);
      await _periksaSesiKas();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Sesi kas sebelumnya berhasil ditutup. Silakan buka kas untuk shift baru.')));
      }
    } catch (e) {
      if (mounted) {
        await tampilkanKesalahan(context, e is ApiException ? e.info : e,
            aktivitas: 'menutup paksa sesi kas');
      }
    }
  }

  /// Memulihkan ikatan perangkat sesi kas terbuka milik akun kasir sendiri ke
  /// perangkat ini (mis. setelah mati listrik mendadak atau pergantian PC kasir
  /// di toko yang sama) tanpa kehilangan modal awal maupun transaksi berjalan.
  Future<void> _ambilAlihSesiKasKePerangkatIni() async {
    try {
      final hasil = await ApiClient.instance.aksi('sesi_kas_ambil_alih', {
        'id_toko': Sesi.instance.tokoId,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
      });
      final kodeServer = '${hasil['kodeSesiKas'] ?? ''}'.trim();
      if (kodeServer.isNotEmpty) {
        await CoreDb.instance.bukaSesiKasLokal(
          kodeServer,
          (hasil['modalAwal'] as num?)?.toDouble() ?? 0,
          disinkronkan: true,
        );
      }
      await _periksaSesiKas();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Sesi kas berhasil dilanjutkan di perangkat ini.'),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$e'),
        ));
      }
    }
  }

  /// Muat ulang saldo Kas Sekarang -- dipanggil dari [_perbaruiJumlahPending]
  /// tiap kali transaksi baru selesai (Bayar/Tahan/Sinkronkan) supaya pil
  /// toolbar selalu segar. Sekalian titik retry alami utk buka-kas lokal yang
  /// belum terkonfirmasi server ([_cobaSinkronBukaKasPending]) DAN sekalian
  /// koreksi [_kasTerbuka] dari status server sungguhan -- SEBELUMNYA method
  /// ini cuma update [_kasSaatIni], [_kasTerbuka] dibiarkan apa adanya sampai
  /// layar dimuat ulang penuh, itulah sumber bug topbar "Kas Terbuka" yang
  /// diam2 sudah tak sinkron dgn gerbang checkout server (mandatory sejak
  /// 2026-08-11).
  Future<void> _muatKasSaatIni() async {
    if (_kasTerbuka != true) return;
    if (!await _cobaSinkronBukaKasPendingAman()) return;
    try {
      final hasil = await ApiClient.instance.aksi('sesi_kas_status', {
        'id_toko': Sesi.instance.tokoId,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
      });
      final terbuka = hasil['terbuka'] == true;
      final diPerangkatLain = _sesiMengunciPerangkat(hasil, hasil['sesiDiPerangkatLain'] == true);
      if (mounted) {
        setStateIfMounted(() {
          _kasTerbuka = terbuka;
          _sesiKasDiPerangkatLain = diPerangkatLain;
          _bolehAmbilAlihSesiKas =
              diPerangkatLain && hasil['bolehAmbilAlihSesi'] == true;
          _namaPerangkatSesiLain = '${hasil['namaPerangkatLain'] ?? ''}';
          _pesanSesiKas = '${hasil['description'] ?? ''}';
          _kasSaatIni =
              terbuka ? (hasil['kasSaatIni'] as num?)?.toDouble() ?? 0 : null;
        });
      }
      if (!terbuka) {
        await CoreDb.instance.tutupSemuaSesiKasLokal();
      }
    } catch (_) {
      // Offline -- biarkan angka/status lama, jangan ganti dgn nilai yg menyesatkan.
    }
  }

  /// Kegagalan SQLite `SQLITE_MISUSE` saat membaca retry lokal tidak boleh
  /// menutup seluruh POS atau menghapus/mengubah sesi yang belum tersinkron.
  /// Kunci kasir sementara dan biarkan operator mencoba pemeriksaan ulang.
  /// Status sesi server tetap diperiksa pada pemanggilan berikutnya.
  Future<bool> _cobaSinkronBukaKasPendingAman() async {
    try {
      await _cobaSinkronBukaKasPending();
      return true;
    } catch (e) {
      if (!CoreDb.kesalahanPemakaianSqlite(e)) rethrow;
      if (kDebugMode) {
        debugPrint('Pemeriksaan sesi kas lokal tertunda: SQLite API misuse.');
      }
      if (mounted) {
        setStateIfMounted(() {
          _kasTerbuka = false;
          _kasSaatIni = null;
          _pesanSesiKas =
              'Status kas lokal belum dapat dibaca. Transaksi dikunci sementara. Tekan Cek Ulang; jangan hapus data aplikasi.';
        });
      }
      return false;
    }
  }

  /// Tutup Kas (spec §17) -- selisih SELALU dihitung server (`sesi_kas_tutup`),
  /// klien tak pernah menghitung sendiri. Sukses -> tandai lokal tertutup,
  /// gerbang Buka Kas otomatis muncul lagi utk sesi berikutnya, lalu tampilkan
  /// modal "Produk Perlu Direstok" (stokMenipis) langsung tanpa langkah tambahan.
  Future<void> _bukaRekapPenjualanItem() async {
    await RekapPenjualanItemDialog.tampilkan(context);
  }

  Future<void> _bukaDialogTutupKas({bool fokusMutasiKas = false}) async {
    final tokoIdAktif = Sesi.instance.tokoId;
    if (tokoIdAktif == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Pilih toko terlebih dahulu sebelum memeriksa sesi kas.')));
      }
      return;
    }
    if (!fokusMutasiKas) {
      final pending = await CoreDb.instance.jumlahTransaksiPendingPemilik(
        akunKunci: Sesi.instance.userId,
        tokoId: tokoIdAktif,
        // Sesi kas terikat ke perangkat. Tanpa filter ini, antrean akun/toko
        // yang tersimpan pada perangkat kasir lain ikut menahan tutup kas.
        idPerangkat: IdentitasMesin.instance.idMesin,
      );
      if (pending > 0) {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Kas belum dapat ditutup'),
            content: Text(
              'Masih ada $pending transaksi dari akun, toko, dan perangkat ini '
              'yang belum diterima server. Jalankan Sinkronisasi dan pastikan '
              'antrean menjadi kosong. Sesi kas dipertahankan agar transaksi '
              'tersebut tetap masuk ke kasir dan shift yang benar.',
            ),
            actions: [
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  _sinkronkanSekarang();
                },
                icon: const Icon(Icons.sync, size: 16),
                label: const Text('Sinkronkan Sekarang'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Mengerti'),
              ),
            ],
          ),
        );
        return;
      }
    }
    Map<String, dynamic>? status;
    try {
      status = await ApiClient.instance.aksi('sesi_kas_status', {
        'id_toko': Sesi.instance.tokoId,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
      });
    } catch (e) {
      // Fallback Local-First: saat tablet kasir sedang offline di lapangan,
      // pencatatan Kas Keluar + foto bukti struk tetap wajib dapat dibuka dan
      // disimpan ke antrean lokal (Keputusan WA Tim DKB #8).
      final sesiLokal = await CoreDb.instance.sesiKasAktif();
      if (fokusMutasiKas && (sesiLokal != null || _kasTerbuka == true)) {
        status = <String, dynamic>{
          'terbuka': true,
          'kodeSesiKas': sesiLokal?['kode'] ?? '',
          'modalAwal': (sesiLokal?['modal_awal'] as num?)?.toDouble() ?? 0,
          'totalTunai': 0.0,
          'totalNonTunai': 0.0,
          'kasSaatIni': _kasSaatIni ??
              ((sesiLokal?['modal_awal'] as num?)?.toDouble() ?? 0),
          'kasirNama': Sesi.instance.userNama.isNotEmpty
              ? Sesi.instance.userNama
              : Sesi.instance.userId,
          'waktuBuka': sesiLokal?['waktu_buka'] ?? '-',
          'offlineFallback': true,
        };
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Gagal memuat status kas: $e')));
        }
        return;
      }
    }
    if (status['terbuka'] != true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Tidak ada sesi kas yang terbuka.')));
      }
      return;
    }
    final kasSaatIni = (status['kasSaatIni'] as num?)?.toDouble() ?? 0;
    if (!mounted) return;
    final hasilTutup = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogTutupKas(
        status: status!,
        bolehKoreksiNominal: Sesi.instance.bolehKelola,
        bukaFormMutasiAwal: fokusMutasiKas,
        onMutasiBerubah: () {
          unawaited(_muatKasSaatIni());
        },
      ),
    );
    if (hasilTutup == null) return;

    final kodeLokal =
        (await CoreDb.instance.sesiKasAktif())?['kode'] as String?;
    try {
      final payloadTutup = <String, dynamic>{
        'id_toko': Sesi.instance.tokoId,
        'kode': kodeLokal,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
        'uang_fisik': hasilTutup['uangFisik'],
        'keterangan': hasilTutup['keterangan'],
      };
      if (hasilTutup['modalAwalKoreksi'] != null) {
        payloadTutup['modal_awal_koreksi'] = hasilTutup['modalAwalKoreksi'];
        payloadTutup['alasan_koreksi'] = hasilTutup['alasanKoreksi'];
      }
      if (hasilTutup['penjualanTunaiKoreksi'] != null) {
        payloadTutup['penjualan_tunai_koreksi'] =
            hasilTutup['penjualanTunaiKoreksi'];
        payloadTutup['alasan_koreksi'] = hasilTutup['alasanKoreksi'];
      }
      if (hasilTutup['kontrolAyam'] is Map) {
        payloadTutup['kontrol_ayam'] = hasilTutup['kontrolAyam'];
      }
      final hasil =
          await ApiClient.instance.aksi('sesi_kas_tutup', payloadTutup);
      if (kodeLokal != null) await CoreDb.instance.tutupSesiKasLokal(kodeLokal);
      if (mounted) setStateIfMounted(() => _kasTerbuka = false);
      final selisih = (hasil['selisih'] as num?)?.toDouble() ?? 0;
      final stokMenipis =
          ((hasil['stokMenipis'] as List?) ?? []).cast<Map<String, dynamic>>();
      if (!mounted) return;
      final laporan = hasil['laporanTutupKas'] is Map
          ? Map<String, dynamic>.from(hasil['laporanTutupKas'] as Map)
          : <String, dynamic>{
              'kasSeharusnya': kasSaatIni,
              'jumlahKasTunai': hasilTutup['uangFisik'],
              'selisih': selisih,
            };
      await showDialog(
        context: context,
        builder: (_) => LaporanTutupKasDialog(laporan: laporan),
      );
      if (stokMenipis.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${stokMenipis.length} produk perlu direstok.'),
          duration: const Duration(seconds: 6),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal menutup kas: $e')));
      }
    }
  }

  Future<void> _bukaKas(double modalAwal, String catatan) async {
    final kode =
        'kas-${Sesi.instance.tokoId}-${DateTime.now().millisecondsSinceEpoch}';
    // Buka kas wajib mendapat lease server dahulu. Ini satu-satunya cara menjamin
    // akun yang sama tidak membuka kas pada dua perangkat ketika keduanya berbeda
    // database lokal. Operasi penjualan tetap dapat offline setelah lease diperoleh.
    try {
      final hasilBuka = await ApiClient.instance.aksi('sesi_kas_buka', {
        'id_toko': Sesi.instance.tokoId,
        'kode': kode,
        'modal_awal': modalAwal,
        // Server SUDAH menerima+menyimpan field ini sejak lama
        // (KantinHelper.sesiKasBuka -> SesiKasUtil.buka -> setKeterangan) --
        // hanya form Buka Kas yg belum pernah mengirimkannya.
        'keterangan': catatan,
        'id_perangkat': IdentitasMesin.instance.idMesin,
        'nama_perangkat': IdentitasMesin.instance.namaMesin,
      });
      final kodeAktif = '${hasilBuka['kode'] ?? kode}';
      final modalAktif =
          (hasilBuka['modalAwal'] as num?)?.toDouble() ?? modalAwal;
      await CoreDb.instance
          .bukaSesiKasLokal(kodeAktif, modalAktif, disinkronkan: true);
      if (mounted) {
        setStateIfMounted(() => _kasTerbuka = true);
        _jadwalkanFokusCariItem();
      }
    } catch (e) {
      if (mounted) setStateIfMounted(() => _kasTerbuka = false);
      if (mounted) {
        await tampilkanKesalahan(context, e is ApiException ? e.info : e,
            aktivitas: 'membuka sesi kas');
      }
    }
  }

  /// Retry buka-kas lokal yang optimistic-write-nya belum terkonfirmasi server (lihat
  /// komentar [_bukaKas]) -- dipanggil dari [_muatKasSaatIni] supaya dapat kesempatan
  /// coba lagi tiap kali ada transaksi/aktivitas, tanpa perlu kasir restart aplikasi.
  /// `kode` dipakai ulang APA ADANYA (idempoten di server) supaya retry tak pernah
  /// membuat sesi kas dobel.
  Future<void> _cobaSinkronBukaKasPending() async {
    List<Map<String, Object?>> pending;
    try {
      pending = await CoreDb.instance.sesiKasLokalBelumSinkron();
    } catch (e) {
      if (kDebugMode) debugPrint('Gagal membaca sesi kas lokal pending: $e');
      return;
    }
    for (final row in pending) {
      final kode = row['kode'] as String;
      try {
        final hasilBuka = await ApiClient.instance.aksi('sesi_kas_buka', {
          'id_toko': Sesi.instance.tokoId,
          'kode': kode,
          'modal_awal': row['modal_awal'],
          'id_perangkat': IdentitasMesin.instance.idMesin,
          'nama_perangkat': IdentitasMesin.instance.namaMesin,
        });
        final kodeServer = '${hasilBuka['kode'] ?? kode}';
        if (kodeServer != kode) {
          await CoreDb.instance.tutupSesiKasLokal(kode);
          await CoreDb.instance.bukaSesiKasLokal(
            kodeServer,
            (hasilBuka['modalAwal'] as num?)?.toDouble() ??
                (row['modal_awal'] as num?)?.toDouble() ??
                0,
            disinkronkan: true,
          );
        } else {
          await CoreDb.instance.tandaiSesiKasTersinkron(kode);
        }
      } catch (e) {
        if (e is ApiException && !e.offline) {
          await CoreDb.instance.tutupSesiKasLokal(kode);
          if (mounted) setStateIfMounted(() => _kasTerbuka = false);
        }
        // Gangguan jaringan masih dicoba lagi di kesempatan berikutnya.
      }
    }
  }

  Future<void> _bukaDialogBukaKas() async {
    final hasil = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _DialogBukaKas(),
    );
    if (hasil == null) return;
    await _bukaKas(
      (hasil['modalAwal'] as num?)?.toDouble() ?? 0,
      (hasil['keterangan'] ?? '') as String,
    );
  }

  Future<void> _perbaruiJumlahPending() async {
    try {
      final n = await CoreDb.instance.jumlahTransaksiPending();
      if (mounted) setStateIfMounted(() => _jumlahPending = n);
    } catch (e) {
      // Gangguan penghitung antrean lokal tidak boleh memblokir seluruh layar
      // Kasir. Sinkron tetap dapat dicoba lagi dari tombol header.
      if (kDebugMode) debugPrint('Gagal membaca jumlah antrean lokal: $e');
    }
    unawaited(_muatKasSaatIni());
  }

  void _setelahTransaksiSelesai() {
    setStateIfMounted(() {
      _draftIdSumber = null;
      _draftKodeSumber = null;
      _memberAwal = null;
      _waktuTransaksiAwal = null;
      _semuaCaraBayarUntukMemberAwal = false;
      _versiTransaksi++;
    });
    unawaited(_perbaruiJumlahPending());
    // Segarkan katalog segera setelah checkout. Server sudah menghitung ulang stok dari jurnal
    // transaksi; mengambil ulang katalog di sini mencegah kartu/monitor kasir terus menampilkan
    // saldo cache sebelum transaksi. Bila sedang offline, helper tetap mempertahankan cache dan
    // sinkron berikutnya akan mencoba lagi tanpa mengganggu kasir.
    unawaited(_sinkronKatalogDanKonfigurasi());
    _jadwalkanFokusCariItem();
  }

  Future<void> _sinkronkanSekarang() async {
    if (_sinkronBerjalan) return;
    setStateIfMounted(() => _sinkronBerjalan = true);
    try {
      final hasil =
          await TransaksiOutboxService.instance.sinkronkan(sertakanGagal: true);
      await _perbaruiJumlahPending();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  '${hasil.berhasil} dari ${hasil.total} transaksi berhasil disinkron.')),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _sinkronBerjalan = false);
    }
  }

  double _hargaProdukAktif(Produk p) => _hargaKanal[p.id] ?? p.hargaJual;

  List<Produk> get _produkTersaring {
    final filterEksklusif =
        _kanalEksklusif.contains(_jenisPenjualan) && _hargaKanal.isNotEmpty;
    return _semuaProduk.where((p) {
      if (filterEksklusif && !_hargaKanal.containsKey(p.id)) {
        return false;
      }
      final cocokKategori =
          _kategoriTerpilih == null || p.kategoriId == _kategoriTerpilih;
      final cocokKeyword = produkCocokKataKunci(p, _kataKunci);
      return cocokKategori && cocokKeyword;
    }).toList();
  }

  /// Debounce 300ms (padanan pola [PanelKeranjang._jadwalkanEvaluasiDiskon])
  /// -- dipanggil tiap kali himpunan produk yg TERLIHAT di grid bisa berubah
  /// (katalog baru dimuat/disinkron, kategori diganti, kata kunci diketik)
  /// supaya tidak memanggil server di setiap ketukan/klik.
  void _jadwalkanEvaluasiHargaCoret() {
    _debounceHargaCoret?.cancel();
    _debounceHargaCoret =
        Timer(const Duration(milliseconds: 300), _evaluasiHargaCoret);
  }

  /// "Harga Coret" (preview katalog, gap-closure Fase 2 Stretch) -- evaluasi
  /// `diskon_evaluasi` PUBLIK (SENGAJA tanpa `id_member` -- belum ada member
  /// dipilih di tahap lihat-katalog, jadi hanya promo `berlakuSemuaMember=true`
  /// yg akan preview benar di sini; promo khusus member tetap menunggu
  /// keranjang+member spt perilaku lama, TIDAK berubah) HANYA utk produk yg
  /// sedang terlihat (dibatasi [_batasPreviewHargaCoret], bukan seluruh
  /// katalog) supaya panggilan tetap murah. Gagal/offline -> lewati diam-diam
  /// (murni enhancement visual di atas katalog offline-first yg sudah
  /// berjalan, BUKAN alasan memblokir/mengganggu render katalog).
  Future<void> _evaluasiHargaCoret() async {
    final tokoId = Sesi.instance.tokoId;
    if (tokoId == null) return;
    final tampil = _produkTersaring.take(_batasPreviewHargaCoret).toList();
    if (tampil.isEmpty) {
      if (_diskonKatalog.isNotEmpty || _cashbackKatalog.isNotEmpty) {
        setStateIfMounted(() {
          _diskonKatalog = {};
          _cashbackKatalog = {};
        });
      }
      return;
    }
    try {
      final hasil = await ApiClient.instance.aksi('diskon_evaluasi', {
        'toko_id': tokoId,
        'items': tampil
            .map((p) => {'id': p.id, 'harga': p.hargaJual, 'jumlah': 1})
            .toList(),
      });
      final items = (hasil['items'] as List?) ?? [];
      if (!mounted) return;
      final peta = <int, double>{};
      final petaCashback = <int, double>{};
      for (final it in items) {
        final m = it as Map<String, dynamic>;
        final diskon = (m['diskon'] as num?)?.toDouble() ?? 0;
        if (diskon > 0) peta[m['id'] as int] = diskon;
        final cashback = (m['cashback'] as num?)?.toDouble() ?? 0;
        if (cashback > 0) petaCashback[m['id'] as int] = cashback;
      }
      setStateIfMounted(() {
        _diskonKatalog = peta;
        _cashbackKatalog = petaCashback;
      });
    } catch (_) {
      // Offline/gagal -- biarkan katalog tampil harga normal, bukan error.
    }
  }

  /// Produk dgn [Produk.ekstraPilihan] wajib lewat picker "Pilih Ekstra"
  /// (checkbox, lihat [_bukaPickerEkstra]) SEBELUM masuk keranjang -- gerbang
  /// dilewati (jalur lama persis, tanpa perubahan) utk mayoritas produk tanpa
  /// ekstra sama sekali.
  void _tambahKeKeranjang(Produk p,
      {int jumlahAwal = 1, Map<String, dynamic>? kemasan}) {
    if (!produkBolehDijualMenurutStok(
      p,
      paksaStokMinusToko: Sesi.instance.bolehTransaksiStokHabis,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              '${p.nama} tidak dapat dijual karena stok habis dan izin stok minus tidak aktif.'),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    if (p.ekstraPilihan.isNotEmpty) {
      unawaited(_tambahKeKeranjangDenganEkstra(p, jumlahAwal: jumlahAwal));
      return;
    }
    setStateIfMounted(() {
      final existing = _keranjang
          .where((i) => i.produk.id == p.id && i.ekstra.isEmpty)
          .toList();
      if (existing.isNotEmpty) {
        final item = existing.first;
        item.jumlah += jumlahAwal;
        // Baris lama yang belum ber-kemasan mewarisi snapshot dari
        // penambahan kemasan ini; yang sudah ber-kemasan dipertahankan
        // (penambahan satuan tidak menghapus label kemasannya).
        if (kemasan != null && item.kemasanNama == null) {
          item.kemasanNama = '${kemasan['nama'] ?? ''}';
          item.kemasanQtyDasar = (kemasan['qtyDasar'] as num?)?.round();
        }
        tempatkanItemKeranjangTerbaruDiDepan(_keranjang, item);
      } else {
        final barisBaru = _itemDenganHargaKanal(p, jumlah: jumlahAwal);
        if (kemasan != null) {
          barisBaru.kemasanNama = '${kemasan['nama'] ?? ''}';
          barisBaru.kemasanQtyDasar = (kemasan['qtyDasar'] as num?)?.round();
        }
        _keranjang.insert(0, barisBaru);
      }
      if (_kataKunciController.text.isNotEmpty || _kataKunci.isNotEmpty) {
        _kataKunciController.clear();
        _kataKunci = '';
      }
    });
    _siarkanKeranjangKasir();
    _jadwalkanFokusCariItem();
    _jadwalkanEvaluasiHargaCoret();
  }

  /// Menu Pack (PDF 31-08): produk ber-Pack menampilkan pilihan satuan vs
  /// pack SAAT DIKETUK -- memilih pack menambah baris ber-satuan-jual pack
  /// (stok tetap turun per satuan dasar, mesin Fase B) dengan harga pack
  /// TETAP sebagai pratinjau; server menimpa harga yang sama saat bayar.
  void _tambahDenganPack(Produk p) {
    final bisaPack = p.packAktif &&
        p.satuanPackId != null &&
        (p.hargaPack ?? 0) > 0 &&
        (p.faktorPackKeDasar ?? 0) > 0;
    if (!bisaPack) {
      _tambahKeKeranjang(p);
      return;
    }
    final faktor = p.faktorPackKeDasar!.round();
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('Jual ${p.nama} sebagai:',
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          ListTile(
            leading: const Icon(Icons.looks_one_outlined),
            title: Text(
                '${p.satuanNama.isEmpty ? 'Satuan' : p.satuanNama} — ${_formatRupiah.format(p.hargaJual)}'),
            onTap: () {
              Navigator.pop(c);
              _tambahKeKeranjang(p);
            },
          ),
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: Text(
                '${p.satuanPackNama} — ${_formatRupiah.format(p.hargaPack!)}'),
            subtitle: Text('isi $faktor '
                '${p.satuanNama.isEmpty ? 'unit' : p.satuanNama} (harga pack tetap)'),
            onTap: () {
              Navigator.pop(c);
              _tambahPack(p);
            },
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  void _tambahPack(Produk p) {
    if (!produkBolehDijualMenurutStok(
      p,
      paksaStokMinusToko: Sesi.instance.bolehTransaksiStokHabis,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '${p.nama} tidak dapat dijual karena stok habis dan izin stok minus tidak aktif.'),
        duration: const Duration(seconds: 2),
      ));
      return;
    }
    final faktor = p.faktorPackKeDasar!;
    setStateIfMounted(() {
      final samaPack = _keranjang
          .where((i) =>
              i.produk.id == p.id &&
              i.ekstra.isEmpty &&
              i.satuanJualId == p.satuanPackId &&
              i.satuanJualKonsisten)
          .toList();
      if (samaPack.isNotEmpty) {
        final item = samaPack.first;
        item
          ..qtyInput = (item.qtyInput ?? 0) + 1
          ..jumlah = item.jumlah + faktor.round();
        tempatkanItemKeranjangTerbaruDiDepan(_keranjang, item);
      } else {
        final baris = _itemDenganHargaKanal(p, jumlah: faktor.round())
          ..satuanJualId = p.satuanPackId
          ..satuanJualNama = p.satuanPackNama
          ..qtyInput = 1
          ..faktorKeDasar = faktor
          ..hargaPackPerDasar = p.hargaPack! / faktor;
        _keranjang.insert(0, baris);
      }
      if (_kataKunciController.text.isNotEmpty || _kataKunci.isNotEmpty) {
        _kataKunciController.clear();
        _kataKunci = '';
      }
    });
    _siarkanKeranjangKasir();
    _jadwalkanFokusCariItem();
    _jadwalkanEvaluasiHargaCoret();
  }

  /// Pemilih kemasan SEKALI-KETUK (Fase A dok. 48): kasir tanpa scanner bisa
  /// menjual per kemasan lewat TEKAN-LAMA kartu produk. Memilih kemasan
  /// menambah qty dasar sebanyak isinya -- jalur yang SAMA dengan scan
  /// barcode kemasan, termasuk snapshot label untuk baris & struk.
  Future<void> _pilihKemasan(Produk p) async {
    final aktif = p.kemasan
        .where((k) => k['aktif'] != false && '${k['nama'] ?? ''}'.isNotEmpty)
        .toList();
    if (aktif.isEmpty) {
      _tambahKeKeranjang(p);
      return;
    }
    final pilihan = await showModalBottomSheet<Map<String, dynamic>?>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('Tambah ${p.nama} sebagai:',
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          ListTile(
            leading: const Icon(Icons.looks_one_outlined),
            title: Text(
                'Satuan (1 ${p.satuanNama.isEmpty ? 'unit' : p.satuanNama})'),
            onTap: () => Navigator.pop(c, const <String, dynamic>{}),
          ),
          for (final k in aktif)
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text('${k['nama']}'),
              subtitle: Text('isi ${(k['qtyDasar'] as num?)?.round() ?? 1} '
                  '${p.satuanNama.isEmpty ? 'unit' : p.satuanNama}'),
              onTap: () => Navigator.pop(c, k),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted || pilihan == null) return;
    if (pilihan.isEmpty) {
      _tambahKeKeranjang(p);
      return;
    }
    final qtyDasar = (pilihan['qtyDasar'] as num?)?.round() ?? 1;
    _tambahKeKeranjang(p, jumlahAwal: qtyDasar, kemasan: pilihan);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${pilihan['nama']} ditambahkan sebagai $qtyDasar '
          '${p.satuanNama.isEmpty ? 'unit stok' : p.satuanNama} ${p.nama}.'),
      duration: const Duration(milliseconds: 1200),
    ));
  }

  /// Alur "Pilih Ekstra" -- buka bottom sheet checkbox (batal = tidak ada apa
  /// pun ditambahkan), lalu masukkan ke keranjang PERSIS spt [_tambahKeKeranjang]
  /// biasa, hanya kunci penggabungan baris (merge-key) ikut mensyaratkan
  /// set ekstra yg SAMA PERSIS -- 2 baris produk sama tapi ekstra beda TIDAK
  /// digabung jadi satu qty, tetap 2 baris keranjang terpisah.
  Future<void> _tambahKeKeranjangDenganEkstra(Produk p,
      {int jumlahAwal = 1}) async {
    final dipilih = await _bukaPickerEkstra(p);
    if (dipilih == null || !mounted) return; // batal -- tidak menambah apa pun
    setStateIfMounted(() {
      final existing = _keranjang
          .where((i) => i.produk.id == p.id && _ekstraSama(i.ekstra, dipilih))
          .toList();
      if (existing.isNotEmpty) {
        final item = existing.first;
        item.jumlah += jumlahAwal;
        tempatkanItemKeranjangTerbaruDiDepan(_keranjang, item);
      } else {
        _keranjang.insert(
            0, _itemDenganHargaKanal(p, jumlah: jumlahAwal, ekstra: dipilih));
      }
      if (_kataKunciController.text.isNotEmpty || _kataKunci.isNotEmpty) {
        _kataKunciController.clear();
        _kataKunci = '';
      }
    });
    _siarkanKeranjangKasir();
    _jadwalkanFokusCariItem();
    _jadwalkanEvaluasiHargaCoret();
  }

  /// Resolusi [Produk.ekstraPilihan] jadi baris nama/harga siap tampil lewat
  /// cache lokal (TANPA round-trip server, lihat JavaDoc
  /// `CoreDb.produkCacheResolveByIds`) lalu tampilkan bottom sheet checkbox.
  /// `null` = kasir membatalkan (tutup sheet tanpa menekan "Tambahkan").
  Future<List<ItemEkstra>?> _bukaPickerEkstra(Produk p) async {
    List<Map<String, Object?>> daftar;
    try {
      daftar = await CoreDb.instance.produkCacheResolveByIds(p.ekstraPilihan);
    } catch (_) {
      daftar = [];
    }
    if (!mounted) return null;
    return showModalBottomSheet<List<ItemEkstra>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SheetPilihEkstra(produkNama: p.nama, daftar: daftar),
    );
  }

  /// Kunci penggabungan baris keranjang -- 2 himpunan ekstra dianggap SAMA
  /// hanya kalau isinya identik (urutan tidak relevan, lihat JavaDoc
  /// [_tambahKeKeranjangDenganEkstra]).
  bool _ekstraSama(List<ItemEkstra> a, List<ItemEkstra> b) {
    if (a.length != b.length) return false;
    final idsA = a.map((e) => e.id).toList()..sort();
    final idsB = b.map((e) => e.id).toList()..sort();
    for (var i = 0; i < idsA.length; i++) {
      if (idsA[i] != idsB[i]) return false;
    }
    return true;
  }

  /// Dropdown hasil pencarian -- padanan `renderSearchDropdown` pos-renderer.js,
  /// HANYA relevan di mode Fokus Keranjang (grid produk disembunyikan sehingga
  /// kotak cari butuh umpan balik sendiri). Sama seperti Electron: dibatasi 30
  /// baris, sumber sama dgn `_produkTersaring` (nama/kode/barcode, filter
  /// kategori aktif ikut berlaku).
  List<Produk> get _hasilPencarianDropdown =>
      _produkTersaring.take(30).toList();

  /// Dipanggil oleh klik-mouse ATAU pintasan keyboard Ctrl+angka -- padanan
  /// persis `pilihHasilPencarian(p)`: tambah ke keranjang, bersihkan kotak,
  /// tutup dropdown (otomatis krn kata kunci jadi kosong), kembalikan fokus
  /// ke kotak cari supaya kasir bisa langsung mengetik/scan lagi.
  void _pilihHasilPencarian(Produk p) {
    _tambahKeKeranjang(p);
    _kataKunciController.clear();
    setStateIfMounted(() => _kataKunci = '');
    _cariProdukLazy('');
    _jadwalkanFokusCariItem();
  }

  /// Dipanggil saat kasir menekan Enter di kotak pencarian -- padanan
  /// "Enter-keystroke detection" pada scanner barcode HID di pos-renderer.js:
  /// kalau kode/barcode COCOK PERSIS satu produk, langsung tambah ke
  /// keranjang & bersihkan kotak (siap utk scan berikutnya tanpa kasir perlu
  /// mengetuk apa pun).
  Future<void> _submitPencarian(String nilai) async {
    final v = nilai.trim();
    if (v.isEmpty) return;

    // Kandidat pencocokan barcode: nilai asli, serta konversi UPC-A (12 digit) <-> EAN-13 (awalan '0')
    final kandidat = <String>{v};
    if (v.length == 12 && RegExp(r'^\d{12}$').hasMatch(v)) {
      kandidat.add('0$v');
    } else if (v.length == 13 &&
        v.startsWith('0') &&
        RegExp(r'^\d{13}$').hasMatch(v)) {
      kandidat.add(v.substring(1));
    }

    bool cocokBarcode(String? barcode, String? kode) {
      if (barcode != null && kandidat.contains(barcode.trim())) return true;
      if (kode != null && kandidat.contains(kode.trim())) return true;
      return false;
    }

    var cocok =
        _semuaProduk.where((p) => cocokBarcode(p.barcode, p.kode)).toList();
    Produk? produkKemasan;
    Map<String, dynamic>? kemasanCocok;
    if (cocok.isEmpty) {
      for (final p in _semuaProduk) {
        for (final k in p.kemasan) {
          if (k['aktif'] != false &&
              cocokBarcode('${k['barcode'] ?? ''}', null)) {
            produkKemasan = p;
            kemasanCocok = k;
            break;
          }
        }
        if (produkKemasan != null) break;
      }
    }
    if (cocok.isEmpty) {
      final idTokoScan = Sesi.instance.idTokoTerpilih;
      final cache = await CoreDb.instance.produkCache(
        keyword: v,
        tokoId: idTokoScan,
        limit: 10,
      );
      cocok = cache
          .map(_produkDariCache)
          .where((p) => cocokBarcode(p.barcode, p.kode))
          .toList();
      if (cocok.isEmpty && produkKemasan == null) {
        final semuaCache = await CoreDb.instance.produkCache(
          keyword: '',
          tokoId: idTokoScan,
          limit: 100000,
        );
        for (final row in semuaCache) {
          final p = _produkDariCache(row);
          for (final k in p.kemasan) {
            if (k['aktif'] != false &&
                cocokBarcode('${k['barcode'] ?? ''}', null)) {
              produkKemasan = p;
              kemasanCocok = k;
              break;
            }
          }
          if (produkKemasan != null) break;
        }
      }
    }
    if (!mounted) return;
    if (produkKemasan != null && kemasanCocok != null) {
      final qtyDasar = (kemasanCocok['qtyDasar'] as num?)?.round() ?? 1;
      _tambahKeKeranjang(produkKemasan,
          jumlahAwal: qtyDasar, kemasan: kemasanCocok);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '${kemasanCocok['nama']} ditambahkan sebagai $qtyDasar ${produkKemasan.satuanNama.isEmpty ? 'unit stok' : produkKemasan.satuanNama} ${produkKemasan.nama}.'),
        duration: const Duration(milliseconds: 1200),
      ));
      _kataKunciController.clear();
      setStateIfMounted(() => _kataKunci = '');
      _cariProdukLazy('');
      _jadwalkanFokusCariItem();
      return;
    }
    if (cocok.isNotEmpty) {
      _tambahKeKeranjang(cocok.first);
      // Produk dgn ekstra BELUM tentu jadi masuk keranjang di sini -- masih
      // menunggu picker "Pilih Ekstra" (bottom sheet async, lihat
      // [_tambahKeKeranjangDenganEkstra]), kasir bisa saja membatalkannya.
      // Snackbar "ditambahkan" langsung di sini akan menyesatkan utk kasus
      // itu, jadi dilewati -- munculnya sheet itu sendiri sudah umpan balik
      // yang cukup.
      if (cocok.first.ekstraPilihan.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('${cocok.first.nama} ditambahkan'),
              duration: const Duration(milliseconds: 700)),
        );
      }
      _kataKunciController.clear();
      setStateIfMounted(() => _kataKunci = '');
      _cariProdukLazy('');
      _jadwalkanFokusCariItem();
      return;
    }

    // Fallback pencarian nama produk (ATURAN MUTLAK 395):
    // Jika kasir mengetik nama produk (bukan barcode/kode exact) lalu menekan Enter:
    // 1. Bila hasil saringan hanya 1 produk (atau 1 dari cache SQLite), langsung
    //    tambahkan ke keranjang.
    // 2. Bila ada beberapa produk yang cocok namanya, JANGAN menghapus teks
    //    pencarian (`_kataKunci`), agar grid katalog / dropdown Fokus Keranjang
    //    tetap menampilkan daftar produk tersebut untuk diklik kasir.
    var cocokNama = _produkTersaring;
    if (cocokNama.isEmpty) {
      final cacheNama = await CoreDb.instance.produkCache(
        keyword: v,
        tokoId: Sesi.instance.idTokoTerpilih,
        limit: 30,
      );
      if (!mounted) return;
      cocokNama = cacheNama.map(_produkDariCache).toList();
      if (cocokNama.isNotEmpty) {
        setStateIfMounted(() => _semuaProduk = cocokNama);
      }
    }
    if (cocokNama.length == 1) {
      final tunggal = cocokNama.first;
      _tambahKeKeranjang(tunggal);
      if (tunggal.ekstraPilihan.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${tunggal.nama} ditambahkan'),
            duration: const Duration(milliseconds: 700),
          ),
        );
      }
      _kataKunciController.clear();
      setStateIfMounted(() => _kataKunci = '');
      _cariProdukLazy('');
      _jadwalkanFokusCariItem();
      return;
    }
    if (cocokNama.length > 1) {
      setStateIfMounted(() => _kataKunci = v);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Ditemukan ${cocokNama.length} produk cocok. Klik produk yang diinginkan untuk menambah ke keranjang.'),
          duration: const Duration(milliseconds: 1400),
        ),
      );
      _jadwalkanFokusCariItem();
      return;
    }

    _kataKunciController.clear();
    setStateIfMounted(() => _kataKunci = '');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Item tidak ditemukan'),
        duration: Duration(milliseconds: 900),
      ),
    );
    _jadwalkanFokusCariItem();
  }

  Future<void> _scanProdukKasir() async {
    final kode = await BarcodeScannerScreen.pindai(
      context,
      judul: 'Scan Barcode / QR Produk',
    );
    if (!mounted || kode == null || kode.trim().isEmpty) return;
    final nilai = kode.trim();
    _kataKunciController
      ..text = nilai
      ..selection = TextSelection.collapsed(offset: nilai.length);
    await _submitPencarian(nilai);
  }

  double get _totalKeranjang => _keranjang.fold(0, (s, i) => s + i.subtotal);
  int get _jumlahItemKeranjang => _keranjang.fold(0, (s, i) => s + i.jumlah);
  bool get _adaTransaksiAktif =>
      _keranjang.isNotEmpty || _draftIdSumber != null || _memberAwal != null;

  void _siarkanKeranjangKasir() {
    final subtotal = _keranjang.fold<double>(0, (s, i) => s + i.subtotal);
    final diskon = _keranjang.fold<double>(0, (s, i) => s + i.diskon);
    final basisPajak = subtotal - diskon;
    final pajak = basisPajak * Sesi.instance.pajakPersen / 100;
    LayarPelangganBroadcaster.instance.jadwalkanKirim(
      items: _keranjang
          .map((i) => {
                'nama': i.produk.nama,
                'jumlah': i.jumlah,
                'harga': i.produk.hargaJual,
                'subtotal': i.subtotalSetelahDiskon,
              })
          .toList(),
      subtotal: subtotal,
      diskon: diskon,
      total: basisPajak + pajak,
    );
  }

  Future<void> _transaksiBaru() async {
    if (!_adaTransaksiAktif) {
      setStateIfMounted(() {
        _versiTransaksi++;
        _kataKunciController.clear();
        _kataKunci = '';
      });
      _jadwalkanFokusCariItem();
      return;
    }
    if (_keranjang.isNotEmpty) {
      final lanjut = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Mulai Transaksi Baru?'),
          content: const Text(
              'Keranjang aktif akan dikosongkan dan data transaksi saat ini dilepas.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Batal')),
            ElevatedButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Mulai Baru')),
          ],
        ),
      );
      if (lanjut != true) return;
    }
    setStateIfMounted(() {
      _keranjang.clear();
      _draftIdSumber = null;
      _draftKodeSumber = null;
      _memberAwal = null;
      _waktuTransaksiAwal = null;
      _semuaCaraBayarUntukMemberAwal = false;
      _versiTransaksi++;
      _kataKunciController.clear();
      _kataKunci = '';
    });
    LayarPelangganBroadcaster.instance
        .jadwalkanKirim(items: const [], subtotal: 0, diskon: 0, total: 0);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Transaksi baru siap.'),
        duration: Duration(milliseconds: 900),
      ));
    }
    _jadwalkanFokusCariItem();
  }

  Future<void> _bukaKeranjang() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => KeranjangScreen(
        keranjang: _keranjang,
        draftIdSumber: _draftIdSumber,
        draftKodeSumber: _draftKodeSumber,
        memberAwal: _memberAwal,
        waktuTransaksiAwal: _waktuTransaksiAwal,
        semuaCaraBayarUntukMemberAwal: _semuaCaraBayarUntukMemberAwal,
        jenisPenjualan: _jenisPenjualan,
      ),
    ));
    await _perbaruiJumlahPending();
    setStateIfMounted(() {
      if (_keranjang.isEmpty) {
        _draftIdSumber = null;
        _draftKodeSumber = null;
        _memberAwal = null;
        _waktuTransaksiAwal = null;
        _semuaCaraBayarUntukMemberAwal = false;
        _versiTransaksi++;
      }
    });
    _jadwalkanFokusCariItem();
  }

  Future<void> _logout() async {
    if (_keranjang.isNotEmpty) {
      PengamanKeranjang.tampilkanPeringatan(context);
      return;
    }
    await ApiClient.instance.hapusToken(tutupBasisData: true);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const LoginScreen()));
  }

  bool _bukaLaciBerjalan = false;

  /// F6 Buka Laci -- padanan `pos:buka-laci-kasir` Electron (lihat JavaDoc
  /// `core_hw.bukaLaciKasir`): kirim pulsa ESC/POS ke printer default Windows
  /// yang laci fisiknya nyambung lewat kabelnya. Dipakai manual (mis. tukar
  /// uang tanpa transaksi) -- BUKAN otomatis saat checkout (itu tanggung
  /// jawab alur cetak struk terpisah, belum ada di Flutter).
  Future<void> _bukaLaci() async {
    if (_bukaLaciBerjalan) return;
    setStateIfMounted(() => _bukaLaciBerjalan = true);
    try {
      await PengaturanLaci.instance.muat();
      await bukaLaciKasir(
          pinAlternatif: PengaturanLaci.instance.pinAlternatif,
          namaPrinter: PengaturanLaci.instance.namaPrinter);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Laci kasir dibuka.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal membuka laci: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _bukaLaciBerjalan = false);
    }
  }

  /// "Update Sistem" -- pemicu MANUAL cek rilis GitHub terbaru (padanan
  /// pengecekan otomatis di `_GerbangAwal._cekUpdate` pada main.dart, yang
  /// hanya jalan sekali saat app baru dibuka) -- kasir bisa cek ulang kapan
  /// saja lewat toolbar ini tanpa perlu restart aplikasi dulu.
  Future<void> _cekUpdateManual() async {
    if (!mounted) return;
    showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()));
    try {
      final info = await PackageInfo.fromPlatform();
      final hasil = await UpdateChecker.cekTerbaru(
          repoOwner: 'Zishof',
          repoName: 'zishof-platform',
          versiSaatIni: info.version,
          assetKeyword: AppVariant.updateAssetKeyword,
          tagPrefix: AppVariant.updateTagPrefix);
      if (!mounted) return;
      Navigator.of(context).pop(); // tutup loading
      if (hasil == null) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Sudah menggunakan versi terbaru.')));
        return;
      }
      final urlVarian = defaultTargetPlatform == TargetPlatform.android
          ? hasil.urlApk
          : hasil.urlExe;
      if (urlVarian == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Versi ${hasil.versi} sudah tercatat, tetapi paket ${AppVariant.namaAplikasi} belum tersedia. Aplikasi tidak akan mengunduh paket varian lain.')));
        return;
      }
      await showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: Text('Versi ${hasil.versi} Tersedia'),
          content: Text(hasil.catatanRilis.isEmpty
              ? 'Versi baru telah dirilis.'
              : hasil.catatanRilis),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Nanti')),
            ElevatedButton(
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                if (defaultTargetPlatform == TargetPlatform.android &&
                    hasil.urlApk != null) {
                  final ok = await PengaturanUpdate.instance
                      .pasangUpdateAndroidInteraktif(
                        context,
                        hasil,
                        assetKeyword: AppVariant.updateAssetKeyword,
                      )
                      .catchError((_) => false);
                  if (ok) return;
                } else if (defaultTargetPlatform == TargetPlatform.windows &&
                    (hasil.urlExe != null || hasil.urlPaketWindows != null)) {
                  final ok = await PengaturanUpdate.instance
                      .cobaPasangOtomatis(hasil, paksaKlikPengguna: true)
                      .catchError((_) => false);
                  if (ok) return;
                }
                await launchUrl(Uri.parse(urlVarian),
                    mode: LaunchMode.externalApplication);
              },
              child: const Text('Perbarui Otomatis'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memeriksa pembaruan: $e')));
    }
  }

  void _bukaBantuan() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            const BantuanScreen(menuId: 'kasir', menuJudul: 'Kasir/POS')));
  }

  void _bukaAkunSaya() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AkunSayaScreen()));
  }

  /// Windows: jendela desktop KEDUA sungguhan (bisa diseret/otomatis pindah
  /// ke monitor kedua) -- lihat JavaDoc `bukaLayarPelangganJendelaKedua`.
  /// Android: tetap `Navigator.push` di jendela yg sama (multi-window
  /// desktop tak berlaku di sana, layar ponsel cuma satu).
  Future<void> _bukaLayarPelanggan() async {
    await bukaLayarPelanggan(context);
  }

  Widget _tombolToolbar({
    required Widget icon,
    required String label,
    required VoidCallback? onPressed,
    required String tooltip,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: tooltip,
        child: TextButton.icon(
          onPressed: onPressed,
          icon: icon,
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textPrimaryOf(context),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            textStyle:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

  /// Semua aksi operasional pada halaman Kasir dikunci sampai sesi kas aktif.
  /// Navigasi sidebar dikelola AppShell dan Logout sengaja tetap tersedia.
  bool get _aksiKasirAktif =>
      !Sesi.instance.wajibSesiKas || _kasTerbuka == true;

  bool get _bolehMembukaKas => _kasTerbuka == false && !_sesiKasDiPerangkatLain;

  String get _labelStatusJaringan {
    switch (_statusJaringan.status) {
      case StatusJaringanPos.online:
        return 'Online';
      case StatusJaringanPos.offline:
        return 'Offline';
      case StatusJaringanPos.tidakStabil:
        return 'Tidak Stabil';
      case StatusJaringanPos.memeriksa:
        return 'Memeriksa';
    }
  }

  Color _warnaStatusJaringan() {
    switch (_statusJaringan.status) {
      case StatusJaringanPos.online:
        return AppColors.success;
      case StatusJaringanPos.offline:
        return AppColors.danger;
      case StatusJaringanPos.tidakStabil:
        return AppColors.warning;
      case StatusJaringanPos.memeriksa:
        return AppColors.primary;
    }
  }

  IconData _ikonStatusJaringan() {
    switch (_statusJaringan.status) {
      case StatusJaringanPos.online:
        return Icons.wifi;
      case StatusJaringanPos.offline:
        return Icons.wifi_off;
      case StatusJaringanPos.tidakStabil:
        return Icons.wifi;
      case StatusJaringanPos.memeriksa:
        return Icons.wifi;
    }
  }

  Widget _pilStatusJaringan() {
    final warna = _warnaStatusJaringan();
    final durasi = _statusJaringan.durasi;
    final pesanDurasi = durasi == null ? '' : ' (${durasi.inMilliseconds} ms)';
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: 'Status jaringan POS: $_labelStatusJaringan$pesanDurasi',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: _perbaruiStatusJaringan,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.latarLembut(warna),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_ikonStatusJaringan(), size: 14, color: warna),
                const SizedBox(width: 4),
                Text(
                  _labelStatusJaringan,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: warna,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> get _tombolAksiMobile => [
        PopupMenuButton<_AksiKasirMobile>(
          key: const Key('menu-aksi-kasir-mobile'),
          icon: const Icon(Icons.more_vert),
          tooltip: 'Aksi kasir lainnya',
          onSelected: (aksi) {
            switch (aksi) {
              case _AksiKasirMobile.transaksiBaru:
                _transaksiBaru();
                return;
              case _AksiKasirMobile.kasKeluar:
                if (_kasTerbuka == true) {
                  _bukaDialogTutupKas(fokusMutasiKas: true);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text(
                          'Buka sesi kasir terlebih dahulu sebelum mencatat Kas Keluar.')));
                }
                return;
              case _AksiKasirMobile.kas:
                if (_kasTerbuka == true) {
                  _bukaDialogTutupKas();
                } else if (_kasTerbuka == false && _sesiKasDiPerangkatLain) {
                  // Sesi masih terikat perangkat lain: arahkan ke pemeriksaan
                  // ulang status (overlay menjelaskan kondisi & tombol ambil alih
                  // bila diizinkan), bukan dialog Buka Kas polos yang menyesatkan.
                  unawaited(_periksaSesiKas());
                } else if (_kasTerbuka == false) {
                  _bukaDialogBukaKas();
                } else if (_kasTerbuka == null) {
                  unawaited(_periksaSesiKas());
                }
                return;
              case _AksiKasirMobile.rekapItem:
                _bukaRekapPenjualanItem();
                return;
              case _AksiKasirMobile.riwayat:
                // Riwayat transaksi: buka tab Riwayat Penjualan pada workspace
                // (kasir butuh jalan cepat mengecek transaksi hari ini --
                // permintaan operasional Kurnia 19-12-2026 "biasanya ini untuk
                // riwayat transaksi").
                bukaMenuEBisnis(context, MenuEBisnis.riwayatPenjualan);
                return;
              case _AksiKasirMobile.sinkron:
                if (!_sinkronBerjalan) _sinkronkanSekarang();
                return;
              case _AksiKasirMobile.muatUlang:
                _muatAwal();
                return;
              case _AksiKasirMobile.akun:
                _bukaAkunSaya();
                return;
              case _AksiKasirMobile.keluar:
                _logout();
                return;
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: _AksiKasirMobile.transaksiBaru,
              enabled: _aksiKasirAktif,
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.add_shopping_cart_outlined),
                title: Text('Transaksi Baru'),
              ),
            ),
            const PopupMenuDivider(),
            if (_kasTerbuka == true)
              const PopupMenuItem(
                value: _AksiKasirMobile.kasKeluar,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.outbox_outlined, color: AppColors.danger),
                  title: Text('Kas Keluar / Kas Masuk'),
                ),
              ),
            PopupMenuItem(
              value: _AksiKasirMobile.kas,
              // Selalu aktif agar kasir dapat memeriksa ulang / menutup kas
              // saat ganti shift, termasuk ketika sesi masih terikat perangkat
              // lain (_sesiKasDiPerangkatLain) -- lihat _AksiKasirMobile.kas.
              enabled: true,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.point_of_sale_outlined),
                title: Text(_kasTerbuka == true
                    ? 'Tutup Kas'
                    : (_kasTerbuka == null
                        ? 'Cek Kas'
                        : (_sesiKasDiPerangkatLain ? 'Cek Kas' : 'Buka Kas'))),
              ),
            ),
            const PopupMenuItem(
              value: _AksiKasirMobile.rekapItem,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.receipt_long_outlined),
                title: Text('Rekap Penjualan Item'),
              ),
            ),
            const PopupMenuItem(
              value: _AksiKasirMobile.riwayat,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.history),
                title: Text('Riwayat Transaksi'),
              ),
            ),
            PopupMenuItem(
              value: _AksiKasirMobile.sinkron,
              enabled: _aksiKasirAktif && !_sinkronBerjalan,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sync),
                title: Text(_jumlahPending > 0
                    ? 'Sync ($_jumlahPending tertunda)'
                    : 'Sync'),
              ),
            ),
            PopupMenuItem(
              value: _AksiKasirMobile.muatUlang,
              enabled: _aksiKasirAktif,
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.refresh),
                title: Text('Muat Ulang'),
              ),
            ),
            PopupMenuItem(
              value: _AksiKasirMobile.akun,
              enabled: _aksiKasirAktif,
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.account_circle_outlined),
                title: Text('Akun Saya'),
              ),
            ),
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: _AksiKasirMobile.keluar,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.logout),
                title: Text('Keluar'),
              ),
            ),
          ],
        ),
      ];

  List<Widget> get _tombolAksi => [
        PopupMenuButton<String>(
          tooltip: 'Pilih kanal penjualan dan harga yang berlaku',
          onSelected: _pilihKanalPenjualan,
          itemBuilder: (_) => _labelKanalPenjualan.entries
              .map((e) =>
                  PopupMenuItem<String>(value: e.key, child: Text(e.value)))
              .toList(),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.outline),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.sell_outlined, size: 18),
              const SizedBox(width: 8),
              Text(_labelKanalPenjualan[_jenisPenjualan] ?? _jenisPenjualan),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down, size: 18),
            ]),
          ),
        ),
        if (defaultTargetPlatform == TargetPlatform.windows) ...[
          _tombolToolbar(
              icon: const Icon(Icons.add_shopping_cart_outlined, size: 18),
              label: 'Transaksi Baru',
              onPressed: _aksiKasirAktif ? _transaksiBaru : null,
              tooltip: 'Mulai transaksi baru'),
          _tombolToolbar(
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: 'Rekap Item',
              onPressed: _bukaRekapPenjualanItem,
              tooltip: 'Rekap Penjualan Item Harian & Cetak Struk (F10)'),
          _tombolToolbar(
              icon: const Icon(Icons.history, size: 18),
              label: 'Riwayat',
              onPressed: () =>
                  bukaMenuEBisnis(context, MenuEBisnis.riwayatPenjualan),
              tooltip: 'Riwayat Transaksi / Riwayat Penjualan'),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: OutlinedButton.icon(
              onPressed: _aksiKasirAktif ? _toggleFokusKeranjang : null,
              icon: Icon(
                  _fokusKeranjang
                      ? Icons.grid_view_outlined
                      : Icons.view_sidebar_outlined,
                  size: 16),
              label: Text(
                  _fokusKeranjang ? 'Tampilan Normal' : 'Fokus Keranjang',
                  style: const TextStyle(fontSize: 12)),
            ),
          ),
          // Lipat/buka panel keranjang (mode ringkas) -- menyimpelkan
          // tampilan Kasir tanpa mengubah alur transaksi.
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Tooltip(
              message: _keranjangDilipat
                  ? 'Tampilkan panel keranjang'
                  : 'Sembunyikan panel keranjang (tampilan ringkas)',
              child: TextButton.icon(
                onPressed:
                    _aksiKasirAktif ? _toggleKeranjangDilipat : null,
                icon: Icon(
                    _keranjangDilipat
                        ? Icons.shopping_cart_outlined
                        : Icons.keyboard_double_arrow_right,
                    size: 16),
                label: Text(
                    _keranjangDilipat ? 'Buka Keranjang' : 'Ringkas',
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
          ),
          // Tampilkan/sembunyikan pilihan "Jenis / Mode Transaksi" di panel
          // pembayaran (ringkasan tampilan Kasir).
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Tooltip(
              message: _tampilkanModeTransaksiKasir
                  ? 'Sembunyikan pilihan Mode Transaksi'
                  : 'Tampilkan pilihan Mode Transaksi',
              child: TextButton.icon(
                onPressed:
                    _aksiKasirAktif ? _toggleTampilModeTransaksi : null,
                icon: Icon(
                    _tampilkanModeTransaksiKasir
                        ? Icons.tune
                        : Icons.tune_outlined,
                    size: 16),
                label: const Text('Mode', style: TextStyle(fontSize: 12)),
              ),
            ),
          ),
          _pilStatusJaringan(),
          if (_kasSaatIni != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Tooltip(
                message: 'Sesi Kasir (ketuk utk lihat rincian & Tutup Kas)',
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _bukaDialogTutupKas,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                        color: AppColors.latarLembut(AppColors.success),
                        borderRadius: BorderRadius.circular(20)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.payments_outlined,
                            size: 14, color: AppColors.success),
                        const SizedBox(width: 4),
                        Text(_formatRupiah.format(_kasSaatIni),
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppColors.success)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // Gap-closure "toko kelihatan berubah saat pindah menu": layar Kasir
          // (toolbar khusus F-key, BUKAN topbar standar AppShell) sebelumnya
          // TIDAK menampilkan nama toko aktif sama sekali -- kasir tak punya
          // cara memverifikasi toko yg sedang aktif di layar ini, sehingga
          // judul sidebar "Al-Bahjah POS"/"eBisnis" (nama BRAND, konstan,
          // BUKAN nama toko) terlihat spt berbeda dr nama toko yg baru
          // tampil di topbar layar lain. Pil ini membuat nama toko SELALU
          // terlihat di sini juga, sama persis dgn `Sesi.instance.tokoNama`
          // yg dipakai topbar AppShell layar lain -- kalau memang tak
          // berubah, kini bisa dibuktikan langsung dari layar Kasir sendiri.
          if (Sesi.instance.tokoNama.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Tooltip(
                message: 'Toko aktif di perangkat ini',
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                      color: AppColors.latarLembut(AppColors.primary),
                      borderRadius: BorderRadius.circular(20)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.storefront,
                          size: 14, color: AppColors.primary),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Text(Sesi.instance.tokoNama,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primary)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (Sesi.instance.modeLaundryTanpaHarga || Sesi.instance.unitLaundry) ...[
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton.icon(
                onPressed: () =>
                    bukaMenuEBisnis(context, MenuEBisnis.dashboardLaundry),
                icon: const Icon(Icons.local_laundry_service_outlined, size: 16),
                label: const Text('Dashboard Laundry',
                    style: TextStyle(fontSize: 12)),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0284C7),
                  foregroundColor: Colors.white,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton.icon(
                onPressed: _aksiKasirAktif
                    ? () => LaundryPengambilanDialog.tampilkan(context)
                    : null,
                icon: const Icon(Icons.assignment_turned_in_outlined, size: 16),
                label: const Text('Ambil Laundry',
                    style: TextStyle(fontSize: 12)),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
          if (Sesi.instance.multiToko)
            _tombolToolbar(
                icon: const Icon(Icons.storefront_outlined, size: 18),
                label: 'Toko',
                onPressed: _aksiKasirAktif ? _gantiToko : null,
                tooltip: 'Ganti Toko'),
          _tombolToolbar(
              icon: const Icon(Icons.desktop_windows_outlined, size: 18),
              label: 'Layar',
              onPressed: _aksiKasirAktif ? _bukaLayarPelanggan : null,
              tooltip: 'Layar Pelanggan (F9)'),
          _tombolToolbar(
              icon: const Icon(Icons.cloud_download_outlined, size: 18),
              label: 'Update',
              onPressed: _aksiKasirAktif ? _cekUpdateManual : null,
              tooltip: 'Cek Update Sistem'),
          _tombolToolbar(
            icon: _bukaLaciBerjalan
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.point_of_sale, size: 18),
            label: 'Laci',
            onPressed: !_aksiKasirAktif || _bukaLaciBerjalan ? null : _bukaLaci,
            tooltip: 'Buka Laci (F6)',
          ),
        ],
        if (_kasTerbuka == true)
          _tombolToolbar(
            icon: const Icon(Icons.outbox_outlined,
                size: 18, color: AppColors.danger),
            label: 'Kas Keluar',
            onPressed: () => _bukaDialogTutupKas(fokusMutasiKas: true),
            tooltip: 'Catat Kas Keluar / Kas Masuk Shift & Bukti Struk',
          ),
        _tombolToolbar(
          icon: _cekKasSesiBerjalan != null
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.point_of_sale_outlined, size: 18),
          label: _cekKasSesiBerjalan != null
              ? 'Memeriksa...'
              : _kasTerbuka == true
                  ? 'Kas'
                  : (_kasTerbuka == null ? 'Cek Kas' : 'Buka Kas'),
          onPressed: _cekKasSesiBerjalan != null
              ? null
              : _kasTerbuka == null
                  ? () {
                      // Status belum terbaca (pemuatan awal/server lambat):
                      // tombol HARUS bisa ditekan ulang, bukan mati.
                      unawaited(_periksaSesiKas().catchError((Object e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Gagal memeriksa status kas: $e'),
                          ),
                        );
                      }));
                      setStateIfMounted(() {});
                    }
                  : _kasTerbuka == true
                      ? _bukaDialogTutupKas
                      : _bolehMembukaKas
                          ? _bukaDialogBukaKas
                          // Sesi kas masih tertutup tetapi tidak dapat dibuka
                          // di perangkat ini (mis. masih terbuka di perangkat
                          // lain). Alih-alih membiarkan tombol mati total, tombol
                          // tetap aktif untuk memeriksa ulang status -- kasir
                          // selalu punya jalan ke depan saat berganti shift.
                          : () {
                              unawaited(_periksaSesiKas().catchError((Object e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Gagal memeriksa status kas: $e'),
                                  ),
                                );
                              }));
                              setStateIfMounted(() {});
                            },
          tooltip: _kasTerbuka == true
              ? 'Sesi Kasir / Tutup Kas'
              : _kasTerbuka == null
                  ? 'Periksa status sesi kas (tekan untuk mencoba lagi)'
                  : _sesiKasDiPerangkatLain
                      ? 'Kas aktif di perangkat lain -- lihat pesan di layar'
                      : 'Buka sesi kasir',
        ),
        _tombolToolbar(
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            label: 'Riwayat Kas',
            onPressed: () {
              LaporanTransaksiScreen.tabTujuanNotifier.value = 1;
              bukaMenuEBisnis(context, MenuEBisnis.laporanTransaksi);
            },
            tooltip: 'Riwayat & Cetak Ulang Laporan Tutup Kas'),
        _tombolToolbar(
          icon: Badge(
            label: Text('$_jumlahPending'),
            isLabelVisible: _jumlahPending > 0,
            child: _sinkronBerjalan
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync, size: 18),
          ),
          label: 'Sync',
          onPressed:
              !_aksiKasirAktif || _sinkronBerjalan ? null : _sinkronkanSekarang,
          tooltip: 'Sinkronkan transaksi tertunda (F8)',
        ),
        _tombolToolbar(
            icon: const Icon(Icons.refresh, size: 18),
            label: 'Muat Ulang',
            onPressed: _aksiKasirAktif ? _muatAwal : null,
            tooltip: 'Muat ulang katalog'),
        _tombolToolbar(
            icon: const Icon(Icons.account_circle_outlined, size: 18),
            label: 'Akun Saya',
            onPressed: _aksiKasirAktif ? _bukaAkunSaya : null,
            tooltip: 'Akun Saya'),
        _tombolToolbar(
            icon: const Icon(Icons.logout, size: 18),
            label: 'Keluar',
            onPressed: _logout,
            tooltip: 'Keluar'),
      ];

  /// Pintasan keyboard F1-F9 -- padanan pos-renderer.js `PETA_TOMBOL_KASIR`
  /// (F2-F5 Bayar/Tahan/Metode/Member milik KeranjangScreen, bukan layar ini,
  /// krn Kasir & Keranjang adalah 2 layar terpisah di Flutter/Android --
  /// hanya relevan di Windows lewat `PanelKeranjang` yang tertanam).
  /// Desktop-only (fisik keyboard) -- diam di Android via gerbang platform.
  bool _sedangInputTeksAktif() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final context = focus.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _tanganiTombolKasir(FocusNode node, KeyEvent event) {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Pastikan pintasan global dan auto-fokus barcode Kasir tidak pernah
    // membajak tombol ketika pengguna sedang bekerja di tab workspace lain
    // (mis. Pelanggan, Produk, Kulakan) atau di dalam dialog modal.
    if (!_apakahTabKasirSedangAktif()) return KeyEventResult.ignored;

    // Shortcut global ini berada di atas seluruh layar, termasuk overlay
    // "Buka Kas". Saat kas belum aktif, versi lama langsung mengembalikan
    // `handled` sehingga setiap tombol yang sudah diterima TextField Modal
    // Awal tetap ditelan ketika event menggelembung ke Focus induk. Akibatnya
    // kolom terlihat fokus tetapi angka (mis. 300000) tidak pernah masuk.
    // Input yang sedang fokus harus selalu menjadi pemilik event keyboard;
    // gerbang sesi kas hanya memblokir shortcut/aksi di belakang overlay.
    final fokusAktif = FocusManager.instance.primaryFocus;
    final konteksFokus = fokusAktif?.context;
    if (konteksFokusAdalahInputTeks(konteksFokus)) {
      return KeyEventResult.ignored;
    }
    if (_sedangInputTeksAktif()) return KeyEventResult.ignored;
    if (!_aksiKasirAktif) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.f1) {
      _bukaBantuan();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f6) {
      if (!_bukaLaciBerjalan) _bukaLaci();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f8) {
      if (!_sinkronBerjalan) _sinkronkanSekarang();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f9) {
      _bukaLayarPelanggan();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f10) {
      _bukaRekapPenjualanItem();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f7) {
      _toggleFokusKeranjang();
      return KeyEventResult.handled;
    }
    // Ctrl+angka -- padanan persis `elCariProduk.addEventListener('keydown', ...)`
    // pos-renderer.js: pilih baris ke-N dropdown hasil pencarian tanpa mouse.
    // Sengaja CTRL+angka (bukan angka polos) supaya mengetik kode produk
    // numerik di kotak cari tidak pernah tersandung jadi pintasan ini.
    if (_fokusKeranjang &&
        _kataKunci.isNotEmpty &&
        HardwareKeyboard.instance.isControlPressed) {
      final indeks = _indeksDariTombolAngka(event.logicalKey);
      if (indeks != null) {
        final hasil = _hasilPencarianDropdown;
        if (indeks < hasil.length) {
          _pilihHasilPencarian(hasil[indeks]);
        }
        return KeyEventResult.handled;
      }
    }
    // Auto-fokus kotak cari saat scanner barcode (mengirim keystroke HID
    // secepat mengetik) atau kasir langsung mengetik TANPA meng-klik kotak
    // cari dulu -- padanan listener global Electron yang mengarahkan fokus
    // ke #cariProduk kecuali activeElement SUDAH sebuah input lain (di sini:
    // kecuali ada widget lebih spesifik yg sudah pegang fokus, mis. field
    // "Uang Diterima" di panel Keranjang -- gerbang `primaryFocus == node`
    // memastikan HANYA menyambar kalau tak ada apa pun yg lebih spesifik
    // sedang fokus, supaya tidak merebut fokus dari pengetikan lain).
    if (FocusManager.instance.primaryFocus == node &&
        !_fokusKataKunci.hasFocus &&
        event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter &&
        event.logicalKey != LogicalKeyboardKey.tab &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isMetaPressed) {
      final karakter = event.character;
      if (karakter != null && karakter.isNotEmpty) {
        _fokusKataKunci.requestFocus();
        final teksBaru = _kataKunciController.text + karakter;
        _kataKunciController.value = TextEditingValue(
            text: teksBaru,
            selection: TextSelection.collapsed(offset: teksBaru.length));
        setStateIfMounted(() => _kataKunci = teksBaru);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// Angka 1-9 -> indeks 0-8, angka 0 -> indeks 9 (baris ke-10) -- sama persis
  /// urutan label nomor yang dirender `_BarisHasilPencarian`.
  int? _indeksDariTombolAngka(LogicalKeyboardKey kunci) {
    final peta = {
      LogicalKeyboardKey.digit1: 0,
      LogicalKeyboardKey.digit2: 1,
      LogicalKeyboardKey.digit3: 2,
      LogicalKeyboardKey.digit4: 3,
      LogicalKeyboardKey.digit5: 4,
      LogicalKeyboardKey.digit6: 5,
      LogicalKeyboardKey.digit7: 6,
      LogicalKeyboardKey.digit8: 7,
      LogicalKeyboardKey.digit9: 8,
      LogicalKeyboardKey.digit0: 9,
      LogicalKeyboardKey.numpad1: 0,
      LogicalKeyboardKey.numpad2: 1,
      LogicalKeyboardKey.numpad3: 2,
      LogicalKeyboardKey.numpad4: 3,
      LogicalKeyboardKey.numpad5: 4,
      LogicalKeyboardKey.numpad6: 5,
      LogicalKeyboardKey.numpad7: 6,
      LogicalKeyboardKey.numpad8: 7,
      LogicalKeyboardKey.numpad9: 8,
      LogicalKeyboardKey.numpad0: 9,
    };
    return peta[kunci];
  }

  @override
  Widget build(BuildContext context) => PengamanKeranjang(
        adaBarang: () => _keranjang.isNotEmpty,
        onKembaliKeKeranjang: () => aktifkanTabKasirEBisnis(context),
        child: PopScope(
          canPop: _keranjang.isEmpty,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop && _keranjang.isNotEmpty) {
              PengamanKeranjang.tampilkanPeringatan(
                context,
                onKembaliKeKeranjang: () => aktifkanTabKasirEBisnis(context),
              );
            }
          },
          child: _buildKasir(context),
        ),
      );

  Widget _buildKasir(BuildContext context) {
    // PENTING (Isolasi Fokus Multi-Tab Workspace Desktop):
    // `Focus` (pintasan keyboard kasir) dan `Listener` (auto-fokus barcode saat
    // klik area kosong) WAJIB dipasang di DALAM `body` milik `AppShell`, BUKAN
    // membungkus `AppShell` di luar. Jika dipasang di luar `AppShell`, setiap
    // klik mouse di tab lain dalam `IndexedStack` (seperti kolom "Cari anggota
    // / unit" pada tab Pelanggan -> Saldo Voucher) akan ikut memicu
    // `_jadwalkanFokusCariItem()` dan mencuri kursor kembali ke tab Kasir/POS.
    return AppShell(
      menuAktif: MenuEBisnis.kasir,
      judul: 'Kasir / POS',
      tampilkanJudul: false,
      scrollable: false,
      actionsAppBar: _tombolAksiMobile,
      // Setiap aksi harus menjadi anak Wrap tersendiri agar toolbar dapat
      // turun baris pada desktop/laptop sempit. Row membuat seluruh toolbar
      // menjadi satu blok atomik dan memicu overflow horizontal.
      aksiHeader: Wrap(
        alignment: WrapAlignment.end,
        spacing: 4,
        runSpacing: 4,
        children: _tombolAksi,
      ),
      bottomBar: defaultTargetPlatform == TargetPlatform.windows ||
              _keranjang.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: ElevatedButton(
                  onPressed: _bukaKeranjang,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Keranjang ($_jumlahItemKeranjang)',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                            Sesi.instance.modeLaundryTanpaHarga &&
                                    _totalKeranjang <= 0.01
                                ? '$_jumlahItemKeranjang potong'
                                : _formatRupiah.format(_totalKeranjang),
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                  ),
                ),
              ),
            ),
      body: Focus(
        autofocus: true,
        onKeyEvent: _tanganiTombolKasir,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerUp: (_) => _jadwalkanFokusCariItem(),
          child: Stack(
            children: [
              _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _pesanError != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.error_outline,
                                    size: 48, color: Colors.red),
                                const SizedBox(height: 12),
                                Text(_pesanError!, textAlign: TextAlign.center),
                                const SizedBox(height: 16),
                                ElevatedButton(
                                    onPressed: _muatAwal,
                                    child: const Text('Coba Lagi')),
                              ],
                            ),
                          ),
                        )
                      : defaultTargetPlatform == TargetPlatform.windows
                          ? _bodyDesktop()
                          : _kontenKatalog(),
              if (_kasTerbuka == false &&
                  Sesi.instance.wajibSesiKas &&
                  Sesi.instance.bolehMenu('kasir'))
                _OverlayBukaKas(
                    sesiDiPerangkatLain: _sesiKasDiPerangkatLain,
                    bolehAmbilAlih: _bolehAmbilAlihSesiKas,
                    namaPerangkatLain: _namaPerangkatSesiLain,
                    pesan: _pesanSesiKas,
                    onPeriksaUlang: _periksaSesiKas,
                    onAmbilAlih: _ambilAlihSesiKasKePerangkatIni,
                    onTutupPaksa: _tutupPaksaSesiKasLain,
                    onBuka: (modal, catatan) {
                      setStateIfMounted(() => _modalAwalKas = modal);
                      _bukaKas(_modalAwalKas, catatan);
                    }),
            ],
          ),
        ),
      ),
    );
  }

  /// Kartu Keranjang tertanam LANGSUNG di sisi kanan (padanan tampilan
  /// referensi Electron: grid+keranjang satu layar berdampingan, bukan
  /// navigasi terpisah spt Android) -- lihat JavaDoc `_fokusKeranjang` utk
  /// mode F7 yang menyembunyikan grid & melebarkan panel ini sendirian.
  Widget _bodyDesktop() {
    // Panel tetap proporsional terhadap layar. Lebar tetap 420 px sebelumnya
    // terlalu sempit pada monitor Full-HD/2K, sementara nilai terlalu besar
    // akan mengorbankan katalog pada POS 1366 px. Clamp ini memberi ruang
    // nyaman bagi nama, harga, qty, dan checkout tanpa memotong grid produk.
    final lebarLayar = MediaQuery.sizeOf(context).width;
    final lebarPanelKeranjang =
        (lebarLayar * 0.34).clamp(460.0, 640.0).toDouble();
    final panel = PanelKeranjang(
      key: ValueKey('panel-keranjang-$_versiTransaksi'),
      keranjang: _keranjang,
      draftIdSumber: _draftIdSumber,
      draftKodeSumber: _draftKodeSumber,
      memberAwal: _memberAwal,
      waktuTransaksiAwal: _waktuTransaksiAwal,
      semuaCaraBayarUntukMemberAwal: _semuaCaraBayarUntukMemberAwal,
      pencarianBarang: _fokusKeranjang ? _kotakPencarian() : null,
      tampilkanJudul: !_fokusKeranjang,
      aksiHeader: _fokusKeranjang
          ? null
          : OutlinedButton.icon(
              onPressed: _toggleFokusKeranjang,
              icon: const Icon(Icons.fullscreen, size: 14),
              label: const Text('Fokus Keranjang (F7)',
                  style: TextStyle(fontSize: 11)),
              style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero),
            ),
      onSelesai: _setelahTransaksiSelesai,
      jenisPenjualan: _jenisPenjualan,
      tampilkanModeTransaksi: _tampilkanModeTransaksiKasir,
    );
    if (_fokusKeranjang) {
      // Stack (bukan Column polos) -- dropdown hasil pencarian WAJIB jadi
      // child TERAKHIR di sini supaya urutan cat (paint order) Stack
      // menaruhnya DI ATAS panel Keranjang. Mode Fokus Keranjang sengaja
      // mengisi penuh lebar body supaya kolom item dan checkout tidak
      // menyisakan ruang kosong di kiri/kanan pada layar lebar.
      return SizedBox.expand(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: panel),
            if (_kataKunci.isNotEmpty)
              Positioned(
                  top: 72,
                  left: 16,
                  right: 388,
                  child: _dropdownHasilPencarian()),
          ],
        ),
      );
    }
    if (_keranjangDilipat) {
      // Mode RINGKAS: katalog memakai seluruh lebar, keranjang menjadi satu
      // tombol kecil melayang di kanan bawah (jumlah item + total). Ketuk
      // untuk membuka panel keranjang penuh.
      return Stack(
        children: [
          Positioned.fill(child: _kontenKatalog()),
          Positioned(
            right: 16,
            bottom: 16,
            child: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(28),
              color: AppColors.primary,
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: _toggleKeranjangDilipat,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.shopping_cart_outlined,
                          color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      Text('Keranjang ($_jumlahItemKeranjang)',
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 12)),
                      if (_keranjang.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(_formatRupiah.format(_totalKeranjang),
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 12)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _kontenKatalog()),
        const VerticalDivider(width: 1),
        SizedBox(width: lebarPanelKeranjang, child: panel),
      ],
    );
  }

  /// Tombol "Sinkronkan Produk" pada dropdown pencarian kosong: tarik ulang
  /// katalog server ke cache lokal (jalur sama dgn menu Sinkronisasi) lalu
  /// ulangi pencarian kata yang sedang diketik/discan -- utk kasus produk
  /// baru dibuat admin tetapi cache perangkat kasir belum tahu.
  Future<void> _sinkronkanProdukDariKasir() async {
    if (_sinkronProdukKasirBerjalan) return;
    setStateIfMounted(() => _sinkronProdukKasirBerjalan = true);
    try {
      final pesan =
          await SinkronisasiTabelService.instance.sinkronkan('produk_cache');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(pesan)));
      _cariProdukLazy(_kataKunciController.text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal menyinkron produk: $e')));
      }
    } finally {
      setStateIfMounted(() => _sinkronProdukKasirBerjalan = false);
    }
  }

  /// Tombol "Tambah produk ini": simpan produk LOKAL lebih dahulu, lalu coba
  /// kirim ke server. Produk hanya langsung masuk keranjang bila server sudah
  /// memberi id positif; bila offline/bermasalah, draf tetap aman di menu
  /// Produk dan pengiriman diulang otomatis tanpa memasukkan id sementara ke
  /// payload penjualan.
  Future<void> _tambahProdukCepat(String barcodeAwal) async {
    final barcode = barcodeAwal.trim();
    final namaC = TextEditingController();
    final hargaC = TextEditingController();
    int? kategoriId;
    try {
      final jadi = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Tambah Produk Cepat'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: TextEditingController(text: barcode),
                    readOnly: true,
                    decoration: const InputDecoration(
                        labelText: 'Barcode (hasil scan)', isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: namaC,
                    autofocus: true,
                    decoration: const InputDecoration(
                        labelText: 'Nama produk *', isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: hargaC,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Harga jual *',
                        prefixText: 'Rp ',
                        isDense: true),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int?>(
                    value: kategoriId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Kategori', isDense: true),
                    items: [
                      const DropdownMenuItem<int?>(
                          value: null, child: Text('Tanpa kategori')),
                      ..._kategori.map((k) => DropdownMenuItem<int?>(
                          value: k.id, child: Text(k.nama))),
                    ],
                    onChanged: (v) => setDialogState(() => kategoriId = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Batal')),
              FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Simpan & Masukkan Keranjang')),
            ],
          ),
        ),
      );
      if (jadi != true || !mounted) return;
      final nama = namaC.text.trim();
      final harga = double.tryParse(
              hargaC.text.replaceAll('.', '').replaceAll(',', '.')) ??
          0;
      if (nama.isEmpty || harga <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Nama dan harga jual (> 0) wajib diisi.')));
        return;
      }
      final idLokal = MasterOffline.idSementaraBaru();
      final body = <String, dynamic>{
        'kode': '',
        'nama': nama,
        'barcode': barcode,
        'harga_beli': 0,
        'harga_jual': harga,
        'stok': 0,
        'keterangan': 'Ditambahkan cepat dari Kasir',
        'kategori_id': kategoriId,
        'jenis_produk_id': kategoriId,
        'kebijakan_retur_id': null,
        'izinkan_jual_minus_stok': false,
        'aktif': true,
        'jenis_item': 'JUAL',
        'bahan_baku': const [],
        'ekstra_pilihan': const [],
      };
      var kategoriNama = '';
      for (final kategori in _kategori) {
        if (kategori.id == kategoriId) {
          kategoriNama = kategori.nama;
          break;
        }
      }
      final rowLokal = <String, dynamic>{
        'id': idLokal,
        'kode': '',
        'barcode': barcode,
        'nama': nama,
        'hargaJual': harga,
        'stok': 0,
        'kategoriId': kategoriId,
        'kategoriNama': kategoriNama,
        'aktif': true,
        'jenisItem': 'JUAL',
      };
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'produk_simpan',
        body: body,
        kunci: 'produk:$idLokal',
        cacheKey: 'master:produk_list',
        rowLokal: rowLokal,
        idLokal: idLokal,
        entitas: 'produk',
      );
      final idServer = (hasil['id'] as num?)?.toInt();
      if (!mounted) return;
      if (idServer == null || idServer <= 0 || hasil['offline'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Produk "$nama" sudah aman tersimpan lokal dan '
                'akan dikirim otomatis. Produk belum dimasukkan ke keranjang '
                'sampai server memberikan ID; periksa status Sinkronisasi.')));
        return;
      }
      final jsonProduk = <String, dynamic>{
        ...rowLokal,
        'id': idServer,
        if (Sesi.instance.idTokoTerpilih != null)
          'tokoIdProduk': Sesi.instance.idTokoTerpilih,
      };
      await CoreDb.instance.upsertProdukCache(
        [Produk.baseKeCacheRow(jsonProduk)],
        tokoId: Sesi.instance.idTokoTerpilih,
      );
      if (!mounted) return;
      _pilihHasilPencarian(Produk.fromJson(jsonProduk));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Produk "$nama" tersimpan dan dimasukkan ke '
              'keranjang. Stok awal 0 -- catat stok lewat Produk/Kulakan.')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      namaC.dispose();
      hargaC.dispose();
    }
  }

  Widget _kotakPencarian() {
    return TextField(
      controller: _kataKunciController,
      focusNode: _fokusKataKunci,
      autofocus: true,
      // Windows: matikan keyboard sentuh OTOMATIS utk kotak ini -- kotak ini
      // isinya scan barcode (HID, bukan IME) di layar sentuh POS, tapi
      // Windows tetap memunculkan touch-keyboard tiap kali kotak ini fokus.
      // Kombinasi itu dgn auto-fokus scanner (lihat _tanganiTombolKasir)
      // memicu keyboard sentuh muncul-hilang berulang (dilaporkan pengguna,
      // terlihat di video). `TextInputType.none` memberi tahu Windows utk
      // tak pernah memanggil touch-keyboard di kotak ini -- scan HID tetap
      // masuk normal (lewat key event fisik, bukan lewat IME/touch-keyboard),
      // kasir yg perlu ketik manual tanpa scanner masih bisa pakai keyboard
      // sentuh Windows lewat taskbar secara manual.
      keyboardType: defaultTargetPlatform == TargetPlatform.windows
          ? TextInputType.text
          : null,
      decoration: InputDecoration(
        hintText: 'Cari / scan barcode produk...',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(
          tooltip: 'Scan barcode/QR dengan kamera',
          icon: const Icon(Icons.qr_code_scanner),
          onPressed: _scanProdukKasir,
        ),
        border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(10))),
        isDense: true,
      ),
      onChanged: _cariProdukLazy,
      onSubmitted: _submitPencarian,
    );
  }

  /// Dropdown hasil pencarian mode Fokus Keranjang -- padanan visual
  /// `.search-dropdown` pos-renderer.js: kartu melayang di bawah kotak cari,
  /// tiap baris bernomor 1-9 lalu 0 (Ctrl+angka utk pilih tanpa mouse, lihat
  /// `_tanganiTombolKasir`), sisanya (baris ke-11 dst, maks 30) klik-mouse saja.
  Widget _dropdownHasilPencarian() {
    final hasil = _hasilPencarianDropdown;
    return Material(
      color: AppColors.cardBgOf(context),
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: hasil.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Tidak ada produk cocok.',
                        style: TextStyle(
                            color: AppColors.textSecondaryOf(context))),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      OutlinedButton.icon(
                        onPressed: _sinkronProdukKasirBerjalan
                            ? null
                            : _sinkronkanProdukDariKasir,
                        icon: _sinkronProdukKasirBerjalan
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.sync, size: 16),
                        label: const Text('Sinkronkan Produk'),
                      ),
                      if (_kataKunci.trim().isNotEmpty)
                        FilledButton.icon(
                          onPressed: () => _tambahProdukCepat(_kataKunci),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Tambah produk ini'),
                        ),
                    ]),
                  ],
                ),
              )
            : ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: hasil.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) => _BarisHasilPencarian(
                  nomor: i < 9 ? '${i + 1}' : (i == 9 ? '0' : ''),
                  produk: hasil[i],
                  hargaTampil: _hargaProdukAktif(hasil[i]),
                  bolehDijual: produkBolehDijualMenurutStok(
                    hasil[i],
                    paksaStokMinusToko: Sesi.instance.bolehTransaksiStokHabis,
                  ),
                  onTap: () => _pilihHasilPencarian(hasil[i]),
                ),
              ),
      ),
    );
  }

  Widget _kontenKatalog() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: _kotakPencarian(),
        ),
        SizedBox(
          height: 44,
          child: Row(
            children: [
              if (_kategori.length > 4)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 32),
                  tooltip: 'Geser kategori ke kiri',
                  icon: const Icon(Icons.chevron_left, size: 20),
                  onPressed: () {
                    if (!_scrollKategoriKasirCtrl.hasClients) return;
                    final pos = _scrollKategoriKasirCtrl.position;
                    _scrollKategoriKasirCtrl.animateTo(
                      (pos.pixels - 280).clamp(0.0, pos.maxScrollExtent),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                    );
                  },
                ),
              Expanded(
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent &&
                        _scrollKategoriKasirCtrl.hasClients) {
                      final delta = event.scrollDelta.dx != 0
                          ? event.scrollDelta.dx
                          : event.scrollDelta.dy;
                      final pos = _scrollKategoriKasirCtrl.position;
                      _scrollKategoriKasirCtrl.jumpTo(
                          (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent));
                    }
                  },
                  child: ListView(
                    controller: _scrollKategoriKasirCtrl,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('Semua'),
                          selected: _kategoriTerpilih == null,
                          onSelected: (_) {
                            setStateIfMounted(() => _kategoriTerpilih = null);
                            _jadwalkanEvaluasiHargaCoret();
                          },
                        ),
                      ),
                      ..._kategori.map((k) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(k.nama),
                              selected: _kategoriTerpilih == k.id,
                              onSelected: (_) {
                                setStateIfMounted(
                                    () => _kategoriTerpilih = k.id);
                                _jadwalkanEvaluasiHargaCoret();
                              },
                            ),
                          )),
                    ],
                  ),
                ),
              ),
              if (_kategori.length > 4)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 32),
                  tooltip: 'Geser kategori ke kanan',
                  icon: const Icon(Icons.chevron_right, size: 20),
                  onPressed: () {
                    if (!_scrollKategoriKasirCtrl.hasClients) return;
                    final pos = _scrollKategoriKasirCtrl.position;
                    _scrollKategoriKasirCtrl.animateTo(
                      (pos.pixels + 280).clamp(0.0, pos.maxScrollExtent),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                    );
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final produkTampil = _produkTersaring;
              if (produkTampil.isEmpty) {
                final katalogKosong = _semuaProduk.isEmpty;
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          katalogKosong
                              ? Icons.inventory_2_outlined
                              : Icons.search_off,
                          size: 48,
                          color: AppColors.textSecondaryOf(context),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          katalogKosong
                              ? 'Katalog produk untuk akun dan toko ini belum tersedia.'
                              : 'Produk tidak ditemukan.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          katalogKosong
                              ? 'Pastikan akun ${Sesi.instance.userId.isEmpty ? 'kasir' : Sesi.instance.userId} sudah diberi akses ke toko POS, lalu tekan Muat Ulang.'
                              : 'Periksa nama, kode, atau barcode; atau pilih kategori Semua.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: AppColors.textSecondaryOf(context)),
                        ),
                      ],
                    ),
                  ),
                );
              }
              // Kolom RESPONSIF thd lebar layar -- SEBELUMNYA crossAxisCount
              // tetap 2 apa pun lebar jendela, jadi di Desktop lebar kartu
              // jadi ratusan piksel dan (krn childAspectRatio tetap)
              // tingginya ikut meregang sampai nama+harga terdorong keluar
              // area yang terlihat (tampak seperti kartu kosong).
              final kolom = (constraints.maxWidth / 190).floor().clamp(2, 6);
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: kolom,
                  childAspectRatio: 0.74,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                ),
                itemCount: produkTampil.length,
                itemBuilder: (context, i) => _KartuProduk(
                  key: ValueKey<int>(produkTampil[i].id),
                  produk: produkTampil[i],
                  namaKategori: _namaKategoriUntukKartu(produkTampil[i]),
                  hargaEfektifKanal: _hargaKanal[produkTampil[i].id],
                  labelKanalAktif: _jenisPenjualan == 'TOKO'
                      ? null
                      : (_labelKanalPenjualan[_jenisPenjualan] ??
                          _jenisPenjualan),
                  bolehDijual: produkBolehDijualMenurutStok(
                    produkTampil[i],
                    paksaStokMinusToko: Sesi.instance.bolehTransaksiStokHabis,
                  ),
                  onTap: () => _tambahDenganPack(produkTampil[i]),
                  // Tekan-lama membuka pemilih kemasan -- hanya bila produk
                  // punya preset; selain itu null supaya gestur tidak
                  // menelan long-press default (tidak ada).
                  onPilihKemasan:
                      produkTampil[i].kemasan.any((k) => k['aktif'] != false)
                          ? () => _pilihKemasan(produkTampil[i])
                          : null,
                  diskon: _diskonKatalog[produkTampil[i].id],
                  cashback: _cashbackKatalog[produkTampil[i].id],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Gerbang wajib "Buka Kas" -- kasir tidak bisa menyentuh apa pun di balik
/// overlay ini sampai mengisi modal awal & menekan "Buka Kas" (padanan gerbang
/// full-screen di pos-renderer.js: menjual tanpa sesi kas terbuka berarti
/// rekonsiliasi tutup-kas nanti tidak akan pernah cocok).
class _DialogBukaKas extends StatefulWidget {
  const _DialogBukaKas();

  @override
  State<_DialogBukaKas> createState() => _DialogBukaKasState();
}

class _DialogBukaKasState extends State<_DialogBukaKas> {
  final _controller = TextEditingController(text: '0');
  final _catatanController = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  void _konfirmasi() {
    final modal =
        double.tryParse(_controller.text.replaceAll(RegExp('[^0-9.]'), '')) ??
            0;
    Navigator.of(context).pop({
      'modalAwal': modal,
      'keterangan': _catatanController.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Buka Kasir'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Pola sama dgn status hijau "Kas terbuka sejak..." di _DialogTutupKas
            // (padanan `.sesikas-status.buka`/`.tutup` versi Electron) -- sebelumnya
            // dialog ini TIDAK punya status berwarna, cuma hint abu-abu netral.
            const Text('Kas sedang tertutup',
                style: TextStyle(
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                    fontSize: 13)),
            const SizedBox(height: 4),
            Text(
              'Isi modal awal untuk memulai sesi kasir.',
              style: TextStyle(color: AppColors.textSecondaryOf(context)),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                  labelText: 'Modal Awal (Rp)', border: OutlineInputBorder()),
              autofocus: true,
              textInputAction: TextInputAction.done,
              onTap: () {
                if (_controller.text == '0') {
                  _controller.selection = TextSelection(
                      baseOffset: 0, extentOffset: _controller.text.length);
                }
              },
              onSubmitted: (_) => _konfirmasi(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _catatanController,
              decoration: const InputDecoration(
                  labelText: 'Catatan Pembukaan (opsional)',
                  border: OutlineInputBorder()),
              maxLines: 2,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal')),
        ElevatedButton(onPressed: _konfirmasi, child: const Text('Buka Kas')),
      ],
    );
  }
}

class _OverlayBukaKas extends StatefulWidget {
  final void Function(double modalAwal, String catatan) onBuka;
  final bool sesiDiPerangkatLain;
  final bool bolehAmbilAlih;
  final String namaPerangkatLain;
  final String pesan;
  final Future<void> Function() onPeriksaUlang;
  final Future<void> Function()? onAmbilAlih;
  final Future<void> Function()? onTutupPaksa;
  const _OverlayBukaKas(
      {required this.onBuka,
      required this.sesiDiPerangkatLain,
      this.bolehAmbilAlih = false,
      required this.namaPerangkatLain,
      required this.pesan,
      required this.onPeriksaUlang,
      this.onAmbilAlih,
      this.onTutupPaksa});

  @override
  State<_OverlayBukaKas> createState() => _OverlayBukaKasState();
}

class _OverlayBukaKasState extends State<_OverlayBukaKas> {
  final _controller = TextEditingController(text: '0');
  final _catatanController = TextEditingController();
  bool _sedangMemproses = false;

  @override
  void dispose() {
    _controller.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.75),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Card(
              margin: const EdgeInsets.all(16),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.point_of_sale,
                        size: 32, color: AppColors.primary),
                    const SizedBox(height: 8),
                    Text(
                        widget.sesiDiPerangkatLain
                            ? 'Kas Aktif di Perangkat Lain'
                            : 'Buka Kas Terlebih Dahulu',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    // Padanan `.sesikas-status.tutup` versi Electron -- status
                    // berwarna merah SEBELUM deskripsi netral, konsisten dgn
                    // _DialogBukaKas/_DialogTutupKas.
                    Text(
                        widget.sesiDiPerangkatLain
                            ? 'Transaksi pada perangkat ini dikunci'
                            : 'Kas sedang tertutup',
                        style: TextStyle(
                            color: AppColors.danger,
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5)),
                    const SizedBox(height: 4),
                    Text(
                      widget.sesiDiPerangkatLain
                          ? (widget.pesan.isNotEmpty
                              ? widget.pesan
                              : 'Akun ini masih memiliki sesi kas aktif di ${widget.namaPerangkatLain.isEmpty ? 'perangkat lain' : widget.namaPerangkatLain}. Tutup kas di perangkat tersebut, lalu periksa ulang. Pembukaan kas dan transaksi baru tidak diizinkan di perangkat ini.')
                          : 'Kasir wajib membuka sesi kas sebelum bisa mulai menjual.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondaryOf(context)),
                    ),
                    if (widget.sesiDiPerangkatLain && !widget.bolehAmbilAlih)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Jika perangkat tersebut dipakai kasir lain, hubungi '
                          'supervisor/pegawai shift untuk menutup sesi, lalu tekan '
                          '"Periksa Ulang Status Kas".',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondaryOf(context),
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                    if (!widget.sesiDiPerangkatLain)
                      TextField(
                        controller: _controller,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        autofocus: true,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                            labelText: 'Modal Awal (Rp)',
                            isDense: true,
                            border: OutlineInputBorder()),
                        onTap: () {
                          if (_controller.text == '0') {
                            _controller.selection = TextSelection(
                                baseOffset: 0,
                                extentOffset: _controller.text.length);
                          }
                        },
                        onSubmitted: (_) {
                          final modal = double.tryParse(_controller.text) ?? 0;
                          widget.onBuka(modal, _catatanController.text.trim());
                        },
                      ),
                    if (!widget.sesiDiPerangkatLain) const SizedBox(height: 10),
                    if (!widget.sesiDiPerangkatLain)
                      TextField(
                        controller: _catatanController,
                        decoration: const InputDecoration(
                            labelText: 'Catatan Pembukaan (opsional)',
                            isDense: true,
                            border: OutlineInputBorder()),
                        maxLines: 2,
                      ),
                    const SizedBox(height: 14),
                    if (widget.sesiDiPerangkatLain) ...[
                      if (widget.bolehAmbilAlih &&
                          widget.onAmbilAlih != null) ...[
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: _sedangMemproses
                                ? null
                                : () async {
                                    setState(() => _sedangMemproses = true);
                                    try {
                                      await widget.onAmbilAlih!();
                                    } finally {
                                      if (mounted) {
                                        setState(() => _sedangMemproses = false);
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.restore_rounded, size: 18),
                            label: const Text(
                                'Lanjutkan Sesi Kas di Perangkat Ini'),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed:
                              _sedangMemproses ? null : widget.onPeriksaUlang,
                          child: const Text('Periksa Ulang Status Kas'),
                        ),
                      ),
                      if (widget.onTutupPaksa != null) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _sedangMemproses
                                ? null
                                : () async {
                                    setState(() => _sedangMemproses = true);
                                    try {
                                      await widget.onTutupPaksa!();
                                    } finally {
                                      if (mounted) {
                                        setState(
                                            () => _sedangMemproses = false);
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.lock_open_outlined,
                                size: 16),
                            label: const Text(
                                'Tutup Paksa Sesi (Supervisor)'),
                          ),
                        ),
                      ],
                    ] else
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _sedangMemproses
                              ? null
                              : () {
                                  final modal = double.tryParse(
                                          _controller.text.replaceAll(
                                              RegExp('[^0-9.]'), '')) ??
                                      0;
                                  widget.onBuka(
                                      modal, _catatanController.text.trim());
                                },
                          child: const Text('Buka Kas'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Palet warna "foto placeholder" berputar per produk (deterministik dari
/// nama, BUKAN acak tiap rebuild) -- sekadar variasi visual pengganti foto
/// asli (`gambarUrl` API ini selalu null di data uji), padanan kesan kartu
/// bergambar pada referensi tanpa berpura-pura ada foto sungguhan.
const _paletKartuProduk = [
  Color(0xFF2563EB),
  Color(0xFF0D9488),
  Color(0xFFC0563D),
  Color(0xFF7C3AED),
  Color(0xFFEA580C),
  Color(0xFF0284C7)
];

/// Satu baris dropdown hasil pencarian (mode Fokus Keranjang) -- padanan
/// `.baris-hasil` pos-renderer.js: badge nomor (Ctrl+angka), avatar inisial
/// senada `_KartuProduk`, nama+kode (+" · Habis" kalau stok 0), harga di kanan.
class _BarisHasilPencarian extends StatelessWidget {
  final String nomor;
  final Produk produk;
  final double? hargaTampil;
  final bool bolehDijual;
  final VoidCallback onTap;
  const _BarisHasilPencarian(
      {required this.nomor,
      required this.produk,
      this.hargaTampil,
      required this.bolehDijual,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final habis = produk.stok <= 0;
    final warnaAvatar = _paletKartuProduk[produk.nama.isEmpty
        ? 0
        : produk.nama.codeUnitAt(0) % _paletKartuProduk.length];
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              child: nomor.isEmpty
                  ? null
                  : Text(nomor,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondaryOf(context))),
            ),
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 14,
              backgroundColor: AppColors.latarLembut(warnaAvatar),
              child: Text(
                  produk.nama.isNotEmpty ? produk.nama[0].toUpperCase() : '?',
                  style: TextStyle(
                      color: warnaAvatar,
                      fontWeight: FontWeight.w800,
                      fontSize: 12)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(produk.nama,
                      softWrap: true,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          height: 1.2,
                          color: AppColors.textPrimaryOf(context))),
                  Text(() {
                    final bc = produk.barcode.trim();
                    final kd = produk.kode.trim();
                    final labelKode = bc.isNotEmpty
                        ? (kd.isNotEmpty && kd != bc ? '$bc · SKU $kd' : bc)
                        : kd;
                    final labelStok = habis
                        ? (bolehDijual
                            ? 'Stok ${produk.stok} (Minus OK)'
                            : 'Stok ${produk.stok} (Habis)')
                        : 'Stok ${produk.stok}';
                    return [
                      if (labelKode.isNotEmpty) labelKode,
                      labelStok,
                    ].join(' · ');
                  }(),
                      style: TextStyle(
                          fontSize: 11,
                          color: habis && !bolehDijual
                              ? AppColors.danger
                              : AppColors.textSecondaryOf(context))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(_formatRupiah.format(hargaTampil ?? produk.hargaJual),
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: AppColors.primary)),
          ],
        ),
      ),
    );
  }
}

class _KartuProduk extends StatefulWidget {
  final Produk produk;
  final bool bolehDijual;
  final VoidCallback onTap;

  /// "Harga Coret" (gap-closure Fase 2 Stretch) -- nominal diskon dari preview
  /// katalog PUBLIK ([_KasirScreenState._evaluasiHargaCoret]), `null`/`0` utk
  /// mayoritas produk tanpa promo publik aktif (rendering harga tunggal lama,
  /// TIDAK berubah). Hanya diisi pemanggil utk `diskon > 0` (lihat filter di
  /// [_KasirScreenState._evaluasiHargaCoret]) -- kartu ini sendiri tetap jaga
  /// gerbang `> 0` supaya aman dipanggil apa adanya.
  final double? diskon;
  final double? cashback;
  final double? hargaEfektifKanal;
  final String? labelKanalAktif;
  final String? namaKategori;

  /// Tekan-lama = pemilih kemasan (Fase A); null bila produk tanpa preset.
  final VoidCallback? onPilihKemasan;
  const _KartuProduk(
      {super.key,
      required this.produk,
      required this.bolehDijual,
      required this.onTap,
      this.diskon,
      this.cashback,
      this.hargaEfektifKanal,
      this.labelKanalAktif,
      this.namaKategori,
      this.onPilihKemasan});

  @override
  State<_KartuProduk> createState() => _KartuProdukState();
}

/// Gap-closure "Foto Produk": kartu ini SEKARANG stateful semata-mata utk
/// carousel foto -- kalau [Produk.fotoUrls] > 1, `Timer.periodic` 3 detik
/// menggeser indeks foto yang ditampilkan (permintaan user eksplisit: "tiap
/// 3 detik, ganti-ganti otomatis"). Tepat 1 foto -> statis, timer TIDAK
/// dipasang sama sekali (juga permintaan eksplisit: "kalau hanya 1, tidak
/// perlu ganti-ganti"). 0 foto -> fallback avatar inisial (perilaku lama,
/// tidak berubah).
class _KartuProdukState extends State<_KartuProduk> {
  int _indeksFoto = 0;
  Timer? _timer;
  List<_SumberFotoKartu> _sumberFoto = const [];

  @override
  void initState() {
    super.initState();
    _susunSumberFoto();
  }

  @override
  void didUpdateWidget(covariant _KartuProduk old) {
    super.didUpdateWidget(old);
    // Grid Kasir bisa memuat ulang produk (sinkron katalog) sementara kartu
    // yang sama tetap hidup di posisi GridView yg sama -- reset indeks+timer
    // kalau daftar foto produk ini berubah, supaya tak nunjuk indeks basi.
    if (old.produk.id != widget.produk.id ||
        !listEquals(old.produk.fotoUrls, widget.produk.fotoUrls)) {
      _susunSumberFoto();
    }
  }

  /// Gabungkan URL server dengan salinan foto local-first. Kartu yang sedang
  /// terlihat saja yang membaca outbox SQLite; 50 ribu produk tidak pernah
  /// dimuat sekaligus. Foto lokal menimpa URL server yang ber-ID sama agar
  /// tetap tampil ketika servlet media belum ter-deploy, sedangkan unggahan
  /// pending ditambahkan ke slideshow tanpa menunggu server pulih.
  Future<void> _susunSumberFoto() async {
    final produkId = widget.produk.id;
    final List<String> daftarUrl = [
      ...widget.produk.fotoUrls.where((e) => e.trim().isNotEmpty),
      if (widget.produk.fotoUrls.isEmpty &&
          widget.produk.gambarUrl != null &&
          widget.produk.gambarUrl!.trim().isNotEmpty)
        widget.produk.gambarUrl!.trim(),
    ];
    final server = daftarUrl.map((url) {
      if (url.startsWith('assets/')) {
        return _SumberFotoKartu(
          asset: url,
          kunci: 'asset:$url',
        );
      }
      return _SumberFotoKartu(
        url: normalisasiUrlMedia(url),
        idServer: _idFotoDariUrl(url),
        kunci: 'server:$url',
      );
    }).toList();
    var gabungan = server;
    try {
      final lokal = await muatGambarLokalTertunda(
        aksi: 'produk_foto_upload',
        awalanKunci: 'produk_foto:$produkId:',
        termasukTersinkron: true,
      );
      if (!mounted || widget.produk.id != produkId) return;
      final terpakai = <int>{};
      final lokalPerId = <int, GambarLokalTertunda>{
        for (final foto in lokal)
          if (foto.idServer != null) foto.idServer!: foto,
      };
      for (var i = 0; i < server.length; i++) {
        final foto = server[i];
        final lokalSama =
            foto.idServer == null ? null : lokalPerId[foto.idServer!];
        if (lokalSama == null) continue;
        server[i] = _SumberFotoKartu(
          bytes: lokalSama.bytes,
          idServer: foto.idServer,
          kunci: 'lokal:${lokalSama.idAntrean}',
        );
        terpakai.add(lokalSama.idAntrean);
      }

      // Migrasi 1.34.07: hasil upload lama belum menyimpan id foto server.
      // Pasangkan dari belakang (urutan upload), sama dengan form Produk.
      final lama = lokal
          .where((e) =>
              e.status == 'SYNCED' &&
              e.idServer == null &&
              !terpakai.contains(e.idAntrean))
          .toList();
      var indeksServer = server.length - 1;
      for (var i = lama.length - 1; i >= 0 && indeksServer >= 0; i--) {
        while (indeksServer >= 0 && server[indeksServer].bytes != null) {
          indeksServer--;
        }
        if (indeksServer < 0) break;
        final foto = lama[i];
        server[indeksServer] = _SumberFotoKartu(
          bytes: foto.bytes,
          idServer: server[indeksServer].idServer,
          kunci: 'lokal:${foto.idAntrean}',
        );
        terpakai.add(foto.idAntrean);
        indeksServer--;
      }
      gabungan = <_SumberFotoKartu>[
        ...server,
        ...lokal
            .where((e) => !terpakai.contains(e.idAntrean))
            .map((e) => _SumberFotoKartu(
                  bytes: e.bytes,
                  idServer: e.idServer,
                  kunci: 'lokal:${e.idAntrean}',
                )),
      ];
    } catch (_) {
      // Kegagalan membaca preview lokal tidak boleh memblokir Kasir.
    }
    if (!mounted || widget.produk.id != produkId) return;
    setState(() {
      _sumberFoto = gabungan;
      _indeksFoto = 0;
    });
    _aturTimer();
  }

  static int? _idFotoDariUrl(String url) {
    try {
      return int.tryParse(Uri.parse(url).queryParameters['fotoId'] ?? '');
    } catch (_) {
      return null;
    }
  }

  void _aturTimer() {
    _timer?.cancel();
    _timer = null;
    if (_sumberFoto.length > 1) {
      _timer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (!mounted) return;
        setState(() => _indeksFoto = (_indeksFoto + 1) % _sumberFoto.length);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final produk = widget.produk;
    final onTap = widget.onTap;
    final diskon = widget.diskon;
    final cashback = widget.cashback;
    final habis = produk.stok <= 0;
    final diblokirStok = habis && !widget.bolehDijual;
    final stokRendah = !habis && produk.stok <= 5;
    final warnaAvatar = _paletKartuProduk[produk.nama.isEmpty
        ? 0
        : produk.nama.codeUnitAt(0) % _paletKartuProduk.length];
    final hargaBasis = widget.hargaEfektifKanal ?? produk.hargaJual;
    final adaPromo = (diskon ?? 0) > 0;
    final hargaPromo = adaPromo ? hargaBasis - diskon! : hargaBasis;
    final adaFoto = _sumberFoto.isNotEmpty;
    final sumberFoto =
        adaFoto ? _sumberFoto[_indeksFoto % _sumberFoto.length] : null;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.cardBgOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderOf(context)),
        boxShadow: AppColors.gelap(context)
            ? const []
            : [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 6,
                    offset: const Offset(0, 2))
              ],
      ),
      child: Opacity(
        opacity: diblokirStok ? 0.55 : 1,
        child: InkWell(
          onTap: diblokirStok ? null : onTap,
          onLongPress: diblokirStok ? null : widget.onPilihKemasan,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(12)),
                      child: adaFoto
                          ? AnimatedSwitcher(
                              duration: const Duration(milliseconds: 400),
                              child: sumberFoto!.bytes != null
                                  ? Image.memory(
                                      sumberFoto.bytes!,
                                      key: ValueKey(sumberFoto.kunci),
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => Container(
                                        color:
                                            AppColors.latarLembut(warnaAvatar),
                                        child: Center(
                                          child: Text(
                                            produk.nama.isNotEmpty
                                                ? produk.nama[0].toUpperCase()
                                                : '?',
                                            style: TextStyle(
                                                color: warnaAvatar,
                                                fontSize: 26,
                                                fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                      ),
                                    )
                                  : sumberFoto.asset != null
                                      ? Image.asset(
                                          sumberFoto.asset!,
                                          key: ValueKey(sumberFoto.kunci),
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              Container(
                                            color: AppColors.latarLembut(
                                                warnaAvatar),
                                            child: Center(
                                              child: Text(
                                                produk.nama.isNotEmpty
                                                    ? produk.nama[0]
                                                        .toUpperCase()
                                                    : '?',
                                                style: TextStyle(
                                                    color: warnaAvatar,
                                                    fontSize: 26,
                                                    fontWeight:
                                                        FontWeight.w800),
                                              ),
                                            ),
                                          ),
                                        )
                                      : Image.network(
                                          sumberFoto.url!,
                                          key: ValueKey(sumberFoto.kunci),
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              Container(
                                            color: AppColors.latarLembut(
                                                warnaAvatar),
                                            child: Center(
                                              child: Text(
                                                produk.nama.isNotEmpty
                                                    ? produk.nama[0]
                                                        .toUpperCase()
                                                    : '?',
                                                style: TextStyle(
                                                    color: warnaAvatar,
                                                    fontSize: 26,
                                                    fontWeight:
                                                        FontWeight.w800),
                                              ),
                                            ),
                                          ),
                                        ),
                            )
                          : Container(
                              color: AppColors.latarLembut(warnaAvatar),
                              child: Center(
                                child: Text(
                                  produk.nama.isNotEmpty
                                      ? produk.nama[0].toUpperCase()
                                      : '?',
                                  style: TextStyle(
                                      color: warnaAvatar,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                    ),
                    if ((widget.namaKategori ?? produk.kategoriNama)
                        .trim()
                        .isNotEmpty)
                      Positioned(
                        top: 6,
                        left: 6,
                        right: 68,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2.5),
                            decoration: BoxDecoration(
                              color: AppColors.gelap(context)
                                  ? const Color(0xD90F172A)
                                  : const Color(0xF5FFFFFF),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: AppColors.gelap(context)
                                    ? Colors.white24
                                    : const Color(0xFFCBD5E1),
                                width: 0.8,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 3,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: Text(
                              (widget.namaKategori ?? produk.kategoriNama)
                                  .trim(),
                              softWrap: true,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.0,
                                fontWeight: FontWeight.w700,
                                height: 1.1,
                                letterSpacing: 0.1,
                                color: AppColors.gelap(context)
                                    ? Colors.white
                                    : const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: diblokirStok
                              ? AppColors.danger
                              : habis
                                  ? AppColors.warning
                                  : (stokRendah
                                      ? AppColors.warning
                                      : AppColors.cardBgOf(context)),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.08),
                                blurRadius: 3)
                          ],
                        ),
                        child: Text(
                          diblokirStok
                              ? 'Habis'
                              : habis
                                  ? 'Minus OK'
                                  : 'Stok ${produk.stok}',
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: habis || stokRendah
                                  ? Colors.white
                                  : AppColors.textSecondaryOf(context)),
                        ),
                      ),
                    ),
                    if ((cashback ?? 0) > 0)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                              color: AppColors.success,
                              borderRadius: BorderRadius.circular(12)),
                          child: Text(
                              'Cashback ${_formatRupiah.format(cashback)}',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(produk.nama,
                        softWrap: true,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5,
                            height: 1.22,
                            color: AppColors.textPrimaryOf(context))),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                            child: adaPromo
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(_formatRupiah.format(hargaBasis),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              color: AppColors.textSecondaryOf(
                                                  context),
                                              decoration:
                                                  TextDecoration.lineThrough,
                                              fontSize: 11)),
                                      Text(_formatRupiah.format(hargaPromo),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: AppColors.danger,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13)),
                                    ],
                                  )
                                : Text(
                                    Sesi.instance.modeLaundryTanpaHarga &&
                                            hargaBasis <= 0.01
                                        ? 'Laundry Santri'
                                        : _formatRupiah.format(hargaBasis),
                                    style: TextStyle(
                                        color: AppColors.primary,
                                        fontWeight: FontWeight.bold,
                                        fontSize: Sesi.instance
                                                    .modeLaundryTanpaHarga &&
                                                hargaBasis <= 0.01
                                            ? 11.5
                                            : 13))),
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                              color: habis
                                  ? AppColors.borderOf(context)
                                  : AppColors.primary,
                              shape: BoxShape.circle),
                          child: Icon(Icons.add,
                              color: habis
                                  ? AppColors.textSecondaryOf(context)
                                  : Colors.white,
                              size: 16),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SumberFotoKartu {
  final Uint8List? bytes;
  final String? url;
  final String? asset;
  final int? idServer;
  final String kunci;

  const _SumberFotoKartu({
    this.bytes,
    this.url,
    this.asset,
    this.idServer,
    required this.kunci,
  }) : assert(bytes != null || url != null || asset != null);
}

/// Panel Shift Saat Ini & Tutup Kas -- menampilkan KPI shift aktif (Modal Awal,
/// Penjualan Tunai, Non-Tunai, Produk Terjual, Kas Masuk / Kas Keluar, dan
/// Kas Seharusnya), pencatatan Kas Masuk / Kas Keluar berbasis Local-First
/// (`prosesSimpanMaster` -> `sesi_kas_mutasi_simpan`), tombol Cetak Laporan
/// Shift Berjalan (X-Report) tanpa mengakhiri shift, serta form Akhiri Shift /
/// Tutup Kas.
class _DialogTutupKas extends StatefulWidget {
  final Map<String, dynamic> status;
  final bool bolehKoreksiNominal;
  final bool bukaFormMutasiAwal;
  final VoidCallback? onMutasiBerubah;
  const _DialogTutupKas({
    required this.status,
    required this.bolehKoreksiNominal,
    this.bukaFormMutasiAwal = false,
    this.onMutasiBerubah,
  });

  @override
  State<_DialogTutupKas> createState() => _DialogTutupKasState();
}

class _DialogTutupKasState extends State<_DialogTutupKas> {
  static const List<String> _kategoriDefault = [
    'Gas',
    'Galon',
    'Belanja Bahan',
    'Sumbangan Albahjah',
    'Token Listrik',
    'Inventaris',
    'Lembur',
    'Admin',
    'Komunikasi',
    'Transportasi',
    'Sampah',
    'Keamanan',
    'Sewa Kontrakan',
    'Lain-lain',
  ];

  late Map<String, dynamic> _statusAktif;
  late List<Map<String, dynamic>> _daftarMutasi;
  late List<String> _kategoriPilihan;
  late final TextEditingController _uangFisikController;
  late final TextEditingController _modalAwalController;
  late final TextEditingController _penjualanTunaiController;
  final _keteranganController = TextEditingController();
  final _alasanKoreksiController = TextEditingController();
  final _nominalMutasiController = TextEditingController();
  final _catatanMutasiController = TextEditingController();
  final _gorengBagAcController = TextEditingController();
  final _gorengBagAbController = TextEditingController();
  final _gorengBagAkController = TextEditingController();
  final _gorengPcsAbController = TextEditingController();
  final _gorengPcsAkController = TextEditingController();
  final _sisaSayapController = TextEditingController();
  final _sisaPahaBawahController = TextEditingController();
  final _sisaDadaController = TextEditingController();
  final _sisaPahaAtasController = TextEditingController();
  final _sisaNasiController = TextEditingController();
  final _sisaCabeController = TextEditingController();
  final _sisaTomatController = TextEditingController();
  final _buangKertasController = TextEditingController();
  final _buangNasiController = TextEditingController();
  final _buangLainController = TextEditingController();
  String _jenisMutasi = 'KELUAR';
  String _kategoriTerpilih = _kategoriDefault.first;
  bool _tampilFormMutasi = false;
  bool _tampilKontrolAyam = false;
  bool _menyimpanKontrolAyam = false;
  bool _modeKoreksi = false;
  Uint8List? _buktiBytes;
  String? _buktiNamaFile;
  bool _memprosesFotoBukti = false;
  final Map<String, Uint8List> _buktiLokalCache = <String, Uint8List>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _tampilFormMutasi = widget.bukaFormMutasiAwal;
    _statusAktif = Map<String, dynamic>.from(widget.status);
    final ringkasan = _statusAktif['ringkasanBerjalan'] is Map
        ? Map<String, dynamic>.from(_statusAktif['ringkasanBerjalan'] as Map)
        : <String, dynamic>{};
    _daftarMutasi = ((_statusAktif['daftarMutasiKas'] ??
                ringkasan['daftarMutasiKas']) as List? ??
            const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final katServer = (_statusAktif['kategoriMutasiKas'] as List?)
            ?.map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .toList() ??
        const <String>[];
    _kategoriPilihan = katServer.isNotEmpty ? katServer : _kategoriDefault;
    _kategoriTerpilih = _kategoriPilihan.first;

    final kasSaatIni = (_statusAktif['kasSaatIni'] as num?)?.toDouble() ?? 0;
    final modalAwal = (_statusAktif['modalAwal'] as num?)?.toDouble() ?? 0;
    final penjualanTunai =
        (_statusAktif['totalTunai'] as num?)?.toDouble() ?? 0;
    _uangFisikController =
        TextEditingController(text: kasSaatIni.toStringAsFixed(0));
    _modalAwalController =
        TextEditingController(text: modalAwal.toStringAsFixed(0));
    _penjualanTunaiController =
        TextEditingController(text: penjualanTunai.toStringAsFixed(0));
    _modalAwalController.addListener(_perbaruiTampilanKoreksi);
    _penjualanTunaiController.addListener(_perbaruiTampilanKoreksi);
    final kaRaw = (_statusAktif['kontrolAyam'] ?? ringkasan['kontrolAyam']);
    if (kaRaw is Map) {
      _isiControllerKontrolAyam(Map<String, dynamic>.from(kaRaw));
      if (kaRaw['adaIsian'] == true) {
        _tampilKontrolAyam = true;
      }
    }
    unawaited(_pulihkanMutasiDanBuktiLokal());
  }

  String _fmtAngkaInput(Object? v) {
    final d = (v as num?)?.toDouble() ?? 0.0;
    if (d <= 0) return '';
    return d == d.roundToDouble() ? d.toInt().toString() : d.toString();
  }

  double _bacaAngkaCtrl(TextEditingController c) {
    final t = c.text.trim().replaceAll(',', '.');
    final v = double.tryParse(t) ?? 0.0;
    return v < 0 ? 0.0 : v;
  }

  void _isiControllerKontrolAyam(Map<String, dynamic> ka) {
    _gorengBagAcController.text = _fmtAngkaInput(ka['gorengBagAc']);
    _gorengBagAbController.text = _fmtAngkaInput(ka['gorengBagAb']);
    _gorengBagAkController.text = _fmtAngkaInput(ka['gorengBagAk']);
    _gorengPcsAbController.text = _fmtAngkaInput(ka['gorengPcsAb']);
    _gorengPcsAkController.text = _fmtAngkaInput(ka['gorengPcsAk']);
    _sisaSayapController.text = _fmtAngkaInput(ka['sisaSayap']);
    _sisaPahaBawahController.text = _fmtAngkaInput(ka['sisaPahaBawah']);
    _sisaDadaController.text = _fmtAngkaInput(ka['sisaDada']);
    _sisaPahaAtasController.text = _fmtAngkaInput(ka['sisaPahaAtas']);
    _sisaNasiController.text = _fmtAngkaInput(ka['sisaNasi']);
    _sisaCabeController.text = _fmtAngkaInput(ka['sisaCabeSachet']);
    _sisaTomatController.text = _fmtAngkaInput(ka['sisaTomatSachet']);
    _buangKertasController.text = _fmtAngkaInput(ka['terbuangKertasNasi']);
    _buangNasiController.text = _fmtAngkaInput(ka['terbuangNasi']);
    _buangLainController.text = '${ka['terbuangLain'] ?? ''}'.trim();
  }

  Map<String, dynamic> _bangunMapKontrolAyam() {
    final bagAc = _bacaAngkaCtrl(_gorengBagAcController);
    final bagAb = _bacaAngkaCtrl(_gorengBagAbController);
    final bagAk = _bacaAngkaCtrl(_gorengBagAkController);
    final pcsAb = _bacaAngkaCtrl(_gorengPcsAbController);
    final pcsAk = _bacaAngkaCtrl(_gorengPcsAkController);
    final sisaSayap = _bacaAngkaCtrl(_sisaSayapController);
    final sisaPahaBwh = _bacaAngkaCtrl(_sisaPahaBawahController);
    final sisaDada = _bacaAngkaCtrl(_sisaDadaController);
    final sisaPahaAts = _bacaAngkaCtrl(_sisaPahaAtasController);
    final sisaNasi = _bacaAngkaCtrl(_sisaNasiController);
    final sisaCabe = _bacaAngkaCtrl(_sisaCabeController);
    final sisaTomat = _bacaAngkaCtrl(_sisaTomatController);
    final buangKertas = _bacaAngkaCtrl(_buangKertasController);
    final buangNasi = _bacaAngkaCtrl(_buangNasiController);
    final buangLain = _buangLainController.text.trim();
    final gorengPotAb = (bagAc * 5) + (bagAb * 9) + pcsAb;
    final gorengPotAk = (bagAc * 4) + (bagAk * 9) + pcsAk;
    final gorengPot = gorengPotAb + gorengPotAk;
    final sisaAb = sisaDada + sisaPahaAts;
    final sisaAk = sisaSayap + sisaPahaBwh;
    final sisaPot = sisaAb + sisaAk;
    final adaIsian = gorengPot > 0 ||
        sisaPot > 0 ||
        sisaNasi > 0 ||
        sisaCabe > 0 ||
        sisaTomat > 0 ||
        buangKertas > 0 ||
        buangNasi > 0 ||
        buangLain.isNotEmpty;
    return <String, dynamic>{
      'gorengBagAc': bagAc,
      'gorengBagAb': bagAb,
      'gorengBagAk': bagAk,
      'gorengPcsAb': pcsAb,
      'gorengPcsAk': pcsAk,
      'sisaSayap': sisaSayap,
      'sisaPahaBawah': sisaPahaBwh,
      'sisaDada': sisaDada,
      'sisaPahaAtas': sisaPahaAts,
      'sisaNasi': sisaNasi,
      'sisaCabeSachet': sisaCabe,
      'sisaTomatSachet': sisaTomat,
      'terbuangKertasNasi': buangKertas,
      'terbuangNasi': buangNasi,
      'terbuangLain': buangLain,
      'totalGorengBag': bagAc + bagAb + bagAk,
      'totalGorengPcs': pcsAb + pcsAk,
      'totalGorengPotongAb': gorengPotAb,
      'totalGorengPotongAk': gorengPotAk,
      'totalGorengPotong': gorengPot,
      'totalSisaPotongAb': sisaAb,
      'totalSisaPotongAk': sisaAk,
      'totalSisaPotong': sisaPot,
      'adaIsian': adaIsian,
    };
  }

  /// Memulihkan catatan mutasi kas & foto bukti struk yang masih menunggu di
  /// outbox SQLite lokal agar tetap muncul utuh ketika dialog dibuka saat
  /// tablet sedang offline.
  Future<void> _pulihkanMutasiDanBuktiLokal() async {
    try {
      final fotoPending = await muatGambarLokalTertunda(
        aksi: 'sesi_kas_mutasi_bukti_upload',
        awalanKunci: 'sesi_kas_bukti:',
        termasukTersinkron: true,
      );
      for (final f in fotoPending) {
        final ku = f.kunci.replaceFirst('sesi_kas_bukti:', '').trim();
        if (ku.isNotEmpty) {
          _buktiLokalCache[ku] = f.bytes;
        }
      }
      final barisOutbox = await CoreDb.instance.outboxMasterAktif(
        aksi: 'sesi_kas_mutasi_simpan',
        awalanKunci: 'sesi_kas_mutasi:',
      );
      final sudahAdaKode = _daftarMutasi
          .map((m) => '${m['kodeUnik'] ?? ''}'.trim())
          .where((k) => k.isNotEmpty)
          .toSet();
      final tambahan = <Map<String, dynamic>>[];
      for (final a in barisOutbox) {
        try {
          final p = jsonDecode('${a['payload_json'] ?? '{}'}')
              as Map<String, dynamic>;
          final ku = '${p['kode_unik'] ?? ''}'.trim();
          if (ku.isEmpty || sudahAdaKode.contains(ku)) continue;
          sudahAdaKode.add(ku);
          tambahan.add(<String, dynamic>{
            'id': -(a['id'] as num).toInt(),
            'waktu': '${p['waktu'] ?? ''}',
            'jenis': '${p['jenis'] ?? 'KELUAR'}',
            'kategori': '${p['kategori'] ?? 'Lain-lain'}',
            'nominal': (p['nominal'] as num?)?.toDouble() ?? 0.0,
            'keterangan': '${p['keterangan'] ?? ''}',
            'kodeUnik': ku,
            'adaBukti': _buktiLokalCache.containsKey(ku) ||
                p['bukti_menyusul_offline'] == true ||
                '${p['bukti_base64'] ?? ''}'.isNotEmpty,
          });
        } catch (_) {}
      }
      final outboxAyam = await CoreDb.instance.outboxMasterAktif(
        aksi: 'sesi_kas_kontrol_ayam_simpan',
        awalanKunci: 'sesi_kas_kontrol_ayam:',
      );
      Map<String, dynamic>? kaPending;
      if (outboxAyam.isNotEmpty) {
        try {
          final pKa = jsonDecode('${outboxAyam.last['payload_json'] ?? '{}'}')
              as Map<String, dynamic>;
          if (pKa['kontrol_ayam'] is Map) {
            kaPending = Map<String, dynamic>.from(pKa['kontrol_ayam'] as Map);
          }
        } catch (_) {}
      }
      if (!mounted) return;
      if (tambahan.isNotEmpty ||
          _buktiLokalCache.isNotEmpty ||
          kaPending != null) {
        setState(() {
          if (kaPending != null) {
            _isiControllerKontrolAyam(kaPending);
            _statusAktif['kontrolAyam'] = _bangunMapKontrolAyam();
            if (_bangunMapKontrolAyam()['adaIsian'] == true) {
              _tampilKontrolAyam = true;
            }
          }
          if (tambahan.isNotEmpty) {
            _daftarMutasi = [..._daftarMutasi, ...tambahan];
            final lapBaru = _bangunLaporanBerjalan();
            final kasBaru = (lapBaru['kasSeharusnya'] as num?)?.toDouble() ?? 0;
            _statusAktif['kasSaatIni'] = kasBaru;
            _uangFisikController.text = kasBaru.toStringAsFixed(0);
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _ambilBuktiFoto(ImageSource sumber) async {
    setStateIfMounted(() {
      _memprosesFotoBukti = true;
      _error = null;
    });
    try {
      XFile? berkas;
      if (sumber == ImageSource.camera) {
        berkas = await FotoProdukCameraScreen.ambil(
          context,
          judul: 'Foto Struk / Kuitansi Kas Keluar',
        );
      } else {
        berkas =
            await ImagePicker().pickImage(source: sumber, imageQuality: 95);
      }
      if (berkas == null || !mounted) return;
      final bytesAsli = await berkas.readAsBytes();
      if (bytesAsli.isEmpty) return;
      final bytesKompres =
          await compute(kompresGambarKeBawah500Kb, bytesAsli);
      if (!mounted) return;
      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      setState(() {
        _buktiBytes = bytesKompres;
        _buktiNamaFile = 'bukti_kas_$stamp.jpg';
      });
    } catch (e) {
      if (mounted) {
        setStateIfMounted(() => _error = 'Gagal memproses foto bukti: $e');
      }
    } finally {
      if (mounted) {
        setStateIfMounted(() => _memprosesFotoBukti = false);
      }
    }
  }

  Future<void> _lihatFotoBuktiMutasi(Map<String, dynamic> mk) async {
    final ku = '${mk['kodeUnik'] ?? ''}'.trim();
    Uint8List? bytes = ku.isNotEmpty ? _buktiLokalCache[ku] : null;
    if (bytes == null) {
      try {
        final idMutasi = (mk['id'] as num?)?.toInt() ?? 0;
        final lampId = (mk['buktiLampiranId'] as num?)?.toInt() ?? 0;
        final res = await ApiClient.instance.aksi(
          'sesi_kas_mutasi_bukti_unduh',
          <String, dynamic>{
            if (idMutasi > 0) 'id_mutasi': idMutasi,
            if (lampId > 0) 'lampiran_id': lampId,
            if (ku.isNotEmpty) 'kode_unik': ku,
          },
        );
        final b64 = '${res['fileBase64'] ?? ''}'.trim();
        if (b64.isNotEmpty) {
          bytes = base64Decode(b64);
          if (ku.isNotEmpty) _buktiLokalCache[ku] = bytes;
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Gagal memuat foto bukti struk: $e')));
        }
        return;
      }
    }
    if (bytes == null || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Foto bukti struk belum tersedia di server.')));
      }
      return;
    }
    final bytesTampil = bytes;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Bukti Struk: ${mk['kategori'] ?? '-'} (${_formatRupiah.format((mk['nominal'] as num?)?.toDouble() ?? 0)})',
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
          child: InteractiveViewer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(bytesTampil, fit: BoxFit.contain),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  void _perbaruiTampilanKoreksi() {
    if (mounted && _modeKoreksi) setState(() {});
  }

  @override
  void dispose() {
    _uangFisikController.dispose();
    _modalAwalController
      ..removeListener(_perbaruiTampilanKoreksi)
      ..dispose();
    _penjualanTunaiController
      ..removeListener(_perbaruiTampilanKoreksi)
      ..dispose();
    _keteranganController.dispose();
    _alasanKoreksiController.dispose();
    _nominalMutasiController.dispose();
    _catatanMutasiController.dispose();
    _gorengBagAcController.dispose();
    _gorengBagAbController.dispose();
    _gorengBagAkController.dispose();
    _gorengPcsAbController.dispose();
    _gorengPcsAkController.dispose();
    _sisaSayapController.dispose();
    _sisaPahaBawahController.dispose();
    _sisaDadaController.dispose();
    _sisaPahaAtasController.dispose();
    _sisaNasiController.dispose();
    _sisaCabeController.dispose();
    _sisaTomatController.dispose();
    _buangKertasController.dispose();
    _buangNasiController.dispose();
    _buangLainController.dispose();
    super.dispose();
  }

  double get _kasMasukTotal => _daftarMutasi
      .where((m) => '${m['jenis'] ?? ''}'.toUpperCase() == 'MASUK')
      .fold<double>(0, (s, m) => s + ((m['nominal'] as num?)?.toDouble() ?? 0));

  double get _kasKeluarTotal => _daftarMutasi
      .where((m) => '${m['jenis'] ?? ''}'.toUpperCase() != 'MASUK')
      .fold<double>(0, (s, m) => s + ((m['nominal'] as num?)?.toDouble() ?? 0));

  Map<String, dynamic> _bangunLaporanBerjalan() {
    final dasar = _statusAktif['ringkasanBerjalan'] is Map
        ? Map<String, dynamic>.from(_statusAktif['ringkasanBerjalan'] as Map)
        : <String, dynamic>{};
    final modalAwal = (_statusAktif['modalAwal'] as num?)?.toDouble() ?? 0;
    final tunai = (_statusAktif['totalTunai'] as num?)?.toDouble() ??
        (dasar['penjualanTunai'] as num?)?.toDouble() ??
        0;
    final nonTunai = (_statusAktif['totalNonTunai'] as num?)?.toDouble() ??
        (dasar['penjualanNonTunai'] as num?)?.toDouble() ??
        0;
    final returTunai = (dasar['returTunai'] as num?)?.toDouble() ?? 0;
    final kasMasuk = _kasMasukTotal;
    final kasKeluar = _kasKeluarTotal;
    final jmlMasuk = _daftarMutasi
        .where((m) => '${m['jenis'] ?? ''}'.toUpperCase() == 'MASUK')
        .length;
    final jmlKeluar = _daftarMutasi.length - jmlMasuk;
    final kasSeharusnya = modalAwal + tunai - returTunai + kasMasuk - kasKeluar;
    return <String, dynamic>{
      ...dasar,
      'namaToko': dasar['namaToko'] ?? Sesi.instance.tokoNama,
      'namaKasir': dasar['namaKasir'] ??
          _statusAktif['kasirNama'] ??
          Sesi.instance.userId,
      'waktuBuka': dasar['waktuBuka'] ?? _statusAktif['waktuBuka'] ?? '-',
      'waktuTutup': DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now()),
      'modalAwal': modalAwal,
      'penjualanTunai': tunai,
      'penjualanNonTunai': nonTunai,
      'kasMasuk': kasMasuk,
      'kasKeluar': kasKeluar,
      'biaya': kasKeluar,
      'jumlahKasMasuk': jmlMasuk,
      'jumlahKasKeluar': jmlKeluar,
      'jumlahBiaya': jmlKeluar,
      'daftarMutasiKas': List<Map<String, dynamic>>.from(_daftarMutasi),
      'kasSeharusnya': kasSeharusnya,
      'produkTerjualQty': _statusAktif['produkTerjualQty'] ??
          dasar['produkTerjualQty'] ??
          0,
      'produkRefundQty':
          _statusAktif['produkRefundQty'] ?? dasar['produkRefundQty'] ?? 0,
      'kontrolAyam': _bangunMapKontrolAyam(),
    };
  }

  Future<void> _simpanKontrolAyamShift() async {
    final ka = _bangunMapKontrolAyam();
    final kunciSesi = '${_statusAktif['kodeSesiKas'] ?? _statusAktif['idSesiKas'] ?? Sesi.instance.tokoId ?? 0}';
    setStateIfMounted(() {
      _menyimpanKontrolAyam = true;
      _error = null;
    });
    try {
      final res = await prosesSimpanMaster(
        context,
        aksi: 'sesi_kas_kontrol_ayam_simpan',
        kunci: 'sesi_kas_kontrol_ayam:$kunciSesi',
        body: {
          'id_toko': Sesi.instance.tokoId,
          'id_sesi': _statusAktif['idSesiKas'],
          'kode_sesi': _statusAktif['kodeSesiKas'],
          'id_perangkat': IdentitasMesin.instance.idMesin,
          'nama_perangkat': IdentitasMesin.instance.namaMesin,
          'kontrol_ayam': ka,
        },
      );
      if (!mounted) return;
      setState(() {
        _statusAktif['kontrolAyam'] = res['kontrolAyam'] is Map
            ? Map<String, dynamic>.from(res['kontrolAyam'] as Map)
            : ka;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Kontrol Goreng Ayam, Sisa Warmer & Waste shift tersimpan.'),
      ));
    } catch (e) {
      if (mounted) {
        setStateIfMounted(
            () => _error = 'Gagal menyimpan kontrol goreng ayam: $e');
      }
    } finally {
      if (mounted) {
        setStateIfMounted(() => _menyimpanKontrolAyam = false);
      }
    }
  }

  Widget _inputAngkaKontrol(String label, TextEditingController ctrl) {
    return SizedBox(
      width: 126,
      child: TextField(
        controller: ctrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Future<void> _simpanMutasiKas() async {
    final nominal = double.tryParse(
        _nominalMutasiController.text.replaceAll(RegExp('[^0-9.]'), ''));
    if (nominal == null || nominal <= 0) {
      setStateIfMounted(
          () => _error = 'Nominal Kas Masuk / Kas Keluar wajib lebih dari Rp 0.');
      return;
    }
    final wajibBukti = _jenisMutasi.toUpperCase() == 'KELUAR';
    if (wajibBukti && (_buktiBytes == null || _buktiBytes!.isEmpty)) {
      setStateIfMounted(() => _error =
          'Bukti foto struk/kuitansi wajib diambil atau dipilih untuk setiap Kas Keluar.');
      return;
    }
    setStateIfMounted(() => _error = null);
    final kodeUnik =
        'mk-${Sesi.instance.tokoId ?? 0}-${DateTime.now().microsecondsSinceEpoch}';
    final waktuStr = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    final catatan = _catatanMutasiController.text.trim();
    final fotoBytes = _buktiBytes;
    final fotoNama = _buktiNamaFile ?? 'bukti_kas.jpg';
    final adaFoto = fotoBytes != null && fotoBytes.isNotEmpty;
    if (adaFoto) {
      _buktiLokalCache[kodeUnik] = fotoBytes;
    }
    final rowLokal = <String, dynamic>{
      'id': -DateTime.now().millisecondsSinceEpoch,
      'waktu': waktuStr,
      'jenis': _jenisMutasi,
      'kategori': _kategoriTerpilih,
      'nominal': nominal,
      'keterangan': catatan,
      'kodeUnik': kodeUnik,
      'adaBukti': adaFoto,
      'buktiNamaFile': adaFoto ? fotoNama : '',
    };
    try {
      final res = await prosesSimpanMaster(
        context,
        aksi: 'sesi_kas_mutasi_simpan',
        kunci: 'sesi_kas_mutasi:$kodeUnik',
        body: {
          'id_toko': Sesi.instance.tokoId,
          'id_sesi': _statusAktif['idSesiKas'],
          'kode_sesi': _statusAktif['kodeSesiKas'],
          'id_perangkat': IdentitasMesin.instance.idMesin,
          'nama_perangkat': IdentitasMesin.instance.namaMesin,
          'jenis': _jenisMutasi,
          'kategori': _kategoriTerpilih,
          'nominal': nominal,
          'keterangan': catatan,
          'kode_unik': kodeUnik,
          'waktu': waktuStr,
          if (adaFoto) 'bukti_menyusul_offline': true,
        },
      );
      if (adaFoto) {
        try {
          await simpanGambarLocalFirst(
            aksi: 'sesi_kas_mutasi_bukti_upload',
            kunci: 'sesi_kas_bukti:$kodeUnik',
            body: {
              'id_toko': Sesi.instance.tokoId,
              'kode_unik': kodeUnik,
              'nama_file': fotoNama,
              'file_base64': base64Encode(fotoBytes),
            },
          );
        } catch (_) {
          // Foto sudah diantrekan di SQLite outbox_master dan akan dikirim
          // ulang otomatis begitu catatan mutasi induk selesai tersinkron.
        }
      }
      if (!mounted) return;
      setState(() {
        if (res['data'] is List) {
          _daftarMutasi = (res['data'] as List)
              .whereType<Map>()
              .map((e) {
                final m = Map<String, dynamic>.from(e);
                if ('${m['kodeUnik'] ?? ''}' == kodeUnik && adaFoto) {
                  m['adaBukti'] = true;
                }
                return m;
              })
              .toList();
        } else {
          _daftarMutasi = [..._daftarMutasi, rowLokal];
        }
        if (res['ringkasanBerjalan'] is Map) {
          _statusAktif['ringkasanBerjalan'] =
              Map<String, dynamic>.from(res['ringkasanBerjalan'] as Map);
        }
        final lapBaru = _bangunLaporanBerjalan();
        final kasBaru = (lapBaru['kasSeharusnya'] as num?)?.toDouble() ?? 0;
        _statusAktif['kasSaatIni'] = kasBaru;
        _uangFisikController.text = kasBaru.toStringAsFixed(0);
        _nominalMutasiController.clear();
        _catatanMutasiController.clear();
        _buktiBytes = null;
        _buktiNamaFile = null;
      });
      widget.onMutasiBerubah?.call();
    } catch (e) {
      if (mounted) {
        setStateIfMounted(() => _error = 'Gagal menyimpan mutasi kas: $e');
      }
    }
  }

  Future<void> _hapusMutasiKas(Map<String, dynamic> item) async {
    final idItem = item['id'];
    final kodeUnik = '${item['kodeUnik'] ?? ''}'.trim();
    try {
      final res = await prosesSimpanMaster(
        context,
        aksi: 'sesi_kas_mutasi_hapus',
        kunci:
            'sesi_kas_mutasi:hapus:${kodeUnik.isNotEmpty ? kodeUnik : idItem}',
        hapusLokal: true,
        body: {
          'id_toko': Sesi.instance.tokoId,
          'id_sesi': _statusAktif['idSesiKas'],
          if (idItem is int && idItem > 0) 'id': idItem,
          if (kodeUnik.isNotEmpty) 'kode_unik': kodeUnik,
          'id_perangkat': IdentitasMesin.instance.idMesin,
        },
      );
      if (!mounted) return;
      setState(() {
        if (res['data'] is List) {
          _daftarMutasi = (res['data'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        } else {
          _daftarMutasi.removeWhere((m) =>
              (kodeUnik.isNotEmpty && m['kodeUnik'] == kodeUnik) ||
              m['id'] == idItem);
        }
        final lapBaru = _bangunLaporanBerjalan();
        final kasBaru = (lapBaru['kasSeharusnya'] as num?)?.toDouble() ?? 0;
        _statusAktif['kasSaatIni'] = kasBaru;
        _uangFisikController.text = kasBaru.toStringAsFixed(0);
      });
      widget.onMutasiBerubah?.call();
    } catch (e) {
      if (mounted) {
        setStateIfMounted(() => _error = 'Gagal menghapus mutasi kas: $e');
      }
    }
  }

  Future<void> _bukaLaporanShiftBerjalan() async {
    final lap = _bangunLaporanBerjalan();
    await showDialog<void>(
      context: context,
      builder: (_) => LaporanTutupKasDialog(
        laporan: lap,
        shiftBerjalan: true,
      ),
    );
  }

  void _konfirmasi() {
    final uangFisik = double.tryParse(
        _uangFisikController.text.replaceAll(RegExp('[^0-9.]'), ''));
    if (uangFisik == null || uangFisik < 0) {
      setStateIfMounted(
          () => _error = 'Uang fisik wajib berupa angka nol atau lebih.');
      return;
    }
    if (_keteranganController.text.trim().isEmpty) {
      setStateIfMounted(() => _error = 'Catatan penutupan wajib diisi.');
      return;
    }
    double? modalAwalKoreksi;
    double? penjualanTunaiKoreksi;
    if (_modeKoreksi) {
      modalAwalKoreksi = double.tryParse(
          _modalAwalController.text.replaceAll(RegExp('[^0-9.]'), ''));
      if (modalAwalKoreksi == null || modalAwalKoreksi < 0) {
        setStateIfMounted(
            () => _error = 'Modal awal hasil koreksi wajib berupa angka.');
        return;
      }
      penjualanTunaiKoreksi = double.tryParse(
          _penjualanTunaiController.text.replaceAll(RegExp('[^0-9.]'), ''));
      if (penjualanTunaiKoreksi == null || penjualanTunaiKoreksi < 0) {
        setStateIfMounted(
            () => _error = 'Penjualan tunai hasil koreksi wajib berupa angka.');
        return;
      }
      if (_alasanKoreksiController.text.trim().length < 5) {
        setStateIfMounted(() => _error =
            'Alasan koreksi supervisor wajib diisi minimal 5 karakter.');
        return;
      }
    }
    final kaTutup = _bangunMapKontrolAyam();
    Navigator.of(context).pop(<String, dynamic>{
      'uangFisik': uangFisik,
      'keterangan': _keteranganController.text.trim(),
      if (kaTutup['adaIsian'] == true) 'kontrolAyam': kaTutup,
      if (modalAwalKoreksi != null) 'modalAwalKoreksi': modalAwalKoreksi,
      if (penjualanTunaiKoreksi != null)
        'penjualanTunaiKoreksi': penjualanTunaiKoreksi,
      if (modalAwalKoreksi != null)
        'alasanKoreksi': _alasanKoreksiController.text.trim(),
    });
  }

  String? get _waktuBukaFormatted {
    final raw = _statusAktif['waktuBuka'] as String?;
    if (raw == null) return null;
    try {
      final w = DateTime.parse(raw);
      return DateFormat('dd/MM, HH:mm').format(w);
    } catch (_) {
      return raw;
    }
  }

  Widget _kartuStat(String label, String nilai, {Color? warnaNilai}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: AppColors.pageBgOf(context),
            borderRadius: BorderRadius.circular(10)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondaryOf(context),
                    letterSpacing: 0.3)),
            const SizedBox(height: 4),
            Text(nilai,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: warnaNilai ?? AppColors.textPrimaryOf(context))),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lapBerjalan = _bangunLaporanBerjalan();
    final modalAwalAsli = (_statusAktif['modalAwal'] as num?)?.toDouble() ?? 0;
    final modalAwalInput = double.tryParse(
        _modalAwalController.text.replaceAll(RegExp('[^0-9.]'), ''));
    final modalAwal =
        _modeKoreksi && modalAwalInput != null ? modalAwalInput : modalAwalAsli;
    final totalTunaiAsli =
        (_statusAktif['totalTunai'] as num?)?.toDouble() ?? 0;
    final totalTunaiInput = double.tryParse(
        _penjualanTunaiController.text.replaceAll(RegExp('[^0-9.]'), ''));
    final totalTunai = _modeKoreksi && totalTunaiInput != null
        ? totalTunaiInput
        : totalTunaiAsli;
    final totalNonTunai =
        (_statusAktif['totalNonTunai'] as num?)?.toDouble() ?? 0;
    final kasMasuk = _kasMasukTotal;
    final kasKeluar = _kasKeluarTotal;
    final returTunai = (lapBerjalan['returTunai'] as num?)?.toDouble() ?? 0;
    final kasSaatIni =
        modalAwal + totalTunai - returTunai + kasMasuk - kasKeluar;
    final produkTerjualQty =
        ((lapBerjalan['produkTerjualQty'] as num?)?.toDouble() ?? 0).round();
    final produkRefundQty =
        ((lapBerjalan['produkRefundQty'] as num?)?.toDouble() ?? 0).round();
    final waktuBuka = _waktuBukaFormatted;
    final rincianPerTanggal =
        ((lapBerjalan['rincianPerTanggal'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
    final sesiLintasHari = lapBerjalan['sesiLintasHari'] == true ||
        rincianPerTanggal.length > 1;
    final tunaiHariIni =
        (lapBerjalan['penjualanTunaiHariIni'] as num?)?.toDouble() ?? 0;
    final tunaiHariSebelumnya =
        (lapBerjalan['penjualanTunaiHariSebelumnya'] as num?)?.toDouble() ?? 0;
    return AlertDialog(
      title: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          const Text('Shift Saat Ini'),
          OutlinedButton.icon(
            onPressed: _bukaLaporanShiftBerjalan,
            icon: const Icon(Icons.print_outlined, size: 17),
            label: const Text('Cetak Laporan Shift'),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    avatar: const Icon(Icons.person_outline, size: 17),
                    label: Text(
                        '${_statusAktif['kasirNama'] ?? Sesi.instance.userId}'),
                  ),
                  if (Sesi.instance.tokoNama.trim().isNotEmpty)
                    Chip(
                      avatar: const Icon(Icons.storefront_outlined, size: 17),
                      label: Text(Sesi.instance.tokoNama),
                    ),
                  Chip(
                    avatar: const Icon(Icons.shopping_bag_outlined, size: 17),
                    label: Text(
                        'Terjual: $produkTerjualQty${produkRefundQty > 0 ? ' · Refund: $produkRefundQty' : ''}'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (waktuBuka != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('Mulai Shift: $waktuBuka',
                      style: const TextStyle(
                          color: AppColors.success,
                          fontWeight: FontWeight.w600,
                          fontSize: 13)),
                ),
              if (sesiLintasHari && rincianPerTanggal.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFF59E0B)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.info_outline,
                              size: 17, color: Color(0xFFB45309)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Shift Lintas Hari (${rincianPerTanggal.length} Tanggal)',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Shift ini dibuka sebelum hari ini dan belum ditutup kemarin, sehingga Penjualan Tunai menghitung akumulasi seluruh hari sejak shift dibuka '
                        '(Hari sebelumnya: ${_formatRupiah.format(tunaiHariSebelumnya)} + Hari ini: ${_formatRupiah.format(tunaiHariIni)}).',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF78350F),
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final rt in rincianPerTanggal)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1.5),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '• ${rt['tanggal'] ?? '-'}${rt['hariIni'] == true ? ' (Hari Ini)' : ''} · ${rt['jumlahTransaksi'] ?? 0} trx',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: rt['hariIni'] == true
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: const Color(0xFF78350F),
                                ),
                              ),
                              Text(
                                'Tunai ${_formatRupiah.format((rt['penjualanTunai'] as num?)?.toDouble() ?? 0)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: rt['hariIni'] == true
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                  color: const Color(0xFF78350F),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (tunaiHariSebelumnya > 0) ...[
                        const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: const Color(0xFF92400E),
                              side: const BorderSide(color: Color(0xFFD97706)),
                            ),
                            onPressed: () {
                              setState(() {
                                _tampilFormMutasi = true;
                                _jenisMutasi = 'KELUAR';
                                if (_kategoriPilihan.contains('Lain-lain')) {
                                  _kategoriTerpilih = 'Lain-lain';
                                }
                                _nominalMutasiController.text =
                                    tunaiHariSebelumnya.toStringAsFixed(0);
                                _catatanMutasiController.text =
                                    'Setoran uang tunai shift hari sebelumnya';
                              });
                            },
                            icon: const Icon(Icons.outbox_outlined, size: 15),
                            label: Text(
                              'Uang kemarin (${_formatRupiah.format(tunaiHariSebelumnya)}) sudah disetor? Catat Kas Keluar',
                              style: const TextStyle(fontSize: 11.2),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              Row(children: [
                _kartuStat('Modal Awal', _formatRupiah.format(modalAwal)),
                const SizedBox(width: 8),
                _kartuStat('Penjualan Tunai', _formatRupiah.format(totalTunai),
                    warnaNilai: AppColors.success),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                _kartuStat('Kas Masuk', _formatRupiah.format(kasMasuk),
                    warnaNilai: AppColors.success),
                const SizedBox(width: 8),
                _kartuStat('Kas Keluar', _formatRupiah.format(kasKeluar),
                    warnaNilai: AppColors.danger),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                _kartuStat('Non Tunai', _formatRupiah.format(totalNonTunai)),
                const SizedBox(width: 8),
                _kartuStat(
                    'Kas Seharusnya', _formatRupiah.format(kasSaatIni)),
              ]),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.pageBgOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderOf(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      onTap: () => setState(
                          () => _tampilFormMutasi = !_tampilFormMutasi),
                      child: Row(
                        children: [
                          const Icon(Icons.swap_vert_circle_outlined, size: 18),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Kas Keluar / Kas Masuk (${_daftarMutasi.length})',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ),
                          Text(
                            _tampilFormMutasi ? 'Tutup' : '+ Catat',
                            style: TextStyle(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5),
                          ),
                          Icon(
                            _tampilFormMutasi
                                ? Icons.expand_less
                                : Icons.chevron_right,
                            size: 18,
                          ),
                        ],
                      ),
                    ),
                    if (_tampilFormMutasi) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('KAS KELUAR'),
                            selected: _jenisMutasi == 'KELUAR',
                            onSelected: (_) =>
                                setState(() => _jenisMutasi = 'KELUAR'),
                          ),
                          ChoiceChip(
                            label: const Text('KAS MASUK'),
                            selected: _jenisMutasi == 'MASUK',
                            onSelected: (_) =>
                                setState(() => _jenisMutasi = 'MASUK'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: _kategoriPilihan.contains(_kategoriTerpilih)
                            ? _kategoriTerpilih
                            : _kategoriPilihan.first,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Kategori',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: _kategoriPilihan
                            .map((k) => DropdownMenuItem<String>(
                                  value: k,
                                  child: Text(k,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5)),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _kategoriTerpilih = v);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _nominalMutasiController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Nominal (Rp) *',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _catatanMutasiController,
                        decoration: const InputDecoration(
                          labelText: 'Deskripsi / Catatan (mis. Beli Gas / Galon)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _jenisMutasi == 'KELUAR' &&
                                    _buktiBytes == null
                                ? AppColors.danger.withValues(alpha: 0.6)
                                : AppColors.borderOf(context),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _jenisMutasi == 'KELUAR'
                                  ? 'Bukti Foto Struk / Kuitansi (WAJIB) *'
                                  : 'Bukti Foto Struk / Kuitansi (Opsional)',
                              style: TextStyle(
                                fontSize: 11.8,
                                fontWeight: FontWeight.w700,
                                color: _jenisMutasi == 'KELUAR' &&
                                        _buktiBytes == null
                                    ? AppColors.danger
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _memprosesFotoBukti
                                      ? null
                                      : () =>
                                          _ambilBuktiFoto(ImageSource.camera),
                                  icon: const Icon(Icons.camera_alt_outlined,
                                      size: 16),
                                  label: const Text('Foto Kamera',
                                      style: TextStyle(fontSize: 12)),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _memprosesFotoBukti
                                      ? null
                                      : () =>
                                          _ambilBuktiFoto(ImageSource.gallery),
                                  icon: const Icon(Icons.photo_library_outlined,
                                      size: 16),
                                  label: const Text('Pilih Galeri',
                                      style: TextStyle(fontSize: 12)),
                                ),
                                if (_buktiBytes != null)
                                  TextButton.icon(
                                    onPressed: () => setState(() {
                                      _buktiBytes = null;
                                      _buktiNamaFile = null;
                                    }),
                                    icon: const Icon(Icons.close,
                                        size: 15, color: AppColors.danger),
                                    label: const Text('Hapus Foto',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.danger)),
                                  ),
                              ],
                            ),
                            if (_buktiBytes != null) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: Image.memory(
                                      _buktiBytes!,
                                      width: 54,
                                      height: 54,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Foto struk siap disimpan (${((_buktiBytes!.length) / 1024).toStringAsFixed(0)} KB) · Aman walau tablet sedang offline',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppColors.success,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed:
                              _memprosesFotoBukti ? null : _simpanMutasiKas,
                          icon: const Icon(Icons.add_task, size: 17),
                          label: Text(
                              'Simpan ${_jenisMutasi == 'MASUK' ? 'Kas Masuk' : 'Kas Keluar'}'),
                        ),
                      ),
                    ],
                    if (_daftarMutasi.isNotEmpty) ...[
                      const Divider(height: 16),
                      for (final mk in _daftarMutasi)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${mk['jenis']?.toString().toUpperCase() == 'MASUK' ? '[MASUK]' : '[KELUAR]'} '
                                  '${mk['kategori'] ?? '-'}${('${mk['keterangan'] ?? ''}').trim().isNotEmpty ? ' · ${mk['keterangan']}' : ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              if (mk['adaBukti'] == true ||
                                  _buktiLokalCache.containsKey(
                                      '${mk['kodeUnik'] ?? ''}'))
                                IconButton(
                                  icon: Icon(Icons.receipt_outlined,
                                      size: 17, color: AppColors.primary),
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Lihat foto bukti struk',
                                  onPressed: () => _lihatFotoBuktiMutasi(mk),
                                ),
                              const SizedBox(width: 6),
                              Text(
                                _formatRupiah.format(
                                    (mk['nominal'] as num?)?.toDouble() ?? 0),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: mk['jenis']
                                              ?.toString()
                                              .toUpperCase() ==
                                          'MASUK'
                                      ? AppColors.success
                                      : AppColors.danger,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    size: 17, color: AppColors.danger),
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Hapus mutasi',
                                onPressed: () => _hapusMutasiKas(mk),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Builder(builder: (context) {
                final kaLive = _bangunMapKontrolAyam();
                final gorengPot =
                    ((kaLive['totalGorengPotong'] as num?)?.toDouble() ?? 0)
                        .round();
                final sisaPot =
                    ((kaLive['totalSisaPotong'] as num?)?.toDouble() ?? 0)
                        .round();
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.pageBgOf(context),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderOf(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        onTap: () => setState(
                            () => _tampilKontrolAyam = !_tampilKontrolAyam),
                        child: Row(
                          children: [
                            const Icon(Icons.restaurant_outlined, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                kaLive['adaIsian'] == true
                                    ? 'Goreng Ayam & Sisa Warmer ($gorengPot Pot · Sisa $sisaPot)'
                                    : 'Goreng Ayam, Sisa Warmer & Waste Shift',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            ),
                            Text(
                              _tampilKontrolAyam ? 'Tutup' : '+ Isi',
                              style: TextStyle(
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5),
                            ),
                            Icon(
                              _tampilKontrolAyam
                                  ? Icons.expand_less
                                  : Icons.chevron_right,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                      if (_tampilKontrolAyam) ...[
                        const SizedBox(height: 10),
                        Text(
                          '1. Total Goreng Ayam Shift (= $gorengPot Potong: AB ${((kaLive['totalGorengPotongAb'] as num?)?.toDouble() ?? 0).round()}, AK ${((kaLive['totalGorengPotongAk'] as num?)?.toDouble() ?? 0).round()})',
                          style: const TextStyle(
                              fontSize: 11.8, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _inputAngkaKontrol(
                                'Bag AC (5AB+4AK)', _gorengBagAcController),
                            _inputAngkaKontrol(
                                'Bag AB (9AB)', _gorengBagAbController),
                            _inputAngkaKontrol(
                                'Bag AK (9AK)', _gorengBagAkController),
                            _inputAngkaKontrol(
                                'Pcs AB', _gorengPcsAbController),
                            _inputAngkaKontrol(
                                'Pcs AK', _gorengPcsAkController),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '2. Sisa Ayam di Warmer (= $sisaPot Potong: AB ${((kaLive['totalSisaPotongAb'] as num?)?.toDouble() ?? 0).round()}, AK ${((kaLive['totalSisaPotongAk'] as num?)?.toDouble() ?? 0).round()})',
                          style: const TextStyle(
                              fontSize: 11.8, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _inputAngkaKontrol(
                                'Sayap (pcs)', _sisaSayapController),
                            _inputAngkaKontrol(
                                'Paha Bawah', _sisaPahaBawahController),
                            _inputAngkaKontrol(
                                'Dada (pcs)', _sisaDadaController),
                            _inputAngkaKontrol(
                                'Paha Atas', _sisaPahaAtasController),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          '3. Sisa Bahan Kunci & Barang Terbuang (Waste)',
                          style: TextStyle(
                              fontSize: 11.8, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _inputAngkaKontrol(
                                'Sisa Nasi (prs)', _sisaNasiController),
                            _inputAngkaKontrol(
                                'Sisa Cabe (pcs)', _sisaCabeController),
                            _inputAngkaKontrol(
                                'Sisa Tomat (pcs)', _sisaTomatController),
                            _inputAngkaKontrol(
                                'Waste Kertas', _buangKertasController),
                            _inputAngkaKontrol(
                                'Waste Nasi', _buangNasiController),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _buangLainController,
                          decoration: const InputDecoration(
                            labelText:
                                'Catatan Saldo Ayam / Barang Terbuang Lain',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _menyimpanKontrolAyam
                                ? null
                                : _simpanKontrolAyamShift,
                            icon: const Icon(Icons.save_outlined, size: 17),
                            label: const Text(
                                'Simpan Kontrol Goreng Ayam & Warmer'),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }),
              if (widget.bolehKoreksiNominal) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () => setState(() {
                      _modeKoreksi = !_modeKoreksi;
                      _error = null;
                      if (!_modeKoreksi) {
                        _modalAwalController.text =
                            modalAwalAsli.toStringAsFixed(0);
                        _penjualanTunaiController.text =
                            totalTunaiAsli.toStringAsFixed(0);
                        _alasanKoreksiController.clear();
                      }
                    }),
                    icon: Icon(_modeKoreksi ? Icons.close : Icons.edit_outlined,
                        size: 17),
                    label: Text(
                        _modeKoreksi ? 'Batalkan Edit' : 'Edit Nominal Sesi'),
                  ),
                ),
              ],
              if (_modeKoreksi) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _modalAwalController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Modal Awal Hasil Koreksi (Rp) *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _penjualanTunaiController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Penjualan Tunai Hasil Koreksi (Rp) *',
                    helperText:
                        'Kas seharusnya dihitung ulang otomatis dari koreksi ini.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _alasanKoreksiController,
                  decoration: const InputDecoration(
                    labelText: 'Alasan Koreksi Supervisor *',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 2,
                ),
              ],
              const SizedBox(height: 14),
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(_error!,
                        style: const TextStyle(color: Colors.red))),
              TextField(
                controller: _uangFisikController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Uang Fisik Saat Akhiri Shift (Rp) *',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _keteranganController,
                decoration: const InputDecoration(
                    labelText: 'Catatan Penutupan Shift *',
                    border: OutlineInputBorder()),
                maxLines: 2,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Kembali')),
        ElevatedButton(
            onPressed: _konfirmasi, child: const Text('Akhiri Shift / Tutup Kas')),
      ],
    );
  }
}

/// Bottom sheet "Pilih Ekstra" -- checkbox per baris ekstra hasil resolusi
/// [Produk.ekstraPilihan] (nama/harga dari cache lokal, lihat JavaDoc
/// `KasirScreen._bukaPickerEkstra`). Ekstra bersifat OPSIONAL -- kasir boleh
/// menekan "Tambahkan ke Keranjang" tanpa mencentang apa pun (produk dasar
/// tetap masuk keranjang tanpa add-on), `null` (batal/tutup sheet) yang
/// membedakannya dari "sengaja tidak pilih ekstra apa pun".
class _SheetPilihEkstra extends StatefulWidget {
  final String produkNama;
  final List<Map<String, Object?>> daftar;
  const _SheetPilihEkstra({required this.produkNama, required this.daftar});

  @override
  State<_SheetPilihEkstra> createState() => _SheetPilihEkstraState();
}

class _SheetPilihEkstraState extends State<_SheetPilihEkstra> {
  final Set<int> _terpilih = {};

  void _toggle(int id) {
    setState(() {
      if (!_terpilih.remove(id)) _terpilih.add(id);
    });
  }

  void _konfirmasi() {
    final hasil =
        widget.daftar.where((b) => _terpilih.contains(b['id'] as int)).map((b) {
      return ItemEkstra(
        id: b['id'] as int,
        kode: (b['kode'] ?? '') as String,
        nama: (b['nama'] ?? '') as String,
        harga: (b['harga_jual'] as num?)?.toDouble() ?? 0,
      );
    }).toList();
    Navigator.of(context).pop(hasil);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Row(
                  children: [
                    Icon(Icons.add_circle_outline,
                        size: 18, color: AppColors.textPrimaryOf(context)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Pilih Ekstra -- ${widget.produkNama}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppColors.textPrimaryOf(context),
                              fontSize: 15,
                              fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: widget.daftar.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                            'Tidak ada pilihan ekstra tersedia (mungkin belum tersinkron -- coba Muat Ulang katalog).',
                            style: TextStyle(
                                color: AppColors.textSecondaryOf(context))),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: widget.daftar.length,
                        itemBuilder: (context, i) {
                          final b = widget.daftar[i];
                          final id = b['id'] as int;
                          final harga =
                              (b['harga_jual'] as num?)?.toDouble() ?? 0;
                          return CheckboxListTile(
                            value: _terpilih.contains(id),
                            onChanged: (_) => _toggle(id),
                            title: Text('${b['nama'] ?? ''}'),
                            secondary: Text('+${_formatRupiah.format(harga)}',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary)),
                            controlAffinity: ListTileControlAffinity.leading,
                            dense: true,
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _konfirmasi,
                    style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    child: const Text('Tambahkan ke Keranjang'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
