import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Identitas fisik perangkat (padanan `identitas-mesin.json` Electron) --
/// [idMesin] UUID v4 dibuat SEKALI lalu disimpan permanen (membedakan
/// beberapa mesin/HP kasir di satu toko yang sama walau admin memberi nama
/// yang sama pada dua mesin); [namaMesin] label yang bisa diubah admin,
/// dikirim di setiap transaksi (field `namaMesin`) supaya laporan bisa
/// membedakan "transaksi dari mesin ini vs mesin lain".
///
/// Ketahanan mati listrik:
/// `shared_preferences_windows` menulis `shared_preferences.json` secara
/// langsung tanpa atomic rename, sehingga mati listrik mendadak dapat
/// mengorupsi berkas tersebut dan memicu pembuatan UUID baru saat aplikasi
/// menyala kembali (membuat sesi kas aktif terkunci "Kas Aktif di Perangkat
/// Lain"). Karena itu identitas perangkat kini juga dicadangkan secara atomik
/// (`tulis-temp-lalu-rename`) ke `identitas_mesin_permanen.json` dan dipulihkan
/// otomatis bila `SharedPreferences` ter-reset, serta memakai hostname OS
/// sebagai fallback nama perangkat default bila admin belum menyetel nama.
class IdentitasMesin {
  IdentitasMesin._();
  static final IdentitasMesin instance = IdentitasMesin._();

  static const _kunciId = 'identitas_mesin_id';
  static const _kunciNama = 'identitas_mesin_nama';
  static const _namaBerkasCadangan = 'identitas_mesin_permanen.json';

  String? _idMesin;
  String? _namaMesin;

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    final cadangan = await _bacaCadanganPermanen();

    var idSp = (sp.getString(_kunciId) ?? '').trim();
    final idCadangan = (cadangan['id'] ?? '').trim();
    if (idSp.isEmpty && idCadangan.isNotEmpty) {
      idSp = idCadangan;
      await sp.setString(_kunciId, idSp);
    } else if (idSp.isEmpty) {
      idSp = const Uuid().v4();
      await sp.setString(_kunciId, idSp);
    }
    _idMesin = idSp;

    var namaSp = (sp.getString(_kunciNama) ?? '').trim();
    final namaCadangan = (cadangan['nama'] ?? '').trim();
    if (namaSp.isEmpty && namaCadangan.isNotEmpty) {
      namaSp = namaCadangan;
      await sp.setString(_kunciNama, namaSp);
    } else if (namaSp.isEmpty) {
      namaSp = _hostnamePerangkatAman();
      if (namaSp.isNotEmpty) {
        await sp.setString(_kunciNama, namaSp);
      }
    }
    _namaMesin = namaSp;

    if (idCadangan != idSp || (namaSp.isNotEmpty && namaCadangan != namaSp)) {
      await _tulisCadanganPermanenAtomik(id: idSp, nama: namaSp);
    }
  }

  String get idMesin => _idMesin ?? '';
  String get namaMesin => _namaMesin ?? '';

  Future<void> simpanNamaMesin(String nama) async {
    final bersih = nama.trim();
    _namaMesin = bersih;
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunciNama, bersih);
    if ((_idMesin ?? '').isNotEmpty) {
      await _tulisCadanganPermanenAtomik(id: _idMesin!, nama: bersih);
    }
  }

  static String _hostnamePerangkatAman() {
    try {
      final h = Platform.localHostname.trim();
      if (h.isEmpty || h.toLowerCase() == 'localhost') return '';
      return h.length > 150 ? h.substring(0, 150) : h;
    } catch (_) {
      return '';
    }
  }

  static Future<File?> _berkasCadangan() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, _namaBerkasCadangan));
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, String>> _bacaCadanganPermanen() async {
    try {
      final file = await _berkasCadangan();
      if (file == null || !await file.exists()) return const {};
      final isi = (await file.readAsString()).trim();
      if (isi.isEmpty) return const {};
      final data = jsonDecode(isi);
      if (data is! Map) return const {};
      return {
        'id': '${data['id'] ?? ''}'.trim(),
        'nama': '${data['nama'] ?? ''}'.trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  static Future<void> _tulisCadanganPermanenAtomik({
    required String id,
    required String nama,
  }) async {
    try {
      final file = await _berkasCadangan();
      if (file == null) return;
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      final payload = jsonEncode({
        'id': id,
        'nama': nama,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await tmp.writeAsString(payload, flush: true);
      if (await file.exists()) {
        try {
          await tmp.rename(file.path);
          return;
        } catch (_) {
          await file.delete();
        }
      }
      await tmp.rename(file.path);
    } catch (_) {
      // Upaya terbaik; SharedPreferences tetap menjadi penyimpanan utama.
    }
  }
}
