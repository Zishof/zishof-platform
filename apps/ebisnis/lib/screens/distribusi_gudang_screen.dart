import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../api_client.dart';
import '../theme/app_colors.dart';
import '../widgets/app_components.dart';
import '../widgets/app_shell.dart';
import '../widgets/safe_state.dart';
import 'pengadaan_cetak_util.dart';

/// Layar "Distribusi Gudang Utama & Penerimaan Barang Toko" (SOP 01, SOP 09, SOP 16).
///
/// Tiga tab terpadu untuk mendukung arsitektur Hub-and-Spoke:
/// 1. **Antrean PR & BAST Gudang**: menampilkan BAST Gudang Utama yang berasal dari
///    konsolidasi PO beberapa toko peminta (lengkap rincian alokasi toko mana yang
///    meminta barang apa) serta PR toko cabang yang dapat langsung dipenuhi dari
///    stok Gudang Utama.
/// 2. **Surat Jalan Pengiriman Gudang (SOP 01)**: draf Surat Jalan -> Verifikasi
///    Kepala Gudang & Kirim (`DIKIRIM`) -> Revisi & Kirim Ulang jika toko melapor selisih.
/// 3. **Penerimaan Barang Toko / Receive (SOP 16)**: Crew Toko memeriksa fisik vs
///    Surat Jalan. Jika ada selisih/kerusakan, tombol Receive dikunci dan diarahkan ke
///    **Laporkan Selisih ke Gudang** (`SELISIH_DILAPORKAN`, stok belum masuk). Jika
///    100% sesuai, Kepala Toko menekan **Verifikasi & Receive** (`DITERIMA`, stok
///    berpindah dari Gudang Utama ke Toko Cabang via `MutasiStokToko` tanpa faktur AP ganda).
class DistribusiGudangScreen extends StatefulWidget {
  final int tabAwal;

  const DistribusiGudangScreen({super.key, this.tabAwal = 0});

  @override
  State<DistribusiGudangScreen> createState() => _DistribusiGudangScreenState();
}

class _DistribusiGudangScreenState extends State<DistribusiGudangScreen>
    with SingleTickerProviderStateMixin {
  static final _fmtQty = NumberFormat.decimalPattern('id_ID');
  static final _fmtRp =
      NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

  late final TabController _tab;
  bool _memuatInfo = true;
  bool _memuatAntrean = true;
  bool _memuatKirim = true;
  bool _memuatTerima = true;
  String? _galat;

  List<Map<String, dynamic>> _daftarGudang = [];
  List<Map<String, dynamic>> _daftarTokoCabang = [];
  List<Map<String, dynamic>> _daftarTokoAkses = [];
  int? _gudangTerpilihId;
  String _gudangUtamaDefaultNama = '';

  // Filter Tab 1
  int? _filterTokoAntreanId;
  String _cariAntrean = '';
  List<Map<String, dynamic>> _bastSiap = [];
  List<Map<String, dynamic>> _prSiap = [];

  // Filter Tab 2
  int? _filterTokoKirimId;
  String _filterStatusKirim = '';
  String _cariKirim = '';
  List<Map<String, dynamic>> _daftarKirim = [];

  // Filter Tab 3
  int? _filterTokoTerimaId;
  String _filterStatusTerima = 'DIKIRIM';
  String _cariTerima = '';
  List<Map<String, dynamic>> _daftarTerima = [];

  @override
  void initState() {
    super.initState();
    _tab = TabController(
        length: 3, vsync: this, initialIndex: widget.tabAwal.clamp(0, 2));
    _inisialisasi();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _inisialisasi() async {
    await _muatInfo();
    await _muatSemua();
  }

  Future<void> _muatInfo() async {
    setStateIfMounted(() {
      _memuatInfo = true;
      _galat = null;
    });
    try {
      final res = await ApiClient.instance.aksi('distribusi_gudang_info');
      final gudangs = ((res['daftarGudang'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final cabangs = ((res['daftarTokoCabang'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final akses = ((res['daftarTokoAkses'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setStateIfMounted(() {
        _daftarGudang = gudangs;
        _daftarTokoCabang = cabangs;
        _daftarTokoAkses = akses;
        _gudangTerpilihId = (res['gudangUtamaDefaultId'] as num?)?.toInt() ??
            (gudangs.isNotEmpty ? (gudangs.first['id'] as num?)?.toInt() : null);
        _gudangUtamaDefaultNama = '${res['gudangUtamaDefaultNama'] ?? ''}';
        _memuatInfo = false;
      });
    } catch (e) {
      setStateIfMounted(() {
        _galat = '$e';
        _memuatInfo = false;
      });
    }
  }

  Future<void> _muatSemua() async {
    await Future.wait([
      _muatAntrean(),
      _muatDaftarKirim(),
      _muatDaftarTerima(),
    ]);
  }

  Future<void> _muatAntrean() async {
    setStateIfMounted(() => _memuatAntrean = true);
    try {
      final res = await ApiClient.instance.aksi('distribusi_gudang_antrean', {
        if (_gudangTerpilihId != null) 'gudang_id': _gudangTerpilihId,
        if (_filterTokoAntreanId != null)
          'toko_tujuan_id': _filterTokoAntreanId,
        if (_cariAntrean.isNotEmpty) 'cari': _cariAntrean,
      });
      setStateIfMounted(() {
        _bastSiap = ((res['bastSiapDistribusi'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _prSiap = ((res['antreanPr'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _memuatAntrean = false;
      });
    } catch (_) {
      setStateIfMounted(() => _memuatAntrean = false);
    }
  }

  Future<void> _muatDaftarKirim() async {
    setStateIfMounted(() => _memuatKirim = true);
    try {
      final res = await ApiClient.instance.aksi('distribusi_gudang_daftar', {
        'peran': 'GUDANG',
        if (_gudangTerpilihId != null) 'asal_toko_id': _gudangTerpilihId,
        if (_filterTokoKirimId != null) 'tujuan_toko_id': _filterTokoKirimId,
        if (_filterStatusKirim.isNotEmpty) 'status': _filterStatusKirim,
        if (_cariKirim.isNotEmpty) 'cari': _cariKirim,
      });
      setStateIfMounted(() {
        _daftarKirim = ((res['data'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _memuatKirim = false;
      });
    } catch (_) {
      setStateIfMounted(() => _memuatKirim = false);
    }
  }

  Future<void> _muatDaftarTerima() async {
    setStateIfMounted(() => _memuatTerima = true);
    try {
      final res = await ApiClient.instance.aksi('distribusi_gudang_daftar', {
        'peran': 'TOKO',
        if (_filterTokoTerimaId != null) 'tujuan_toko_id': _filterTokoTerimaId,
        if (_filterStatusTerima.isNotEmpty) 'status': _filterStatusTerima,
        if (_cariTerima.isNotEmpty) 'cari': _cariTerima,
      });
      setStateIfMounted(() {
        _daftarTerima = ((res['data'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _memuatTerima = false;
      });
    } catch (_) {
      setStateIfMounted(() => _memuatTerima = false);
    }
  }

  Color _warnaStatus(String s) {
    switch (s) {
      case 'DITERIMA':
        return const Color(0xFF2E7D32);
      case 'DIKIRIM':
        return const Color(0xFF0284C7);
      case 'SELISIH_DILAPORKAN':
        return Colors.red.shade700;
      case 'DIBATALKAN':
        return Colors.grey;
      default:
        return const Color(0xFFB8860B);
    }
  }

  String _labelStatus(String s) {
    switch (s) {
      case 'DITERIMA':
        return 'DITERIMA TOKO';
      case 'DIKIRIM':
        return 'DIKIRIM';
      case 'SELISIH_DILAPORKAN':
        return 'SELISIH DILAPORKAN';
      case 'DIBATALKAN':
        return 'DIBATALKAN';
      default:
        return 'DRAFT';
    }
  }

  Future<void> _buatDariBast(int bastId, {int? tokoTujuanId}) async {
    try {
      final res =
          await ApiClient.instance.aksi('distribusi_gudang_buat_dari_bast', {
        'bast_id': bastId,
        if (tokoTujuanId != null) 'toko_tujuan_id': tokoTujuanId,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${res['description'] ?? res['message'] ?? 'Draf Surat Jalan berhasil dibuat.'}')));
      await _muatSemua();
      final dibuat = (res['dokumenDibuat'] as List?) ?? const [];
      if (dibuat.length == 1 && dibuat.first is Map) {
        final sjId = ((dibuat.first as Map)['id'] as num?)?.toInt();
        if (sjId != null) {
          _tab.animateTo(1);
          await _bukaDetailSuratJalan(sjId, konteksToko: false);
        }
      } else if (dibuat.length > 1) {
        _tab.animateTo(1);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    }
  }

  Future<void> _buatDariPr(int prId) async {
    try {
      final res =
          await ApiClient.instance.aksi('distribusi_gudang_buat_dari_pr', {
        'pr_id': prId,
        if (_gudangTerpilihId != null) 'gudang_id': _gudangTerpilihId,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${res['description'] ?? res['message'] ?? 'Draf Surat Jalan dari PR berhasil dibuat.'}')));
      await _muatSemua();
      final sjId = (res['id'] as num?)?.toInt();
      if (sjId != null) {
        _tab.animateTo(1);
        await _bukaDetailSuratJalan(sjId, konteksToko: false);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    }
  }

  Future<void> _bukaBuatManual() async {
    final berubah = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogSuratJalanDistribusi(
        daftarGudang:
            _daftarGudang.isNotEmpty ? _daftarGudang : _daftarTokoAkses,
        daftarTokoCabang:
            _daftarTokoCabang.isNotEmpty ? _daftarTokoCabang : _daftarTokoAkses,
        gudangAwalId: _gudangTerpilihId,
        konteksToko: false,
      ),
    );
    if (berubah == true) await _muatSemua();
  }

  Future<void> _bukaDetailSuratJalan(int id,
      {required bool konteksToko}) async {
    Map<String, dynamic> detail;
    try {
      detail = await ApiClient.instance
          .aksi('distribusi_gudang_detail', {'id': id});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memuat Surat Jalan: $e')));
      return;
    }
    if (!mounted) return;
    final berubah = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogSuratJalanDistribusi(
        daftarGudang:
            _daftarGudang.isNotEmpty ? _daftarGudang : _daftarTokoAkses,
        daftarTokoCabang:
            _daftarTokoCabang.isNotEmpty ? _daftarTokoCabang : _daftarTokoAkses,
        gudangAwalId: _gudangTerpilihId,
        detailAwal: detail,
        konteksToko: konteksToko,
      ),
    );
    if (berubah == true) await _muatSemua();
  }

  /// Pilih format cetak Surat Jalan:
  /// - "Format TOKOQu (ACCURATE)" -- kop TOKOQu, kolom Kode|Nama|Harga Beli|Kts|Satuan|Total,
  ///   footer "Dari Gudang / Keterangan / Grand Total" + tanda tangan
  ///   Disiapkan Oleh, DiSetujui Oleh, Penerima (permintaan Pak Fikri, 24-12-2026).
  /// - "Format Standar" -- format lama (Qty PR / Qty Kirim / Qty Terima + selisih).
  Future<void> _pilihFormatCetakSuratJalan(int id) async {
    final format = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Format Cetak Surat Jalan'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.receipt_long, color: Colors.teal),
            title: const Text('Format TOKOQu (ACCURATE)'),
            subtitle: const Text(
                'Kop TOKOQu · Harga Beli · Grand Total · 3 kolom tanda tangan',
                style: TextStyle(fontSize: 11)),
            onTap: () => Navigator.of(c).pop('tokoqu'),
          ),
          ListTile(
            leading: const Icon(Icons.receipt_outlined),
            title: const Text('Format Standar (Kontrol Penerimaan)'),
            subtitle: const Text(
                'Qty PR / Qty Kirim / Qty Terima + kolom kondisi & selisih',
                style: TextStyle(fontSize: 11)),
            onTap: () => Navigator.of(c).pop('standar'),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(null),
              child: const Text('Batal')),
        ],
      ),
    );
    if (!mounted || format == null) return;
    if (format == 'tokoqu') {
      await _cetakSuratJalanTokoqu(id);
    } else {
      await _cetakSuratJalan(id);
    }
  }

  /// Surat Jalan format TOKOQu (meniru contoh ACCURATE yang dikirim Pak Fikri:
  /// surat_jalan_pengiriman_tokoqu_261224125823.pdf).
  Future<void> _cetakSuratJalanTokoqu(int id) async {
    try {
      final res =
          await ApiClient.instance.aksi('distribusi_gudang_detail', {'id': id});
      if (!mounted) return;
      final h = Map<String, dynamic>.from((res['header'] as Map?) ?? const {});
      final lines = ((res['detail'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final doc = pw.Document();
      final nomor = '${h['nomor'] ?? 'IT.$id'}';
      final tglKirim = '${h['tanggalKirim'] ?? h['tanggalDibuat'] ?? ''}';
      final fAngka = NumberFormat.decimalPattern('id_ID');
      final fDesimal = NumberFormat.decimalPattern('id_ID');

      double grandTotal = 0;
      final dataBaris = <List<String>>[];
      for (final b in lines) {
        final harga = (b['hargaModal'] as num?)?.toDouble() ??
            (b['hargaBeli'] as num?)?.toDouble() ??
            (b['hargaSatuan'] as num?)?.toDouble() ??
            0;
        final qty = (b['qty'] as num?)?.toDouble() ?? 0;
        final total = harga * qty;
        grandTotal += total;
        dataBaris.add([
          '${b['kode'] ?? '-'}',
          '${b['nama'] ?? '-'}',
          fDesimal.format(harga),
          fAngka.format(qty),
          '${b['uom'] ?? b['satuan'] ?? 'Pcs'}',
          fDesimal.format(total),
        ]);
      }

      pw.Widget ttd(String label) => pw.Column(children: [
            pw.Text(label, style: const pw.TextStyle(fontSize: 9)),
            pw.SizedBox(height: 34),
            pw.Text('(....................)',
                style: const pw.TextStyle(fontSize: 9)),
            pw.Text('Tgl. ....................',
                style: const pw.TextStyle(fontSize: 8)),
          ]);

      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Halaman ${ctx.pageNumber} dari ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8)),
        ),
        build: (_) => [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('TOKOQu',
                        style: pw.TextStyle(
                            fontSize: 20,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.teal900)),
                    pw.Text('Kab. Cirebon Jawa Barat Indonesia',
                        style: const pw.TextStyle(fontSize: 9)),
                  ]),
            ),
            pw.Expanded(
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Kirim ke Gudang',
                        style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            decoration: pw.TextDecoration.underline)),
                    pw.Text('${h['tujuanToko'] ?? '-'}',
                        style: const pw.TextStyle(fontSize: 10)),
                  ]),
            ),
          ]),
          pw.SizedBox(height: 6),
          pw.Row(children: [
            pw.Expanded(
              child: pw.Text('${h['asalToko'] ?? '-'}',
                  style: pw.TextStyle(
                      fontSize: 12, fontWeight: pw.FontWeight.bold)),
            ),
            pw.Expanded(
              child: pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('Pengiriman Barang',
                          style: pw.TextStyle(
                              fontSize: 12, fontWeight: pw.FontWeight.bold)),
                      pw.Text('Nomor : $nomor',
                          style: const pw.TextStyle(fontSize: 10)),
                      pw.Text(
                          'Tanggal : ${tglKirim.isEmpty ? '-' : tglKirim}',
                          style: const pw.TextStyle(fontSize: 10)),
                    ]),
              ),
            ),
          ]),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headerStyle:
                pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            headers: const [
              'Kode Barang',
              'Nama Barang',
              'Harga Beli',
              'Kts.',
              'Satuan',
              'Total',
            ],
            columnWidths: const {
              0: pw.FlexColumnWidth(2),
              1: pw.FlexColumnWidth(5),
              2: pw.FlexColumnWidth(2),
              3: pw.FlexColumnWidth(1),
              4: pw.FlexColumnWidth(1.5),
              5: pw.FlexColumnWidth(2.5),
            },
            data: dataBaris,
            border: pw.TableBorder.all(color: PdfColors.grey400, width: .4),
            headerDecoration:
                const pw.BoxDecoration(color: PdfColors.grey100),
          ),
          pw.SizedBox(height: 8),
          pw.Row(children: [
            pw.Expanded(
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('Dari Gudang',
                        style: pw.TextStyle(
                            fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    pw.Text('Keterangan : ${h['asalToko'] ?? 'Gudang Utama'}',
                        style: const pw.TextStyle(fontSize: 9)),
                  ]),
            ),
            pw.Expanded(
              child: pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                    'Grand Total : ${fDesimal.format(grandTotal)}',
                    style: pw.TextStyle(
                        fontSize: 11, fontWeight: pw.FontWeight.bold)),
              ),
            ),
          ]),
          pw.SizedBox(height: 18),
          pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
              children: [
                ttd('Disiapkan Oleh,'),
                ttd('DiSetujui Oleh,'),
                ttd('Penerima,'),
              ]),
        ],
      ));
      final isi = await doc.save();
      if (!mounted) return;
      await tampilkanPratinjauPdf(context, judul: 'TOKOQu - Surat Jalan $nomor', isi: isi);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal menyiapkan PDF: $e')));
    }
  }

  Future<void> _cetakSuratJalan(int id) async {
    try {
      final res =
          await ApiClient.instance.aksi('distribusi_gudang_detail', {'id': id});
      if (!mounted) return;
      final h = Map<String, dynamic>.from((res['header'] as Map?) ?? const {});
      final lines = ((res['detail'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final doc = pw.Document();
      final nomor = '${h['nomor'] ?? 'SJ-$id'}';
      final st = '${h['status'] ?? 'DRAFT'}';
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => [
            pw.Text(
              st == 'DITERIMA'
                  ? 'SURAT JALAN & BUKTI PENERIMAAN BARANG TOKO'
                  : 'SURAT JALAN PENGIRIMAN BARANG GUDANG',
              style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text('Nomor: $nomor   |   Status: $st',
                style: const pw.TextStyle(fontSize: 10)),
            pw.Divider(),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Gudang Pengirim: ${h['asalToko'] ?? '-'}',
                          style: const pw.TextStyle(fontSize: 10)),
                      pw.Text('Toko Tujuan: ${h['tujuanToko'] ?? '-'}',
                          style: pw.TextStyle(
                              fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      pw.Text(
                          'Tanggal Kirim: ${h['tanggalKirim'] ?? h['tanggalDibuat'] ?? '-'}',
                          style: const pw.TextStyle(fontSize: 10)),
                    ],
                  ),
                ),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if ('${h['bast_kode'] ?? ''}'.isNotEmpty)
                        pw.Text('Rujukan BAST: ${h['bast_kode']}',
                            style: const pw.TextStyle(fontSize: 10)),
                      if ('${h['po_kode'] ?? ''}'.isNotEmpty)
                        pw.Text('Rujukan PO: ${h['po_kode']}',
                            style: const pw.TextStyle(fontSize: 10)),
                      if ('${h['tanggalTerima'] ?? ''}'.isNotEmpty)
                        pw.Text('Tanggal Diterima: ${h['tanggalTerima']}',
                            style: const pw.TextStyle(fontSize: 10)),
                    ],
                  ),
                ),
              ],
            ),
            if ('${h['selisihCatatan'] ?? ''}'.isNotEmpty) ...[
              pw.SizedBox(height: 8),
              pw.Container(
                padding: const pw.EdgeInsets.all(6),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.red700),
                ),
                child: pw.Text(
                    'Laporan Selisih Toko: ${h['selisihCatatan']}',
                    style: const pw.TextStyle(fontSize: 9)),
              ),
            ],
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headerStyle:
                  pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headers: const [
                'No',
                'Kode',
                'Nama Barang',
                'Satuan',
                'Qty PR',
                'Qty Kirim',
                'Qty Terima',
                'Kondisi',
              ],
              data: [
                for (int i = 0; i < lines.length; i++)
                  [
                    '${i + 1}',
                    '${lines[i]['kodeBarang'] ?? ''}',
                    '${lines[i]['namaBarang'] ?? ''}',
                    '${lines[i]['satuan'] ?? ''}',
                    _fmtQty.format(lines[i]['qtyDimintaPr'] ?? 0),
                    _fmtQty.format(lines[i]['qtyKirim'] ?? 0),
                    lines[i]['qtyFisikTerima'] == null
                        ? '-'
                        : _fmtQty.format(lines[i]['qtyFisikTerima']),
                    '${lines[i]['kondisiTerima'] ?? 'BAIK'}',
                  ],
              ],
            ),
            pw.SizedBox(height: 28),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(children: [
                  pw.Text('Admin / Kepala Gudang',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 38),
                  pw.Text('(${h['kepalaGudangBy'] ?? '....................'})',
                      style: const pw.TextStyle(fontSize: 10)),
                ]),
                pw.Column(children: [
                  pw.Text('Pengirim / Ekspedisi',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 38),
                  pw.Text('(....................)',
                      style: const pw.TextStyle(fontSize: 10)),
                ]),
                pw.Column(children: [
                  pw.Text('Penerima / Kepala Toko',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 38),
                  pw.Text('(${h['verifiedTokoBy'] ?? '....................'})',
                      style: const pw.TextStyle(fontSize: 10)),
                ]),
              ],
            ),
          ],
        ),
      );
      final pdfBytes = await doc.save();
      if (!mounted) return;
      await tampilkanPratinjauPdf(context, judul: nomor, isi: pdfBytes);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal menyiapkan PDF: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final jmlAntrean = _bastSiap.length + _prSiap.length;
    final jmlPerluTerima =
        _daftarTerima.where((e) => e['status'] == 'DIKIRIM').length;
    return AppShell(
      menuAktif: MenuEBisnis.distribusiGudang,
      judul: 'Distribusi Gudang & Penerimaan Toko',
      subjudul:
          'Alur SOP 01, SOP 09 & SOP 16: Alokasi PR/BAST Gudang Utama -> Surat Jalan -> Cek Fisik & Receive Toko',
      scrollable: false,
      actionsAppBar: [
        IconButton(
          onPressed: _muatSemua,
          tooltip: 'Muat ulang',
          icon: const Icon(Icons.refresh),
        ),
      ],
      aksiHeader: Wrap(spacing: 8, children: [
        IconButton(icon: const Icon(Icons.refresh), onPressed: _muatSemua),
        FilledButton.icon(
          onPressed: _bukaBuatManual,
          icon: const Icon(Icons.add),
          label: const Text('Surat Jalan Manual'),
        ),
      ]),
      body: Column(children: [
        if (!_memuatInfo && _gudangUtamaDefaultNama.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Gudang Utama: $_gudangUtamaDefaultNama  ·  '
              'Toko Cabang Peminta PR: ${_daftarTokoCabang.map((e) => e['nama']).join(', ')}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        TabBar(
          controller: _tab,
          isScrollable: true,
          tabs: [
            Tab(
              icon: const Icon(Icons.playlist_add_check, size: 18),
              text:
                  '1. Antrean PR & BAST Gudang${jmlAntrean > 0 ? ' ($jmlAntrean)' : ''}',
            ),
            const Tab(
              icon: Icon(Icons.local_shipping_outlined, size: 18),
              text: '2. Surat Jalan Gudang (SOP 01)',
            ),
            Tab(
              icon: const Icon(Icons.storefront_outlined, size: 18),
              text:
                  '3. Penerimaan Barang Toko (SOP 16)${jmlPerluTerima > 0 ? ' ($jmlPerluTerima)' : ''}',
            ),
          ],
        ),
        Expanded(
          child: _galat != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_galat!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(
                          onPressed: _inisialisasi,
                          child: const Text('Coba lagi')),
                    ]),
                  ),
                )
              : TabBarView(
                  controller: _tab,
                  children: [
                    _bangunTabAntrean(),
                    _bangunTabKirim(),
                    _bangunTabTerima(),
                  ],
                ),
        ),
      ]),
    );
  }

  Widget _bangunTabAntrean() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          if (_daftarGudang.isNotEmpty)
            SizedBox(
              width: 240,
              child: DropdownButtonFormField<int?>(
                value: _gudangTerpilihId,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Gudang Utama', isDense: true),
                items: _daftarGudang
                    .map((g) => DropdownMenuItem<int?>(
                          value: (g['id'] as num?)?.toInt(),
                          child: Text('${g['nama'] ?? '-'}'),
                        ))
                    .toList(),
                onChanged: (v) {
                  setStateIfMounted(() => _gudangTerpilihId = v);
                  _muatAntrean();
                },
              ),
            ),
          SizedBox(
            width: 240,
            child: DropdownButtonFormField<int?>(
              value: _filterTokoAntreanId,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Filter Toko Peminta', isDense: true),
              items: [
                const DropdownMenuItem<int?>(
                    value: null, child: Text('Semua Toko Peminta')),
                ..._daftarTokoCabang.map((t) => DropdownMenuItem<int?>(
                      value: (t['id'] as num?)?.toInt(),
                      child: Text('${t['nama'] ?? '-'}'),
                    )),
              ],
              onChanged: (v) {
                setStateIfMounted(() => _filterTokoAntreanId = v);
                _muatAntrean();
              },
            ),
          ),
          SizedBox(
            width: 260,
            child: AppSearchField(
              hintText: 'Cari PR / PO / BAST / Barang',
              onChanged: (v) {
                _cariAntrean = v.trim();
                _muatAntrean();
              },
            ),
          ),
        ]),
      ),
      Expanded(
        child: _memuatAntrean
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                children: [
                  Text(
                    'A. BAST Gudang Utama Siap Didistribusikan ke Toko Peminta (${_bastSiap.length})',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  if (_bastSiap.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'Belum ada BAST Gudang Utama yang menunggu didistribusikan ke toko cabang.',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    )
                  else
                    for (final b in _bastSiap) _kartuBastSiap(b),
                  const SizedBox(height: 16),
                  Text(
                    'B. Permintaan Pembelian (PR) Toko Cabang Menunggu Pengiriman (${_prSiap.length})',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  if (_prSiap.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'Tidak ada PR toko cabang yang menunggu pengiriman Surat Jalan.',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    )
                  else
                    for (final pr in _prSiap) _kartuPrSiap(pr),
                ],
              ),
      ),
    ]);
  }

  Widget _kartuBastSiap(Map<String, dynamic> b) {
    final bastId = (b['bast_id'] as num).toInt();
    final alokasi = ((b['alokasiToko'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${b['bast_kode'] ?? '-'}${'${b['po_kode'] ?? ''}'.isEmpty ? '' : '  ·  PO ${b['po_kode']}'}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                    Text(
                      '${b['penyedia'] ?? '-'}  ·  ${b['tanggal'] ?? ''}  ·  Nilai ${_fmtRp.format(b['nilai'] ?? 0)}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ]),
            ),
            FilledButton.icon(
              onPressed: () => _buatDariBast(bastId),
              icon: const Icon(Icons.send_outlined, size: 16),
              label: const Text('Buat SJ Semua Toko'),
            ),
          ]),
          const SizedBox(height: 8),
          for (final a in alokasi)
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                const Icon(Icons.storefront_outlined, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${a['toko_nama'] ?? '-'}  ·  PR: ${a['pr_kodes'] ?? '-'}  ·  '
                    'Sisa kirim: ${_fmtQty.format(a['total_qty_sisa'] ?? 0)} (${a['jumlah_item'] ?? 0} item)',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                OutlinedButton(
                  onPressed: () => _buatDariBast(
                    bastId,
                    tokoTujuanId: (a['toko_id'] as num?)?.toInt(),
                  ),
                  child: const Text('Buat SJ Toko Ini'),
                ),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _kartuPrSiap(Map<String, dynamic> pr) {
    final prId = (pr['pr_id'] as num).toInt();
    final siapStok = pr['siapPenuhDariStokGudang'] == true;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          siapStok ? Icons.check_circle_outline : Icons.hourglass_bottom,
          color: siapStok ? Colors.green.shade700 : Colors.orange.shade800,
        ),
        title: Text(
          '${pr['pr_kode'] ?? '-'}  ·  Peminta: ${pr['toko_peminta'] ?? '-'}',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        ),
        subtitle: Text(
          '${pr['tanggal'] ?? ''}  ·  ${pr['jumlahBaris'] ?? 0} item '
          '(Sisa distribusi: ${_fmtQty.format(pr['totalSisaDistribusi'] ?? 0)})  ·  '
          '${siapStok ? 'Stok Gudang Utama Tersedia' : 'Sebagian menunggu PO/BAST Gudang'}',
          style: const TextStyle(fontSize: 11.5),
        ),
        trailing: OutlinedButton.icon(
          onPressed: () => _buatDariPr(prId),
          icon: const Icon(Icons.local_shipping_outlined, size: 16),
          label: const Text('Buat Surat Jalan'),
        ),
      ),
    );
  }

  Widget _bangunTabKirim() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(
            width: 230,
            child: DropdownButtonFormField<int?>(
              value: _filterTokoKirimId,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Toko Tujuan', isDense: true),
              items: [
                const DropdownMenuItem<int?>(
                    value: null, child: Text('Semua Toko Cabang')),
                ..._daftarTokoCabang.map((t) => DropdownMenuItem<int?>(
                      value: (t['id'] as num?)?.toInt(),
                      child: Text('${t['nama'] ?? '-'}'),
                    )),
              ],
              onChanged: (v) {
                setStateIfMounted(() => _filterTokoKirimId = v);
                _muatDaftarKirim();
              },
            ),
          ),
          SizedBox(
            width: 220,
            child: DropdownButtonFormField<String>(
              value: _filterStatusKirim,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Status Surat Jalan', isDense: true),
              items: const [
                DropdownMenuItem(value: '', child: Text('Semua Status')),
                DropdownMenuItem(
                    value: 'DRAFT', child: Text('DRAFT (Siap Kirim)')),
                DropdownMenuItem(
                    value: 'DIKIRIM', child: Text('DIKIRIM (Perjalanan)')),
                DropdownMenuItem(
                    value: 'SELISIH_DILAPORKAN',
                    child: Text('SELISIH DILAPORKAN')),
                DropdownMenuItem(
                    value: 'DITERIMA', child: Text('DITERIMA TOKO')),
              ],
              onChanged: (v) {
                setStateIfMounted(() => _filterStatusKirim = v ?? '');
                _muatDaftarKirim();
              },
            ),
          ),
          SizedBox(
            width: 250,
            child: AppSearchField(
              hintText: 'Cari nomor Surat Jalan',
              onChanged: (v) {
                _cariKirim = v.trim();
                _muatDaftarKirim();
              },
            ),
          ),
        ]),
      ),
      Expanded(
        child: _memuatKirim
            ? const Center(child: CircularProgressIndicator())
            : AppDataTable(
                minWidth: 980,
                emptyText: 'Belum ada Surat Jalan Pengiriman Gudang.',
                columns: const [
                  AppTableColumn('No. Surat Jalan', flex: 2),
                  AppTableColumn('Tanggal', flex: 2),
                  AppTableColumn('Gudang -> Toko Tujuan', flex: 3),
                  AppTableColumn('Rujukan PR/BAST', flex: 3),
                  AppTableColumn('Qty Kirim', flex: 2, align: TextAlign.right),
                  AppTableColumn('Status', flex: 2),
                  AppTableColumn('Aksi', width: 150),
                ],
                rows: _daftarKirim
                    .map((r) => _barisSuratJalan(r, konteksToko: false))
                    .toList(),
              ),
      ),
    ]);
  }

  Widget _bangunTabTerima() {
    final opsiTokoTerima =
        _daftarTokoAkses.where((e) => e['adalahGudang'] != true).toList();
    final sumberDropdown =
        opsiTokoTerima.isNotEmpty ? opsiTokoTerima : _daftarTokoCabang;
    return Column(children: [
      Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Text(
          'SOP 16 Penerimaan Barang Toko: Periksa fisik & jumlah barang terhadap Surat Jalan. '
          'Jika ada SELISIH atau RUSAK, jangan klik Receive — klik "Laporkan Selisih ke Gudang" '
          'agar Admin Gudang merevisi Surat Jalan. Jika sudah 100% sesuai, Kepala Toko klik "Verifikasi & Receive".',
          style: TextStyle(fontSize: 11.5),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(
            width: 230,
            child: DropdownButtonFormField<int?>(
              value: _filterTokoTerimaId,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Toko Penerima', isDense: true),
              items: [
                const DropdownMenuItem<int?>(
                    value: null, child: Text('Semua Toko Akses Saya')),
                ...sumberDropdown.map((t) => DropdownMenuItem<int?>(
                      value: (t['id'] as num?)?.toInt(),
                      child: Text('${t['nama'] ?? '-'}'),
                    )),
              ],
              onChanged: (v) {
                setStateIfMounted(() => _filterTokoTerimaId = v);
                _muatDaftarTerima();
              },
            ),
          ),
          SizedBox(
            width: 240,
            child: DropdownButtonFormField<String>(
              value: _filterStatusTerima,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Status Penerimaan', isDense: true),
              items: const [
                DropdownMenuItem(
                    value: 'DIKIRIM',
                    child: Text('Perlu Dicek & Receive (DIKIRIM)')),
                DropdownMenuItem(
                    value: 'SELISIH_DILAPORKAN',
                    child: Text('Menunggu Revisi Gudang (SELISIH)')),
                DropdownMenuItem(
                    value: 'DITERIMA', child: Text('Sudah Receive ke Stok')),
                DropdownMenuItem(value: '', child: Text('Semua')),
              ],
              onChanged: (v) {
                setStateIfMounted(() => _filterStatusTerima = v ?? '');
                _muatDaftarTerima();
              },
            ),
          ),
          SizedBox(
            width: 240,
            child: AppSearchField(
              hintText: 'Cari Surat Jalan',
              onChanged: (v) {
                _cariTerima = v.trim();
                _muatDaftarTerima();
              },
            ),
          ),
        ]),
      ),
      Expanded(
        child: _memuatTerima
            ? const Center(child: CircularProgressIndicator())
            : AppDataTable(
                minWidth: 980,
                emptyText: 'Tidak ada Surat Jalan pada filter ini.',
                columns: const [
                  AppTableColumn('No. Surat Jalan', flex: 2),
                  AppTableColumn('Tanggal Kirim', flex: 2),
                  AppTableColumn('Gudang -> Toko Penerima', flex: 3),
                  AppTableColumn('Rujukan / Catatan', flex: 3),
                  AppTableColumn('Qty Kirim', flex: 2, align: TextAlign.right),
                  AppTableColumn('Status', flex: 2),
                  AppTableColumn('Aksi', width: 155),
                ],
                rows: _daftarTerima
                    .map((r) => _barisSuratJalan(r, konteksToko: true))
                    .toList(),
              ),
      ),
    ]);
  }

  AppTableRowData _barisSuratJalan(Map<String, dynamic> r,
      {required bool konteksToko}) {
    final id = (r['id'] as num).toInt();
    final st = '${r['status'] ?? 'DRAFT'}';
    final warna = _warnaStatus(st);
    final rujukan = <String>[
      if ('${r['bast_kode'] ?? ''}'.isNotEmpty) 'BAST ${r['bast_kode']}',
      if ('${r['po_kode'] ?? ''}'.isNotEmpty) 'PO ${r['po_kode']}',
      if ('${r['selisihCatatan'] ?? ''}'.isNotEmpty)
        'Selisih: ${r['selisihCatatan']}',
    ].join(' · ');
    return AppTableRowData(cells: [
      AppTableCell.text('${r['nomor'] ?? '-'}', flex: 2),
      AppTableCell.text(
          '${r['tanggalKirim'] ?? r['tanggalDibuat'] ?? '-'}', flex: 2),
      AppTableCell.text(
          '${r['asalToko'] ?? '-'} -> ${r['tujuanToko'] ?? '-'}', flex: 3),
      AppTableCell.text(rujukan.isEmpty ? '${r['catatan'] ?? '-'}' : rujukan,
          flex: 3),
      AppTableCell.text(
          '${_fmtQty.format(r['totalQtyKirim'] ?? 0)} (${r['jumlahItem'] ?? 0} item)',
          flex: 2,
          align: TextAlign.right),
      AppTableCell(
        flex: 2,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: warna.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            _labelStatus(st),
            style: TextStyle(
                fontSize: 10.5, fontWeight: FontWeight.w700, color: warna),
          ),
        ),
      ),
      AppTableCell(
        width: konteksToko ? 155 : 150,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'Cetak Surat Jalan (pilih format)',
            icon: const Icon(Icons.print_outlined, size: 18),
            onPressed: () => _pilihFormatCetakSuratJalan(id),
          ),
          FilledButton.tonal(
            onPressed: () =>
                _bukaDetailSuratJalan(id, konteksToko: konteksToko),
            child: Text(konteksToko ? 'Cek & Receive' : 'Proses'),
          ),
        ]),
      ),
    ]);
  }
}

class _BarisSjForm {
  int? lineId;
  int? produkId;
  int? masterAssetId;
  int? prId;
  int? prDetailId;
  int? poDetailId;
  int? bastDetailId;
  String kode;
  String nama;
  String satuan;
  double stokGudang;
  double qtyDimintaPr;
  double hargaBeli;
  final TextEditingController qtyKirim;
  final TextEditingController qtyFisik;
  String kondisi;
  final TextEditingController catatanSelisih;

  _BarisSjForm({
    this.lineId,
    this.produkId,
    this.masterAssetId,
    this.prId,
    this.prDetailId,
    this.poDetailId,
    this.bastDetailId,
    required this.kode,
    required this.nama,
    this.satuan = '',
    this.stokGudang = 0,
    this.qtyDimintaPr = 0,
    this.hargaBeli = 0,
    required double qtyKirimAwal,
    required double qtyFisikAwal,
    this.kondisi = 'BAIK',
    String catatanAwal = '',
  })  : qtyKirim = TextEditingController(text: _formatAngka(qtyKirimAwal)),
        qtyFisik = TextEditingController(text: _formatAngka(qtyFisikAwal)),
        catatanSelisih = TextEditingController(text: catatanAwal);

  static String _formatAngka(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  void dispose() {
    qtyKirim.dispose();
    qtyFisik.dispose();
    catatanSelisih.dispose();
  }
}

class _DialogSuratJalanDistribusi extends StatefulWidget {
  final List<Map<String, dynamic>> daftarGudang;
  final List<Map<String, dynamic>> daftarTokoCabang;
  final int? gudangAwalId;
  final Map<String, dynamic>? detailAwal;
  final bool konteksToko;

  const _DialogSuratJalanDistribusi({
    required this.daftarGudang,
    required this.daftarTokoCabang,
    this.gudangAwalId,
    this.detailAwal,
    required this.konteksToko,
  });

  @override
  State<_DialogSuratJalanDistribusi> createState() =>
      _DialogSuratJalanDistribusiState();
}

class _DialogSuratJalanDistribusiState
    extends State<_DialogSuratJalanDistribusi> {
  static final _fmtQty = NumberFormat.decimalPattern('id_ID');

  int? _asalTokoId;
  int? _tujuanTokoId;
  late final TextEditingController _pejabat;
  late final TextEditingController _catatan;
  late final TextEditingController _catatanPemeriksaanToko;
  final List<_BarisSjForm> _baris = [];
  bool _sibuk = false;

  Map<String, dynamic> get _header => Map<String, dynamic>.from(
      (widget.detailAwal?['header'] as Map?) ?? const {});
  int? get _dokId => (_header['id'] as num?)?.toInt();
  String get _status => '${_header['status'] ?? 'DRAFT'}';
  bool get _modeManual => _dokId == null;
  bool get _modeTerimaToko => widget.konteksToko && _status == 'DIKIRIM';
  bool get _bolehEditGudang =>
      !widget.konteksToko &&
      (_modeManual || _status == 'DRAFT' || _status == 'SELISIH_DILAPORKAN');

  @override
  void initState() {
    super.initState();
    _asalTokoId = (_header['asal_toko_id'] as num?)?.toInt() ??
        widget.gudangAwalId ??
        (widget.daftarGudang.isNotEmpty
            ? (widget.daftarGudang.first['id'] as num?)?.toInt()
            : null);
    _tujuanTokoId = (_header['tujuan_toko_id'] as num?)?.toInt();
    _pejabat = TextEditingController(
      text: widget.konteksToko
          ? '${_header['verifiedTokoBy'] ?? ''}'
          : '${_header['kepalaGudangBy'] ?? ''}',
    );
    _catatan = TextEditingController(text: '${_header['catatan'] ?? ''}');
    _catatanPemeriksaanToko = TextEditingController();

    for (final raw in ((widget.detailAwal?['detail'] as List?) ?? const [])) {
      final m = Map<String, dynamic>.from(raw as Map);
      final qKirim = (m['qtyKirim'] as num?)?.toDouble() ?? 0;
      final qFisik = m['qtyFisikTerima'] != null
          ? ((m['qtyFisikTerima'] as num?)?.toDouble() ?? qKirim)
          : qKirim;
      _baris.add(_BarisSjForm(
        lineId: (m['id'] as num?)?.toInt(),
        produkId: (m['produk_asal_id'] as num?)?.toInt(),
        masterAssetId: (m['master_asset_id'] as num?)?.toInt(),
        prId: (m['pr_id'] as num?)?.toInt(),
        prDetailId: (m['pr_detail_id'] as num?)?.toInt(),
        poDetailId: (m['po_detail_id'] as num?)?.toInt(),
        bastDetailId: (m['bast_detail_id'] as num?)?.toInt(),
        kode: '${m['kodeBarang'] ?? ''}',
        nama: '${m['namaBarang'] ?? '-'}',
        satuan: '${m['satuan'] ?? ''}',
        stokGudang: (m['stokGudangSaatIni'] as num?)?.toDouble() ?? 0,
        qtyDimintaPr: (m['qtyDimintaPr'] as num?)?.toDouble() ?? 0,
        hargaBeli: (m['hargaBeliSatuan'] as num?)?.toDouble() ?? 0,
        qtyKirimAwal: qKirim,
        qtyFisikAwal: qFisik,
        kondisi: '${m['kondisiTerima'] ?? 'BAIK'}',
        catatanAwal: '${m['catatanSelisih'] ?? ''}',
      ));
    }
  }

  @override
  void dispose() {
    _pejabat.dispose();
    _catatan.dispose();
    _catatanPemeriksaanToko.dispose();
    for (final b in _baris) {
      b.dispose();
    }
    super.dispose();
  }

  double _angka(String s) =>
      double.tryParse(s.replaceAll(RegExp('[^0-9.]'), '')) ?? 0;

  bool get _adaSelisihFisik {
    for (final b in _baris) {
      if ((_angka(b.qtyFisik.text) - _angka(b.qtyKirim.text)).abs() > 0.0001) {
        return true;
      }
      if (b.kondisi != 'BAIK') return true;
    }
    return false;
  }

  List<Map<String, dynamic>> _susunDetailPayload() => _baris
      .map((b) => <String, dynamic>{
            if (b.lineId != null) 'line_id': b.lineId,
            if (b.produkId != null) 'produk_id': b.produkId,
            if (b.masterAssetId != null) 'master_asset_id': b.masterAssetId,
            if (b.prId != null) 'pr_id': b.prId,
            if (b.prDetailId != null) 'pr_detail_id': b.prDetailId,
            if (b.poDetailId != null) 'po_detail_id': b.poDetailId,
            if (b.bastDetailId != null) 'bast_detail_id': b.bastDetailId,
            'qty_diminta_pr': b.qtyDimintaPr,
            'qty': _angka(b.qtyKirim.text),
            'qty_fisik_terima': _angka(b.qtyFisik.text),
            'kondisi_terima': b.kondisi,
            'catatan_selisih': b.catatanSelisih.text.trim(),
            'harga_beli_satuan': b.hargaBeli,
          })
      .toList();

  Future<void> _tambahBarangGudang() async {
    if (_asalTokoId == null) return;
    final q = TextEditingController();
    List<Map<String, dynamic>> hasil = [];
    final dipilih = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dctx) => StatefulBuilder(builder: (c, setLocal) {
        Future<void> cari() async {
          try {
            final r = await ApiClient.instance.aksi('pengadaan_barang_cari', {
              'toko_id': _asalTokoId,
              'keyword': q.text.trim(),
              'limit': 50,
            });
            hasil = ((r['data'] as List?) ?? const [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          } catch (_) {
            hasil = [];
          }
          setLocal(() {});
        }

        if (hasil.isEmpty && q.text.isEmpty) cari();
        return AlertDialog(
          title: const Text('Pilih Barang Gudang Pengirim'),
          content: SizedBox(
            width: 520,
            height: 420,
            child: Column(children: [
              AppSearchField(
                controller: q,
                hintText: 'Cari kode / nama barang',
                scanProduk: true,
                autofocus: true,
                onChanged: (_) => cari(),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: hasil.length,
                  itemBuilder: (_, i) => ListTile(
                    dense: true,
                    title: Text('${hasil[i]['nama'] ?? '-'}'),
                    subtitle: Text(
                        '${hasil[i]['kode'] ?? ''} · Stok Gudang: ${_fmtQty.format(hasil[i]['stok'] ?? 0)}'),
                    onTap: () => Navigator.pop(dctx, hasil[i]),
                  ),
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dctx),
                child: const Text('Tutup')),
          ],
        );
      }),
    );
    q.dispose();
    if (dipilih == null || !mounted) return;
    setState(() {
      _baris.add(_BarisSjForm(
        produkId: (dipilih['id'] as num?)?.toInt(),
        masterAssetId: (dipilih['master_asset_id'] as num?)?.toInt(),
        kode: '${dipilih['kode'] ?? ''}',
        nama: '${dipilih['nama'] ?? '-'}',
        stokGudang: (dipilih['stok'] as num?)?.toDouble() ?? 0,
        hargaBeli: (dipilih['hargaBeli'] as num?)?.toDouble() ?? 0,
        qtyKirimAwal: 1,
        qtyFisikAwal: 1,
      ));
    });
  }

  Future<void> _simpanDraf({required bool langsungKirim}) async {
    if (_asalTokoId == null || _tujuanTokoId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Gudang Pengirim dan Toko Tujuan wajib dipilih.')));
      return;
    }
    if (_baris.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Tambahkan minimal satu baris barang.')));
      return;
    }
    setStateIfMounted(() => _sibuk = true);
    try {
      final resSimpan =
          await ApiClient.instance.aksi('distribusi_gudang_simpan', {
        if (_dokId != null) 'id': _dokId,
        'asal_toko_id': _asalTokoId,
        'tujuan_toko_id': _tujuanTokoId,
        'catatan': _catatan.text.trim(),
        'detail': _susunDetailPayload(),
      });
      final sjId = (resSimpan['id'] as num?)?.toInt() ?? _dokId;
      if (langsungKirim && sjId != null) {
        final resKirim =
            await ApiClient.instance.aksi('distribusi_gudang_kirim', {
          'id': sjId,
          'kepala_gudang': _pejabat.text.trim(),
          'catatan': _catatan.text.trim(),
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '${resKirim['description'] ?? 'Surat Jalan berhasil dikirim ke toko.'}')));
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Draf Surat Jalan tersimpan: ${resSimpan['nomor'] ?? ''}')));
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  Future<void> _revisiDanKirimUlang() async {
    if (_dokId == null) return;
    setStateIfMounted(() => _sibuk = true);
    try {
      final res =
          await ApiClient.instance.aksi('distribusi_gudang_revisi_selisih', {
        'id': _dokId,
        'kepala_gudang': _pejabat.text.trim(),
        'catatan': _catatan.text.trim(),
        'detail': _susunDetailPayload(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${res['description'] ?? 'Surat Jalan berhasil direvisi & dikirim ulang.'}')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  Future<void> _laporSelisihKeGudang() async {
    if (_dokId == null) return;
    final cat = _catatanPemeriksaanToko.text.trim();
    if (cat.length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Tuliskan rincian selisih atau kerusakan barang pada kolom Catatan Pemeriksaan Toko.')));
      return;
    }
    setStateIfMounted(() => _sibuk = true);
    try {
      final res =
          await ApiClient.instance.aksi('distribusi_gudang_lapor_selisih', {
        'id': _dokId,
        'catatan_selisih': cat,
        'detail': _susunDetailPayload(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${res['description'] ?? 'Laporan selisih berhasil dikirim ke Gudang Utama.'}')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  Future<void> _receiveKeStokToko() async {
    if (_dokId == null) return;
    if (_adaSelisihFisik) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Terdapat selisih jumlah/kondisi fisik. Sesuai SOP 16, klik "Laporkan Selisih ke Gudang" terlebih dahulu.')));
      return;
    }
    setStateIfMounted(() => _sibuk = true);
    try {
      final res = await ApiClient.instance.aksi('distribusi_gudang_terima', {
        'id': _dokId,
        'kepala_toko': _pejabat.text.trim(),
        'catatan': _catatanPemeriksaanToko.text.trim(),
        'detail': _susunDetailPayload(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${res['description'] ?? 'Barang diterima (Receive) dan stok toko berhasil ditambahkan.'}')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    } finally {
      setStateIfMounted(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selisihCatatan = '${_header['selisihCatatan'] ?? ''}'.trim();
    return AlertDialog(
      title: Text(_modeManual
          ? 'Buat Surat Jalan Pengiriman Gudang'
          : 'Surat Jalan ${_header['nomor'] ?? ''} · $_status'),
      content: SizedBox(
        width: 920,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selisihCatatan.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border:
                        Border.all(color: Colors.red.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    'Laporan Selisih dari Toko (${_header['selisihBy'] ?? 'Crew Toko'}): $selisihCatatan',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.red.shade800),
                  ),
                ),
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<int?>(
                    value: widget.daftarGudang.any(
                            (g) => (g['id'] as num?)?.toInt() == _asalTokoId)
                        ? _asalTokoId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Gudang Pengirim', isDense: true),
                    items: widget.daftarGudang
                        .map((g) => DropdownMenuItem<int?>(
                              value: (g['id'] as num?)?.toInt(),
                              child: Text('${g['nama'] ?? '-'}'),
                            ))
                        .toList(),
                    onChanged: _modeManual
                        ? (v) => setState(() => _asalTokoId = v)
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<int?>(
                    value: widget.daftarTokoCabang.any(
                            (t) => (t['id'] as num?)?.toInt() == _tujuanTokoId)
                        ? _tujuanTokoId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Toko Tujuan *', isDense: true),
                    items: widget.daftarTokoCabang
                        .map((t) => DropdownMenuItem<int?>(
                              value: (t['id'] as num?)?.toInt(),
                              child: Text('${t['nama'] ?? '-'}'),
                            ))
                        .toList(),
                    onChanged: _modeManual
                        ? (v) => setState(() => _tujuanTokoId = v)
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _pejabat,
                    decoration: InputDecoration(
                      labelText: widget.konteksToko
                          ? 'Diverifikasi Kepala Toko'
                          : 'Diverifikasi Kepala Gudang',
                      isDense: true,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: _catatan,
                enabled: _bolehEditGudang,
                decoration: const InputDecoration(
                    labelText: 'Catatan / Keterangan Surat Jalan',
                    isDense: true),
              ),
              const SizedBox(height: 12),
              Row(children: [
                const Expanded(
                  child: Text('Rincian Barang Surat Jalan',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (_bolehEditGudang)
                  TextButton.icon(
                    onPressed: _tambahBarangGudang,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Tambah Barang Gudang'),
                  ),
              ]),
              if (_baris.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Belum ada baris barang pada Surat Jalan ini.',
                      style: TextStyle(fontSize: 12)),
                ),
              for (int i = 0; i < _baris.length; i++) _bangunBaris(_baris[i]),
              if (_modeTerimaToko) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _catatanPemeriksaanToko,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText:
                        'Catatan Pemeriksaan Toko / Berita Acara Selisih (wajib bila ada selisih/rusak)',
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sibuk ? null : () => Navigator.pop(context, false),
          child: const Text('Tutup'),
        ),
        if (_modeManual || (_status == 'DRAFT' && !widget.konteksToko)) ...[
          OutlinedButton.icon(
            onPressed: _sibuk ? null : () => _simpanDraf(langsungKirim: false),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('Simpan Draf'),
          ),
          FilledButton.icon(
            onPressed: _sibuk ? null : () => _simpanDraf(langsungKirim: true),
            icon: const Icon(Icons.send_outlined, size: 18),
            label: const Text('Verifikasi Kepala Gudang & Kirim'),
          ),
        ],
        if (_status == 'SELISIH_DILAPORKAN' && !widget.konteksToko)
          FilledButton.icon(
            onPressed: _sibuk ? null : _revisiDanKirimUlang,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Simpan Revisi & Kirim Ulang ke Toko'),
          ),
        if (_modeTerimaToko) ...[
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
            onPressed: _sibuk ? null : _laporSelisihKeGudang,
            icon: const Icon(Icons.report_problem_outlined, size: 18),
            label: const Text('Laporkan Selisih / Rusak ke Gudang'),
          ),
          FilledButton.icon(
            onPressed:
                (_sibuk || _adaSelisihFisik) ? null : _receiveKeStokToko,
            icon: const Icon(Icons.task_alt, size: 18),
            label: const Text('Verifikasi Kepala Toko & Receive'),
          ),
        ],
      ],
    );
  }

  Widget _bangunBaris(_BarisSjForm b) {
    final adaSelisih =
        (_angka(b.qtyFisik.text) - _angka(b.qtyKirim.text)).abs() > 0.0001 ||
            b.kondisi != 'BAIK';
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: (_modeTerimaToko && adaSelisih)
            ? Colors.amber.withValues(alpha: 0.14)
            : null,
        border: Border.all(color: Colors.grey.withValues(alpha: 0.25)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        Expanded(
          flex: 3,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(b.nama,
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
            Text(
              '${b.kode.isEmpty ? '-' : b.kode}'
              '${b.qtyDimintaPr > 0 ? ' · Diminta PR: ${_fmtQty.format(b.qtyDimintaPr)}' : ''}'
              ' · Stok Gudang: ${_fmtQty.format(b.stokGudang)}',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ]),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 90,
          child: TextField(
            controller: b.qtyKirim,
            enabled: _bolehEditGudang,
            keyboardType: TextInputType.number,
            onChanged: (v) {
              if (_bolehEditGudang) b.qtyFisik.text = v;
              setState(() {});
            },
            decoration:
                const InputDecoration(labelText: 'Qty Kirim', isDense: true),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 95,
          child: TextField(
            controller: b.qtyFisik,
            enabled: _modeTerimaToko,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration:
                const InputDecoration(labelText: 'Fisik Terima', isDense: true),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 125,
          child: DropdownButtonFormField<String>(
            value: b.kondisi,
            isExpanded: true,
            decoration:
                const InputDecoration(labelText: 'Kondisi', isDense: true),
            items: const [
              DropdownMenuItem(value: 'BAIK', child: Text('BAIK')),
              DropdownMenuItem(value: 'KURANG', child: Text('KURANG')),
              DropdownMenuItem(value: 'LEBIH', child: Text('LEBIH')),
              DropdownMenuItem(value: 'RUSAK', child: Text('RUSAK')),
            ],
            onChanged: _modeTerimaToko
                ? (v) => setState(() => b.kondisi = v ?? 'BAIK')
                : null,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 2,
          child: TextField(
            controller: b.catatanSelisih,
            enabled: _modeTerimaToko,
            decoration: const InputDecoration(
                labelText: 'Catatan Cek / Selisih', isDense: true),
          ),
        ),
        if (_bolehEditGudang)
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: () {
              setState(() => _baris.remove(b));
              b.dispose();
            },
          ),
      ]),
    );
  }
}
