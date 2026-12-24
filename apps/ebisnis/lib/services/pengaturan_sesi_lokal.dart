import 'package:shared_preferences/shared_preferences.dart';

/// Pengaturan sesi lokal per perangkat.
///
/// Server belum memberi kontrak pasti masa berlaku token, jadi aplikasi
/// menerapkan batas lokal: token dilupakan bila app dibuka lagi setelah
/// terlalu lama ditutup/background.
class PengaturanSesiLokal {
  PengaturanSesiLokal._();
  static final PengaturanSesiLokal instance = PengaturanSesiLokal._();

  /// 6 jam (360 menit) -- sesuai permintaan pengguna: tab yang tidak dipakai
  /// lebih dari 6 jam wajib masuk ulang. Dibaca dari kunci yang SAMA
  /// (`session_timeout_minutes`) supaya nilai yang sudah tersimpan di
  /// perangkat tidak hilang; lihat [maxTimeoutMenit] untuk batas atasnya.
  static const defaultTimeoutMenit = 360;
  static const minTimeoutMenit = 1;
  static const maxTimeoutMenit = 10080; // 7 hari

  static const _kTimeoutMenit = 'session_timeout_minutes';
  static const _kTerakhirAktif = 'session_last_active_at';

  int timeoutMenit = defaultTimeoutMenit;

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    final tersimpan = sp.getInt(_kTimeoutMenit);
    await _bersihkanBawaanLama(sp, tersimpan);
    timeoutMenit = _normalisasi(tersimpan);
  }

  Future<void> simpanTimeoutMenit(int menit) async {
    timeoutMenit = _normalisasi(menit);
    final sp = await SharedPreferences.getInstance();
    await sp.setInt(_kTimeoutMenit, timeoutMenit);
  }

  /// Bersihkan nilai `session_timeout_minutes` lama yang belum pernah disentuh
  /// pengguna, supaya perangkat lama (pernah memakai bawaan 60 menit) ikut
  /// memakai bawaan baru 6 jam. Dipanggil sekali saat [muat] mendapati kunci
  /// tersimpan sama dengan nilai bawaan LAMA (60) -- nilai yang sengaja dipilih
  /// pengguna (mis. 120) tidak diubah.
  Future<void> _bersihkanBawaanLama(SharedPreferences sp, int? tersimpan) async {
    if (tersimpan == 60) {
      await sp.remove(_kTimeoutMenit);
    }
  }

  Future<void> catatAktifSekarang() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setInt(_kTerakhirAktif, DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> hapusCatatanAktif() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kTerakhirAktif);
  }

  Future<bool> sudahKedaluwarsa() async {
    await muat();
    final sp = await SharedPreferences.getInstance();
    final terakhirAktifMs = sp.getInt(_kTerakhirAktif);
    if (terakhirAktifMs == null) return false;

    final terakhirAktif = DateTime.fromMillisecondsSinceEpoch(terakhirAktifMs);
    final batas = Duration(minutes: timeoutMenit);
    return DateTime.now().difference(terakhirAktif) > batas;
  }

  /// Apakah sesi perangkat ini perlu dikunci ulang SEKARANG -- dipakai saat
  /// aplikasi kembali dari background/resume. Semantiknya sama dengan
  /// [sudahKedaluwarsa] (nama berbeda supaya pemanggil resume tidak tertukar
  /// dengan gerbang awal saat aplikasi dibuka dari nol).
  Future<bool> perluKunciUlang() => sudahKedaluwarsa();

  int _normalisasi(int? menit) {
    final nilai = menit ?? defaultTimeoutMenit;
    return nilai.clamp(minTimeoutMenit, maxTimeoutMenit).toInt();
  }
}
