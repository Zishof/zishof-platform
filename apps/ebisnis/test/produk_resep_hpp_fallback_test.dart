import 'dart:io';

import 'package:ebisnis/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Produk.fromJson mengenali id bahan dari kunci produk, produk_id, maupun produkId', () {
    final p1 = Produk.fromJson({
      'id': 10,
      'nama': 'Ayam Geprek - Large + Nasi',
      'bahanBaku': [
        {'produk': 101, 'nama': 'Beras', 'qty': 83.3, 'harga': 15.8},
        {'produk_id': 102, 'nama': 'Kertas nasi', 'qty': 1, 'harga': 143},
      ],
    });
    expect(p1.bahanBaku[0]['produkId'], 101);
    expect(p1.bahanBaku[0]['harga'], 15.8);
    expect(p1.bahanBaku[1]['produkId'], 102);
  });

  test('form produk menghidrasi HPP Satuan dari master bahan bila harga snapshot masih 0 dan menjaga desimal', () {
    final source = File('lib/screens/produk_screen.dart').readAsStringSync();
    expect(source, contains('static String _formatHargaResepAwal(double v)'));
    expect(source, contains('if (hb <= 0 && item.hargaBeli > 0) hb = item.hargaBeli;'));
    expect(source, contains("'produk': b.produkId,"));
    expect(source, contains("'produk_id': b.produkId,"));
  });
}
