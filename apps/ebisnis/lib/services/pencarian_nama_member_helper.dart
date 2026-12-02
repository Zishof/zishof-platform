/// Helper normalisasi dan ekspansi varian kata kunci nama untuk pencarian
/// Member Toko / Koperasi (baik ke API server maupun ke SQLite `anggota_cache`)
/// agar toleran terhadap variasi transliterasi nama Arab-Indonesia.
///
/// ### Kasus Nyata yang Diselesaikan (Yayasan Al-Bahjah An Nahl — APK Toko)
/// - Petugas mengetik `"fatimah"` saat hendak mengisi saldo voucher pegawai
///   bernama `"Fatimatuzzahra"`. Pencocokan substring biasa gagal karena
///   akhiran *ta marbuthah* saat disambung berubah menjadi `'t'`
///   (`fatimatuz...`), bukan `'h'` (`fatimah`).
/// - Variasi tanda hubung/spasi & huruf ganda seperti `"Aulia Az-Zahra"` vs
///   `"azzahra"`, `"Fathimah"` vs `"Fatimah"`, `"Khodijah"` vs `"Khadijah"`,
///   maupun `"Muhammad"` vs `"Mohamad"`.
class PencarianNamaMemberHelper {
  PencarianNamaMemberHelper._();

  /// Jumlah maksimum varian kata kunci yang dibangkitkan agar query tetap cepat.
  static const int maksVarianKataKunci = 4;

  /// Membangun daftar unik varian kata kunci (dimulai dari kata kunci asli,
  /// diikuti hingga 3 varian akar transliterasi yang aman).
  static List<String> bangunVarianKataKunci(String rawKeyword) {
    final asli = rawKeyword.trim();
    if (asli.isEmpty) return const <String>[];

    final unik = <String>[asli];
    final lower = asli.toLowerCase();
    final adaHuruf = RegExp(r'[a-z]').hasMatch(lower);
    if (!adaHuruf || lower.length < 4) {
      return unik;
    }

    void tambahJikaValid(String kandidat) {
      if (unik.length >= maksVarianKataKunci) return;
      final bersih = kandidat.trim();
      if (bersih.length < 4) return;
      if (unik.any((u) => u.toLowerCase() == bersih.toLowerCase())) return;
      unik.add(bersih);
    }

    // 1. Variasi tanda hubung & spasi ("az-zahra" <-> "azzahra", "nur hayati" -> "nurhayati")
    if (lower.contains('-')) {
      tambahJikaValid(lower.replaceAll('-', ''));
      tambahJikaValid(lower.replaceAll('-', ' '));
    } else if (lower.contains(' ')) {
      final rapat = lower.replaceAll(RegExp(r'\s+'), '');
      if (rapat.length >= 5) {
        tambahJikaValid(rapat);
      }
    }
    if (lower.startsWith('azz') && lower.length >= 6) {
      tambahJikaValid('az-${lower.substring(2)}');
      tambahJikaValid(lower.substring(2));
    } else if (lower.startsWith('ass') && lower.length >= 6) {
      tambahJikaValid('as-${lower.substring(2)}');
    }

    // 2. Normalisasi digraf transliterasi umum
    final normDigraf = _normalisasiDigraf(lower);
    if (normDigraf != lower) {
      tambahJikaValid(normDigraf);
    }

    // 3. Akhiran ta marbuthah "-ah" <-> "-at..." (mis. "fatimah" -> "fatima" cocok "Fatimatuzzahra")
    final basis = normDigraf;
    if (basis.length >= 6 && basis.endsWith('ah')) {
      tambahJikaValid(basis.substring(0, basis.length - 1));
    } else if (basis.length >= 9 &&
        (basis.contains('atuz') ||
            basis.contains('atus') ||
            basis.contains('atul') ||
            basis.contains('atur'))) {
      final idxAt = basis.indexOf('atu');
      if (idxAt >= 4) {
        tambahJikaValid('${basis.substring(0, idxAt + 1)}h');
        tambahJikaValid(basis.substring(0, idxAt + 1));
      }
    }

    // 4. Penyederhanaan konsonan ganda ("muhammad" -> "muhamad")
    final tanpaGanda = _sederhanakanHurufGanda(basis);
    if (tanpaGanda != basis) {
      tambahJikaValid(tanpaGanda);
    }

    if (unik.length < maksVarianKataKunci && lower.startsWith('fatim')) {
      tambahJikaValid('fathim');
    }

    return unik;
  }

  /// Memeriksa apakah [namaAtauKode] cocok dengan [kataKunci] baik secara
  /// langsung maupun melalui normalisasi transliterasi kanonik.
  static bool apakahCocokTransliterasi(String namaAtauKode, String kataKunci) {
    final kw = kataKunci.trim().toLowerCase();
    if (kw.isEmpty) return true;
    final targetLower = namaAtauKode.trim().toLowerCase();
    if (targetLower.contains(kw)) return true;
    for (final v in bangunVarianKataKunci(kataKunci)) {
      final vl = v.toLowerCase();
      if (targetLower.contains(vl) ||
          targetLower.replaceAll(RegExp(r'[-\s]+'), '').contains(
                vl.replaceAll(RegExp(r'[-\s]+'), ''),
              )) {
        return true;
      }
    }
    final kanonikTarget = normalisasiKanonik(namaAtauKode);
    final kanonikKw = normalisasiKanonik(kataKunci);
    return kanonikKw.length >= 4 && kanonikTarget.contains(kanonikKw);
  }

  /// Menghasilkan bentuk kanonik alfabetis (`[a-z0-9]`) tanpa spasi, tanda baca,
  /// gelar belakang setelah koma, maupun konsonan ganda.
  static String normalisasiKanonik(String teks) {
    if (teks.isEmpty) return '';
    var kerja = teks.trim();
    final idxKoma = kerja.indexOf(',');
    if (idxKoma > 0) {
      kerja = kerja.substring(0, idxKoma);
    }
    kerja = _normalisasiDigraf(kerja.toLowerCase());
    kerja = kerja.replaceAll(RegExp(r'[^a-z0-9]'), '');
    kerja = _sederhanakanHurufGanda(kerja);
    if (kerja.length >= 6 && kerja.endsWith('ah')) {
      kerja = kerja.substring(0, kerja.length - 1);
    }
    kerja = kerja
        .replaceAll('atuz', 'az')
        .replaceAll('atus', 'as')
        .replaceAll('atul', 'al');
    return kerja;
  }

  static String _normalisasiDigraf(String s) {
    return s
        .replaceAll('fath', 'fat')
        .replaceAll('th', 't')
        .replaceAll('dh', 'd')
        .replaceAll('dz', 'z')
        .replaceAll('khod', 'khad')
        .replaceAll('moham', 'muham');
  }

  static String _sederhanakanHurufGanda(String s) {
    if (s.length < 2) return s;
    final sb = StringBuffer();
    String? prev;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      final isHuruf = ch.codeUnitAt(0) >= 97 && ch.codeUnitAt(0) <= 122;
      if (isHuruf && ch == prev) continue;
      sb.write(ch);
      prev = ch;
    }
    return sb.toString();
  }
}
