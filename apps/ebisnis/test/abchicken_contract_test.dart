import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final screen = File('lib/screens/abchicken/operasi_abchicken_screen.dart')
      .readAsStringSync();
  final variant = File('lib/app_variant.dart').readAsStringSync();
  final setting = File('lib/app_setting.dart').readAsStringSync();
  final serverConfig =
      File('lib/services/server_config.dart').readAsStringSync();
  final profile = File('lib/product_profile.dart').readAsStringSync();

  test('varian AB Chicken memakai identitas dan endpoint produksi yang benar',
      () {
    expect(variant, contains("kode == 'abchicken'"));
    expect(setting, contains("'dkb.ebisnis.id'"),
        reason: 'Default server varian abchicken mengarah ke https://dkb.ebisnis.id/dkb/.');
    expect(setting, contains("'dkb'"));
    expect(serverConfig, contains('if (AppVariant.isAbChicken)'));
    expect(serverConfig, contains('_adalahHostAbChickenSah'));
    expect(serverConfig, contains("'dkb.ebisnis.id'"));
    expect(profile, contains('AppProductProfile.abChicken'));
    expect(profile, contains('OperasiRantaiPasokScreen'));
  });

  test('semua daftar operasi membaca cache lebih dahulu dan dipaginasi 50', () {
    expect(screen, contains('MasterOffline.daftarCacheDulu('));
    expect(screen, contains("'batas': _batas"));
    expect(screen, contains('static const _batas = 50'));
    expect(screen, contains("'abchicken:\$_proses'"));
  });

  test('posting dan approval tetap online-only dengan pesan sumber akun', () {
    expect(screen, contains('// Online-only:'));
    expect(screen, contains(".aksi('si_restaurant_\${_proses}_post'"));
    expect(screen, contains(".aksi('si_restaurant_\${_proses}_status'"));
    expect(screen, contains('akun pendapatan dan HPP dari Master Produk'));
    expect(screen, contains('Sumber Akun Posting'));
  });

  test('layar membedakan record sudah dan belum diposting', () {
    expect(screen, contains("'TELAH DIPOSTING'"));
    expect(screen, contains("'BELUM DIPOSTING'"));
    expect(screen, contains("row['sudahPosting'] == true"));
    expect(screen, contains("'Telah diposting' : 'Belum diposting'"));
  });

  test('penjualan POS membentuk jurnal dan HPP berbasis BOM', () {
    expect(screen, contains("'pos_sale', 'Penjualan POS'"));
    expect(screen, contains("_proses == 'pos_sale'"));
    expect(screen, contains("s == 'DRAF' || s == 'TERPOSTING'"));
    expect(screen, contains('akun persediaan bahan dari BOM'));
  });

  test('SO Harian Partial dan Inventaris GA mendukung kontrak multi-outlet tenant',
      () {
    final soScreen =
        File('lib/screens/stok_opname_screen.dart').readAsStringSync();
    final gaScreen =
        File('lib/screens/ga_inventaris_screen.dart').readAsStringSync();
    final apiClient = File('lib/api_client.dart').readAsStringSync();

    // SO Harian Partial harus membaca baik key 'data' maupun fallback 'produk' & 'satuanNama'
    expect(soScreen,
        contains("(r['data'] as List?) ?? (r['produk'] as List?) ?? []"));
    expect(soScreen, contains("item['satuan'] ?? item['satuanNama'] ?? 'PCS'"));

    // Inventaris GA mendukung pemilih dropdown outlet tujuan perpindahan (DKB-58) & scope toko
    expect(gaScreen, contains('DropdownButtonFormField<int>'));
    expect(gaScreen, contains("labelText: 'Toko / Outlet tujuan *'"));
    expect(apiClient, contains("'ga_inventaris_simpan'"));
    expect(apiClient, contains("'ga_inventaris_pengajuan_simpan'"));
    expect(apiClient, contains("namaAksi == 'produk_list'"));
  });

  test('kasir murni pada varian dkb diarahkan ke Kasir/POS dan tidak melihat Pusat Operasi',
      () {
    final appShell = File('lib/widgets/app_shell.dart').readAsStringSync();
    expect(appShell, contains('bool bolehPusatOperasiRantaiPasok()'));
    expect(appShell, contains('_kunciMenuFailClosedKelola'));
    expect(profile, contains('if (isAbChicken && bolehPusatOperasiRantaiPasok())'));
  });
}
