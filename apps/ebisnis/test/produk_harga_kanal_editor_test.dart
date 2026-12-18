import 'dart:io';

import 'package:ebisnis/api_client.dart';
import 'package:ebisnis/sesi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('form tambah/ubah produk menyediakan editor Harga Jual per Kanal Penjualan ala daftar Bahan Baku/HPP', () {
    final source = File('lib/screens/produk_screen.dart').readAsStringSync();

    expect(source, contains("judul: 'Harga Jual per Kanal Penjualan'"));
    expect(source, contains('kLabelKanalPenjualanProduk'));
    for (final kanal in const [
      'DINE_IN',
      'TAKEAWAY',
      'SATELIT',
      'GOFOOD',
      'GRABFOOD',
      'SHOPEEFOOD',
      'TIKTOK',
      'QPON',
      'BAZAR_EVENT',
      'BAZAR_MINGGUAN',
      'ONLINE_LAIN',
    ]) {
      expect(source, contains("'$kanal'"), reason: 'Kanal $kanal wajib tersedia');
    }
    expect(source, contains("labelText: 'Kanal Penjualan'"));
    expect(source, contains("labelText: 'Harga Jual Kanal'"));
    expect(source, contains("'harga_kanal': hargaKanalPayload"));
    expect(source, contains('_sinkronkanHargaKanalPascaSimpan('));
  });

  test('ApiClient menyisipkan toko_id untuk aksi harga_kanal_efektif dan si_selling_price_channel_*', () {
    Sesi.instance
      ..bolehSemuaToko = true
      ..tokoFilter = 31
      ..tokoId = 7;

    for (final aksi in const [
      'harga_kanal_efektif',
      'si_selling_price_channel_list',
      'si_selling_price_channel_effective_list',
      'si_selling_price_channel_save',
      'si_selling_price_channel_bulk_save',
    ]) {
      expect(ApiClient.aksiMemakaiTokoId(aksi), isTrue, reason: aksi);
      expect(ApiClient.susunPayload(aksi, {})['toko_id'], 31, reason: aksi);
    }
  });
}
