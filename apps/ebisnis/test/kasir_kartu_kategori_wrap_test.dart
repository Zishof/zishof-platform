import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('kartu produk Kasir/POS menampilkan badge kategori di kiri atas dan wrap nama produk panjang ke bawah', () {
    final source = File('lib/screens/kasir_screen.dart').readAsStringSync();

    // Resolusi nama kategori produk (langsung maupun fallback daftar kategori)
    expect(source, contains('String _namaKategoriUntukKartu(Produk p)'));
    expect(source, contains('namaKategori: _namaKategoriUntukKartu(produkTampil[i])'));

    // Badge kategori di pojok kiri atas (top: 6, left: 6) dengan teks sangat kecil namun kontras
    expect(source, contains('top: 6,'));
    expect(source, contains('left: 6,'));
    expect(source, contains('fontSize: 9.0,'));

    // Nama produk membungkus ke bawah (softWrap: true, maxLines: 4) dan tidak lagi terpotong 1 baris
    final mulaiKartu = source.indexOf('class _KartuProdukState');
    expect(mulaiKartu, greaterThan(0));
    final badanKartu = source.substring(mulaiKartu);
    expect(badanKartu, contains('Text(produk.nama,'));
    expect(badanKartu, contains('softWrap: true,'));
    expect(badanKartu, contains('maxLines: 4,'));
  });
}
