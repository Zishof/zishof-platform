import 'package:ebisnis/api_client.dart';
import 'package:ebisnis/sesi.dart';
import 'package:flutter_test/flutter_test.dart';

/// Aturan penyisipan toko ke payload. Ini menentukan ke toko MANA sebuah
/// simpanan mendarat -- salah di sini tidak memunculkan galat apa pun, hanya
/// data yang duduk di tempat yang keliru sampai ada yang menyadarinya.
void main() {
  group('kontrak status respons server', () {
    test('menerima status baru dan status legacy', () {
      expect(ApiClient.statusResponsSukses('success'), isTrue);
      expect(ApiClient.statusResponsSukses('00'), isTrue);
    });

    test('tetap menolak status kegagalan', () {
      expect(ApiClient.statusResponsSukses('99'), isFalse);
      expect(ApiClient.statusResponsSukses('error'), isFalse);
      expect(ApiClient.statusResponsSukses(null), isFalse);
    });
  });

  setUp(() {
    Sesi.instance
      ..tokoId = null
      ..tokoFilter = null
      ..bolehSemuaToko = false
      ..isAdmin = false
      ..daftarTokoFilter = const [];
  });

  group('aksi yang butuh toko_id', () {
    test(
        'pengadaan mengirim toko terpilih dan mempertahankan pilihan eksplisit',
        () {
      Sesi.instance.tokoId = 6;
      for (final action in [
        'pengadaan_dasbor',
        'pengadaan_pr_daftar',
        'pengadaan_pr_simpan'
      ]) {
        expect(ApiClient.susunPayload(action, {})['toko_id'], 6);
        expect(ApiClient.susunPayload(action, {'toko_id': 7})['toko_id'], 7);
        expect(ApiClient.aksiMemakaiTokoId(action), isTrue);
      }
    });
    test('toko terpilih ikut terkirim', () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = 22;
      final p = ApiClient.susunPayload('toko_profil_ambil', null);
      expect(p['toko_id'], 22);
    });

    test('nilai dari pemanggil TIDAK ditimpa', () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = 22;
      final p = ApiClient.susunPayload('so_simpan', {'toko_id': 99});
      expect(p['toko_id'], 99,
          reason: 'layar yang sudah menentukan tokonya sendiri harus menang');
    });

    test('nilai null dari layar lama diganti toko aktif', () {
      Sesi.instance.tokoId = 7;
      final p = ApiClient.susunPayload(
          'layar_pelanggan_screensaver_config_ambil', {'toko_id': null});
      expect(p['toko_id'], 7);
    });

    test('nilai toko nol tidak dianggap sebagai pilihan eksplisit', () {
      Sesi.instance.tokoId = 7;
      final p = ApiClient.susunPayload('produk_statistik', {'id_toko': 0});
      expect(p['toko_id'], 7);
      expect(p.containsKey('id_toko'), isFalse,
          reason: 'nilai toko tidak sah tidak boleh ikut dikirim ke server');
    });

    test('tanpa toko terpilih, kunci tidak dikirim (server yang menolak)', () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = null
        ..tokoId = null;
      final p = ApiClient.susunPayload('produk_simpan', null);
      expect(p.containsKey('toko_id'), isFalse,
          reason: 'lebih baik ditolak daripada menebak toko lalu salah tulis');
    });

    test('akun terikat satu toko memakai tokonya sendiri', () {
      Sesi.instance.tokoId = 7;
      final p = ApiClient.susunPayload('kulakan_faktur_simpan', null);
      expect(p['toko_id'], 7);
    });
  });

  group('aksi yang SENGAJA tidak disisipi', () {
    // Ini mengurus toko AKTIF (tempat transaksi dicatat), bukan toko yang
    // sedang dilihat. Menyuntik pilihan filter ke sini berarti membuka sesi kas
    // atau mencatat transaksi di toko yang salah.
    for (final aksi in const [
      'sesi_kas_buka',
      'sesi_kas_status',
      'sesi_kas_list',
      'pilih_toko_aktif',
      'bayar',
    ]) {
      test('$aksi tidak menerima toko dari filter', () {
        Sesi.instance
          ..bolehSemuaToko = true
          ..tokoFilter = 22
          ..tokoId = 7;
        final p = ApiClient.susunPayload(aksi, null);
        expect(p.containsKey('toko_id'), isFalse);
        expect(p.containsKey('tokoId'), isFalse);
        expect(ApiClient.aksiMemakaiTokoId(aksi), isFalse);
      });
    }
  });

  group('filter Dashboard/Laporan (kunci tokoId, kontrak lama)', () {
    test('dashboard_ ikut filter', () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = 22;
      expect(ApiClient.susunPayload('dashboard_ringkasan', null)['tokoId'], 22);
    });

    test('laporan_ ikut filter', () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = 22;
      expect(ApiClient.susunPayload('laporan_jalankan', null)['tokoId'], 22);
    });

    test('tanpa izin lintas toko, filter tidak disisipkan', () {
      Sesi.instance
        ..bolehSemuaToko = false
        ..tokoFilter = 22;
      expect(
          ApiClient.susunPayload('dashboard_ringkasan', null)
              .containsKey('tokoId'),
          isFalse);
    });
  });

  group('lingkup katalog dipusatkan', () {
    test('akun satu toko selalu membawa toko_id', () {
      Sesi.instance.tokoId = 7;
      expect(ApiClient.susunPayload('katalog', null)['toko_id'], 7);
    });

    test('admin lintas toko tanpa pilihan menyatakan semuaToko', () {
      Sesi.instance
        ..isAdmin = true
        ..tokoId = null
        ..tokoFilter = null;
      expect(ApiClient.susunPayload('katalog', null)['semuaToko'], isTrue);
    });

    test('lingkup eksplisit dari layar tidak ditimpa', () {
      Sesi.instance
        ..isAdmin = true
        ..tokoId = 7;
      final p = ApiClient.susunPayload('katalog', {'semuaToko': true});
      expect(p['semuaToko'], isTrue);
      expect(p.containsKey('toko_id'), isFalse);
    });
  });

  test('daftar aksi ber-toko_id memuat layar yang tadinya gagal utk admin', () {
    // Daftar ini disusun dari penelusuran handler server satu per satu. Uji ini
    // menjaga supaya tidak ada yang terhapus diam-diam saat daftar dirapikan.
    for (final aksi in const [
      'toko_profil_ambil',
      'toko_profil_simpan',
      'pedagang_list',
      'produk_simpan',
      'produk_ekspor_excel',
      'produk_impor_excel_preview',
      'produk_rekonsiliasi_ledger',
      'produk_mutasi_ringkasan',
      'produk_statistik',
      'produk_statistik_detail',
      'price_tag_list_produk',
      'stok_pergerakan_rekap',
      'stok_pergerakan_detail',
      'stok_pergerakan_ekspor_excel',
      'so_simpan',
      'so_ringkasan',
      'so_harian',
      'so_harian_download_excel',
      'so_harian_upload_excel_preview',
      'so_harian_upload_excel',
      'so_harian_ekspor_excel',
      'so_ekspor_excel',
      'so_template_excel',
      'so_impor_excel',
      'stok_dashboard',
      'stok_mutasi_ledger',
      'kulakan_faktur_simpan',
      'peringkat_mitra',
      'layani_transaksi',
      'detail_transaksi',
      'layar_pelanggan_slide_list',
      'layar_pelanggan_screensaver_config_ambil',
      'layar_pelanggan_screensaver_config_simpan',
    ]) {
      expect(ApiClient.aksiMemakaiTokoId(aksi), isTrue, reason: aksi);
    }
  });

  test('ledger mutasi stok selalu membawa toko yang sedang dipilih', () {
    Sesi.instance
      ..bolehSemuaToko = true
      ..tokoFilter = 22
      ..tokoId = 7;
    final payload = ApiClient.susunPayload(
        'stok_mutasi_ledger', {'hari': 30, 'limit': 100, 'offset': 0});
    expect(payload['toko_id'], 22);
    expect(payload['hari'], 30);
  });

  test('semua permintaan buku besar produk memakai toko yang terlihat', () {
    Sesi.instance
      ..bolehSemuaToko = true
      ..tokoFilter = 22
      ..tokoId = 7;

    for (final aksi in const [
      'stok_pergerakan_rekap',
      'stok_pergerakan_detail',
      'stok_pergerakan_ekspor_excel',
    ]) {
      final payload = ApiClient.susunPayload(aksi, {
        'id': 105862,
        'dari': '2026-10-01',
        'sampai': '2026-10-28',
      });
      expect(payload['toko_id'], 22, reason: aksi);
      expect(payload['id'], 105862, reason: aksi);
    }
  });

  test(
      'price tag selalu membawa toko aktif agar profil dan produk dapat dimuat',
      () {
    Sesi.instance.tokoId = 7;
    final payload = ApiClient.susunPayload('price_tag_list_produk', null);
    expect(payload['toko_id'], 7);
  });

  group('aksi transaksi dari layar agregat', () {
    test('pilihan toko dikirim bila tersedia', () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = 22;
      expect(
          ApiClient.susunPayload('layani_transaksi', {'id': 200019})['toko_id'],
          22);
      expect(
          ApiClient.susunPayload('detail_transaksi', {'id': 200019})['toko_id'],
          22);
    });

    test('tanpa pilihan toko, ID tetap dikirim untuk resolusi aman di server',
        () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = null
        ..tokoId = null;
      final p = ApiClient.susunPayload('layani_transaksi', {'id': 200019});
      expect(p['id'], 200019);
      expect(p.containsKey('toko_id'), isFalse);
    });
  });

  group('isolasi cakupan member & voucher per toko', () {
    test(
        'seluruh aksi member, voucher, topup, dan penyesuaian saldo menyisipkan toko_id terpilih',
        () {
      Sesi.instance
        ..bolehSemuaToko = true
        ..tokoFilter = 14
        ..tokoId = 1;
      for (final aksi in const [
        'anggota_list',
        'anggota_sync_list',
        'anggota_statistik',
        'anggota_transaksi_terbaru',
        'cari_member',
        'saldo_member',
        'topup_saldo',
        'deposit_list',
        'mutasi_tabungan_list',
        'pencairan_diskon_saldo_member',
        'penyesuaian_saldo_cek',
        'penyesuaian_saldo_simpan',
        'penyesuaian_saldo_cutoff_massal',
        'penyesuaian_saldo_rekonsiliasi_minus',
        'penyesuaian_saldo_daftar',
      ]) {
        final p = ApiClient.susunPayload(aksi, null);
        expect(p['toko_id'], 14, reason: aksi);
        expect(p['tokoId'], 14, reason: aksi);
        expect(ApiClient.aksiMemakaiTokoId(aksi), isTrue, reason: aksi);
      }
    });
  });
}
