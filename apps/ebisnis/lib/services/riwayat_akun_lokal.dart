import 'package:shared_preferences/shared_preferences.dart';

/// Riwayat akun yang PERNAH berhasil masuk di perangkat ini.
///
/// <h3>Kenapa ada</h3>
/// Permintaan pengguna: "password untuk login mungkin bisa untuk otomatis atau
/// sudah ada riwayat". Yang aman dilakukan tanpa mengorbankan keamanan adalah
/// menyimpan **username** yang pernah berhasil login (paling banyak
/// [_maksEntri], terbaru di depan) dan menyarankannya di layar Masuk -- bukan
/// menyimpan kata sandi. Kata sandi tidak pernah disimpan dalam bentuk yang
/// dapat dikembalikan; yang tersimpan untuk keperluan buka kunci luring
/// hanyalah bukti PBKDF2 di [VerifikatorSandiLokal] (paket core_auth).
///
/// <h3>Kapan dicatat</h3>
/// HANYA setelah server menerima kredensial (login daring berhasil) atau
/// setelah buka kunci berhasil ([LayarKunciScreen]) -- bukan saat login gagal,
/// supaya daftar saran tidak terisi username salah ketik.
///
/// <h3>Kapan dihapus</h3>
/// Saat [lupakanSemua] dipanggil (mis. pengguna menekan "Hapus riwayat" di
/// daftar akun). Keluar akun biasa TIDAK menghapus riwayat -- justru itu
/// gunanya.
class RiwayatAkunLokal {
  RiwayatAkunLokal._();

  static final RiwayatAkunLokal instance = RiwayatAkunLokal._();

  /// Jumlah maksimum username yang disimpan. Cukup untuk seluruh kasir yang
  /// bergantian memakai satu tablet kasir, tanpa memperbesar berkas preferensi.
  static const int _maksEntri = 5;

  static const _kunci = 'riwayat_akun_lokal_v1';

  List<String> _cache = const [];
  bool _sudahMuat = false;

  /// Daftar username, terbaru di posisi pertama. Kosong bila belum pernah ada.
  List<String> get daftar => List<String>.unmodifiable(_cache);

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    final mentah = sp.getStringList(_kunci) ?? const [];
    _cache = mentah
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    _sudahMuat = true;
  }

  /// Catat [username] sebagai pernah berhasil masuk. Dipanggil SESUDAH server
  /// menerima kredensial; aman dipanggil berulang (entri lama dipindah ke depan,
  /// tidak diduplikasi).
  Future<void> catat(String username) async {
    final bersih = username.trim();
    if (bersih.isEmpty) return;
    if (!_sudahMuat) await muat();
    final baru = <String>[
      bersih,
      ..._cache.where(
          (e) => e.toLowerCase() != bersih.toLowerCase()),
    ];
    _cache = baru.take(_maksEntri).toList(growable: false);
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(_kunci, _cache);
  }

  /// Hapus satu username dari riwayat (mis. akun milik orang lain di tablet
  /// yang sama).
  Future<void> lupakan(String username) async {
    final target = username.trim().toLowerCase();
    if (target.isEmpty) return;
    if (!_sudahMuat) await muat();
    _cache = _cache
        .where((e) => e.toLowerCase() != target)
        .toList(growable: false);
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(_kunci, _cache);
  }

  /// Kosongkan seluruh riwayat akun di perangkat ini.
  Future<void> lupakanSemua() async {
    _cache = const [];
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kunci);
  }
}
