import 'package:ebisnis/services/payload_pembayaran.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('payloadBayarAman dengan bukti verifikasi biometrik/PIN', () {
    test('menyertakan biometric_fingerprint_event_id pada transaksi normal', () {
      final awal = <String, dynamic>{
        'kodeUnik': 'EB261226203633TPTC',
        'id_member': 404,
        'caraBayar': 5,
        'total': 8000.0,
      };
      final hasil = payloadBayarAman(
        awal,
        melanjutkanDraft: false,
        buktiVerifikasi: const <String, int>{
          'biometric_fingerprint_event_id': 2,
        },
      );
      expect(hasil['kodeUnik'], 'EB261226203633TPTC');
      expect(hasil['biometric_fingerprint_event_id'], 2);
    });

    test('menghapus id draft tetapi tetap menjaga seluruh bukti biometrik/PIN', () {
      final awal = <String, dynamic>{
        'id': 99,
        'draftPembelianAnggotaKoperasi': 99,
        'kodeUnik': 'EB261226203633DRFT',
      };
      final hasil = payloadBayarAman(
        awal,
        melanjutkanDraft: true,
        buktiVerifikasi: const <String, int>{
          'biometric_fingerprint_event_id': 7,
          'pin_verification_event_id': 8,
        },
      );
      expect(hasil.containsKey('id'), isFalse);
      expect(hasil['draftPembelianAnggotaKoperasi'], 99);
      expect(hasil['biometric_fingerprint_event_id'], 7);
      expect(hasil['pin_verification_event_id'], 8);
    });
  });
}
