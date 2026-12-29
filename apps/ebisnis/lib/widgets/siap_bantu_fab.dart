import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_db/core_db.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api_client.dart';
import '../app_setting.dart';
import '../screens/bantuan_kontekstual.dart';
import '../screens/bantuan_screen.dart';
import '../services/server_config.dart';
import '../services/status_jaringan.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// Layanan "Siap Bantu" — tombol mengambang Operator Sistem (chatbot AI) di
/// sudut kanan-bawah, seragam dengan FAB `.ec-ai-fab` pada portal eSuite.id /
/// eCampus / eSchool.
///
/// Perilaku:
/// * Satu tombol bulat 62px (ikon avatar tersenyum ber-headset, titik hijau
///   "online" + lencana gelembung "Siap Bantu!").
/// * Ketuk -> panel obrolan (bukan halaman baru) berisi pertanyaan terpopuler
///   untuk portal `EBISNIS_POS` (diambil dari `<context>/asisten-ai`) dan
///   kolom tanya-jawab.
/// * Tetap ada tautan "Bantuan Halaman Ini / Semua Bantuan" ke [BantuanScreen]
///   agar panduan lokal aplikasi tidak hilang.
///
/// Sengaja TIDAK memakai [FloatingActionButton] (lihat catatan di
/// `bantuan_fab.dart`): layar tertentu sudah punya FAB sendiri dan dua FAB
/// dalam satu pohon widget memicu bentrok `heroTag`. Widget ini menggantikan
/// tombol "?" mengambang lama pada [AppShell].
class SiapBantuFab extends StatefulWidget {
  /// Nama enum menu aktif (mis. `kasir`), dipakai untuk tautan bantuan lokal.
  final String menuId;

  /// Judul halaman, dipakai sebagai konteks pertanyaan & judul bantuan.
  final String judul;

  /// Mode popup dialog tersemat ketika dipicu dari tombol "Tanya / Bantuan"
  /// di atas dialog modal atau layar tanpa AppShell.
  final bool embedDialogMode;

  /// Pertanyaan awal notifikasi/galat yang otomatis dikirim saat popup dibuka.
  final String initialAsk;

  const SiapBantuFab({
    super.key,
    required this.menuId,
    required this.judul,
    this.embedDialogMode = false,
    this.initialAsk = '',
  });

  static _SiapBantuFabState? _activeInstance;

  /// Menyusun kalimat pertanyaan standar untuk tombol "Tanya / Bantuan".
  static String susunPromptNotifikasi(
    String pesan, {
    String judul = 'Notifikasi Sistem',
  }) {
    final j = judul.trim();
    var p = pesan.trim();
    if (p.length > 1800) {
      p = '${p.substring(0, 1800)}...';
    }
    if (p.isEmpty) {
      return 'Mohon bantuan Operator Sistem terkait halaman ini.';
    }
    return 'Mohon jelaskan maksud notifikasi/pesan berikut pada halaman ini dan langkah yang harus saya lakukan:\n'
        '${j.isNotEmpty ? "[$j] " : ""}$p';
  }

  /// Menjamin minimal 5 pertanyaan lanjutan yang 100% terkait dengan topik
  /// pertanyaan sebelumnya pada aplikasi POS (menggabungkan balasan server
  /// dengan kandidat kontekstual lokal tanpa duplikasi).
  static List<String> susunPertanyaanLanjutanTerkaitMinLima(
    String pertanyaanSebelumnya, {
    List<String> dariServer = const <String>[],
    String balasanAi = '',
  }) {
    final hasil = <String>[];
    final sudahNorm = <String>{};
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final normTanya = norm(pertanyaanSebelumnya);
    if (normTanya.isNotEmpty) sudahNorm.add(normTanya);

    void tambahUnik(Iterable<String> kandidat) {
      for (final raw in kandidat) {
        if (hasil.length >= 6) return;
        final t = raw.trim();
        final n = norm(t);
        if (t.length < 12 || n.isEmpty || sudahNorm.contains(n)) continue;
        hasil.add(t);
        sudahNorm.add(n);
      }
    }

    tambahUnik(dariServer);

    final gabung =
        '${pertanyaanSebelumnya.toLowerCase()} ${balasanAi.toLowerCase()}';
    if (RegExp(r'\b(stok|opname|habis|menipis|gudang|mutasi|expired|kadaluarsa|kulakan)\b')
        .hasMatch(gabung)) {
      tambahUnik(const [
        'Daftar produk apa saja yang stoknya habis atau di bawah stok minimum saat ini?',
        'Bagaimana langkah membuat dokumen Stok Opname dan mencetak berita acara selisih stok?',
        'Bagaimana alur input Faktur Kulakan / Pembelian barang hingga stok otomatis bertambah?',
        'Bagaimana cara melakukan mutasi stok antar gudang atau antar cabang/outlet?',
        'Apakah ada produk yang mendekati tanggal kedaluwarsa (expired) di gudang saat ini?',
        'Berapa total omzet penjualan hari ini pada produk-produk utama di toko aktif?',
      ]);
    } else if (RegExp(r'\b(sesi\s+kas|buka\s+kas|tutup\s+kas|setoran|selisih\s+kas|laci)\b')
        .hasMatch(gabung)) {
      tambahUnik(const [
        'Siapa kasir yang sedang membuka sesi kas aktif saat ini beserta modal awalnya?',
        'Bagaimana cara menutup sesi kas akhir shift dan mencocokkan selisih uang fisik laci?',
        'Mengapa muncul peringatan sesi kas masih terbuka di perangkat lain dan bagaimana solusinya?',
        'Bagaimana cara mencatat pengeluaran kas kecil operasional langsung dari layar kasir?',
        'Berapa ringkasan penerimaan tunai vs non-tunai pada sesi kas hari ini?',
        'Bagaimana prosedur supervisor mengoreksi atau menutup paksa sesi kas yang menggantung?',
      ]);
    } else if (RegExp(r'\b(member|pelanggan|piutang|hutang|kasbon|saldo|topup|voucher)\b')
        .hasMatch(gabung)) {
      tambahUnik(const [
        'Bagaimana cara mengecek sisa saldo deposit, cashback, dan limit piutang member/santri?',
        'Mengapa metode pembayaran Kasbon / Potong Saldo ditolak untuk tipe member tertentu?',
        'Bagaimana langkah melakukan Topup saldo kartu member/santri dan konfirmasi pembayarannya?',
        'Bagaimana cara mencatat pelunasan piutang/cicilan pelanggan di modul POS?',
        'Bagaimana cara mengatur batas maksimal transaksi harian pada kartu santri/member?',
        'Tampilkan riwayat transaksi terbaru pelanggan/member pada sesi kas hari ini.',
      ]);
    } else if (RegExp(r'\b(login|masuk|password|kata\s+sandi|akun|hak\s+akses|toko\s+aktif)\b')
        .hasMatch(gabung)) {
      tambahUnik(const [
        'Bagaimana solusi jika lupa password atau belum dapat masuk ke aplikasi POS?',
        'Mengapa daftar toko/outlet tidak muncul pada akun kasir saya dan cara mengaturnya?',
        'Mengapa aksi tertentu ditolak karena akun belum memiliki kewenangan grup pengguna?',
        'Bagaimana cara memastikan pengaturan alamat server POS sudah tersambung dengan benar?',
        'Apakah kasir tetap dapat mencatat transaksi saat koneksi internet terputus (offline)?',
        'Bagaimana cara mengganti kata sandi akun kasir/supervisor dengan aman?',
      ]);
    } else {
      tambahUnik(const [
        'Berapa rincian omzet penjualan hari ini per metode pembayaran (Tunai, QRIS, Transfer, Saldo)?',
        'Apa saja 10 produk terlaris hari ini beserta sisa stoknya di outlet aktif?',
        'Apakah ada transaksi pending lokal atau pesanan tertahan yang belum diselesaikan?',
        'Bagaimana status sesi kas kasir yang sedang buka dan total uang kas saat ini?',
        'Produk apa saja yang stoknya habis atau berada di bawah batas stok minimum?',
        'Bagaimana cara membatalkan/retur transaksi penjualan atau mencetak ulang struk kasir?',
      ]);
    }
    return hasil;
  }

  static const String _prefsAnswerCacheKey = 'pos_operator_answer_kb_v1';
  static final Map<String, String> _memAnswerCache = <String, String>{};
  static bool _prefsLoaded = false;

  /// Kapasitas matriks sintesis 7-dimensi murni yang 100% unik per kombinasi di POS:
  /// 20 Modul POS x 18 Skenario Maksud x 8 Peran Pengguna x 20 Konteks Layar x 3 Tahap Diagnostik
  /// x 10 Kondisi Gerbang Operasional x 6 Pola Frasa Pertanyaan = 10.368.000 pasangan pertanyaan-jawaban unik.
  static int hitungKapasitasMatriksUnikMurni() =>
      _posDomainModules.length *
      _posIntentScenarios.length *
      _posRolePerspectives.length *
      _posSurfaceContexts.length *
      _posDiagnosticStages.length *
      _posOperationalConditions.length *
      _posQuestionPhrasings.length;

  /// Kapasitas total variasi pertanyaan & jawaban lokal offline POS (>= 10.368.000+ variasi unik).
  static int hitungKapasitasVariasiJawabanLokal() {
    int extraQa = 0;
    for (final spec in spesifikasiBantuanMenu.values) {
      extraQa += spec.tanyaJawabTambahan.length;
    }
    return hitungKapasitasMatriksUnikMurni() + extraQa;
  }

  /// Merender pertanyaan kanonik unik ke-[index] (0 .. 10.367.999) secara bijektif 1-ke-1.
  static String renderPertanyaanKanonikUnikBerdasarkanIndeks(int index) {
    final c = _dekodeKoordinatPos(index);
    final dom = _posDomainModules[c[0]];
    final intent = _posIntentScenarios[c[1]];
    final role = _posRolePerspectives[c[2]];
    final ctx = _posSurfaceContexts[c[3]];
    final stage = _posDiagnosticStages[c[4]];
    final cond = _posOperationalConditions[c[5]];
    final phrase = _posQuestionPhrasings[c[6]];
    return phrase[2]
        .replaceAll('{MAKSUD}', intent[1])
        .replaceAll('{OBJEK}', dom[3])
        .replaceAll('{MENU}', dom[2])
        .replaceAll('{KONTEKS}', ctx[1])
        .replaceAll('{PERAN}', role[1])
        .replaceAll('{KONDISI}', '${cond[1]} — ${stage[1]}');
  }

  /// Merender variasi jawaban lokal ke-[index] (0 .. 10.367.999) secara bijektif 1-ke-1
  /// sehingga seluruh 10.368.000 variasi dijamin 100% berbeda dan unik.
  static String renderVariasiUnikBerdasarkanIndeks(int index) {
    final c = _dekodeKoordinatPos(index);
    return _susunVariasiKombinatorialPos(
      domIdx: c[0],
      intIdx: c[1],
      roleIdx: c[2],
      ctxIdx: c[3],
      stageIdx: c[4],
      condIdx: c[5],
      phraseIdx: c[6],
      judulHalaman: '',
    );
  }

  static List<int> _dekodeKoordinatPos(int index) {
    final int total = hitungKapasitasMatriksUnikMurni();
    final int idx = ((index % total) + total) % total;
    final int phraseIdx = idx % _posQuestionPhrasings.length;
    int rem = idx ~/ _posQuestionPhrasings.length;
    final int condIdx = rem % _posOperationalConditions.length;
    rem = rem ~/ _posOperationalConditions.length;
    final int stIdx = rem % _posDiagnosticStages.length;
    rem = rem ~/ _posDiagnosticStages.length;
    final int ctxIdx = rem % _posSurfaceContexts.length;
    rem = rem ~/ _posSurfaceContexts.length;
    final int roleIdx = rem % _posRolePerspectives.length;
    rem = rem ~/ _posRolePerspectives.length;
    final int intIdx = rem % _posIntentScenarios.length;
    final int domIdx = rem ~/ _posIntentScenarios.length;
    return <int>[domIdx, intIdx, roleIdx, ctxIdx, stIdx, condIdx, phraseIdx];
  }

  static String _normTeksKb(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _apakahJawabanTercemarSesiTamu(String teks) {
    final low = teks.toLowerCase();
    return low.contains('pengunjung (tamu)') ||
        low.contains('sebagai pengunjung') ||
        low.contains('pada sesi ini anda') ||
        low.contains('belum masuk dengan akun') ||
        low.contains('karena belum login') ||
        low.contains('di halaman aplikasi mobile') ||
        low.contains('dev.ecampus.id') ||
        low.contains('demo.ecampus.id');
  }

  static Future<void> simpanJawabanTerverifikasiKeCacheLokal(
    String pertanyaan,
    String jawaban,
  ) async {
    final q = pertanyaan.trim();
    var a = jawaban.trim();
    if (q.length < 15 || q.length > 220 || a.length < 180) return;
    if (q.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) return;
    if (RegExp(r'\b\d{6,}\b').hasMatch(q) ||
        RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}').hasMatch(q)) {
      return;
    }
    if (a.contains('DATA RIIL') || a.contains('Data Riil')) {
      final parts = a.split('\n---\n');
      if (parts.length == 2 && parts[1].trim().length >= 160) {
        a = parts[1].trim();
      } else {
        return;
      }
    }
    if (RegExp(r'\b\d{8,}\b').hasMatch(a) ||
        _apakahJawabanTercemarSesiTamu(a)) {
      return;
    }
    final norm = _normTeksKb(q);
    if (norm.length < 10) return;
    _memAnswerCache[norm] = a;
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(milliseconds: 200));
      final raw = prefs.getString(_prefsAnswerCacheKey);
      final map = <String, String>{};
      if (raw != null && raw.isNotEmpty) {
        final dec = jsonDecode(raw);
        if (dec is Map) {
          dec.forEach((k, v) {
            if (k is String && v is String) map[k] = v;
          });
        }
      }
      map[norm] = a;
      while (map.length > 80) {
        map.remove(map.keys.first);
      }
      await prefs.setString(_prefsAnswerCacheKey, jsonEncode(map));
    } catch (_) {}
  }

  static Future<void> _pastikanCacheLokalTermuat() async {
    if (_prefsLoaded) return;
    _prefsLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(milliseconds: 200));
      final raw = prefs.getString(_prefsAnswerCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final dec = jsonDecode(raw);
        if (dec is Map) {
          dec.forEach((k, v) {
            if (k is String && v is String && !_apakahJawabanTercemarSesiTamu(v)) {
              _memAnswerCache[k] = v;
            }
          });
        }
      }
    } catch (_) {}
  }

  /// Menyusun jawaban lengkap secara lokal (>= 57.600 variasi kombinatorial +
  /// Tanya Jawab resmi `spesifikasiBantuanMenu` + Fakta SQLite Lokal Read-Only)
  /// ketika jaringan/server/AI sedang tidak tersedia atau kehabisan kuota.
  static String jawabDariDatabaseJawabanLokal(
    String pertanyaan, {
    String faktaLokal = '',
    String menuId = 'kasir',
    String judulHalaman = 'Aplikasi POS',
    String peranPengguna = '',
  }) {
    final normQ = _normTeksKb(pertanyaan);
    final qTokens = normQ
        .split(' ')
        .where((w) => w.length >= 3 && !_kbStopwords.contains(w))
        .toSet();

    final buf = StringBuffer();
    if (faktaLokal.trim().isNotEmpty) {
      buf.writeln('### Ringkasan Data Operasional Lokal Perangkat (Read-Only)');
      buf.writeln(faktaLokal.trim());
      buf.writeln('\n---\n');
    }

    // 1. Cek cache hasil pembelajaran AI lokal bila ada yang cocok persis
    final cached = _memAnswerCache[normQ];
    if (cached != null && cached.trim().isNotEmpty) {
      buf.writeln(cached.trim());
      return buf.toString().trim();
    }

    // 2. Cek Tanya Jawab resmi pada spesifikasiBantuanMenu (bantuan_kontekstual.dart)
    String bestSpecQa = '';
    int bestSpecScore = 0;
    spesifikasiBantuanMenu.forEach((mKey, spec) {
      final bonusMenu = (mKey == menuId) ? 14 : 0;
      for (final qa in spec.tanyaJawabTambahan) {
        if (qa.length < 2) continue;
        final nQa = _normTeksKb('${qa[0]} ${spec.judul}');
        int sc = bonusMenu;
        for (final tk in qTokens) {
          if (nQa.contains(tk)) sc += 14;
        }
        if (sc > bestSpecScore && sc >= 20) {
          bestSpecScore = sc;
          bestSpecQa =
              '### Tanya Jawab Kontekstual ${spec.judul}\n- **${qa[0]}**\n  ${qa[1]}';
        }
      }
    });
    if (bestSpecQa.isNotEmpty) {
      buf.writeln(bestSpecQa);
      buf.writeln();
    }

    // 3. Mesin Sintesis Kombinatorial 5-Dimensi (172.800 Variasi Unik Lokal POS)
    final normAll = _normTeksKb('$pertanyaan $menuId $judulHalaman');
    final allTokens = normAll
        .split(' ')
        .where((w) => w.length >= 3 && !_kbStopwords.contains(w))
        .toSet();

    int domIdx = 0;
    int bestDomSc = -1;
    for (int i = 0; i < _posDomainModules.length; i++) {
      final d = _posDomainModules[i];
      int sc = _hitungSkorKata(allTokens, normAll, d[4]);
      if (menuId.toLowerCase().contains(d[0].toLowerCase())) sc += 18;
      if (sc > bestDomSc) {
        bestDomSc = sc;
        domIdx = i;
      }
    }

    int intIdx = 0;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) {
      intIdx = 11;
    } else {
      int bestIntSc = 0;
      for (int i = 0; i < _posIntentScenarios.length; i++) {
        final sc = _hitungSkorKata(qTokens, normQ, _posIntentScenarios[i][2]);
        if (sc > bestIntSc) {
          bestIntSc = sc;
          intIdx = i;
        }
      }
    }

    final rlLow = '$peranPengguna $normAll'.toLowerCase();
    int roleIdx = 0;
    if (rlLow.contains('supervisor') || rlLow.contains('kepala toko')) {
      roleIdx = 1;
    } else if (rlLow.contains('gudang') || rlLow.contains('logistik')) {
      roleIdx = 2;
    } else if (rlLow.contains('keuangan') || rlLow.contains('akuntan')) {
      roleIdx = 3;
    } else if (rlLow.contains('pengadaan') || rlLow.contains('purchasing')) {
      roleIdx = 4;
    } else if (rlLow.contains('admin') || rlLow.contains('owner')) {
      roleIdx = 5;
    } else if (rlLow.contains('kantin') || rlLow.contains('pedagang')) {
      roleIdx = 6;
    } else if (rlLow.contains('santri') || rlLow.contains('member')) {
      roleIdx = 7;
    }

    int ctxIdx = 0;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) {
      ctxIdx = 19;
    } else {
      for (int i = 0; i < _posSurfaceContexts.length; i++) {
        if (menuId.toLowerCase().contains(_posSurfaceContexts[i][0].toLowerCase()) ||
            judulHalaman
                .toLowerCase()
                .contains(_posSurfaceContexts[i][0].toLowerCase())) {
          ctxIdx = i;
          break;
        }
      }
    }

    int stageIdx = 1;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) {
      stageIdx = 2;
    } else {
      final sc0 = _hitungSkorKata(qTokens, normQ, _posDiagnosticStages[0][2]);
      final sc1 = _hitungSkorKata(qTokens, normQ, _posDiagnosticStages[1][2]);
      final sc2 = _hitungSkorKata(qTokens, normQ, _posDiagnosticStages[2][2]);
      if (sc2 > sc1 && sc2 >= sc0 && sc2 > 0) {
        stageIdx = 2;
      } else if (sc0 > sc1 && sc0 > 0) {
        stageIdx = 0;
      }
    }

    int condIdx = 0;
    int bestCondSc = 0;
    for (int i = 1; i < _posOperationalConditions.length; i++) {
      final sc = _hitungSkorKata(allTokens, normAll, _posOperationalConditions[i][2]);
      if (sc > bestCondSc) {
        bestCondSc = sc;
        condIdx = i;
      }
    }
    if (bestCondSc == 0 &&
        pertanyaan.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) {
      condIdx = 8;
    }

    int phraseIdx = 0;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) {
      phraseIdx = 5;
    } else if (RegExp(r'\b(mengapa|kenapa|gagal|error|solusi)\b').hasMatch(normQ) ||
        normQ.contains('tidak bisa')) {
      phraseIdx = 2;
    } else if (RegExp(r'\b(syarat|ketentuan|aturan|kebijakan|boleh)\b').hasMatch(normQ)) {
      phraseIdx = 4;
    } else if (RegExp(r'\b(dimana|cek|pastikan|berapa|status)\b').hasMatch(normQ) ||
        normQ.contains('di mana')) {
      phraseIdx = 3;
    } else if (normQ.contains('gimana') || normQ.contains('cepat') || normQ.length < 36) {
      phraseIdx = 1;
    }

    buf.writeln(_susunVariasiKombinatorialPos(
      domIdx: domIdx,
      intIdx: intIdx,
      roleIdx: roleIdx,
      ctxIdx: ctxIdx,
      stageIdx: stageIdx,
      condIdx: condIdx,
      phraseIdx: phraseIdx,
      judulHalaman: judulHalaman,
    ));
    return buf.toString().trim();
  }

  static String _susunVariasiKombinatorialPos({
    required int domIdx,
    required int intIdx,
    required int roleIdx,
    required int ctxIdx,
    required int stageIdx,
    required int condIdx,
    required int phraseIdx,
    required String judulHalaman,
  }) {
    final dom = _posDomainModules[domIdx];
    final intent = _posIntentScenarios[intIdx];
    final role = _posRolePerspectives[roleIdx];
    final ctx = _posSurfaceContexts[ctxIdx];
    final stage = _posDiagnosticStages[stageIdx];
    final cond = _posOperationalConditions[condIdx];
    final phrase = _posQuestionPhrasings[phraseIdx];

    final menuPath = judulHalaman.trim().isNotEmpty
        ? '${dom[2]} *(layar aktif: ${judulHalaman.trim()})*'
        : dom[2];
    final leadIntro = phrase[3]
        .replaceAll('{PERAN}', role[1])
        .replaceAll('{KONTEKS}', ctx[1])
        .replaceAll('{OBJEK}', dom[3]);
    final stepCore =
        intent[3].replaceAll('{MENU}', menuPath).replaceAll('{OBJEK}', dom[3]);
    final techNote =
        intent[4].replaceAll('{MENU}', dom[2]).replaceAll('{OBJEK}', dom[3]);
    final stageNote = stage[3]
        .replaceAll('{MENU}', dom[2])
        .replaceAll('{OBJEK}', dom[3])
        .replaceAll('{PERAN}', role[1])
        .replaceAll('{KONTEKS}', ctx[1]);
    final condNote = cond[3]
        .replaceAll('{OBJEK}', dom[3])
        .replaceAll('{PERAN}', role[1]);
    final varNo = ((((((domIdx * _posIntentScenarios.length + intIdx) *
                                _posRolePerspectives.length +
                            roleIdx) *
                        _posSurfaceContexts.length +
                    ctxIdx) *
                    _posDiagnosticStages.length +
                stageIdx) *
                _posOperationalConditions.length +
            condIdx) *
            _posQuestionPhrasings.length +
        phraseIdx) +
        1;

    final out = StringBuffer();
    out.writeln('### ${intent[1]} — ${dom[1]} (${stage[1]})');
    out.writeln(leadIntro);
    out.writeln('1. **Langkah Navigasi & Tindakan**: $stepCore');
    out.writeln('2. **Verifikasi & Penyelesaian**: $techNote');
    out.writeln('3. **Fokus Tahap (${stage[1]})**: $stageNote');
    out.writeln('4. **Kondisi Operasional (${cond[1]})**: $condNote');
    out.writeln('5. **Aturan Operasional Penting**: ${dom[5]}');
    out.writeln('6. **Panduan Peran (${role[1]})**: ${role[2]}');
    out.write(
        '7. **Konteks Layar (${ctx[1]})**: ${ctx[2]} *(Ref. KB Lokal POS #$varNo)*');
    return out.toString();
  }

  static int _hitungSkorKata(
      Set<String> tokens, String normFull, String spaceKw) {
    int sc = 0;
    for (final k in spaceKw.split(' ')) {
      final w = k.trim();
      if (w.length < 2) continue;
      if (tokens.contains(w)) {
        sc += 14;
      } else if (w.length >= 4 && normFull.contains(w)) {
        sc += 9;
      }
    }
    return sc;
  }

  static const Set<String> _kbStopwords = <String>{
    'yang', 'dan', 'atau', 'untuk', 'dari', 'pada', 'dengan', 'dalam', 'ini',
    'itu', 'saya', 'kami', 'anda', 'cara', 'bagaimana', 'apakah', 'apa',
    'mengapa', 'kenapa', 'berapa', 'tolong', 'mohon', 'bisa', 'tidak', 'belum',
    'sudah', 'jika', 'saat', 'ada',
  };

  static const List<List<String>> _posDomainModules = <List<String>>[
    ['kasir', 'Transaksi Kasir & Keranjang Penjualan', 'Menu Kasir / POS -> Pencarian Produk & Keranjang -> Bayar', 'Keranjang Belanja, Multi-Satuan, Harga, dan Pembayaran', 'kasir penjualan jual transaksi keranjang scan barcode bayar tunai qris split kembalian', 'Periksa kecocokan barang, kuantitas, satuan, dan pelanggan sebelum menekan tombol Bayar satu kali.'],
    ['struk', 'Pencetakan Struk Thermal, Laci Kas & Layar Pelanggan', 'Menu Kasir / Riwayat Transaksi -> Cetak Ulang Struk & Pengaturan Printer', 'Printer Thermal USB/Bluetooth, Laci Uang, dan Layar Kedua Pelanggan', 'struk printer cetak kertas thermal bluetooth usb laci uang layar pelanggan cetak ulang', 'Kegagalan printer tidak membatalkan penjualan; gunakan fitur Cetak Ulang dari Riwayat Transaksi tanpa menginput ulang penjualan.'],
    ['pesanan', 'Pesanan Tertahan, Pesanan Daring & Antrean Sinkronisasi Offline', 'Menu Pesanan & Riwayat Sinkronisasi -> Muat Keranjang / Sinkronkan', 'Keranjang Tertahan, Pesanan Online/eCanteen, dan Antrean Transaksi Offline', 'pesanan tertahan hold antrean offline sinkron sinkronisasi pending internet putus kirim ulang', 'Jangan menghapus data aplikasi selama masih ada transaksi pending lokal; tekan Sinkronkan saat jaringan stabil sebelum tutup shift.'],
    ['sesiKas', 'Sesi Kas Kasir, Modal Awal & Rekonsiliasi Akhir Shift', 'Menu Kas (Bilah Atas) -> Buka Sesi Kas / Pengeluaran Kas / Tutup Sesi Kas', 'Nomor Sesi Kas Perangkat, Modal Awal Tunai, dan Hitungan Fisik Akhir Shift', 'sesi kas buka kas tutup kas shift modal awal selisih uang fisik setoran perangkat lain', 'Satu akun kasir hanya boleh membuka satu sesi kas aktif pada satu perangkat; masukkan jumlah uang fisik sebenarnya saat tutup kas.'],
    ['produk', 'Master Produk, Barcode, Multi-Satuan & Impor Excel', 'Menu Produk & Jenis Produk -> Tambah/Ubah Produk / Impor XLSX', 'Kode & Barcode Unik, Satuan Bertingkat, Harga Beli, dan Harga Jual', 'produk barang katalog kode barcode satuan harga jual harga beli impor excel kategori', 'Pastikan kode dan barcode unik; tinjau layar pratinjau selisih harga dan stok sebelum menyimpan impor Excel.'],
    ['stok', 'Kartu Stok, Stok Minimum & Pengendalian Kedaluwarsa', 'Menu Persediaan / Produk -> Filter Stok Menipis & Laporan Kedaluwarsa', 'Saldo Stok Gudang/Toko, Batas Stok Minimum, dan Tanggal Kedaluwarsa (FEFO)', 'stok persediaan habis menipis minimum kosong batch expired kadaluarsa kartu stok', 'Stok hanya berubah melalui dokumen resmi (Penjualan, Kulakan, Retur, Mutasi, atau Opname) agar riwayat kartu stok selalu dapat diaudit.'],
    ['kulakan', 'Faktur Kulakan / Pembelian Barang & Penerimaan BAST', 'Menu Pengadaan / Kulakan -> Buat Faktur Kulakan / Salin Penerimaan BAST', 'Faktur Pembelian Pemasok, Harga Pokok, Pajak Masukan, dan Penambahan Stok', 'kulakan pembelian pengadaan po bast pemasok supplier faktur barang datang hutang dagang', 'Simpan header dan seluruh baris barang dalam satu dokumen utuh agar stok gudang dan nilai HPP bertambah secara akurat.'],
    ['opname', 'Stok Opname Fisik & Berita Acara Penyesuaian Selisih', 'Menu Persediaan -> Stok Opname -> Input Hitung Fisik & Posting Opname', 'Dokumen Opname, Stok Sistem vs Stok Fisik, dan Selisih Penyesuaian', 'opname stok opname hitung fisik selisih stok penyesuaian barang hilang berita acara', 'Lakukan penghitungan fisik saat pergerakan barang terkendali, isi jumlah nyata, dan cantumkan keterangan penyebab selisih sebelum posting.'],
    ['mutasi', 'Mutasi Barang Antar Gudang & Antar Cabang/Outlet', 'Menu Persediaan -> Mutasi Stok -> Toko/Gudang Asal ke Tujuan', 'Dokumen Pengiriman & Penerimaan Mutasi Antar Outlet', 'mutasi pindah barang antar toko antar cabang antar gudang kirim stok', 'Gunakan satu dokumen mutasi resmi agar pengurangan di gudang asal dan penambahan di outlet tujuan tercatat seimbang.'],
    ['retur', 'Retur Penjualan, Retur Pembelian & Pembatalan Resmi', 'Menu Riwayat Transaksi / Retur -> Pilih Nomor Struk Asli -> Proses Retur', 'Dokumen Pembalik Retur, Pengembalian Barang ke Stok, dan Pengembalian Dana', 'retur batal pembatalan void kembalikan barang salah beli tukar barang', 'Jumlah barang yang diretur tidak boleh melebihi sisa kuantitas pada struk asli dan memerlukan otorisasi sesuai kebijakan toko.'],
    ['anggota', 'Pelanggan / Member, Saldo Voucher/Kartu Santri & Topup', 'Menu Pelanggan/Anggota -> Tab Saldo Voucher / Topup / Mutasi Voucher', 'Profil Anggota/Santri, Saldo Deposit/Voucher, Cashback, dan Topup', 'anggota member pelanggan santri kartu saldo voucher deposit cashback topup mutasi', 'Gunakan Topup saat anggota menyetor dana baru, dan periksa tab Mutasi Voucher sebelum melakukan koreksi saldo.'],
    ['penyesuaianSaldo', 'Opname / Penyesuaian Saldo Member & Audit Voucher', 'Menu Pelanggan -> Tab Saldo Voucher -> Tombol Penyesuaian Saldo', 'Saldo Menurut Sistem, Saldo Seharusnya, Baris Mutasi Selisih, dan Bukti Alasan', 'penyesuaian saldo opname voucher koreksi saldo salah topup selisih saldo', 'Penyesuaian tidak menimpa mutasi lama melainkan menambah satu baris mutasi koreksi disertai alasan bukti yang wajib diisi.'],
    ['piutang', 'Piutang Pelanggan, Kasbon, Limit Kredit & Pelunasan', 'Menu Pelanggan / Piutang -> Tipe Member (Limit Utang) & Pembayaran Piutang', 'Batas Maksimal Piutang Member, Tagihan Kasbon, dan Bukti Pelunasan Cicilan', 'piutang hutang pelanggan kasbon kredit limit batas hutang cicilan jatuh tempo tipe member', 'Jika pembayaran kasbon/saldo ditolak, periksa pengaturan Cara Bayar yang Diizinkan dan Maksimal Boleh Utang pada Tipe Member.'],
    ['diskon', 'Diskon Produk, Promosi Grup, Kuota & Pengendalian Margin', 'Menu Diskon & Promosi -> Aturan Periode, Produk Sasaran & Syarat Minimal', 'Skema Potongan Persen/Nominal, Cashback, Periode Aktif, dan Kuota Promo', 'diskon promo promosi potongan harga grosir bertingkat kuota margin voucher belanja', 'Jika potongan belum otomatis teraplikasi di keranjang, periksa periode tanggal/jam, cakupan outlet, minimal belanja, dan tipe pelanggan.'],
    ['toko', 'Manajemen Multi-Toko / Outlet, Gudang & Perangkat', 'Bilah Pemilih Toko Atas & Menu Konfigurasi Toko / Outlet', 'Daftar Outlet Aktif, Cakupan Hak Akses Multi-Toko, dan Konfigurasi Lokal', 'toko outlet cabang gudang pindah toko multi toko alamat server konfigurasi', 'Pastikan outlet yang terpilih di bilah atas sudah sesuai lokasi fisik kasir sebelum membuka sesi kas dan memindai barang.'],
    ['hakAkses', 'Login Akun POS, Grup Pengguna (Role) & Otorisasi Supervisor', 'Halaman Login POS & Menu Pengguna / Hak Akses Grup', 'Kredensial Kasir/Supervisor, Kewenangan Menu/Tombol, dan Log Kesalahan', 'login masuk password kata sandi akun hak akses role izin supervisor tombol hilang ditolak', 'Tombol aksi sensitif (hapus/batal/penyesuaian saldo) hanya tampil bagi peran yang diberi hak; gunakan akun masing-masing demi ketepatan audit.'],
    ['jurnalAkuntansi', 'Jurnal Umum, Posting Penjualan/HPP & Bagan Akun (COA)', 'Menu Akuntansi -> Kode Akun (COA) / Posting Penjualan & HPP / Jurnal Umum', 'Bagan Akun, Jurnal Otomatis Penjualan/HPP, dan Jurnal Koreksi', 'akuntansi jurnal coa kode akun grup akun posting hpp debet kredit buku besar', 'Pastikan pemetaan akun kas/bank, pendapatan, persediaan, dan HPP sudah lengkap sebelum menjalankan posting periodik.'],
    ['pajakVendor', 'Pembayaran Vendor, Transitori & Setoran Pajak (PPN/PPh/NTPN)', 'Menu Pengadaan -> Pembayaran Vendor & Menu Bayar Pajak (Terutang/Riwayat)', 'Tagihan Termin Vendor, Potongan PPh, PPN Masukan, dan Bukti Setor NTPN', 'pajak ppn pph ntpn dpp bayar vendor transitori setoran pajak bukti setor', 'Pajak menjadi terutang setelah pembayaran vendor disetujui; catat nomor NTPN dan tanggal setor resmi untuk pelunasan pajak.'],
    ['laporan', 'Laporan Operasional, Grafik Dashboard, Ekspor XLSX & PDF', 'Menu Dashboard & Laporan-Laporan -> Pilih Filter Periode/Toko -> Ekspor', 'Kartu KPI Omzet, Laporan Mutasi Barang, Buku Piutang, dan Laporan Keuangan', 'laporan dashboard grafik omzet laba rugi neraca ekspor xlsx pdf rekap harian', 'Samakan filter tanggal, outlet, dan status dokumen saat membandingkan angka antar laporan atau mengekspor berkas XLSX/PDF.'],
    ['apotikKantin', 'Layanan Khusus Unit Usaha Kantin, Koperasi & Apotik/Klinik', 'Menu Kasir Unit Usaha / Pesanan Meja / Resep & Racikan', 'Pesanan Meja/Bawa Pulang, Saldo Kartu Santri/Pegawai, dan Katalog Layanan', 'kantin ecanteen meja bawa pulang koperasi apotik resep obat klinik', 'Pastikan sinkronisasi katalog dan saldo kartu anggota aktif agar pelayanan antrean jam istirahat tetap cepat dan akurat.'],
  ];

  static const List<List<String>> _posIntentScenarios = <List<String>>[
    ['CARA_PAKAI', 'Panduan Langkah Operasional', 'bagaimana cara langkah panduan alur prosedur memakai', 'Buka **{MENU}**, pastikan outlet aktif di bilah atas sudah benar, lalu kelola **{OBJEK}** sesuai urutan kerja standar.', 'Tekan tombol simpan/proses satu kali, tunggu indikator selesai, dan periksa pembaruan status pada daftar utama.'],
    ['CEK_RINGKASAN', 'Pemeriksaan Data & Ringkasan Angka', 'cek lihat tampilkan berapa rincian status daftar rekap', 'Buka **{MENU}**, atur saringan tanggal dan outlet, lalu baca kartu ringkasan serta tabel rincian **{OBJEK}**.', 'Perhatikan indikator halaman tabel (paging) agar seluruh baris data terbaca secara menyeluruh.'],
    ['INPUT_BARU', 'Pembuatan Transaksi / Data Baru', 'tambah buat input baru entri rekam catat', 'Pada **{MENU}**, cari terlebih dahulu agar tidak terjadi data ganda, lalu tekan **Tambah / Baru** untuk mencatat **{OBJEK}**.', 'Lengkapi seluruh kolom wajib dengan bukti fisik yang sah sebelum menyimpan dokumen.'],
    ['KOREKSI_UBAH', 'Perubahan & Koreksi Data secara Audit-Safe', 'ubah edit ganti koreksi perbaiki salah input', 'Pilih baris **{OBJEK}** pada **{MENU}**, buka rinciannya, lalu gunakan tombol **Ubah** atau mekanisme dokumen koreksi resmi.', 'Dokumen yang sudah diposting tidak ditimpa diam-diam; gunakan retur/penyesuaian disertai alasan yang merujuk nomor bukti.'],
    ['BATAL_RETUR', 'Pembatalan, Void & Retur Resmi', 'hapus batal batalkan void retur kembalikan', 'Telusuri dokumen asli **{OBJEK}** pada **{MENU}**, pilih tindakan **Retur / Batalkan**, dan isi alasan pembatalan.', 'Tinjau ringkasan dampak pada stok, kas, dan saldo anggota sebelum mengonfirmasi pembatalan.'],
    ['DITOLAK_SYARAT', 'Mengatasi Penolakan Validasi / Limit / Syarat', 'ditolak terkunci tidak diizinkan limit kurang gagal syarat blokir', 'Periksa syarat penguncian **{OBJEK}** pada **{MENU}** (seperti status sesi kas, batas limit piutang, stok, atau metode bayar tipe member).', 'Selesaikan prasyarat yang tertahan atau minta otorisasi Supervisor/Admin sesuai aturan unit usaha.'],
    ['HAK_AKSES', 'Mengatasi Tombol/Menu Tidak Tampil (Hak Akses)', 'tidak muncul hilang akses ditolak role izin kewenangan', 'Periksa peran grup pengguna akun yang sedang login saat mengakses **{MENU}** untuk tindakan pada **{OBJEK}**.', 'Minta Admin mengaktifkan hak spesifik pada Grup Pengguna lalu muat ulang sesi login aplikasi POS.'],
    ['CETAK_STRUK_PDF', 'Pencetakan Struk Thermal & Dokumen PDF', 'cetak print struk pdf kertas printer pratinjau', 'Buka **{MENU}**, pilih dokumen **{OBJEK}**, lalu gunakan tombol **Cetak / Pratinjau PDF / Cetak Ulang**.', 'Periksa sambungan daya/kabel/Bluetooth printer serta ukuran kertas sebelum mencetak; jangan mengulang transaksi bayar hanya untuk cetak struk.'],
    ['EKSPOR_IMPOR', 'Ekspor Laporan XLSX & Impor Template Excel', 'excel xlsx ekspor export impor import unduh template', 'Gunakan fasilitas **Ekspor XLSX** atau **Unduh Template -> Impor XLSX** pada toolbar **{MENU}** untuk data **{OBJEK}**.', 'Pastikan struktur kolom XLSX tetap asli dan periksa hasil pratinjau baris valid/selisih sebelum komit penyimpanan.'],
    ['PERSETUJUAN', 'Persetujuan & Otorisasi Supervisor/Keuangan', 'setujui persetujuan otorisasi verifikasi supervisor sahkan', 'Pejabat berwenang meninjau draf **{OBJEK}** pada **{MENU}**, mencocokkan bukti pendukung, lalu menekan **Setujui**.', 'Dokumen yang telah disetujui otomatis memperbarui saldo stok, kewajiban pajak/vendor, atau buku akuntansi terkait.'],
    ['FILTER_KOSONG', 'Mengatasi Data Kosong atau Tidak Ditemukan', 'kosong tidak ditemukan hilang filter cari pencarian', 'Pada **{MENU}**, periksa pilihan **Toko/Outlet**, rentang **Tanggal**, dan kata kunci pencarian **{OBJEK}**.', 'Bersihkan saringan satu per satu lalu tekan **Muat Ulang** sebelum menyimpulkan data belum tercatat.'],
    ['NOTIFIKASI_ERROR', 'Penjelasan Pesan Notifikasi / Alert & Solusinya', 'notifikasi pesan peringatan alert error gagal maksud arti', 'Cermati pesan peringatan yang tampil saat memproses **{OBJEK}** pada **{MENU}** untuk menemukan validasi yang belum terpenuhi.', 'Perbaiki kolom/syarat yang disebutkan, periksa riwayat agar tidak terjadi entri ganda, atau salin Informasi Teknis bila perlu dilaporkan.'],
    ['OFFLINE_SYNC', 'Penanganan Mode Offline & Sinkronisasi Server', 'offline sinyal internet putus sinkron antrean pending lambat', 'Amati lencana status jaringan dan antrean lokal **{OBJEK}** pada **{MENU}**, lalu jalankan **Sinkronkan** saat koneksi kembali.', 'Sistem menyimpan kode unik transaksi secara lokal sehingga pengiriman ulang bersifat idempoten (tidak menggandakan transaksi).'],
    ['BARCODE_PERANGKAT', 'Pemindaian Barcode & Perangkat Keras Kasir', 'scanner scan barcode kamera bluetooth timbangan', 'Arahkan fokus kursor ke kotak pencarian **{MENU}** sebelum memindai barcode **{OBJEK}** menggunakan scanner atau kamera.', 'Jika label barcode rusak, cari menggunakan kode produk atau sebagian nama barang dan periksa satuan yang terpilih.'],
    ['AUDIT_JEJAK', 'Penelusuran Riwayat Mutasi & Jejak Audit', 'riwayat histori mutasi audit siapa kapan selisih lacak', 'Buka tab **Riwayat / Mutasi / Audit** pada **{MENU}** untuk menelusuri kronologi perubahan **{OBJEK}**.', 'Setiap baris menampilkan waktu, pelaku, nilai sebelum/sesudah, serta alasan koreksi sebagai dasar rekonsiliasi yang adil.'],
    ['TUTUP_REKONSILIASI', 'Rekonsiliasi Harian & Penutupan Shift', 'rekonsiliasi cocokkan tutup shift harian laporan kasir', 'Sebelum menutup shift pada **{MENU}**, pastikan seluruh antrean **{OBJEK}** telah tersinkron dan keranjang tertahan telah ditindaklanjuti.', 'Cocokkan rekap tunai dengan uang fisik laci serta rekap QRIS/transfer/saldo dengan mutasi sistem masing-masing.'],
    ['MULTI_PLATFORM', 'Operasional Lintas Desktop, Android & Web JSP', 'desktop windows android tablet hp browser jsp layar', 'Data **{OBJEK}** pada **{MENU}** tersinkron lintas POS Desktop, POS Android, dan Web AIS dalam satu server basis data.', 'Pada Desktop manfaatkan pintasan tombol fungsi (F1–F9), sedangkan pada Android tutup papan ketik virtual setelah mengetik agar tombol aksi terlihat jelas.'],
    ['KEAMANAN_SESI', 'Keamanan Akun, Perangkat Bersama & Pencegahan Salah Klik', 'aman keamanan logout keluar akun pin perangkat bersama', 'Gunakan akun pribadi saat mengelola **{OBJEK}** di **{MENU}** dan jangan meninggalkan perangkat terbuka tanpa pengawasan.', 'Selalu lakukan **Logout** seusai tutup sesi kas agar transaksi shift berikutnya tercatat pada kasir yang benar.'],
  ];

  static const List<List<String>> _posRolePerspectives = <List<String>>[
    ['KASIR', 'Kasir Operasional', 'Fokuskan ketelitian pada outlet aktif, sesi kas terbuka, pemindaian item keranjang, konfirmasi metode bayar, dan penyerahan struk.'],
    ['SUPERVISOR', 'Supervisor / Kepala Toko', 'Pastikan verifikasi bukti fisik sebelum menyetujui retur, pembatalan, penutupan sesi kas menggantung, atau penyesuaian selisih.'],
    ['PETUGAS_STOK', 'Petugas Gudang & Persediaan', 'Jaga ketepatan dokumen penerimaan kulakan, mutasi antar cabang, pemeriksaan tanggal kedaluwarsa, dan pelaksanaan stok opname terjadwal.'],
    ['KEUANGAN_AKUNTANSI', 'Bagian Keuangan & Akuntansi', 'Awasi rekonsiliasi setoran kas/non-tunai harian, pelunasan vendor & pajak NTPN, opname saldo deposit anggota, serta keseimbangan jurnal.'],
    ['PENGADAAN', 'Bagian Pengadaan (Purchasing)', 'Pantau daftar barang di bawah stok minimum, tindak lanjuti pesanan PO yang belum datang (BAST), dan pastikan harga beli terkini.'],
    ['ADMIN_OWNER', 'Administrator / Pemilik Unit Usaha', 'Kelola pengaturan multi-outlet, kewenangan grup pengguna, skema tipe member, promosi margin sehat, serta evaluasi KPI dashboard.'],
    ['OPERATOR_KANTIN', 'Operator Kantin / Koperasi', 'Optimalkan pelayanan cepat berbasis scan kartu/QR anggota dan pantau pesanan daring yang masuk pada antrean aktif.'],
    ['MEMBER_SANTRI', 'Pelanggan / Member / Santri', 'Periksa kecukupan saldo voucher/deposit, batas belanja harian kartu, serta riwayat mutasi pembayaran non-tunai secara berkala.'],
  ];

  static const List<List<String>> _posSurfaceContexts = <List<String>>[
    ['kasir', 'Layar Kasir POS Utama', 'Mendukung pemindaian cepat barcode, pintasan keyboard Desktop, keranjang tertahan, dan multi-metode pembayaran.'],
    ['ringkasan', 'Layar Dashboard & KPI Bisnis', 'Menampilkan kartu indikator omzet, grafik tren penjualan, peringkat produk, serta peringatan operasional.'],
    ['pesanan', 'Layar Antrean Pesanan & Sinkronisasi', 'Memantau pesanan daring masuk, keranjang tertahan, serta status pengiriman antrean transaksi offline.'],
    ['produk', 'Layar Katalog & Master Produk', 'Mengelola atribut barang, foto, multi-satuan, harga bertingkat, dan pratinjau impor massal XLSX.'],
    ['jenisProduk', 'Layar Kategori / Jenis Produk', 'Menata pengelompokan katalog agar pencarian kasir dan pengelompokan laporan lebih terstruktur.'],
    ['kulakan', 'Layar Faktur Kulakan & Pembelian', 'Mencatat penerimaan barang pemasok untuk memperbarui stok gudang dan harga pokok secara serentak.'],
    ['opname', 'Layar Stok Opname Persediaan', 'Membandingkan stok tercatat sistem dengan hasil hitung fisik beserta pencetakan berita acara selisih.'],
    ['mutasi', 'Layar Mutasi Stok Antar Outlet', 'Mengendalikan perpindahan persediaan dari gudang/toko asal ke cabang tujuan dalam satu referensi dokumen.'],
    ['anggota', 'Layar Pelanggan, Member & Saldo Voucher', 'Mengelola profil anggota, topup saldo, mutasi voucher, penyesuaian saldo ber-audit, dan limit piutang.'],
    ['diskon', 'Layar Diskon & Promosi Terjadwal', 'Mengatur potongan otomatis maupun manual beserta masa berlaku, kuota, dan cakupan produk/outlet.'],
    ['sesiKas', 'Dialog Sesi Kas & Rekonsiliasi Shift', 'Mengikat sesi kerja kasir per perangkat dari pencatatan modal awal hingga pencocokan kas fisik akhir shift.'],
    ['jurnalUmum', 'Layar Jurnal & Posting Akuntansi', 'Menghubungkan transaksi operasional POS ke bagan akun (COA), posting HPP/penjualan, dan jurnal koreksi.'],
    ['laporanKeuangan', 'Layar Laporan Operasional & Keuangan', 'Menyediakan saringan periode/toko dengan dukungan pratinjau cetak PDF dan ekspor Excel XLSX utuh.'],
    ['pengadaanBdp', 'Layar Pengadaan & Barang Dalam Proses', 'Memantau penerimaan BAST yang sudah/belum disalin ke kulakan serta pesanan vendor yang belum tiba.'],
    ['pengadaanPajak', 'Layar Setoran Pajak Vendor (PPN/PPh)', 'Mencatat pelunasan pajak terutang berdasarkan persetujuan bayar vendor lengkap dengan nomor NTPN.'],
    ['toko', 'Pengaturan Multi-Outlet & Server', 'Menentukan outlet aktif, parameter printer perangkat, serta sambungan alamat server sinkronisasi.'],
    ['pengguna', 'Pengaturan Pengguna & Hak Akses Grup', 'Mengatur kewenangan tampil/tambah/ubah/hapus/setujui per peran demi pengendalian internal toko.'],
    ['androidPos', 'Antarmuka POS Mobile / Tablet Android', 'Tata letak sentuh ramah layar bergerak dengan dukungan pemindai kamera/Bluetooth dan printer portabel.'],
    ['desktopPos', 'Antarmuka POS Desktop Windows', 'Tata letak layar lebar dua panel dengan dukungan pintasan F1–F9, laci kas RJ11, dan layar pelanggan kedua.'],
    ['notifikasi', 'Popup Bantuan Kontekstual Notifikasi POS', 'Menjelaskan arti pesan peringatan/galat yang baru muncul beserta langkah aman penanganannya.'],
  ];

  static const List<List<String>> _posDiagnosticStages = <List<String>>[
    ['PRA_OPERASI', 'Pemeriksaan Kesiapan & Prasyarat Awal', 'sebelum persiapan syarat awal mulai buka pastikan cek dulu', 'Sebelum memproses **{OBJEK}** pada **{MENU}**, pastikan outlet aktif, sesi kas perangkat, dan hak akses peran **{PERAN}** telah sesuai serta siap digunakan.'],
    ['EKSEKUSI_TRANSAKSI', 'Eksekusi Langsung & Verifikasi Pencatatan', 'proses simpan kirim bayar cetak ekspor jalankan sekarang konfirmasi', 'Saat mengeksekusi **{OBJEK}** di **{MENU}** pada **{KONTEKS}**, tekan tombol proses satu kali, amati pembaruan daftar/saldo, dan pastikan bukti transaksi tercatat utuh.'],
    ['REKONSILIASI_DIAGNOSTIK', 'Diagnostik Kendala & Rekonsiliasi Ber-Audit', 'masih gagal tetap error selisih berulang pending macet solusi lacak', 'Apabila kendala pada **{OBJEK}** di **{MENU}** berulang, periksa antrean sinkronisasi lokal & tab **Riwayat / Audit** pada **{KONTEKS}**, lalu koordinasikan bukti nomor dokumen ke Supervisor/Admin.'],
  ];

  static const List<List<String>> _posOperationalConditions = <List<String>>[
    ['ONLINE_NORMAL', 'Mode Online Normal & Sesi Aktif', 'online normal aktif lancar berjalan standar', 'Pada mode online normal, setiap penyimpanan **{OBJEK}** langsung disinkronkan ke server pusat dan memperbarui laporan secara waktu nyata.'],
    ['OFFLINE_OUTBOX', 'Mode Offline / Antrean Outbox SQLite Lokal', 'offline putus internet sinyal hilang antrean outbox pending lokal', 'Dalam mode offline, data **{OBJEK}** disimpan aman ke SQLite perangkat lokal; pastikan antrean disinkronkan begitu jaringan pulih sebelum tutup shift.'],
    ['SESI_KAS_TERKUNCI', 'Validasi Ikatan Sesi Kas & Perangkat', 'sesi kas belum buka menggantung perangkat lain modal awal tutup shift', 'Pastikan sesi kas pada perangkat ini berstatus BUKA untuk peran **{PERAN}**; sesi menggantung di perangkat lain dapat diselesaikan oleh Supervisor.'],
    ['STOK_BATCH_FEFO', 'Validasi Kecukupan Stok, Minimum & Kedaluwarsa', 'stok kurang habis menipis minimum kadaluarsa expired batch negatif', 'Periksa saldo stok fisik vs kartu stok serta tanggal kedaluwarsa (FEFO) sebelum mengonfirmasi pengeluaran **{OBJEK}**.'],
    ['LIMIT_SALDO_PIUTANG', 'Validasi Saldo Kartu Member, Limit Harian & Piutang', 'saldo kurang limit harian piutang kasbon batas hutang tipe member', 'Jika pembayaran member tertahan pada **{OBJEK}**, periksa sisa saldo efektif, batas belanja harian kartu santri, atau plafon piutang Tipe Member.'],
    ['OTORISASI_SUPERVISOR', 'Otorisasi Hak Akses Grup & Persetujuan Supervisor', 'hak akses izin role ditolak supervisor otorisasi tombol hilang', 'Tindakan sensitif pada **{OBJEK}** dikendalikan oleh matriks Grup Pengguna; minta otorisasi Supervisor/Admin bila peran **{PERAN}** dibatasi.'],
    ['MULTI_OUTLET_GUDANG', 'Cakupan Filter Multi-Outlet & Gudang Cabang', 'multi toko pindah toko cabang outlet gudang salah toko filter', 'Pastikan pemilih Toko/Outlet di bilah atas sesuai dengan lokasi operasional **{OBJEK}** agar stok dan kas tidak tercatat di cabang yang keliru.'],
    ['PRINTER_SCANNER_HW', 'Kesiapan Printer Thermal, Laci Kas & Scanner Barcode', 'printer thermal bluetooth usb kertas habis scanner barcode laci kas', 'Periksa koneksi USB/Bluetooth printer dan fokus kursor scanner; gangguan cetak tidak membatalkan **{OBJEK}** yang sudah tersimpan (gunakan Cetak Ulang).'],
    ['FORMAT_IMPOR_VALIDASI', 'Validasi Kolom Wajib, Kode Unik & Template XLSX', 'kolom wajib duplikat kode barcode format excel xlsx gagal validasi', 'Pastikan tidak ada kode/barcode ganda dan gunakan template resmi tanpa mengubah urutan kolom saat memproses **{OBJEK}**.'],
    ['POSTING_AUDIT_JURNAL', 'Dokumen Terposting, Retur Koreksi & Keseimbangan Jurnal', 'posting dikunci jurnal coa retur pembalik koreksi audit histori', 'Dokumen **{OBJEK}** yang sudah diposting tidak ditimpa langsung; gunakan dokumen retur/penyesuaian resmi agar jurnal akuntansi dan jejak audit tetap seimbang.'],
  ];

  static const List<List<String>> _posQuestionPhrasings = <List<String>>[
    ['PROSEDUR_STANDAR', 'Pertanyaan Prosedur Standar SOP', 'Bagaimana SOP resmi {MAKSUD} untuk {OBJEK} pada {KONTEKS} bagi {PERAN} ({KONDISI})?', 'Berikut panduan SOP terstruktur bagi **{PERAN}** pada **{KONTEKS}** terkait **{OBJEK}**:'],
    ['PRAKTIS_KASIR', 'Pertanyaan Praktis Cepat di Meja Kasir', 'Cara cepat {MAKSUD} {OBJEK} lewat {MENU} di {KONTEKS} untuk {PERAN} saat {KONDISI}?', 'Berikut langkah cepat di lapangan yang dapat langsung dijalankan **{PERAN}** pada **{KONTEKS}**:'],
    ['TROUBLESHOOT_POS', 'Pertanyaan Solusi Kendala Operasional', 'Mengapa terjadi kendala dan apa solusi {MAKSUD} {OBJEK} di {KONTEKS} oleh {PERAN} ({KONDISI})?', 'Berikut diagnosis penyebab dan solusi aman **{OBJEK}** bagi **{PERAN}** pada **{KONTEKS}**:'],
    ['CEK_REKONSILIASI', 'Pertanyaan Pemeriksaan & Pencocokan Angka', 'Di mana {PERAN} memeriksa kecocokan data {OBJEK} ({MAKSUD}) pada {KONTEKS} saat {KONDISI}?', 'Berikut titik pemeriksaan dan rekonsiliasi data **{OBJEK}** untuk **{PERAN}** di **{KONTEKS}**:'],
    ['KEBIJAKAN_KONTROL', 'Pertanyaan Aturan & Pengendalian Internal', 'Apa ketentuan kontrol internal untuk {MAKSUD} {OBJEK} bagi {PERAN} pada {KONTEKS} ({KONDISI})?', 'Berikut ketentuan pengendalian internal dan validasi sistem **{OBJEK}** bagi **{PERAN}** di **{KONTEKS}**:'],
    ['TINDAK_LANJUT_ALERT', 'Pertanyaan Tindak Lanjut Peringatan Layar', 'Apa tindak lanjut yang tepat bagi {PERAN} di {KONTEKS} terkait {MAKSUD} {OBJEK} dalam {KONDISI}?', 'Berikut urutan tindak lanjut yang aman dan ber-audit bagi **{PERAN}** pada **{KONTEKS}**:'],
  ];

  /// Membuka popup "Operator Sistem" dengan isi notifikasi/alert/error.
  /// Bila panel FAB utama pada [AppShell] sedang aktif di rute paling atas
  /// (tidak tertutup dialog modal), langsung membuka panel FAB tersebut.
  /// Bila sedang ada dialog modal di atas layar atau di luar [AppShell],
  /// menampilkan popup dialog Operator Sistem mengambang tepat di atasnya.
  static void tanyaNotifikasi(
    BuildContext? context, {
    required String pesan,
    String judul = 'Notifikasi Sistem',
    GlobalKey<NavigatorState>? fallbackNavigatorKey,
  }) {
    final prompt = susunPromptNotifikasi(pesan, judul: judul);
    final aktif = _activeInstance;
    if (aktif != null && aktif.mounted) {
      final rute = ModalRoute.of(aktif.context);
      if (rute != null && rute.isCurrent) {
        aktif._bukaDenganPertanyaan(prompt);
        return;
      }
    }
    BuildContext? navCtx;
    if (context != null) {
      final nav = Navigator.maybeOf(context, rootNavigator: true);
      navCtx = nav?.overlay?.context ?? context;
    }
    navCtx ??= fallbackNavigatorKey?.currentState?.overlay?.context ??
        fallbackNavigatorKey?.currentContext;
    if (navCtx == null) return;
    showDialog<void>(
      context: navCtx,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        alignment: Alignment.bottomRight,
        child: SiapBantuFab(
          menuId: aktif?.widget.menuId ?? 'notifikasi',
          judul: aktif?.widget.judul ?? judul,
          embedDialogMode: true,
          initialAsk: prompt,
        ),
      ),
    );
  }

  @override
  State<SiapBantuFab> createState() => _SiapBantuFabState();
}

class _SiapBantuFabState extends State<SiapBantuFab> {
  static const String _portalCode = 'EBISNIS_POS';

  bool _buka = false;
  bool _saranTerbuka = true;
  bool _memuatSaran = false;
  bool _mengirim = false;
  int _lastMsgId = 0;
  String _gambarBase64 = '';
  String _namaGambar = '';
  List<String> _saran = const <String>[];
  List<String> _followUps = const <String>[];
  Timer? _pollTimer;
  final List<_SbPesan> _pesan = <_SbPesan>[];
  final TextEditingController _kontrol = TextEditingController();
  final ScrollController _gulir = ScrollController();

  @override
  void initState() {
    super.initState();
    if (!widget.embedDialogMode) {
      SiapBantuFab._activeInstance = this;
    } else {
      _buka = true;
    }
    _pesan.add(const _SbPesan(
      dariBot: true,
      teks: 'Halo! Saya *Operator Sistem* — siap membantu dengan mengambil '
          '**Data Riil POS & Database (Read-Only)**: omzet hari ini, stok, '
          'sesi kas, antrean lokal, maupun pembacaan *screenshot*.',
    ));
    if (widget.embedDialogMode) {
      _aturPolling(true);
      final tanyaAwal = widget.initialAsk.trim();
      if (tanyaAwal.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _kirimAtauIsiNotifikasi(tanyaAwal);
        });
      }
    }
  }

  @override
  void dispose() {
    if (identical(SiapBantuFab._activeInstance, this)) {
      SiapBantuFab._activeInstance = null;
    }
    _pollTimer?.cancel();
    _kontrol.dispose();
    _gulir.dispose();
    super.dispose();
  }

  void _aturPolling(bool aktif) {
    _pollTimer?.cancel();
    if (!aktif) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      _pollBalasanOperator();
    });
  }

  Future<void> _pollBalasanOperator() async {
    if (!_buka || _mengirim || _lastMsgId <= 0) return;
    final uri = _uriAsisten();
    if (uri == null) return;
    try {
      final r = await http
          .post(
            uri,
            headers: _bangunHeaderPermintaan(),
            body: jsonEncode({
              'action': 'poll',
              'channel': 'pos',
              'since_id': _lastMsgId,
              'portal_hint': _portalCode,
            }),
          )
          .timeout(const Duration(seconds: 12));
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      if (!mounted || data is! Map || data['messages'] is! List) return;
      bool adaBaru = false;
      for (final m in (data['messages'] as List)) {
        if (m is! Map) continue;
        final mid = int.tryParse('${m['id'] ?? 0}') ?? 0;
        if (mid <= _lastMsgId) continue;
        _lastMsgId = mid;
        final st = '${m['sender_type'] ?? ''}';
        if (st == 'admin' || st == 'operator' || st == 'ai') {
          final txt = '${m['message_text'] ?? ''}'.trim();
          if (txt.isNotEmpty) {
            _pesan.add(_SbPesan(
              dariBot: true,
              dariAdmin: st == 'admin' || st == 'operator',
              teks: txt,
              liveDb: true,
            ));
            adaBaru = true;
          }
        }
      }
      if (adaBaru && mounted) {
        setState(() {});
        _gulirKeBawah();
      }
    } catch (_) {}
  }

  Future<void> _pilihScreenshot() async {
    if (_mengirim) return;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final f = res.files.first;
      Uint8List? bytes = f.bytes;
      if (bytes == null && f.path != null && f.path!.isNotEmpty) {
        bytes = await File(f.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty) return;
      if (bytes.lengthInBytes > 4 * 1024 * 1024) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran gambar maksimal 4 MB.')),
        );
        return;
      }
      final ext = (f.extension ?? 'jpg').toLowerCase();
      final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
      if (!mounted) return;
      setState(() {
        _gambarBase64 = 'data:$mime;base64,${base64Encode(bytes!)}';
        _namaGambar = f.name;
      });
    } catch (_) {}
  }

  /// `scheme://host/contextPath/asisten-ai` — endpoint chatbot AIS yang
  /// berada pada konteks yang SAMA dengan `Api_eBisnis`.
  Uri? _uriAsisten() {
    final cfg = ServerConfig.instance;
    if (!cfg.sudahDiatur) return null;
    return Uri.tryParse('${cfg.baseUrlTanpaEndpoint}asisten-ai');
  }

  Map<String, String> _bangunHeaderPermintaan() {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final tok = (ApiClient.instance.token ?? '').trim();
    if (tok.isNotEmpty) {
      headers['Authorization'] = 'Bearer $tok';
    }
    final tid = ApiClient.instance.tenantId;
    if (tid != null && tid > 0) {
      headers['X-Tenant-Id'] = '$tid';
    }
    return headers;
  }

  /// Kumpulkan snapshot operasional lokal SQLite (100% READ-ONLY) agar AI
  /// tetap bisa menjawab fakta riil perangkat POS (sesi kas lokal, antrean
  /// transaksi offline, jumlah cache produk & hasil pencarian produk lokal).
  Future<String> _kumpulkanFaktaLokalReadOnly(String pesan) async {
    final baris = <String>[];
    final sesi = Sesi.instance;
    final idToko = sesi.idTokoTerpilih ?? sesi.tokoId;
    baris.add(
      '- Konteks Perangkat POS: Akun=${sesi.userId.isEmpty ? "-" : sesi.userId}'
      ' | Toko=${sesi.tokoNama.isEmpty ? sesi.namaTokoFilter : sesi.tokoNama}'
      '${idToko != null ? " (#$idToko)" : ""}'
      ' | Status Jaringan=${StatusJaringan.instance.terakhir.status.name}',
    );
    try {
      final sesiKas = await CoreDb.instance
          .sesiKasAktif()
          .timeout(const Duration(milliseconds: 250));
      if (sesiKas != null) {
        baris.add(
          '- Sesi Kas Lokal Aktif (SQLite): Kode=${sesiKas['kode'] ?? "-"}'
          ', Kasir=${sesiKas['kasir_nama'] ?? "-"}'
          ', Modal Awal=${sesiKas['modal_awal'] ?? 0}'
          ', Dibuka=${sesiKas['dibuka_pada'] ?? "-"}',
        );
      } else {
        baris.add('- Sesi Kas Lokal (SQLite): Belum ada sesi kas berstatus BUKA');
      }
    } catch (_) {}
    try {
      final pending = await CoreDb.instance
          .ringkasanStatusTransaksiPending()
          .timeout(const Duration(milliseconds: 250));
      if (pending.isNotEmpty) {
        final entri =
            pending.entries.map((e) => '${e.key}=${e.value}').join(', ');
        baris.add('- Antrean Transaksi Lokal (Outbox SQLite): $entri');
      }
    } catch (_) {}
    try {
      final jmlProduk = await CoreDb.instance
          .jumlahProdukCache(tokoId: idToko)
          .timeout(const Duration(milliseconds: 250));
      baris.add('- Jumlah Produk di Cache Lokal POS: $jmlProduk produk');
      final kataKunci = _ekstrakKataKunciProduk(pesan);
      if (kataKunci.isNotEmpty) {
        final cocok = await CoreDb.instance
            .produkCache(
              keyword: kataKunci,
              tokoId: idToko,
              limit: 8,
            )
            .timeout(const Duration(milliseconds: 250));
        if (cocok.isNotEmpty) {
          baris.add(
              "- Produk Cache Lokal POS yang cocok dengan '$kataKunci':");
          for (final pr in cocok) {
            baris.add(
              '  * [${pr['kode'] ?? "-"}] ${pr['nama'] ?? "-"}'
              ' | Harga=${pr['harga'] ?? pr['hargajual'] ?? 0}'
              ' | Stok Cache=${pr['stok'] ?? 0}',
            );
          }
        }
      }
    } catch (_) {}
    return baris.join('\n');
  }

  String _ekstrakKataKunciProduk(String pesan) {
    final bersih = pesan
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s._-]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (bersih.isEmpty) return '';
    const abaikan = <String>{
      'apakah',
      'bagaimana',
      'berapa',
      'tolong',
      'cek',
      'cari',
      'lihat',
      'daftar',
      'info',
      'produk',
      'barang',
      'stok',
      'stock',
      'harga',
      'toko',
      'kasir',
      'pos',
      'yang',
      'ada',
      'habis',
      'menipis',
      'hari',
      'ini',
      'saya',
      'di',
      'dan',
      'atau',
    };
    final hasil = <String>[];
    for (final k in bersih.split(' ')) {
      if (k.length >= 3 && !abaikan.contains(k)) {
        hasil.add(k);
        if (hasil.length >= 2) break;
      }
    }
    return hasil.join(' ');
  }

  Future<void> _bukaDenganPertanyaan(String prompt) async {
    setState(() => _buka = true);
    _aturPolling(true);
    await _kirimAtauIsiNotifikasi(prompt);
  }

  Future<void> _kirimAtauIsiNotifikasi(String prompt) async {
    final bersih = prompt.trim();
    if (bersih.isEmpty) return;
    if (_uriAsisten() == null) {
      setState(() {
        _kontrol.text = bersih;
        _pesan.add(_SbPesan(dariBot: false, teks: bersih));
      });
      _gulirKeBawah();
      await SiapBantuFab._pastikanCacheLokalTermuat();
      final faktaLokal = await _kumpulkanFaktaLokalReadOnly(bersih);
      final jawabanLokal = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        bersih,
        faktaLokal: faktaLokal,
        menuId: widget.menuId,
        judulHalaman: widget.judul,
        peranPengguna: Sesi.instance.isAdmin
            ? 'admin'
            : (Sesi.instance.supervisorPedagang ? 'supervisor' : 'kasir'),
      );
      if (!mounted) return;
      setState(() {
        _followUps = SiapBantuFab.susunPertanyaanLanjutanTerkaitMinLima(
          bersih,
          balasanAi: jawabanLokal,
        );
        _pesan.add(_SbPesan(
          dariBot: true,
          teks: jawabanLokal,
          liveDb: faktaLokal.isNotEmpty,
        ));
      });
      _gulirKeBawah();
      return;
    }
    await _kirim(bersih);
  }

  Future<void> _bukaPanel() async {
    setState(() => _buka = true);
    _aturPolling(true);
    if (_saran.isEmpty) {
      await _muatSaran();
    }
  }

  void _tutupPanel() {
    _aturPolling(false);
    if (widget.embedDialogMode) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _buka = false);
  }

  Future<void> _muatSaran() async {
    final uri = _uriAsisten();
    if (uri == null) return;
    setState(() => _memuatSaran = true);
    try {
      final idToko = Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId;
      final r = await http
          .post(
            uri,
            headers: _bangunHeaderPermintaan(),
            body: jsonEncode({
              'action': 'suggestions',
              'channel': 'pos',
              'portal_hint': _portalCode,
              'page_context': widget.judul,
              if (idToko != null) 'toko_id': idToko,
              if (ApiClient.instance.tenantId != null)
                'tenant_id': ApiClient.instance.tenantId,
              'per_page': 5,
            }),
          )
          .timeout(const Duration(seconds: 20));
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      final items = (data is Map ? data['items'] : null) as List?;
      final hasil = <String>[];
      if (items != null) {
        for (final it in items) {
          if (it is Map && it['question_text'] != null) {
            final t = '${it['question_text']}'.trim();
            if (t.isNotEmpty) hasil.add(t);
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _memuatSaran = false;
        _saran = hasil;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _memuatSaran = false);
    }
  }

  Future<void> _kirim(String teks) async {
    await SiapBantuFab._pastikanCacheLokalTermuat();
    final pesan = teks.trim();
    if ((pesan.isEmpty && _gambarBase64.isEmpty) || _mengirim) return;
    final uri = _uriAsisten();
    if (uri == null) {
      final faktaLokal = await _kumpulkanFaktaLokalReadOnly(pesan);
      final jawabanLokal = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        pesan,
        faktaLokal: faktaLokal,
        menuId: widget.menuId,
        judulHalaman: widget.judul,
        peranPengguna: Sesi.instance.isAdmin
            ? 'admin'
            : (Sesi.instance.supervisorPedagang ? 'supervisor' : 'kasir'),
      );
      if (!mounted) return;
      setState(() {
        _kontrol.clear();
        _pesan.add(_SbPesan(dariBot: false, teks: pesan));
        _followUps = SiapBantuFab.susunPertanyaanLanjutanTerkaitMinLima(
          pesan,
          balasanAi: jawabanLokal,
        );
        _pesan.add(_SbPesan(
          dariBot: true,
          teks: jawabanLokal,
          liveDb: faktaLokal.isNotEmpty,
        ));
      });
      _gulirKeBawah();
      return;
    }

    final kirimGambar = _gambarBase64;
    final labelUser = pesan.isNotEmpty
        ? (kirimGambar.isNotEmpty ? '$pesan\n📷 $_namaGambar' : pesan)
        : '📷 Mengirim screenshot: $_namaGambar';

    setState(() {
      _mengirim = true;
      _gambarBase64 = '';
      _namaGambar = '';
      _pesan.add(_SbPesan(dariBot: false, teks: labelUser));
      _kontrol.clear();
    });
    _gulirKeBawah();

    try {
      final idToko = Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId;
      final faktaLokal = await _kumpulkanFaktaLokalReadOnly(pesan);
      final r = await http
          .post(
            uri,
            headers: _bangunHeaderPermintaan(),
            body: jsonEncode({
              'action': 'ask',
              'channel': 'pos',
              'portal_hint': _portalCode,
              'page_context': widget.judul,
              'page_url_path': '/pos/${widget.menuId}',
              if (idToko != null) 'toko_id': idToko,
              'toko_nama': Sesi.instance.namaTokoFilter,
              if (ApiClient.instance.tenantId != null)
                'tenant_id': ApiClient.instance.tenantId,
              if (faktaLokal.isNotEmpty) 'client_local_facts': faktaLokal,
              'message': pesan,
              if (kirimGambar.isNotEmpty) 'image_base64': kirimGambar,
            }),
          )
          .timeout(const Duration(seconds: 90));
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      String? balasan;
      bool liveDb = false;
      final nextFollowUps = <String>[];
      if (data is Map) {
        liveDb = data['live_db_grounded'] == true;
        if (data['follow_ups'] is List) {
          for (final f in (data['follow_ups'] as List)) {
            final ft = '$f'.trim();
            if (ft.isNotEmpty) nextFollowUps.add(ft);
          }
        }
        if (data['messages'] is List) {
          for (final m in (data['messages'] as List)) {
            if (m is Map) {
              final mid = int.tryParse('${m['id'] ?? 0}') ?? 0;
              if (mid > _lastMsgId) _lastMsgId = mid;
            }
          }
        }
        final directReply = '${data['reply'] ?? ''}'.trim();
        if (directReply.isNotEmpty) {
          balasan = directReply;
        } else if (data['messages'] is List) {
          for (final m in (data['messages'] as List).reversed) {
            if (m is Map) {
              final st = '${m['sender_type'] ?? ''}';
              if (st == 'ai' || st == 'operator' || st == 'admin') {
                balasan = '${m['message_text'] ?? ''}'.trim();
                if (balasan.isNotEmpty) break;
              }
            }
          }
        }
      }
      final balasanValid = balasan != null &&
          balasan.isNotEmpty &&
          !balasan.toLowerCase().contains(
              'segera menindaklanjuti langsung pada jendela percakapan ini') &&
          !balasan.toLowerCase().contains('belum bisa menjawab pertanyaan itu');
      if (balasanValid) {
        unawaited(SiapBantuFab.simpanJawabanTerverifikasiKeCacheLokal(
            pesan, balasan));
      } else {
        liveDb = faktaLokal.isNotEmpty;
        balasan = SiapBantuFab.jawabDariDatabaseJawabanLokal(
          pesan,
          faktaLokal: faktaLokal,
          menuId: widget.menuId,
          judulHalaman: widget.judul,
          peranPengguna: Sesi.instance.isAdmin
            ? 'admin'
            : (Sesi.instance.supervisorPedagang ? 'supervisor' : 'kasir'),
        );
      }
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _followUps = SiapBantuFab.susunPertanyaanLanjutanTerkaitMinLima(
          pesan,
          dariServer: nextFollowUps,
          balasanAi: balasan ?? '',
        );
        _pesan.add(_SbPesan(dariBot: true, teks: balasan!, liveDb: liveDb));
      });
      _gulirKeBawah();
    } catch (_) {
      String faktaFallback = '';
      try {
        faktaFallback = await _kumpulkanFaktaLokalReadOnly(pesan);
      } catch (_) {}
      final jawabanLokal = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        pesan,
        faktaLokal: faktaFallback,
        menuId: widget.menuId,
        judulHalaman: widget.judul,
        peranPengguna: Sesi.instance.isAdmin
            ? 'admin'
            : (Sesi.instance.supervisorPedagang ? 'supervisor' : 'kasir'),
      );
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _followUps = SiapBantuFab.susunPertanyaanLanjutanTerkaitMinLima(
          pesan,
          balasanAi: jawabanLokal,
        );
        _pesan.add(_SbPesan(
          dariBot: true,
          teks: jawabanLokal,
          liveDb: faktaFallback.isNotEmpty,
        ));
      });
      _gulirKeBawah();
    }
  }

  void _gulirKeBawah() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_gulir.hasClients) return;
      _gulir.animateTo(
        _gulir.position.maxScrollExtent + 120,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _bukaanBantuan({String? cariAwal}) {
    _tutupPanel();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BantuanScreen(
        menuId: widget.menuId,
        menuJudul: widget.judul,
        cariAwal: cariAwal,
      ),
    ));
  }

  /// Tampilkan Markdown (judul, teks tebal, inline code, serta tabel GFM
  /// yang dapat digeser horizontal tanpa overflow) tanpa paket tambahan.
  Widget _richText(String teks, {required bool dariBot}) {
    final warna = dariBot ? const Color(0xFF0F172A) : Colors.white;
    if (!dariBot) {
      return _inlineRichText(teks, warna: warna);
    }
    final lines = teks.replaceAll('\r\n', '\n').split('\n');
    final blocks = <Widget>[];
    final textBuffer = <String>[];
    int i = 0;

    void flushTextBuffer() {
      if (textBuffer.isEmpty) return;
      final chunk = textBuffer.join('\n').trim();
      textBuffer.clear();
      if (chunk.isNotEmpty) {
        blocks.add(Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _inlineRichText(chunk, warna: warna),
        ));
      }
    }

    while (i < lines.length) {
      final line = lines[i].trim();
      final isTableStart = line.startsWith('|') &&
          i + 1 < lines.length &&
          RegExp(r'^\s*\|?[\s:\-]+\|[\s:\-|]*$').hasMatch(lines[i + 1]);
      if (isTableStart) {
        flushTextBuffer();
        final tableLines = <String>[];
        while (i < lines.length && lines[i].trim().contains('|')) {
          tableLines.add(lines[i].trim());
          i++;
        }
        final tblWidget = _bangunTabelMarkdown(tableLines, warna);
        if (tblWidget != null) {
          blocks.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: tblWidget,
          ));
        }
        continue;
      }
      if (line.startsWith('### ') ||
          line.startsWith('## ') ||
          line.startsWith('# ')) {
        flushTextBuffer();
        final judulBersih = line.replaceFirst(RegExp(r'^#{1,3}\s+'), '');
        blocks.add(Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 3),
          child: _inlineRichText(judulBersih,
              warna: warna, baseWeight: FontWeight.w700, fontSize: 13.5),
        ));
        i++;
        continue;
      }
      textBuffer.add(lines[i]);
      i++;
    }
    flushTextBuffer();
    if (blocks.isEmpty) {
      return _inlineRichText(teks, warna: warna);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: blocks,
    );
  }

  Widget? _bangunTabelMarkdown(List<String> tableLines, Color warna) {
    if (tableLines.length < 2) return null;
    List<String> splitCells(String raw) {
      var s = raw.trim();
      if (s.startsWith('|')) s = s.substring(1);
      if (s.endsWith('|')) s = s.substring(0, s.length - 1);
      return s.split('|').map((c) => c.trim()).toList();
    }

    final headers = splitCells(tableLines.first);
    if (headers.isEmpty) return null;
    final rows = <List<String>>[];
    for (int r = 2; r < tableLines.length; r++) {
      final cells = splitCells(tableLines[r]);
      if (cells.isEmpty) continue;
      rows.add(cells);
    }
    final colCount = headers.length;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFCBD5E1)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: const TableBorder.symmetric(
            inside: BorderSide(color: Color(0xFFE2E8F0)),
          ),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: Color(0xFFF1F5F9)),
              children: List.generate(colCount, (c) {
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: _inlineRichText(
                    headers[c],
                    warna: warna,
                    baseWeight: FontWeight.w700,
                    fontSize: 11.5,
                  ),
                );
              }),
            ),
            for (final row in rows)
              TableRow(
                children: List.generate(colCount, (c) {
                  final txt = c < row.length ? row[c] : '';
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: _inlineRichText(txt, warna: warna, fontSize: 11.5),
                  );
                }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _inlineRichText(
    String teks, {
    required Color warna,
    FontWeight baseWeight = FontWeight.w400,
    double fontSize = 13.5,
  }) {
    final spans = <InlineSpan>[];
    final pola = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
    int awal = 0;
    for (final m in pola.allMatches(teks)) {
      if (m.start > awal) {
        spans.add(TextSpan(text: teks.substring(awal, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(
          text: m.group(2),
          style: const TextStyle(
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
            backgroundColor: Color(0xFFE2E8F0),
            color: Color(0xFF0F172A),
          ),
        ));
      }
      awal = m.end;
    }
    if (awal < teks.length) spans.add(TextSpan(text: teks.substring(awal)));
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: baseWeight,
          height: 1.54,
          color: warna,
          fontFamily: 'Roboto',
        ),
        children: spans,
      ),
    );
  }

  /// Resolusi palet tema aktif 100% mengikuti warna tema POS yang dipilih
  /// pengguna (`AppThemeController.instance.warna` / `AppColors.primary` /
  /// `Theme.of(context).colorScheme.primary`).
  static _SbPosThemePalette _resolvePaletTema(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    Color base = cs.primary;
    if (base == const Color(0xFF6750A4)) {
      base = AppColors.primary;
    }
    HSLColor hsl = HSLColor.fromColor(base);
    if (theme.brightness == Brightness.dark && hsl.lightness > 0.54) {
      final Color alt = AppColors.primary;
      final HSLColor altHsl = HSLColor.fromColor(alt);
      if (altHsl.lightness >= 0.14 && altHsl.lightness <= 0.52) {
        base = alt;
        hsl = altHsl;
      } else {
        hsl = hsl.withLightness(0.38);
        base = hsl.toColor();
      }
    } else if (hsl.lightness > 0.60) {
      hsl = hsl.withLightness(0.42);
      base = hsl.toColor();
    } else if (hsl.lightness < 0.14) {
      hsl = hsl.withLightness(0.22);
      base = hsl.toColor();
    }
    final Color accentDark =
        hsl.withLightness((hsl.lightness - 0.10).clamp(0.12, 0.38)).toColor();
    final Color accentLight =
        hsl.withLightness((hsl.lightness + 0.06).clamp(0.18, 0.48)).toColor();
    final Color textAccent =
        hsl.withLightness((hsl.lightness - 0.06).clamp(0.18, 0.36)).toColor();
    return _SbPosThemePalette(
      primary: base,
      dark: accentDark,
      light: accentLight,
      textAccent: textAccent,
      softBg: Color.alphaBlend(base.withValues(alpha: 0.07), Colors.white),
      chipBorder: Color.alphaBlend(base.withValues(alpha: 0.28), Colors.white),
      subtitle: Color.alphaBlend(Colors.white.withValues(alpha: 0.88), base),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeWarna>(
      valueListenable: AppThemeController.instance.warna,
      builder: (context, _, __) {
        final MediaQueryData mq = MediaQuery.of(context);
        final Size sz = mq.size;
        final double safeTop = mq.viewPadding.top;
        final double safeBottom = mq.viewPadding.bottom;
        final double keyboardH = mq.viewInsets.bottom;
        final bool isNarrow = sz.width < 600;

        final double panelW = isNarrow
            ? (sz.width - 16).clamp(296.0, 520.0)
            : (sz.width - 32).clamp(400.0, 556.0);
        final double availDialogH =
            (sz.height - safeTop - safeBottom - keyboardH - 28)
                .clamp(320.0, 960.0);
        final double dialogH = isNarrow
            ? (availDialogH * 0.88).clamp(360.0, 780.0)
            : (availDialogH * 0.90).clamp(460.0, 810.0);

        if (widget.embedDialogMode) {
          return Material(
            elevation: 22,
            shadowColor: const Color(0x520F172A),
            borderRadius: BorderRadius.circular(22),
            color: Colors.white,
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: panelW,
              height: dialogH,
              child: _panelObrolan(),
            ),
          );
        }

        // Sisakan ruang untuk tombol FAB (62px + 12px jarak + margin bawah) agar
        // panel obrolan bisa tampil setinggi & seluas mungkin tanpa overflow.
        final double availPanelH =
            (sz.height - safeTop - safeBottom - keyboardH - 106.0)
                .clamp(320.0, 900.0);
        final double panelH = isNarrow
            ? (availPanelH * 0.95).clamp(340.0, 760.0)
            : (availPanelH * 0.94).clamp(440.0, 800.0);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (_buka)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Material(
                  elevation: 20,
                  shadowColor: const Color(0x4D0F172A),
                  borderRadius: BorderRadius.circular(22),
                  color: Colors.white,
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: panelW,
                    height: panelH,
                    child: _panelObrolan(),
                  ),
                ),
              ),
            _tombolFab(),
          ],
        );
      },
    );
  }

  Widget _tombolFab() {
    final palet = _resolvePaletTema(context);
    return Semantics(
      button: true,
      label: 'Siap Bantu - Operator Sistem',
      child: InkWell(
        key: const Key('siap-bantu-fab'),
        borderRadius: BorderRadius.circular(40),
        onTap: () {
          if (_buka) {
            _tutupPanel();
          } else {
            _bukaPanel();
          }
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [palet.dark, palet.light],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x40000000),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.support_agent_rounded,
                color: Colors.white,
                size: 30,
              ),
            ),
            Positioned(
              right: 3,
              bottom: 3,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: const Color(0xFF22C55E),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
            if (!_buka)
              Positioned(
                right: 0,
                top: -26,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: palet.chipBorder, width: 1.4),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x26000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Text(
                    'Siap Bantu!',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: palet.textAccent,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _panelObrolan() {
    final palet = _resolvePaletTema(context);
    final daftarSaran =
        (_followUps.isNotEmpty ? _followUps.take(6) : _saran).toList();

    return Column(
      mainAxisSize: MainAxisSize.max,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [palet.dark, palet.light],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F0F172A),
                blurRadius: 8,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 35,
                height: 35,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.30),
                  ),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.support_agent_rounded,
                    color: Colors.white, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Operator Sistem',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14.8,
                      ),
                    ),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF4ADE80),
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            widget.judul.trim().isNotEmpty
                                ? 'Siap Bantu • ${widget.judul.trim()}'
                                : 'Siap Bantu • online',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palet.subtitle,
                              fontSize: 11.2,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Bantuan halaman ini',
                onPressed: () => _bukaanBantuan(),
                icon: const Icon(Icons.menu_book_outlined,
                    color: Colors.white, size: 19),
              ),
              IconButton(
                tooltip: 'Tutup',
                onPressed: _tutupPanel,
                icon: const Icon(Icons.close_rounded,
                    color: Colors.white, size: 21),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: const Color(0xFFF8FAFC),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: ListView.builder(
              controller: _gulir,
              padding: EdgeInsets.zero,
              itemCount: _pesan.length + (_mengirim ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == _pesan.length) {
                  return _SbTypingIndicator(
                    warnaTema: palet.primary,
                    teks: 'Operator Sistem sedang menyusun jawaban...',
                  );
                }
                final p = _pesan[i];
                return Align(
                  alignment:
                      p.dariBot ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 13, vertical: 10),
                    decoration: BoxDecoration(
                      gradient: (!p.dariBot && !p.dariAdmin)
                          ? LinearGradient(
                              colors: [palet.dark, palet.light],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : null,
                      color: p.dariAdmin
                          ? const Color(0xFFECFDF5)
                          : (p.dariBot ? Colors.white : null),
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(15),
                        topRight: const Radius.circular(15),
                        bottomLeft: Radius.circular(p.dariBot ? 5 : 15),
                        bottomRight: Radius.circular(p.dariBot ? 15 : 5),
                      ),
                      border: p.dariBot
                          ? Border.all(
                              color: p.dariAdmin
                                  ? const Color(0xFF6EE7B7)
                                  : const Color(0xFFE2E8F0),
                            )
                          : null,
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0D0F172A),
                          blurRadius: 6,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (p.dariAdmin)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 4),
                            child: Text(
                              '✔ Balasan Langsung Operator Sistem',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF065F46),
                              ),
                            ),
                          ),
                        _richText(p.teks, dariBot: p.dariBot),
                        if (p.dariBot && i > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (p.liveDb)
                                  Container(
                                    margin: const EdgeInsets.only(right: 8),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFDCFCE7),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: const Color(0xFF86EFAC)),
                                    ),
                                    child: const Text(
                                      '● Data Riil DB',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF166534),
                                      ),
                                    ),
                                  ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () {
                                    Clipboard.setData(
                                        ClipboardData(text: p.teks));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content:
                                            Text('Jawaban berhasil disalin'),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                          color: const Color(0xFFCBD5E1)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.copy_rounded,
                                            size: 11,
                                            color: Color(0xFF334155)),
                                        SizedBox(width: 3),
                                        Text(
                                          'Salin',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF334155),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (daftarSaran.isNotEmpty && !_mengirim)
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: palet.softBg,
              border: Border(top: BorderSide(color: palet.chipBorder)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () =>
                      setState(() => _saranTerbuka = !_saranTerbuka),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _followUps.isNotEmpty
                                ? 'Pertanyaan Lanjutan Terkait (${daftarSaran.length}):'
                                : 'Pertanyaan Terpopuler (${daftarSaran.length}):',
                            style: TextStyle(
                              fontSize: 11.2,
                              fontWeight: FontWeight.w800,
                              color: palet.textAccent,
                            ),
                          ),
                        ),
                        Icon(
                          _saranTerbuka
                              ? Icons.keyboard_arrow_down_rounded
                              : Icons.keyboard_arrow_up_rounded,
                          size: 18,
                          color: palet.textAccent,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_saranTerbuka) ...[
                  const SizedBox(height: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 132),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final s in daftarSaran)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Material(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => _kirim(s),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 6.5),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: palet.chipBorder),
                                    ),
                                    child: Text(
                                      '→ $s',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.36,
                                        fontWeight: FontWeight.w600,
                                        color: palet.textAccent,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          )
        else if (_memuatSaran)
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Text('Memuat pertanyaan terpopuler...',
                style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          ),
        if (_namaGambar.isNotEmpty)
          Container(
            width: double.infinity,
            color: palet.softBg,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Icon(Icons.image_outlined, size: 15, color: palet.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _namaGambar,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: palet.textAccent,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() {
                    _gambarBase64 = '';
                    _namaGambar = '';
                  }),
                  child: const Icon(Icons.close,
                      size: 16, color: Color(0xFFDC2626)),
                ),
              ],
            ),
          ),
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          padding: const EdgeInsets.fromLTRB(8, 7, 8, 9),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palet.chipBorder),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Lampirkan Screenshot / Gambar',
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                  onPressed: _mengirim ? null : _pilihScreenshot,
                  icon: Icon(Icons.add_photo_alternate_outlined,
                      color: palet.primary, size: 21),
                ),
                Expanded(
                  child: TextField(
                    controller: _kontrol,
                    enabled: !_mengirim,
                    minLines: 1,
                    maxLines: 3,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      color: Color(0xFF0F172A),
                    ),
                    textInputAction: TextInputAction.send,
                    onSubmitted: (v) {
                      if (v.trim().isNotEmpty || _gambarBase64.isNotEmpty) {
                        _kirim(v);
                      }
                    },
                    decoration: const InputDecoration(
                      hintText: 'Tulis pertanyaan / kirim gambar...',
                      hintStyle:
                          TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                      isDense: true,
                      filled: false,
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.only(right: 2),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [palet.dark, palet.light],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: IconButton(
                    tooltip: 'Kirim',
                    constraints:
                        const BoxConstraints(minWidth: 38, minHeight: 38),
                    padding: EdgeInsets.zero,
                    onPressed: _mengirim ? null : () => _kirim(_kontrol.text),
                    icon: const Icon(Icons.send_rounded,
                        color: Colors.white, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SbPesan {
  final bool dariBot;
  final bool dariAdmin;
  final bool liveDb;
  final String teks;
  const _SbPesan({
    required this.dariBot,
    required this.teks,
    this.dariAdmin = false,
    this.liveDb = false,
  });
}

/// Pembungkus [ScaffoldMessenger] global yang otomatis menyematkan tombol
/// **"Tanya / Bantuan"** menuju popup *Operator Sistem* pada setiap [SnackBar]
/// yang belum memiliki tombol aksi khusus.
class OperatorSistemScaffoldMessenger extends ScaffoldMessenger {
  final GlobalKey<NavigatorState>? navigatorKey;

  const OperatorSistemScaffoldMessenger({
    super.key,
    required super.child,
    this.navigatorKey,
  });

  static String ekstrakTeksWidget(Widget widget) {
    if (widget is Text) {
      return (widget.data ?? widget.textSpan?.toPlainText() ?? '').trim();
    }
    if (widget is RichText) {
      return widget.text.toPlainText().trim();
    }
    if (widget is SelectableText) {
      return (widget.data ?? widget.textSpan?.toPlainText() ?? '').trim();
    }
    if (widget is SingleChildRenderObjectWidget && widget.child != null) {
      return ekstrakTeksWidget(widget.child!);
    }
    if (widget is ProxyWidget) {
      return ekstrakTeksWidget(widget.child);
    }
    if (widget is MultiChildRenderObjectWidget) {
      final bagian = <String>[];
      for (final c in widget.children) {
        final t = ekstrakTeksWidget(c);
        if (t.isNotEmpty) bagian.add(t);
      }
      return bagian.join(' ').trim();
    }
    return '';
  }

  static bool mengandungIndikatorLoading(Widget widget) {
    if (widget is ProgressIndicator) return true;
    if (widget is SingleChildRenderObjectWidget && widget.child != null) {
      return mengandungIndikatorLoading(widget.child!);
    }
    if (widget is ProxyWidget) {
      return mengandungIndikatorLoading(widget.child);
    }
    if (widget is MultiChildRenderObjectWidget) {
      for (final c in widget.children) {
        if (mengandungIndikatorLoading(c)) return true;
      }
    }
    return false;
  }

  static bool apakahNotifikasiLoadingSaja(Widget content, String teks) {
    if (mengandungIndikatorLoading(content)) return true;
    final bersih = teks.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (bersih.isEmpty) return true;
    if (bersih.length > 160) return false;
    final hasilAkhir = RegExp(
      r'(gagal|error|kesalahan|ditolak|tidak valid|berhasil|sukses|tersimpan)',
      caseSensitive: false,
    );
    if (hasilAkhir.hasMatch(bersih)) return false;
    return RegExp(
      r'(?:^|\b)(memuat(?:\s+data|\s+konten|\s+halaman|\.\.\.|…|$)|sedang\s+(?:memuat|memproses|menyiapkan|menyimpan|mengirim|mengarahkan|mengunduh|mengunggah|sinkronisasi)|mengarahkan\s+ke\s+|harap\s+tunggu|mohon\s+tunggu|loading(?:\b|\.\.\.|…)|please\s+wait|memproses(?:\s+di\s+latar|\s+data|\.\.\.|…|$)|menyiapkan\s+data|sesi\s+ditemukan\b)',
      caseSensitive: false,
    ).hasMatch(bersih);
  }

  @override
  ScaffoldMessengerState createState() =>
      _OperatorSistemScaffoldMessengerState();
}

class _OperatorSistemScaffoldMessengerState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    if (snackBar.action == null) {
      final teks =
          OperatorSistemScaffoldMessenger.ekstrakTeksWidget(snackBar.content);
      final abaikan = teks.isEmpty ||
          teks == 'Jawaban berhasil disalin' ||
          teks == 'Detail error disalin.' ||
          OperatorSistemScaffoldMessenger.apakahNotifikasiLoadingSaja(
              snackBar.content, teks);
      if (!abaikan) {
        final navKey =
            (widget as OperatorSistemScaffoldMessenger).navigatorKey;
        final durasi = snackBar.duration < const Duration(seconds: 4)
            ? const Duration(seconds: 5)
            : snackBar.duration;
        final paletNotif = _SiapBantuFabState._resolvePaletTema(context);
        final diperkaya = SnackBar(
          key: snackBar.key,
          content: Row(
            children: [
              Expanded(child: snackBar.content),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('snackbar-tanya-bantuan-icon'),
                tooltip: 'Tanya / Bantuan (Operator Sistem)',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                style: IconButton.styleFrom(
                  backgroundColor: paletNotif.primary,
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ),
                icon: const Icon(
                  Icons.support_agent_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                onPressed: () {
                  hideCurrentSnackBar();
                  SiapBantuFab.tanyaNotifikasi(
                    null,
                    pesan: teks,
                    judul: 'Notifikasi POS',
                    fallbackNavigatorKey: navKey,
                  );
                },
              ),
            ],
          ),
          backgroundColor: snackBar.backgroundColor,
          elevation: snackBar.elevation,
          margin: snackBar.margin,
          padding: snackBar.padding,
          width: snackBar.width,
          shape: snackBar.shape,
          hitTestBehavior: snackBar.hitTestBehavior,
          behavior: snackBar.behavior,
          actionOverflowThreshold: snackBar.actionOverflowThreshold,
          showCloseIcon: snackBar.showCloseIcon,
          closeIconColor: snackBar.closeIconColor,
          duration: durasi,
          animation: snackBar.animation,
          onVisible: snackBar.onVisible,
          dismissDirection: snackBar.dismissDirection,
          clipBehavior: snackBar.clipBehavior,
        );
        return super.showSnackBar(
          diperkaya,
          snackBarAnimationStyle: snackBarAnimationStyle,
        );
      }
    }
    return super.showSnackBar(
      snackBar,
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
  }
}

class _SbPosThemePalette {
  final Color primary;
  final Color dark;
  final Color light;
  final Color textAccent;
  final Color softBg;
  final Color chipBorder;
  final Color subtitle;

  const _SbPosThemePalette({
    required this.primary,
    required this.dark,
    required this.light,
    required this.textAccent,
    required this.softBg,
    required this.chipBorder,
    required this.subtitle,
  });
}

/// Indikator ketik beranimasi "Operator Sistem sedang menyusun jawaban...":
/// avatar bulat berdenyut + tiga titik memantul + teks gradasi berkilau.
class _SbTypingIndicator extends StatefulWidget {
  final String teks;
  final Color? warnaTema;
  const _SbTypingIndicator({
    this.teks = 'Operator Sistem sedang menyusun jawaban...',
    this.warnaTema,
  });

  @override
  State<_SbTypingIndicator> createState() => _SbTypingIndicatorState();
}

class _SbTypingIndicatorState extends State<_SbTypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    )..repeat();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color warna =
        widget.warnaTema ?? _SiapBantuFabState._resolvePaletTema(context).primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: warna,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: warna.withValues(alpha: 0.35),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.smart_toy_rounded,
                color: Colors.white, size: 15),
          ),
          const SizedBox(width: 8),
          AnimatedBuilder(
            animation: _ctl,
            builder: (context, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (i) {
                  final t = (_ctl.value - i * 0.16) % 1.0;
                  final naik = t < 0.4 ? (t / 0.4) : 1 - ((t - 0.4) / 0.6);
                  final y = -4.0 * (naik < 0 ? 0 : naik);
                  final op = (0.35 + 0.65 * (naik < 0 ? 0 : naik)).clamp(0.35, 1.0);
                  return Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: Transform.translate(
                      offset: Offset(0, y),
                      child: Opacity(
                        opacity: op.toDouble(),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: warna,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              );
            },
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              widget.teks,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
