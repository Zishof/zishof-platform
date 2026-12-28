import 'package:flutter_test/flutter_test.dart';

import 'package:ebisnis/product_profile.dart';
import 'package:ebisnis/sesi.dart';
import 'package:ebisnis/widgets/app_shell.dart';

/// Struktur menu sidebar varian Mabda harus SAMA dengan grid "Hak Akses
/// Pedagang" (Tbmrole.ebisnisMenu) yang diatur admin.
///
/// Keluhan UAT 26-12-2026: login role `apotik` pada aplikasi TokoQu & KantinQu
/// Mabda menampilkan menu POS generik (Self Order / QR Menu, Otomasi Shift
/// Kasir, Satuan / UOM, Distribusi & Pengiriman, Produksi) padahal seluruh
/// kunci POS pada grid peran itu dimatikan, dan menu Apotik yang dicentang
/// tidak tampil sama sekali.
///
/// Penyebabnya dua:
/// 1. Kunci yang BELUM terdaftar di `EbisnisMenuKatalog` server tidak pernah
///    dikirim di `aksesMenu`, lalu dibaca `bolehMenu` yang defaultnya "kunci
///    hilang = boleh" -- jadi bocor ke semua peran.
/// 2. `berandaApotik` selalu `true` untuk varian ber-fitur apotik, sehingga
///    peran tanpa satu pun hak farmasi tetap melihat grup "Apotik & Farmasi".
void main() {
  /// Potongan `konfigurasi.aksesMenu` persis seperti yang dikirim PosApi untuk
  /// role `apotik` di tenant mabda (dibaca read-only dari Tbmrole.ebisnisMenu):
  /// seluruh kunci POS eksplisit `false`, kunci farmasi/medis `true`, dan kunci
  /// yang belum terdaftar di katalog (uom_konversi, transfer_antar_lokasi,
  /// delivery_order, produksi_*) TIDAK dikirim sama sekali.
  Map<String, dynamic> aksesMenuApotik() => <String, dynamic>{
        'supervisor': false,
        'kasir': false,
        'ringkasan': false,
        'pesanan': false,
        'anggota': false,
        'produk': false,
        'uom_konversi': false, // dikirim EKSPLISIT oleh PosApi versi baru
        'grup_produk': false,
        'stokopname': false,
        'kulakan': false,
        'pengadaan_pr': false,
        'pengadaan_po': false,
        'pengadaan_bast': false,
        'distribusi_gudang': false,
        'pengadaan_tagihan': false,
        'pengadaan_bdp': false,
        'penyedia': false,
        'diskon': false,
        'pembayaran': false,
        'returpenjualan': false,
        'riwayatpenjualan': false,
        'laporantransaksi': false,
        'laporan': false,
        'laporankeuangan': false,
        'riwayatsinkronisasi': true,
        'logerror': true,
        'konfigurasi': true,
        'apotik_kasir': true,
        'apotik_resep': true,
        'apotik_racikan': true,
        'apotik_formularium': true,
        'apotik_batch': true,
        'apotik_pengadaan': true,
        'apotik_stok_opname': true,
        'apotik_retur': true,
        'apotik_narkotika': true,
        'apotik_laporan': true,
        'emedik_kasir': true,
        'emedik_pendaftaran': true,
        'emedik_tagihan': true,
        'emedik_deposit': true,
        'emedik_penjamin': true,
        'emedik_laporan': true,
      };

  void pakaiPeranApotik() {
    AppProductProfile.aktif = const AppProductProfile.mabda();
    Sesi.instance.reset();
    Sesi.instance.terapkanKonfig({
      'isAdmin': false,
      'supervisorPedagang': false,
      'aksesMenu': aksesMenuApotik(),
    });
  }

  setUp(pakaiPeranApotik);

  test('menu POS yang tidak dicentang admin TIDAK tampil untuk role apotik', () {
    // Menu POS generik: seluruh kuncinya `false` pada grid peran apotik.
    expect(bolehTampilMenu(MenuEBisnis.kasir), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.ringkasan), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.produk), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.anggota), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.kulakan), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.laporanLaporan), isFalse);

    // Kunci yang belum terdaftar di katalog server -- dulu bocor lewat
    // `bolehMenu` (kunci hilang = boleh).
    expect(bolehTampilMenu(MenuEBisnis.selfOrder), isFalse,
        reason: 'Self Order / QR Menu mengubah perilaku toko');
    expect(bolehTampilMenu(MenuEBisnis.shiftOtomatis), isFalse,
        reason: 'Otomasi Shift Kasir mengubah perilaku toko');
    expect(bolehTampilMenu(MenuEBisnis.uom), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.mutasiAntarOutlet), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.deliveryOrder), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.produksiBom), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.produksiWorkOrder), isFalse);
  });

  test('menu Apotik yang dicentang admin TAMPIL untuk role apotik (Kasir Apotik di-hide kecuali Supervisor)', () {
    expect(bolehTampilMenu(MenuEBisnis.berandaApotik), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.kasirApotik), isFalse,
        reason: 'Kasir Apotik pada varian Mabda disembunyikan kecuali Supervisor');
    expect(bolehTampilMenu(MenuEBisnis.persediaanApotik), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.laporanApotik), isTrue);
    // Menu Poskestren & Klinik Medis (emedik_* == true pada role apotik) juga tampil,
    // sedangkan Dapur & Catering (dapur_catering tidak dicentang) tetap tersembunyi.
    expect(bolehTampilMenu(MenuEBisnis.pendaftaranPoskestren), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.pelayananEmrPoskestren), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.kasirMedisPoskestren), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.dapurCatering), isFalse);

    // Menu sistem yang memang diberikan peran (Riwayat Sinkronisasi, Log Error,
    // Konfigurasi) tetap mengikuti grid.
    expect(bolehTampilMenu(MenuEBisnis.riwayatSinkron), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.logError), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.konfigurasi), isTrue);

    // Bila login sebagai Supervisor Poskestren/Apotik (supervisorPedagang: true),
    // menu Kasir Apotik tampil kembali.
    Sesi.instance.terapkanKonfig({
      'isAdmin': false,
      'supervisorPedagang': true,
      'aksesMenu': aksesMenuApotik(),
    });
    expect(bolehTampilMenu(MenuEBisnis.kasirApotik), isTrue);
  });

  test('peran Dapur & Catering melihat DapurCatering + PO tetapi tidak melihat Kasir/Apotik', () {
    AppProductProfile.aktif = const AppProductProfile.mabda();
    Sesi.instance.reset();
    Sesi.instance.terapkanKonfig({
      'isAdmin': false,
      'supervisorPedagang': false,
      'aksesMenu': <String, dynamic>{
        'kasir': false,
        'ringkasan': false,
        'dapur_catering': true,
        'pengadaan_pr': true,
        'pengadaan_po': true,
        'riwayatsinkronisasi': true,
      },
    });
    expect(bolehTampilMenu(MenuEBisnis.dapurCatering), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.pengadaanPo), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.kasir), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.berandaApotik), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.pendaftaranPoskestren), isFalse);
    expect(menuAwalPosSesuaiHakAkses(), MenuEBisnis.dapurCatering);
  });

  test('peran POS (tanpa satu pun kunci farmasi) tidak melihat grup Apotik', () {
    AppProductProfile.aktif = const AppProductProfile.mabda();
    Sesi.instance.reset();
    Sesi.instance.terapkanKonfig({
      'isAdmin': false,
      'supervisorPedagang': false,
      'aksesMenu': <String, dynamic>{
        'kasir': true,
        'ringkasan': true,
        'anggota': true,
        'produk': true,
        'apotik_kasir': false,
        'apotik_laporan': false,
        'emedik_kasir': false,
      },
    });
    expect(bolehTampilMenu(MenuEBisnis.berandaApotik), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.kasirApotik), isFalse);
    expect(bolehTampilMenu(MenuEBisnis.kasir), isTrue);
  });

  test('supervisor tetap melihat menu pengelola toko (UOM, Distribusi, Produksi)', () {
    AppProductProfile.aktif = const AppProductProfile.mabda();
    Sesi.instance.reset();
    Sesi.instance.terapkanKonfig({
      'isAdmin': false,
      'supervisorPedagang': true,
      'aksesMenu': <String, dynamic>{'kasir': true},
    });
    expect(bolehTampilMenu(MenuEBisnis.uom), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.mutasiAntarOutlet), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.produksiBom), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.selfOrder), isTrue);
    expect(bolehTampilMenu(MenuEBisnis.shiftOtomatis), isTrue);
  });
}
