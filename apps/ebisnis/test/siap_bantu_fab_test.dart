import 'package:ebisnis/app_setting.dart';
import 'package:ebisnis/theme/app_colors.dart';
import 'package:ebisnis/theme/app_theme.dart';
import 'package:ebisnis/widgets/siap_bantu_fab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'SiapBantuFab merender tombol mengambang dan membuka panel Operator Sistem tanpa overflow',
    (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: SiapBantuFab(menuId: 'kasir', judul: 'Kasir POS'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('siap-bantu-fab')), findsOneWidget);
      expect(find.text('Siap Bantu!'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('siap-bantu-fab')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Operator Sistem'), findsOneWidget);
      expect(find.byIcon(Icons.add_photo_alternate_outlined), findsOneWidget);
      expect(find.byTooltip('Tutup'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Tutup'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Tombol Tanya / Bantuan pada SnackBar dan Dialog membuka popup Operator Sistem beserta isi notifikasinya',
    (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          builder: (ctx, child) => OperatorSistemScaffoldMessenger(
            navigatorKey: navKey,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Stok barang kurang dari minimum.'),
                    ),
                  );
                },
                child: const Text('Picu Notifikasi'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Picu Notifikasi'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byTooltip('Tanya / Bantuan (Operator Sistem)'), findsOneWidget);

      await tester.tap(find.byTooltip('Tanya / Bantuan (Operator Sistem)'));
      await tester.pumpAndSettle();

      expect(find.text('Operator Sistem'), findsOneWidget);
      expect(
        find.textContaining('Stok barang kurang dari minimum.'),
        findsAtLeastNWidgets(1),
      );

      await tester.tap(find.byTooltip('Tutup'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Notifikasi yang hanya berupa loading tidak menampilkan tombol Tanya / Bantuan',
    (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          builder: (ctx, child) => OperatorSistemScaffoldMessenger(
            navigatorKey: navKey,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Sesi Ditemukan. Mengarahkan ke halaman utama...'),
                    ),
                  );
                },
                child: const Text('Picu Loading'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Picu Loading'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byTooltip('Tanya / Bantuan (Operator Sistem)'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'susunPertanyaanLanjutanTerkaitMinLima selalu menghasilkan minimal 5 pertanyaan terkait sesuai topik sebelumnya',
    () {
      final terkaitStok = SiapBantuFab.susunPertanyaanLanjutanTerkaitMinLima(
        'Mengapa stok barang di gudang selisih saat stok opname?',
      );
      expect(terkaitStok.length, greaterThanOrEqualTo(5));
      expect(
        terkaitStok.any((q) => q.toLowerCase().contains('stok')),
        isTrue,
      );

      final terkaitLogin = SiapBantuFab.susunPertanyaanLanjutanTerkaitMinLima(
        'Saya lupa password akun kasir saat login.',
      );
      expect(terkaitLogin.length, greaterThanOrEqualTo(5));
      expect(
        terkaitLogin.any((q) => q.toLowerCase().contains('password')),
        isTrue,
      );
    },
  );

  test(
    'Database Jawaban Lokal POS memiliki >= 10.000.000 variasi pertanyaan-jawaban 100% unik dan menyertakan fakta lokal saat AI tidak tersedia',
    () {
      final kapasitasMurni = SiapBantuFab.hitungKapasitasMatriksUnikMurni();
      expect(
        kapasitasMurni,
        greaterThanOrEqualTo(10000000),
      );
      expect(
        SiapBantuFab.hitungKapasitasVariasiJawabanLokal(),
        greaterThanOrEqualTo(10000000),
      );

      // Verifikasi bijektivitas 100% unik pada sampel prima melintasi seluruh ruang 10.368.000 koordinat (baik pertanyaan kanonik maupun isi jawaban tanpa nomor Ref)
      const sampleCount = 25000;
      const coprimeStep = 414727; // gcd(414727, 10368000) == 1
      final unikPertanyaan = <String>{};
      final unikJawaban = <String>{};
      final refRegex = RegExp(r'\s*\*\(Ref\. KB Lokal POS #\d+\)\*$');
      for (int s = 0; s < sampleCount; s++) {
        final idx = (s * coprimeStep) % kapasitasMurni;
        unikPertanyaan.add(
            SiapBantuFab.renderPertanyaanKanonikUnikBerdasarkanIndeks(idx));
        unikJawaban.add(SiapBantuFab.renderVariasiUnikBerdasarkanIndeks(idx)
            .replaceFirst(refRegex, ''));
      }
      expect(unikPertanyaan.length, equals(sampleCount));
      expect(unikJawaban.length, equals(sampleCount));

      expect(
        SiapBantuFab.renderVariasiUnikBerdasarkanIndeks(0),
        contains('Ref. KB Lokal POS #1'),
      );
      expect(
        SiapBantuFab.renderVariasiUnikBerdasarkanIndeks(kapasitasMurni - 1),
        contains('Ref. KB Lokal POS #$kapasitasMurni'),
      );

      final jawabanOpname = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        'Bagaimana cara melakukan stok opname jika stok fisik selisih?',
        faktaLokal: '- Outlet Aktif: Koperasi Utama | Antrean Pending: 0',
        menuId: 'opname',
        judulHalaman: 'Stok Opname',
      );
      expect(jawabanOpname, contains('Koperasi Utama'));
      expect(jawabanOpname.toLowerCase(), contains('opname'));
      expect(jawabanOpname, contains('Ref. KB Lokal POS #'));

      final jawabanSaldo = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        'Apa itu Penyesuaian Saldo dan kapan saya memakainya?',
        menuId: 'anggota',
        judulHalaman: 'Pelanggan',
      );
      expect(jawabanSaldo, contains('Penyesuaian Saldo'));
    },
  );

  testWidgets(
    'SiapBantuFab POS menyamakan warna dengan tema POS yang dipilih dan tampil tinggi serta luas',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final warnaMerah = AppThemeWarna.merah.warna;
      AppColors.primary = warnaMerah;
      AppThemeController.instance.warna.value = AppThemeWarna.merah;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: warnaMerah,
              primary: warnaMerah,
            ),
          ),
          home: const Scaffold(
            body: Stack(
              children: [
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: SiapBantuFab(menuId: 'kasir', judul: 'Kasir POS'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('siap-bantu-fab')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final iconCam = tester.widget<Icon>(
        find.byIcon(Icons.add_photo_alternate_outlined),
      );
      expect(iconCam.color, equals(warnaMerah));

      final panelBox = tester.getSize(
        find.ancestor(
          of: find.text('Operator Sistem'),
          matching: find.byType(SizedBox),
        ).first,
      );
      expect(panelBox.width, greaterThanOrEqualTo(520));
      expect(panelBox.height, greaterThanOrEqualTo(700));
      expect(tester.takeException(), isNull);
    },
  );
}
