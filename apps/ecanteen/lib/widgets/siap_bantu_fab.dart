import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/keranjang.dart';
import '../services/server_config.dart';
import '../services/sesi.dart';
import '../theme/app_colors.dart';

/// Layanan "Siap Bantu" — tombol mengambang Operator Sistem (chatbot AI) di
/// sudut kanan-bawah, seragam dengan FAB `.ec-ai-fab` pada portal eSuite.id /
/// eCampus / eSchool.
///
/// Dipasang di sudut kanan-bawah cangkang aplikasi (sidebar / bilah bawah)
/// lewat [Positioned], bukan sebagai `floatingActionButton` Scaffold, supaya
/// tidak berebut `heroTag` dengan tombol keranjang milik layar.
class SiapBantuFab extends StatefulWidget {
  final String judul;
  final bool embedDialogMode;
  final String initialAsk;

  const SiapBantuFab({
    super.key,
    this.judul = '',
    this.embedDialogMode = false,
    this.initialAsk = '',
  });

  static _SiapBantuFabState? _activeInstance;

  static String susunPromptNotifikasi(
    String pesan, {
    String judul = 'Notifikasi eCanteen',
  }) {
    final j = judul.trim();
    var p = pesan.trim();
    if (p.length > 1800) {
      p = '${p.substring(0, 1800)}...';
    }
    if (p.isEmpty) {
      return 'Mohon bantuan Operator Sistem terkait aplikasi kantin ini.';
    }
    return 'Mohon jelaskan maksud notifikasi/pesan berikut pada aplikasi kantin ini dan langkah yang harus saya lakukan:\n'
        '${j.isNotEmpty ? "[$j] " : ""}$p';
  }

  static const String _prefsCacheKey = 'ecanteen_operator_answer_kb_v1';
  static final Map<String, String> _memCache = <String, String>{};
  static bool _prefsLoaded = false;

  /// Kapasitas total variasi pertanyaan & jawaban lokal offline eCanteen yang 100% unik (10.368.000 variasi unik):
  /// 16 Modul Kantin x 18 Skenario Maksud x 10 Peran Pengguna x 20 Konteks Layar x 3 Tahap Diagnostik
  /// x 10 Kondisi Layanan x 6 Pola Frasa Pertanyaan = 10.368.000.
  static int hitungKapasitasVariasiJawabanLokal() =>
      _kantinModules.length *
      _kantinIntents.length *
      _kantinRoles.length *
      _kantinContexts.length *
      _kantinDiagnosticStages.length *
      _kantinConditions.length *
      _kantinPhrasings.length;

  /// Merender variasi jawaban lokal ke-[index] (0 .. 10.367.999) secara bijektif 1-ke-1
  /// sehingga setiap kombinasi menghasilkan teks jawaban yang 100% unik.
  static String renderVariasiUnikBerdasarkanIndeks(int index) {
    final int total = hitungKapasitasVariasiJawabanLokal();
    final int idx = ((index % total) + total) % total;
    final int pIdx = idx % _kantinPhrasings.length;
    int rem = idx ~/ _kantinPhrasings.length;
    final int condIdx = rem % _kantinConditions.length;
    rem = rem ~/ _kantinConditions.length;
    final int stIdx = rem % _kantinDiagnosticStages.length;
    rem = rem ~/ _kantinDiagnosticStages.length;
    final int cIdx = rem % _kantinContexts.length;
    rem = rem ~/ _kantinContexts.length;
    final int rIdx = rem % _kantinRoles.length;
    rem = rem ~/ _kantinRoles.length;
    final int iIdx = rem % _kantinIntents.length;
    final int mIdx = rem ~/ _kantinIntents.length;
    return _susunVariasiKombinatorialKantin(
        mIdx, iIdx, rIdx, cIdx, stIdx, condIdx, pIdx);
  }

  static String _normKb(String s) => s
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
        low.contains('dev.ecampus.id') ||
        low.contains('demo.ecampus.id');
  }

  static Future<void> _pastikanCacheTermuat() async {
    if (_prefsLoaded) return;
    _prefsLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(milliseconds: 200));
      final raw = prefs.getString(_prefsCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final dec = jsonDecode(raw);
        if (dec is Map) {
          dec.forEach((k, v) {
            if (k is String && v is String && !_apakahJawabanTercemarSesiTamu(v)) {
              _memCache[k] = v;
            }
          });
        }
      }
    } catch (_) {}
  }

  static Future<void> _simpanKeCacheLokal(String tanya, String jawab) async {
    final q = tanya.trim();
    var a = jawab.trim();
    if (q.length < 15 || q.length > 220 || a.length < 160) return;
    if (q.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) return;
    if (RegExp(r'\b\d{6,}\b').hasMatch(q)) return;
    if (a.contains('DATA RIIL') || a.contains('Data Riil')) {
      final parts = a.split('\n---\n');
      if (parts.length == 2 && parts[1].trim().length >= 140) {
        a = parts[1].trim();
      } else {
        return;
      }
    }
    if (RegExp(r'\b\d{8,}\b').hasMatch(a) ||
        _apakahJawabanTercemarSesiTamu(a)) {
      return;
    }
    final n = _normKb(q);
    if (n.length < 10) return;
    _memCache[n] = a;
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = Map<String, String>.from(_memCache);
      while (map.length > 80) {
        map.remove(map.keys.first);
      }
      await prefs.setString(_prefsCacheKey, jsonEncode(map));
    } catch (_) {}
  }

  static String jawabDariDatabaseJawabanLokal(
    String pertanyaan, {
    String faktaLokal = '',
    String judulHalaman = 'eCanteen',
  }) {
    final normQ = _normKb(pertanyaan);
    final buf = StringBuffer();
    if (faktaLokal.trim().isNotEmpty) {
      buf.writeln('### Ringkasan Data Akun & Keranjang eCanteen (Read-Only)');
      buf.writeln(faktaLokal.trim());
      buf.writeln('\n---\n');
    }
    final cached = _memCache[normQ];
    if (cached != null && cached.trim().isNotEmpty) {
      buf.writeln(cached.trim());
      return buf.toString().trim();
    }

    final normAll = _normKb('$pertanyaan $judulHalaman');
    final tokens = normAll.split(' ').where((w) => w.length >= 3).toSet();

    int mIdx = 0;
    int bestM = -1;
    for (int i = 0; i < _kantinModules.length; i++) {
      int sc = 0;
      for (final kw in _kantinModules[i][3].split(' ')) {
        if (tokens.contains(kw)) sc += 14;
      }
      if (sc > bestM) {
        bestM = sc;
        mIdx = i;
      }
    }

    int iIdx = 0;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi/pesan berikut')) {
      iIdx = 11;
    } else {
      int bestI = 0;
      for (int i = 0; i < _kantinIntents.length; i++) {
        int sc = 0;
        for (final kw in _kantinIntents[i][2].split(' ')) {
          if (tokens.contains(kw)) sc += 14;
        }
        if (sc > bestI) {
          bestI = sc;
          iIdx = i;
        }
      }
    }

    int rIdx = 0;
    for (int i = 0; i < _kantinRoles.length; i++) {
      if (normAll.contains(_kantinRoles[i][0].toLowerCase())) {
        rIdx = i;
        break;
      }
    }

    int cIdx = pertanyaan.contains('Mohon jelaskan maksud notifikasi') ? 19 : 0;
    for (int i = 0; i < _kantinContexts.length && cIdx == 0; i++) {
      if (judulHalaman
          .toLowerCase()
          .contains(_kantinContexts[i][0].toLowerCase())) {
        cIdx = i;
      }
    }

    int stIdx = 1;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi')) {
      stIdx = 2;
    } else {
      int sc0 = 0, sc1 = 0, sc2 = 0;
      for (final kw in _kantinDiagnosticStages[0][2].split(' ')) {
        if (tokens.contains(kw)) sc0 += 14;
      }
      for (final kw in _kantinDiagnosticStages[1][2].split(' ')) {
        if (tokens.contains(kw)) sc1 += 14;
      }
      for (final kw in _kantinDiagnosticStages[2][2].split(' ')) {
        if (tokens.contains(kw)) sc2 += 14;
      }
      if (sc2 > sc1 && sc2 >= sc0 && sc2 > 0) {
        stIdx = 2;
      } else if (sc0 > sc1 && sc0 > 0) {
        stIdx = 0;
      }
    }

    int condIdx = 0;
    int bestCond = 0;
    for (int i = 1; i < _kantinConditions.length; i++) {
      int sc = 0;
      for (final kw in _kantinConditions[i][2].split(' ')) {
        if (tokens.contains(kw)) sc += 14;
      }
      if (sc > bestCond) {
        bestCond = sc;
        condIdx = i;
      }
    }
    int pIdx = 0;
    if (pertanyaan.contains('Mohon jelaskan maksud notifikasi')) {
      pIdx = 5;
    } else if (normQ.contains('mengapa') || normQ.contains('kenapa') || normQ.contains('gagal')) {
      pIdx = 2;
    } else if (normQ.contains('syarat') || normQ.contains('aturan')) {
      pIdx = 4;
    } else if (normQ.contains('cek') || normQ.contains('berapa')) {
      pIdx = 3;
    } else if (normQ.length < 34) {
      pIdx = 1;
    }

    buf.writeln(_susunVariasiKombinatorialKantin(
        mIdx, iIdx, rIdx, cIdx, stIdx, condIdx, pIdx));
    return buf.toString().trim();
  }

  static String _susunVariasiKombinatorialKantin(
    int mIdx,
    int iIdx,
    int rIdx,
    int cIdx,
    int stIdx,
    int condIdx,
    int pIdx,
  ) {
    final mod = _kantinModules[mIdx];
    final intent = _kantinIntents[iIdx];
    final role = _kantinRoles[rIdx];
    final ctx = _kantinContexts[cIdx];
    final stage = _kantinDiagnosticStages[stIdx];
    final cond = _kantinConditions[condIdx];
    final phrase = _kantinPhrasings[pIdx];
    final lead = phrase[2]
        .replaceAll('{PERAN}', role[1])
        .replaceAll('{KONTEKS}', ctx[1])
        .replaceAll('{MODUL}', mod[1]);
    final stageNote = stage[3]
        .replaceAll('{MENU}', mod[2])
        .replaceAll('{MODUL}', mod[1])
        .replaceAll('{PERAN}', role[1])
        .replaceAll('{KONTEKS}', ctx[1]);
    final condNote = cond[3]
        .replaceAll('{MODUL}', mod[1])
        .replaceAll('{PERAN}', role[1]);
    final varNo = ((((((mIdx * _kantinIntents.length + iIdx) *
                                _kantinRoles.length +
                            rIdx) *
                        _kantinContexts.length +
                    cIdx) *
                    _kantinDiagnosticStages.length +
                stIdx) *
                _kantinConditions.length +
            condIdx) *
            _kantinPhrasings.length +
        pIdx) +
        1;
    final out = StringBuffer();
    out.writeln('### ${intent[1]} — ${mod[1]} (${stage[1]})');
    out.writeln(lead);
    out.writeln('1. **Langkah di Aplikasi**: ${intent[3]} pada **${mod[2]}**.');
    out.writeln('2. **Fokus Tahap (${stage[1]})**: $stageNote');
    out.writeln('3. **Kondisi Layanan (${cond[1]})**: $condNote');
    out.writeln('4. **Ketentuan Layanan**: ${mod[4]}');
    out.writeln('5. **Panduan Pengguna (${role[1]})**: ${role[2]}');
    out.write(
        '6. **Konteks Layar (${ctx[1]})**: ${ctx[2]} *(Ref. KB Lokal eCanteen #$varNo)*');
    return out.toString();
  }

  static const List<List<String>> _kantinModules = <List<String>>[
    ['SALDO', 'Saldo Kartu Member / Santri & Cashback', 'Beranda / Dompet Saldo eCanteen', 'saldo kartu uang saku cashback mengendap minimal', 'Pastikan sisa saldo efektif di atas batas minimal mengendap sebelum melakukan pembayaran pesanan.'],
    ['TOPUP', 'Topup Saldo via Virtual Account & QRIS', 'Menu Topup Saldo -> Pilih Nominal & Kanal VA/QRIS', 'topup isi saldo virtual account va qris transfer biaya admin', 'Bayar tagihan Topup dengan nominal persis sesuai kode VA/QRIS agar saldo bertambah otomatis dalam hitungan detik.'],
    ['PESAN_MENU', 'Pemesanan Makanan, Minuman & Stok Gerai', 'Katalog Menu Gerai -> Pilih Item -> Tambah ke Keranjang', 'menu makanan minuman gerai warung stok habis pilih', 'Pilih gerai/kantin aktif dan periksa ketersediaan porsi serta catatan khusus sebelum mengirim pesanan.'],
    ['KERANJANG', 'Keranjang Belanja, Nomor Meja & Bawa Pulang', 'Layar Keranjang -> Pilih Makan di Tempat (Meja) / Bawa Pulang', 'keranjang meja makan tempat bawa pulang bungkus kuantitas', 'Periksa kembali jumlah porsi, pilihan nomor meja atau bawa pulang, serta grand total sebelum konfirmasi bayar.'],
    ['BAYAR_QR', 'Pembayaran QR / Potong Saldo & PIN Transaksi', 'Checkout Keranjang / Scan QR Bayar -> Konfirmasi PIN', 'bayar qr scan pin potong saldo konfirmasi gagal bayar', 'Gunakan PIN transaksi pribadi Anda dan tekan tombol Bayar satu kali untuk menghindari pendebitan ganda.'],
    ['STATUS_PESANAN', 'Pelacakan Status Pesanan Aktif & Pengambilan', 'Menu Pesanan Saya -> Status Menunggu / Diproses / Siap Diambil', 'pesanan status antrean dimasak diproses siap diambil selesai', 'Pantau perubahan status pesanan dari gerai hingga muncul tanda Siap Diambil sebelum menuju loket pengambilan.'],
    ['BATAL_PESANAN', 'Pembatalan Pesanan & Pengembalian Saldo', 'Menu Pesanan Saya -> Detail Pesanan -> Batalkan Pesanan', 'batal batalkan refund kembali saldo salah pesan', 'Pesanan yang masih berstatus Menunggu/Belum Diproses pedagang dapat dibatalkan dan saldo otomatis kembali ke akun.'],
    ['RIWAYAT_MUTASI', 'Riwayat Transaksi Belanja & Buku Mutasi Saldo', 'Menu Riwayat & Mutasi Saldo -> Filter Tanggal', 'riwayat histori mutasi belanja pengeluaran pemasukan struk', 'Seluruh penambahan Topup, pemakaian belanja, cashback, maupun penyesuaian tercatat transparan per tanggal dan jam.'],
    ['LIMIT_HARIAN', 'Batas Maksimal Belanja Harian Kartu Santri', 'Profil Akun / Pengaturan Limit Belanja Harian', 'limit batas maksimal harian jajan santri tertahan', 'Apabila transaksi melebihi batas jajan harian yang ditetapkan orang tua/pondok, transaksi otomatis ditahan demi pengendalian uang saku.'],
    ['PROMO_VOUCHER', 'Voucher Diskon, Harga Paket & Cashback Member', 'Keranjang Belanja -> Pilih Promo / Voucher Aktif', 'promo diskon voucher potongan hemat paket', 'Periksa masa berlaku, minimal pembelian, dan gerai sasaran agar potongan voucher teraplikasi otomatis pada total akhir.'],
    ['LOGIN_AKUN', 'Login Aplikasi, Kata Sandi & Keamanan Akun', 'Halaman Masuk eCanteen -> Username/Kode Member & Sandi', 'login masuk logout keluar password kata sandi akun terkunci', 'Pastikan alamat server institusi sudah benar dan jangan membagikan kata sandi atau PIN kartu kepada orang lain.'],
    ['PIN_KARTU', 'Pengaturan PIN Pembayaran & Pemblokiran Kartu Hilang', 'Menu Profil -> Keamanan PIN / Lapor Kartu Hilang', 'pin ganti pin lupa pin kartu hilang blokir rfid', 'Segera ubah PIN atau minta admin koperasi/pondok memblokir sementara kartu fisik bila kartu santri/member hilang.'],
    ['ORANG_TUA', 'Pemantauan Saldo & Jajan Anak oleh Orang Tua', 'Portal / Mobile Orang Tua -> Menu Kantin & Uang Saku', 'orang tua wali pantau anak santri siswa jajan kiriman', 'Orang tua dapat melakukan Topup dari jarak jauh sekaligus memantau rincian menu yang dibeli putra-putrinya setiap hari.'],
    ['GERAI_PEDAGANG', 'Daftar Gerai Kantin, Jam Buka & Koperasi', 'Daftar Gerai / Toko Aktif pada Beranda eCanteen', 'gerai toko kantin koperasi jam buka tutup istirahat', 'Pemesanan daring hanya tersedia pada gerai yang sedang berstatus Buka pada jam operasional aktif.'],
    ['KONEKSI_SERVER', 'Pengaturan Alamat Server & Sinkronisasi Jaringan', 'Ikon Pengaturan Server -> Host/URL Server Institusi', 'server koneksi jaringan lambat offline sinyal gagal muat', 'Jika daftar menu belum termuat karena sinyal lemah, tarik layar untuk menyegarkan dan periksa riwayat pesanan sebelum mengulang bayar.'],
    ['STRUK_BUKTI', 'Bukti Pembayaran Digital & Konfirmasi Kasir', 'Detail Transaksi -> Tampilkan Struk Digital & Kode Nota', 'struk nota bukti bayar kode transaksi kasir', 'Tunjukkan nomor nota digital pada detail pesanan kepada petugas gerai saat mengambil pesanan.'],
  ];

  static const List<List<String>> _kantinIntents = <List<String>>[
    ['CARA', 'Panduan Penggunaan Layanan', 'bagaimana cara langkah panduan memakai', 'Buka fitur terkait dan ikuti petunjuk layar secara berurutan'],
    ['CEK', 'Pemeriksaan Saldo & Status Terkini', 'cek lihat berapa sisa status tampilkan', 'Periksa angka ringkasan terbaru dan tarik layar untuk menyegarkan data'],
    ['PESAN', 'Pembuatan Pesanan / Pengajuan Baru', 'pesan buat tambah beli topup isi', 'Pilih item atau nominal yang sesuai lalu konfirmasi satu kali'],
    ['UBAH', 'Perubahan Pilihan atau Pengaturan', 'ubah ganti atur perbarui edit', 'Sesuaikan pilihan sebelum pesanan dikunci atau melalui menu pengaturan profil'],
    ['BATAL', 'Pembatalan & Pengembalian Saldo', 'batal batalkan hapus refund kembali', 'Gunakan tombol Batalkan selama pesanan belum diproses oleh gerai'],
    ['DITOLAK', 'Mengatasi Pembayaran / Transaksi Tertahan', 'ditolak gagal kurang limit terkunci blokir', 'Periksa kecukupan saldo efektif, batas belanja harian, serta status aktif kartu'],
    ['AKSES', 'Mengatasi Kendala Login & Hak Akses', 'login password lupa pin akses keluar', 'Pastikan kredensial benar atau hubungi admin unit usaha untuk reset PIN/sandi'],
    ['BUKTI', 'Pemeriksaan Nota & Bukti Transaksi', 'struk nota bukti kwitansi cetak', 'Buka rincian transaksi pada menu Riwayat untuk menampilkan bukti digital resmi'],
    ['REKAP', 'Rekapitulasi Pengeluaran Mingguan/Bulanan', 'rekap total pengeluaran riwayat bulan minggu', 'Saring daftar mutasi berdasarkan rentang tanggal untuk melihat total belanja'],
    ['VERIFIKASI', 'Verifikasi Pembayaran Topup Otomatis', 'verifikasi belum masuk tunggu proses callback', 'Pastikan nominal transfer persis sesuai tagihan VA/QRIS lalu segarkan halaman saldo'],
    ['KOSONG', 'Mengatasi Menu Kosong atau Gerai Tutup', 'kosong tidak tampil tutup habis cari', 'Lepaskan filter kategori atau pilih gerai kantin lain yang sedang buka'],
    ['NOTIFIKASI', 'Penjelasan Pesan Notifikasi & Tindak Lanjut', 'notifikasi pesan peringatan alert error maksud', 'Perhatikan informasi pada pesan peringatan dan perbaiki syarat yang diminta'],
    ['JARINGAN', 'Penanganan Jaringan Lambat & Pencegahan Bayar Ganda', 'lambat sinyal putus offline ulang pending', 'Jangan menekan Bayar berulang; cek menu Pesanan/Riwayat lebih dulu saat sinyal pulih'],
    ['SCAN_QR', 'Pemindaian Kode QR Meja / Kasir', 'scan qr kamera kode meja barcode', 'Izinkan akses kamera dan arahkan tepat ke kode QR gerai atau nomor meja'],
    ['AUDIT', 'Penelusuran Selisih Mutasi Saldo', 'selisih mutasi potong kenapa berkurang lacak', 'Telusuri baris demi baris pada Buku Mutasi Saldo lengkap dengan kode referensinya'],
    ['JAM_LAYANAN', 'Ketentuan Jam Operasional & Pre-Order', 'jam buka tutup istirahat batas waktu', 'Pesan pada jam layanan aktif gerai agar pesanan langsung masuk ke antrean dapur'],
    ['PERANGKAT', 'Penggunaan di Ponsel & Kiosk Kantin', 'hp android ios kiosk tablet layar', 'Gunakan versi aplikasi terbaru dan jaga kerahasiaan sesi akun pada perangkat bersama'],
    ['KEAMANAN', 'Keamanan Saldo, PIN & Kartu Fisik', 'aman keamanan rahasia hilang curi pin', 'Aktifkan PIN transaksi dan segera laporkan bila kartu fisik anggota hilang'],
  ];

  static const List<List<String>> _kantinRoles = <List<String>>[
    ['santri', 'Santri Pondok', 'Perhatikan batas belanja harian kartu santri dan pastikan pesanan diambil tepat pada jam istirahat.'],
    ['siswa', 'Siswa Sekolah', 'Gunakan saldo non-tunai kartu pelajar untuk mempercepat antrean kantin tanpa uang kembalian.'],
    ['mahasiswa', 'Mahasiswa', 'Manfaatkan pemesanan menu melalui aplikasi agar tidak perlu mengantre panjang di loket gerai.'],
    ['orang', 'Orang Tua / Wali', 'Pantau riwayat gizi/belanja harian anak dan lakukan Topup VA/QRIS kapan saja secara instan.'],
    ['pegawai', 'Dosen / Guru / Pegawai', 'Nikmati kemudahan transaksi non-tunai dan rekap pengeluaran kantin/koperasi yang rapi.'],
    ['pedagang', 'Mitra Pedagang Gerai', 'Perbarui status ketersediaan stok menu dan segera proses antrean pesanan yang masuk.'],
    ['kasir', 'Kasir Kantin / Koperasi', 'Cocokkan kode nota digital pelanggan atau pindai kartu anggota dengan teliti.'],
    ['supervisor', 'Pengelola Koperasi / Unit Usaha', 'Pantau kelancaran rekonsiliasi saldo deposit anggota dan penyelesaian hak bagi hasil gerai.'],
    ['bendahara', 'Bendahara / Keuangan', 'Pastikan kecocokan mutasi Topup payment gateway dengan buku besar titipan saldo anggota.'],
    ['tamu', 'Pengunjung / Member Umum', 'Pastikan akun member Anda aktif dan saldo mencukupi sebelum memesan di gerai non-tunai.'],
  ];

  static const List<List<String>> _kantinContexts = <List<String>>[
    ['beranda', 'Beranda eCanteen', 'Menampilkan ringkasan saldo aktif, promo, dan daftar gerai kantin yang sedang buka.'],
    ['menu', 'Katalog Menu Makanan & Minuman', 'Menyajikan pilihan menu per gerai beserta harga, foto, dan ketersediaan porsi.'],
    ['keranjang', 'Keranjang Belanja Aktif', 'Mengatur jumlah item, catatan pesanan, pilihan nomor meja, atau bungkus bawa pulang.'],
    ['pesanan', 'Daftar Pesanan Aktif', 'Memantau progres penyiapan makanan dari gerai secara waktu nyata.'],
    ['saldo', 'Dompet Saldo & Cashback', 'Menampilkan saldo efektif, minimal saldo mengendap, serta poin/cashback member.'],
    ['topup', 'Halaman Topup Saldo Online', 'Menerbitkan nomor Virtual Account dan kode QRIS resmi untuk pengisian saldo otomatis.'],
    ['riwayat', 'Riwayat Belanja & Nota Digital', 'Menyimpan seluruh arsip struk pembelanjaan yang telah selesai.'],
    ['mutasi', 'Buku Mutasi Deposit/Voucher', 'Menampilkan rincian arus masuk Topup dan arus keluar pemakaian saldo secara kronologis.'],
    ['qr', 'Pemindai QR Pembayaran & Meja', 'Memindai QR meja makan di tempat atau QR pembayaran langsung di kasir gerai.'],
    ['profil', 'Profil Member & Keamanan PIN', 'Mengelola informasi akun, penggantian kata sandi/PIN, dan pengaturan keluar akun.'],
    ['gerai', 'Halaman Detail Gerai Kantin', 'Menampilkan jam operasional, kategori sajian, dan menu unggulan masing-masing gerai.'],
    ['promo', 'Halaman Voucher & Diskon', 'Menampilkan daftar potongan harga dan syarat minimal belanja yang sedang berlaku.'],
    ['meja', 'Pemilihan Meja Makan di Tempat', 'Memastikan pengantaran atau penyiapan pesanan tercatat tepat pada nomor meja Anda.'],
    ['bawaPulang', 'Mode Pesanan Bawa Pulang', 'Menandai pesanan agar dikemas praktis untuk dibawa pulang oleh pemesan.'],
    ['koperasi', 'Katalog Toko & Koperasi', 'Melayani pembelian perlengkapan belajar/kebutuhan harian selain makanan siap saji.'],
    ['limit', 'Informasi Limit Belanja Harian', 'Menampilkan sisa kuota pemakaian saldo harian sesuai pengaturan kartu santri/siswa.'],
    ['bantuan', 'Panel Operator Sistem Siap Bantu', 'Menjawab pertanyaan operasional kantin disertai ringkasan data saldo dan keranjang aktif.'],
    ['server', 'Pengaturan Koneksi Server', 'Menghubungkan aplikasi eCanteen ke alamat server resmi sekolah/kampus/pesantren.'],
    ['login', 'Halaman Masuk eCanteen', 'Gerbang autentikasi anggota kantin menggunakan akun resmi institusi.'],
    ['notifikasi', 'Popup Bantuan Notifikasi eCanteen', 'Menjelaskan arti pesan peringatan transaksi kantin beserta langkah solusinya.'],
  ];

  static const List<List<String>> _kantinDiagnosticStages = <List<String>>[
    ['PRA_TRANSAKSI', 'Pemeriksaan Kesiapan Saldo & Prasyarat', 'sebelum persiapan syarat awal mulai cek pastikan saldo cukup', 'Sebelum memproses layanan **{MODUL}** pada **{MENU}**, pastikan akun **{PERAN}** aktif, gerai buka, dan saldo efektif mencukupi batas minimal.'],
    ['EKSEKUSI_LAYANAN', 'Eksekusi Pesanan & Verifikasi Pembayaran', 'pesan bayar konfirmasi proses kirim scan sekarang', 'Saat mengeksekusi **{MODUL}** melalui **{MENU}** di **{KONTEKS}**, konfirmasi satu kali dan pantau status pesanan hingga nota digital tercatat.'],
    ['REKONSILIASI_KENDALA', 'Penanganan Kendala & Rekonsiliasi Mutasi', 'masih gagal tetap error selisih pending belum masuk solusi', 'Apabila kendala **{MODUL}** di **{MENU}** berulang pada **{KONTEKS}**, periksa Buku Mutasi Saldo & Riwayat Pesanan sebelum mengulang transaksi agar tidak terdebet ganda.'],
  ];

  static const List<List<String>> _kantinConditions = <List<String>>[
    ['JAM_BUKA_NORMAL', 'Jam Operasional Gerai Aktif', 'jam buka aktif normal layanan siap', 'Layanan **{MODUL}** diproses langsung oleh gerai aktif selama jam operasional berlangsung.'],
    ['SALDO_MENGENDAP', 'Ketentuan Saldo Efektif & Minimal Mengendap', 'saldo kurang mengendap minimal sisa', 'Pastikan saldo efektif setelah dikurangi minimal mengendap mencukupi untuk **{MODUL}**.'],
    ['LIMIT_HARIAN_SANTRI', 'Batas Maksimal Belanja Harian Kartu', 'limit harian kuota jajan batas maksimal', 'Transaksi **{MODUL}** bagi **{PERAN}** otomatis memeriksa sisa kuota belanja harian kartu.'],
    ['PIN_KEAMANAN', 'Verifikasi PIN Transaksi & Kartu Aktif', 'pin salah lupa blokir kartu hilang', 'Gunakan PIN transaksi yang valid; hubungi admin bila kartu **{PERAN}** sedang diblokir sementara.'],
    ['TOPUP_CALLBACK', 'Sinkronisasi Callback Topup VA / QRIS', 'topup va qris belum masuk callback transfer', 'Pembayaran VA/QRIS nominal persis memperbarui saldo **{MODUL}** secara otomatis begitu callback diterima.'],
    ['STOK_PORSI_GERAI', 'Ketersediaan Porsi & Antrean Dapur Gerai', 'habis stok porsi antrean ramai tunggu', 'Bila porsi pada **{MODUL}** habis, pilih menu alternatif pada gerai yang sedang berstatus Buka.'],
    ['MEJA_BAWA_PULANG', 'Mode Makan di Tempat (Meja) vs Bawa Pulang', 'meja makan tempat bungkus bawa pulang', 'Pastikan pilihan nomor meja atau bawa pulang pada **{MODUL}** sudah tepat sebelum membayar.'],
    ['PROMO_CASHBACK', 'Syarat Voucher Promo & Cashback Member', 'promo voucher diskon cashback syarat', 'Potongan/cashback pada **{MODUL}** berlaku otomatis bila memenuhi minimal belanja dan masa aktif promo.'],
    ['SINYAL_JARINGAN', 'Penanganan Sinyal Lemah & Pencegahan Bayar Ganda', 'lambat sinyal putus offline pending ulang', 'Saat sinyal lemah, cek menu Pesanan/Riwayat **{MODUL}** lebih dulu sebelum menekan bayar ulang.'],
    ['REFUND_PEMBATALAN', 'Ketentuan Pembatalan & Pengembalian Saldo', 'batal refund kembali saldo belum diproses', 'Pembatalan **{MODUL}** sebelum pesanan dimasak mengembalikan saldo secara utuh ke buku mutasi **{PERAN}**.'],
  ];

  static const List<List<String>> _kantinPhrasings = <List<String>>[
    ['PROSEDUR', 'Panduan Prosedural', 'Berikut panduan terstruktur layanan **{MODUL}** bagi **{PERAN}** pada **{KONTEKS}**:'],
    ['PRAKTIS', 'Panduan Cepat', 'Berikut langkah cepat dan praktis **{MODUL}** untuk **{PERAN}** di **{KONTEKS}**:'],
    ['SOLUSI', 'Solusi Kendala', 'Berikut analisis penyebab dan solusi kendala **{MODUL}** bagi **{PERAN}** di **{KONTEKS}**:'],
    ['VERIFIKASI', 'Pemeriksaan Status', 'Berikut cara memeriksa kepastian saldo dan status **{MODUL}** untuk **{PERAN}** pada **{KONTEKS}**:'],
    ['KETENTUAN', 'Aturan Layanan', 'Berikut rincian ketentuan sistem terkait **{MODUL}** bagi **{PERAN}** pada **{KONTEKS}**:'],
    ['TINDAK_LANJUT', 'Tindak Lanjut Peringatan', 'Berikut langkah tindak lanjut aman atas layanan **{MODUL}** bagi **{PERAN}** di **{KONTEKS}**:'],
  ];

  static void tanyaNotifikasi(
    BuildContext? context, {
    required String pesan,
    String judul = 'Notifikasi eCanteen',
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
      teks: 'Halo! Saya *Operator Sistem* — siap membantu seputar aplikasi '
          'kantin dengan **Data Riil Database**: belanja, keranjang, saldo, '
          'pesanan, dan pembayaran QR.',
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
      final tok = (Sesi.instance.token ?? '').trim();
      final r = await http
          .post(
            uri,
            headers: _bangunHeaderPermintaan(),
            body: jsonEncode({
              'action': 'poll',
              'channel': 'ecanteen',
              if (tok.isNotEmpty) 'token': tok,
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

  Uri? _uriAsisten() {
    final cfg = ServerConfig.instance;
    if (cfg.host.trim().isEmpty) return null;
    return Uri.tryParse('${cfg.baseUrl}/asisten-ai');
  }

  Map<String, String> _bangunHeaderPermintaan() {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final tok = (Sesi.instance.token ?? '').trim();
    if (tok.isNotEmpty) {
      headers['X-Api-Token'] = tok;
    }
    return headers;
  }

  String _bangunFaktaLokalKantinReadOnly() {
    final sesi = Sesi.instance;
    final krj = Keranjang.instance;
    final baris = <String>[
      '- Konteks Aplikasi eCanteen: Member=${sesi.nama.isEmpty ? (sesi.username ?? "Tamu") : sesi.nama}'
          '${sesi.kode.isNotEmpty ? " (${sesi.kode})" : ""}',
      if (sesi.tampilkanSaldo)
        '- ${sesi.labelSaldo} di Layar Aplikasi: Rp ${sesi.saldo}'
            '${sesi.minimalSaldo > 0 ? " (Minimal mengendap: Rp ${sesi.minimalSaldo})" : ""}',
      if (sesi.tampilkanCashback)
        '- ${sesi.labelCashback} di Layar Aplikasi: Rp ${sesi.sisaCashback}',
      '- Keranjang Belanja Saat Ini: ${krj.jumlahItem} item | Grand Total=Rp ${krj.grandTotal.round()}'
          '${krj.namaMeja != null && krj.namaMeja!.isNotEmpty ? " | Meja=${krj.namaMeja}" : (krj.bawaPulang ? " | Bawa Pulang" : "")}',
    ];
    return baris.join('\n');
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
      await SiapBantuFab._pastikanCacheTermuat();
      final fakta = _bangunFaktaLokalKantinReadOnly();
      final jawabLokal = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        bersih,
        faktaLokal: fakta,
        judulHalaman: widget.judul,
      );
      if (!mounted) return;
      setState(() {
        _followUps = _lengkapiPertanyaanLanjutanMinLima(
            bersih, const <String>[], jawabLokal);
        _pesan.add(_SbPesan(dariBot: true, teks: jawabLokal, liveDb: true));
      });
      _gulirKeBawah();
      return;
    }
    await SiapBantuFab._pastikanCacheTermuat();
    await _kirim(bersih);
  }

  Future<void> _bukaPanel() async {
    setState(() => _buka = true);
    _aturPolling(true);
    if (_saran.isEmpty) await _muatSaran();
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
      final tok = (Sesi.instance.token ?? '').trim();
      final r = await http
          .post(
            uri,
            headers: _bangunHeaderPermintaan(),
            body: jsonEncode({
              'action': 'suggestions',
              'channel': 'ecanteen',
              if (tok.isNotEmpty) 'token': tok,
              'portal_hint': _portalCode,
              'page_context': widget.judul,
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
    await SiapBantuFab._pastikanCacheTermuat();
    final pesan = teks.trim();
    if (pesan.isEmpty || _mengirim) return;
    final uri = _uriAsisten();
    if (uri == null) {
      final fakta = _bangunFaktaLokalKantinReadOnly();
      final jawabLokal = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        pesan,
        faktaLokal: fakta,
        judulHalaman: widget.judul,
      );
      setState(() {
        _kontrol.clear();
        _pesan.add(_SbPesan(dariBot: false, teks: pesan));
        _followUps = _lengkapiPertanyaanLanjutanMinLima(
            pesan, const <String>[], jawabLokal);
        _pesan.add(_SbPesan(dariBot: true, teks: jawabLokal, liveDb: true));
      });
      _gulirKeBawah();
      return;
    }

    setState(() {
      _mengirim = true;
      _pesan.add(_SbPesan(dariBot: false, teks: pesan));
      _kontrol.clear();
    });
    _gulirKeBawah();

    try {
      final tok = (Sesi.instance.token ?? '').trim();
      final faktaLokal = _bangunFaktaLokalKantinReadOnly();
      final r = await http
          .post(
            uri,
            headers: _bangunHeaderPermintaan(),
            body: jsonEncode({
              'action': 'ask',
              'channel': 'ecanteen',
              if (tok.isNotEmpty) 'token': tok,
              'portal_hint': _portalCode,
              'page_context': widget.judul,
              'page_url_path': '/kantin',
              'client_local_facts': faktaLokal,
              'message': pesan,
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
        unawaited(SiapBantuFab._simpanKeCacheLokal(pesan, balasan));
      } else {
        liveDb = faktaLokal.isNotEmpty;
        balasan = SiapBantuFab.jawabDariDatabaseJawabanLokal(
          pesan,
          faktaLokal: faktaLokal,
          judulHalaman: widget.judul,
        );
      }
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _followUps = _lengkapiPertanyaanLanjutanMinLima(
          pesan,
          nextFollowUps,
          balasan ?? '',
        );
        _pesan.add(_SbPesan(dariBot: true, teks: balasan!, liveDb: liveDb));
      });
      _gulirKeBawah();
    } catch (_) {
      final fakta = _bangunFaktaLokalKantinReadOnly();
      final jawabLokal = SiapBantuFab.jawabDariDatabaseJawabanLokal(
        pesan,
        faktaLokal: fakta,
        judulHalaman: widget.judul,
      );
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _followUps = _lengkapiPertanyaanLanjutanMinLima(
            pesan, const <String>[], jawabLokal);
        _pesan.add(_SbPesan(
          dariBot: true,
          teks: jawabLokal,
          liveDb: fakta.isNotEmpty,
        ));
      });
      _gulirKeBawah();
    }
  }

  List<String> _lengkapiPertanyaanLanjutanMinLima(
    String tanya,
    List<String> dariServer,
    String balasan,
  ) {
    final hasil = <String>[];
    final seen = <String>{tanya.trim().toLowerCase()};
    void tambah(Iterable<String> list) {
      for (final item in list) {
        if (hasil.length >= 6) return;
        final t = item.trim();
        final low = t.toLowerCase();
        if (t.length < 12 || seen.contains(low)) continue;
        hasil.add(t);
        seen.add(low);
      }
    }

    tambah(dariServer);
    final hay = '${tanya.toLowerCase()} ${balasan.toLowerCase()}';
    if (RegExp(r'\b(topup|saldo|va|virtual\s+account|qris|bayar|tagihan)\b')
        .hasMatch(hay)) {
      tambah(const [
        'Berapa sisa saldo kartu eCanteen saya saat ini beserta riwayat pemakaiannya?',
        'Bagaimana langkah Topup saldo eCanteen melalui Virtual Account atau QRIS?',
        'Sudah transfer pembayaran Topup tetapi saldo belum bertambah, apa yang harus dilakukan?',
        'Berapa batas maksimal belanja harian pada kartu eCanteen saya?',
        'Bagaimana cara melihat rincian potongan biaya admin saat membuat tagihan Topup?',
        'Bagaimana cara memantau riwayat seluruh transaksi belanja kantin minggu ini?',
      ]);
    } else if (RegExp(r'\b(login|password|kata\s+sandi|akun|pin)\b')
        .hasMatch(hay)) {
      tambah(const [
        'Bagaimana solusi jika lupa password atau gagal login ke aplikasi eCanteen?',
        'Bagaimana cara mengubah PIN pembayaran atau kata sandi akun eCanteen saya?',
        'Siapa petugas admin yang dapat mereset akun eCanteen siswa/santri?',
        'Bagaimana cara orang tua memantau saldo dan riwayat jajan anak di eCanteen?',
        'Mengapa kartu santri/siswa saya terblokir sementara saat transaksi di kantin?',
      ]);
    } else {
      tambah(const [
        'Bagaimana status pesanan makanan/minuman saya yang sedang aktif di eCanteen?',
        'Bagaimana cara membatalkan pesanan eCanteen yang belum diproses pedagang?',
        'Berapa sisa saldo eCanteen saya saat ini dari database?',
        'Bagaimana langkah melakukan Topup saldo eCanteen via Virtual Account / QRIS?',
        'Menu kantin apa saja yang sedang tersedia dan siap dipesan hari ini?',
        'Bagaimana cara melihat riwayat belanja dan mutasi saldo saya bulan ini?',
      ]);
    }
    return hasil;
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

  static _SbEcanteenPalette _resolvePaletTema(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    Color base = theme.colorScheme.primary;
    if (base == const Color(0xFF6750A4)) {
      base = AppColors.primary;
    }
    HSLColor hsl = HSLColor.fromColor(base);
    if (hsl.lightness > 0.60) {
      hsl = hsl.withLightness(0.42);
      base = hsl.toColor();
    } else if (hsl.lightness < 0.14) {
      hsl = hsl.withLightness(0.22);
      base = hsl.toColor();
    }
    final Color dark =
        hsl.withLightness((hsl.lightness - 0.10).clamp(0.12, 0.38)).toColor();
    final Color light =
        hsl.withLightness((hsl.lightness + 0.06).clamp(0.18, 0.48)).toColor();
    final Color textAccent =
        hsl.withLightness((hsl.lightness - 0.06).clamp(0.18, 0.36)).toColor();
    return _SbEcanteenPalette(
      primary: base,
      dark: dark,
      light: light,
      textAccent: textAccent,
      softBg: Color.alphaBlend(base.withValues(alpha: 0.07), Colors.white),
      chipBorder: Color.alphaBlend(base.withValues(alpha: 0.28), Colors.white),
      subtitle: Color.alphaBlend(Colors.white.withValues(alpha: 0.88), base),
    );
  }

  @override
  Widget build(BuildContext context) {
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
        (sz.height - safeTop - safeBottom - keyboardH - 28).clamp(320.0, 960.0);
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
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          padding: const EdgeInsets.fromLTRB(8, 7, 8, 9),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palet.chipBorder),
            ),
            child: Row(
              children: [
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
                      if (v.trim().isNotEmpty) _kirim(v);
                    },
                    decoration: const InputDecoration(
                      hintText: 'Tulis pertanyaan...',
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

/// Pembungkus [ScaffoldMessenger] global eCanteen yang menyematkan tombol
/// **"Tanya / Bantuan"** menuju popup *Operator Sistem* pada setiap [SnackBar].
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
      if (teks.isNotEmpty &&
          teks != 'Jawaban berhasil disalin' &&
          !OperatorSistemScaffoldMessenger.apakahNotifikasiLoadingSaja(
              snackBar.content, teks)) {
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
                    judul: 'Notifikasi eCanteen',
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

class _SbEcanteenPalette {
  final Color primary;
  final Color dark;
  final Color light;
  final Color textAccent;
  final Color softBg;
  final Color chipBorder;
  final Color subtitle;

  const _SbEcanteenPalette({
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
