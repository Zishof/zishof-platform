import 'package:ebisnis/services/pencarian_nama_member_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PencarianNamaMemberHelper — Transliterasi & Variasi Nama Member', () {
    test('mengetik "fatimah" menghasilkan varian yang cocok dengan "Fatimatuzzahra"', () {
      final varian = PencarianNamaMemberHelper.bangunVarianKataKunci('fatimah');
      expect(varian, contains('fatimah'));
      expect(varian, contains('fatima'));
      expect(
        PencarianNamaMemberHelper.apakahCocokTransliterasi(
          'Fatimatuzzahra',
          'fatimah',
        ),
        isTrue,
      );
      expect(
        PencarianNamaMemberHelper.apakahCocokTransliterasi(
          'Fatimah Amyra, S.Pd.',
          'fatimah',
        ),
        isTrue,
      );
    });

    test('mengetik "azzahra" cocok dengan "Aulia Az-Zahra, S.E."', () {
      expect(
        PencarianNamaMemberHelper.apakahCocokTransliterasi(
          'Aulia Az-Zahra, S.E.',
          'azzahra',
        ),
        isTrue,
      );
    });

    test('mengetik "nur hayati" cocok dengan "Nurhayati Ningsih, S.Kom."', () {
      expect(
        PencarianNamaMemberHelper.apakahCocokTransliterasi(
          'Nurhayati Ningsih, S.Kom.',
          'nur hayati',
        ),
        isTrue,
      );
    });

    test('jumlah varian dibatasi maksimal 4 agar hemat request jaringan', () {
      final varian =
          PencarianNamaMemberHelper.bangunVarianKataKunci('fathimatuzzahra');
      expect(
        varian.length,
        lessThanOrEqualTo(PencarianNamaMemberHelper.maksVarianKataKunci),
      );
    });
  });
}
