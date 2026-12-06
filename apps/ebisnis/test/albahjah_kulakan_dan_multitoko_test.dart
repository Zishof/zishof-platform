import 'dart:io';

import 'package:ebisnis/screens/kulakan_screen.dart';
import 'package:ebisnis/sesi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    Sesi.instance.bersihkanSesiToko();
  });

  test('perpindahan toko non-semua-toko memperbarui tokoFilter & idTokoTerpilih',
      () {
    Sesi.instance.terapkanKonfig({
      'tokoId': 11,
      'tokoNama': 'Toko Al-Bahjah Pancalang',
      'multiToko': true,
      'daftarToko': [
        {'id': 11, 'nama': 'Toko Al-Bahjah Pancalang'},
        {'id': 1, 'nama': 'Toko Al-Bahjah Cirebon'},
      ],
    });
    expect(Sesi.instance.idTokoTerpilih, 11);

    Sesi.instance.terapkanKonfig({
      'tokoId': 1,
      'tokoNama': 'Toko Al-Bahjah Cirebon',
      'multiToko': true,
      'daftarToko': [
        {'id': 11, 'nama': 'Toko Al-Bahjah Pancalang'},
        {'id': 1, 'nama': 'Toko Al-Bahjah Cirebon'},
      ],
    });
    expect(Sesi.instance.idTokoTerpilih, 1);
  });

  test('bersihkanSesiToko mereset seluruh state toko saat logout', () {
    Sesi.instance
      ..tokoId = 11
      ..tokoFilter = 11
      ..tokoNama = 'Pancalang'
      ..multiToko = true
      ..bolehSemuaToko = true;
    Sesi.instance.bersihkanSesiToko();
    expect(Sesi.instance.tokoId, isNull);
    expect(Sesi.instance.tokoFilter, isNull);
    expect(Sesi.instance.idTokoTerpilih, isNull);
    expect(Sesi.instance.multiToko, isFalse);
    expect(Sesi.instance.bolehSemuaToko, isFalse);
  });

  test('perhitungan HPP Kulakan An-Nahl menjaga nilai stok lama saat ada diskon',
      () {
    // Sisa stok lama 10 pcs @ Rp 10.000 + masuk baru 10 pcs @ netto Rp 8.000 -> HPP rata-rata Rp 9.000
    expect(
      hitungEstimasiHppMasterKulakan(
        modeUpdateHpp: 'RATA_RATA_STOK',
        stokLamaDasar: 10,
        hppLamaDasar: 10000,
        qtyBaruDasar: 10,
        hargaNormalDasar: 10000,
        hargaNettoDasar: 8000,
      ),
      9000,
    );

    // Mode PERTAHANKAN_HARGA_LAMA mempertahankan HPP normal Rp 10.000 walau struk diskon Rp 8.000
    expect(
      hitungEstimasiHppMasterKulakan(
        modeUpdateHpp: 'PERTAHANKAN_HARGA_LAMA',
        stokLamaDasar: 10,
        hppLamaDasar: 10000,
        qtyBaruDasar: 10,
        hargaNormalDasar: 10000,
        hargaNettoDasar: 8000,
      ),
      10000,
    );

    // Mode HARGA_FAKTUR_TERAKHIR memakai netto Rp 8.000
    expect(
      hitungEstimasiHppMasterKulakan(
        modeUpdateHpp: 'HARGA_FAKTUR_TERAKHIR',
        stokLamaDasar: 10,
        hppLamaDasar: 10000,
        qtyBaruDasar: 10,
        hargaNormalDasar: 10000,
        hargaNettoDasar: 8000,
      ),
      8000,
    );
  });

  test('kontrak Master Baru Kulakan, Setel Umum Koreksi, dan Auto-Reset Kasir',
      () {
    final kulakan = File('lib/screens/kulakan_screen.dart').readAsStringSync();
    expect(kulakan, contains('_bukaDialogMasterProdukCepat'));
    expect(kulakan, contains('Tambah Produk'));
    expect(kulakan, contains('+ Tambah Produk Baru Cepat'));
    expect(kulakan, contains('onTambahProdukBaru:'));
    expect(kulakan, contains("'mode_update_hpp': _modeUpdateHpp"));
    expect(kulakan, contains("'diskon_baris'"));

    final bulk =
        File('lib/screens/kulakan_bulk_entry_screen.dart').readAsStringSync();
    expect(bulk, contains('_bukaDialogTambahProdukBaruBulk'));
    expect(bulk, contains('+ Tambah Produk Baru'));

    final banbox =
        File('lib/widgets/pencarian_produk_banbox.dart').readAsStringSync();
    expect(banbox, contains('onTambahProdukBaru'));
    expect(banbox, contains('Produk belum tersedia'));

    final riwayat =
        File('lib/screens/riwayat_penjualan_screen.dart').readAsStringSync();
    expect(riwayat, contains('_setelPembeliUmum'));
    expect(riwayat, contains("'hapus_member': true"));

    final keranjang =
        File('lib/screens/keranjang_screen.dart').readAsStringSync();
    expect(keranjang, contains('unawaited(_muatCaraBayarUntukMember(null));'));
  });
}
