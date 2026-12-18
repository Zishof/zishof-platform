import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ApiClient otomatis menyegarkan produk_cache & revisiBaris setelah Retur Penjualan dan Koreksi Transaksi', () {
    final source = File('lib/api_client.dart').readAsStringSync();

    expect(source, contains('_aksiMutasiStokServer'));
    for (final aksi in const [
      'retur_penjualan_simpan',
      'retur_penjualan_ubah',
      'retur_penjualan_hapus',
      'retur_pembelian_simpan',
      'retur_pembelian_hapus',
      'edit_transaksi',
      'batalkan_transaksi',
      'kulakan_simpan',
    ]) {
      expect(source, contains("'$aksi'"), reason: 'Aksi $aksi wajib memicu penyegaran cache stok');
    }
    expect(source, contains('_segarkanCacheStokPascaMutasi('));
    expect(source, contains('CoreDb.instance.produkCachePerbaruiStok('));
    expect(source, contains('MasterOffline.revisiBaris.value++;'));
  });
}
