import 'dart:io';

import 'package:ebisnis/models.dart';
import 'package:ebisnis/services/biometric_capture_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'kesiapan biometrik wajib mencakup perangkat, enkripsi, matcher, dan izin',
      () {
    const device = {'fingerprint': true, 'face': true};
    final ready = PosBiometricReadiness(
      device: device,
      server: const {
        'boleh_enroll_pengguna_lain': true,
        'server_encryption_ready': true,
        'fingerprint_matcher_ready': true,
        'face_matcher_ready': true,
      },
    );
    expect(ready.enrollmentReady('FINGERPRINT'), isTrue);
    expect(ready.verificationReady('FACE'), isTrue);

    final noMatcher = PosBiometricReadiness(
      device: device,
      server: const {
        'boleh_enroll_pengguna_lain': true,
        'server_encryption_ready': true,
        'fingerprint_matcher_ready': false,
        'face_matcher_ready': false,
      },
    );
    expect(noMatcher.enrollmentReady('FACE'), isTrue);
    expect(noMatcher.verificationReady('FACE'), isFalse);
    expect(noMatcher.reason('FACE', enrollment: false), contains('Matcher'));
    final diagnostics = noMatcher.diagnostics('FINGERPRINT');
    expect(diagnostics, hasLength(5));
    expect(diagnostics.where((item) => !item.ready), isEmpty);
    expect(diagnostics.last.label, contains('Matcher server'));
  });

  test('diagnostik biometrik menjelaskan remedi tanpa membuka template', () {
    final readiness = PosBiometricReadiness(
      device: const {
        'fingerprint': false,
        'face': false,
        'reason': 'Adapter vendor belum aktif.',
      },
      server: const {
        'boleh_enroll_pengguna_lain': false,
        'server_encryption_ready': false,
        'fingerprint_matcher_ready': false,
        'face_matcher_ready': false,
      },
    );
    final rows = readiness.diagnostics('FACE');
    expect(rows, hasLength(4));
    expect(rows.every((item) => !item.ready), isTrue);
    expect(rows[1].detail, contains('AIS_BIOMETRIC_MASTER_KEY'));
    expect(rows[2].detail, contains('Adapter vendor'));
    expect(rows.last.detail, contains('provider matcher'));
    expect(rows.map((item) => item.detail).join(), isNot(contains('base64')));
  });

  test('aturan biometrik jenis member dipetakan dari server dan cache', () {
    final server = Anggota.fromJson({
      'id': 7,
      'nama': 'Santri Contoh',
      'wajibPin': false,
      'wajibBiometricWajah': true,
      'wajibBiometricFingerprint': true,
    });
    expect(server.wajibBiometricWajah, isTrue);
    expect(server.wajibBiometricFingerprint, isTrue);

    final cache = Anggota.fromCache({
      'id': 7,
      'nama': 'Santri Contoh',
      'wajib_biometric_wajah': 1,
      'wajib_biometric_fingerprint': 1,
    });
    expect(cache.wajibBiometricWajah, isTrue);
    expect(cache.wajibBiometricFingerprint, isTrue);
  });

  test('adapter SecuGen hanya mempercayai endpoint HTTPS loopback', () {
    expect(
      SecuGenWebApiCapture.trustedLoopback(
        Uri.parse('https://127.0.0.1:8000/SGIFPCapture'),
      ),
      isTrue,
    );
    expect(
      SecuGenWebApiCapture.trustedLoopback(
        Uri.parse('https://localhost:8000/SGIFPCapture'),
      ),
      isTrue,
    );
    expect(
      SecuGenWebApiCapture.trustedLoopback(
        Uri.parse('https://scanner.example:8000/SGIFPCapture'),
      ),
      isFalse,
    );
  });

  test('respons SecuGen menghasilkan template ISO dan kualitas', () {
    final sample = SecuGenWebApiCapture.parseCaptureResponse(
      '{"ErrorCode":0,"TemplateBase64":"AQIDBA==","ImageQuality":78}',
    );
    expect(sample.modality, 'FINGERPRINT');
    expect(sample.templateFormat, 'ISO_19794_2');
    expect(sample.provider, 'SECUGEN_WEBAPI');
    expect(sample.qualityScore, 78);
  });

  test('respons error SecuGen tidak boleh menjadi template', () {
    expect(
      () => SecuGenWebApiCapture.parseCaptureResponse(
        '{"ErrorCode":54,"TemplateBase64":""}',
      ),
      throwsA(isA<PosBiometricUnavailable>()),
    );
  });

  test('checkout mengikat bukti biometrik ke kode transaksi dan ACK server',
      () {
    final source = File('lib/screens/keranjang_screen.dart').readAsStringSync();
    expect(source, contains("'reference_type': 'POS_PURCHASE'"));
    expect(source, contains("'reference_id': kodeUnik"));
    expect(source, contains("'biometric_face_event_id'"));
    expect(source, contains("'biometric_fingerprint_event_id'"));
    expect(source, contains("'pin_verification_event_id'"));
    expect(source, contains("aksi('biometrik_kemampuan')"));
    expect(source, contains("verificationReady('FACE')"));
    expect(source, contains(r"'clientMutationId': 'pos-pin-$kodeUnik'"));
    expect(source, contains("await ApiClient.instance.aksi('bayar', payload)"));
    expect(source, contains('Pembayaran sudah diterima server'));
  });

  test('verifikasi pilihan mengizinkan salah satu PIN atau Fingerprint tanpa meminta keduanya',
      () {
    final source = File('lib/screens/keranjang_screen.dart').readAsStringSync();
    expect(
      source.contains('return id == null ? null : <String, int>{};'),
      isFalse,
      reason: 'id verifikasi biometrik tidak boleh dibuang di jalur pilihan',
    );
    expect(source, contains('Pilih Verifikasi Pembayaran'));
    expect(source, contains("if (pilihan == 'PIN')"));
    expect(source, contains("bukti['pin_verification_event_id'] = pinEventId;"));
    expect(source, contains("? 'biometric_face_event_id'"));
    expect(source, contains(": 'biometric_fingerprint_event_id'"));
  });

  test('PIN mengikuti metode pembayaran dan dialog hanya menerima angka', () {
    final source = File('lib/screens/keranjang_screen.dart').readAsStringSync();
    expect(source, contains('_pinWajibUntukMetodeTerpilih'));
    expect(source, contains('FilteringTextInputFormatter.digitsOnly'));
    expect(source, contains('GridView.count('));
    expect(source, contains('PIN numerik'));
    expect(source, contains('if (!_bisaBayar) return;'));
    expect(source, contains('if (_bisaBayar) _bayar();'));
  });

  test('aturan PIN per cara bayar mendukung satu metode dan split', () {
    final tunai = CaraBayar(
      id: 1,
      nama: 'Tunai',
      manual: true,
    );
    final voucherSantri = CaraBayar(
      id: 2,
      nama: 'Voucher Santri',
      manual: false,
      wajibPin: true,
    );
    expect(pembayaranMemerlukanPin([tunai]), isFalse);
    expect(pembayaranMemerlukanPin([voucherSantri]), isTrue);
    expect(pembayaranMemerlukanPin([tunai, voucherSantri]), isTrue);
    expect(
        CaraBayar.fromJson({
          'id': 2,
          'nama': 'Voucher Santri',
          'manual': false,
          'wajibPin': true,
        }).wajibPin,
        isTrue);
  });

  test('form Jenis dan Tipe menyimpan scope cara bayar wajib PIN', () {
    final tipe =
        File('lib/screens/anggota/tab_tipe_member.dart').readAsStringSync();
    final jenis =
        File('lib/screens/anggota/tab_jenis_member.dart').readAsStringSync();
    expect(tipe, contains('daftarCaraPembayaranWajibPin'));
    expect(jenis, contains('daftar_cara_pembayaran_wajib_pin'));
    expect(tipe, contains('kosong = semua cara bayar'));
    expect(jenis, contains('kosong = semua cara bayar'));
  });
}
