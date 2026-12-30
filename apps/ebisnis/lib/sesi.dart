import 'package:flutter/foundation.dart';
import 'models.dart';

/// Data toko/kasir yang sedang login -- diisi sekali sesudah aksi "konfigurasi"
/// dipanggil (lihat KasirScreen.initState), dipakai layar-layar berikutnya
/// tanpa perlu meminta ulang ke server (pajak, nama toko, daftar cara bayar).
class Sesi {
  Sesi._();
  static final Sesi instance = Sesi._();

  /// Notifier yang dinaikkan setiap kali daftar atau pengaturan `Cara Pembayaran`
  /// disimpan/dihapus di menu Master Data -> Cara Pembayaran, sehingga layar
  /// `Kasir/POS` (`PanelKeranjang`) yang sedang terbuka di tab lain langsung
  /// menyegarkan daftar metode pembayarannya secara otomatis tanpa perlu
  /// menekan tombol "Muat Ulang" secara manual.
  final ValueNotifier<int> revisiCaraBayar = ValueNotifier<int>(0);

  /// Notifier yang dinaikkan setiap kali `terapkanKonfig` selesai memperbarui
  /// hak akses menu ([aksesMenu], [crudPos], [isAdmin], [supervisorPedagang]),
  /// sehingga sidebar (`_AppSidebar`) dan drawer (`AppDrawer`) langsung
  /// merender ulang daftar menu tanpa mengharuskan pengguna keluar-masuk akun.
  final ValueNotifier<int> revisiKonfig = ValueNotifier<int>(0);

  /// Tenant (usaha) aktif pada perangkat ini — bagian PUBLIKNYA saja.
  ///
  /// Kosong bila pengguna tidak bernaung pada tenant mana pun; itu keadaan
  /// seluruh pengguna hari ini, dan bilah atas tidak menampilkan apa-apa untuk
  /// mereka. Nama schema TIDAK pernah sampai ke sini (§4.7).
  int? tenantId;
  String tenantKode = '';
  String tenantNama = '';

  /// Buang jejak tenant dari memori — dipanggil saat keluar akun.
  void bersihkanTenant() {
    tenantId = null;
    tenantKode = '';
    tenantNama = '';
  }

  /// Bersihkan konteks toko aktif & filter lintas-toko saat keluar akun agar
  /// login berikutnya tidak mewarisi pilihan toko dari sesi sebelumnya.
  void bersihkanSesiToko() {
    tokoNama = '';
    tokoAlamat = '';
    tokoTelp = '';
    tokoId = null;
    tokoFilter = null;
    multiToko = false;
    bolehSemuaToko = false;
    daftarToko = [];
    daftarTokoFilter = const [];
    unitLaundry = false;
    modeLaundryTanpaHarga = false;
    laundryBatasAmbilHari = 1;
  }

  String tokoNama = '';
  String tokoAlamat = '';
  String tokoTelp = '';
  int? tokoId;
  bool unitLaundry = false;
  bool modeLaundryTanpaHarga = false;
  int laundryBatasAmbilHari = 1;
  String userId = '';
  String userNama = '';

  String get labelKasirAktif {
    final n = userNama.trim();
    return n.isNotEmpty ? n : userId;
  }
  double pajakPersen = 0;
  List<CaraBayar> caraBayar = [];
  String pesanTerimaKasih = '';
  List<String> alasanTahan = [];
  bool wajibSesiKas = false;
  bool bolehTransaksiStokHabis = false;

  /// Sakelar per toko "Cetak Logo & Barcode di Struk". false = struk murni
  /// teks untuk printer dot-matrix (logo raster & barcode GS k dilewati, nomor
  /// nota dicetak tebal). Default true agar printer thermal tidak berubah.
  bool cetakLogoStruk = true;

  /// Hak mengubah harga pada toko aktif (kebijakan per toko di Konfigurasi >
  /// Profil Toko). Default true supaya toko yang belum mengatur -- dan server
  /// versi lama yang belum mengirim field ini -- berperilaku seperti sebelumnya.
  bool bolehUbahHarga = true;
  String pesanTidakBolehUbahHarga =
      'Anda tidak boleh mengubah harga karena tidak diberikan akses.';
  bool tokoDemo = false;
  bool dataSampleEbisnis = false;
  bool isAdmin = false;
  bool supervisorPedagang = false;

  /// Fitur "Topup" (tab Pelanggan) -- padanan `Tbmrole.bolehEntryTopup` JSP,
  /// gerbang SENDIRI (bukan turunan `bolehKelola`) krn di JSP kasir non-
  /// supervisor pun BISA diberi hak ini secara granular per-role, terpisah
  /// dari hak kelola CRUD member. Server tetap menegakkan gerbang sungguhan
  /// di `KantinHelper.topupSaldo/depositUbah/depositHapus` -- ini murni UI.
  bool bolehEntryTopup = false;

  /// Hak mencatat cicilan/pelunasan piutang member. Server baru mengirim
  /// capability ini secara eksplisit; server lama memakai hak finansial manual
  /// [bolehEntryTopup] yang sama agar pembaruan klien tetap kompatibel.
  bool bolehEntryPelunasanPiutang = false;
  bool bolehVerifikasiLimitMember = false;
  bool bolehHapusPesanan = false;

  /// Multi-toko (spec: akun boleh akses lebih dari satu toko, dipilih via
  /// `Tbmrole.tokoAksesJson`) -- `konfigurasi` sudah lama mengembalikan
  /// `multiToko`/`daftarToko`/`tokoAktifId`, hanya klien yang belum pernah
  /// menampilkan pemilihnya. `daftarToko`: List of {id, nama}.
  bool multiToko = false;

  /// ── Filter toko lintas-toko (izin Tbmrole "Boleh melihat seluruh toko") ──
  /// [bolehSemuaToko] berasal dari server (aksi `toko_filter_list`), TIDAK
  /// disimpulkan di klien. [tokoFilter] null berarti "Semua Toko"; nilainya
  /// disisipkan ke payload Dashboard/Laporan oleh ApiClient.
  bool bolehSemuaToko = false;
  int? tokoFilter;
  List<Map<String, dynamic>> daftarTokoFilter = const [];

  String get namaTokoFilter {
    if (tokoFilter == null) return 'Semua Toko';
    for (final t in daftarTokoFilter) {
      if (t['id'] == tokoFilter) return '${t['nama'] ?? ''}';
    }
    return tokoNama;
  }

  /// Toko yang sedang DITUJU oleh layar yang mengurus SATU toko (mis. Profil
  /// Toko), berbeda dari [tokoFilter] yang hanya menyempitkan laporan.
  ///
  /// Urutannya penting. Kotak toko di kiri atas menampilkan [namaTokoFilter]
  /// bagi pengguna berizin lintas toko, jadi toko yang TERBACA di layar adalah
  /// [tokoFilter]. Kalau layar diam-diam memakai [tokoId], yang tersunting
  /// bukan toko yang tertulis di depan mata pengguna -- kesalahan yang paling
  /// mahal justru karena tidak memunculkan galat apa pun. [tokoId] dipakai
  /// sebagai cadangan untuk akun yang memang terikat ke satu toko.
  int? get idTokoTerpilih => tokoFilter ?? tokoId;

  List<Map<String, dynamic>> daftarToko = [];

  /// Flag per-menu dari `konfigurasi.aksesMenu` (server, Tbmrole.ebisnisMenu) --
  /// mengontrol VISIBILITAS menu di drawer/sidebar (padanan akses-menu.js
  /// Electron). Ini murni UX; gerbang SEBENARNYA tetap ditegakkan server-side
  /// di tiap aksi. Kunci hilang = boleh (sama seperti default server `true`).
  Map<String, bool> aksesMenu = {};
  bool bolehMenu(String kunci) => isAdmin || (aksesMenu[kunci] ?? true);

  /// CRUD granular POS biasa. Kunci/aksi lama yang belum dikirim server
  /// tetap mengikuti kompatibilitas lama (boleh), sementara server selalu
  /// menjadi gerbang keamanan yang sebenarnya.
  Map<String, Map<String, bool>> crudPos = {};
  bool bolehAksiPos(String kunci, String aksi) =>
      bolehKelola || (crudPos[kunci]?[aksi] ?? true);

  /// Gerbang menu KUNCI VARIAN BARU (apotik_/emedik_/kunci fail-closed lain di
  /// `aksesMenu`) -- KEBALIKAN [bolehMenu]: kunci hilang = TIDAK boleh.
  /// Padanan server: `EbisnisMenuKatalog.KUNCI_DEFAULT_NONAKTIF` (PosApi selalu
  /// mengirim kunci itu eksplisit; `?? false` di sini menjaga sisi klien bila
  /// server LAMA belum mengirimnya -- jangan pernah pakai [bolehMenu] untuk
  /// kunci varian baru). Admin selalu boleh.
  bool bolehMenuVarianBaru(String kunci) =>
      isAdmin || (aksesMenu[kunci] ?? false);

  // ---------------------------------------------------------------------------
  // Konteks aktor varian "eBisnis Inventory & Sales" -- dari blok ADITIF
  // `konfigurasi.aktorInventorySales` (server: EbisnisActorContextResolver,
  // fail-closed). Kosong/POS_LAINNYA utk akun POS biasa; klien varian lama
  // tidak pernah membaca field-field ini.
  // ---------------------------------------------------------------------------
  String actorType = '';
  String activeRoleId = '';
  List<String> roleIds = [];
  int? salesId;
  String salesKode = '';
  String salesNama = '';
  int? currentTripId;
  List<String> featureProfile = [];
  Map<String, bool> menuInventorySales = {};

  bool get isPemilikSalesInventory => actorType == 'PEMILIK_SALES_INVENTORY';
  bool get isSalesKeliling => actorType == 'SALES_KELILING';
  bool get isAktorInventorySales =>
      featureProfile.contains('inventory_sales') || isAdmin;

  /// Visibilitas menu varian Inventory & Sales -- BERBEDA dari [bolehMenu]:
  /// kunci hilang = TIDAK boleh (fail-closed, paritas default server
  /// `EbisnisMenuKatalog.KUNCI_DEFAULT_NONAKTIF`). Admin selalu boleh.
  bool bolehMenuIs(String kunci) =>
      isAdmin || (menuInventorySales[kunci] ?? false);

  /// Aksi granular varian IS (create/update/delete/approve/reject) -- murni
  /// gating tombol; server tetap menegakkan lewat ctx.bolehAksi. Fail-closed.
  Map<String, Map<String, bool>> crudInventorySales = {};
  bool bolehAksiIs(String kunci, String aksi) =>
      isAdmin || (crudInventorySales[kunci]?[aksi] ?? false);

  /// Boleh mengelola (ubah/hapus/batal) -- padanan gerbang client-side yang
  /// sudah dipakai Electron/Android existing utk sembunyikan tombol destruktif
  /// dari kasir biasa (server TETAP menegakkan gerbang sungguhan di tiap aksi,
  /// ini hanya UI, lihat JavaDoc bolehSupervisorAtauAdmin di PosApi.java).
  bool get bolehKelola => isAdmin || supervisorPedagang;

  /// Boleh mencatat / menyunting Faktur Kulakan (Harga Beli) dan mengubah harga
  /// beli saat Entri Faktur. Admin global, Supervisor toko, pemegang hak akses
  /// CRUD `kulakan` (`create`/`update`), atau pemegang `bolehUbahHarga` berhak
  /// penuh melakukan Entri Faktur dan mengisi Harga Beli Satuan.
  bool get bolehEntriKulakan =>
      bolehKelola ||
      bolehAksiPos('kulakan', 'create') ||
      bolehAksiPos('kulakan', 'update');

  bool get bolehUbahHargaKulakan =>
      bolehUbahHarga ||
      bolehKelola ||
      bolehAksiPos('harga', 'update') ||
      bolehAksiPos('harga', 'create') ||
      bolehAksiPos('kulakan', 'create') ||
      bolehAksiPos('kulakan', 'update');

  bool get bolehDataSample => isAdmin && tokoDemo && dataSampleEbisnis;

  /// Daftar shortcut menu utama & laporan vital yang telah difilter sesuai hak
  /// akses pengguna dari aksi `konfigurasi` / `shortcut_menu_list`.
  List<Map<String, dynamic>> shortcutMenu = [];

  /// Hak mengelola daftar shortcut menu utama (Admin / Supervisor).
  bool bolehKelolaShortcut = false;

  /// Identifier role utama pengguna (`Tbmrole.roleId`, primary key String sesuai
  /// ATURAN MUTLAK 4A) dan nama tampilannya (`Tbmrole.roleName`) untuk isolasi
  /// cache serta tampilan Menu Utama Shortcut per jenis pengguna.
  String userRoleId = '';
  String userRoleName = '';

  /// Terapkan balasan aksi `konfigurasi` ke sesi ini -- SATU titik pemetaan
  /// (dulu inline di `KasirScreen._terapkanKonfig`; dipindah ke sini saat
  /// varian Inventory & Sales butuh memuat konfigurasi dari landing sendiri
  /// tanpa lewat KasirScreen). Pemanggil multi-toko tetap wajib membungkusnya
  /// dgn guard toko-per-perangkat (lihat KasirScreen
  /// `_terapkanKonfigDenganGuardToko`).
  void terapkanKonfig(Map<String, dynamic> konfig) {
    tokoNama = (konfig['tokoNama'] ?? '') as String;
    // Alamat toko untuk kop struk: utamakan `tokoAlamat` yang sudah komposit;
    // bila server hanya mengirim bagian-bagiannya (tokoAlamat kosong tetapi
    // tokoKota/tokoKodePos ada), susun sendiri supaya struk tetap mencetak
    // alamat. Server (PosApi konfigurasi) mengirim keempat field ini.
    final alamatDariServer = '${konfig['tokoAlamat'] ?? konfig['alamat'] ?? ''}'
        .trim();
    if (alamatDariServer.isNotEmpty) {
      tokoAlamat = alamatDariServer;
    } else {
      final kota = '${konfig['tokoKota'] ?? ''}'.trim();
      final kodePos = '${konfig['tokoKodePos'] ?? ''}'.trim();
      tokoAlamat = [if (kota.isNotEmpty) kota, if (kodePos.isNotEmpty) kodePos]
          .join(', ');
    }
    tokoTelp =
        '${konfig['tokoTelp'] ?? konfig['telp'] ?? konfig['picHp'] ?? konfig['kontak'] ?? ''}'
            .trim();
    tokoId = konfig['tokoId'] as int?;
    userId = (konfig['userId'] ?? '') as String;
    final namaKonfig =
        '${konfig['userNama'] ?? konfig['kasirNama'] ?? ''}'.trim();
    if (namaKonfig.isNotEmpty) {
      userNama = namaKonfig;
    }
    pajakPersen = (konfig['pajakPersen'] as num?)?.toDouble() ?? 0;
    pesanTerimaKasih = (konfig['pesanTerimaKasih'] ?? '') as String;
    alasanTahan = ((konfig['alasanTahan'] as List?) ?? [])
        .map((e) => '$e'.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    wajibSesiKas = konfig['wajibSesiKas'] == true;
    bolehTransaksiStokHabis = konfig['bolehTransaksiStokHabis'] == true;
    cetakLogoStruk = konfig['cetakLogoStruk'] != false;
    bolehUbahHarga = konfig['bolehUbahHarga'] != false;
    final pesanHarga = '${konfig['pesanTidakBolehUbahHarga'] ?? ''}'.trim();
    if (pesanHarga.isNotEmpty) pesanTidakBolehUbahHarga = pesanHarga;
    tokoDemo = konfig['tokoDemo'] == true;
    dataSampleEbisnis = konfig['dataSampleEbisnis'] == true;
    isAdmin = konfig['isAdmin'] == true;
    supervisorPedagang = konfig['supervisorPedagang'] == true;
    bolehEntryTopup = konfig['bolehEntryTopup'] == true;
    bolehEntryPelunasanPiutang = konfig['bolehEntryPelunasanPiutang'] == true ||
        (!konfig.containsKey('bolehEntryPelunasanPiutang') && bolehEntryTopup);
    bolehVerifikasiLimitMember = konfig['bolehVerifikasiLimitMember'] == true;
    bolehHapusPesanan = konfig['bolehHapusPesanan'] == true || bolehKelola;
    caraBayar = ((konfig['caraBayar'] as List?) ?? [])
        .map((e) => CaraBayar.fromJson(e as Map<String, dynamic>))
        .toList();
    aksesMenu = ((konfig['aksesMenu'] as Map<String, dynamic>?) ?? {})
        .map((k, v) => MapEntry(k, v == true));
    final crudPosRaw = konfig['aksesMenuCrud'];
    crudPos = crudPosRaw is Map<String, dynamic>
        ? crudPosRaw.map((k, v) => MapEntry(
            k,
            v is Map<String, dynamic>
                ? v.map((aksi, nilai) => MapEntry(aksi, nilai == true))
                : <String, bool>{}))
        : {};
    multiToko = konfig['multiToko'] == true;
    daftarToko =
        ((konfig['daftarToko'] as List?) ?? []).cast<Map<String, dynamic>>();
    if (tokoId == null && daftarToko.isNotEmpty) {
      final pertama = daftarToko.first;
      final idPertama = (pertama['id'] as num?)?.toInt();
      if (idPertama != null && idPertama > 0) {
        tokoId = idPertama;
        if (tokoNama.trim().isEmpty) {
          tokoNama = '${pertama['nama'] ?? ''}'.trim();
        }
      }
    }
    if (tokoId != null) {
      if (!bolehSemuaToko) {
        tokoFilter = tokoId;
      } else {
        tokoFilter ??= tokoId;
      }
    }
    shortcutMenu = ((konfig['shortcutMenu'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    bolehKelolaShortcut =
        konfig['bolehKelolaShortcut'] == true || isAdmin || supervisorPedagang;
    userRoleId = '${konfig['userRoleId'] ?? ''}'.trim();
    userRoleName = '${konfig['userRoleName'] ?? ''}'.trim();
    unitLaundry = konfig['unitLaundry'] == true ||
        tokoNama.toLowerCase().contains('laundry');
    modeLaundryTanpaHarga = konfig['modeLaundryTanpaHarga'] == true ||
        (unitLaundry && konfig['modeLaundryTanpaHarga'] != false);
    laundryBatasAmbilHari =
        (konfig['laundryBatasAmbilHari'] as num?)?.toInt() ?? 1;
    _terapkanAktor(konfig['aktorInventorySales']);
    if (userRoleId.isEmpty && activeRoleId.isNotEmpty) {
      userRoleId = activeRoleId;
    }
    revisiKonfig.value++;
  }

  void _terapkanAktor(dynamic aktorRaw) {
    final aktor = aktorRaw is Map<String, dynamic> ? aktorRaw : null;
    if (aktor == null) {
      // Server lama tanpa blok aktor (belum di-deploy) -- biarkan default POS.
      actorType = '';
      return;
    }
    actorType = (aktor['actorType'] ?? '') as String;
    activeRoleId = '${aktor['activeRoleId'] ?? ''}';
    roleIds = ((aktor['roleIds'] as List?) ?? []).map((e) => '$e').toList();
    salesId =
        aktor['salesId'] is num ? (aktor['salesId'] as num).toInt() : null;
    salesKode = (aktor['salesKode'] ?? '') as String;
    salesNama = (aktor['salesNama'] ?? '') as String;
    currentTripId = aktor['currentTripId'] is num
        ? (aktor['currentTripId'] as num).toInt()
        : null;
    featureProfile =
        ((aktor['featureProfile'] as List?) ?? []).map((e) => '$e').toList();
    final izin = aktor['permissions'];
    final menuIs = izin is Map<String, dynamic> ? izin['menu'] : null;
    menuInventorySales = menuIs is Map<String, dynamic>
        ? menuIs.map((k, v) => MapEntry(k, v == true))
        : {};
    final crudIs = izin is Map<String, dynamic> ? izin['crud'] : null;
    crudInventorySales = crudIs is Map<String, dynamic>
        ? crudIs.map((k, v) => MapEntry(
            k,
            v is Map<String, dynamic>
                ? v.map((ak, av) => MapEntry(ak, av == true))
                : <String, bool>{}))
        : {};
  }

  void reset() {
    tokoNama = '';
    tokoAlamat = '';
    tokoTelp = '';
    tokoId = null;
    userId = '';
    userNama = '';
    pajakPersen = 0;
    caraBayar = [];
    pesanTerimaKasih = '';
    alasanTahan = [];
    wajibSesiKas = false;
    bolehTransaksiStokHabis = false;
    cetakLogoStruk = true;
    bolehUbahHarga = true;
    tokoDemo = false;
    dataSampleEbisnis = false;
    isAdmin = false;
    supervisorPedagang = false;
    bolehHapusPesanan = false;
    bolehEntryTopup = false;
    bolehEntryPelunasanPiutang = false;
    bolehVerifikasiLimitMember = false;
    aksesMenu = {};
    crudPos = {};
    multiToko = false;
    daftarToko = [];
    shortcutMenu = [];
    bolehKelolaShortcut = false;
    actorType = '';
    activeRoleId = '';
    roleIds = [];
    salesId = null;
    salesKode = '';
    salesNama = '';
    currentTripId = null;
    featureProfile = [];
    menuInventorySales = {};
    crudInventorySales = {};
    unitLaundry = false;
    modeLaundryTanpaHarga = false;
    laundryBatasAmbilHari = 1;
  }
}
