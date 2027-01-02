import 'dart:convert';
import 'dart:io';

import 'package:core_db/core_db.dart';
import 'package:ebisnis/product_profile.dart';
import 'package:ebisnis/screens/emedik/member_pasien_poskestren_screen.dart';
import 'package:ebisnis/screens/emedik/pelayanan_emr_poskestren_screen.dart';
import 'package:ebisnis/services/master_offline.dart';
import 'package:ebisnis/sesi.dart';
import 'package:ebisnis/widgets/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'layar Poskestren di Android sempit (360x800) bebas teks vertikal 1-huruf dan bebas overflow',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    CoreDb.nonaktifkanCadanganOtomatis = true;
    await tester.runAsync(() => CoreDb.instance.tutup());
    CoreDb.configureStorage('uji_poskestren_mobile');
    final root = (await tester
        .runAsync(() => Directory.systemTemp.createTemp('poskestren-mob-')))!;
    final support = Directory('${root.path}${Platform.pathSeparator}support');
    final documents =
        Directory('${root.path}${Platform.pathSeparator}documents');
    await tester.runAsync(() async {
      await support.create(recursive: true);
      await documents.create(recursive: true);
    });

    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') return support.path;
      if (call.method == 'getApplicationDocumentsDirectory') {
        return documents.path;
      }
      return root.path;
    });

    AppProductProfile.aktif = const AppProductProfile.mabda();
    Sesi.instance.reset();
    Sesi.instance.terapkanKonfig({
      'isAdmin': false,
      'supervisorPedagang': false,
      'aksesMenu': <String, dynamic>{
        'emedik_pendaftaran': true,
        'emedik_kasir': true,
        'emedik_tagihan': true,
        'emedik_laporan': true,
        'apotik_resep': true,
      },
    });

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;

    final mockClient = MockClient((request) async {
      final body = request.body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(request.body) as Map<String, dynamic>;
      final aksi = '${body['action'] ?? ''}';
      if (aksi == 'emedik_pasien_list') {
        return http.Response(
          jsonEncode({
            'status': '00',
            'data': [
              {
                'id': 101,
                'noRm': 'RM-2026-01-0001',
                'kategori': 'SANTRI',
                'nama': 'Abdullah Sami',
                'nis': '2401001',
                'nik': '3201012012050001',
                'tanggalLahir': '2012-05-10',
                'unitDivisi': 'SMPIQu Al-Bahjah Bogor',
                'ghurfah': 'Ghurfah Sunan Ampel',
                'namaWali': 'Ahmad',
                'hpWali': '08123456789',
              },
            ],
          }),
          200,
        );
      }
      if (aksi == 'emedik_kunjungan_list') {
        return http.Response(
          jsonEncode({
            'status': '00',
            'data': [
              {
                'id': 201,
                'pasienId': 101,
                'noRm': 'RM-2026-01-0001',
                'namaPasien': 'Abdullah Sami',
                'kategoriPasien': 'SANTRI',
                'nis': '2401001',
                'unitDivisi': 'SMPIQu Al-Bahjah Bogor',
                'ghurfah': 'Ghurfah Sunan Ampel',
                'statusKunjungan': 'SELESAI',
                'anamnesa': 'Demam 2 hari',
                'pemeriksaanFisik': 'Suhu 38.1 C',
                'diagnosaDisplay': 'R50.9 - Demam / Febris belum spesifik',
                'dokterPemeriksa': 'dr. Mahfud',
                'waktuPeriksa': '02 Jan 2027, 10:30',
                'rencanaRawat': 'Rawat Jalan / Asrama',
                'resepList': [
                  {
                    'kode': 'APT0001',
                    'namaObat': 'PARACETAMOL (TRIFA)',
                    'qty': 6,
                    'satuan': 'TAB',
                    'aturanPakai': '3x1 sesudah makan',
                  }
                ],
              }
            ],
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({'status': '00', 'data': const []}),
        200,
      );
    });

    await http.runWithClient(() async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const MaterialApp(home: MemberPasienPoskestrenScreen()),
        );
        for (var i = 0;
            i < 15 && find.text('Abdullah Sami').evaluate().isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(find.text('Abdullah Sami'), findsOneWidget);
      expect(find.text('+ Tambah Member / Pasien'), findsOneWidget);

      // Pastikan teks nama pasien dirender horizontal penuh (> 80px lebar, < 40px tinggi),
      // TIDAK terhimpit menjadi 1 huruf per baris vertikal seperti bug Android sebelumnya.
      final kotakNama = tester.getSize(find.text('Abdullah Sami'));
      expect(kotakNama.width, greaterThan(80));
      expect(kotakNama.height, lessThan(40));

      // Bersihkan tab workspace supaya layar root baru diaktifkan penuh di mobile
      workspaceTabController.reset();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // Uji juga layar Pelayanan Medis & EMR di ukuran ponsel 360x800 (tabAwal: 1 = Rekam Medis EMR).
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const MaterialApp(home: PelayananEmrPoskestrenScreen(tabAwal: 1)),
        );
        for (var i = 0;
            i < 15 && find.text('NOMOR REKAM MEDIS').evaluate().isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(find.text('NOMOR REKAM MEDIS'), findsOneWidget);
      // Gulir ke bawah untuk memverifikasi kartu resep obat mobile juga bebas overflow
      await tester.drag(find.byType(ListView).first, const Offset(0, -420));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      expect(find.text('PARACETAMOL (TRIFA)'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    }, () => mockClient);

    MasterOffline.hentikanTimer();
    await tester.runAsync(() => CoreDb.instance.tutup());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
