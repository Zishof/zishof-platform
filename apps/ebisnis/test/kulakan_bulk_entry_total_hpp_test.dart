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
}
