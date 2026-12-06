import 'dart:convert';
import 'dart:io';

import 'package:core_db/core_db.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DatabaseZombieBeginImmediate extends Fake implements Database {
  bool ditutup = false;

  @override
  bool get isOpen => !ditutup;

  @override
  Future<void> close() async {
    ditutup = true;
    throw StateError(
      'SqfliteFfiException(sqlite_error: 21, , SqliteException(21): while closing, '
      'bad parameter or other API misuse (code 21))',
    );
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    throw StateError(
      'SqfliteFfiException(sqlite_error: 21, , SqliteException(21): while executing, '
      'bad parameter or other API misuse, bad parameter or other API misuse (code 21) '
      'Causing statement: BEGIN IMMEDIATE, parameters: )',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'SQLITE_MISUSE (21) pada BEGIN IMMEDIATE otomatis memulihkan koneksi FFI '
      'tanpa mengarsipkan DB dan tetap menyimpan Bulk Entry Faktur 59 baris',
      () async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
    await CoreDb.instance.tutup();
    CoreDb.configureStorage('uat_misuse_bulk');
    final root = await Directory.systemTemp.createTemp('ebisnis-misuse-bulk-');
    final support = Directory(p.join(root.path, 'support'));
    final documents = Directory(p.join(root.path, 'documents'));
    await support.create(recursive: true);
    await documents.create(recursive: true);

    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') return support.path;
      if (call.method == 'getApplicationDocumentsDirectory') {
        return documents.path;
      }
      return null;
    });

    try {
      sqfliteFfiInit();
      final dbAwal = await CoreDb.instance.db;
      await CoreDb.instance.simpanTransaksiPending(
        'UAT-PENDING-TETAP-AMAN',
        '{"kodeUnik":"UAT-PENDING-TETAP-AMAN","total":440500}',
        akunKunci: 'evicha',
        tokoId: 1,
        idPerangkat: 'pos-cirebon-01',
      );
      final pathDb = p.join(support.path, 'ebisnis_uat_misuse_bulk.db');
      await dbAwal.close();

      // Simulasikan handle id: 1 yang berubah menjadi zombie (isOpen masih true
      // di Dart tetapi C pointer sqlite3* melempar code 21 saat BEGIN IMMEDIATE).
      final zombie = _DatabaseZombieBeginImmediate();
      CoreDb.instance.pasangDatabasePengujianDenganPath(zombie, pathDb);

      final items59 = List<Map<String, dynamic>>.generate(
        59,
        (i) => <String, dynamic>{
          'produk_id': 1000 + i,
          'qty': 10 + i,
          'harga_beli_satuan': 12331.0,
          'harga_beli_normal_satuan': 12331.0,
        },
      );
      final idOutbox = await CoreDb.instance.outboxMasterTambah(
        'kulakan_faktur_simpan',
        'kulakan_faktur:bulk:1:si.2026.12.00096',
        jsonEncode(<String, dynamic>{
          'nomor_faktur': 'SI.2026.12.00096',
          'supplier_id': 7,
          'items': items59,
        }),
      );
      expect(idOutbox, greaterThan(0));
      expect(zombie.ditutup, isTrue);

      await CoreDb.instance.simpanCacheReferensi(
        'master:kulakan_faktur:1',
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'nomorFaktur': 'SI.2026.12.00096',
            'jumlahItem': 59,
            'totalFakturFinal': 9510169,
          }
        ]),
      );

      final tersimpanOutbox =
          await CoreDb.instance.outboxMasterDenganId(idOutbox);
      expect(tersimpanOutbox, isNotNull);
      expect(tersimpanOutbox!['aksi'], 'kulakan_faktur_simpan');

      // Pastikan data transaksi kasir yang sudah ada sama sekali tidak hilang
      // dan tidak ada file .corrupt-* yang terbentuk akibat code 21.
      expect(await CoreDb.instance.jumlahTransaksiPending(), 1);
      final daftarBerkas = support
          .listSync()
          .map((e) => p.basename(e.path))
          .where((nama) => nama.contains('.corrupt-'))
          .toList();
      expect(daftarBerkas, isEmpty);

      // Pastikan VACUUM INTO paralel dengan transaksi outbox berjalan bersih.
      if (Platform.isWindows) {
        final paralel = await Future.wait<Object?>([
          CoreDb.instance.cadangkanDatabasePenuh(paksa: true),
          Future.wait(List<Future<int>>.generate(
            15,
            (i) => CoreDb.instance.outboxMasterTambah(
              'produk_simpan',
              'produk:uji:$i',
              '{"id":$i,"nama":"Produk $i"}',
            ),
          )),
        ]);
        expect(paralel[0] as List<String>, hasLength(2));
      }
    } finally {
      await CoreDb.instance.tutup();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      try {
        await root.delete(recursive: true);
      } on FileSystemException {
        // Handle FFI Windows dapat dilepas beberapa milidetik setelah close.
      }
    }
  });
}
