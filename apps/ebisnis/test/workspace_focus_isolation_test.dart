import 'package:ebisnis/screens/kasir_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'konteksFokusAdalahInputTeks mendeteksi TextField aktif '
      '(meski widget primaryFocus bukan EditableText langsung)', (tester) async {
    final fokusCariAnggota = FocusNode();
    addTearDown(fokusCariAnggota.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(
            focusNode: fokusCariAnggota,
            decoration: const InputDecoration(hintText: 'Cari anggota / unit'),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.pump();

    final primary = FocusManager.instance.primaryFocus;
    expect(primary, isNotNull);
    expect(fokusCariAnggota.hasFocus, isTrue);
    expect(konteksFokusAdalahInputTeks(primary?.context), isTrue);
  });

  testWidgets(
      'Tab tidak aktif pada IndexedStack yang terisolasi ExcludeFocus + '
      'FocusScope tidak dapat mencuri kursor ketik dari tab aktif',
      (tester) async {
    final fokusKasir = FocusNode();
    final fokusCariAnggota = FocusNode();
    final ctrlKasir = TextEditingController();
    final ctrlAnggota = TextEditingController();
    addTearDown(() {
      fokusKasir.dispose();
      fokusCariAnggota.dispose();
      ctrlKasir.dispose();
      ctrlAnggota.dispose();
    });

    const tabAktif = 1; // 0 = Kasir/POS (offstage), 1 = Pelanggan (aktif)

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IndexedStack(
            index: tabAktif,
            children: [
              // Tab 0: Kasir/POS tidak aktif -> harus terisolasi fokusnya
              ExcludeFocus(
                excluding: tabAktif != 0,
                child: FocusScope(
                  canRequestFocus: tabAktif == 0,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerUp: (_) {
                      if (fokusKasir.canRequestFocus) {
                        fokusKasir.requestFocus();
                      }
                    },
                    child: TextField(
                      controller: ctrlKasir,
                      focusNode: fokusKasir,
                      decoration:
                          const InputDecoration(hintText: 'Cari produk kasir'),
                    ),
                  ),
                ),
              ),
              // Tab 1: Pelanggan -> Saldo Voucher aktif
              ExcludeFocus(
                excluding: tabAktif != 1,
                child: FocusScope(
                  canRequestFocus: tabAktif == 1,
                  child: TextField(
                    controller: ctrlAnggota,
                    focusNode: fokusCariAnggota,
                    decoration:
                        const InputDecoration(hintText: 'Cari anggota / unit'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // Klik kotak Cari anggota / unit pada tab Pelanggan
    final cariAnggotaFinder = find.widgetWithText(TextField, 'Cari anggota / unit');
    await tester.tap(cariAnggotaFinder);
    await tester.pump();

    // Simulasikan percobaan paksa requestFocus dari tab Kasir yang offstage
    fokusKasir.requestFocus();
    await tester.pump();

    // Kursor harus tetap berada di kotak Cari anggota / unit, bukan dicuri Kasir
    expect(fokusCariAnggota.hasFocus, isTrue);
    expect(fokusKasir.hasFocus, isFalse);

    await tester.enterText(cariAnggotaFinder, 'Khansa');
    await tester.pump();
    expect(ctrlAnggota.text, 'Khansa');
    expect(ctrlKasir.text, isEmpty);
  });
}
