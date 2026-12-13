import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_db/core_db.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../app_variant.dart';
import '../sesi.dart';
import 'package:intl/intl.dart';

import '../api_client.dart';
import '../widgets/proses_simpan_master.dart';
import '../models.dart';
import '../parse_util.dart';
import '../services/master_offline.dart';
import '../services/pencarian_produk_lokal.dart';
import '../services/simple_xlsx.dart';
import '../theme/app_colors.dart';
import '../widgets/app_components.dart';
import '../widgets/app_shell.dart';
import '../widgets/pencarian_produk_banbox.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../services/simpan_berkas_helper.dart';

final _bulkRp =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
final _bulkTanggal = DateFormat('dd/MM/yyyy');

/// Total HPP satu baris faktur. Diskon dan PPN pada Bulk Entry disimpan sebagai
/// nominal per baris (bukan persentase), sehingga urutannya mengikuti total
/// yang diposting: qty x harga beli - diskon + PPN.
double hitungTotalHppBaris({
  required double qty,
  required double hargaBeli,
  required double diskon,
  required double ppn,
}) =>
    (qty * hargaBeli) - diskon + ppn;

class KulakanBulkEntryScreen extends StatefulWidget {
  /// Payload draf lokal dari `outbox_master` ketika pengguna membuka kembali
  /// faktur kulakan lokal yang belum tersinkron / ditolak validasi server.
  final Map<String, dynamic>? initialOutboxPayload;

  /// Nama supplier dari baris riwayat lokal (pelengkap `supplier_id`).
  final String? initialSupplierNama;

  /// Pesan penolakan server terakhir (ditampilkan di banner agar titik yang
  /// perlu diperbaiki langsung terlihat).
  final String? initialPesanError;

  const KulakanBulkEntryScreen({
    super.key,
    this.initialOutboxPayload,
    this.initialSupplierNama,
    this.initialPesanError,
  });

  @override
  State<KulakanBulkEntryScreen> createState() => _KulakanBulkEntryScreenState();
}

@visibleForTesting
List<String> normalisasiKolomBulkUntukTest(
  List<String> values, {
  bool dariXlsx = false,
}) =>
    _BulkRow._normalisasiKolom(values, dariXlsx: dariXlsx);

/// Resolusi murni pengisian Kode/Barcode & Nama saat menandai baris sebagai
/// produk baru di Bulk Entry Faktur (baik dari kolom Kode/Barcode maupun dari
/// kolom Nama Produk). Memastikan barcode manual yang sudah diketik/scan
/// pengguna TIDAK PERNAH ditimpa oleh kode otomatis `PRD-xxxxxx`.
@visibleForTesting
({String kode, String nama}) resolusiProdukBaruBulkUntukTest({
  required String kodeSaatIni,
  required String namaSaatIni,
  required String kataKunci,
  required bool dariKolomKode,
  String? namaMasterSebelumnya,
  String? kodeOtomatisOverride,
}) {
  final teks = kataKunci.trim();
  var kode = kodeSaatIni.trim();
  var nama = namaSaatIni.trim();
  final kodeAuto = kodeOtomatisOverride ??
      'PRD-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
  if (dariKolomKode) {
    if (teks.isNotEmpty) {
      kode = teks;
    } else if (kode.isEmpty) {
      kode = kodeAuto;
    }
    if (namaMasterSebelumnya != null &&
        nama.toLowerCase() == namaMasterSebelumnya.trim().toLowerCase()) {
      nama = '';
    }
  } else {
    final angkaBarcode = RegExp(r'^[0-9]{6,}$').hasMatch(teks);
    if (angkaBarcode && nama.isEmpty && kode.isEmpty) {
      kode = teks;
    } else {
      if (teks.isNotEmpty) {
        nama = teks;
      }
      if (kode.isEmpty || kode.toLowerCase() == teks.toLowerCase()) {
        kode = kodeAuto;
      }
    }
  }
  return (kode: kode, nama: nama);
}

class _BulkRow {
  final kode = TextEditingController();
  final nama = TextEditingController();
  final qty = TextEditingController(text: '1');
  final hargaBeli = TextEditingController();

  /// Asal nilai Harga Beli yang terisi otomatis (ditampilkan sbg tooltip/hint
  /// supaya kasir tahu angkanya datang dari mana). Null = diisi manual.
  String? sumberHarga;
  final diskon = TextEditingController(text: '0');
  final ppn = TextEditingController(text: '0');
  final batch = TextEditingController();
  final expired = TextEditingController();
  final hargaJual = TextEditingController();
  int? produkId;
  String? namaMaster;
  String? pesan;
  bool mencari = false;
  bool produkBaru = true;
  bool verifikasiGagal = false;
  int? kategoriId;
  String kategoriNama = '';

  /// Baseline harga master saat produk existing diverifikasi; dipakai agar nilai
  /// hasil scan tidak terkirim kembali sebagai perubahan yang tidak diminta.
  double? hargaJualAsli;
  String? kodeTerverifikasi;
  String? konflikBarcodeMaster;
  Timer? timerCekKode;

  VoidCallback? _listenerPerubahan;

  List<TextEditingController> get _semuaController => [
        kode,
        nama,
        qty,
        hargaBeli,
        diskon,
        ppn,
        batch,
        expired,
        hargaJual,
      ];

  void pasangListenerPerubahan(VoidCallback callback) {
    final lama = _listenerPerubahan;
    if (lama != null) {
      for (final c in _semuaController) {
        c.removeListener(lama);
      }
    }
    _listenerPerubahan = callback;
    for (final c in _semuaController) {
      c.addListener(callback);
    }
  }

  _BulkRow();

  _BulkRow.fromValues(List<String> values, {bool dariXlsx = false}) {
    final cols = _normalisasiKolom(values, dariXlsx: dariXlsx);
    kode.text = cols[0];
    nama.text = cols[1];
    qty.text = cols[2];
    hargaBeli.text = cols[3];
    diskon.text = cols[4].isEmpty ? '0' : cols[4];
    ppn.text = cols[5].isEmpty ? '0' : cols[5];
    batch.text = cols[6];
    expired.text = cols[7];
    hargaJual.text = cols[8];
    kategoriNama = cols[9];
  }

  factory _BulkRow.fromJson(Map<String, dynamic> m) {
    final r = _BulkRow();
    r.kode.text = '${m['kode'] ?? ''}';
    r.nama.text = '${m['nama'] ?? ''}';
    r.qty.text = '${m['qty'] ?? '1'}';
    r.hargaBeli.text = '${m['hargaBeli'] ?? ''}';
    r.sumberHarga = m['sumberHarga'] as String?;
    r.diskon.text = '${m['diskon'] ?? '0'}';
    r.ppn.text = '${m['ppn'] ?? '0'}';
    r.batch.text = '${m['batch'] ?? ''}';
    r.expired.text = '${m['expired'] ?? ''}';
    r.hargaJual.text = '${m['hargaJual'] ?? ''}';
    r.produkId = (m['produkId'] as num?)?.toInt();
    r.namaMaster = m['namaMaster'] as String?;
    r.pesan = m['pesan'] as String?;
    r.produkBaru = m['produkBaru'] != false;
    r.verifikasiGagal = m['verifikasiGagal'] == true;
    r.kategoriId = (m['kategoriId'] as num?)?.toInt();
    r.kategoriNama = '${m['kategoriNama'] ?? ''}';
    r.hargaJualAsli = (m['hargaJualAsli'] as num?)?.toDouble();
    return r;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kode': kode.text,
        'nama': nama.text,
        'qty': qty.text,
        'hargaBeli': hargaBeli.text,
        if (sumberHarga != null) 'sumberHarga': sumberHarga,
        'diskon': diskon.text,
        'ppn': ppn.text,
        'batch': batch.text,
        'expired': expired.text,
        'hargaJual': hargaJual.text,
        if (produkId != null) 'produkId': produkId,
        if (namaMaster != null) 'namaMaster': namaMaster,
        if (pesan != null) 'pesan': pesan,
        'produkBaru': produkBaru,
        'verifikasiGagal': verifikasiGagal,
        if (kategoriId != null) 'kategoriId': kategoriId,
        'kategoriNama': kategoriNama,
        if (hargaJualAsli != null) 'hargaJualAsli': hargaJualAsli,
      };

  static List<String> _normalisasiKolom(
    List<String> values, {
    bool dariXlsx = false,
  }) {
    final cols = List<String>.generate(
      11,
      (index) => index < values.length ? values[index].trim() : '',
      growable: false,
    );

    // Pada upload file .xlsx resmi, posisi kolom A..K dibaca berdasarkan
    // koordinat sel sehingga kolom E SELALU diskon baris (nominal per baris)
    // dan TIDAK BOLEH pernah digeser ke kolom I (harga_jual).
    // Pergeseran hanya mungkin terjadi pada paste TSV pendek (<= 5 kolom) ketika
    // cell kosong di tengah hilang DAN nilai kolom ke-5 melebihi subtotal baris
    // (mustahil sebagai diskon baris).
    if (!dariXlsx && values.length <= 5) {
      final qty = parseDesimalAtau(cols[2]);
      final hargaBeli = parseDesimalAtau(cols[3]);
      final diskon = parseDesimalAtau(cols[4]);
      final subtotal = (qty <= 0 ? 1 : qty) * hargaBeli;
      final hargaJualKosong = cols[8].isEmpty;
      final diskonMustahilDanTerlihatSepertiHargaJual =
          diskon > 0 && hargaBeli > 0 && diskon > subtotal;
      if (hargaJualKosong && diskonMustahilDanTerlihatSepertiHargaJual) {
        cols[8] = cols[4];
        cols[4] = '0';
        if (cols[5].isEmpty) cols[5] = '0';
      }
    }

    return cols;
  }

  void dispose() {
    timerCekKode?.cancel();
    final lama = _listenerPerubahan;
    if (lama != null) {
      for (final c in _semuaController) {
        c.removeListener(lama);
      }
      _listenerPerubahan = null;
    }
    kode.dispose();
    nama.dispose();
    qty.dispose();
    hargaBeli.dispose();
    diskon.dispose();
    ppn.dispose();
    batch.dispose();
    expired.dispose();
    hargaJual.dispose();
  }

  double get qtyNilai => parseDesimalAtau(qty.text);
  double get hargaBeliNilai => parseDesimalAtau(hargaBeli.text);
  double get diskonNilai => parseDesimalAtau(diskon.text);
  double get ppnNilai => parseDesimalAtau(ppn.text);
  double get hargaJualNilai => parseDesimalAtau(hargaJual.text);
  double get subtotal => qtyNilai * hargaBeliNilai;
  double get totalHpp => hitungTotalHppBaris(
        qty: qtyNilai,
        hargaBeli: hargaBeliNilai,
        diskon: diskonNilai,
        ppn: ppnNilai,
      );
  double get totalNetto => totalHpp;
  double get hppUnit => qtyNilai <= 0 ? 0 : totalHpp / qtyNilai;
  String get kodeBersih => kode.text.trim();
  String get namaBersih => nama.text.trim();
  String get namaEfektif =>
      namaMaster?.trim().isNotEmpty == true ? namaMaster!.trim() : namaBersih;
}

class _BulkValidation {
  final List<String> errors;
  final List<String> warnings;

  const _BulkValidation(this.errors, this.warnings);

  bool get canPost => errors.isEmpty;
}

class _KulakanBulkEntryScreenState extends State<KulakanBulkEntryScreen>
    with JejakGalat {
  /// Controller scroll horizontal tabel input -- dipakai Scrollbar agar
  /// gagangnya terlihat dan dapat diseret pada layar kecil.
  final _scrollTabel = ScrollController();
  final _faktur = TextEditingController();
  final _totalManual = TextEditingController();
  final _keterangan = TextEditingController();
  final _paste = TextEditingController();
  DateTime _tanggalFaktur = DateTime.now();
  String _modeUpdateHpp = 'RATA_RATA_STOK';
  Map<String, dynamic>? _supplier;
  final List<_BulkRow> _rows = [_BulkRow()];
  bool _posting = false;
  bool _mengimporExcel = false;
  bool _memuatKategori = false;
  List<Kategori> _kategori = [];
  String? _error;
  Timer? _timerSimpanDraft;
  DateTime? _waktuDraftTersimpan;
  bool _sedangMemulihkanDraft = false;

  _BulkRow _buatBarisTerpantau([_BulkRow? baris]) {
    final r = baris ?? _BulkRow();
    r.pasangListenerPerubahan(_jadwalkanSimpanDraft);
    return r;
  }

  Future<File> _berkasDraftLokal() async {
    final dir = await getApplicationSupportDirectory();
    final idToko = Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId ?? 0;
    return File(p.join(
      dir.path,
      'draft_bulk_kulakan_${AppVariant.storageNamespace}_toko_$idToko.json',
    ));
  }

  void _jadwalkanSimpanDraft() {
    if (_sedangMemulihkanDraft || _posting) return;
    _timerSimpanDraft?.cancel();
    _timerSimpanDraft = Timer(const Duration(milliseconds: 350), () {
      unawaited(_simpanDraftLokalSekarang());
    });
  }

  Future<void> _simpanDraftLokalSekarang() async {
    if (_sedangMemulihkanDraft) return;
    try {
      final adaIsiHeader = _faktur.text.trim().isNotEmpty ||
          _supplier != null ||
          _totalManual.text.trim().isNotEmpty ||
          _keterangan.text.trim().isNotEmpty;
      final barisAktif = _activeRows;
      final file = await _berkasDraftLokal();
      if (!adaIsiHeader && barisAktif.isEmpty) {
        if (await file.exists()) await file.delete();
        if (mounted) setStateIfMounted(() => _waktuDraftTersimpan = null);
        return;
      }
      final payload = <String, dynamic>{
        'versi': 1,
        'disimpanPada': DateTime.now().toIso8601String(),
        'faktur': _faktur.text,
        'tanggalFaktur': _tanggalFaktur.toIso8601String(),
        'supplier': _supplier,
        'totalManual': _totalManual.text,
        'modeUpdateHpp': _modeUpdateHpp,
        'keterangan': _keterangan.text,
        'rows': _rows.map((r) => r.toJson()).toList(),
      };
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await tmp.rename(file.path);
      if (mounted) {
        setStateIfMounted(() => _waktuDraftTersimpan = DateTime.now());
      }
    } catch (_) {
      // Penyimpanan draft otomatis bersifat best-effort dan tak pernah menghalangi input.
    }
  }

  Future<void> _hapusBerkasDraftLokal() async {
    _timerSimpanDraft?.cancel();
    try {
      final file = await _berkasDraftLokal();
      if (await file.exists()) await file.delete();
      final tmp = File('${file.path}.tmp');
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    if (mounted) setStateIfMounted(() => _waktuDraftTersimpan = null);
  }

  Future<void> _pulihkanDraftOtomatis() async {
    try {
      final file = await _berkasDraftLokal();
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return;
      final rowsJson = map['rows'];
      final dipulihkan = <_BulkRow>[];
      if (rowsJson is List) {
        for (final item in rowsJson) {
          if (item is Map) {
            dipulihkan.add(_buatBarisTerpantau(
                _BulkRow.fromJson(Map<String, dynamic>.from(item))));
          }
        }
      }
      if (dipulihkan.isEmpty) {
        dipulihkan.add(_buatBarisTerpantau());
      }
      if (!mounted) {
        for (final r in dipulihkan) {
          r.dispose();
        }
        return;
      }
      _sedangMemulihkanDraft = true;
      try {
        setStateIfMounted(() {
          _faktur.text = '${map['faktur'] ?? ''}';
          final tgl = DateTime.tryParse('${map['tanggalFaktur'] ?? ''}');
          if (tgl != null) _tanggalFaktur = tgl;
          final sup = map['supplier'];
          if (sup is Map) _supplier = Map<String, dynamic>.from(sup);
          _totalManual.text = '${map['totalManual'] ?? ''}';
          final mode = '${map['modeUpdateHpp'] ?? ''}'.trim();
          if (mode.isNotEmpty) _modeUpdateHpp = mode;
          _keterangan.text = '${map['keterangan'] ?? ''}';
          for (final lama in _rows) {
            lama.dispose();
          }
          _rows
            ..clear()
            ..addAll(dipulihkan);
          for (final r in _rows) {
            _resolveKategoriDariNama(r);
          }
          _waktuDraftTersimpan =
              DateTime.tryParse('${map['disimpanPada'] ?? ''}') ??
                  DateTime.now();
        });
      } finally {
        _sedangMemulihkanDraft = false;
      }
      final jmlAktif = _activeRows.length;
      if (mounted && (jmlAktif > 0 || _faktur.text.trim().isNotEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Draft terakhir dipulihkan otomatis ($jmlAktif baris). '
              'Klik Reset Draft jika ingin memulai faktur kosong.',
            ),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _keluarDenganSimpanDraft() async {
    _timerSimpanDraft?.cancel();
    await _simpanDraftLokalSekarang();
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  void dispose() {
    _timerSimpanDraft?.cancel();
    _faktur.removeListener(_jadwalkanSimpanDraft);
    _totalManual.removeListener(_jadwalkanSimpanDraft);
    _keterangan.removeListener(_jadwalkanSimpanDraft);
    _faktur.dispose();
    _totalManual.dispose();
    _keterangan.dispose();
    _paste.dispose();
    _scrollTabel.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _faktur.addListener(_jadwalkanSimpanDraft);
    _totalManual.addListener(_jadwalkanSimpanDraft);
    _keterangan.addListener(_jadwalkanSimpanDraft);
    for (final row in _rows) {
      row.pasangListenerPerubahan(_jadwalkanSimpanDraft);
    }
    _muatKategori();
    if (widget.initialOutboxPayload != null) {
      unawaited(_pulihkanDariPayloadOutbox(widget.initialOutboxPayload!));
    } else {
      unawaited(_pulihkanDraftOtomatis());
    }
  }

  static String _formatAngkaDraft(num? nilai) {
    if (nilai == null) return '';
    final d = nilai.toDouble();
    if ((d - d.roundToDouble()).abs() < 0.000001) {
      return d.round().toString();
    }
    return d.toString();
  }

  Future<void> _pulihkanDariPayloadOutbox(Map<String, dynamic> payload) async {
    _sedangMemulihkanDraft = true;
    try {
      final itemsRaw = (payload['items'] as List?) ?? const [];
      final ids = <int>{};
      final idsSementara = <int>{};
      for (final it in itemsRaw) {
        if (it is Map) {
          final pid = (it['produk_id'] as num?)?.toInt();
          if (pid != null && pid > 0) {
            ids.add(pid);
          } else if (pid != null && pid < 0) {
            idsSementara.add(pid);
          }
        }
      }
      final petaProduk = <int, Map<String, Object?>>{};
      if (ids.isNotEmpty) {
        try {
          final rows =
              await CoreDb.instance.produkCacheResolveByIds(ids.toList());
          for (final r in rows) {
            final id = (r['id'] as num?)?.toInt();
            if (id != null) petaProduk[id] = r;
          }
        } catch (_) {}
      }
      if (idsSementara.isNotEmpty) {
        try {
          final rowsSementara = await CoreDb.instance
              .produkCacheResolveByIds(idsSementara.toList());
          for (final r in rowsSementara) {
            final id = (r['id'] as num?)?.toInt();
            if (id != null) petaProduk[id] = r;
          }
        } catch (_) {}
        try {
          final antreanProduk = await CoreDb.instance.outboxMasterAktif(
            aksi: 'produk_simpan',
            awalanKunci: 'produk:',
          );
          for (final rowOutbox in antreanProduk) {
            final idLok = (rowOutbox['id_lokal'] as num?)?.toInt();
            if (idLok == null || !idsSementara.contains(idLok)) continue;
            if (petaProduk.containsKey(idLok)) continue;
            final rawJson = '${rowOutbox['payload_json'] ?? ''}'.trim();
            if (rawJson.isEmpty) continue;
            final decoded = jsonDecode(rawJson);
            if (decoded is Map) {
              petaProduk[idLok] = <String, Object?>{
                'id': idLok,
                'kode': decoded['kode'],
                'barcode': decoded['barcode'] ?? decoded['kode'],
                'nama': decoded['nama'],
                'harga_jual': decoded['harga_jual'],
                'kategori_id':
                    decoded['kategori_id'] ?? decoded['jenis_produk_id'],
              };
            }
          }
        } catch (_) {}
      }

      final dipulihkan = <_BulkRow>[];
      for (final it in itemsRaw) {
        if (it is! Map) continue;
        final pid = (it['produk_id'] as num?)?.toInt();
        final cache = pid != null ? petaProduk[pid] : null;
        final qty = (it['qty'] as num?)?.toDouble() ?? 1;
        final diskon = (it['diskon_baris'] as num?)?.toDouble() ?? 0;
        final hbSatuan = (it['harga_beli_satuan'] as num?)?.toDouble() ?? 0;
        final hbNormal =
            (it['harga_beli_normal_satuan'] as num?)?.toDouble() ??
                (qty > 0 && diskon > 0 ? hbSatuan + (diskon / qty) : hbSatuan);
        final hjBaru = (it['harga_jual_baru'] as num?)?.toDouble() ??
            (it['harga_jual_awal'] as num?)?.toDouble();
        final hjCache = (cache?['harga_jual'] as num?)?.toDouble();
        final kodeSnap =
            '${it['barcode_produk'] ?? it['kode_produk'] ?? ''}'.trim();
        final kodeCache = '${cache?['barcode'] ?? ''}'.trim().isNotEmpty
            ? '${cache?['barcode']}'.trim()
            : ('${cache?['kode'] ?? ''}'.trim().isNotEmpty
                ? '${cache?['kode']}'.trim()
                : kodeSnap);
        final namaSnap = '${it['nama_produk'] ?? ''}'.trim();
        final namaCache = '${cache?['nama'] ?? ''}'.trim().isNotEmpty
            ? '${cache?['nama']}'.trim()
            : namaSnap;

        final r = _buatBarisTerpantau();
        r.produkId = (pid != null && pid > 0) ? pid : null;
        r.produkBaru = r.produkId == null;
        r.verifikasiGagal = false;
        r.kode.text = kodeCache.isNotEmpty
            ? kodeCache
            : (pid != null && pid > 0 ? '$pid' : '');
        r.kodeTerverifikasi = r.produkId != null ? r.kode.text : null;
        r.nama.text = namaCache.isNotEmpty
            ? namaCache
            : (pid != null && pid > 0 ? 'Produk #$pid' : '');
        r.namaMaster =
            (!r.produkBaru && namaCache.isNotEmpty) ? namaCache : null;
        r.qty.text = _formatAngkaDraft(qty);
        r.hargaBeli.text = _formatAngkaDraft(hbNormal);
        r.diskon.text = diskon > 0 ? _formatAngkaDraft(diskon) : '0';
        r.ppn.text = '0';
        r.batch.text = '${it['nomor_batch'] ?? ''}';
        r.expired.text = '${it['tanggal_expired'] ?? ''}';
        r.hargaJualAsli =
            (!r.produkBaru && hjCache != null && hjCache > 0) ? hjCache : null;
        if (hjBaru != null && hjBaru > 0) {
          r.hargaJual.text = _formatAngkaDraft(hjBaru);
        } else if (hjCache != null && hjCache > 0) {
          r.hargaJual.text = _formatAngkaDraft(hjCache);
        }
        r.kategoriId = (cache?['kategori_id'] as num?)?.toInt() ??
            (it['kategori_id'] as num?)?.toInt();
        r.kategoriNama = '${it['kategori_nama'] ?? ''}'.trim();
        _resolveKategoriDariNama(r);
        r.pesan = !r.produkBaru && namaCache.isNotEmpty
            ? 'Cocok: $namaCache'
            : (r.produkBaru && r.kode.text.trim().isNotEmpty
                ? 'Produk baru siap dibuat otomatis saat Posting.'
                : null);
        dipulihkan.add(r);
      }
      if (dipulihkan.isEmpty) {
        dipulihkan.add(_buatBarisTerpantau());
      }

      Map<String, dynamic>? supTerpilih;
      final supId = (payload['supplier_id'] as num?)?.toInt();
      final supNama = (widget.initialSupplierNama ?? '').trim();
      if (supId != null) {
        supTerpilih = <String, dynamic>{
          'id': supId,
          'nama': supNama.isNotEmpty ? supNama : 'Supplier #$supId',
        };
      }

      if (!mounted) {
        for (final r in dipulihkan) {
          r.dispose();
        }
        return;
      }
      setStateIfMounted(() {
        _faktur.text = '${payload['nomor_faktur'] ?? ''}';
        final tgl = DateTime.tryParse('${payload['tanggal_faktur'] ?? ''}');
        if (tgl != null) _tanggalFaktur = tgl;
        if (supTerpilih != null) _supplier = supTerpilih;
        final totManual = (payload['total_faktur_manual'] as num?)?.toDouble();
        _totalManual.text =
            (totManual != null && totManual > 0) ? _formatAngkaDraft(totManual) : '';
        final mode = '${payload['mode_update_hpp'] ?? ''}'.trim();
        if (mode.isNotEmpty) _modeUpdateHpp = mode;
        _keterangan.text = '${payload['keterangan'] ?? ''}';
        final errAwal = (widget.initialPesanError ?? '').trim();
        if (errAwal.isNotEmpty) _error = errAwal;
        for (final lama in _rows) {
          lama.dispose();
        }
        _rows
          ..clear()
          ..addAll(dipulihkan);
      });
    } finally {
      _sedangMemulihkanDraft = false;
    }
    _jadwalkanSimpanDraft();
  }

  Future<void> _muatKategori() async {
    setStateIfMounted(() => _memuatKategori = true);
    try {
      // BACA CACHE DULU: entri massal justru dipakai ketika faktur menumpuk,
      // kerap di gudang. Tanpa kategori, seluruh baris entri tidak dapat
      // diklasifikasikan dan pekerjaannya berhenti sama sekali.
      final hasil = await MasterOffline.daftarDenganCache(
        'jenis_produk_list',
        {'page': 1, 'page_size': 500, 'termasuk_nonaktif': true},
        'master:jenis_produk:massal',
      );
      var kategori = _parseKategoriResponse(hasil);
      if (kategori.isEmpty) {
        final katalog = await ApiClient.instance
            .aksi('katalog', {'page': 1, 'page_size': 1});
        kategori = _parseKategoriResponse(katalog);
      }
      if (!mounted) return;
      setStateIfMounted(() {
        _kategori = kategori;
        for (final row in _rows) {
          _resolveKategoriDariNama(row);
        }
      });
    } catch (_) {
      // Kategori bersifat pelengkap untuk produk baru; form tetap bisa dipakai.
    } finally {
      if (mounted) setStateIfMounted(() => _memuatKategori = false);
    }
  }

  List<Kategori> _parseKategoriResponse(Map<String, dynamic> hasil) {
    final sumber = hasil['data'] ??
        hasil['kategori'] ??
        hasil['categories'] ??
        hasil['jenis_produk'] ??
        hasil['jenisProduk'] ??
        hasil['items'] ??
        hasil['rows'];
    final data = sumber is List ? sumber : const [];
    final unik = <int, Kategori>{};
    for (final item in data) {
      final kategori = _parseKategoriItem(item);
      if (kategori != null) unik[kategori.id] = kategori;
    }
    final daftar = unik.values.toList()
      ..sort((a, b) => a.nama.toLowerCase().compareTo(b.nama.toLowerCase()));
    return daftar;
  }

  Kategori? _parseKategoriItem(dynamic item) {
    if (item is! Map) return null;
    final map = Map<String, dynamic>.from(item);
    final id = map['id'] ??
        map['kategoriId'] ??
        map['kategori_id'] ??
        map['jenisProdukId'] ??
        map['jenis_produk_id'];
    final idNilai = id is num ? id.toInt() : int.tryParse('$id');
    final nama =
        '${map['nama'] ?? map['jenisProdukNama'] ?? map['jenis_produk_nama'] ?? map['kategoriNama'] ?? map['kategori_nama'] ?? map['label'] ?? ''}'
            .trim();
    if (idNilai == null || nama.isEmpty) return null;
    return Kategori(id: idNilai, nama: nama);
  }

  double? get _totalFaktur => parseDesimal(_totalManual.text);
  double get _totalBaris => _rows.fold(0, (sum, row) => sum + row.totalNetto);

  /// Agregat diskon faktur (permintaan 2026-08-19): total potongan yang
  /// DITERIMA dari supplier pada draft ini, plus subtotal sebelum diskon
  /// supaya pengguna dapat mencocokkan dgn nota fisik.
  double get _subtotalKotor => _rows.fold(0, (sum, row) => sum + row.subtotal);
  double get _totalDiskon => _rows.fold(0, (sum, row) => sum + row.diskonNilai);
  int get _barisBerdiskon =>
      _activeRows.where((row) => row.diskonNilai > 0).length;
  int get _produkBaru => _activeRows.where((row) => row.produkBaru).length;
  int get _produkLama => _activeRows.where((row) => !row.produkBaru).length;
  List<_BulkRow> get _activeRows => _rows
      .where((row) => row.kodeBersih.isNotEmpty || row.namaBersih.isNotEmpty)
      .toList();

  void _setKategoriDariProduk(_BulkRow row, Map<String, dynamic> produk) {
    final id = produk['kategoriId'] ??
        produk['kategori_id'] ??
        produk['jenisProdukId'] ??
        produk['jenis_produk_id'];
    row.kategoriId = id is num ? id.toInt() : int.tryParse('$id');
    row.kategoriNama =
        '${produk['kategoriNama'] ?? produk['kategori_nama'] ?? produk['jenisProdukNama'] ?? produk['jenis_produk_nama'] ?? ''}'
            .trim();
  }

  void _resolveKategoriDariNama(_BulkRow row) {
    if (row.kategoriId != null || row.kategoriNama.trim().isEmpty) return;
    final raw = row.kategoriNama.trim().toLowerCase();
    for (final kategori in _kategori) {
      if (kategori.nama.toLowerCase() == raw || '${kategori.id}' == raw) {
        row.kategoriId = kategori.id;
        row.kategoriNama = kategori.nama;
        return;
      }
    }
  }

  String _labelKategori(_BulkRow row) {
    if (row.kategoriNama.trim().isNotEmpty) return row.kategoriNama.trim();
    if (row.kategoriId != null) {
      for (final kategori in _kategori) {
        if (kategori.id == row.kategoriId) return kategori.nama;
      }
    }
    return 'Tanpa Jenis Produk';
  }

  Future<void> _pilihSupplier() async {
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _BulkSupplierSheet(),
    );
    if (dipilih != null) {
      setStateIfMounted(() => _supplier = dipilih);
      _jadwalkanSimpanDraft();
    }
  }

  Future<void> _pilihTanggal() async {
    final hasil = await showDatePicker(
      context: context,
      initialDate: _tanggalFaktur,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (hasil != null) {
      setStateIfMounted(() => _tanggalFaktur = hasil);
      _jadwalkanSimpanDraft();
    }
  }

  Future<void> _pilihExpired(_BulkRow row) async {
    final initial = _parseTanggal(row.expired.text) ??
        DateTime.now().add(const Duration(days: 365));
    final hasil = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (hasil != null) {
      setStateIfMounted(
          () => row.expired.text = DateFormat('yyyy-MM-dd').format(hasil));
      _jadwalkanSimpanDraft();
    }
  }

  void _tambahBaris() {
    setStateIfMounted(() => _rows.add(_buatBarisTerpantau()));
    _jadwalkanSimpanDraft();
  }

  void _tandaiBarisProdukBaru(
    _BulkRow row,
    String kataKunci, {
    bool dariKolomKode = false,
  }) {
    row.timerCekKode?.cancel();
    final hasil = resolusiProdukBaruBulkUntukTest(
      kodeSaatIni: row.kode.text,
      namaSaatIni: row.nama.text,
      kataKunci: kataKunci,
      dariKolomKode: dariKolomKode,
      namaMasterSebelumnya: row.namaMaster,
    );
    setStateIfMounted(() {
      row.produkId = null;
      row.namaMaster = null;
      row.kodeTerverifikasi = null;
      row.konflikBarcodeMaster = null;
      row.produkBaru = true;
      row.verifikasiGagal = false;
      row.kode.text = hasil.kode;
      row.nama.text = hasil.nama;
      if (row.kategoriId == null && _kategori.isNotEmpty) {
        row.kategoriId = _kategori.first.id;
        row.kategoriNama = _kategori.first.nama;
      }
      final pakaiBarcodeManual =
          !hasil.kode.toUpperCase().startsWith('PRD-') && hasil.kode.isNotEmpty;
      row.pesan = pakaiBarcodeManual
          ? 'Produk baru dgn barcode "${hasil.kode}" siap dibuat otomatis saat Posting.'
          : 'Produk baru siap dibuat otomatis saat Posting. Kode PRD- dapat diganti barcode asli produk.';
    });
    _jadwalkanSimpanDraft();
    final kdFinal = hasil.kode.trim();
    if (kdFinal.isNotEmpty && !kdFinal.toUpperCase().startsWith('PRD-')) {
      unawaited(_periksaKonflikBarcodeProdukBaru(row));
    }
  }

  void _saatKodeBarisDiubahManual(_BulkRow row, String nilai) {
    row.timerCekKode?.cancel();
    final bersih = nilai.trim();
    setStateIfMounted(() {
      row.verifikasiGagal = false;
      row.konflikBarcodeMaster = null;
      if (row.produkId != null &&
          bersih.toLowerCase() !=
              (row.kodeTerverifikasi ?? '').trim().toLowerCase()) {
        row.produkId = null;
        row.namaMaster = null;
        row.kodeTerverifikasi = null;
        row.produkBaru = true;
        row.hargaJualAsli = null;
      }
      if (row.produkBaru && bersih.isNotEmpty) {
        row.pesan = bersih.toUpperCase().startsWith('PRD-')
            ? 'Produk baru (kode otomatis). Anda juga dapat mengetik/scan barcode asli produk di kolom Kode/Barcode.'
            : 'Barcode manual "$bersih" akan disimpan ke Master Produk baru saat Posting.';
      }
    });
    if (bersih.length >= 3 && !bersih.toUpperCase().startsWith('PRD-')) {
      row.timerCekKode = Timer(const Duration(milliseconds: 450), () {
        if (mounted) unawaited(_periksaKonflikBarcodeProdukBaru(row));
      });
    }
  }

  void _saatSubmitNamaManual(_BulkRow row, String teks) {
    final bersih = teks.trim();
    if (bersih.isEmpty) return;
    if (row.produkId != null &&
        row.namaMaster != null &&
        row.namaMaster!.trim().toLowerCase() == bersih.toLowerCase()) {
      return;
    }
    _tandaiBarisProdukBaru(row, bersih, dariKolomKode: false);
  }

  Future<void> _periksaKonflikBarcodeProdukBaru(_BulkRow row) async {
    final kode = row.kodeBersih;
    if (kode.isEmpty ||
        kode.toUpperCase().startsWith('PRD-') ||
        !row.produkBaru) {
      return;
    }
    Map<String, dynamic>? ditemukan;
    try {
      ditemukan =
          await ApiClient.instance.aksi('so_produk_scan', {'barcode': kode});
    } catch (_) {
      ditemukan = await cariProdukLokalPersis(kode);
    }
    if (!mounted || row.kodeBersih != kode || !row.produkBaru) return;
    final pidAda = (ditemukan?['produkId'] as num?)?.toInt();
    final namaAda = '${ditemukan?['nama'] ?? ''}'.trim();
    final kodeAda = '${ditemukan?['kode'] ?? ''}'.trim();
    if (pidAda == null || namaAda.isEmpty) {
      setStateIfMounted(() {
        row.konflikBarcodeMaster = null;
        row.verifikasiGagal = false;
        row.produkBaru = true;
        row.pesan =
            'Barcode manual "$kode" tersedia & siap disimpan ke Master Produk baru saat Posting.';
      });
      return;
    }
    final namaBaris = row.namaBersih.replaceAll(RegExp(r'\s+'), ' ');
    final namaMasterNorm = namaAda.replaceAll(RegExp(r'\s+'), ' ');
    if (namaBaris.isEmpty ||
        namaBaris.toLowerCase() == namaMasterNorm.toLowerCase()) {
      setStateIfMounted(() {
        row.produkId = pidAda;
        row.namaMaster = namaAda;
        row.kodeTerverifikasi = kode;
        row.konflikBarcodeMaster = null;
        row.verifikasiGagal = false;
        row.produkBaru = false;
        if (row.nama.text.trim().isEmpty) row.nama.text = namaAda;
        if (row.hargaBeli.text.trim().isEmpty) {
          final hargaTerakhir =
              (ditemukan?['hargaBeliTerakhir'] as num?)?.toDouble() ?? 0;
          final hargaMaster =
              (ditemukan?['hargaBeli'] as num?)?.toDouble() ?? 0;
          final dipakai = hargaTerakhir > 0 ? hargaTerakhir : hargaMaster;
          if (dipakai > 0) row.hargaBeli.text = dipakai.toStringAsFixed(0);
        }
        final hj = (ditemukan?['hargaJual'] as num?)?.toDouble();
        row.hargaJualAsli = hj;
        if (row.hargaJual.text.trim().isEmpty && hj != null && hj > 0) {
          row.hargaJual.text = hj.toStringAsFixed(0);
        }
        if (ditemukan != null) _setKategoriDariProduk(row, ditemukan);
        row.pesan = 'Cocok dgn master existing: $namaAda';
      });
      _jadwalkanSimpanDraft();
      return;
    }
    final labelKonflik =
        '$namaAda${kodeAda.isNotEmpty ? " (Kode: $kodeAda)" : ""}';
    setStateIfMounted(() {
      row.konflikBarcodeMaster = labelKonflik;
      row.pesan =
          'Perhatian: Barcode "$kode" sudah terdaftar pada "$labelKonflik" di toko ini. Klik ikon kaca pembesar untuk memakai produk tsb, atau ganti kode/barcode.';
    });
  }

  Future<void> _bukaDialogTambahProdukBaruBulk({_BulkRow? targetRow}) async {
    final kodeCtrl = TextEditingController(
      text: targetRow != null && targetRow.kodeBersih.isNotEmpty
          ? targetRow.kodeBersih
          : 'PRD-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}',
    );
    final namaCtrl = TextEditingController(
      text: targetRow != null ? targetRow.namaBersih : '',
    );
    final qtyCtrl = TextEditingController(
      text: targetRow != null && targetRow.qty.text.trim().isNotEmpty
          ? targetRow.qty.text.trim()
          : '1',
    );
    final hbCtrl = TextEditingController(
      text: targetRow != null ? targetRow.hargaBeli.text.trim() : '',
    );
    final diskonCtrl = TextEditingController(
      text: targetRow != null && targetRow.diskonNilai > 0
          ? targetRow.diskon.text.trim()
          : '',
    );
    final hjCtrl = TextEditingController(
      text: targetRow != null ? targetRow.hargaJual.text.trim() : '',
    );
    int? katId = targetRow?.kategoriId ??
        (_kategori.isNotEmpty ? _kategori.first.id : null);
    String? galat;

    final hasil = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text(
            'Tambah Produk Baru ke Draft Faktur',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (galat != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(galat!,
                          style: TextStyle(
                              color: AppColors.danger, fontSize: 12.5)),
                    ),
                  TextField(
                    controller: kodeCtrl,
                    onChanged: (_) => setLocal(() {}),
                    decoration: InputDecoration(
                      labelText: 'Kode / Barcode Produk *',
                      hintText:
                          'Scan / ketik barcode produk asli, atau biarkan PRD-',
                      helperText:
                          'Isi barcode kemasan produk agar langsung tersimpan di Master Produk.',
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: kodeCtrl.text
                              .trim()
                              .toUpperCase()
                              .startsWith('PRD-')
                          ? IconButton(
                              tooltip:
                                  'Hapus kode PRD otomatis untuk isi barcode produk',
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () {
                                kodeCtrl.clear();
                                setLocal(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: namaCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Nama Produk *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  if (_kategori.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      value: katId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Jenis / Kategori Produk',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _kategori
                          .map((k) => DropdownMenuItem<int>(
                                value: k.id,
                                child: Text(k.nama,
                                    overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (v) => setLocal(() => katId = v),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Qty Masuk *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: diskonCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Diskon Baris (Rp)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: hbCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Harga Beli Satuan *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: hjCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Harga Jual Awal *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.add_task_outlined, size: 18),
              label: const Text('Tambahkan ke Draft'),
              onPressed: () {
                final kd = kodeCtrl.text.trim();
                final nm = namaCtrl.text.trim();
                final q = parseDesimalAtau(qtyCtrl.text);
                final hb = parseDesimalAtau(hbCtrl.text);
                final d = parseDesimalAtau(diskonCtrl.text);
                final hj = parseDesimalAtau(hjCtrl.text);
                if (kd.isEmpty || nm.isEmpty) {
                  setLocal(() => galat = 'Kode dan Nama produk wajib diisi.');
                  return;
                }
                if (q <= 0 || hb <= 0 || hj <= 0) {
                  setLocal(() => galat =
                      'Qty, Harga Beli, dan Harga Jual wajib lebih dari 0.');
                  return;
                }
                if (d >= (q * hb)) {
                  setLocal(() => galat =
                      'Diskon baris harus lebih kecil dari subtotal barang.');
                  return;
                }
                Navigator.pop(ctx, {
                  'kode': kd,
                  'nama': nm,
                  'kategoriId': katId,
                  'qty': q,
                  'hargaBeli': hb,
                  'diskon': d,
                  'hargaJual': hj,
                });
              },
            ),
          ],
        ),
      ),
    );
    kodeCtrl.dispose();
    namaCtrl.dispose();
    qtyCtrl.dispose();
    hbCtrl.dispose();
    diskonCtrl.dispose();
    hjCtrl.dispose();
    if (hasil == null || !mounted) return;

    setStateIfMounted(() {
      late _BulkRow row;
      if (targetRow != null) {
        row = targetRow;
      } else if (_rows.length == 1 &&
          _rows.first.kodeBersih.isEmpty &&
          _rows.first.namaBersih.isEmpty) {
        row = _rows.first;
      } else {
        row = _buatBarisTerpantau();
        _rows.add(row);
      }
      row.kode.text = '${hasil['kode']}';
      row.nama.text = '${hasil['nama']}';
      final q = hasil['qty'] as double;
      row.qty.text =
          q == q.roundToDouble() ? q.toInt().toString() : q.toString();
      row.hargaBeli.text = (hasil['hargaBeli'] as double).toStringAsFixed(0);
      final d = hasil['diskon'] as double;
      row.diskon.text = d > 0 ? d.toStringAsFixed(0) : '0';
      row.hargaJual.text = (hasil['hargaJual'] as double).toStringAsFixed(0);
      row.kategoriId = hasil['kategoriId'] as int?;
      if (row.kategoriId != null) {
        for (final k in _kategori) {
          if (k.id == row.kategoriId) {
            row.kategoriNama = k.nama;
            break;
          }
        }
      }
      row.produkId = null;
      row.namaMaster = null;
      row.kodeTerverifikasi = null;
      row.konflikBarcodeMaster = null;
      row.produkBaru = true;
      row.verifikasiGagal = false;
      row.pesan = 'Produk baru siap dibuat otomatis saat Posting Penerimaan.';
    });
    _jadwalkanSimpanDraft();
    late final _BulkRow barisDicek = targetRow ?? _rows.last;
    if (barisDicek.kodeBersih.isNotEmpty &&
        !barisDicek.kodeBersih.toUpperCase().startsWith('PRD-')) {
      unawaited(_periksaKonflikBarcodeProdukBaru(barisDicek));
    }
  }

  void _hapusBaris(_BulkRow row) {
    if (_rows.length == 1) {
      setStateIfMounted(() {
        row.kode.clear();
        row.nama.clear();
        row.qty.text = '1';
        row.hargaBeli.clear();
        row.diskon.text = '0';
        row.ppn.text = '0';
        row.batch.clear();
        row.expired.clear();
        row.hargaJual.clear();
        row.produkId = null;
        row.namaMaster = null;
        row.produkBaru = true;
        row.verifikasiGagal = false;
        row.kategoriId = null;
        row.kategoriNama = '';
        row.pesan = null;
      });
      _jadwalkanSimpanDraft();
      return;
    }
    setStateIfMounted(() => _rows.remove(row));
    row.dispose();
    _jadwalkanSimpanDraft();
  }

  void _resetDraft({bool tampilkanInfo = true}) {
    setStateIfMounted(() {
      for (final row in _rows) {
        row.dispose();
      }
      _rows
        ..clear()
        ..add(_buatBarisTerpantau());
      _faktur.clear();
      _totalManual.clear();
      _keterangan.clear();
      _supplier = null;
      _paste.clear();
      _error = null;
    });
    unawaited(_hapusBerkasDraftLokal());
    if (tampilkanInfo && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Draft bulk entry sudah direset.')));
    }
  }

  Future<bool> _konfirmasiResetDraft() async {
    if (_activeRows.isEmpty) {
      _resetDraft();
      return true;
    }
    final lanjut = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Reset Draft?'),
            content: const Text(
                'Semua baris draft yang belum diposting akan dihapus dari layar ini.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Batal')),
              FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Reset')),
            ],
          ),
        ) ??
        false;
    if (lanjut) _resetDraft();
    return lanjut;
  }

  Future<bool?> _pilihModeUploadExcel() async {
    if (_activeRows.isEmpty) return false;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Upload Excel ke Draft'),
        content: const Text(
            'Pilih cara memasukkan data Excel ke draft yang sedang terbuka.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Batal')),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(ctx).pop(false),
            icon: const Icon(Icons.playlist_add_outlined, size: 18),
            label: const Text('Tambah ke Draft'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.refresh_outlined, size: 18),
            label: const Text('Ganti Draft'),
          ),
        ],
      ),
    );
  }

  void _pasteBaris() {
    final teks = _paste.text.trim();
    if (teks.isEmpty) return;
    final parsed = teks
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => line.split(line.contains('\t') ? '\t' : RegExp(r'[;,]')))
        .map((cols) => cols.map((col) => col.trim()).toList())
        .toList();
    if (parsed.isEmpty) return;
    setStateIfMounted(() {
      if (_rows.length == 1 &&
          _rows.first.kodeBersih.isEmpty &&
          _rows.first.namaBersih.isEmpty) {
        _rows.removeAt(0).dispose();
      }
      _rows.addAll(
          parsed.map((cols) => _buatBarisTerpantau(_BulkRow.fromValues(cols))));
      _paste.clear();
      _error = null;
    });
    _jadwalkanSimpanDraft();
  }

  Future<void> _cariProduk(
    _BulkRow row, {
    bool paksaIsiNamaMaster = false,
  }) async {
    final kode = row.kodeBersih;
    if (kode.isEmpty) return;
    setStateIfMounted(() {
      row.mencari = true;
      row.pesan = null;
      row.verifikasiGagal = false;
    });
    try {
      final hasil =
          await ApiClient.instance.aksi('so_produk_scan', {'barcode': kode});
      if (!mounted) return;
      setStateIfMounted(() {
        row.produkId = (hasil['produkId'] as num?)?.toInt();
        row.namaMaster = '${hasil['nama'] ?? ''}'.trim();
        row.kodeTerverifikasi = kode;
        row.konflikBarcodeMaster = null;
        if (paksaIsiNamaMaster || row.nama.text.trim().isEmpty) {
          row.nama.text = row.namaMaster ?? '';
        }
        if (row.hargaBeli.text.trim().isEmpty) {
          // Prioritas: harga dari PENERIMAAN/KULAKAN TERAKHIR (server:
          // hargaBeliTerakhir), baru jatuh ke harga beli master bila produk
          // belum pernah diterima. Harga master bisa lama tidak diperbarui,
          // sedangkan faktur kulakan hampir selalu memakai harga terakhir.
          final hargaTerakhir =
              (hasil['hargaBeliTerakhir'] as num?)?.toDouble() ?? 0;
          final hargaMaster = (hasil['hargaBeli'] as num?)?.toDouble() ?? 0;
          final dipakai = hargaTerakhir > 0 ? hargaTerakhir : hargaMaster;
          if (dipakai > 0) {
            row.hargaBeli.text = dipakai.toStringAsFixed(0);
            row.sumberHarga = hargaTerakhir > 0
                ? 'Harga dari penerimaan terakhir'
                : 'Harga dari master produk';
          }
        }
        if (row.hargaJual.text.trim().isEmpty) {
          final hargaJual = (hasil['hargaJual'] as num?)?.toDouble();
          if (hargaJual != null && hargaJual > 0) {
            row.hargaJual.text = hargaJual.toStringAsFixed(0);
          }
          row.hargaJualAsli = hargaJual;
        } else {
          row.hargaJualAsli = (hasil['hargaJual'] as num?)?.toDouble();
        }
        _setKategoriDariProduk(row, hasil);
        row.produkBaru = row.produkId == null;
        row.pesan = row.produkBaru
            ? 'Produk belum ada, akan dibuat saat posting.'
            : 'Cocok: ${row.namaMaster}';
      });
    } catch (e) {
      if (!mounted) return;
      final lokal = await cariProdukLokalPersis(kode);
      if (!mounted) return;
      if (lokal != null) {
        setStateIfMounted(() {
          row.produkId = (lokal['produkId'] as num?)?.toInt();
          row.namaMaster = '${lokal['nama'] ?? ''}'.trim();
          row.kodeTerverifikasi = kode;
          row.konflikBarcodeMaster = null;
          if (paksaIsiNamaMaster || row.nama.text.trim().isEmpty) {
            row.nama.text = row.namaMaster ?? '';
          }
          if (row.hargaJual.text.trim().isEmpty) {
            final hargaJual = (lokal['hargaJual'] as num?)?.toDouble() ?? 0;
            if (hargaJual > 0) {
              row.hargaJual.text = hargaJual.toStringAsFixed(0);
            }
            row.hargaJualAsli = hargaJual;
          } else {
            row.hargaJualAsli = (lokal['hargaJual'] as num?)?.toDouble();
          }
          _setKategoriDariProduk(row, lokal);
          row.produkBaru = false;
          row.verifikasiGagal = false;
          row.pesan = 'Cocok dari cache lokal: ${row.namaMaster}. '
              'Isi harga beli sesuai faktur. Tekan Sinkronkan agar master '
              'server diperbarui.';
        });
        return;
      }

      final pesanServer = e is ApiException ? e.pesan.toLowerCase() : '';
      final benarTidakDitemukan = e is ApiException &&
          !e.offline &&
          (pesanServer.contains('tidak dikenal') ||
              pesanServer.contains('tidak ditemukan'));
      final izinkanSebagaiProdukBaru =
          benarTidakDitemukan || row.namaBersih.isNotEmpty;
      setStateIfMounted(() {
        row.produkId = null;
        row.namaMaster = null;
        row.kodeTerverifikasi = null;
        row.konflikBarcodeMaster = null;
        row.produkBaru = izinkanSebagaiProdukBaru;
        row.verifikasiGagal = !izinkanSebagaiProdukBaru;
        _resolveKategoriDariNama(row);
        row.pesan = izinkanSebagaiProdukBaru
            ? 'Barcode "$kode" belum ada di toko aktif & siap dibuat sebagai produk baru saat Posting. Lengkapi nama, kategori, harga beli, dan harga jual.'
            : 'Produk belum dapat diverifikasi karena server/cache tidak '
                'tersedia. Isi Nama Produk jika ini barang baru, atau tekan '
                'Sinkronkan lalu klik Cek Produk Existing kembali.';
      });
    } finally {
      if (mounted) setStateIfMounted(() => row.mencari = false);
      _jadwalkanSimpanDraft();
    }
  }

  Future<void> _pilihProdukDariKode(_BulkRow row, String kode) async {
    final nilai = kode.trim();
    if (nilai.isEmpty) return;
    row.kode.text = nilai;
    await _cariProduk(row, paksaIsiNamaMaster: true);
  }

  Future<void> _pilihProdukDariNama(_BulkRow row, String kode) async {
    final nilai = kode.trim();
    if (nilai.isEmpty) return;
    row.kode.text = nilai;
    row.nama.clear();
    // RawAutocomplete menulis displayString (kode/barcode) ke controller
    // sesudah callback onSelected. Karena permintaan server bersifat async,
    // nilai itu dapat terlihat sebagai "nama sudah terisi" dan mencegah nama
    // master diterapkan. Jalur pilihan Banbox harus selalu memakai nama master
    // yang benar; jalur impor tetap mempertahankan nama sumber untuk audit.
    await _cariProduk(row, paksaIsiNamaMaster: true);
  }

  Future<void> _cekSemuaProduk() async {
    for (final row in _rows.where((row) => row.kodeBersih.isNotEmpty)) {
      await _cariProduk(row);
    }
  }

  DateTime? _parseTanggal(String text) {
    final value = text.trim();
    if (value.isEmpty) return null;
    for (final format in [
      DateFormat('yyyy-MM-dd'),
      DateFormat('dd/MM/yyyy'),
      DateFormat('dd-MM-yyyy'),
    ]) {
      try {
        return format.parseStrict(value);
      } catch (_) {}
    }
    return DateTime.tryParse(value);
  }

  List<String> _masalahBaris(_BulkRow row, int index) {
    final masalah = <String>[];
    if (row.kodeBersih.isEmpty && row.namaBersih.isEmpty) return masalah;
    final idx = index + 1;
    if (row.kodeBersih.isEmpty) {
      masalah.add('Baris $idx: kode/barcode wajib diisi.');
    }
    if (row.namaEfektif.isEmpty) {
      masalah.add('Baris $idx: nama produk wajib diisi.');
    }
    if (row.konflikBarcodeMaster != null) {
      masalah.add(
          'Baris $idx: barcode "${row.kodeBersih}" sudah terdaftar pada produk "${row.konflikBarcodeMaster}" di toko ini. Klik ikon kaca pembesar di sebelah kode untuk memakai produk tsb, atau gunakan barcode lain jika barang berbeda.');
    }
    if (row.verifikasiGagal) {
      masalah.add('Baris $idx: produk belum berhasil diverifikasi. Tekan '
          'Sinkronkan lalu Cek Produk Existing kembali; jangan posting agar '
          'master lama tidak dibuat menjadi produk baru.');
    }
    if (row.qtyNilai <= 0) {
      masalah.add('Baris $idx: qty harus lebih dari 0.');
    }
    if (row.hargaBeliNilai <= 0) {
      masalah.add('Baris $idx: harga beli harus lebih dari 0.');
    }
    if (row.totalNetto <= 0) {
      masalah.add('Baris $idx: total netto tidak boleh 0/negatif.');
    }
    if (row.produkBaru && row.hargaJualNilai <= 0) {
      masalah.add('Baris $idx: produk baru wajib memiliki harga jual awal.');
    } else if (row.produkBaru &&
        row.hargaJualNilai > 0 &&
        row.hppUnit > 0 &&
        row.hargaJualNilai + 0.01 < row.hppUnit) {
      masalah.add(
          'Baris $idx (${row.namaEfektif}): harga jual awal (${_bulkRp.format(row.hargaJualNilai)}) lebih rendah dari HPP unit (${_bulkRp.format(row.hppUnit)}).');
    } else if (!row.produkBaru &&
        Sesi.instance.bolehUbahHargaKulakan &&
        row.hargaJual.text.trim().isNotEmpty &&
        row.hargaJualNilai > 0 &&
        row.hargaJualAsli != null &&
        (row.hargaJualNilai - row.hargaJualAsli!).abs() > 0.000001 &&
        row.hargaJualNilai + 0.01 < row.hppUnit) {
      masalah.add(
          'Baris $idx (${row.namaEfektif}): harga jual baru (${_bulkRp.format(row.hargaJualNilai)}) lebih rendah dari HPP unit (${_bulkRp.format(row.hppUnit)}). Naikkan Harga Jual atau kosongkan/kembalikan ke harga jual master (${_bulkRp.format(row.hargaJualAsli!)}) jika tidak ingin mengubah harga jual.');
    }
    if (row.expired.text.trim().isNotEmpty &&
        _parseTanggal(row.expired.text) == null) {
      masalah.add('Baris $idx: format expired tidak dikenali.');
    }
    return masalah;
  }

  List<String> _warningBaris(_BulkRow row, int index) {
    final warnings = <String>[];
    if (row.kodeBersih.isEmpty && row.namaBersih.isEmpty) return warnings;
    final idx = index + 1;
    if (!row.produkBaru &&
        row.namaBersih.isNotEmpty &&
        row.namaMaster != null &&
        row.namaBersih.toLowerCase() != row.namaMaster!.toLowerCase()) {
      warnings.add(
          'Baris $idx: kode cocok ke "${row.namaMaster}", tetapi nama input "${row.namaBersih}".');
    }
    final duplikat = _rows.where((r) =>
        r != row &&
        r.kodeBersih.isNotEmpty &&
        r.kodeBersih.toLowerCase() == row.kodeBersih.toLowerCase());
    if (row.kodeBersih.isNotEmpty && duplikat.isNotEmpty) {
      final namaSet = <String>{
        row.namaEfektif.toLowerCase(),
        ...duplikat.map((r) => r.namaEfektif.toLowerCase()),
      }..remove('');
      final idSet = <int>{
        if (row.produkId != null) row.produkId!,
        ...duplikat.map((r) => r.produkId).whereType<int>(),
      };
      if (namaSet.length > 1 || idSet.length > 1) {
        warnings
            .add('Baris $idx: kode/barcode sama dipakai untuk item berbeda.');
      } else {
        warnings.add('Baris $idx: kode/barcode muncul lebih dari sekali.');
      }
    }
    return warnings;
  }

  _BulkValidation _validasi() {
    final errors = <String>[];
    final warnings = <String>[];
    if (_faktur.text.trim().isEmpty) {
      errors.add('Nomor faktur wajib diisi.');
    }
    if (_supplier == null) {
      errors.add('Supplier wajib dipilih untuk jejak pembelian dan hutang.');
    }
    if (_activeRows.isEmpty) {
      errors.add('Minimal satu baris barang harus diisi.');
    }

    final kodeMap = <String, List<_BulkRow>>{};
    for (var i = 0; i < _activeRows.length; i++) {
      final row = _activeRows[i];
      final idx = i + 1;
      if (row.kodeBersih.isEmpty) {
        errors.add('Baris $idx: kode/barcode wajib diisi.');
      }
      if (row.namaEfektif.isEmpty) {
        errors.add('Baris $idx: nama produk wajib diisi.');
      }
      if (row.konflikBarcodeMaster != null) {
        errors.add(
            'Baris $idx: barcode "${row.kodeBersih}" sudah terdaftar pada produk "${row.konflikBarcodeMaster}" di toko ini. Klik ikon kaca pembesar di sebelah kode untuk memakai produk tsb, atau gunakan barcode lain jika barang berbeda.');
      }
      if (row.verifikasiGagal) {
        errors.add('Baris $idx: produk belum berhasil diverifikasi. Tekan '
            'Sinkronkan lalu Cek Produk Existing kembali; jangan posting agar '
            'master lama tidak dibuat menjadi produk baru.');
      }
      if (row.qtyNilai <= 0) errors.add('Baris $idx: qty harus lebih dari 0.');
      if (row.hargaBeliNilai <= 0) {
        errors.add('Baris $idx: harga beli harus lebih dari 0.');
      }
      if (row.totalNetto <= 0) {
        errors.add('Baris $idx: total netto tidak boleh 0/negatif.');
      }
      if (row.produkBaru && row.hargaJualNilai <= 0) {
        errors.add('Baris $idx: produk baru wajib memiliki harga jual awal.');
      } else if (row.produkBaru &&
          row.hargaJualNilai > 0 &&
          row.hppUnit > 0 &&
          row.hargaJualNilai + 0.01 < row.hppUnit) {
        errors.add(
            'Baris $idx (${row.namaEfektif}): harga jual awal (${_bulkRp.format(row.hargaJualNilai)}) tidak boleh lebih rendah dari HPP unit (${_bulkRp.format(row.hppUnit)}).');
      } else if (!row.produkBaru &&
          Sesi.instance.bolehUbahHargaKulakan &&
          row.hargaJual.text.trim().isNotEmpty &&
          row.hargaJualNilai > 0 &&
          row.hargaJualAsli != null &&
          (row.hargaJualNilai - row.hargaJualAsli!).abs() > 0.000001 &&
          row.hargaJualNilai + 0.01 < row.hppUnit) {
        errors.add(
            'Baris $idx (${row.namaEfektif}): harga jual baru (${_bulkRp.format(row.hargaJualNilai)}) tidak boleh lebih rendah dari HPP unit (${_bulkRp.format(row.hppUnit)}). Naikkan Harga Jual atau kosongkan/kembalikan ke harga jual master (${_bulkRp.format(row.hargaJualAsli!)}) jika tidak ingin mengubah harga jual.');
      }
      if (row.expired.text.trim().isNotEmpty &&
          _parseTanggal(row.expired.text) == null) {
        errors.add(
            'Baris $idx: format expired tidak dikenali. Gunakan yyyy-MM-dd atau dd/MM/yyyy.');
      }
      if (!row.produkBaru &&
          row.namaBersih.isNotEmpty &&
          row.namaMaster != null &&
          row.namaBersih.toLowerCase() != row.namaMaster!.toLowerCase()) {
        warnings.add(
            'Baris $idx: kode cocok ke "${row.namaMaster}", tetapi nama input "${row.namaBersih}". Pastikan kode/barcode tidak salah.');
      }
      kodeMap.putIfAbsent(row.kodeBersih.toLowerCase(), () => []).add(row);
    }

    for (final entry in kodeMap.entries) {
      if (entry.value.length <= 1) continue;
      final names = entry.value
          .map((row) => row.namaEfektif.toLowerCase())
          .where((name) => name.isNotEmpty)
          .toSet();
      final ids =
          entry.value.map((row) => row.produkId).whereType<int>().toSet();
      if (names.length > 1 || ids.length > 1) {
        errors.add(
            'Kode/barcode "${entry.value.first.kodeBersih}" dipakai untuk item berbeda. Periksa ulang sebelum posting.');
      } else {
        warnings.add(
            'Kode/barcode "${entry.value.first.kodeBersih}" muncul lebih dari sekali. Jika barang sama, sebaiknya gabungkan qty dalam satu baris.');
      }
    }

    final total = _totalFaktur;
    if (total != null && total > 0) {
      final selisih = (_totalBaris - total).abs();
      if (selisih > 1) {
        warnings.add(
            'Total baris berbeda dari total faktur sebesar ${_bulkRp.format(selisih)}. Pastikan diskon/PPN/biaya sudah benar.');
      }
    }
    return _BulkValidation(errors, warnings);
  }

  Future<bool> _konfirmasiPosting(_BulkValidation validasi) async {
    final total = _totalFaktur;
    final adaWarning = validasi.warnings.isNotEmpty;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Row(
              children: [
                Icon(
                  adaWarning
                      ? Icons.warning_amber_outlined
                      : Icons.cloud_done_outlined,
                  color: adaWarning ? AppColors.warning : AppColors.success,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(adaWarning
                      ? 'Perhatian: Ada Warning Entry'
                      : 'Posting Penerimaan?'),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Faktur: ${_faktur.text.trim()}'),
                  Text('Supplier: ${_supplier?['nama'] ?? '-'}'),
                  Text('Item: ${_activeRows.length} baris'),
                  Text('Produk lama: $_produkLama, produk baru: $_produkBaru'),
                  Text('Total baris: ${_bulkRp.format(_totalBaris)}'),
                  if (total != null)
                    Text('Total faktur: ${_bulkRp.format(total)}'),
                  if (adaWarning) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.latarLembut(AppColors.warning),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppColors.warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Periksa sebelum posting',
                            style: TextStyle(
                              color: AppColors.warning,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Jika kode/barcode salah tetapi tetap diposting, stok dan HPP akan masuk ke produk yang terdeteksi oleh kode tersebut. Koreksi setelah posting harus lewat retur/koreksi stok.',
                            style: TextStyle(fontSize: 12.5),
                          ),
                          const SizedBox(height: 8),
                          ...validasi.warnings.take(6).map(
                                (warning) => Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    '- $warning',
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ),
                          if (validasi.warnings.length > 6)
                            Text(
                              '- ${validasi.warnings.length - 6} warning lain',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                    'Setelah posting, stok bertambah dan faktur tersimpan di server.',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(adaWarning ? 'Periksa Lagi' : 'Batal'),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: Icon(adaWarning
                    ? Icons.warning_amber_outlined
                    : Icons.cloud_done_outlined),
                label: Text(adaWarning ? 'Tetap Posting' : 'Posting'),
              ),
            ],
          ),
        ) ??
        false;
  }

  /// Baris produk BARU yang akan ditolak gerbang harga modal server.
  ///
  /// Cerminan persis syarat `KantinHelper.produkSimpan`:
  /// `hargaJual > 0 && hargaModal > hargaJual * 10`. Hanya produk baru yang
  /// melewati `produk_simpan`, jadi baris yang produknya sudah ada dilewati.
  List<_BulkRow> get _barisHargaModalTinggi => _activeRows
      .where((row) =>
          row.produkId == null &&
          row.hargaJualNilai > 0 &&
          row.hppUnit > row.hargaJualNilai * 10)
      .toList();

  /// Minta persetujuan SEBELUM apa pun diantrekan.
  ///
  /// Bentuk pra-kirim dipilih dengan sengaja, bukan tangkap-lalu-ulang seperti
  /// layar Produk. Penolakan bisnis di sini melempar dari dalam loop yang sudah
  /// menaruh baris di antrean offline dengan id sementara; mencoba ulang di
  /// tengahnya berarti menyentuh penukaran id dan urutan flush -- risiko rusak
  /// yang jauh lebih besar daripada gerbang yang dijaganya. Diperiksa lebih
  /// dulu, tidak ada satu pun baris yang sudah terlanjur diantrekan.
  ///
  /// Aturannya digandakan dari server, dan itu disadari: bila salah satu sisi
  /// berubah, yang terjadi hanyalah kembali ke perilaku hari ini (server
  /// menolak). Server tetap pemegang keputusan; ini cuma agar penggunanya
  /// diberi jalan keluar sebelum menabrak.
  Future<bool> _konfirmasiHargaModalTinggi(List<_BulkRow> baris) async {
    final daftar = baris
        .map((row) =>
            '- ${row.namaBersih}: modal ${_bulkRp.format(row.hppUnit)} '
            'vs jual ${_bulkRp.format(row.hargaJualNilai)}')
        .join('\n');
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Harga modal jauh di atas harga jual'),
            content: SingleChildScrollView(
              child: Text(
                  '${baris.length} baris punya harga modal lebih dari 10 kali '
                  'harga jualnya. Nilai sebesar ini biasanya salah ketik dan '
                  'membuat Laporan Laba Rugi keliru.\n\n$daftar\n\n'
                  'Bila memang disengaja (barang promo rugi, klaim garansi), '
                  'lanjutkan dengan persetujuan.'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Periksa lagi'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Lanjutkan dengan persetujuan'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _postingFaktur() async {
    final validasi = _validasi();
    if (!validasi.canPost) {
      setStateIfMounted(() => _error = validasi.errors.join('\n'));
      return;
    }
    if (!await _konfirmasiPosting(validasi)) return;
    final hargaModalTinggi = _barisHargaModalTinggi;
    if (hargaModalTinggi.isNotEmpty &&
        !await _konfirmasiHargaModalTinggi(hargaModalTinggi)) {
      return;
    }
    final izinHargaModalTinggi = hargaModalTinggi.isNotEmpty;
    setStateIfMounted(() {
      _posting = true;
      _error = null;
    });
    try {
      final items = <Map<String, dynamic>>[];
      for (final row in _activeRows) {
        var produkId = row.produkId;
        if (produkId == null) {
          // Produk baru boleh dibuat offline (pola supplier kulakan_screen):
          // id SEMENTARA negatif langsung dipakai item faktur di bawah, lalu
          // ditukar dengan id server saat antreannya terkirim
          // (MasterOffline.tukarIdSementara) -- faktur yang masih menunjuk
          // produk yang belum terkirim DITAHAN flush, bukan dikirim rusak.
          final idLokal = MasterOffline.idSementaraBaru();
          final kunci = 'produk:baru:${DateTime.now().microsecondsSinceEpoch}';
          final hppMasterAwal =
              (_modeUpdateHpp == 'PERTAHANKAN_HARGA_LAMA' &&
                      row.hargaBeliNilai > 0)
                  ? row.hargaBeliNilai
                  : row.hppUnit;
          final namaSupplierHeader = '${_supplier?['nama'] ?? ''}'.trim();
          final bodyProduk = <String, dynamic>{
            'kode': row.kodeBersih,
            'nama': row.namaBersih,
            'barcode': row.kodeBersih,
            'harga_beli': hppMasterAwal,
            'harga_jual': row.hargaJualNilai,
            'satuan_nama': 'Pcs',
            if (namaSupplierHeader.isNotEmpty)
              'pemasok_nama': namaSupplierHeader,
            if (izinHargaModalTinggi) 'izin_harga_modal_tinggi': true,
            'stok': 0,
            'keterangan':
                'Dibuat dari Bulk Entry Kulakan faktur ${_faktur.text.trim()}',
            'kategori_id': row.kategoriId,
            'jenis_produk_id': row.kategoriId,
            'kebijakan_retur_id': null,
            'izinkan_jual_minus_stok': false,
            'aktif': true,
            'jenis_item': 'JUAL',
            'bahan_baku': const [],
            'ekstra_pilihan': const [],
          };
          int? idAntrean;
          try {
            idAntrean = await MasterOffline.antreLokal(
              'produk_simpan',
              bodyProduk,
              kunci: kunci,
              idLokal: idLokal,
              entitas: 'produk',
            );
          } catch (galatLokal) {
            if (galatLokal is ApiException) rethrow;
            final hasilLangsung = await MasterOffline.kirimDaruratKeServer(
              'produk_simpan',
              bodyProduk,
            );
            produkId = (hasilLangsung['id'] as num?)?.toInt();
            if (produkId == null) {
              throw 'Produk baru ${row.namaBersih} gagal mendapat ID dari server.';
            }
          }
          if (idAntrean != null) {
            try {
              final hasil = await MasterOffline.kirimSatuAntrean(
                      idAntrean, 'produk_simpan',
                      kunci: kunci)
                  .timeout(const Duration(seconds: 15));
              produkId = (hasil['id'] as num?)?.toInt();
              if (produkId == null) {
                // Sukses tanpa id tidak boleh jatuh ke id sementara: barisnya
                // sudah ditandai terkirim sehingga pemetaan id tak akan pernah
                // tercatat dan faktur tertahan selamanya.
                throw 'Produk baru ${row.namaBersih} gagal mendapat ID dari server.';
              }
            } on TimeoutException {
              produkId = idLokal; // tetap antre -- flush latar melanjutkan.
            } on ApiException catch (e) {
              if (!MasterOffline.dapatDicobaUlang(e)) {
                rethrow; // penolakan bisnis: posting berhenti.
              }
              produkId = idLokal;
            }
          }
          final idTokoCache =
              Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId;
          if (produkId != null) {
            try {
              await CoreDb.instance.upsertProdukCache(
                [
                  {
                    'id': produkId,
                    if (idTokoCache != null) 'toko_id': idTokoCache,
                    'kode': row.kodeBersih,
                    'barcode': row.kodeBersih,
                    'nama': row.namaBersih,
                    'harga_jual': row.hargaJualNilai,
                    'stok': 0.0,
                    'kategori_id': row.kategoriId,
                    if (namaSupplierHeader.isNotEmpty)
                      'pemasok_nama': namaSupplierHeader,
                    'aktif': 1,
                    'jenis_item': 'JUAL',
                  }
                ],
                tokoId: idTokoCache,
              );
              MasterOffline.revisiBaris.value++;
            } catch (_) {}
          }
          if (produkId != null && produkId > 0) {
            // Simpan ID server pada baris draft agar bila baris berikutnya gagal
            // validasi, klik Posting ulang tidak mencoba membuat duplikat master
            // produk dengan barcode manual yang sama.
            row.produkId = produkId;
            row.namaMaster = row.namaBersih;
            row.kodeTerverifikasi = row.kodeBersih;
            row.konflikBarcodeMaster = null;
            row.produkBaru = false;
            row.hargaJualAsli = row.hargaJualNilai;
            unawaited(_simpanDraftLokalSekarang());
          }
        }
        final expired = _parseTanggal(row.expired.text);
        items.add({
          'produk_id': produkId,
          'kode_produk': row.kodeBersih,
          'barcode_produk': row.kodeBersih,
          'nama_produk': row.namaEfektif,
          if (row.kategoriId != null) 'kategori_id': row.kategoriId,
          if (row.kategoriNama.trim().isNotEmpty)
            'kategori_nama': row.kategoriNama.trim(),
          if (row.hargaJualNilai > 0) 'harga_jual_awal': row.hargaJualNilai,
          'qty': row.qtyNilai,
          'harga_beli_satuan': row.hppUnit,
          'harga_beli_normal_satuan': row.hargaBeliNilai,
          if (row.diskonNilai > 0) 'diskon_baris': row.diskonNilai,
          if (!row.produkBaru &&
              Sesi.instance.bolehUbahHargaKulakan &&
              row.hargaJual.text.trim().isNotEmpty &&
              row.hargaJualNilai > 0 &&
              row.hargaJualAsli != null &&
              (row.hargaJualNilai - row.hargaJualAsli!).abs() > 0.000001)
            'harga_jual_baru': row.hargaJualNilai,
          if (row.batch.text.trim().isNotEmpty)
            'nomor_batch': row.batch.text.trim(),
          if (expired != null)
            'tanggal_expired': DateFormat('yyyy-MM-dd').format(expired),
        });
      }
      // Pencarian produk di atas memakai await, jadi layar bisa saja sudah
      // ditutup sebelum sampai ke sini.
      if (!mounted) return;
      // Lokal-dulu, mengikuti jalur yang sama dengan kulakan_screen: faktur
      // ditulis ke perangkat lalu dikirim, sehingga entri massal tidak hilang
      // ketika sinyal putus di tengah pekerjaan. Aman diantre karena id balasan
      // server TIDAK dipakai di sini -- layarnya hanya menutup diri.
      final idTokoRiwayat = Sesi.instance.idTokoTerpilih;
      final kunciCacheRiwayat = idTokoRiwayat == null || idTokoRiwayat <= 0
          ? 'master:kulakan_faktur'
          : 'master:kulakan_faktur:$idTokoRiwayat';
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'kulakan_faktur_simpan',
        kunci:
            'kulakan_faktur:bulk:${idTokoRiwayat ?? Sesi.instance.tokoId ?? 0}:${_faktur.text.trim().toLowerCase()}',
        cacheKey: kunciCacheRiwayat,
        rowLokal: {
          'nomorFaktur': _faktur.text.trim(),
          'tanggalFaktur':
              DateFormat('yyyy-MM-dd HH:mm').format(_tanggalFaktur),
          'namaSupplier': '${_supplier?['nama'] ?? ''}',
          'supplierNama': '${_supplier?['nama'] ?? ''}',
          'jumlahItem': items.length,
          'totalHitung': _totalBaris,
          if (_totalFaktur != null) 'totalFakturManual': _totalFaktur,
          'totalFakturFinal': _totalFaktur ?? _totalBaris,
          'diskon': (_totalFaktur != null && _totalBaris > _totalFaktur!)
              ? (_totalBaris - _totalFaktur!)
              : 0,
          'keterangan': _keterangan.text.trim(),
        },
        body: {
          'nomor_faktur': _faktur.text.trim(),
          'tanggal_faktur': _tanggalFaktur.toIso8601String(),
          'supplier_id': _supplier!['id'],
          if (_totalFaktur != null) 'total_faktur_manual': _totalFaktur,
          'mode_update_hpp': _modeUpdateHpp,
          'keterangan': _keterangan.text.trim(),
          'items': items,
        },
      );
      await _hapusBerkasDraftLokal();
      if (!mounted) return;
      final pesan = hasil['offline'] == true
          ? 'Faktur ${_faktur.text.trim()} tersimpan di antrean perangkat (${items.length} item) dan akan dikirim otomatis saat sinkronisasi. Stok baru bertambah setelah terkirim.'
          : 'Bulk entry faktur ${_faktur.text.trim()} berhasil tersimpan (${items.length} item).';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(pesan)));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _posting = false);
    }
  }

  Future<void> _exportDraftExcel() async {
    final barisAktif = _activeRows;
    if (barisAktif.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada baris barang untuk di-export.')),
      );
      return;
    }
    try {
      final bytes = buildSimpleXlsx(
        sheetName: 'Draft Bulk Kulakan',
        headers: const [
          'kode_barcode [WAJIB]',
          'nama_produk [WAJIB utk barang baru]',
          'qty [WAJIB]',
          'harga_beli [WAJIB]',
          'diskon [OPSIONAL]',
          'ppn [OPSIONAL]',
          'batch [OPSIONAL]',
          'expired [OPSIONAL yyyy-MM-dd]',
          'harga_jual [WAJIB utk barang baru]',
          'jenis_produk [OPSIONAL utk barang baru]',
          'catatan',
        ],
        rows: barisAktif
            .map((r) => <Object?>[
                  r.kodeBersih,
                  r.namaEfektif,
                  r.qtyNilai,
                  r.hargaBeliNilai,
                  r.diskonNilai,
                  r.ppnNilai,
                  r.batch.text.trim(),
                  r.expired.text.trim(),
                  r.hargaJual.text.trim().isEmpty ? '' : r.hargaJualNilai,
                  r.kategoriNama.trim(),
                  _faktur.text.trim().isEmpty
                      ? ''
                      : 'Faktur: ${_faktur.text.trim()} | ${_supplier?['nama'] ?? ''}',
                ])
            .toList(),
      );
      final noFakturAman = _faktur.text
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_')
          .replaceAll(RegExp(r'_+'), '_');
      final prefixNama =
          noFakturAman.isEmpty ? 'Draft_Bulk_Kulakan' : 'Draft_$noFakturAman';
      final fileName =
          '${prefixNama}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx';
      final path = await SimpanBerkasHelper.simpanBytes(
        dialogTitle: 'Export Draft Bulk Kulakan ke Excel',
        fileName: fileName,
        allowedExtensions: const ['xlsx'],
        bytes: bytes,
      );
      if (path != null) {
        await File(path).writeAsBytes(bytes);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Draft (${barisAktif.length} baris) berhasil di-export ke Excel.'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal export draft ke Excel: $e')),
        );
      }
    }
  }

  Future<void> _salinDraftClipboard() async {
    final barisAktif = _activeRows;
    if (barisAktif.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada baris barang untuk disalin.')),
      );
      return;
    }
    final barisTsv = barisAktif
        .map((r) => [
              r.kodeBersih,
              r.namaEfektif,
              r.qty.text.trim(),
              r.hargaBeli.text.trim(),
              r.diskon.text.trim(),
              r.ppn.text.trim(),
              r.batch.text.trim(),
              r.expired.text.trim(),
              r.hargaJual.text.trim(),
              r.kategoriNama.trim(),
            ].join('\t'))
        .join('\n');
    await Clipboard.setData(ClipboardData(text: barisTsv));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              '${barisAktif.length} baris berhasil disalin ke Clipboard (siap Paste ke Excel / Bulk Entry).'),
        ),
      );
    }
  }

  Future<void> _downloadTemplateExcel() async {
    try {
      final bytes = buildSimpleXlsx(
        sheetName: 'Template Bulk Kulakan',
        headers: const [
          'kode_barcode [WAJIB]',
          'nama_produk [WAJIB utk barang baru]',
          'qty [WAJIB]',
          'harga_beli [WAJIB]',
          'diskon [OPSIONAL]',
          'ppn [OPSIONAL]',
          'batch [OPSIONAL]',
          'expired [OPSIONAL yyyy-MM-dd]',
          'harga_jual [WAJIB utk barang baru]',
          'jenis_produk [OPSIONAL utk barang baru]',
          'catatan',
        ],
        rows: const [
          [
            '8999999999999',
            'Contoh Produk Baru',
            12,
            7500,
            0,
            0,
            'B2401',
            '2027-12-31',
            10000,
            'AKSESORIS',
            'Contoh barang baru: nama dan harga jual wajib diisi.'
          ],
          [
            'BRG001',
            '',
            6,
            8200,
            500,
            0,
            '',
            '',
            '',
            '',
            'Contoh barang lama: cukup kode/barcode, lalu klik Cek Produk Existing.'
          ],
          [
            'PANDUAN',
            'Jangan ubah urutan kolom. Kolom bertanda WAJIB harus diisi.',
            '',
            '',
            'Isi 0 jika tidak ada diskon.',
            'Isi 0 jika tidak ada PPN.',
            'Opsional untuk non-batch.',
            'Format yyyy-MM-dd atau dd/MM/yyyy.',
            'Wajib hanya untuk produk baru.',
            'Isi nama jenis produk atau ID jenis produk, opsional.',
            'Hapus baris panduan sebelum paste/import ke aplikasi.'
          ],
        ],
      );
      final fileName =
          'Template_Bulk_Kulakan_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx';
      final path = await SimpanBerkasHelper.simpanBytes(
        dialogTitle: 'Simpan Template Bulk Kulakan',
        fileName: fileName,
        allowedExtensions: const ['xlsx'],
        bytes: bytes,
      );
      if (path != null) {
        await File(path).writeAsBytes(bytes);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Template Excel berhasil dibuat.')));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Template Excel gagal dibuat: $e')));
      }
    }
  }

  Future<void> _uploadTemplateExcel() async {
    setStateIfMounted(() {
      _mengimporExcel = true;
      _error = null;
    });
    try {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: 'Pilih Format Bulk Kulakan',
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final bytes = file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null) {
        throw 'File Excel tidak dapat dibaca. Pilih file kembali.';
      }
      final sheetRows = readSimpleXlsx(bytes);
      if (sheetRows.length <= 1) {
        throw 'Template Excel belum berisi baris barang.';
      }
      final parsed = <_BulkRow>[];
      for (final row in sheetRows.skip(1)) {
        final cols = List<String>.generate(
            11, (index) => index < row.length ? row[index].trim() : '',
            growable: false);
        final kode = cols[0].trim();
        final nama = cols[1].trim();
        if (kode.isEmpty && nama.isEmpty) continue;
        if (kode.toUpperCase() == 'PANDUAN') continue;
        parsed.add(
            _buatBarisTerpantau(_BulkRow.fromValues(cols, dariXlsx: true)));
      }
      if (parsed.isEmpty) {
        throw 'Tidak ada baris barang yang bisa diproses dari Excel.';
      }
      final gantiDraft = await _pilihModeUploadExcel();
      if (gantiDraft == null) {
        for (final row in parsed) {
          row.dispose();
        }
        return;
      }
      setStateIfMounted(() {
        if (gantiDraft) {
          for (final row in _rows) {
            row.dispose();
          }
          _rows.clear();
        } else if (_rows.length == 1 &&
            _rows.first.kodeBersih.isEmpty &&
            _rows.first.namaBersih.isEmpty) {
          _rows.removeAt(0).dispose();
        }
        _rows.addAll(parsed);
      });
      await _cekProdukUntuk(parsed);
      _jadwalkanSimpanDraft();
      if (mounted) {
        final mode = gantiDraft ? 'mengganti draft' : 'ditambahkan ke draft';
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${parsed.length} baris Excel $mode.')));
      }
    } catch (e) {
      if (mounted) setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _mengimporExcel = false);
    }
  }

  Future<void> _cekProdukUntuk(List<_BulkRow> rows) async {
    for (final row in rows.where((row) => row.kodeBersih.isNotEmpty)) {
      await _cariProduk(row);
    }
  }

  Widget _field(TextEditingController controller,
      {String? hint, TextInputType? keyboardType}) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      onChanged: (_) => setStateIfMounted(() {}),
      style: const TextStyle(fontSize: 12.5),
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        border: const OutlineInputBorder(),
      ),
    );
  }

  /// Sel harga versi baca-saja: label, bukan kolom isian yang di-disable,
  /// supaya baris tetap ringkas dan jelas tidak bisa diketik.
  Widget _selHargaTerkunci(TextEditingController controller) {
    return Tooltip(
      message: Sesi.instance.pesanTidakBolehUbahHarga,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          const Icon(Icons.lock_outline, size: 13, color: Colors.grey),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              _bulkRp.format(parseDesimalAtau(controller.text)),
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusRow(_BulkRow row) {
    final color = row.produkBaru ? AppColors.primary : AppColors.success;
    final label = row.produkBaru ? 'Baru' : 'Existing';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.latarLembut(color),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(label,
              style: TextStyle(
                  color: color, fontSize: 11, fontWeight: FontWeight.w800)),
        ),
        if (row.pesan != null) ...[
          const SizedBox(height: 4),
          Text(row.pesan!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 10.5, color: AppColors.textSecondaryOf(context))),
        ],
      ],
    );
  }

  Widget _kategoriCell(_BulkRow row) {
    if (!row.produkBaru) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.borderOf(context)),
          borderRadius: BorderRadius.circular(4),
          color: AppColors.pageBgOf(context),
        ),
        child: Text(
          _labelKategori(row),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            color: AppColors.textSecondaryOf(context),
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    return DropdownButtonFormField<int?>(
      value: row.kategoriId,
      isExpanded: true,
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        border: OutlineInputBorder(),
      ),
      hint: Text(_memuatKategori ? 'Memuat...' : 'Pilih jenis produk'),
      items: [
        const DropdownMenuItem<int?>(
          value: null,
          child: Text('Tanpa Jenis Produk'),
        ),
        ..._kategori.map((kategori) => DropdownMenuItem<int?>(
              value: kategori.id,
              child: Text(kategori.nama,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            )),
      ],
      onChanged: _memuatKategori
          ? null
          : (value) {
              setStateIfMounted(() {
                row.kategoriId = value;
                row.kategoriNama = value == null
                    ? ''
                    : _kategori
                        .firstWhere((kategori) => kategori.id == value)
                        .nama;
              });
              _jadwalkanSimpanDraft();
            },
    );
  }

  Widget _headerCell(String label,
      {required double width, TextAlign align = TextAlign.left}) {
    return SizedBox(
      width: width,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(color: AppColors.borderOf(context)),
          ),
        ),
        child: Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
      ),
    );
  }

  Widget _bulkTable() {
    // Scroll horizontal SUDAH ada sebelumnya, tetapi tanpa scrollbar terlihat dan
    // tidak dapat diseret dengan mouse, sehingga pada layar kecil kolom kanan
    // (Batch, Expired, Harga Jual, Status) tampak "terpotong". Scrollbar kini
    // selalu tampak + dapat diseret, dan area tabel juga bisa digeser dgn menekan
    // dan menarik memakai mouse (ScrollConfiguration dragDevices).
    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Scrollbar(
          controller: _scrollTabel,
          thumbVisibility: true,
          trackVisibility: true,
          scrollbarOrientation: ScrollbarOrientation.bottom,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.mouse,
                PointerDeviceKind.trackpad,
                PointerDeviceKind.stylus,
              },
            ),
            child: SingleChildScrollView(
              controller: _scrollTabel,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(bottom: 12),
              child: SizedBox(
                width: 1830,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      color: AppColors.pageBgOf(context),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(children: [
                        _headerCell('NO', width: 44, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('KODE / BARCODE', width: 170),
                        const SizedBox(width: 8),
                        _headerCell('NAMA PRODUK', width: 202),
                        const SizedBox(width: 8),
                        _headerCell('JENIS PRODUK', width: 160),
                        const SizedBox(width: 8),
                        _headerCell('QTY', width: 72, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('HARGA BELI',
                            width: 112, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('DISKON',
                            width: 92, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('PPN', width: 92, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('TOTAL HPP',
                            width: 112, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('HPP UNIT',
                            width: 97, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('BATCH', width: 112),
                        const SizedBox(width: 8),
                        _headerCell('EXPIRED', width: 112),
                        const SizedBox(width: 8),
                        _headerCell('HARGA JUAL',
                            width: 92, align: TextAlign.right),
                        const SizedBox(width: 8),
                        _headerCell('STATUS', width: 147),
                        const SizedBox(width: 52),
                      ]),
                    ),
                    ..._rows.asMap().entries.map((entry) {
                      final index = entry.key;
                      final row = entry.value;
                      final errors = _masalahBaris(row, index);
                      final warnings = _warningBaris(row, index);
                      final rowColor =
                          row.produkBaru && row.kodeBersih.isNotEmpty
                              ? (AppColors.gelap(context)
                                  ? AppColors.primary.withValues(alpha: 0.18)
                                  : const Color(0xFFEAF2FF))
                              : errors.isNotEmpty
                                  ? AppColors.latarLembut(AppColors.danger)
                                  : warnings.isNotEmpty
                                      ? AppColors.latarLembut(AppColors.warning)
                                      : AppColors.cardBgOf(context);
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: rowColor,
                          border: Border(
                              top: BorderSide(
                                  color: AppColors.borderOf(context))),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 44,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text('${index + 1}',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: errors.isNotEmpty
                                            ? AppColors.danger
                                            : warnings.isNotEmpty
                                                ? AppColors.warning
                                                : AppColors.textSecondaryOf(
                                                    context))),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 170,
                              child: Row(children: [
                                Expanded(
                                  child: PencarianProdukBanbox(
                                    controller: row.kode,
                                    label: 'Kode / Barcode',
                                    icon: Icons.qr_code,
                                    tampilkanScanner: false,
                                    textStyle: const TextStyle(fontSize: 12.5),
                                    onChanged: (val) =>
                                        _saatKodeBarisDiubahManual(row, val),
                                    onPilih: (kode) =>
                                        _pilihProdukDariKode(row, kode),
                                    onTambahProdukBaru: (kata) =>
                                        _tandaiBarisProdukBaru(row, kata,
                                            dariKolomKode: true),
                                    labelTambahProdukBaru: 'Jadikan Produk Baru',
                                    decorationBuilder: (context) =>
                                        InputDecoration(
                                      hintText: 'scan/ketik kode',
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 9),
                                      border: const OutlineInputBorder(),
                                      suffixIconConstraints:
                                          const BoxConstraints(
                                              minWidth: 24, minHeight: 24),
                                      suffixIcon: row.kode.text
                                              .trim()
                                              .toUpperCase()
                                              .startsWith('PRD-')
                                          ? InkWell(
                                              onTap: () {
                                                row.kode.clear();
                                                _saatKodeBarisDiubahManual(
                                                    row, '');
                                              },
                                              child: const Padding(
                                                padding: EdgeInsets.symmetric(
                                                    horizontal: 4),
                                                child: Tooltip(
                                                  message:
                                                      'Hapus kode PRD untuk isi barcode asli',
                                                  child: Icon(Icons.close,
                                                      size: 14),
                                                ),
                                              ),
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Cek produk',
                                  onPressed: row.mencari
                                      ? null
                                      : () => _cariProduk(row),
                                  icon: row.mencari
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2))
                                      : const Icon(Icons.search, size: 18),
                                ),
                              ]),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 202,
                              child: PencarianProdukBanbox(
                                controller: row.nama,
                                label: 'Nama Produk',
                                icon: Icons.search,
                                onPilih: (kode) =>
                                    _pilihProdukDariNama(row, kode),
                                onSubmitTeksManual: (teks) =>
                                    _saatSubmitNamaManual(row, teks),
                                onTambahProdukBaru: (kata) =>
                                    _tandaiBarisProdukBaru(row, kata,
                                        dariKolomKode: false),
                                labelTambahProdukBaru: 'Jadikan Produk Baru',
                                decorationBuilder: (context) =>
                                    const InputDecoration(
                                  hintText: 'cari / ketik nama',
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 9),
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(width: 160, child: _kategoriCell(row)),
                            const SizedBox(width: 8),
                            SizedBox(
                                width: 72,
                                child: _field(row.qty,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true))),
                            const SizedBox(width: 8),
                            SizedBox(
                                width: 112,
                                child: Sesi.instance.bolehUbahHargaKulakan
                                    ? _field(row.hargaBeli,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true))
                                    : _selHargaTerkunci(row.hargaBeli)),
                            const SizedBox(width: 8),
                            SizedBox(
                                width: 92,
                                child: _field(row.diskon,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true))),
                            const SizedBox(width: 8),
                            SizedBox(
                                width: 92,
                                child: _field(row.ppn,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true))),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 112,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 9),
                                child: Tooltip(
                                  message: 'Qty x Harga Beli - Diskon + PPN',
                                  child: Text(
                                    _bulkRp.format(row.totalHpp),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 97,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 9),
                                child: Text(_bulkRp.format(row.hppUnit),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                                width: 112,
                                child: _field(row.batch, hint: 'opsional')),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 112,
                              child: TextField(
                                controller: row.expired,
                                onChanged: (_) => setStateIfMounted(() {}),
                                style: const TextStyle(fontSize: 12.5),
                                decoration: InputDecoration(
                                  hintText: 'yyyy-MM-dd',
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 9),
                                  border: const OutlineInputBorder(),
                                  suffixIcon: IconButton(
                                    tooltip: 'Pilih tanggal',
                                    icon: const Icon(Icons.event_outlined,
                                        size: 16),
                                    onPressed: () => _pilihExpired(row),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                                width: 92,
                                child: _field(row.hargaJual,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true))),
                            const SizedBox(width: 8),
                            SizedBox(width: 147, child: _statusRow(row)),
                            SizedBox(
                              width: 52,
                              child: IconButton(
                                tooltip: 'Hapus baris',
                                icon:
                                    const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => _hapusBaris(row),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panelValidasi(_BulkValidation validasi) {
    final items = [
      ...validasi.errors.map((e) => (e, AppColors.danger, Icons.error_outline)),
      ...validasi.warnings
          .map((w) => (w, AppColors.warning, Icons.warning_amber_outlined)),
    ];
    if (items.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.latarLembut(AppColors.success),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Icon(Icons.check_circle_outline, color: AppColors.success),
          const SizedBox(width: 8),
          const Expanded(
              child: Text(
                  'Draft siap diposting. Stok baru masuk setelah tombol Posting ditekan.')),
        ]),
      );
    }
    return Column(
      children: items
          .take(8)
          .map((item) => Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.latarLembut(item.$2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(item.$3, size: 18, color: item.$2),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(item.$1,
                              style: TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.textPrimaryOf(context)))),
                    ]),
              ))
          .toList(),
    );
  }

  Widget _chipRingkas(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.borderOf(context)),
        borderRadius: BorderRadius.circular(8),
        color: AppColors.cardBgOf(context),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: TextStyle(
                fontSize: 11, color: AppColors.textSecondaryOf(context))),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimaryOf(context))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final validasi = _validasi();
    final totalFaktur = _totalFaktur;
    return AppShell(
      menuAktif: MenuEBisnis.kulakan,
      judul: 'Bulk Entry Faktur Kulakan',
      subjudul: 'Draft penerimaan barang massal berdasarkan faktur supplier',
      aksiHeader: OutlinedButton.icon(
        onPressed: _posting ? null : _keluarDenganSimpanDraft,
        icon: const Icon(Icons.arrow_back, size: 18),
        label: const Text('Kembali'),
      ),
      actionsAppBar: [
        IconButton(
          tooltip: 'Kembali',
          onPressed: _posting ? null : _keluarDenganSimpanDraft,
          icon: const Icon(Icons.arrow_back),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppFormSection(
            judul: 'Header Faktur',
            deskripsi: _waktuDraftTersimpan != null
                ? 'Draft tersimpan otomatis di perangkat (${DateFormat('HH:mm:ss').format(_waktuDraftTersimpan!)}) — aman walau aplikasi ditutup atau di-update.'
                : 'Data belum menambah stok sampai user menekan Posting Penerimaan (draft otomatis tersimpan saat diketik).',
            children: [
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _faktur,
                    decoration: AppFormStyle.fieldDecoration(context,
                        labelText: 'Nomor Faktur *'),
                    onChanged: (_) => setStateIfMounted(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: _pilihTanggal,
                    child: InputDecorator(
                      decoration: AppFormStyle.fieldDecoration(context,
                          labelText: 'Tanggal Faktur *'),
                      child: Text(_bulkTanggal.format(_tanggalFaktur)),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: InkWell(
                    onTap: _pilihSupplier,
                    child: InputDecorator(
                      decoration: AppFormStyle.fieldDecoration(context,
                          labelText: 'Supplier *',
                          prefixIcon:
                              const Icon(Icons.local_shipping_outlined)),
                      child: Row(children: [
                        Expanded(
                            child: Text(_supplier == null
                                ? '-- Pilih Supplier --'
                                : '${_supplier!['nama']}')),
                        const Icon(Icons.arrow_drop_down),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _totalManual,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: AppFormStyle.fieldDecoration(context,
                        labelText: 'Total Faktur',
                        hintText: 'Untuk rekonsiliasi total supplier'),
                    onChanged: (_) => setStateIfMounted(() {}),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _modeUpdateHpp,
                isExpanded: true,
                decoration: AppFormStyle.fieldDecoration(
                  context,
                  labelText: 'Penyesuaian HPP / Harga Beli Master Produk',
                  prefixIcon: const Icon(Icons.calculate_outlined),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'RATA_RATA_STOK',
                    child: Text(
                      'Rata-rata Tertimbang Stok Lama + Baru (Disarankan · Anti-Rugi)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'PERTAHANKAN_HARGA_LAMA',
                    child: Text(
                      'Pertahankan HPP Normal / Tanpa Diskon (Diskon Hanya di Faktur)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'HARGA_FAKTUR_TERAKHIR',
                    child: Text(
                      'Ikuti Harga Beli Netto Faktur Terakhir',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setStateIfMounted(() => _modeUpdateHpp = v);
                    _jadwalkanSimpanDraft();
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _keterangan,
                decoration: AppFormStyle.fieldDecoration(context,
                    labelText: 'Keterangan'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AppFormSection(
            judul: 'Excel / Paste Draft Faktur',
            deskripsi:
                'Urutan kolom: kode/barcode, nama, qty, harga beli, diskon, ppn, batch, expired, harga jual, kategori. Bisa dipisah TAB, titik koma, atau koma.',
            children: [
              TextField(
                controller: _paste,
                minLines: 3,
                maxLines: 6,
                decoration: AppFormStyle.fieldDecoration(context,
                    labelText: 'Tempel baris faktur',
                    hintText:
                        '8999999999999\tNama Barang\t12\t7500\t0\t0\tB2401\t2027-12-31\t10000'),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.tonalIcon(
                  onPressed: _activeRows.isEmpty ? null : _exportDraftExcel,
                  icon: const Icon(Icons.save_alt_outlined, size: 18),
                  label: Text(_activeRows.isEmpty
                      ? 'Export Draft ke Excel'
                      : 'Export Draft ke Excel (${_activeRows.length})'),
                ),
                OutlinedButton.icon(
                  onPressed: _activeRows.isEmpty ? null : _salinDraftClipboard,
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Salin Draft'),
                ),
                OutlinedButton.icon(
                  onPressed: _downloadTemplateExcel,
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: const Text('Download Format Excel'),
                ),
                OutlinedButton.icon(
                  onPressed: _mengimporExcel ? null : _uploadTemplateExcel,
                  icon: _mengimporExcel
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.upload_file_outlined, size: 18),
                  label: const Text('Upload Excel ke Draft'),
                ),
                OutlinedButton.icon(
                  onPressed: _pasteBaris,
                  icon: const Icon(Icons.content_paste_outlined, size: 18),
                  label: const Text('Tambahkan dari Paste'),
                ),
                OutlinedButton.icon(
                  onPressed: _cekSemuaProduk,
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('Cek Produk Existing'),
                ),
                OutlinedButton.icon(
                  onPressed: _tambahBaris,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Tambah Baris Kosong'),
                ),
                FilledButton.tonalIcon(
                  onPressed:
                      _posting ? null : () => _bukaDialogTambahProdukBaruBulk(),
                  icon: const Icon(Icons.add_box_outlined, size: 18),
                  label: const Text('+ Tambah Produk Baru'),
                ),
                OutlinedButton.icon(
                  onPressed: _posting ? null : _konfirmasiResetDraft,
                  icon: const Icon(Icons.refresh_outlined, size: 18),
                  label: const Text('Reset Draft'),
                ),
              ]),
            ],
          ),
          if (!Sesi.instance.bolehUbahHargaKulakan)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
                border:
                    Border.all(color: Colors.orange.withValues(alpha: 0.45)),
              ),
              child: Row(children: [
                const Icon(Icons.lock_outline, size: 18, color: Colors.orange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(Sesi.instance.pesanTidakBolehUbahHarga,
                      style: const TextStyle(fontSize: 12)),
                ),
              ]),
            ),
          if (Sesi.instance.bolehUbahHargaKulakan)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Untuk produk lama, harga jual yang diubah dari harga master akan ikut diperbarui saat faktur disimpan. Harga kosong atau tidak diubah akan mempertahankan harga saat ini. Untuk produk baru, harga jual tetap wajib diisi.',
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(height: 16),
          _bulkTable(),
          const SizedBox(height: 16),
          AppFormSection(
            judul: 'Review & Posting',
            children: [
              Wrap(spacing: 18, runSpacing: 10, children: [
                _chipRingkas('Baris', '${_activeRows.length}'),
                _chipRingkas('Produk existing', '$_produkLama'),
                _chipRingkas('Produk baru', '$_produkBaru'),
                _chipRingkas('Subtotal', _bulkRp.format(_subtotalKotor)),
                _chipRingkas(
                    'Diskon diterima',
                    _totalDiskon > 0
                        ? '- ${_bulkRp.format(_totalDiskon)}  ($_barisBerdiskon baris)'
                        : 'Tidak ada'),
                _chipRingkas('Total baris', _bulkRp.format(_totalBaris)),
                if (totalFaktur != null)
                  _chipRingkas('Total faktur', _bulkRp.format(totalFaktur)),
                if (totalFaktur != null &&
                    (totalFaktur - _totalBaris).abs() > 0.5)
                  _chipRingkas('Selisih vs faktur',
                      _bulkRp.format(totalFaktur - _totalBaris)),
              ]),
              const SizedBox(height: 12),
              _panelValidasi(validasi),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                      color: AppColors.latarLembut(AppColors.danger),
                      borderRadius: BorderRadius.circular(8)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: TextStyle(color: AppColors.danger)),
                      AppDetailGalatOpsional(detail: detailUntuk(_error)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed:
                      _posting || !validasi.canPost ? null : _postingFaktur,
                  icon: _posting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.cloud_done_outlined, size: 18),
                  label: const Text('Posting Penerimaan'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BulkSupplierSheet extends StatefulWidget {
  const _BulkSupplierSheet();

  @override
  State<_BulkSupplierSheet> createState() => _BulkSupplierSheetState();
}

class _BulkSupplierSheetState extends State<_BulkSupplierSheet> {
  final _cari = TextEditingController();
  final _namaBaru = TextEditingController();
  bool _memuat = true;
  bool _menyimpan = false;
  bool _tambahBaru = false;
  List<Map<String, dynamic>> _daftar = [];

  @override
  void initState() {
    super.initState();
    _muat('');
  }

  @override
  void dispose() {
    _cari.dispose();
    _namaBaru.dispose();
    super.dispose();
  }

  Future<void> _muat(String keyword) async {
    setStateIfMounted(() => _memuat = true);
    try {
      // Hanya daftar AWAL (tanpa kata kunci) yang di-cache -- itulah yang
      // muncul begitu sheet dibuka, dan tanpanya entri kulakan offline
      // kehilangan pemasoknya. Hasil PENCARIAN sengaja tidak di-cache:
      // menyimpannya per kata kunci hanya menumpuk snapshot yang tak pernah
      // terpakai lagi, dan menyajikannya kembali membuat kata kunci yang
      // berbeda tampak cocok.
      final hasil = keyword.isEmpty
          ? await MasterOffline.daftarDenganCache(
              'penyedia_list', {'keyword': ''}, 'master:penyedia:awal')
          : await ApiClient.instance
              .aksi('penyedia_list', {'keyword': keyword});
      setStateIfMounted(() => _daftar =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (_) {
      setStateIfMounted(() => _daftar = []);
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _simpanBaru() async {
    final nama = _namaBaru.text.trim();
    if (nama.isEmpty) return;
    setStateIfMounted(() => _menyimpan = true);
    try {
      // LOKAL DULU, sama seperti tambah-supplier di layar Kulakan: id SEMENTARA
      // langsung dipakai baris entri yang sedang diketik, lalu ditukar id server
      // saat antreannya terkirim (MasterOffline.tukarIdSementara).
      final idLokal = MasterOffline.idSementaraBaru();
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'penyedia_simpan',
        body: {'nama': nama},
        kunci: 'penyedia:baru:${DateTime.now().microsecondsSinceEpoch}',
        idLokal: idLokal,
        entitas: 'penyedia',
      );
      if (!mounted) return;
      Navigator.of(context).pop({
        'id': hasil['id'] ?? idLokal,
        'nama': hasil['nama'] ?? nama,
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal simpan supplier: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(
                child: Text('Pilih Supplier',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              TextButton.icon(
                onPressed: () =>
                    setStateIfMounted(() => _tambahBaru = !_tambahBaru),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Supplier Baru'),
              ),
            ]),
            const SizedBox(height: 10),
            AppSearchField(
              controller: _cari,
              hintText: 'Cari supplier',
              onChanged: _muat,
            ),
            if (_tambahBaru) ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _namaBaru,
                    decoration: const InputDecoration(
                      labelText: 'Nama supplier baru',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _menyimpan ? null : _simpanBaru,
                  child: const Text('Simpan'),
                ),
              ]),
            ],
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _daftar.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final supplier = _daftar[i];
                        return ListTile(
                          leading: const Icon(Icons.local_shipping_outlined),
                          title: Text('${supplier['nama'] ?? '-'}'),
                          subtitle: supplier['kode'] == null
                              ? null
                              : Text('${supplier['kode']}'),
                          onTap: () => Navigator.of(context).pop(supplier),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
