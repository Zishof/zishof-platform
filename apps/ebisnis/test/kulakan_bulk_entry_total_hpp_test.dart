import 'dart:io';

import 'package:ebisnis/screens/kulakan_bulk_entry_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('total HPP per baris Bulk Entry Kulakan', () {
    test('mengalikan qty dengan harga beli', () {
      expect(
        hitungTotalHppBaris(
          qty: 6,
          hargaBeli: 20500,
          diskon: 0,
          ppn: 0,
        ),
        123000,
      );
    });

    test('mengurangi diskon dan menambahkan PPN nominal', () {
      expect(
        hitungTotalHppBaris(
          qty: 10,
          hargaBeli: 10000,
          diskon: 5000,
          ppn: 10450,
        ),
        105450,
      );
    });

    test('tetap nol untuk baris kosong', () {
      expect(
        hitungTotalHppBaris(
          qty: 0,
          hargaBeli: 0,
          diskon: 0,
          ppn: 0,
        ),
        0,
      );
    });

    test('diskon baris sah pada multi-qty tidak boleh digeser ke harga jual', () {
      // Contoh I-M COCO MANGO 350 ML: qty 24, harga beli 6458, diskon baris 7000
      // (7000 >= 6458 satuan, tetapi < subtotal 154992).
      final dariExcel = normalisasiKolomBulkUntukTest(
        ['8992726892514', 'I-M COCO MANGO 350 ML', '24', '6458', '7000'],
        dariXlsx: true,
      );
      expect(dariExcel[4], '7000');
      expect(dariExcel[8], '');

      final dariPaste = normalisasiKolomBulkUntukTest(
        ['8992726892514', 'I-M COCO MANGO 350 ML', '24', '6458', '7000'],
        dariXlsx: false,
      );
      expect(dariPaste[4], '7000');
      expect(dariPaste[8], '');
    });

    test('paste TSV 5 kolom dengan nilai > subtotal tetap dipulihkan ke harga jual', () {
      final dariPastePendek = normalisasiKolomBulkUntukTest(
        ['8992726892514', 'I-M COCO MANGO 350 ML', '1', '6458', '8500'],
        dariXlsx: false,
      );
      expect(dariPastePendek[4], '0');
      expect(dariPastePendek[8], '8500');
    });
  });

  group('Bulk Entry Faktur - Pengisian barcode manual saat buat produk baru', () {
    test('barcode manual yang sudah diisi lebih dulu tidak ditimpa PRD- saat klik Jadikan Produk Baru di kolom Nama', () {
      final hasil = resolusiProdukBaruBulkUntukTest(
        kodeSaatIni: '8992775102190',
        namaSaatIni: 'CHOCOLATOS WS ORI CHOCOLATE 21GR',
        kataKunci: 'CHOCOLATOS WS ORI CHOCOLATE 21GR',
        dariKolomKode: false,
        kodeOtomatisOverride: 'PRD-999999',
      );
      expect(hasil.kode, '8992775102190');
      expect(hasil.nama, 'CHOCOLATOS WS ORI CHOCOLATE 21GR');
    });

    test('klik Jadikan Produk Baru dari kolom Kode/Barcode selalu mempertahankan kode/barcode manual (angka maupun alfanumerik)', () {
      final angka = resolusiProdukBaruBulkUntukTest(
        kodeSaatIni: '8997025913106',
        namaSaatIni: 'HATARI TWINS CHOCOLATE & ORANGE 190GR',
        kataKunci: '8997025913106',
        dariKolomKode: true,
        kodeOtomatisOverride: 'PRD-111111',
      );
      expect(angka.kode, '8997025913106');
      expect(angka.nama, 'HATARI TWINS CHOCOLATE & ORANGE 190GR');

      final alfanumerik = resolusiProdukBaruBulkUntukTest(
        kodeSaatIni: 'SKU-AB01',
        namaSaatIni: '',
        kataKunci: 'SKU-AB01',
        dariKolomKode: true,
        kodeOtomatisOverride: 'PRD-222222',
      );
      expect(alfanumerik.kode, 'SKU-AB01');
      expect(alfanumerik.nama, '');
    });

    test('bila kolom Kode/Barcode masih kosong saat klik Jadikan Produk Baru dari kolom Nama, otomatis membuat kode PRD-', () {
      final hasil = resolusiProdukBaruBulkUntukTest(
        kodeSaatIni: '',
        namaSaatIni: '',
        kataKunci: 'POPCORN BALADO 20GR OISHI',
        dariKolomKode: false,
        kodeOtomatisOverride: 'PRD-710989',
      );
      expect(hasil.kode, 'PRD-710989');
      expect(hasil.nama, 'POPCORN BALADO 20GR OISHI');
    });

    test('kontrak Data Produk & desktop scroll: mendukung drag mouse, tombol geser kiri/kanan, dan dialog pilih kategori', () {
      final mainDart = File('lib/main.dart').readAsStringSync();
      expect(mainDart, contains('_DesktopFriendlyScrollBehavior'));
      expect(mainDart, contains('PointerDeviceKind.mouse'));

      final produkDart = File('lib/screens/produk_screen.dart').readAsStringSync();
      expect(produkDart, contains('_pemilihFilterKategori'));
      expect(produkDart, contains('_tampilkanDialogPilihKategori'));
      expect(produkDart, contains('Geser kategori ke kanan'));
    });
  });
}
