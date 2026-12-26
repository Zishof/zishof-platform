import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api_client.dart';
import '../sesi.dart';
import '../services/simple_xlsx.dart';
import '../widgets/app_components.dart';
import '../services/master_offline.dart';
import '../widgets/pemilih_akun.dart';
import '../widgets/proses_simpan_master.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/aksi_baris_menu.dart';
import '../services/simpan_berkas_helper.dart';

/// Layar siklus akuntansi: **Saldo Awal**, **Jurnal Penyesuaian Berkala**, dan **Tutup Buku**.
///
/// Ketiganya adalah proses yang sebelumnya tidak ada sama sekali, padahal menentukan benar
/// tidaknya Neraca, Buku Besar, dan Neraca Saldo:
/// * tanpa **saldo awal**, laporan selalu berangkat dari nol sehingga kas/persediaan/utang/modal
///   yang sudah ada sebelum sistem dipakai tidak pernah muncul;
/// * tanpa **penyesuaian berkala**, amortisasi/akrual/penyisihan hanya bisa diketik manual tiap
///   bulan dan mudah terlewat;
/// * tanpa **tutup buku**, akun Laba Ditahan tak pernah terisi dan laba antar tahun bercampur.
///
/// Perhitungan seluruhnya di server (aksi `saldo_awal_*`, `penyesuaian_*`, `tutup_buku_*`);
/// layar ini hanya menyajikan draf lebih dulu, lalu memposting setelah disetujui.
class SiklusAkuntansiScreen extends StatefulWidget {
  const SiklusAkuntansiScreen({super.key, this.tabAwal = 0});

  /// 0 Saldo Awal, 1 Jurnal Penyesuaian, 2 Tutup Buku.
  final int tabAwal;

  @override
  State<SiklusAkuntansiScreen> createState() => _SiklusAkuntansiScreenState();
}

class _SiklusAkuntansiScreenState extends State<SiklusAkuntansiScreen>
    with SingleTickerProviderStateMixin, JejakGalat {
  static final DateFormat _fmt = DateFormat('yyyy-MM-dd');
  static final DateFormat _fmtBulan = DateFormat('yyyy-MM');
  static final NumberFormat _uang = NumberFormat.decimalPattern('id');

  late final TabController _tab;
  bool _sibuk = false;
  String? _galat;

  // --- saldo awal
  List<Map<String, dynamic>> _saldoAwal = [];
  Map<String, dynamic>? _drafSaldoAwal;
  DateTime? _tglSaldoAwal;
  int _filterDevisiSaldo = 0;

  // --- penyesuaian
  List<Map<String, dynamic>> _template = [];
  Map<String, dynamic>? _drafPenyesuaian;
  DateTime _periode = DateTime.now();
  int _filterDevisiPenyesuaian = 0;

  // --- tutup buku
  DateTime _tbMulai = DateTime(DateTime.now().year, 1, 1);
  DateTime _tbSampai = DateTime(DateTime.now().year, 12, 31);
  Map<String, dynamic>? _drafTutupBuku;
  int _filterDevisiTutup = 0;

  List<Map<String, dynamic>> _akun = [];
  List<Map<String, dynamic>> _devisi = [];

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this, initialIndex: widget.tabAwal);
    _tab.addListener(() {
      if (!_tab.indexIsChanging) setStateIfMounted(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _muatSemua());
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _muatSemua() async {
    setStateIfMounted(() {
      _sibuk = true;
      _galat = null;
    });
    try {
      // BACA LOKAL DULU: baris yang masih mengantre kirim tetap terlihat dan daftar
      // tetap terbuka saat perangkat offline; emisi server menyusul memperbarui.
      await MasterOffline.daftarCacheDulu(
          'saldo_awal_daftar', const {}, _cacheSaldoAwal, onData: (sa) {
        if (!mounted) return;
        final hakBaru = sa['hak'];
        setStateIfMounted(() {
          // Hanya emisi SERVER yang membawa hak; snapshot cache tidak, dan
          // menimpanya dgn peta kosong akan memadamkan tombol tanpa alasan.
          if (hakBaru is Map) {
            _hakSaldoAwal = hakBaru.map((k, v) => MapEntry('$k', v == true));
          }
          _saldoAwal =
              ((sa['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        });
      });
      await MasterOffline.daftarCacheDulu(
          'penyesuaian_template_daftar', const {}, _cacheTemplate,
          onData: (tp) {
        if (!mounted) return;
        final hakBaru = tp['hak'];
        setStateIfMounted(() {
          if (hakBaru is Map) {
            _hakPenyesuaian = hakBaru.map((k, v) => MapEntry('$k', v == true));
          }
          _template =
              ((tp['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        });
      });
      final ak = await MasterOffline.daftarDenganCache(
          'akun_list', {'limit': 5000}, 'master:akun');
      await MasterOffline.daftarCacheDulu(
          'kode_akun_devisi', const {}, 'master:kode_akun_devisi',
          fieldData: 'data', onData: (dv) {
        if (!mounted) return;
        setStateIfMounted(() {
          _devisi = ((dv['data'] as List?) ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      });
      if (!mounted) return;
      setStateIfMounted(() {
        _akun = ((ak['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      });
    } catch (e) {
      if (mounted) setStateIfMounted(() => _galat = terapkanGalat(e));
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  static const String _cacheSaldoAwal = 'master:saldo_awal_akun';
  static const String _cacheTemplate = 'master:penyesuaian_template';

  /// Mutasi data MASTER: ditulis LOKAL dulu (antrean outbox + snapshot daftar), baru
  /// dikirim. Berbeda dari [_aksi] yang dipakai proses hitung/posting milik server.
  Future<bool> _simpanMaster(
    String aksi,
    Map<String, dynamic> body, {
    required String kunci,
    required String cacheKey,
    Map<String, dynamic>? rowLokal,
    bool hapusLokal = false,
  }) async {
    setStateIfMounted(() {
      _sibuk = true;
      _galat = null;
    });
    try {
      final hasil = await prosesSimpanMaster(
        context,
        aksi: aksi,
        body: body,
        kunci: kunci,
        cacheKey: cacheKey,
        rowLokal: rowLokal ?? body,
        hapusLokal: hapusLokal,
      );
      if (hasil['offline'] != true) {
        _pesan('${hasil['message'] ?? 'Perubahan tersimpan.'}');
      }
      await _muatSemua();
      return true;
    } catch (e) {
      if (mounted) setStateIfMounted(() => _galat = e.toString());
      return false;
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  Future<Map<String, dynamic>?> _aksi(
      String nama, Map<String, dynamic> body) async {
    setStateIfMounted(() {
      _sibuk = true;
      _galat = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi(nama, body);
      return Map<String, dynamic>.from(hasil);
    } catch (e) {
      if (mounted) setStateIfMounted(() => _galat = terapkanGalat(e));
      return null;
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  void _pesan(String teks) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(teks)));
  }

  Future<bool> _konfirmasi(String judul, String isi) async {
    final ya = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(judul),
        content: Text(isi),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Lanjut')),
        ],
      ),
    );
    return ya == true;
  }

  // ==================================================================== saldo awal

  Future<void> _formSaldoAwal([Map<String, dynamic>? baris]) async {
    int? akunId;
    int devisiId = (baris?['devisiId'] as num?)?.toInt() ??
        (_filterDevisiSaldo > 0 ? _filterDevisiSaldo : 0);
    final kodeAwal = '${baris?['kodeAkun'] ?? ''}';
    for (final a in _akun) {
      if ('${a['kode'] ?? ''}' == kodeAwal) akunId = (a['id'] as num?)?.toInt();
    }
    final debet = TextEditingController(
        text: ((baris?['debet'] as num?)?.toDouble() ?? 0).toStringAsFixed(0));
    final kredit = TextEditingController(
        text: ((baris?['kredit'] as num?)?.toDouble() ?? 0).toStringAsFixed(0));
    final ket = TextEditingController(text: '${baris?['keterangan'] ?? ''}');
    DateTime tanggal = DateTime.now();

    final simpan = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title: Text(baris == null ? 'Tambah Saldo Awal' : 'Ubah Saldo Awal'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                PemilihAkunField(
                  label: 'Akun',
                  daftar: _akun,
                  nilai: akunId,
                  onChanged: (v) => setDialog(() => akunId = v),
                ),
                if (_devisi.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    value: _devisi.any(
                            (d) => (d['id'] as num?)?.toInt() == devisiId)
                        ? devisiId
                        : 0,
                    decoration: const InputDecoration(
                        labelText: 'Divisi (opsional — 1 COA bersama)'),
                    items: [
                      const DropdownMenuItem(
                          value: 0, child: Text('Umum / Konsolidasi')),
                      ..._devisi.map((d) {
                        final id = (d['id'] as num?)?.toInt() ?? 0;
                        final kd = '${d['kode'] ?? ''}'.trim();
                        final nm = '${d['nama'] ?? ''}'.trim();
                        return DropdownMenuItem(
                            value: id,
                            child: Text(kd.isEmpty ? nm : '$kd - $nm'));
                      }),
                    ],
                    onChanged: (v) => setDialog(() => devisiId = v ?? 0),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                    controller: debet,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Debet')),
                const SizedBox(height: 12),
                TextField(
                    controller: kredit,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Kredit')),
                const SizedBox(height: 12),
                TextField(
                    controller: ket,
                    decoration: const InputDecoration(labelText: 'Keterangan')),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final t = await showDatePicker(
                          context: c,
                          initialDate: tanggal,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (t != null) setDialog(() => tanggal = t);
                    },
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('Tanggal pembukaan ${_fmt.format(tanggal)}'),
                  ),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Simpan')),
          ],
        ),
      ),
    );
    if (simpan != true || !mounted) return;
    String kode = '';
    for (final a in _akun) {
      if ((a['id'] as num?)?.toInt() == akunId) kode = '${a['kode'] ?? ''}';
    }
    if (kode.isEmpty) {
      _pesan('Akun belum dipilih.');
      return;
    }
    final payload = <String, dynamic>{
      if (baris != null) 'id': baris['id'],
      'kodeAkun': kode,
      if (devisiId > 0) 'devisiId': devisiId,
      'debet': double.tryParse(debet.text.trim()) ?? 0,
      'kredit': double.tryParse(kredit.text.trim()) ?? 0,
      'keterangan': ket.text.trim(),
      'tanggal': _fmt.format(tanggal),
    };
    // ONLINE-ONLY: baris saldo awal adalah MASUKAN posting neraca awal. Mengantre
    // sebagian baris lalu memposting menghasilkan neraca yang tidak seimbang.
    final hasil = await _aksi('saldo_awal_simpan', payload);
    if (hasil != null) _pesan('${hasil['message'] ?? 'Tersimpan.'}');
    await _muatSemua();
  }

  Future<void> _hapusSaldoAwal(Map<String, dynamic> baris) async {
    final sudah = baris['sudahDiposting'] == true;
    if (!await _konfirmasi(
        'Hapus baris saldo awal?',
        sudah
            ? 'Baris ${baris['kodeAkun']} (${baris['namaAkun'] ?? ''}) sudah diposting. Menghapus baris ini akan otomatis memperbarui kembali jurnal pembukaan.'
            : 'Baris ${baris['kodeAkun']} akan dihapus dari daftar saldo awal.')) {
      return;
    }
    final hasil = await _aksi('saldo_awal_hapus', {'id': baris['id']});
    if (hasil != null) _pesan('${hasil['message'] ?? ''}');
    await _muatSemua();
  }

  Future<void> _unggahSaldoAwal() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
        withData: true);
    if (picked == null || picked.files.isEmpty) return;
    final f = picked.files.single;
    final raw =
        f.bytes ?? (f.path == null ? null : await File(f.path!).readAsBytes());
    if (raw == null) {
      _pesan('Berkas Excel tidak dapat dibaca.');
      return;
    }
    final rows = readSimpleXlsx(Uint8List.fromList(raw));
    final header = rows.isEmpty
        ? const <String>[]
        : rows.first.map((e) => e.trim().toLowerCase()).toList();
    final adaKolomDivisi =
        header.length > 5 && header.any((h) => h.contains('divisi'));
    final baris = <Map<String, dynamic>>[];
    for (final r in rows.skip(1)) {
      final b = r.map((e) => e.trim()).toList();
      if (b.every((e) => e.isEmpty)) continue;
      if (adaKolomDivisi) {
        baris.add({
          'kodeAkun': b.isNotEmpty ? b[0] : '',
          'kodeDevisi': b.length > 2 ? b[2] : '',
          'debet': b.length > 3 ? b[3] : '0',
          'kredit': b.length > 4 ? b[4] : '0',
          'keterangan': b.length > 5 ? b[5] : '',
        });
      } else {
        baris.add({
          'kodeAkun': b.isNotEmpty ? b[0] : '',
          'debet': b.length > 2 ? b[2] : '0',
          'kredit': b.length > 3 ? b[3] : '0',
          'keterangan': b.length > 4 ? b[4] : '',
        });
      }
    }
    if (baris.isEmpty) {
      _pesan('Tidak ada baris berisi di berkas itu.');
      return;
    }
    if (!await _konfirmasi(
        'Unggah ${baris.length} baris saldo awal?',
        'Baris yang belum ada akan dibuat, yang sudah ada diperbarui. '
            'Mendukung kolom Divisi (Kode Akun, Nama Akun, Divisi, Debet, Kredit, Keterangan).')) {
      return;
    }
    final hasil = await _aksi('saldo_awal_impor', {
      'baris': baris,
      'tanggal': _fmt.format(DateTime.now()),
      if (_filterDevisiSaldo > 0) 'devisiId': _filterDevisiSaldo,
    });
    if (hasil != null) {
      final masalah =
          ((hasil['masalah'] as List?) ?? []).map((e) => '$e').toList();
      _pesan('${hasil['message'] ?? ''}'
          '${masalah.isEmpty ? '' : ' Contoh masalah: ${masalah.first}'}');
    }
    await _muatSemua();
  }

  Future<void> _unduhContohSaldoAwal() async {
    final petaSaldo = <String, Map<String, dynamic>>{};
    for (final s in _saldoAwal) {
      final k = '${s['kodeAkun'] ?? ''}'.trim();
      if (k.isNotEmpty) petaSaldo[k] = s;
    }
    final akunUrut = List<Map<String, dynamic>>.from(_akun)
      ..sort((a, b) => '${a['kode'] ?? ''}'.compareTo('${b['kode'] ?? ''}'));
    final barisUnduh = <List<String>>[];
    final kodeSudah = <String>{};
    for (final a in akunUrut) {
      final kode = '${a['kode'] ?? ''}'.trim();
      if (kode.isEmpty) continue;
      kodeSudah.add(kode);
      final sa = petaSaldo[kode];
      barisUnduh.add([
        kode,
        '${a['nama'] ?? sa?['namaAkun'] ?? ''}',
        '${sa?['kodeDevisi'] ?? ''}',
        ((sa?['debet'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        ((sa?['kredit'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        '${sa?['keterangan'] ?? ''}',
      ]);
    }
    for (final s in _saldoAwal) {
      final kode = '${s['kodeAkun'] ?? ''}'.trim();
      if (kode.isEmpty || kodeSudah.contains(kode)) continue;
      barisUnduh.add([
        kode,
        '${s['namaAkun'] ?? ''}',
        '${s['kodeDevisi'] ?? ''}',
        ((s['debet'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        ((s['kredit'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        '${s['keterangan'] ?? ''}',
      ]);
    }
    final bytes = buildSimpleXlsx(
      sheetName: 'Saldo Awal',
      headers: const [
        'Kode Akun',
        'Nama Akun',
        'Divisi',
        'Debet',
        'Kredit',
        'Keterangan'
      ],
      rows: barisUnduh,
    );
    final path = await SimpanBerkasHelper.simpanBytes(
        dialogTitle: 'Simpan Saldo Awal',
        fileName:
            'Saldo_Awal_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx',
        allowedExtensions: const ['xlsx'],
        bytes: bytes);
    if (path != null) await File(path).writeAsBytes(bytes);
  }

  Future<void> _drafSaldo() async {
    final hasil = await _aksi('saldo_awal_draft', {
      if (_filterDevisiSaldo > 0) 'devisiId': _filterDevisiSaldo,
    });
    if (hasil != null) setStateIfMounted(() => _drafSaldoAwal = hasil);
  }

  /// Hak per menu dari peladen (grid CRUD TbmroleAction) -- dipakai MEMADAMKAN
  /// tombol; gerbang sebenarnya tetap pemeriksaan di peladen. Kunci yang tidak
  /// dikirim dianggap BOLEH, sama seperti bawaan peladen.
  Map<String, bool> _hakSaldoAwal = const {};
  Map<String, bool> _hakPenyesuaian = const {};
  Map<String, bool> _hakTutupBuku = const {};

  bool _bolehSaldoAwal(String aksi) =>
      Sesi.instance.bolehKelola || _hakSaldoAwal[aksi] != false;

  bool _bolehPenyesuaian(String aksi) =>
      Sesi.instance.bolehKelola || _hakPenyesuaian[aksi] != false;

  bool _bolehTutupBuku(String aksi) =>
      Sesi.instance.bolehKelola || _hakTutupBuku[aksi] != false;

  Future<void> _postingSaldo() async {
    var d = _drafSaldoAwal;
    if (d == null) {
      await _drafSaldo();
      d = _drafSaldoAwal;
      if (d == null) return;
    }
    if (d['siap'] != true) {
      _pesan('${d['alasan'] ?? 'Belum siap diposting.'}');
      return;
    }
    if (!await _konfirmasi(
        'Posting jurnal pembukaan?',
        'Seluruh saldo awal yang belum diposting akan dijurnal sekali. Selisih debet-kredit '
            'ditempatkan pada akun Modal/Ekuitas Awal. Setelah diposting, koreksi hanya lewat '
            'jurnal penyesuaian.')) {
      return;
    }
    final hasil = await _aksi('saldo_awal_posting', {
      if (_filterDevisiSaldo > 0) 'devisiId': _filterDevisiSaldo,
    });
    if (hasil != null) _pesan('${hasil['message'] ?? ''}');
    setStateIfMounted(() => _drafSaldoAwal = null);
    await _muatSemua();
  }

  // ==================================================================== penyesuaian

  Future<void> _formTemplate([Map<String, dynamic>? t]) async {
    final nama = TextEditingController(text: '${t?['nama'] ?? ''}');
    final nilai = TextEditingController(
        text: ((t?['nilai'] as num?)?.toDouble() ?? 0).toStringAsFixed(0));
    final ket = TextEditingController(text: '${t?['keterangan'] ?? ''}');
    int? debetId;
    int? kreditId;
    for (final a in _akun) {
      final kode = '${a['kode'] ?? ''}';
      if (kode == '${t?['akunDebetKode'] ?? ''}') {
        debetId = (a['id'] as num?)?.toInt();
      }
      if (kode == '${t?['akunKreditKode'] ?? ''}') {
        kreditId = (a['id'] as num?)?.toInt();
      }
    }
    String frekuensi = '${t?['frekuensi'] ?? 'BULANAN'}';
    bool aktif = t == null ? true : t['aktif'] != false;
    int devisiId = (t?['devisiId'] as num?)?.toInt() ??
        (_filterDevisiPenyesuaian > 0 ? _filterDevisiPenyesuaian : 0);

    final simpan = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title:
              Text(t == null ? 'Tambah Template Penyesuaian' : 'Ubah Template'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                    controller: nama,
                    decoration: const InputDecoration(
                        labelText: 'Nama *',
                        hintText: 'mis. Amortisasi Sewa Dibayar Dimuka')),
                const SizedBox(height: 12),
                PemilihAkunField(
                    label: 'Akun Debet',
                    daftar: _akun,
                    nilai: debetId,
                    onChanged: (v) => setDialog(() => debetId = v)),
                const SizedBox(height: 12),
                PemilihAkunField(
                    label: 'Akun Kredit',
                    daftar: _akun,
                    nilai: kreditId,
                    onChanged: (v) => setDialog(() => kreditId = v)),
                if (_devisi.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    value: _devisi.any(
                            (d) => (d['id'] as num?)?.toInt() == devisiId)
                        ? devisiId
                        : 0,
                    decoration: const InputDecoration(
                        labelText: 'Divisi (opsional — 1 COA bersama)'),
                    items: [
                      const DropdownMenuItem(
                          value: 0, child: Text('Umum / Konsolidasi')),
                      ..._devisi.map((d) {
                        final id = (d['id'] as num?)?.toInt() ?? 0;
                        final kd = '${d['kode'] ?? ''}'.trim();
                        final nm = '${d['nama'] ?? ''}'.trim();
                        return DropdownMenuItem(
                            value: id,
                            child: Text(kd.isEmpty ? nm : '$kd - $nm'));
                      }),
                    ],
                    onChanged: (v) => setDialog(() => devisiId = v ?? 0),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                    controller: nilai,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Nilai per periode')),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: frekuensi,
                  decoration: const InputDecoration(labelText: 'Frekuensi'),
                  items: const [
                    DropdownMenuItem(value: 'BULANAN', child: Text('Bulanan')),
                    DropdownMenuItem(
                        value: 'TAHUNAN',
                        child: Text('Tahunan (diposting di Desember)')),
                  ],
                  onChanged: (v) => setDialog(() => frekuensi = v ?? 'BULANAN'),
                ),
                const SizedBox(height: 12),
                TextField(
                    controller: ket,
                    decoration: const InputDecoration(labelText: 'Keterangan')),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Aktif'),
                  value: aktif,
                  onChanged: (v) => setDialog(() => aktif = v),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Simpan')),
          ],
        ),
      ),
    );
    if (simpan != true || !mounted) return;
    String kodeDebet = '';
    String kodeKredit = '';
    for (final a in _akun) {
      if ((a['id'] as num?)?.toInt() == debetId) {
        kodeDebet = '${a['kode'] ?? ''}';
      }
      if ((a['id'] as num?)?.toInt() == kreditId) {
        kodeKredit = '${a['kode'] ?? ''}';
      }
    }
    String kdDev = '';
    String nmDev = '';
    for (final d in _devisi) {
      if ((d['id'] as num?)?.toInt() == devisiId) {
        kdDev = '${d['kode'] ?? ''}';
        nmDev = '${d['nama'] ?? ''}';
      }
    }
    final payload = <String, dynamic>{
      if (t != null) 'id': t['id'],
      'nama': nama.text.trim(),
      'akunDebetKode': kodeDebet,
      'akunKreditKode': kodeKredit,
      'nilai': double.tryParse(nilai.text.trim()) ?? 0,
      'frekuensi': frekuensi,
      'aktif': aktif,
      'keterangan': ket.text.trim(),
      if (devisiId > 0) 'devisiId': devisiId,
      'kodeDevisi': kdDev,
      'namaDevisi': nmDev,
    };
    await _simpanMaster(
      'penyesuaian_template_simpan',
      payload,
      kunci: t == null
          ? 'penyesuaian_template:baru:${DateTime.now().microsecondsSinceEpoch}'
          : 'penyesuaian_template:${t['id']}',
      cacheKey: _cacheTemplate,
    );
  }

  Future<void> _hapusTemplate(Map<String, dynamic> t) async {
    if (!await _konfirmasi('Hapus template?',
        'Template "${t['nama']}" dihapus. Jurnal yang terlanjur terbentuk tetap tersimpan.')) {
      return;
    }
    await _simpanMaster(
      'penyesuaian_template_hapus',
      {'id': t['id']},
      kunci: 'penyesuaian_template:${t['id']}',
      cacheKey: _cacheTemplate,
      rowLokal: {'id': t['id']},
      hapusLokal: true,
    );
  }

  Future<void> _drafPenyesuaianJalan() async {
    final hasil = await _aksi('penyesuaian_draft', {
      'periode': _fmtBulan.format(_periode),
      if (_filterDevisiPenyesuaian > 0) 'devisiId': _filterDevisiPenyesuaian,
    });
    if (hasil != null) setStateIfMounted(() => _drafPenyesuaian = hasil);
  }

  Future<void> _postingPenyesuaian(List<dynamic> ids) async {
    if (!await _konfirmasi(
        'Posting jurnal penyesuaian?',
        'Template yang siap akan dijurnal untuk periode ${_fmtBulan.format(_periode)}. '
            'Satu template hanya bisa diposting sekali per periode.')) {
      return;
    }
    final hasil = await _aksi('penyesuaian_posting', {
      'periode': _fmtBulan.format(_periode),
      if (_filterDevisiPenyesuaian > 0) 'devisiId': _filterDevisiPenyesuaian,
      if (ids.isNotEmpty) 'posting_ids': ids,
    });
    if (hasil != null) _pesan('${hasil['message'] ?? ''}');
    await _drafPenyesuaianJalan();
  }

  // ==================================================================== tutup buku

  Future<void> _drafTutup() async {
    final hasil = await _aksi('tutup_buku_draft', {
      'mulai': _fmt.format(_tbMulai),
      'sampai': _fmt.format(_tbSampai),
      if (_filterDevisiTutup > 0) 'devisiId': _filterDevisiTutup,
    });
    if (hasil != null) {
      final hakBaru = hasil['hak'];
      setStateIfMounted(() {
        // Pratinjau draft-lah yang membawa hak Tutup Buku -- di layar itu pula
        // tombol Posting berada, jadi tombolnya padam sebelum sempat ditekan.
        if (hakBaru is Map) {
          _hakTutupBuku = hakBaru.map((k, v) => MapEntry('$k', v == true));
        }
        _drafTutupBuku = hasil;
      });
    }
  }

  Future<void> _postingTutup() async {
    final d = _drafTutupBuku;
    if (d == null) {
      await _drafTutup();
      return;
    }
    if (d['siap'] != true) {
      _pesan('${d['alasan'] ?? 'Belum siap.'}');
      return;
    }
    if (!await _konfirmasi(
        'Tutup buku periode ini?',
        'Seluruh akun pendapatan & beban pada periode ini dinolkan dan laba/rugi bersihnya '
            'dipindahkan ke Laba Ditahan. Periode yang sudah ditutup tidak bisa ditutup lagi.')) {
      return;
    }
    final hasil = await _aksi('tutup_buku_posting', {
      'mulai': _fmt.format(_tbMulai),
      'sampai': _fmt.format(_tbSampai),
      if (_filterDevisiTutup > 0) 'devisiId': _filterDevisiTutup,
    });
    if (hasil != null) _pesan('${hasil['message'] ?? ''}');
    await _drafTutup();
  }

  // ==================================================================== tampilan

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      TabBar(
          controller: _tab,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: const [
            Tab(text: 'Saldo Awal'),
            Tab(text: 'Jurnal Penyesuaian'),
            Tab(text: 'Tutup Buku'),
          ]),
      if (_galat != null)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_galat!, style: const TextStyle(color: Colors.red)),
            AppDetailGalatOpsional(detail: detailUntuk(_galat)),
          ]),
        ),
      Expanded(
        child: TabBarView(controller: _tab, children: [
          _tabSaldoAwal(),
          _tabPenyesuaian(),
          _tabTutupBuku(),
        ]),
      ),
    ]);
  }

  Widget _bar(List<Widget> anak) => Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          ...anak,
          if (_sibuk)
            const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      );

  Widget _pemilihFilterDivisi({
    required int nilai,
    required ValueChanged<int> onChanged,
  }) {
    if (_devisi.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      width: 220,
      child: DropdownButtonFormField<int>(
        value:
            _devisi.any((d) => (d['id'] as num?)?.toInt() == nilai) ? nilai : 0,
        isDense: true,
        decoration: const InputDecoration(
          labelText: 'Divisi',
          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
        items: [
          const DropdownMenuItem(
              value: 0,
              child: Text('Semua Divisi (Konsolidasi)',
                  overflow: TextOverflow.ellipsis)),
          ..._devisi.map((d) {
            final id = (d['id'] as num?)?.toInt() ?? 0;
            final kd = '${d['kode'] ?? ''}'.trim();
            final nm = '${d['nama'] ?? ''}'.trim();
            return DropdownMenuItem(
                value: id,
                child: Text(kd.isEmpty ? nm : '$kd - $nm',
                    overflow: TextOverflow.ellipsis));
          }),
        ],
        onChanged: _sibuk ? null : (v) => onChanged(v ?? 0),
      ),
    );
  }

  List<Map<String, dynamic>> get _saldoAwalTerfilter {
    final tgl = _tglSaldoAwal;
    return _saldoAwal.where((s) {
      if (_filterDevisiSaldo > 0 &&
          (s['devisiId'] as num?)?.toInt() != _filterDevisiSaldo) {
        return false;
      }
      if (tgl == null) return true;
      final target = _fmt.format(tgl);
      final raw = '${s['tanggal'] ?? ''}'.trim();
      return raw.isEmpty || raw.startsWith(target);
    }).toList();
  }

  Widget _tabSaldoAwal() {
    final d = _drafSaldoAwal;
    final daftarSaldo = _saldoAwalTerfilter;
    return Column(children: [
      _bar([
        FilledButton.icon(
            onPressed: _sibuk ? null : () => _formSaldoAwal(),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Tambah Akun')),
        _pemilihFilterDivisi(
          nilai: _filterDevisiSaldo,
          onChanged: (v) => setStateIfMounted(() {
            _filterDevisiSaldo = v;
            _drafSaldoAwal = null;
          }),
        ),
        OutlinedButton.icon(
            onPressed: _sibuk
                ? null
                : () async {
                    final pilih = await showDatePicker(
                      context: context,
                      initialDate: _tglSaldoAwal ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (pilih != null) {
                      setStateIfMounted(() => _tglSaldoAwal = pilih);
                    }
                  },
            icon: const Icon(Icons.event_outlined, size: 18),
            label: Text(_tglSaldoAwal == null
                ? 'Semua Tanggal'
                : 'Tanggal ${_fmt.format(_tglSaldoAwal!)}')),
        if (_tglSaldoAwal != null)
          IconButton(
            tooltip: 'Reset filter tanggal',
            icon: const Icon(Icons.clear, size: 18),
            onPressed: _sibuk
                ? null
                : () => setStateIfMounted(() => _tglSaldoAwal = null),
          ),
        OutlinedButton.icon(
            onPressed: _sibuk ? null : _unduhContohSaldoAwal,
            icon: const Icon(Icons.download, size: 18),
            label: const Text('Download Excel')),
        OutlinedButton.icon(
            onPressed: _sibuk ? null : _unggahSaldoAwal,
            icon: const Icon(Icons.upload_file, size: 18),
            label: const Text('Upload Excel')),
        OutlinedButton.icon(
            onPressed: _sibuk ? null : _drafSaldo,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Lihat Draf Jurnal')),
        FilledButton.icon(
            onPressed: _sibuk || !_bolehSaldoAwal('create')
                ? null
                : _postingSaldo,
            icon: const Icon(Icons.post_add, size: 18),
            label: const Text('Posting Jurnal Pembukaan')),
      ]),
      if (d != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
                '${d['message'] ?? ''}'
                '${d['selisihKeModal'] == null ? '' : '  •  Selisih ke ${d['akunModal']}: '
                    '${_uang.format((d['selisihKeModal'] as num).toDouble())}'}',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
      Expanded(
        child: AppDataTable(
          minWidth: 860,
          emptyText:
              'Belum ada saldo awal. Tambahkan per akun atau unggah dari Excel.',
          columns: const [
            AppTableColumn('Kode', flex: 2),
            AppTableColumn('Nama Akun', flex: 4),
            AppTableColumn('Divisi', flex: 2),
            AppTableColumn('Debet', flex: 2, align: TextAlign.right),
            AppTableColumn('Kredit', flex: 2, align: TextAlign.right),
            AppTableColumn('Status', flex: 2),
            AppTableColumn('Aksi', flex: 2),
          ],
          rows: daftarSaldo.map((s) {
            final sudah = s['sudahDiposting'] == true;
            final kdDev = '${s['kodeDevisi'] ?? ''}'.trim();
            return AppTableRowData(cells: [
              AppTableCell.text('${s['kodeAkun'] ?? ''}', flex: 2),
              AppTableCell.text('${s['namaAkun'] ?? ''}', flex: 4),
              AppTableCell.text(kdDev.isEmpty ? 'Umum' : kdDev, flex: 2),
              AppTableCell.text(
                  _uang.format((s['debet'] as num?)?.toDouble() ?? 0),
                  flex: 2,
                  align: TextAlign.right),
              AppTableCell.text(
                  _uang.format((s['kredit'] as num?)?.toDouble() ?? 0),
                  flex: 2,
                  align: TextAlign.right),
              AppTableCell.text(sudah ? 'Sudah diposting' : 'Belum diposting',
                  flex: 2),
              AppTableCell(
                flex: 2,
                align: TextAlign.center,
                child: (!_bolehSaldoAwal('update') && !_bolehSaldoAwal('delete'))
                    ? const SizedBox.shrink()
                    : AksiBarisMenu(
                        aksi: [
                          if (_bolehSaldoAwal('update'))
                            AksiBaris(
                              ikon: Icons.edit,
                              label: 'Ubah saldo awal',
                              onTap: _sibuk ? null : () => _formSaldoAwal(s),
                            ),
                          if (_bolehSaldoAwal('delete'))
                            AksiBaris(
                              ikon: Icons.delete_outline,
                              label: 'Hapus saldo awal',
                              merusak: true,
                              onTap: _sibuk ? null : () => _hapusSaldoAwal(s),
                            ),
                        ],
                      ),
              ),
            ]);
          }).toList(),
        ),
      ),
    ]);
  }

  Widget _tabPenyesuaian() {
    final d = _drafPenyesuaian;
    final rincian = ((d?['rincian'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return Column(children: [
      _bar([
        FilledButton.icon(
            onPressed: _sibuk ? null : () => _formTemplate(),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Tambah Template')),
        _pemilihFilterDivisi(
          nilai: _filterDevisiPenyesuaian,
          onChanged: (v) {
            setStateIfMounted(() {
              _filterDevisiPenyesuaian = v;
              _drafPenyesuaian = null;
            });
          },
        ),
        OutlinedButton.icon(
          onPressed: _sibuk
              ? null
              : () async {
                  final t = await showDatePicker(
                      context: context,
                      initialDate: _periode,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (t != null) {
                    setStateIfMounted(() => _periode = t);
                    await _drafPenyesuaianJalan();
                  }
                },
          icon: const Icon(Icons.event, size: 18),
          label: Text('Periode ${_fmtBulan.format(_periode)}'),
        ),
        OutlinedButton.icon(
            onPressed: _sibuk ? null : _drafPenyesuaianJalan,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Lihat Draf')),
        FilledButton.icon(
            onPressed: _sibuk || !_bolehPenyesuaian('create')
                ? null
                : () => _postingPenyesuaian(const []),
            icon: const Icon(Icons.post_add, size: 18),
            label: const Text('Posting Semua yang Siap')),
      ]),
      if (d != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
              alignment: Alignment.centerLeft,
              child: Text('${d['message'] ?? ''}',
                  style: Theme.of(context).textTheme.bodySmall)),
        ),
      Expanded(
        child: rincian.isEmpty
            ? AppDataTable(
                minWidth: 900,
                emptyText:
                    'Belum ada template. Tambahkan sekali, lalu tiap periode cukup diposting.',
                columns: const [
                  AppTableColumn('Nama', flex: 4),
                  AppTableColumn('Divisi', flex: 2),
                  AppTableColumn('Debet', flex: 3),
                  AppTableColumn('Kredit', flex: 3),
                  AppTableColumn('Nilai', flex: 2, align: TextAlign.right),
                  AppTableColumn('Frekuensi', flex: 2),
                  AppTableColumn('Aksi', flex: 2),
                ],
                rows: _template
                    .where((t) =>
                        _filterDevisiPenyesuaian <= 0 ||
                        (t['devisiId'] as num?)?.toInt() ==
                            _filterDevisiPenyesuaian)
                    .map((t) {
                  final kdDev = '${t['kodeDevisi'] ?? ''}'.trim();
                  return AppTableRowData(cells: [
                    AppTableCell.text('${t['nama'] ?? ''}', flex: 4),
                    AppTableCell.text(kdDev.isEmpty ? 'Umum' : kdDev, flex: 2),
                    AppTableCell.text('${t['akunDebet'] ?? ''}', flex: 3),
                          AppTableCell.text('${t['akunKredit'] ?? ''}',
                              flex: 3),
                          AppTableCell.text(
                              _uang.format(
                                  (t['nilai'] as num?)?.toDouble() ?? 0),
                              flex: 2,
                              align: TextAlign.right),
                          AppTableCell.text(
                              '${t['frekuensi'] ?? ''}${t['aktif'] == false ? ' (nonaktif)' : ''}',
                              flex: 2),
                          AppTableCell(
                              child: AksiBarisMenu(aksi: [
                            AksiBaris(
                                ikon: Icons.edit,
                                label: 'Ubah',
                                onTap: _sibuk ? null : () => _formTemplate(t)),
                            AksiBaris(
                                ikon: Icons.delete_outline,
                                label: 'Hapus',
                                onTap: _sibuk ? null : () => _hapusTemplate(t),
                                merusak: true)
                          ])),
                        ]);
                })
                    .toList(),
              )
            : AppDataTable(
                minWidth: 900,
                emptyText: 'Tidak ada template.',
                columns: const [
                  AppTableColumn('Nama', flex: 4),
                  AppTableColumn('Divisi', flex: 2),
                  AppTableColumn('Debet', flex: 3),
                  AppTableColumn('Kredit', flex: 3),
                  AppTableColumn('Nilai', flex: 2, align: TextAlign.right),
                  AppTableColumn('Status', flex: 4),
                  AppTableColumn('Aksi', flex: 2),
                ],
                rows: rincian.map((r) {
                  final bisa = r['siap'] == true;
                  final kdDev = '${r['kodeDevisi'] ?? ''}'.trim();
                  return AppTableRowData(cells: [
                    AppTableCell.text('${r['nama'] ?? ''}', flex: 4),
                    AppTableCell.text(kdDev.isEmpty ? 'Umum' : kdDev, flex: 2),
                    AppTableCell.text('${r['debet'] ?? ''}', flex: 3),
                    AppTableCell.text('${r['kredit'] ?? ''}', flex: 3),
                    AppTableCell.text(
                        _uang.format((r['nilai'] as num?)?.toDouble() ?? 0),
                        flex: 2,
                        align: TextAlign.right),
                    AppTableCell.text(
                        bisa ? 'Siap diposting' : '${r['alasan'] ?? ''}',
                        flex: 4),
                    AppTableCell(
                      flex: 2,
                      child: bisa
                          ? TextButton(
                              onPressed: _sibuk
                                  ? null
                                  : () => _postingPenyesuaian([r['id']]),
                              child: const Text('Posting'))
                          : const SizedBox.shrink(),
                    ),
                  ]);
                }).toList(),
              ),
      ),
    ]);
  }

  Widget _tabTutupBuku() {
    final d = _drafTutupBuku;
    final rincian = ((d?['rincian'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return Column(children: [
      _bar([
        _pemilihFilterDivisi(
          nilai: _filterDevisiTutup,
          onChanged: (v) {
            setStateIfMounted(() {
              _filterDevisiTutup = v;
              _drafTutupBuku = null;
            });
          },
        ),
        OutlinedButton.icon(
          onPressed: _sibuk
              ? null
              : () async {
                  final t = await showDatePicker(
                      context: context,
                      initialDate: _tbMulai,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (t != null) setStateIfMounted(() => _tbMulai = t);
                },
          icon: const Icon(Icons.event, size: 18),
          label: Text('Mulai ${_fmt.format(_tbMulai)}'),
        ),
        OutlinedButton.icon(
          onPressed: _sibuk
              ? null
              : () async {
                  final t = await showDatePicker(
                      context: context,
                      initialDate: _tbSampai,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (t != null) setStateIfMounted(() => _tbSampai = t);
                },
          icon: const Icon(Icons.event_available, size: 18),
          label: Text('Sampai ${_fmt.format(_tbSampai)}'),
        ),
        OutlinedButton.icon(
            onPressed: _sibuk ? null : _drafTutup,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Lihat Draf')),
        FilledButton.icon(
            onPressed: _sibuk || !_bolehTutupBuku('create')
                ? null
                : _postingTutup,
            icon: const Icon(Icons.lock_outline, size: 18),
            label: const Text('Tutup Buku')),
      ]),
      if (d != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
                '${d['message'] ?? ''}'
                '${d['labaBersih'] == null ? '' : '  •  Laba bersih: '
                    '${_uang.format((d['labaBersih'] as num).toDouble())} → ${d['akunLabaDitahan']}'}',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
      Expanded(
        child: AppDataTable(
          minWidth: 760,
          emptyText:
              'Tekan "Lihat Draf" untuk melihat akun apa saja yang akan ditutup.',
          columns: const [
            AppTableColumn('Kode', flex: 2),
            AppTableColumn('Nama Akun', flex: 5),
            AppTableColumn('Sisi Penutup', flex: 4),
            AppTableColumn('Nilai', flex: 2, align: TextAlign.right),
          ],
          rows: rincian
              .map((r) => AppTableRowData(cells: [
                    AppTableCell.text('${r['kodeAkun'] ?? ''}', flex: 2),
                    AppTableCell.text('${r['namaAkun'] ?? ''}', flex: 5),
                    AppTableCell.text('${r['sisi'] ?? ''}', flex: 4),
                    AppTableCell.text(
                        _uang.format((r['nilai'] as num?)?.toDouble() ?? 0),
                        flex: 2,
                        align: TextAlign.right),
                  ]))
              .toList(),
        ),
      ),
    ]);
  }
}
