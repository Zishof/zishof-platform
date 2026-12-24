import 'bootstrap.dart';
import 'product_profile.dart';

/// Entrypoint POS Pondok Pesantren Mabda Al-Bahjah Bogor (TokoQu & KantinQu).
///
/// Satu binary melayani dua unit usaha pondok: TokoQu (ritel) dan KantinQu
/// (kantin). Pemisahan hak akses dilakukan di server lewat Tbmrole, bukan
/// binary terpisah.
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
