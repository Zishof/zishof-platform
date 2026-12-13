import 'dart:io';

import 'package:core_db/core_db.dart';
import 'package:ebisnis/models.dart';
import 'package:ebisnis/screens/keranjang_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Kasir - Barcode & Sisa Stok khusus tampilan transaksi Kasir', () {
    test(
        'menampilkan barcode utama & menghitung Sisa Stok live saat qty bertambah',
        () {
      final hilo = Produk(
        id: 98706,
        kode: '102480',
        barcode: '749921030375',
        nama: 'HILO AVOCADO COKLAT 14 GR 5S',
        hargaJual: 12000,
        stok: 27,
        kategoriId: 1,
        kategoriNama: 'MINUMAN',
        satuanNama: 'Pcs',
        gambarUrl: null,
      );

      final infoQty1 = hitungInfoBarcodeDanSisaStokKasir(
        produk: hilo,
        qtyProdukDiKeranjang: 1,
      );
      expect(infoQty1.labelBarcode, '749921030375');
      expect(infoQty1.stokSistem, 27);
      expect(infoQty1.sisaStok, 26);
      expect(infoQty1.labelSisaStok, 'Sisa Stok: 26 Pcs');

      // Bila stok cache lokal baru disegarkan (mis. turun jadi 20) dan qty 3:
      final infoTerbaru = hitungInfoBarcodeDanSisaStokKasir(
        produk: hilo,
        qtyProdukDiKeranjang: 3,
        stokCacheTerbaru: 20,
      );
      expect(infoTerbaru.stokSistem, 20);
      expect(infoTerbaru.sisaStok, 17);
      expect(infoTerbaru.labelSisaStok, 'Sisa Stok: 17 Pcs');
    });

    test(
        'jatuh ke SKU/kode bila barcode kosong & menyembunyikan stok sentinel draft 999999',
        () {
      final drafOffline = Produk(
        id: 501,
        kode: '104806',
        barcode: '',
        nama: 'AL BAHJAH WATER 600 ML',
        hargaJual: 2500,
        stok: 999999,
        kategoriId: null,
        kategoriNama: '',
        gambarUrl: null,
      );

      final info = hitungInfoBarcodeDanSisaStokKasir(
        produk: drafOffline,
        qtyProdukDiKeranjang: 2,
      );
      expect(info.labelBarcode, '104806');
      expect(info.sisaStok, isNull);
      expect(info.labelSisaStok, isEmpty);
    });

    test(
        'kontrak Layar Pelanggan tetap tidak membocorkan Sisa Stok maupun Barcode',
        () {
      final sumber =
          File('lib/screens/keranjang_screen.dart').readAsStringSync();
      final posMulai = sumber.indexOf('void _siarkanKeranjang()');
      expect(posMulai, isNonNegative);
      final posAkhir = sumber.indexOf('}', posMulai + 200);
      final blokSiaran = sumber.substring(posMulai, posAkhir + 1);
      expect(blokSiaran, isNot(contains('sisaStok')));
      expect(blokSiaran, isNot(contains('barcode')));
    });
  });

  group('Multi-Toko - Isolasi produk_cache SQLite per toko_id', () {
    test(
        'produk Toko Pusat (toko=1) tidak bocor ke TokoQu Pancalang (toko=10)',
        () async {
      CoreDb.nonaktifkanCadanganOtomatis = true;
      await CoreDb.instance.tutup();
      CoreDb.configureStorage('uat_multitoko_isolasi');
      final root =
          await Directory.systemTemp.createTemp('ebisnis-multitoko-cache-');
      final support =
          Directory('${root.path}${Platform.pathSeparator}support');
      final documents =
          Directory('${root.path}${Platform.pathSeparator}documents');
      await support.create(recursive: true);
      await documents.create(recursive: true);

      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, (call) async {
        if (call.method == 'getApplicationSupportDirectory') {
          return support.path;
        }
        if (call.method == 'getApplicationDocumentsDirectory') {
          return documents.path;
        }
        return null;
      });

      // 1. Simulasikan cache awal berisi produk Toko Pusat (tokoIdProduk = 1)
      await CoreDb.instance.replaceProdukCache(
        [
          Produk.baseKeCacheRow({
            'id': 99550,
            'kode': '100078',
            'barcode': '6920403162751',
            'nama': '1012 BP4 AAA MERAH ISI 4 EVEREADY',
            'tokoIdProduk': 1,
            'hargaJual': 15000,
            'stok': 12,
            'aktif': true,
            'jenisItem': 'JUAL',
            'pemasokNama': 'AB Grosir',
          }),
        ],
        tokoId: 1,
      );

      // 2. Saat berpindah ke TokoQu Pancalang (toko = 10) sebelum halaman server masuk,
      //    cache lokal untuk toko 10 harus bersih (0 produk Pusat bocor).
      final sebelumSinkronPancalang =
          await CoreDb.instance.produkCacheMaster(tokoId: 10);
      final jumlahSebelum =
          await CoreDb.instance.jumlahProdukCacheMaster(tokoId: 10);
      expect(sebelumSinkronPancalang, isEmpty);
      expect(jumlahSebelum, 0);

      // 3. Upsert halaman katalog Pancalang (toko = 10)
      await CoreDb.instance.upsertProdukCache(
        [
          Produk.baseKeCacheRow({
            'id': 100671,
            'kode': '100128',
            'barcode': '8994907000428',
            'nama': 'abc kecap manis 18g',
            'tokoIdProduk': 10,
            'hargaJual': 0,
            'stok': 0,
            'aktif': true,
            'jenisItem': 'JUAL',
            'pemasokNama': '',
          }),
        ],
        tokoId: 10,
      );

      // 4. Query Master & Kasir untuk toko 10 HANYA mengembalikan produk Pancalang,
      //    sementara cache toko 1 tetap utuh saat kembali ke toko 1.
      final masterPancalang =
          await CoreDb.instance.produkCacheMaster(tokoId: 10);
      expect(masterPancalang.length, 1);
      expect(masterPancalang.single['nama'], 'abc kecap manis 18g');
      expect(
          await CoreDb.instance.jumlahProdukCacheMaster(tokoId: 10), 1);
      expect(
          await CoreDb.instance.daftarPemasokCache(tokoId: 10), isEmpty);

      final kasirPancalang = await CoreDb.instance.produkCache(tokoId: 10);
      expect(kasirPancalang.map((e) => e['id']).toList(), [100671]);

      final masterPusat = await CoreDb.instance.produkCacheMaster(tokoId: 1);
      expect(masterPusat.length, 1);
      expect(
          masterPusat.single['nama'], '1012 BP4 AAA MERAH ISI 4 EVEREADY');
      expect(await CoreDb.instance.daftarPemasokCache(tokoId: 1), ['AB Grosir']);

      await CoreDb.instance.tutup();
    });
  });
}
