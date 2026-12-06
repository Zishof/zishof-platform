import 'package:ebisnis/widgets/pencarian_produk_banbox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('focus node eksternal dan autofocus diterapkan ke input barcode',
      (tester) async {
    final controller = TextEditingController();
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PencarianProdukBanbox(
          controller: controller,
          focusNode: focusNode,
          autofocus: true,
          label: 'Barcode',
          icon: Icons.qr_code,
          onPilih: (_) {},
        ),
      ),
    ));
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode,
      same(focusNode),
    );
  });

  testWidgets(
      'menampilkan opsi + Tambah Produk Baru di dropdown saat produk belum tersedia',
      (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    String? kataDipilih;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: PencarianProdukBanbox(
            controller: controller,
            autofocus: true,
            label: 'Kode / Barcode / Nama Produk',
            icon: Icons.search,
            onPilih: (_) {},
            onTambahProdukBaru: (kata) => kataDipilih = kata,
            labelTambahProdukBaru: 'Tambah Produk Baru',
          ),
        ),
      ),
    ));
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'SARUNG ALBAHJAH');
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('+ Tambah Produk Baru "SARUNG ALBAHJAH"'),
        findsOneWidget);
    await tester
        .tap(find.textContaining('+ Tambah Produk Baru "SARUNG ALBAHJAH"'));
    await tester.pump();

    expect(kataDipilih, 'SARUNG ALBAHJAH');
  });
}
