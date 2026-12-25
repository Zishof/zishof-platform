import 'bootstrap.dart';
import 'product_profile.dart';

/// Entrypoint POS Pondok Pesantren Mabda Al-Bahjah Bogor (Unit Usaha).
///
/// Satu binary melayani tiga unit: TokoQu (ritel), KantinQu (kantin), dan
/// Apotik/Poskestren (penyerahan obat). Pemisahan hak akses dilakukan di
/// server lewat Tbmrole, bukan binary terpisah -- role apotik melihat menu
/// apotik_*, role kasir melihat menu POS. Fitur apotik ikut dirakit supaya
/// Poskestren tetap bisa bekerja local-first (offline-first) seperti POS.
///
/// Build Windows:
///   flutter build windows --release -t lib/main_mabda.dart
///     --dart-define=EBISNIS_VARIANT=mabda
/// Build Android:
///   flutter build apk --release --flavor mabda -t lib/main_mabda.dart
///     --dart-define=EBISNIS_VARIANT=mabda
///
/// Server bawaan: https://mabda-bogor.albahjah.or.id/mabda
Future<void> main() async {
  await bootstrap(const AppProductProfile.mabda());
}
