import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../api_client.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import 'pengadaan_cetak_util.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/app_components.dart';

/// LAPORAN TOKOQU (permintaan Pak Fikri Rizky Pratama, 24-12-2026 — chat
/// pribadi: "Punten Pak untuk di TokoQu Cirebon 1 minta ada beberapa Laporan
/// seperti contoh file di atas … Termasuk contoh Format Surat Jalan nya").
///
/// Satu tab dengan pemilih MODE (bergaya ACCURATE):
/// 1. Penjualan per Cabang      (Cabang | Penjualan)
/// 2. Penjualan per Barang      (Nama Barang | Satuan | Kuantitas Penjualan)
/// 3. Penjualan Barang per Pelanggan (Nama Barang | Pelanggan | Kuantitas | Penjualan)
/// 4. Kuantitas Barang per Gudang    (Kode | Barang | Gudang | Satuan | Kts | Nilai)
///
/// Semua laporan bisa diekspor PDF dengan kop "TOKOQu" sesuai contoh.
class TabLaporanTokoQu extends StatefulWidget {
  const TabLaporanTokoQu({super.key});

  @override
  State<TabLaporanTokoQu> createState() => _TabLaporanTokoQuState();
}

class _TabLaporanTokoQuState extends State<TabLaporanTokoQu> with JejakGalat {
  static const _modeList = <String, String>{
    'cabang': 'Penjualan per Cabang',
    'barang': 'Penjualan per Barang',
    'pelanggan': 'Penjualan Barang per Pelanggan',
    'gudang': 'Kuantitas Barang per Gudang',
  };

  String _mode = 'cabang';
  /// Tarik data SELURUH cabang yang boleh diakses akun ini (bukan hanya toko
  /// yang sedang aktif). Permintaan grup "Bidang Ekopel C1" 25-12-2026:
  /// "penarikan datanya masih belum bisa all cabang".
  bool _semuaCabang = false;
  DateTime _dari = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _sampai = DateTime.now();
  final _cari = TextEditingController();
  bool _memuat = false;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  String _periode = '';
  double _totalPenjualan = 0;
  double _totalQty = 0;
  int _jumlahBaris = 0;
  final _formatAngka = NumberFormat.decimalPattern('id_ID');
  final _formatRupiah = NumberFormat.currency(
      locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

  @override
  void dispose() {
    _cari.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final idSemua = Sesi.instance.daftarTokoFilter
          .map((t) => '${t['id'] ?? ''}'.trim())
          .where((id) => id.isNotEmpty)
          .toList();
      final Map<String, dynamic> payload = {
        'tanggal_dari': DateFormat('yyyy-MM-dd').format(_dari),
        'tanggal_sampai': DateFormat('yyyy-MM-dd').format(_sampai),
        // Mode "Semua cabang": kirim daftar toko yang boleh diakses akun ini.
        // Server hanya memakai id yang memang ada di cakupan akun (aman).
        if (_semuaCabang && idSemua.length > 1)
          'toko_ids': idSemua.join(',')
        else if (Sesi.instance.idTokoTerpilih != null)
          'toko_id': Sesi.instance.idTokoTerpilih,
      };
      final res = _mode == 'gudang'
          ? await ApiClient.instance
              .aksi('kuantitas_barang_per_gudang', {...payload, 'hanya_stok_ada': false})
          : await ApiClient.instance
              .aksi('laporan_penjualan_rekap', {...payload, 'mode': _mode});
      if (!mounted) return;
      if (res['status'] != '00') {
        setStateIfMounted(() => _error = '${res['message'] ?? res['status']}');
        return;
      }
      setStateIfMounted(() {
        _rows = ((res['data'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _periode = '${res['periode'] ?? ''}';
        _totalPenjualan = (res['totalPenjualan'] as num?)?.toDouble() ?? 0;
        _totalQty = (res['totalQty'] as num?)?.toDouble() ?? 0;
        _jumlahBaris = (res['jumlahBaris'] as num?)?.toInt() ?? _rows.length;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  List<Map<String, dynamic>> get _terfilter {
    final q = _cari.text.trim().toLowerCase();
    if (q.isEmpty) return _rows;
    return _rows
        .where((r) => r.values
            .any((v) => '$v'.trim().toLowerCase().contains(q)))
        .toList();
  }

  Future<void> _pilihTanggal({required bool awal}) async {
    final awalTgl = awal ? _dari : _sampai;
    final pilih = await showDatePicker(
      context: context,
      initialDate: awalTgl,
      firstDate: DateTime(2024),
      lastDate: DateTime.now().add(const Duration(days: 366)),
    );
    if (pilih == null || !mounted) return;
    setStateIfMounted(() {
      if (awal) {
        _dari = pilih;
      } else {
        _sampai = pilih;
      }
    });
    await _muat();
  }

  Future<void> _eksporPdf() async {
    final rows = _terfilter;
    if (rows.isEmpty || !mounted) return;
    final doc = pw.Document();
    final judul = _modeList[_mode] ?? _mode;
    final fAngka = NumberFormat.decimalPattern('id_ID');

    // Kop TOKOQu sesuai contoh ACCURATE.
    pw.Widget kop(String kanan) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('TOKOQu',
                style: pw.TextStyle(
                    fontSize: 20,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.teal900)),
            pw.SizedBox(height: 2),
            pw.Text('Kab. Cirebon Jawa Barat Indonesia',
                style: const pw.TextStyle(fontSize: 9)),
            pw.SizedBox(height: 6),
            pw.Text(judul,
                style: pw.TextStyle(
                    fontSize: 14, fontWeight: pw.FontWeight.bold)),
            pw.Text(_periode, style: const pw.TextStyle(fontSize: 9)),
            if (kanan.isNotEmpty) pw.Text(kanan, style: const pw.TextStyle(fontSize: 9)),
            pw.SizedBox(height: 6),
          ],
        );

    final headers = <String>[];
    final widths = <int, pw.TableColumnWidth>{};
    List<String> barisNilai(Map<String, dynamic> r) {
      switch (_mode) {
        case 'cabang':
          return [
            '${r['cabang'] ?? '-'}',
            fAngka.format(r['jumlahNota'] ?? 0),
            fAngka.format(r['penjualan'] ?? 0),
          ];
        case 'barang':
          return [
            '${r['barang'] ?? '-'}',
            '${r['satuan'] ?? '-'}',
            fAngka.format(r['qty'] ?? 0),
            fAngka.format(r['penjualan'] ?? 0),
          ];
        case 'pelanggan':
          return [
            '${r['barang'] ?? '-'}',
            '${r['pelanggan'] ?? '-'}',
            fAngka.format(r['qty'] ?? 0),
            fAngka.format(r['penjualan'] ?? 0),
          ];
        default:
          return [
            '${r['kode'] ?? '-'}',
            '${r['nama'] ?? '-'}',
            '${r['gudang'] ?? '-'}',
            '${r['satuan'] ?? '-'}',
            fAngka.format(r['stok'] ?? 0),
            fAngka.format(r['nilai'] ?? 0),
          ];
      }
    }

    if (_mode == 'cabang') {
      headers.addAll(['Cabang', 'Jml Nota', 'Penjualan']);
      widths[0] = const pw.FlexColumnWidth(4);
      widths[1] = const pw.FlexColumnWidth(2);
      widths[2] = const pw.FlexColumnWidth(3);
    } else if (_mode == 'barang') {
      headers.addAll(['Nama Barang', 'Satuan', 'Kuantitas', 'Penjualan']);
      widths[0] = const pw.FlexColumnWidth(5);
      widths[1] = const pw.FlexColumnWidth(2);
      widths[2] = const pw.FlexColumnWidth(2);
      widths[3] = const pw.FlexColumnWidth(3);
    } else if (_mode == 'pelanggan') {
      headers.addAll(['Nama Barang', 'Pelanggan', 'Kuantitas', 'Penjualan']);
      widths[0] = const pw.FlexColumnWidth(5);
      widths[1] = const pw.FlexColumnWidth(3);
      widths[2] = const pw.FlexColumnWidth(2);
      widths[3] = const pw.FlexColumnWidth(3);
    } else {
      headers.addAll([
        'Kode',
        'Nama Barang',
        'Gudang',
        'Satuan',
        'Kuantitas',
        'Nilai (Harga Beli)'
      ]);
      widths[0] = const pw.FlexColumnWidth(2);
      widths[1] = const pw.FlexColumnWidth(5);
      widths[2] = const pw.FlexColumnWidth(3);
      widths[3] = const pw.FlexColumnWidth(1);
      widths[4] = const pw.FlexColumnWidth(1);
      widths[5] = const pw.FlexColumnWidth(3);
    }

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (_) => [
        kop(_mode == 'gudang' ? '' : ''),
        pw.TableHelper.fromTextArray(
          headers: headers,
          columnWidths: widths,
          headerStyle:
              pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          data: [for (final r in rows) barisNilai(r)],
          border: pw.TableBorder.all(color: PdfColors.grey400, width: .4),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
        ),
        pw.SizedBox(height: 8),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            _mode == 'gudang'
                ? 'Total Kuantitas: ${fAngka.format(_totalQty)}   ·   Total Nilai: ${fAngka.format(_totalPenjualan)}'
                : 'Total Penjualan: ${fAngka.format(_totalPenjualan)}',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ),
        pw.SizedBox(height: 18),
        pw.Text('Tercetak pada ${DateFormat('dd MMMM yyyy HH:mm', 'id_ID').format(DateTime.now())}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
      ],
    ));
    final isi = await doc.save();
    if (!mounted) return;
    await tampilkanPratinjauPdf(context, judul: 'TOKOQu - $judul', isi: isi);
  }

  @override
  Widget build(BuildContext context) {
    final kolom = <AppTableColumn>[];
    final subtitle = <String, String Function(Map<String, dynamic>)>{};
    switch (_mode) {
      case 'cabang':
        kolom.addAll([
          const AppTableColumn('Cabang', flex: 4),
          const AppTableColumn('Jml Nota', flex: 2, align: TextAlign.right),
          const AppTableColumn('Penjualan', flex: 3, align: TextAlign.right),
        ]);
        subtitle['cabang'] = (r) => '${r['cabang'] ?? '-'}';
        break;
      case 'barang':
        kolom.addAll([
          const AppTableColumn('Nama Barang', flex: 5),
          const AppTableColumn('Satuan', flex: 2),
          const AppTableColumn('Kuantitas Penjualan', flex: 2, align: TextAlign.right),
          const AppTableColumn('Penjualan', flex: 3, align: TextAlign.right),
        ]);
        break;
      case 'pelanggan':
        kolom.addAll([
          const AppTableColumn('Nama Barang', flex: 5),
          const AppTableColumn('Pelanggan', flex: 3),
          const AppTableColumn('Kuantitas', flex: 2, align: TextAlign.right),
          const AppTableColumn('Penjualan', flex: 3, align: TextAlign.right),
        ]);
        break;
      default:
        kolom.addAll([
          const AppTableColumn('Kode', flex: 2),
          const AppTableColumn('Nama Barang', flex: 5),
          const AppTableColumn('Gudang', flex: 3),
          const AppTableColumn('Satuan', flex: 1),
          const AppTableColumn('Kuantitas', flex: 2, align: TextAlign.right),
          const AppTableColumn('Nilai', flex: 3, align: TextAlign.right),
        ]);
    }

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _mode,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Jenis Laporan TokoQu',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final e in _modeList.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) {
                    if (v == null || v == _mode) return;
                    setStateIfMounted(() => _mode = v);
                    _muat();
                  },
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _memuat ? null : _pilihTanggalAwal,
                icon: const Icon(Icons.date_range, size: 16),
                label: Text(DateFormat('dd MMM').format(_dari)),
              ),
              const SizedBox(width: 4),
              const Text('s/d'),
              const SizedBox(width: 4),
              OutlinedButton.icon(
                onPressed: _memuat ? null : _pilihTanggalSampai,
                icon: const Icon(Icons.date_range, size: 16),
                label: Text(DateFormat('dd MMM').format(_sampai)),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _memuat ? null : _muat,
                icon: _memuat
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 16),
                label: const Text('Tampilkan'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _rows.isEmpty ? null : _eksporPdf,
                icon: const Icon(Icons.picture_as_pdf, size: 16),
                label: const Text('PDF'),
              ),
              if (Sesi.instance.daftarTokoFilter.length > 1) ...[
                const SizedBox(width: 8),
                FilterChip(
                  label: Text(
                      'Semua cabang (${Sesi.instance.daftarTokoFilter.length})',
                      style: const TextStyle(fontSize: 11)),
                  selected: _semuaCabang,
                  onSelected: (v) {
                    setStateIfMounted(() => _semuaCabang = v);
                    _muat();
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cari,
                  decoration: InputDecoration(
                    labelText: 'Cari dalam hasil...',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _cari.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _cari.clear();
                              setStateIfMounted(() {});
                            },
                          ),
                  ),
                  onChanged: (_) => setStateIfMounted(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!,
                  style: TextStyle(color: AppColors.danger, fontSize: 12)),
            ),
          Expanded(
            child: _memuat
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!))
                    : AppDataTable(
                        minWidth: 720,
                        emptyText: 'Belum ada data pada filter ini.',
                        columns: kolom,
                        rows: _terfilter.map((r) {
                          final cells = <AppTableCell>[];
                          switch (_mode) {
                            case 'cabang':
                              cells.addAll([
                                AppTableCell.text('${r['cabang'] ?? '-'}',
                                    flex: 4),
                                AppTableCell.text(
                                    _formatAngka.format(r['jumlahNota'] ?? 0),
                                    flex: 2,
                                    align: TextAlign.right),
                                AppTableCell.text(
                                    _formatRupiah.format(r['penjualan'] ?? 0),
                                    flex: 3,
                                    align: TextAlign.right,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                              ]);
                              break;
                            case 'barang':
                              cells.addAll([
                                AppTableCell.text('${r['barang'] ?? '-'}',
                                    flex: 5),
                                AppTableCell.text('${r['satuan'] ?? '-'}',
                                    flex: 2),
                                AppTableCell.text(
                                    _formatAngka.format(r['qty'] ?? 0),
                                    flex: 2,
                                    align: TextAlign.right),
                                AppTableCell.text(
                                    _formatRupiah.format(r['penjualan'] ?? 0),
                                    flex: 3,
                                    align: TextAlign.right),
                              ]);
                              break;
                            case 'pelanggan':
                              cells.addAll([
                                AppTableCell.text('${r['barang'] ?? '-'}',
                                    flex: 5),
                                AppTableCell.text('${r['pelanggan'] ?? '-'}',
                                    flex: 3),
                                AppTableCell.text(
                                    _formatAngka.format(r['qty'] ?? 0),
                                    flex: 2,
                                    align: TextAlign.right),
                                AppTableCell.text(
                                    _formatRupiah.format(r['penjualan'] ?? 0),
                                    flex: 3,
                                    align: TextAlign.right),
                              ]);
                              break;
                            default:
                              cells.addAll([
                                AppTableCell.text('${r['kode'] ?? '-'}',
                                    flex: 2),
                                AppTableCell.text('${r['nama'] ?? '-'}',
                                    flex: 5),
                                AppTableCell.text('${r['gudang'] ?? '-'}',
                                    flex: 3),
                                AppTableCell.text('${r['satuan'] ?? '-'}',
                                    flex: 1),
                                AppTableCell.text(
                                    _formatAngka.format(r['stok'] ?? 0),
                                    flex: 2,
                                    align: TextAlign.right),
                                AppTableCell.text(
                                    _formatRupiah.format(r['nilai'] ?? 0),
                                    flex: 3,
                                    align: TextAlign.right),
                              ]);
                          }
                          return AppTableRowData(cells: cells);
                        }).toList(),
                        pagination: AppTablePagination(
                          labelData: 'baris',
                          halaman: 1,
                          totalHalaman: 1,
                          totalData: _jumlahBaris,
                        ),
                      ),
          ),
          if (_rows.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _mode == 'gudang'
                    ? '$_jumlahBaris baris · Total Kuantitas: ${_formatAngka.format(_totalQty)} · Total Nilai: ${_formatRupiah.format(_totalPenjualan)}'
                    : '$_jumlahBaris baris · Total Penjualan: ${_formatRupiah.format(_totalPenjualan)}${_totalQty > 0 ? ' · Total Kuantitas: ${_formatAngka.format(_totalQty)}' : ''}',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _pilihTanggalAwal() => _pilihTanggal(awal: true);
  Future<void> _pilihTanggalSampai() => _pilihTanggal(awal: false);
}
