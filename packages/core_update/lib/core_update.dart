import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Info rilis terbaru dari GitHub Releases, dipakai menampilkan prompt
/// "Update Tersedia" dan auto-update komponen Windows -- lihat
/// [UpdateChecker.cekTerbaru].
class InfoUpdate {
  final String versi;
  final String catatanRilis;
  final String urlRilis;
  final String? urlApk;
  final String? sha256Apk;
  final String? urlExe;
  final String? sha256Exe;
  final String? urlPaketWindows;
  final String? sha256PaketWindows;
  const InfoUpdate({
    required this.versi,
    required this.catatanRilis,
    required this.urlRilis,
    this.urlApk,
    this.sha256Apk,
    this.urlExe,
    this.sha256Exe,
    this.urlPaketWindows,
    this.sha256PaketWindows,
  });
}

/// Cek rilis terbaru di GitHub Releases (padanan cek-manual `autoUpdater`
/// Electron. Pemanggil dapat memakai paket ZIP bertanda `update` untuk
/// mengganti komponen Windows secara otomatis, atau memakai aset APK/EXE
/// sebagai fallback instalasi manual.
class UpdateChecker {
  UpdateChecker._();

  /// [versiSaatIni] format "x.y.z" (tanpa build number `+n`). Mengembalikan
  /// `null` bila sudah versi terbaru, gagal jaringan, atau tak ada rilis --
  /// pemanggil TIDAK perlu membedakan alasannya, cukup anggap "tak ada
  /// pembaruan sesi ini" dan lanjut normal.
  /// [tagPrefix] -- utk VARIAN yang rilisnya bertag khusus (mis. `"apotik-"` ->
  /// tag `apotik-v1.33.0`, `"emedik-"` -> `emedik-v1.31.0`). Bila diisi, checker
  /// TIDAK memakai `releases/latest` (yang cuma satu rilis terbaru lintas semua
  /// varian -- bisa salah varian) melainkan MEMINDAI daftar rilis dan mengambil
  /// rilis ber-tag `<prefix>...` versi tertinggi. Bila null/kosong (varian yang
  /// asetnya menumpang rilis `v*` utama & dibedakan lewat [assetKeyword]),
  /// perilaku lama `releases/latest` dipakai.
  static Future<InfoUpdate?> cekTerbaru({
    required String repoOwner,
    required String repoName,
    required String versiSaatIni,
    String? assetKeyword,
    String? tagPrefix,
  }) async {
    try {
      final Map<String, dynamic>? rilis;
      final prefix = tagPrefix?.trim();
      final keyword = assetKeyword?.trim().toLowerCase();
      if (prefix != null && prefix.isNotEmpty) {
        rilis = await _rilisVarianTerbaru(
          repoOwner,
          repoName,
          prefix,
          assetKeyword: keyword,
        );
      } else {
        final resp = await http.get(
          Uri.parse(
              'https://api.github.com/repos/$repoOwner/$repoName/releases/latest'),
          headers: {'Accept': 'application/vnd.github+json'},
        ).timeout(const Duration(seconds: 10));
        rilis = resp.statusCode == 200
            ? jsonDecode(resp.body) as Map<String, dynamic>
            : null;
      }
      if (rilis == null) return null;
      final json = rilis;
      final tag = (json['tag_name'] as String? ?? '').trim();
      final versiTerbaru = _versiDariTag(tag);
      if (versiTerbaru.isEmpty || !_lebihBaru(versiTerbaru, versiSaatIni)) {
        return null;
      }

      final assets = (json['assets'] as List?) ?? [];
      final urlApk = pilihAssetSesuaiVarian(
        assets,
        ekstensi: const ['.apk'],
        keyword: keyword,
      );
      final assetApkData = _pilihAssetSesuaiVarianData(
        assets,
        ekstensi: const ['.apk'],
        keyword: keyword,
      );
      final urlExe = pilihAssetSesuaiVarian(
        assets,
        ekstensi: const ['.exe', '.msix'],
        keyword: keyword,
      );
      final assetExeData = _pilihAssetSesuaiVarianData(
        assets,
        ekstensi: const ['.exe', '.msix'],
        keyword: keyword,
      );
      final paketWindows = _pilihAssetData(
        assets,
        ekstensi: const ['.zip'],
        keyword: keyword,
        kataWajib: 'update',
      );

      return InfoUpdate(
        versi: versiTerbaru,
        catatanRilis: (json['body'] as String? ?? '').trim(),
        urlRilis: (json['html_url'] as String?) ??
            'https://github.com/$repoOwner/$repoName/releases/latest',
        urlApk: urlApk,
        sha256Apk:
            (assetApkData?['digest'] as String?)?.replaceFirst('sha256:', ''),
        urlExe: urlExe,
        sha256Exe:
            (assetExeData?['digest'] as String?)?.replaceFirst('sha256:', ''),
        urlPaketWindows: paketWindows?['browser_download_url'] as String?,
        sha256PaketWindows:
            (paketWindows?['digest'] as String?)?.replaceFirst('sha256:', ''),
      );
    } catch (_) {
      return null;
    }
  }

  /// Pindai daftar rilis, kembalikan rilis (non-draft) ber-tag `<prefix>...`
  /// dengan versi (x.y.z dari tag) TERTINGGI. `null` bila tak ada / gagal.
  static Future<Map<String, dynamic>?> _rilisVarianTerbaru(
      String repoOwner, String repoName, String prefix,
      {String? assetKeyword}) async {
    final resp = await http.get(
      Uri.parse(
          'https://api.github.com/repos/$repoOwner/$repoName/releases?per_page=50'),
      headers: {'Accept': 'application/vnd.github+json'},
    ).timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final list = jsonDecode(resp.body);
    if (list is! List) return null;
    return pilihRilisSesuaiKanal(list, prefix, assetKeyword: assetKeyword);
  }

  /// Memilih rilis dengan versi tertinggi hanya dari kanal [prefix] (atau
  /// rilis bundel `pos-desktop-v*` yang terbukti memiliki aset milik
  /// [assetKeyword] secara fail-closed).
  ///
  /// Dipisahkan dari akses jaringan agar isolasi kanal dapat dikunci melalui
  /// uji regresi: rilis Nahl yang lebih baru tidak boleh menjadi update untuk
  /// Al-Bahjah, dan sebaliknya.
  static Map<String, dynamic>? pilihRilisSesuaiKanal(
    List<dynamic> list,
    String prefix, {
    String? assetKeyword,
  }) {
    Map<String, dynamic>? terbaik;
    List<int> versiTerbaik = const [0, 0, 0];
    final keywordBersih = assetKeyword?.trim();
    for (final e in list) {
      if (e is! Map<String, dynamic>) continue;
      if (e['draft'] == true) continue;
      final tag = (e['tag_name'] as String? ?? '').trim();
      var cocokKanal = tag.startsWith(prefix);
      if (!cocokKanal &&
          keywordBersih != null &&
          keywordBersih.isNotEmpty &&
          tag.startsWith('pos-desktop-v')) {
        final assets = (e['assets'] as List?) ?? const [];
        cocokKanal = pilihAssetSesuaiVarian(
              assets,
              ekstensi: const ['.exe', '.msix', '.zip', '.apk'],
              keyword: keywordBersih,
            ) !=
            null;
      }
      if (!cocokKanal) continue;
      final v = _versiDariTag(tag);
      if (v.isEmpty) continue;
      final pv = _pecahVersi(v);
      if (terbaik == null || _bandingkan(pv, versiTerbaik) > 0) {
        terbaik = e;
        versiTerbaik = pv;
      }
    }
    return terbaik;
  }

  /// Ambil `x.y.z` pertama dari tag apa pun -- menangani `v1.33.0`,
  /// `apotik-v1.33.0`, `emedik-v1.31.0` secara seragam.
  static String _versiDariTag(String tag) {
    final m = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(tag);
    return m != null ? m.group(1)! : '';
  }

  static int _bandingkan(List<int> a, List<int> b) {
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i] ? 1 : -1;
    }
    return 0;
  }

  /// Memilih aset HANYA untuk varian yang diminta.
  ///
  /// Bila [keyword] terisi, fungsi ini bersifat fail-closed: tidak ada
  /// fallback ke aset varian pertama. Ini mencegah Al-Bahjah, Apotik,
  /// eMedik, atau Inventory & Sales mengunduh installer/APK eBisnis ketika
  /// rilis belum menyediakan paket varian yang sama.
  static String? pilihAssetSesuaiVarian(
    List<dynamic> assets, {
    required List<String> ekstensi,
    String? keyword,
  }) {
    String? fallback;
    final keywordNormal = _normalisasiNamaAsset(keyword ?? '');
    for (final ekst in ekstensi) {
      for (final a in assets) {
        final m = a as Map<String, dynamic>;
        final nama = (m['name'] as String? ?? '').toLowerCase();
        final url = m['browser_download_url'] as String?;
        if (url == null) continue;
        if (!nama.endsWith(ekst)) continue;
        fallback ??= url;
        if (keywordNormal.isEmpty ||
            _namaAssetSesuaiKanal(nama, keywordNormal)) {
          return url;
        }
      }
    }
    return keywordNormal.isEmpty ? fallback : null;
  }

  static bool _namaAssetSesuaiKanal(String nama, String keywordNormal) {
    final namaNormal = _normalisasiNamaAsset(nama);
    if (!namaNormal.contains(keywordNormal)) return false;
    // "TokoQu-Al-Bahjah-An-Nahl" mengandung "albahjah", tetapi merupakan
    // paket Nahl. Tolak eksplisit agar konfigurasi tag yang keliru sekalipun
    // tidak pernah mengganti instalasi Al-Bahjah dengan binary Nahl.
    if (keywordNormal == 'albahjah' && namaNormal.contains('nahl')) {
      return false;
    }
    return true;
  }

  static Map<String, dynamic>? _pilihAssetSesuaiVarianData(
    List<dynamic> assets, {
    required List<String> ekstensi,
    String? keyword,
  }) {
    Map<String, dynamic>? fallback;
    final keywordNormal = _normalisasiNamaAsset(keyword ?? '');
    for (final ekst in ekstensi) {
      for (final a in assets) {
        if (a is! Map<String, dynamic>) continue;
        final nama = (a['name'] as String? ?? '').toLowerCase();
        final url = a['browser_download_url'] as String?;
        if (url == null) continue;
        if (!nama.endsWith(ekst)) continue;
        fallback ??= a;
        if (keywordNormal.isEmpty ||
            _namaAssetSesuaiKanal(nama, keywordNormal)) {
          return a;
        }
      }
    }
    return keywordNormal.isEmpty ? fallback : null;
  }

  static Map<String, dynamic>? _pilihAssetData(
    List<dynamic> assets, {
    required List<String> ekstensi,
    String? keyword,
    String? kataWajib,
  }) {
    final keywordNormal = _normalisasiNamaAsset(keyword ?? '');
    final wajibNormal = _normalisasiNamaAsset(kataWajib ?? '');
    for (final a in assets) {
      if (a is! Map<String, dynamic>) continue;
      final nama = (a['name'] as String? ?? '').toLowerCase();
      final namaNormal = _normalisasiNamaAsset(nama);
      if (!ekstensi.any(nama.endsWith)) continue;
      if (keywordNormal.isNotEmpty && !namaNormal.contains(keywordNormal)) {
        continue;
      }
      if (wajibNormal.isNotEmpty && !namaNormal.contains(wajibNormal)) continue;
      if (a['browser_download_url'] is String) return a;
    }
    return null;
  }

  static String _normalisasiNamaAsset(String nilai) =>
      nilai.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static bool _lebihBaru(String a, String b) {
    final pa = _pecahVersi(a);
    final pb = _pecahVersi(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i] > pb[i];
    }
    return false;
  }

  static List<int> _pecahVersi(String v) {
    final bersih = v.split('+').first;
    final bagian = bersih.split('.');
    return List.generate(
        3, (i) => i < bagian.length ? (int.tryParse(bagian[i]) ?? 0) : 0);
  }
}

/// Mengunduh paket komponen Windows dan memverifikasi SHA-256 dari metadata
/// GitHub sebelum paket diserahkan kepada helper eksternal.
class WindowsUpdatePackage {
  WindowsUpdatePackage._();

  static Future<File> unduhDanVerifikasi({
    required String url,
    required String sha256Diharapkan,
    required String versi,
  }) async {
    final tujuan = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}pos-update-$versi.zip');
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      request.headers['Accept'] = 'application/octet-stream';
      final response =
          await client.send(request).timeout(const Duration(minutes: 5));
      if (response.statusCode != 200) {
        throw HttpException(
            'Unduhan pembaruan gagal (${response.statusCode}).');
      }
      final sink = tujuan.openWrite();
      await response.stream.pipe(sink);
    } finally {
      client.close();
    }
    final aktual =
        (await sha256.bind(tujuan.openRead()).first).toString().toLowerCase();
    if (aktual != sha256Diharapkan.trim().toLowerCase()) {
      await tujuan.delete();
      throw const FormatException(
          'SHA-256 paket pembaruan tidak cocok. Instalasi dibatalkan.');
    }
    return tujuan;
  }

  static Future<File> unduhDanVerifikasiSetupExe({
    required String urlExe,
    required String? sha256Diharapkan,
    required String versi,
  }) async {
    var ekspektasi = sha256Diharapkan?.trim().toLowerCase();
    if (ekspektasi == null || ekspektasi.length != 64) {
      try {
        final respSha = await http
            .get(Uri.parse('$urlExe.sha256.txt'))
            .timeout(const Duration(seconds: 15));
        if (respSha.statusCode == 200) {
          final m =
              RegExp(r'\b([a-fA-F0-9]{64})\b').firstMatch(respSha.body.trim());
          if (m != null) ekspektasi = m.group(1)!.toLowerCase();
        }
      } catch (_) {}
    }

    final tujuan = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}pos-setup-$versi.exe');
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(urlExe));
      request.headers['Accept'] = 'application/octet-stream';
      final response =
          await client.send(request).timeout(const Duration(minutes: 8));
      if (response.statusCode != 200) {
        throw HttpException(
            'Unduhan installer gagal (${response.statusCode}).');
      }
      final sink = tujuan.openWrite();
      await response.stream.pipe(sink);
    } finally {
      client.close();
    }

    if (ekspektasi != null && ekspektasi.length == 64) {
      final aktual =
          (await sha256.bind(tujuan.openRead()).first).toString().toLowerCase();
      if (aktual != ekspektasi) {
        await tujuan.delete();
        throw const FormatException(
            'SHA-256 installer tidak cocok. Pembaruan dibatalkan demi keamanan.');
      }
    }
    return tujuan;
  }
}

/// Mengunduh paket instalasi Android (`.apk`) langsung di dalam aplikasi POS
/// dengan progres persentase secara real-time, memvalidasi kesesuaian kanal
/// varian aplikasi secara fail-closed (mencegah APK varian lain terpasang),
/// serta memverifikasi integritas SHA-256 sebelum diserahkan ke Package
/// Installer bawaan Android.
class AndroidUpdatePackage {
  AndroidUpdatePackage._();

  static Future<File> unduhDanVerifikasiApk({
    required String urlApk,
    required String? sha256Diharapkan,
    required String versi,
    required String direktoriTujuan,
    String? assetKeyword,
    void Function(int diterimaBytes, int? totalBytes)? onProgress,
  }) async {
    final uri = Uri.parse(urlApk);
    final segmenNama = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last.toLowerCase()
        : '';
    final keywordNormal =
        UpdateChecker._normalisasiNamaAsset(assetKeyword ?? '');
    if (keywordNormal.isNotEmpty &&
        segmenNama.isNotEmpty &&
        !UpdateChecker._namaAssetSesuaiKanal(segmenNama, keywordNormal)) {
      throw FormatException(
          'Berkas APK ($segmenNama) bukan untuk kanal varian ini.');
    }

    var ekspektasi = sha256Diharapkan?.trim().toLowerCase();
    if (ekspektasi == null || ekspektasi.length != 64) {
      try {
        final respSha = await http
            .get(Uri.parse('$urlApk.sha256.txt'))
            .timeout(const Duration(seconds: 15));
        if (respSha.statusCode == 200) {
          final m =
              RegExp(r'\b([a-fA-F0-9]{64})\b').firstMatch(respSha.body.trim());
          if (m != null) ekspektasi = m.group(1)!.toLowerCase();
        }
      } catch (_) {}
    }

    final dir = Directory(direktoriTujuan);
    await dir.create(recursive: true);
    // Bersihkan sisa unduhan APK versi lama di cache agar hemat ruang penyimpanan tablet.
    try {
      await for (final entri in dir.list()) {
        if (entri is File &&
            entri.path.toLowerCase().endsWith('.apk') &&
            !entri.path.endsWith('pos-update-$versi.apk')) {
          try {
            await entri.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}

    final versiAman = versi.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final sementara = File(
        '${dir.path}${Platform.pathSeparator}pos-update-$versiAman.apk.part');
    final tujuan =
        File('${dir.path}${Platform.pathSeparator}pos-update-$versiAman.apk');

    // Bila berkas APK versi yang sama sudah terunduh utuh sebelumnya dan SHA-256 cocok,
    // langsung pakai tanpa mengunduh ulang.
    if (await tujuan.exists() &&
        ekspektasi != null &&
        ekspektasi.length == 64) {
      try {
        final aktualLama = (await sha256.bind(tujuan.openRead()).first)
            .toString()
            .toLowerCase();
        if (aktualLama == ekspektasi) {
          final len = await tujuan.length();
          onProgress?.call(len, len);
          return tujuan;
        }
      } catch (_) {}
    }

    if (await sementara.exists()) {
      try {
        await sementara.delete();
      } catch (_) {}
    }

    final client = http.Client();
    try {
      final request = http.Request('GET', uri);
      request.headers['Accept'] = 'application/octet-stream';
      final response =
          await client.send(request).timeout(const Duration(minutes: 10));
      if (response.statusCode != 200) {
        throw HttpException(
            'Unduhan APK gagal (HTTP ${response.statusCode}).');
      }
      final total = response.contentLength;
      var diterima = 0;
      final sink = sementara.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          diterima += chunk.length;
          onProgress?.call(diterima, total != null && total > 0 ? total : null);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } finally {
      client.close();
    }

    if (ekspektasi != null && ekspektasi.length == 64) {
      final aktual = (await sha256.bind(sementara.openRead()).first)
          .toString()
          .toLowerCase();
      if (aktual != ekspektasi) {
        try {
          await sementara.delete();
        } catch (_) {}
        throw const FormatException(
            'Verifikasi keamanan SHA-256 APK tidak cocok. Pembaruan dibatalkan.');
      }
    }

    if (await tujuan.exists()) {
      try {
        await tujuan.delete();
      } catch (_) {}
    }
    return sementara.rename(tujuan.path);
  }
}
