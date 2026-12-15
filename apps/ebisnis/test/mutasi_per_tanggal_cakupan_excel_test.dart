import 'package:ebisnis/services/simple_xlsx.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buildSimpleXlsxReport menyertakan baris judul, periode, dan cakupan produk pada Excel Mutasi per Tanggal', () {
    final bytes = buildSimpleXlsxReport(
      sheetName: 'Posisi Mutasi per Tanggal',
      rows: const [
        ['LAPORAN POSISI MUTASI PER TANGGAL (QTY & RUPIAH)'],
        ['Periode: 2026-12-01 s/d 2026-12-15'],
        ['Cakupan Produk: 1 Produk Spesifik: [101652] BETTER BIG NEW 27GR'],
        <Object?>[],
        [
          'Tanggal',
          'Saldo Awal',
          'Nilai Awal',
          'Masuk',
          'Nilai Masuk',
          'Keluar',
          'Nilai Keluar',
          'Retur',
          'Nilai Retur',
          'Koreksi SO (Ajusmen)',
          'Nilai Ajusmen',
          'Saldo Akhir',
          'Nilai Akhir',
        ],
        ['01-Des-2026', -42, -71904, 0, 0, 20, 34240, 0, 0, 0, 0, -62, -106144],
        ['TOTAL / RESUME KESELURUHAN', -42, -71904, 0, 0, 206, 352672, 0, 0, 0, 0, -248, -424576],
      ],
      boldRows: const {1, 3, 5, 7},
    );

    expect(bytes.isNotEmpty, isTrue);
    final parsed = readSimpleXlsx(bytes);
    expect(parsed[0].first, 'LAPORAN POSISI MUTASI PER TANGGAL (QTY & RUPIAH)');
    expect(parsed[2].first, 'Cakupan Produk: 1 Produk Spesifik: [101652] BETTER BIG NEW 27GR');
    expect(parsed[3].first, 'Tanggal');
    expect(parsed.last.first, 'TOTAL / RESUME KESELURUHAN');
    expect(parsed.last[11], '-248');
  });
}
