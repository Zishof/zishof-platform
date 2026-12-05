import 'dart:io';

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

  test('Entri Faktur Kulakan menyediakan pembuatan Master Produk Baru cepat',
      () {
    final kulakan = File('lib/screens/kulakan_screen.dart').readAsStringSync();
    expect(kulakan, contains('_bukaDialogMasterProdukCepat'));
    expect(kulakan, contains("aksi: 'produk_simpan'"));
    expect(kulakan, contains('upsertProdukCache'));

    final banbox =
        File('lib/widgets/pencarian_produk_banbox.dart').readAsStringSync();
    expect(banbox, isNot(contains('limit: 10000')));

    final dash =
        File('lib/screens/ringkasan/muat_dashboard.dart').readAsStringSync();
    expect(dash, contains('ApiClient.susunPayload(aksi, payload)'));
  });
}
