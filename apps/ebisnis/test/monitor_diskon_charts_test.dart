import 'package:ebisnis/widgets/dashboard_charts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('BarHorizontal menampilkan pesanKosong khusus saat daftar kosong',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BarHorizontal(
            data: [],
            pesanKosong:
                'Belum ada member yang menerima cashback pada periode ini.',
          ),
        ),
      ),
    );

    expect(
      find.text('Belum ada member yang menerima cashback pada periode ini.'),
      findsOneWidget,
    );
  });

  testWidgets('BarHorizontal menampilkan peringkat member bernilai positif',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BarHorizontal(
            data: const [
              (label: 'PUSTAKA AL BAHJAH', nilai: 47000),
              (label: 'Habib Amrullah Nila Kresna', nilai: 6475),
            ],
            formatNilai: formatRupiahDasbor.format,
          ),
        ),
      ),
    );

    expect(find.text('PUSTAKA AL BAHJAH'), findsOneWidget);
    expect(find.text('Habib Amrullah Nila Kresna'), findsOneWidget);
  });
}
