import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_db/core_db.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api_client.dart';
import '../screens/bantuan_screen.dart';
import '../services/server_config.dart';
import '../services/status_jaringan.dart';
import '../sesi.dart';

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
        insetPadding: const EdgeInsets.all(16),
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
      final sesiKas = await CoreDb.instance.sesiKasAktif();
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
      final pending = await CoreDb.instance.ringkasanStatusTransaksiPending();
      if (pending.isNotEmpty) {
        final entri =
            pending.entries.map((e) => '${e.key}=${e.value}').join(', ');
        baris.add('- Antrean Transaksi Lokal (Outbox SQLite): $entri');
      }
    } catch (_) {}
    try {
      final jmlProduk =
          await CoreDb.instance.jumlahProdukCache(tokoId: idToko);
      baris.add('- Jumlah Produk di Cache Lokal POS: $jmlProduk produk');
      final kataKunci = _ekstrakKataKunciProduk(pesan);
      if (kataKunci.isNotEmpty) {
        final cocok = await CoreDb.instance.produkCache(
          keyword: kataKunci,
          tokoId: idToko,
          limit: 8,
        );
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
        _pesan.add(const _SbPesan(
          dariBot: true,
          teks: 'Pertanyaan notifikasi sudah dimuat ke *Operator Sistem*. '
              'Pastikan alamat server sudah tersambung pada Pengaturan Server '
              'untuk menerima jawaban berbasis Data Riil Database.',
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
    final pesan = teks.trim();
    if ((pesan.isEmpty && _gambarBase64.isEmpty) || _mengirim) return;
    final uri = _uriAsisten();
    if (uri == null) return;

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
      if (balasan == null || balasan.isEmpty) {
        balasan = 'Maaf, saya belum bisa menjawab pertanyaan itu. '
            'Silakan buka menu Bantuan untuk panduan lengkap.';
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
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _pesan.add(const _SbPesan(
          dariBot: true,
          teks: 'Maaf, jaringan sedang sibuk atau server belum bisa dihubungi. '
              'Silakan coba kirim ulang beberapa saat lagi.',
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
    double fontSize = 13,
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
          height: 1.42,
          color: warna,
          fontFamily: 'Roboto',
        ),
        children: spans,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedDialogMode) {
      return Material(
        elevation: 16,
        borderRadius: BorderRadius.circular(16),
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400, maxHeight: 540),
          child: SizedBox(width: 360, child: _panelObrolan()),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_buka)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              elevation: 14,
              borderRadius: BorderRadius.circular(16),
              color: Colors.white,
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380, maxHeight: 520),
                child: SizedBox(width: 340, child: _panelObrolan()),
              ),
            ),
          ),
        _tombolFab(),
      ],
    );
  }

  Widget _tombolFab() {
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
              decoration: const BoxDecoration(
                color: Color(0xFF3F6212),
                shape: BoxShape.circle,
                boxShadow: [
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
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x26000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Text(
                    'Siap Bantu!',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1F2937),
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF3F6212), Color(0xFF4D7C0F)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Row(
            children: [
              const Icon(Icons.support_agent_rounded,
                  color: Colors.white, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Operator Sistem',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      'Siap Bantu • online',
                      style: TextStyle(color: Color(0xFFD9F99D), fontSize: 11),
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
                icon: const Icon(Icons.close, color: Colors.white, size: 20),
              ),
            ],
          ),
        ),
        Flexible(
          child: Container(
            color: const Color(0xFFF8FAFC),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: ListView.builder(
              controller: _gulir,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: _pesan.length + (_mengirim ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == _pesan.length) {
                  return const _SbTypingIndicator(
                    teks: 'Operator Sistem sedang menyusun jawaban...',
                  );
                }
                final p = _pesan[i];
                return Align(
                  alignment:
                      p.dariBot ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: p.dariAdmin
                          ? const Color(0xFFECFDF5)
                          : (p.dariBot
                              ? Colors.white
                              : const Color(0xFF3F6212)),
                      borderRadius: BorderRadius.circular(12),
                      border: p.dariBot
                          ? Border.all(
                              color: p.dariAdmin
                                  ? const Color(0xFF6EE7B7)
                                  : const Color(0xFFE2E8F0),
                            )
                          : null,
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
        if ((_followUps.isNotEmpty || _saran.isNotEmpty) && !_mengirim)
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Color(0xFFF1F5F9),
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _followUps.isNotEmpty
                      ? 'Pertanyaan Lanjutan Terkait:'
                      : 'Pertanyaan Terpopuler:',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 154),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final s in (_followUps.isNotEmpty
                            ? _followUps.take(6)
                            : _saran))
                          InkWell(
                            onTap: () => _kirim(s),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '→ $s',
                                style: const TextStyle(
                                  fontSize: 11.8,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1E3A8A),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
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
            color: const Color(0xFFEFF6FF),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.image_outlined,
                    size: 15, color: Color(0xFF1D4ED8)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _namaGambar,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1E3A8A),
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
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Lampirkan Screenshot / Gambar',
                onPressed: _mengirim ? null : _pilihScreenshot,
                icon: const Icon(Icons.add_photo_alternate_outlined,
                    color: Color(0xFF3F6212), size: 21),
              ),
              Expanded(
                child: TextField(
                  controller: _kontrol,
                  enabled: !_mengirim,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty || _gambarBase64.isNotEmpty) {
                      _kirim(v);
                    }
                  },
                  decoration: const InputDecoration(
                    hintText: 'Tulis pertanyaan / kirim gambar...',
                    isDense: true,
                    border: InputBorder.none,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Kirim',
                onPressed: _mengirim ? null : () => _kirim(_kontrol.text),
                icon: const Icon(Icons.send_rounded,
                    color: Color(0xFF3F6212), size: 21),
              ),
            ],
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
                  backgroundColor: const Color(0xFF1D4ED8),
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF60A5FA)),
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

/// Indikator ketik beranimasi "Operator Sistem sedang menyusun jawaban...":
/// avatar bulat berdenyut + tiga titik memantul + teks gradasi berkilau.
class _SbTypingIndicator extends StatefulWidget {
  final String teks;
  const _SbTypingIndicator({this.teks = 'Operator Sistem sedang menyusun jawaban...'});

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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: const Color(0xFF3F6212),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF3F6212).withValues(alpha: 0.35),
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
                          decoration: const BoxDecoration(
                            color: Color(0xFF3F6212),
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
