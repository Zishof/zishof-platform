import 'package:flutter/widgets.dart';

import 'app_variant.dart';
import 'screens/inventory_sales/beranda_is_screen.dart';
import 'screens/apotik/beranda_apotik_screen.dart';
import 'screens/mitrainap/beranda_mitrainap_screen.dart';
import 'sesi.dart';
import 'widgets/app_shell.dart';

/// Grup fitur yang bisa diaktifkan per produk -- gerbang level VARIAN (bukan
/// pengganti hak akses per-role: server tetap satu-satunya sumber kebenaran
/// izin lewat `Sesi.aksesMenu`/`aktorInventorySales`; grup fitur hanya
/// menentukan permukaan mana yang DIRAKIT ke dalam binary/menu varian ini).
class FiturGrup {
  FiturGrup._();

  static const pos = 'pos';
  static const inventorySales = 'inventory_sales';
  static const apotik = 'apotik';
  static const emedik = 'emedik';
  static const dapur = 'dapur';
  static const mitrainap = 'mitrainap';
}

/// <h3>Profil produk -- SATU deskriptor per varian build (PERINTAH_MASTER Â§4.1).</h3>
///
/// Menggantikan pola "if (AppVariant.isX)" yang tersebar: layar/menu bertanya ke
/// profil ini ([aktif]), bukan mengecek varian sendiri-sendiri. Konstanta
/// branding compile-time tetap hidup di [AppVariant] (dibutuhkan konteks const
/// + variant.cmake Windows); profil ini adalah lapisan RUNTIME di atasnya:
/// entrypoint (`main.dart` / `main_inventory_sales.dart`) memilih profil
/// eksplisit lewat `bootstrap(profil)`, dan keduanya WAJIB konsisten (dijaga
/// [cocokDenganDartDefine] -- build salah kombinasi langsung ketahuan di log).
class AppProductProfile {
  final String kode;
  final String namaAplikasi;
  final String namaSidebar;
  final String updateAssetKeyword;
  final String logoAsset;
  final Set<String> fiturGrup;

  const AppProductProfile._({
    required this.kode,
    required this.namaAplikasi,
    required this.namaSidebar,
    required this.updateAssetKeyword,
    required this.logoAsset,
    required this.fiturGrup,
  });

  const AppProductProfile.ebisnis()
      : this._(
          kode: 'ebisnis',
          namaAplikasi: 'eBisnis',
          namaSidebar: 'eBisnis POS',
          updateAssetKeyword: 'ebisnis',
          logoAsset: 'assets/images/ebisnis/icon.png',
          fiturGrup: const {FiturGrup.pos},
        );

  const AppProductProfile.alBahjah()
      : this._(
          kode: 'albahjah',
          namaAplikasi: 'Al-Bahjah POS',
          namaSidebar: 'Al-Bahjah POS',
          updateAssetKeyword: 'albahjah',
          logoAsset: 'assets/images/albahjah/icon.png',
          fiturGrup: const {FiturGrup.pos},
        );

  const AppProductProfile.nahl()
      : this._(
          kode: 'nahl',
          namaAplikasi: 'TokoQu Al-Bahjah An Nahl',
          namaSidebar: 'TokoQu An Nahl',
          updateAssetKeyword: 'nahl',
          logoAsset: 'assets/images/nahl/icon.png',
          fiturGrup: const {FiturGrup.pos},
        );

  /// Profil POS Pondok Pesantren Mabda Al-Bahjah Bogor: satu binary untuk
  /// TokoQu (ritel), KantinQu (kantin), DAN Apotik/Poskestren. Server:
  /// mabda-bogor.albahjah.or.id/mabda.
  ///
  /// Sejak 25-12-2026 varian ini memuat [FiturGrup.apotik] juga, supaya
  /// penyerahan obat Poskestren tetap berjalan local-first (offline-first)
  /// seperti POS unit usaha -- bukan hanya lewat layar web. Yang membedakan
  /// tampilan tetap hak akses role di server (`Tbmrole`): role apotik melihat
  /// menu apotik_*, role kasir melihat menu POS. Beranda utama sengaja TETAP
  /// POS (lihat [buatLayarAwal]) agar kasir kantin tidak mendarat di beranda
  /// apotik.
  const AppProductProfile.mabda()
      : this._(
          kode: 'mabda',
          namaAplikasi: 'Unit Usaha Al-Bahjah Bogor',
          namaSidebar: 'Unit Usaha Al-Bahjah',
          updateAssetKeyword: 'mabda',
          logoAsset: 'assets/images/mabda/icon.png',
          fiturGrup: const {
            FiturGrup.pos,
            FiturGrup.apotik,
            FiturGrup.emedik,
            FiturGrup.dapur,
          },
        );

  const AppProductProfile.inventorySales()
      : this._(
          kode: 'inventory_sales',
          namaAplikasi: 'eBisnis Inventory & Sales',
          namaSidebar: 'Inventory & Sales',
          updateAssetKeyword: 'inventorysales',
          logoAsset: 'assets/images/inventory_sales/icon.png',
          fiturGrup: const {FiturGrup.pos, FiturGrup.inventorySales},
        );

  const AppProductProfile.abChicken()
      : this._(
          kode: 'abchicken',
          namaAplikasi: 'dkb',
          namaSidebar: 'dkb',
          updateAssetKeyword: 'dkb',
          logoAsset: 'assets/images/abchicken/icon.png',
          fiturGrup: const {FiturGrup.pos, FiturGrup.inventorySales},
        );

  /// Varian "POS Apotik" (eFarmasi, JALAN 1: backend Java AIS + modul SIRS).
  /// FiturGrup.pos ikut dirakit: cangkang/menu POS existing tetap berfungsi
  /// untuk Admin -- role "apotik" hasil seed server memang mematikan seluruh
  /// menu POS lama lewat aksesMenu (fail-closed), jadi kasir apotek TIDAK
  /// melihatnya walau dirakit.
  const AppProductProfile.apotik()
      : this._(
          kode: 'apotik',
          namaAplikasi: 'eBisnis POS Apotik',
          namaSidebar: 'POS Apotik',
          updateAssetKeyword: 'apotik',
          logoAsset: 'assets/images/apotik/icon.png',
          fiturGrup: const {FiturGrup.pos, FiturGrup.apotik},
        );

  /// Varian "POS eMedik" -- SATU build yang memuat fitur apotik SEKALIGUS
  /// emedik: yang membedakan pengguna adalah Tbmrole di server (role apotik
  /// melihat apotik_*, role ber-emedic melihat emedik_*; seed LANGKAH 1.5),
  /// bukan binary terpisah. Server bawaan dev.ecampus.id/ecampus
  /// (AppSetting.baseUrlHost) -- layar Pengaturan Server dilewati saat
  /// instal pertama, tetap bisa diubah lewat "Ubah Alamat Server".
  const AppProductProfile.emedik()
      : this._(
          kode: 'emedik',
          namaAplikasi: 'eBisnis POS eMedik',
          namaSidebar: 'POS eMedik',
          updateAssetKeyword: 'emedik',
          logoAsset: 'assets/images/emedik/icon.png',
          fiturGrup: const {FiturGrup.pos, FiturGrup.apotik, FiturGrup.emedik},
        );

  /// Varian "MitraInap" -- admin hotel/penginapan (MVP LANGKAH 3; backend
  /// aksi hotel_* / HotelApiHelper). FiturGrup.pos ikut dirakit mengikuti
  /// preseden apotik: cangkang POS tetap tersedia utk Admin, sedangkan role
  /// hotel hasil seed mematikan menu POS lama lewat aksesMenu (fail-closed).
  /// Ikon masih menumpang aset ebisnis -- aset khusus menyusul; JANGAN
  /// menunjuk path aset yang belum ada (crash load gambar).
  /// Varian "eKantin Petra" -- kantin Universitas Kristen Petra (Direktorat
  /// Pengembangan Usaha Sosial). Fiturnya sama dgn POS eBisnis; yang berbeda
  /// hanya identitas, aset, server bawaan (kantinpcu.ecampus.id/petra), dan
  /// tata letak layar Masuk.
  const AppProductProfile.petra()
      : this._(
          kode: 'petra',
          namaAplikasi: 'eKantin Petra',
          namaSidebar: 'eKantin Petra',
          updateAssetKeyword: 'petra',
          logoAsset: 'assets/images/petra/icon.png',
          fiturGrup: const {FiturGrup.pos},
        );

  const AppProductProfile.mitrainap()
      : this._(
          kode: 'mitrainap',
          namaAplikasi: 'MitraInap',
          namaSidebar: 'MitraInap',
          updateAssetKeyword: 'mitrainap',
          logoAsset: 'assets/images/ebisnis/icon.png',
          fiturGrup: const {FiturGrup.pos, FiturGrup.mitrainap},
        );

  /// Varian "Frozen Food" (Sarimpi Jaya Frozen) -- POS frozen food untuk tenant
  /// sarimpijaya. Server bawaan https://sarimpijaya.ebisnis.id/ebisnis.
  const AppProductProfile.frozenFood()
      : this._(
          kode: 'frozenfood',
          namaAplikasi: 'Sarimpi Jaya Frozen POS',
          namaSidebar: 'Sarimpi Jaya Frozen',
          updateAssetKeyword: 'frozenfood',
          logoAsset: 'assets/images/frozenfood/icon.png',
          fiturGrup: const {FiturGrup.pos},
        );

  /// Profil yang cocok dgn `--dart-define=EBISNIS_VARIANT` build ini -- dipakai
  /// `main.dart` (entrypoint default melayani ebisnis & albahjah sekaligus).
  factory AppProductProfile.dariDartDefine() {
    if (AppVariant.isAlBahjah) return const AppProductProfile.alBahjah();
    if (AppVariant.isNahl) return const AppProductProfile.nahl();
    if (AppVariant.isMabda) return const AppProductProfile.mabda();
    if (AppVariant.isInventorySales) {
      return const AppProductProfile.inventorySales();
    }
    if (AppVariant.isAbChicken) return const AppProductProfile.abChicken();
    if (AppVariant.isApotik) return const AppProductProfile.apotik();
    if (AppVariant.isEmedik) return const AppProductProfile.emedik();
    if (AppVariant.isMitraInap) return const AppProductProfile.mitrainap();
    if (AppVariant.isPetra) return const AppProductProfile.petra();
    if (AppVariant.isFrozenFood) return const AppProductProfile.frozenFood();
    return const AppProductProfile.ebisnis();
  }

  /// Profil aktif proses ini -- di-set SEKALI oleh `bootstrap()` sebelum
  /// `runApp`. Default aman = profil dart-define (identik utk semua alur
  /// normal; berbeda hanya bila entrypoint & dart-define tak konsisten).
  static AppProductProfile aktif = AppProductProfile.dariDartDefine();

  bool get isInventorySales => fiturGrup.contains(FiturGrup.inventorySales);

  bool get isAbChicken => kode == 'abchicken';

  bool get isApotik => fiturGrup.contains(FiturGrup.apotik);

  bool get isEmedik => fiturGrup.contains(FiturGrup.emedik);

  bool get isDapur => fiturGrup.contains(FiturGrup.dapur);

  bool get isMitraInap => fiturGrup.contains(FiturGrup.mitrainap);
  bool get isFrozenFood => kode == 'frozenfood';

  /// Prefix tag rilis GitHub utk update-checker VARIAN yg punya rilis bertag
  /// khusus. Al-Bahjah dan Nahl WAJIB berbeda kanal karena nama paket Nahl
  /// juga mengandung kata "Al-Bahjah". null hanya utk varian yg masih
  /// menumpang rilis `v*` utama. Dikunci by [kode], BUKAN isApotik --
  /// profil emedik memuat fitur apotik (isApotik==true) tapi rilisnya `emedik-`.
  String? get tagRilisPrefix {
    if (kode == 'albahjah') return 'albahjah-';
    if (kode == 'emedik') return 'emedik-';
    if (kode == 'apotik') return 'apotik-';
    if (kode == 'inventory_sales') return 'inventory-sales-';
    // Belum ada rilis bertag mitrainap-* -- prefix khusus justru PENGAMAN:
    // updater tidak akan menarik rilis `v*` ebisnis ke instalasi MitraInap.
    if (kode == 'mitrainap') return 'mitrainap-';
    if (kode == 'petra') return 'petra-';
    if (kode == 'frozenfood') return 'frozenfood-';
    if (kode == 'nahl') return 'nahl-';
    if (kode == 'mabda') return 'mabda-';
    if (kode == 'abchicken') return 'dkb-';
    // eBisnis memakai kanal rilis utama `v*`. Prefix eksplisit diperlukan
    // supaya checker tidak membaca `releases/latest` yang dapat menunjuk rilis
    // Al-Bahjah/Nahl/Apotik terbaru dan menutupi pembaruan eBisnis.
    if (kode == 'ebisnis') return 'v';
    return null;
  }

  bool cocokDenganDartDefine() =>
      kode == AppProductProfile.dariDartDefine().kode;

  /// Layar pertama setelah login sukses, buka kunci sesi, atau startup dengan
  /// token aktif.
  ///
  /// Untuk varian POS (`ebisnis`, `albahjah`, `nahl`, `petra`, `frozenfood`),
  /// penentuan layar awal menghormati hak akses peran pengguna:
  /// - Jika pengguna memiliki hak akses ke menu Kasir (`bolehMenu('kasir')`),
  ///   layar awal adalah `KasirScreen`.
  /// - Jika pengguna TIDAK memiliki hak akses ke Kasir (misalnya Finance
  ///   Accounting / Admin Toko / Manajemen), layar awal diarahkan langsung ke
  ///   halaman **Dashboard** (`RingkasanScreen` / `MenuEBisnis.ringkasan`)
  ///   melalui [layarAwalPosSesuaiHakAkses].
  Widget buatLayarAwal() {
    // dkb memakai struktur menu & alur yang SAMA dengan albahjah (permintaan
    // pemilik produk 16-12-2026). Bedanya hanya satu: akun pengelola (admin /
    // supervisor) langsung mendarat di Dashboard, sedangkan kasir murni
    // langsung di Kasir/POS -- lihat [layarAwalDkbSesuaiPeran].
    if (isAbChicken) {
      return layarAwalDkbSesuaiPeran();
    }
    if (isInventorySales) {
      return const BerandaInventorySalesScreen();
    }
    if ((isApotik || isEmedik) && kode != 'mabda') {
      // Beranda yang SAMA melayani apotik & emedik: kedua grup chip menu
      // dirender dari aksesMenu server, jadi role-lah yang membedakan
      // tampilan -- bukan binary (judul ikut namaSidebar profil).
      //
      // PENGECUALIAN mabda: profil ini memuat fitur apotik TAPI tetap
      // beranda POS, karena satu binary dipakai bersama kasir kantin/tokoqu
      // dan petugas poskestren. Menu apotik dirakit dari hak akses role.
      return const BerandaApotikScreen();
    }
    if (isMitraInap) {
      return const BerandaMitraInapScreen();
    }
    return layarAwalPosSesuaiHakAkses();
  }

  /// Gerbang menu level-varian (dipanggil `bolehTampilMenu` app_shell) --
  /// kunci menu khusus satu varian tidak pernah dirakit ke varian lain.
  bool bolehMenuVarian(String kunciMenuVarian) {
    if (kunciMenuVarian == FiturGrup.inventorySales ||
        kunciMenuVarian == FiturGrup.apotik ||
        kunciMenuVarian == FiturGrup.emedik ||
        kunciMenuVarian == FiturGrup.dapur ||
        kunciMenuVarian == FiturGrup.mitrainap) {
      return fiturGrup.contains(kunciMenuVarian);
    }
    return true;
  }

  /// Label menu yang berbeda makna antar varian (mis. "Anggota / Member" POS =
  /// "Customer" pada Inventory & Sales) -- SATU titik alih-bahasa, bukan
  /// if-variant tersebar di registry menu.
  String labelMenu(String labelPos) {
    if (!isInventorySales) return labelPos;
    switch (labelPos) {
      case 'Customer / Anggota':
      case 'Anggota':
        return 'Customer';
      case 'Kulakan':
        return 'Pembelian Supplier';
      default:
        return labelPos;
    }
  }

  /// Subjudul konteks aktor utk header/landing (dibaca dari [Sesi] yang sudah
  /// diisi aksi `konfigurasi` -- lihat `Sesi.terapkanKonfig`).
  String deskripsiAktor() {
    switch (Sesi.instance.actorType) {
      case 'ADMIN':
        return 'Admin (akses penuh)';
      case 'PEMILIK_SALES_INVENTORY':
        return 'Pemilik Sales / Inventory';
      case 'SALES_KELILING':
        return Sesi.instance.salesNama.isEmpty
            ? 'Sales Keliling'
            : 'Sales Keliling â€” ${Sesi.instance.salesNama}';
      default:
        return 'Pengguna POS';
    }
  }
}
