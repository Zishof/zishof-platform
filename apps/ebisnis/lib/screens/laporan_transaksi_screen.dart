import 'dart:convert';
import 'dart:math' as math;

import 'package:core_db/core_db.dart';
import 'package:flutter/material.dart';
import 'laporan_tokoqu_screen.dart';
import 'package:intl/intl.dart';
import '../api_client.dart';
import '../services/diff_daftar_lokal.dart';
import '../services/dynamic_report.dart';
import '../services/master_offline.dart';
import '../theme/app_colors.dart';
import '../widgets/app_components.dart';
import '../widgets/app_shell.dart';
import '../widgets/navigasi_laporan_transaksi.dart';
import '../widgets/kilau_perubahan.dart';
import '../widgets/penanda_data_tersimpan.dart';
import '../widgets/safe_state.dart';
import 'inventory_sales/cetak_util.dart';
import 'laporan_tutup_kas_dialog.dart';
import 'struk_screen.dart';
import '../sesi.dart';
import '../widgets/jejak_galat.dart';

final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
final _formatTanggalServer = DateFormat('yyyy-MM-dd');

String _formatWaktu(dynamic raw) {
  final s = raw?.toString() ?? '';
  if (s.isEmpty) return '-';
  try {
    return DateFormat('dd-MM-yyyy HH:mm').format(DateTime.parse(s));
  } catch (_) {
    return s;
  }
}

/// Menampilkan kasir untuk satu baris rincian tanpa mengarang identitas.
///
/// Bila laporan dibuka dari satu kasir tertentu, nama filter adalah sumber yang
/// sah untuk rincian dalam lingkup tersebut. Pada laporan semua kasir, baris
/// yang memang tidak menyimpan nama diberi keterangan yang jelas.
String labelKasirRincianTransaksi({
  required String? kasirBaris,
  required String? kasirFilter,
}) {
  final namaBaris = kasirBaris?.trim() ?? '';
  if (namaBaris.isNotEmpty) return namaBaris;
  final filter = kasirFilter?.trim() ?? '';
  return filter.isNotEmpty ? filter : 'Kasir tidak tercatat';
}

Future<List<Map<String, dynamic>>> _ambilSemuaBarisLaporan(
    String action, Map<String, dynamic> payload) async {
  final result = <Map<String, dynamic>>[];
  var page = 1;
  var total = 0;
  do {
    final response = await ApiClient.instance.aksi(action, {
      ...payload,
      'page': page,
      'pageSize': 100,
    });
    final batch =
        ((response['data'] as List?) ?? const []).cast<Map<String, dynamic>>();
    result.addAll(batch);
    total = (response['total'] as num?)?.toInt() ?? result.length;
    page++;
    if (batch.isEmpty) break;
  } while (result.length < total && page <= 1000);
  return result;
}

String _kunciRincianPenerimaan(Map<String, dynamic> row) {
  final id = '${row['idTransaksi'] ?? ''}'.trim();
  if (id.isNotEmpty) return 'id:$id';
  final kode = '${row['kodeUnik'] ?? row['clientTrxId'] ?? ''}'.trim();
  if (kode.isNotEmpty) return 'kode:$kode';
  return '${row['nomorNota'] ?? ''}|${row['waktu'] ?? ''}|${row['totalBiaya'] ?? ''}';
}

/// Memuat seluruh nota penyusun satu baris Penerimaan per Kasir.
///
/// Deduplikasi juga menjadi pengaman kompatibilitas: server lama selalu
/// mengembalikan halaman pertama. Klien berhenti saat tidak ada nota baru,
/// sehingga tidak mengulang data tanpa batas sambil menunggu backend terbaru.
Future<List<Map<String, dynamic>>> _ambilSemuaRincianPenerimaan(
    Map<String, dynamic> ringkasan) async {
  final hasil = <Map<String, dynamic>>[];
  final sudahAda = <String>{};
  var page = 1;
  var total = 0;
  do {
    final response = await ApiClient.instance.aksi(
      'laporan_penerimaan_kasir_detail',
      {
        'tanggal': ringkasan['tanggal'],
        'kasir': ringkasan['kasir'],
        'metode': ringkasan['metode'],
        'page': page,
        'pageSize': 100,
      },
    );
    final batch =
        ((response['data'] as List?) ?? const []).cast<Map<String, dynamic>>();
    var tambahan = 0;
    for (final row in batch) {
      if (sudahAda.add(_kunciRincianPenerimaan(row))) {
        hasil.add(row);
        tambahan++;
      }
    }
    total = (response['total'] as num?)?.toInt() ?? hasil.length;
    page++;
    if (batch.isEmpty || tambahan == 0) break;
  } while (hasil.length < total && page <= 1000);
  return hasil;
}

/// Membentuk satu baris Excel rincian penerimaan dari ringkasan dan nota asal.
/// Untuk filter Tunai, nilai metode memakai bagian tunai pada nota split, bukan
/// total nota, agar penjumlahan Excel tetap sama dengan ringkasan kas.
@visibleForTesting
Map<String, dynamic> barisEksporRincianPenerimaan(
    Map<String, dynamic> ringkasan, Map<String, dynamic> transaksi) {
  final metode = '${ringkasan['metode'] ?? ''}'.trim();
  final metodeLower = metode.toLowerCase();
  final totalNota = (transaksi['totalBiaya'] as num?) ?? 0;
  final labelMetode = '${transaksi['metode'] ?? ''}';
  num? nominalDariLabelSplit;
  if (metode.isNotEmpty) {
    final cocok = RegExp(
      '(?:^|\\+)\\s*${RegExp.escape(metode)}\\s+Rp\\s+([0-9.]+)',
      caseSensitive: false,
    ).firstMatch(labelMetode);
    if (cocok != null) {
      nominalDariLabelSplit =
          num.tryParse((cocok.group(1) ?? '').replaceAll('.', ''));
    }
  }
  num penerimaanMetode = totalNota;
  if (metodeLower == 'tunai') {
    final tunai = (transaksi['bayarTunai'] as num?) ?? 0;
    // Transaksi lama dapat belum mempunyai snapshot bayar_tunai. Untuk nota
    // split, label menyimpan porsi tunainya; nota tunai tunggal memakai total.
    penerimaanMetode =
        tunai != 0 ? tunai : (nominalDariLabelSplit ?? totalNota);
  } else if (nominalDariLabelSplit != null) {
    penerimaanMetode = nominalDariLabelSplit;
  }
  return {
    'tanggal': ringkasan['tanggal'] ?? '',
    'waktuTampil': _formatWaktu(transaksi['waktu']),
    'nomorNota': transaksi['nomorNota'] ?? '-',
    'kasir': transaksi['kasir'] ?? ringkasan['kasir'] ?? '-',
    'pembeli': transaksi['pembeli'] ?? 'Umum',
    'metodeTampil': metode.isEmpty ? transaksi['metode'] ?? '-' : metode,
    'qty': transaksi['qty'] ?? 0,
    'totalNota': totalNota,
    'penerimaanMetode': penerimaanMetode,
  };
}

Future<void> _tampilkanRincianAngka(
  BuildContext context, {
  required String judul,
  required String nilai,
  String? keterangan,
  Map<String, String> rincian = const {},
  Widget? aksiTambahan,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(judul),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectableText(
                nilai,
                style: TextStyle(
                  color: AppColors.primary,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (keterangan != null && keterangan.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(keterangan),
              ],
              if (rincian.isNotEmpty) ...[
                const Divider(height: 24),
                ...rincian.entries.map(
                  (entry) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: Text(entry.key)),
                        const SizedBox(width: 16),
                        Flexible(
                          child: SelectableText(
                            entry.value,
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (aksiTambahan != null) aksiTambahan,
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Tutup'),
        ),
      ],
    ),
  );
}

Widget _angkaLaporan(
  BuildContext context, {
  required String label,
  required String nilai,
  String? keterangan,
  Map<String, String> rincian = const {},
  TextStyle? style,
  TextAlign textAlign = TextAlign.left,
  int maxLines = 1,
  VoidCallback? onTap,
  Widget? aksiTambahan,
}) {
  return Tooltip(
    message: 'Klik untuk melihat rincian',
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap ??
            () => _tampilkanRincianAngka(
                  context,
                  judul: label,
                  nilai: nilai,
                  keterangan: keterangan,
                  rincian: rincian,
                  aksiTambahan: aksiTambahan,
                ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Text(
            nilai,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: (style ?? const TextStyle(fontSize: 12.5)).copyWith(
              decoration: TextDecoration.underline,
              decorationStyle: TextDecorationStyle.dotted,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Layar Laporan Transaksi (padanan laporan-transaksi.html/-renderer.js
/// Electron) -- dasbor KPI (`transaksi_statistik`) di atas, lalu 6 sub-tab
/// server-side paginated: Report Order (`laporan_order_list`), Report Sesi
/// (`laporan_sesi_list`), Report Payment (`laporan_payment_list`). DAFTAR
/// UTAMA (Report Order) memakai pola "baca lokal dulu"
/// ([MasterOffline.daftarCacheDulu]) sehingga laporan yang pernah dibuka tetap
/// bisa dilihat saat OFFLINE; tab lain tetap online-first (dasbor KPI +
/// ekspor dinamis memang butuh data lengkap terkini dari server).
class LaporanTransaksiScreen extends StatefulWidget {
  /// Notifier sekali-pakai untuk membuka langsung sub-tab tertentu (mis. tab 1 =
  /// `Report Sesi / Tutup Kas` dari tombol `Riwayat Kas` di Kasir) meskipun
  /// `LaporanTransaksiScreen` sudah hidup di dalam `IndexedStack` Multi-Tab Workspace.
  static final ValueNotifier<int?> tabTujuanNotifier = ValueNotifier<int?>(null);

  /// Indeks sub-tab laporan transaksi yang langsung dibuka saat layar tampil.
  final int tabAwal;

  const LaporanTransaksiScreen({super.key, this.tabAwal = 0});

  @override
  State<LaporanTransaksiScreen> createState() => _LaporanTransaksiScreenState();
}

class _LaporanTransaksiScreenState extends State<LaporanTransaksiScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  Map<String, dynamic>? _statistik;
  bool _statistikDariCache = false;
  final _orderKey = GlobalKey<_TabOrderState>();
  final _sesiKey = GlobalKey<_TabSesiState>();
  final _transaksiKasirKey = GlobalKey<_TabTransaksiPerKasirState>();
  final _paymentKey = GlobalKey<_TabPaymentState>();
  final _penjualanKasirKey = GlobalKey<_TabPenjualanKasirState>();
  final _penerimaanKasirKey = GlobalKey<_TabPenerimaanKasirState>();
  final _rincianProdukKey = GlobalKey<_TabRincianProdukState>();
  final Map<int, DynamicReportModel> _reportModels = {};
  bool _menyiapkanLaporan = false;

  @override
  void initState() {
    super.initState();
    final jumlahTab = NavigasiLaporanTransaksi.jenisLaporan.length;
    _tab = TabController(
      length: jumlahTab,
      vsync: this,
      initialIndex: (LaporanTransaksiScreen.tabTujuanNotifier.value ?? widget.tabAwal)
          .clamp(0, math.max(0, jumlahTab - 1)),
    );
    LaporanTransaksiScreen.tabTujuanNotifier.value = null;
    LaporanTransaksiScreen.tabTujuanNotifier.addListener(_tanganiTabTujuan);
    _tab.addListener(() {
      if (!_tab.indexIsChanging && mounted) setStateIfMounted(() {});
    });
    _muatStatistik();
  }

  void _tanganiTabTujuan() {
    final target = LaporanTransaksiScreen.tabTujuanNotifier.value;
    if (target == null) return;
    LaporanTransaksiScreen.tabTujuanNotifier.value = null;
    if (!mounted) return;
    final int idx = target.clamp(0, math.max<int>(0, _tab.length - 1));
    if (_tab.index != idx) {
      _tab.animateTo(idx);
    }
  }

  @override
  void dispose() {
    LaporanTransaksiScreen.tabTujuanNotifier.removeListener(_tanganiTabTujuan);
    _tab.dispose();
    super.dispose();
  }

  Future<void> _muatStatistik() async {
    try {
      final hasil = await MasterOffline.objekDenganCache(
          'transaksi_statistik', const {}, 'transaksi_statistik');
      if (mounted) {
        setStateIfMounted(() {
          _statistik = hasil;
          _statistikDariCache = hasil['offline'] == true;
        });
      }
    } catch (_) {
      // dasbor KPI gagal muat bukan blocker utk 3 tab laporan di bawahnya.
    }
  }

  Future<DynamicReportData> _reportDataAktif({String? format}) async {
    switch (_tab.index) {
      case 0:
        return _orderKey.currentState!._reportData();
      case 1:
        return _sesiKey.currentState!._reportData();
      case 2:
        return _transaksiKasirKey.currentState!._reportData();
      case 3:
        return _paymentKey.currentState!._reportData();
      case 4:
        return _penjualanKasirKey.currentState!._reportData();
      case 5:
        return _penerimaanKasirKey.currentState!
            ._reportData(rinci: format == 'excel');
      default:
        return _rincianProdukKey.currentState!._reportData();
    }
  }

  Future<void> _aturAtauPreview({required bool preview}) async {
    setStateIfMounted(() => _menyiapkanLaporan = true);
    try {
      final data = await _reportDataAktif();
      if (!mounted) return;
      final model = await DynamicReportDesigner.show(context,
          data: data,
          initial: _reportModels[_tab.index],
          initialTab: preview ? 0 : 1);
      if (model != null) {
        setStateIfMounted(() => _reportModels[_tab.index] = model);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal menyiapkan laporan: $e')));
      }
    } finally {
      setStateIfMounted(() => _menyiapkanLaporan = false);
    }
  }

  Future<void> _eksporDinamis(String format) async {
    setStateIfMounted(() => _menyiapkanLaporan = true);
    try {
      final data = await _reportDataAktif(format: format);
      if (!mounted) return;
      // Excel Penerimaan per Kasir (tab 5) memakai kolom rincian per nota, dan
      // Rincian Produk (tab 6) saat diekspor harus menyertakan seluruh kolom rincian bawaan
      // (waktu, nota, kasir, metode, kode, produk, qty, harga, diskon, total) agar kolom
      // penting tidak hilang akibat model custom lama yang kolomnya tersimpan sebagian.
      final rincianPenerimaanExcel = _tab.index == 5 && format == 'excel';
      final rincianProdukExcel = _tab.index == 6 && format == 'excel';
      final DynamicReportModel model;
      if (rincianPenerimaanExcel || rincianProdukExcel) {
        model = DynamicReportModel.fromData(data);
      } else {
        model = _reportModels[_tab.index] ?? DynamicReportModel.fromData(data);
        _reportModels[_tab.index] = model;
      }
      final slug = data.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-|-$'), '');
      if (format == 'pdf') {
        if (!mounted) return;
        await DynamicReportDesigner.exportPdf(
            data, model, '$slug.pdf', context: context);
      } else if (format == 'excel') {
        await DynamicReportDesigner.exportExcel(
            context, data, model, '$slug.xlsx');
      } else {
        await DynamicReportDesigner.exportWord(
            context, data, model, '$slug.doc');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengekspor: $e')));
      }
    } finally {
      setStateIfMounted(() => _menyiapkanLaporan = false);
    }
  }

  Widget _toolbarLaporanDinamis() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
        child: Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            OutlinedButton.icon(
              onPressed: _menyiapkanLaporan
                  ? null
                  : () => _aturAtauPreview(preview: true),
              icon: const Icon(Icons.preview_outlined),
              label: const Text('Preview'),
            ),
            OutlinedButton.icon(
              onPressed: _menyiapkanLaporan
                  ? null
                  : () => _aturAtauPreview(preview: false),
              icon: const Icon(Icons.tune_outlined),
              label: const Text('Atur Model'),
            ),
            OutlinedButton.icon(
              onPressed:
                  _menyiapkanLaporan ? null : () => _eksporDinamis('pdf'),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('PDF'),
            ),
            OutlinedButton.icon(
              onPressed:
                  _menyiapkanLaporan ? null : () => _eksporDinamis('excel'),
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Excel'),
            ),
            OutlinedButton.icon(
              onPressed:
                  _menyiapkanLaporan ? null : () => _eksporDinamis('word'),
              icon: const Icon(Icons.description_outlined),
              label: const Text('Word'),
            ),
            if (_menyiapkanLaporan)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.laporanTransaksi,
      judul: 'Laporan Transaksi',
      subjudul: 'Analitik order, sesi kas, dan metode pembayaran',
      scrollable: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NavigasiLaporanTransaksi(controller: _tab),
          _toolbarLaporanDinamis(),
          // Angka rupiah KPI dari salinan tersimpan wajib dinyatakan terang-
          // terangan (aturan laporan ber-cache).
          PenandaDataTersimpan(tampil: _statistikDariCache),
          Expanded(
            child: TabBarView(controller: _tab, children: [
              _TabOrder(key: _orderKey, statistik: _statistik),
              _TabSesi(key: _sesiKey, statistik: _statistik),
              _TabTransaksiPerKasir(
                  key: _transaksiKasirKey, statistik: _statistik),
              _TabPayment(key: _paymentKey, statistik: _statistik),
              _TabPenjualanKasir(
                  key: _penjualanKasirKey, statistik: _statistik),
              _TabPenerimaanKasir(
                  key: _penerimaanKasirKey, statistik: _statistik),
              _TabRincianProduk(key: _rincianProdukKey, statistik: _statistik),
              const TabLaporanTokoQu(),
            ]),
          ),
        ],
      ),
    );
  }
}

class _AnalitikLaporanFooter extends StatelessWidget {
  final Map<String, dynamic>? statistik;

  const _AnalitikLaporanFooter({required this.statistik});

  @override
  Widget build(BuildContext context) {
    if (statistik == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 24, 12, 4),
          child: Row(
            children: [
              Icon(Icons.analytics_outlined, size: 18),
              SizedBox(width: 7),
              Text('Grafik & Ringkasan Analitik',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
        ),
        _KartuStatistikTransaksi(statistik: statistik!),
        _VisualisasiLaporanTransaksi(statistik: statistik!),
      ],
    );
  }
}

class _KartuStatistikTransaksi extends StatelessWidget {
  final Map<String, dynamic> statistik;
  const _KartuStatistikTransaksi({required this.statistik});

  @override
  Widget build(BuildContext context) {
    final kartu = <(String, String, Color, String)>[
      (
        'Transaksi Hari Ini',
        '${statistik['trxHariIni'] ?? 0}',
        const Color(0xFF1E3A5F),
        'Jumlah transaksi yang tercatat sejak pukul 00.00 hari ini.'
      ),
      (
        'Omzet Hari Ini',
        _formatRupiah.format(statistik['omzetHariIni'] ?? 0),
        const Color(0xFF2E7D32),
        'Akumulasi nilai transaksi yang tercatat hari ini.'
      ),
      (
        'Transaksi 30 Hari',
        '${statistik['trx30Hari'] ?? 0}',
        const Color(0xFF0284C7),
        'Jumlah transaksi selama 30 hari terakhir.'
      ),
      (
        'Omzet 30 Hari',
        _formatRupiah.format(statistik['omzet30Hari'] ?? 0),
        const Color(0xFFC0563D),
        'Akumulasi nilai transaksi selama 30 hari terakhir.'
      ),
    ];
    final byKasir =
        ((statistik['byKasir'] as List?) ?? []).cast<Map<String, dynamic>>();
    final byMesin =
        ((statistik['byMesin'] as List?) ?? []).cast<Map<String, dynamic>>();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, batas) {
              final kolom =
                  batas.maxWidth >= 900 ? 4 : (batas.maxWidth >= 480 ? 2 : 1);
              final lebar = (batas.maxWidth - (8 * (kolom - 1))) / kolom;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < kartu.length; i++)
                    Builder(builder: (context) {
                      final (label, nilai, warna, keterangan) = kartu[i];
                      return SizedBox(
                        width: lebar,
                        height: 84,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => _tampilkanRincianAngka(context,
                              judul: label,
                              nilai: nilai,
                              keterangan: keterangan,
                              rincian: {
                                'Periode': label.contains('30 Hari')
                                    ? '30 hari terakhir'
                                    : 'Hari ini',
                                'Sumber': 'Transaksi toko aktif',
                              }),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: warna.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: warna.withValues(alpha: 0.25)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(nilai,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        decoration: TextDecoration.underline,
                                        decorationStyle:
                                            TextDecorationStyle.dotted,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                        color: warna)),
                                Text(label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondaryOf(
                                            context))),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              );
            },
          ),
          if (byKasir.isNotEmpty || byMesin.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LayoutBuilder(
                builder: (context, batas) {
                  final panels = <Widget>[
                    if (byKasir.isNotEmpty)
                      _panelPeringkat(
                          context, 'Omzet per Kasir (30 hari)', byKasir),
                    if (byMesin.isNotEmpty)
                      _panelPeringkat(
                          context, 'Omzet per Mesin (30 hari)', byMesin),
                  ];
                  if (batas.maxWidth >= 700 && panels.length > 1) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: panels[0]),
                        const SizedBox(width: 8),
                        Expanded(child: panels[1]),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      for (var i = 0; i < panels.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        panels[i],
                      ],
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _panelPeringkat(
      BuildContext context, String judul, List<Map<String, dynamic>> data) {
    final maksNilai = data
        .map((e) => (e['nilai'] as num).toDouble())
        .reduce((a, b) => a > b ? a : b);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(judul,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            const SizedBox(height: 6),
            ...data.take(5).map((e) {
              final nilai = (e['nilai'] as num).toDouble();
              final nilaiTampil = _formatRupiah.format(nilai);
              return InkWell(
                onTap: () => _tampilkanRincianAngka(context,
                    judul: '$judul · ${e['label']}',
                    nilai: nilaiTampil,
                    keterangan: 'Kontribusi dalam periode 30 hari terakhir.'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text('${e['label']}',
                                style: const TextStyle(fontSize: 11))),
                        Text(nilaiTampil,
                            style: const TextStyle(
                                fontSize: 10, fontWeight: FontWeight.w700)),
                      ]),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: maksNilai > 0 ? nilai / maksNilai : 0,
                          minHeight: 6,
                          backgroundColor: AppColors.borderOf(context),
                          color: const Color(0xFF1E3A5F),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _VisualisasiLaporanTransaksi extends StatelessWidget {
  final Map<String, dynamic> statistik;

  const _VisualisasiLaporanTransaksi({required this.statistik});

  List<Map<String, dynamic>> _daftar(String key) =>
      ((statistik[key] as List?) ?? []).cast<Map<String, dynamic>>();

  @override
  Widget build(BuildContext context) {
    final tren = _daftar('trenHarian');
    final metode = _daftar('byMetode');
    final radar = _daftar('radarKasir');
    if (tren.isEmpty && metode.isEmpty && radar.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: LayoutBuilder(
        builder: (context, batas) {
          final jumlahGrafik = (tren.isNotEmpty ? 2 : 0) +
              (metode.isNotEmpty ? 1 : 0) +
              (radar.isNotEmpty ? 1 : 0);
          final kolom = batas.maxWidth >= 1180
              ? jumlahGrafik.clamp(1, 4)
              : (batas.maxWidth >= 680 ? 2 : 1);
          final lebar = (batas.maxWidth - (8 * (kolom - 1))) / kolom;
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (tren.isNotEmpty)
                _kartuGrafik(
                  context,
                  judul: 'Tren Omzet & Transaksi',
                  subjudul: '30 hari terakhir',
                  lebar: lebar,
                  painter: _TrendLaporanPainter(tren, AppColors.primary),
                  nilaiUtama: _formatRupiah.format(tren.fold<double>(0,
                      (v, e) => v + ((e['omzet'] as num?)?.toDouble() ?? 0))),
                  rincian: {
                    'Hari dengan transaksi': '${tren.length}',
                    'Total transaksi':
                        '${tren.fold<int>(0, (v, e) => v + ((e['transaksi'] as num?)?.toInt() ?? 0))}',
                  },
                ),
              if (metode.isNotEmpty)
                _kartuGrafik(
                  context,
                  judul: 'Komposisi Pembayaran',
                  subjudul: 'Nilai per metode',
                  lebar: lebar,
                  painter: _DonutLaporanPainter(metode),
                  nilaiUtama: _formatRupiah.format(metode.fold<double>(0,
                      (v, e) => v + ((e['nilai'] as num?)?.toDouble() ?? 0))),
                  rincian: {
                    for (final e in metode.take(8))
                      '${e['label'] ?? '-'} · ${e['transaksi'] ?? 0} trx':
                          _formatRupiah.format(e['nilai'] ?? 0),
                  },
                ),
              if (radar.isNotEmpty)
                _kartuGrafik(
                  context,
                  judul: 'Radar Performa Kasir',
                  subjudul: 'Omzet, transaksi, rata-rata, hari aktif',
                  lebar: lebar,
                  painter: _RadarLaporanPainter(radar),
                  nilaiUtama: '${radar.length} kasir',
                  rincian: {
                    for (final e in radar.take(8))
                      '${e['label'] ?? '-'} · ${e['transaksi'] ?? 0} trx':
                          _formatRupiah.format(e['omzet'] ?? 0),
                  },
                ),
              if (tren.isNotEmpty)
                _kartuGrafik(
                  context,
                  judul: 'Candle Nilai Transaksi',
                  subjudul: 'Open, high, low, close harian',
                  lebar: lebar,
                  painter: _CandleLaporanPainter(tren),
                  nilaiUtama: '${tren.length} hari',
                  rincian: {
                    'Nilai tertinggi': _formatRupiah.format(tren.fold<double>(
                        0,
                        (v, e) => v > ((e['high'] as num?)?.toDouble() ?? 0)
                            ? v
                            : ((e['high'] as num?)?.toDouble() ?? 0))),
                    'Keterangan': 'Hijau: close ≥ open; merah: close < open',
                  },
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _kartuGrafik(
    BuildContext context, {
    required String judul,
    required String subjudul,
    required double lebar,
    required CustomPainter painter,
    required String nilaiUtama,
    required Map<String, String> rincian,
  }) {
    return SizedBox(
      width: lebar,
      height: 224,
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _tampilkanRincianAngka(context,
              judul: judul,
              nilai: nilaiUtama,
              keterangan: subjudul,
              rincian: rincian),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(judul,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w800)),
                Text(subjudul,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10,
                        color: AppColors.textSecondaryOf(context))),
                const SizedBox(height: 8),
                Expanded(
                  child: CustomPaint(
                    painter: painter,
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrendLaporanPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  final Color warna;
  _TrendLaporanPainter(this.data, this.warna);

  @override
  void paint(Canvas canvas, Size size) {
    final nilai =
        data.map((e) => (e['omzet'] as num?)?.toDouble() ?? 0).toList();
    final maks = nilai.fold<double>(0, (a, b) => a > b ? a : b);
    final grid = Paint()
      ..color = Colors.grey.withValues(alpha: .18)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (nilai.isEmpty || maks <= 0) return;
    final path = Path();
    for (var i = 0; i < nilai.length; i++) {
      final x = nilai.length == 1
          ? size.width / 2
          : size.width * i / (nilai.length - 1);
      final y = size.height - (nilai[i] / maks * (size.height - 8)) - 4;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      canvas.drawCircle(Offset(x, y), 2.4, Paint()..color = warna);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = warna
          ..strokeWidth = 2.2
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _TrendLaporanPainter oldDelegate) =>
      oldDelegate.data != data;
}

class _DonutLaporanPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  _DonutLaporanPainter(this.data);
  static const warna = [
    Color(0xFF1E3A5F),
    Color(0xFF0284C7),
    Color(0xFF2E7D32),
    Color(0xFFC0563D),
    Color(0xFF7C3AED),
    Color(0xFFD97706)
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final total = data.fold<double>(
        0, (v, e) => v + ((e['nilai'] as num?)?.toDouble() ?? 0));
    if (total <= 0) return;
    final radius = size.shortestSide * .36;
    final rect = Rect.fromCircle(
        center: Offset(size.width / 2, size.height / 2), radius: radius);
    var mulai = -1.5708;
    for (var i = 0; i < data.length; i++) {
      final sudut =
          (((data[i]['nilai'] as num?)?.toDouble() ?? 0) / total) * 6.28318;
      canvas.drawArc(
          rect,
          mulai,
          sudut,
          false,
          Paint()
            ..color = warna[i % warna.length]
            ..style = PaintingStyle.stroke
            ..strokeWidth = radius * .42);
      mulai += sudut;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutLaporanPainter oldDelegate) =>
      oldDelegate.data != data;
}

class _RadarLaporanPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  _RadarLaporanPainter(this.data);

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    final axes = 4;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * .38;
    final grid = Paint()
      ..color = Colors.grey.withValues(alpha: .22)
      ..style = PaintingStyle.stroke;
    for (var level = 1; level <= 4; level++) {
      final p = Path();
      for (var i = 0; i < axes; i++) {
        final a = -1.5708 + (6.28318 * i / axes);
        final point = center +
            Offset(math.cos(a), math.sin(a)) * radius * level.toDouble() / 4;
        if (i == 0) {
          p.moveTo(point.dx, point.dy);
        } else {
          p.lineTo(point.dx, point.dy);
        }
      }
      p.close();
      canvas.drawPath(p, grid);
    }
    final maxTrx = data.fold<double>(
        1,
        (v, e) => v > ((e['transaksi'] as num?)?.toDouble() ?? 0)
            ? v
            : ((e['transaksi'] as num?)?.toDouble() ?? 0));
    final maxOmzet = data.fold<double>(
        1,
        (v, e) => v > ((e['omzet'] as num?)?.toDouble() ?? 0)
            ? v
            : ((e['omzet'] as num?)?.toDouble() ?? 0));
    final maxAvg = data.fold<double>(
        1,
        (v, e) => v > ((e['rataRata'] as num?)?.toDouble() ?? 0)
            ? v
            : ((e['rataRata'] as num?)?.toDouble() ?? 0));
    final e = data.first;
    final values = <double>[
      ((e['transaksi'] as num?)?.toDouble() ?? 0) / maxTrx,
      ((e['omzet'] as num?)?.toDouble() ?? 0) / maxOmzet,
      ((e['rataRata'] as num?)?.toDouble() ?? 0) / maxAvg,
      (((e['hariAktif'] as num?)?.toDouble() ?? 0) / 30)
          .clamp(0.0, 1.0)
          .toDouble()
    ];
    final p = Path();
    for (var i = 0; i < axes; i++) {
      final a = -1.5708 + (6.28318 * i / axes);
      final point =
          center + Offset(math.cos(a), math.sin(a)) * radius * values[i];
      if (i == 0) {
        p.moveTo(point.dx, point.dy);
      } else {
        p.lineTo(point.dx, point.dy);
      }
    }
    p.close();
    canvas.drawPath(
        p,
        Paint()
          ..color = const Color(0xFF0284C7).withValues(alpha: .22)
          ..style = PaintingStyle.fill);
    canvas.drawPath(
        p,
        Paint()
          ..color = const Color(0xFF0284C7)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _RadarLaporanPainter oldDelegate) =>
      oldDelegate.data != data;
}

class _CandleLaporanPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  _CandleLaporanPainter(this.data);

  @override
  void paint(Canvas canvas, Size size) {
    final visible = data.length > 16 ? data.sublist(data.length - 16) : data;
    final maks = visible.fold<double>(
        1,
        (v, e) => v > ((e['high'] as num?)?.toDouble() ?? 0)
            ? v
            : ((e['high'] as num?)?.toDouble() ?? 0));
    if (visible.isEmpty) return;
    final slot = size.width / visible.length;
    for (var i = 0; i < visible.length; i++) {
      final e = visible[i];
      final open = (e['open'] as num?)?.toDouble() ?? 0;
      final close = (e['close'] as num?)?.toDouble() ?? 0;
      final high = (e['high'] as num?)?.toDouble() ?? 0;
      final low = (e['low'] as num?)?.toDouble() ?? 0;
      final color =
          close >= open ? const Color(0xFF2E7D32) : const Color(0xFFC62828);
      double y(double value) =>
          size.height - (value / maks * (size.height - 8)) - 4;
      final x = slot * i + slot / 2;
      canvas.drawLine(
          Offset(x, y(high)),
          Offset(x, y(low)),
          Paint()
            ..color = color
            ..strokeWidth = 1.3);
      final top = y(open > close ? open : close);
      final bottom = y(open > close ? close : open);
      canvas.drawRect(
          Rect.fromLTRB(x - slot * .24, top, x + slot * .24,
              bottom == top ? bottom + 2 : bottom),
          Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _CandleLaporanPainter oldDelegate) =>
      oldDelegate.data != data;
}

/// Bar filter tanggal (+opsional kata kunci pembeli) dipakai oleh ke-3 tab.
class _FilterTanggal extends StatelessWidget {
  final DateTime? mulai;
  final DateTime? sampai;
  final bool pakaiCariPembeli;
  final ValueChanged<DateTime?> onMulaiBerubah;
  final ValueChanged<DateTime?> onSampaiBerubah;
  final ValueChanged<String>? onCariPembeli;
  final VoidCallback onTerapkan;

  const _FilterTanggal({
    required this.mulai,
    required this.sampai,
    required this.onMulaiBerubah,
    required this.onSampaiBerubah,
    required this.onTerapkan,
    this.pakaiCariPembeli = false,
    this.onCariPembeli,
  });

  Future<void> _pilihTanggal(BuildContext context, DateTime? awal,
      ValueChanged<DateTime?> onBerubah) async {
    final d = await showDatePicker(
      context: context,
      initialDate: awal ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (d != null) onBerubah(d);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _pilihTanggal(context, mulai, onMulaiBerubah),
                  child: Text(mulai == null
                      ? 'Dari Tanggal'
                      : _formatTanggalServer.format(mulai!)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _pilihTanggal(context, sampai, onSampaiBerubah),
                  child: Text(sampai == null
                      ? 'Sampai Tanggal'
                      : _formatTanggalServer.format(sampai!)),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                  onPressed: onTerapkan, child: const Text('Terapkan')),
            ],
          ),
          if (pakaiCariPembeli)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: AppSearchField(
                hintText: 'Cari nama pembeli...',
                debounce: const Duration(milliseconds: 450),
                onChanged: onCariPembeli ?? (_) {},
              ),
            ),
        ],
      ),
    );
  }
}

Widget _kartuStatusMuat(
    {required bool memuat, String? error, required VoidCallback onCoba}) {
  if (memuat) {
    return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()));
  }
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 40, color: Colors.red),
          const SizedBox(height: 8),
          Text(error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: onCoba, child: const Text('Coba Lagi')),
        ],
      ),
    ),
  );
}

class _TabOrder extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabOrder({super.key, required this.statistik});
  @override
  State<_TabOrder> createState() => _TabOrderState();
}

class _TabOrderState extends State<_TabOrder> with JejakGalat {
  static const _pageSize = 15;
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  int _halaman = 1;
  int _total = 0;
  DateTime? _mulai;
  DateTime? _sampai;
  String _cariPembeli = '';

  /// Diff emisi "baca lokal dulu" -- menggerakkan kilau baris (termasuk order
  /// baru/berubah yang dicatat kasir lain).
  final DiffDaftarLokal _diff = DiffDaftarLokal();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      // BACA LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot terakhir
      // tampil seketika sehingga laporan yang PERNAH dibuka tetap terlihat saat
      // OFFLINE; hasil server menyusul + diff utk kilau baris.
      //
      // Kunci cache memuat SELURUH parameter yang mengubah isi laporan
      // (periode + kata kunci pembeli) -- salah kunci berarti hasil periode A
      // menimpa periode B. Nomor halaman sengaja TIDAK ikut: daftarCacheDulu
      // me-MERGE per baris, jadi halaman lain yang pernah diunduh tetap
      // tersimpan di kunci yang sama.
      await MasterOffline.daftarCacheDulu(
        'laporan_order_list',
        {
          if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
          if (_sampai != null)
            'tglSampai': _formatTanggalServer.format(_sampai!),
          if (_cariPembeli.isNotEmpty) 'cariPembeli': _cariPembeli,
          'includePembayaran': true,
          'includeSplitPembayaran': true,
          'sertakanPembayaran': true,
          'withPayments': true,
          'page': _halaman,
          'pageSize': _pageSize,
        },
        'master:laporan_order:'
            '${_mulai == null ? 'awal' : _formatTanggalServer.format(_mulai!)}_'
            '${_sampai == null ? 'kini' : _formatTanggalServer.format(_sampai!)}:'
            '${_cariPembeli.isEmpty ? 'semua' : _cariPembeli}',
        // Baris order tidak selalu ber-kolom 'id' -- identitasnya idTransaksi.
        kolomKunci: 'idTransaksi',
        onData: (hasil) {
          if (!mounted) return;
          setStateIfMounted(() {
            _data = _diff.terapkan(hasil);
            // Total server hanya sahih pada emisi SERVER; emisi lokal jatuh ke
            // jumlah baris yang ada supaya paginasi tidak menampilkan nol.
            _total = _diff.total ?? _data.length;
          });
        },
      );
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pindah(int h) async {
    setStateIfMounted(() => _halaman = h);
    await _muat();
  }

  Future<void> _terapkan() async {
    setStateIfMounted(() => _halaman = 1);
    await _muat();
  }

  int get _totalHalaman =>
      _total <= 0 ? 1 : ((_total + _pageSize - 1) ~/ _pageSize);

  Future<DynamicReportData> _reportData() async {
    final rows = await _ambilSemuaBarisLaporan('laporan_order_list', {
      if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
      if (_sampai != null) 'tglSampai': _formatTanggalServer.format(_sampai!),
      if (_cariPembeli.isNotEmpty) 'cariPembeli': _cariPembeli,
      'includePembayaran': true,
      'includeSplitPembayaran': true,
    });
    return DynamicReportData(
      title: 'Report Order',
      subtitle: 'Daftar transaksi order sesuai filter aktif',
      columns: const [
        DynamicReportColumn('waktuTampil', 'Waktu'),
        DynamicReportColumn('nomorNota', 'Nota'),
        DynamicReportColumn('pembeli', 'Pembeli'),
        DynamicReportColumn('kasir', 'Kasir'),
        DynamicReportColumn('namaMesin', 'Mesin'),
        DynamicReportColumn('metodeTampil', 'Metode'),
        DynamicReportColumn('qty', 'Qty', numeric: true),
        DynamicReportColumn('totalDiskon', 'Diskon', numeric: true),
        DynamicReportColumn('pajak', 'Pajak', numeric: true),
        DynamicReportColumn('totalBiaya', 'Total', numeric: true),
      ],
      rows: rows
          .map((row) => {
                ...row,
                'waktuTampil': _formatWaktu(row['waktu']),
                'metodeTampil': StrukScreen.labelPembayaran(row),
              })
          .toList(),
    );
  }

  Future<void> _lihatDetail(Map<String, dynamic> row) async {
    try {
      final hasil = await ApiClient.instance
          .aksi('detail_transaksi', {'id': row['idTransaksi']});
      final items =
          ((hasil['item'] as List?) ?? []).cast<Map<String, dynamic>>();
      final pajakHeader = (row['pajak'] as num?)?.toDouble() ?? 0;
      final diskonHeader = (row['totalDiskon'] as num?)?.toDouble() ?? 0;
      final subtotalPerBaris = items
          .map((i) =>
              (i['harga'] as num).toDouble() * (i['qty'] as num).toDouble() -
              ((i['diskon'] as num?) ?? 0).toDouble())
          .toList();
      final totalSubtotal = subtotalPerBaris.fold<double>(0, (s, v) => s + v);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('Detail ${hasil['kode'] ?? ''}'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _chipRingkasan(
                        'Metode',
                        StrukScreen.labelPembayaran(hasil, row),
                        AppColors.primary),
                    _chipRingkasan('Diskon', _formatRupiah.format(diskonHeader),
                        Colors.orange),
                    _chipRingkasan('Pajak', _formatRupiah.format(pajakHeader),
                        Colors.blueGrey),
                    _chipRingkasan(
                        'Bayar',
                        _formatRupiah.format(hasil['totalBiaya'] ?? 0),
                        const Color(0xFF2E7D32)),
                  ]),
                  const Divider(),
                  ...List.generate(items.length, (idx) {
                    final i = items[idx];
                    final subtotal = subtotalPerBaris[idx];
                    final pajakBaris = totalSubtotal > 0
                        ? pajakHeader * (subtotal / totalSubtotal)
                        : 0.0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              '${i['nama']} x${(i['qty'] as num).toStringAsFixed(0)}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            'Harga ${_formatRupiah.format(i['harga'])} - Diskon ${_formatRupiah.format(i['diskon'] ?? 0)} - Pajak ${_formatRupiah.format(pajakBaris)} - Subtotal ${_formatRupiah.format(subtotal)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondaryOf(context),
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
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Tutup'))
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        snackbarGalat(context, e);
      }
    }
  }

  Widget _chipRingkasan(String label, String nilai, Color warna) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
          color: warna.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8)),
      child: Text('$label: $nilai',
          style: TextStyle(
              color: warna, fontWeight: FontWeight.w600, fontSize: 12)),
    );
  }

  Widget _tabelOrder() {
    return AppDataTable(
      minWidth: 980,
      emptyText: 'Belum ada order pada rentang ini.',
      columns: const [
        AppTableColumn('Nota', flex: 4),
        AppTableColumn('Waktu', flex: 2),
        AppTableColumn('Pembeli', flex: 2),
        AppTableColumn('Kasir / Mesin', flex: 2),
        AppTableColumn('Metode', flex: 2),
        AppTableColumn('Total', flex: 2, align: TextAlign.right),
        AppTableColumn('Aksi', width: 74, align: TextAlign.center),
      ],
      rows: _data.map((row) {
        final kasir = '${row['kasir'] ?? '-'}';
        final mesin = '${row['namaMesin'] ?? ''}'.trim();
        final kasirMesin = mesin.isEmpty ? kasir : '$kasir / $mesin';
        return AppTableRowData(
          onTap: () => _lihatDetail(row),
          cells: [
            AppTableCell(
              flex: 4,
              child: KilauBaris(
                kunci: MasterOffline.kunciBaris(row, 'idTransaksi'),
                idBaru: _diff.idBaru,
                idBerubah: _diff.idBerubah,
                child: Text(
                  '${row['nomorNota'] ?? '-'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            AppTableCell.text(_formatWaktu(row['waktu']), flex: 2),
            AppTableCell.text('${row['pembeli'] ?? 'Umum'}', flex: 2),
            AppTableCell.text(kasirMesin, flex: 2),
            AppTableCell(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusPill(
                  label: StrukScreen.labelPembayaran(row),
                  warna: AppColors.primary,
                ),
              ),
            ),
            AppTableCell(
              flex: 2,
              align: TextAlign.right,
              child: _angkaLaporan(context,
                  label: 'Total transaksi ${row['nomorNota'] ?? '-'}',
                  nilai: _formatRupiah.format(row['totalBiaya'] ?? 0),
                  keterangan:
                      'Klik baris atau ikon mata untuk melihat produk penyusun transaksi.',
                  rincian: {
                    'Waktu': _formatWaktu(row['waktu']),
                    'Kasir': kasirMesin,
                    'Metode': StrukScreen.labelPembayaran(row),
                  },
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w800)),
            ),
            AppTableCell(
              width: 74,
              align: TextAlign.center,
              child: Tooltip(
                message: 'Detail transaksi',
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                  onPressed: () => _lihatDetail(row),
                ),
              ),
            ),
          ],
        );
      }).toList(),
      pagination: AppTablePagination(
        halaman: _halaman,
        totalHalaman: _totalHalaman,
        totalData: _total,
        labelData: 'transaksi',
        onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
        onBerikutnya:
            _halaman < _totalHalaman ? () => _pindah(_halaman + 1) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          _FilterTanggal(
            mulai: _mulai,
            sampai: _sampai,
            pakaiCariPembeli: true,
            onMulaiBerubah: (d) => setStateIfMounted(() => _mulai = d),
            onSampaiBerubah: (d) => setStateIfMounted(() => _sampai = d),
            onCariPembeli: (v) {
              _cariPembeli = v;
              _terapkan();
            },
            onTerapkan: _terapkan,
          ),
          if (_memuat || _error != null)
            _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _tabelOrder(),
            ),
          _AnalitikLaporanFooter(statistik: widget.statistik),
        ],
      ),
    );
  }
}

class _TabSesi extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabSesi({super.key, required this.statistik});
  @override
  State<_TabSesi> createState() => _TabSesiState();
}

class _TabSesiState extends State<_TabSesi> with JejakGalat {
  static const _pageSize = 15;
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  int _halaman = 1;
  int _total = 0;
  DateTime? _mulai;
  DateTime? _sampai;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('laporan_sesi_list', {
        if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
        if (_sampai != null) 'tglSampai': _formatTanggalServer.format(_sampai!),
        'page': _halaman,
        'pageSize': _pageSize,
      });
      setStateIfMounted(() {
        _data = ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        _total = (hasil['total'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pindah(int h) async {
    setStateIfMounted(() => _halaman = h);
    await _muat();
  }

  Future<void> _terapkan() async {
    setStateIfMounted(() => _halaman = 1);
    await _muat();
  }

  int get _totalHalaman =>
      _total <= 0 ? 1 : ((_total + _pageSize - 1) ~/ _pageSize);

  Future<DynamicReportData> _reportData() async {
    final rows = await _ambilSemuaBarisLaporan('laporan_sesi_list', {
      if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
      if (_sampai != null) 'tglSampai': _formatTanggalServer.format(_sampai!),
    });
    return DynamicReportData(
      title: 'Report Sesi Kasir',
      subtitle: 'Sesi kasir sesuai periode yang dipilih',
      columns: const [
        DynamicReportColumn('sesiKode', 'Kode Sesi'),
        DynamicReportColumn('kasir', 'Kasir'),
        DynamicReportColumn('waktuBukaTampil', 'Waktu Buka'),
        DynamicReportColumn('waktuTutupTampil', 'Waktu Tutup'),
        DynamicReportColumn('status', 'Status'),
        DynamicReportColumn('modalAwal', 'Modal Awal', numeric: true),
        DynamicReportColumn('totalTunai', 'Tunai', numeric: true),
        DynamicReportColumn('totalNonTunai', 'Non Tunai', numeric: true),
        DynamicReportColumn('saldoAkhir', 'Saldo Akhir', numeric: true),
      ],
      rows: rows
          .map((row) => {
                ...row,
                'waktuBukaTampil': _formatWaktu(row['waktuBuka']),
                'waktuTutupTampil': _formatWaktu(row['waktuTutup']),
              })
          .toList(),
    );
  }

  void _cetakLaporanTutupKas(Map<String, dynamic> row,
      {bool shiftBerjalan = false}) {
    final Map<String, dynamic> laporan;
    if (row['laporanTutupKas'] is Map) {
      laporan = Map<String, dynamic>.from(row['laporanTutupKas'] as Map);
    } else {
      laporan = <String, dynamic>{
        'namaToko': Sesi.instance.tokoNama.isNotEmpty
            ? Sesi.instance.tokoNama
            : 'Toko Al-Bahjah',
        'namaKasir': row['kasir'] ?? row['kasirNama'] ?? '-',
        'waktuBuka': _formatWaktu(row['waktuBuka']),
        'waktuTutup': shiftBerjalan
            ? DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now())
            : _formatWaktu(row['waktuTutup']),
        'modalAwal': row['modalAwal'] ?? 0,
        'penjualanTunai': row['totalTunai'] ?? 0,
        'penjualanNonTunai': row['totalNonTunai'] ?? 0,
        'kasSeharusnya': ((row['modalAwal'] as num?) ?? 0) +
            ((row['totalTunai'] as num?) ?? 0),
        'jumlahKasTunai': row['saldoAkhir'] ?? 0,
        'selisih': row['selisih'] ?? 0,
        'returPenjualan': row['returPenjualan'] ?? 0,
        'biaya': row['biaya'] ?? 0,
        'jumlahBiaya': row['jumlahBiaya'] ?? 0,
        'piutang': row['piutang'] ?? 0,
        'jumlahTransaksiPiutang': row['jumlahTransaksiPiutang'] ?? 0,
        'jumlahTransaksi': row['jumlahTransaksi'] ?? 0,
        'totalTransaksi': row['totalTransaksi'] ??
            (((row['totalTunai'] as num?) ?? 0) +
                ((row['totalNonTunai'] as num?) ?? 0)),
        'metodePembayaran': row['metodePembayaran'] ??
            (row['metode'] is List
                ? row['metode']
                : [
                    if (((row['totalTunai'] as num?) ?? 0) > 0)
                      {
                        'nama': 'Tunai',
                        'penerimaan': row['totalTunai'],
                        'retur': 0,
                        'total': row['totalTunai'],
                      },
                    if (((row['totalNonTunai'] as num?) ?? 0) > 0)
                      {
                        'nama': 'Non Tunai',
                        'penerimaan': row['totalNonTunai'],
                        'retur': 0,
                        'total': row['totalNonTunai'],
                      },
                  ]),
      };
    }

    showDialog(
      context: context,
      builder: (_) => LaporanTutupKasDialog(
        laporan: laporan,
        shiftBerjalan: shiftBerjalan,
      ),
    );
  }

  Widget _tabelSesi() {
    return AppDataTable(
      minWidth: 980,
      emptyText: 'Belum ada sesi pada rentang ini.',
      columns: const [
        AppTableColumn('Kode Sesi', flex: 3),
        AppTableColumn('Kasir', flex: 2),
        AppTableColumn('Waktu Buka', flex: 2),
        AppTableColumn('Waktu Tutup', flex: 2),
        AppTableColumn('Status', flex: 2),
        AppTableColumn('Saldo Akhir', flex: 2, align: TextAlign.right),
        AppTableColumn('Laporan Tutup Kas', width: 170, align: TextAlign.center),
      ],
      rows: _data.map((row) {
        final tutup = row['status']?.toString().toUpperCase() == 'TUTUP';
        final proyeksi = row['saldoAkhirDikonfirmasi'] != true;
        final labelStatus = proyeksi ? 'Proyeksi' : (tutup ? 'Tutup' : 'Buka');
        final warnaStatus = tutup
            ? AppColors.textSecondaryOf(context)
            : const Color(0xFF2E7D32);
        return AppTableRowData(
          cells: [
            AppTableCell.text(
              '${row['sesiKode'] ?? '-'}',
              flex: 3,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            AppTableCell.text('${row['kasir'] ?? '-'}', flex: 2),
            AppTableCell.text(_formatWaktu(row['waktuBuka']), flex: 2),
            AppTableCell.text(_formatWaktu(row['waktuTutup']), flex: 2),
            AppTableCell(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusPill(label: labelStatus, warna: warnaStatus),
              ),
            ),
            AppTableCell(
              flex: 2,
              align: TextAlign.right,
              child: _angkaLaporan(
                context,
                label: 'Saldo akhir sesi ${row['sesiKode'] ?? '-'}',
                nilai: _formatRupiah.format(row['saldoAkhir'] ?? 0),
                keterangan: proyeksi
                    ? 'Nilai masih berupa proyeksi karena sesi belum dikonfirmasi tutup.'
                    : 'Nilai penutupan sesi yang sudah dikonfirmasi.',
                rincian: {
                  'Kasir': '${row['kasir'] ?? '-'}',
                  'Status': labelStatus,
                  'Waktu buka': _formatWaktu(row['waktuBuka']),
                  'Waktu tutup': _formatWaktu(row['waktuTutup']),
                },
                aksiTambahan: tutup
                    ? OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          _cetakLaporanTutupKas(row);
                        },
                        icon: const Icon(Icons.print, size: 16),
                        label: const Text('Cetak Laporan Tutup Kas'),
                      )
                    : null,
                textAlign: TextAlign.right,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
            ),
            AppTableCell(
              width: 170,
              align: TextAlign.center,
              child: tutup
                  ? FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.print_outlined, size: 16),
                      label: const Text('Lihat & Cetak',
                          style: TextStyle(fontSize: 11.5)),
                      onPressed: () => _cetakLaporanTutupKas(row),
                    )
                  : OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.receipt_long_outlined, size: 16),
                      label: const Text('Shift Berjalan',
                          style: TextStyle(fontSize: 11.5)),
                      onPressed: () =>
                          _cetakLaporanTutupKas(row, shiftBerjalan: true),
                    ),
            ),
          ],
        );
      }).toList(),
      pagination: AppTablePagination(
        halaman: _halaman,
        totalHalaman: _totalHalaman,
        totalData: _total,
        labelData: 'sesi',
        onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
        onBerikutnya:
            _halaman < _totalHalaman ? () => _pindah(_halaman + 1) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          _FilterTanggal(
            mulai: _mulai,
            sampai: _sampai,
            onMulaiBerubah: (d) => setStateIfMounted(() => _mulai = d),
            onSampaiBerubah: (d) => setStateIfMounted(() => _sampai = d),
            onTerapkan: _terapkan,
          ),
          if (_memuat || _error != null)
            _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _tabelSesi(),
            ),
          _AnalitikLaporanFooter(statistik: widget.statistik),
        ],
      ),
    );
  }
}

class _TabTransaksiPerKasir extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabTransaksiPerKasir({super.key, required this.statistik});

  @override
  State<_TabTransaksiPerKasir> createState() => _TabTransaksiPerKasirState();
}

class _TabTransaksiPerKasirState extends State<_TabTransaksiPerKasir>
    with JejakGalat {
  static const _pageSize = 15;
  late DateTime _mulai;
  late DateTime _sampai;
  bool _memuat = true;
  bool _mencetak = false;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  double _totalTransaksi = 0;
  double _totalSelisih = 0;
  int _jumlahTransaksi = 0;
  int _jumlahKasirSudahClosing = 0;
  int _jumlahKasirBelumClosing = 0;
  int _halaman = 1;

  @override
  void initState() {
    super.initState();
    final sekarang = DateTime.now();
    _mulai = DateTime(sekarang.year, sekarang.month, sekarang.day);
    _sampai = _mulai;
    _muat();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi(
        'laporan_transaksi_per_kasir',
        {
          'tglMulai': _formatTanggalServer.format(_mulai),
          'tglSampai': _formatTanggalServer.format(_sampai),
        },
      );
      final data =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      final sudahClosing =
          data.where((row) => row['closingDikonfirmasi'] == true).length;
      final belumClosing = data.length - sudahClosing;
      setStateIfMounted(() {
        _data = data;
        _totalTransaksi = (hasil['totalTransaksi'] as num?)?.toDouble() ?? 0;
        // Jangan percaya angka selisih dari kontrak server lama untuk kasir
        // yang belum closing: kasClosing=0 dahulu dianggap uang fisik nol dan
        // menimbulkan minus semu. Hanya closing terkonfirmasi yang dijumlahkan.
        _totalSelisih = data
            .where((row) => row['closingDikonfirmasi'] == true)
            .fold<double>(
                0,
                (jumlah, row) =>
                    jumlah + ((row['selisih'] as num?)?.toDouble() ?? 0));
        _jumlahTransaksi = (hasil['jumlahTransaksi'] as num?)?.toInt() ?? 0;
        _jumlahKasirSudahClosing = sudahClosing;
        _jumlahKasirBelumClosing = belumClosing;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _terapkan() async {
    setStateIfMounted(() => _halaman = 1);
    await _muat();
  }

  int get _totalHalaman =>
      _data.isEmpty ? 1 : ((_data.length + _pageSize - 1) ~/ _pageSize);

  /// Menghitung rekapan gabungan seluruh kasir pada periode terpilih yang
  /// dikelompokkan per metode pembayaran (contoh: Saldo Santri - SMAIQu,
  /// Saldo Santri - SMPIQu, Tunai, Transfer, Piutang Divisi, dst.).
  List<Map<String, dynamic>> get _rekapMetodeGabunganSemuaKasir {
    final peta = <String, Map<String, dynamic>>{};
    for (final kasir in _data) {
      final daftar = ((kasir['metodePembayaran'] as List?) ?? const [])
          .whereType<Map>();
      for (final m in daftar) {
        final nama = '${m['nama'] ?? '-'}'.trim();
        final kunci = nama.isEmpty ? '-' : nama;
        final jml = (m['jumlahTransaksi'] as num?)?.toInt() ?? 0;
        final tot = (m['total'] as num?)?.toDouble() ?? 0;
        final cur = peta[kunci];
        if (cur == null) {
          peta[kunci] = <String, dynamic>{
            'nama': kunci,
            'jumlahTransaksi': jml,
            'total': tot,
          };
        } else {
          cur['jumlahTransaksi'] = (cur['jumlahTransaksi'] as int) + jml;
          cur['total'] = (cur['total'] as double) + tot;
        }
      }
    }
    final hasil = peta.values.toList()
      ..sort((a, b) => '${a['nama']}'
          .toLowerCase()
          .compareTo('${b['nama']}'.toLowerCase()));
    return hasil;
  }

  Map<String, double> get _rekapTotalGabunganSemuaKasir {
    double modal = 0;
    double tunai = 0;
    double nonTunai = 0;
    double kasSeharusnya = 0;
    double kasClosing = 0;
    for (final k in _data) {
      modal += (k['modalAwal'] as num?)?.toDouble() ?? 0;
      tunai += (k['totalTunai'] as num?)?.toDouble() ?? 0;
      nonTunai += (k['totalNonTunai'] as num?)?.toDouble() ?? 0;
      kasSeharusnya += (k['kasSeharusnya'] as num?)?.toDouble() ?? 0;
      if (k['closingDikonfirmasi'] == true) {
        kasClosing += (k['kasClosing'] as num?)?.toDouble() ?? 0;
      }
    }
    return <String, double>{
      'modalAwal': modal,
      'totalTunai': tunai,
      'totalNonTunai': nonTunai,
      'kasSeharusnya': kasSeharusnya,
      'kasClosing': kasClosing,
    };
  }

  Future<DynamicReportData> _reportData() async {
    final rows = _data.map((row) {
      final closingDikonfirmasi = row['closingDikonfirmasi'] == true;
      final methods = ((row['metodePembayaran'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map((m) =>
              '${m['nama'] ?? '-'}: ${_formatRupiah.format(m['total'] ?? 0)} (${m['jumlahTransaksi'] ?? 0} trx)')
          .join('; ');
      return <String, dynamic>{
        ...row,
        'metodeRingkas': methods,
        'statusClosing':
            closingDikonfirmasi ? 'Sudah closing' : 'Belum closing',
        'kasClosingLaporan': closingDikonfirmasi ? row['kasClosing'] ?? 0 : '',
        'selisihLaporan': closingDikonfirmasi ? row['selisih'] ?? 0 : '',
      };
    }).toList();
    if (_data.isNotEmpty) {
      final rekapMetode = _rekapMetodeGabunganSemuaKasir;
      final rekapAngka = _rekapTotalGabunganSemuaKasir;
      final semuaSudahClosing =
          _jumlahKasirBelumClosing == 0 && _jumlahKasirSudahClosing > 0;
      rows.add(<String, dynamic>{
        'kasir': 'TOTAL GABUNGAN (${_data.length} KASIR)',
        'jumlahSesi': _data.fold<int>(
            0, (s, r) => s + ((r['jumlahSesi'] as num?)?.toInt() ?? 0)),
        'jumlahTransaksi': _jumlahTransaksi,
        'modalAwal': rekapAngka['modalAwal'] ?? 0,
        'metodeRingkas': rekapMetode
            .map((m) =>
                '${m['nama']}: ${_formatRupiah.format(m['total'] ?? 0)} (${m['jumlahTransaksi']} trx)')
            .join('; '),
        'totalTransaksi': _totalTransaksi,
        'totalTunai': rekapAngka['totalTunai'] ?? 0,
        'totalNonTunai': rekapAngka['totalNonTunai'] ?? 0,
        'kasSeharusnya': rekapAngka['kasSeharusnya'] ?? 0,
        'statusClosing': semuaSudahClosing
            ? 'Semua closing'
            : '$_jumlahKasirSudahClosing/${_data.length} closing',
        'kasClosingLaporan':
            semuaSudahClosing ? (rekapAngka['kasClosing'] ?? 0) : '',
        'selisihLaporan': semuaSudahClosing ? _totalSelisih : '',
      });
    }
    return DynamicReportData(
      title: 'Transaksi Per Kasir',
      subtitle:
          '${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}',
      columns: const [
        DynamicReportColumn('kasir', 'Kasir'),
        DynamicReportColumn('jumlahSesi', 'Sesi', numeric: true),
        DynamicReportColumn('jumlahTransaksi', 'Transaksi', numeric: true),
        DynamicReportColumn('modalAwal', 'Modal Awal', numeric: true),
        DynamicReportColumn('metodeRingkas', 'Penerimaan per Metode'),
        DynamicReportColumn('totalTransaksi', 'Total Transaksi', numeric: true),
        DynamicReportColumn('totalTunai', 'Tunai', numeric: true),
        DynamicReportColumn('totalNonTunai', 'Non Tunai', numeric: true),
        DynamicReportColumn('kasSeharusnya', 'Kas Seharusnya', numeric: true),
        DynamicReportColumn('statusClosing', 'Status Closing'),
        DynamicReportColumn('kasClosingLaporan', 'Kas Closing', numeric: true),
        DynamicReportColumn('selisihLaporan', 'Selisih', numeric: true),
      ],
      rows: rows,
    );
  }

  Iterable<Map<String, dynamic>> get _dataHalaman =>
      _data.skip((_halaman - 1) * _pageSize).take(_pageSize);

  Future<void> _cetakPdf() async {
    setStateIfMounted(() => _mencetak = true);
    try {
      final rows = <List<String>>[];
      for (final kasir in _data) {
        final closingDikonfirmasi = kasir['closingDikonfirmasi'] == true;
        final metode = ((kasir['metodePembayaran'] as List?) ?? [])
            .cast<Map<String, dynamic>>()
            .map((e) =>
                '${e['nama'] ?? '-'}: ${_formatRupiah.format(e['total'] ?? 0)}')
            .join('; ');
        rows.add([
          '${kasir['kasir'] ?? '-'}',
          '${kasir['jumlahTransaksi'] ?? 0}',
          _formatRupiah.format(kasir['modalAwal'] ?? 0),
          metode.isEmpty ? '-' : metode,
          _formatRupiah.format(kasir['kasSeharusnya'] ?? 0),
          closingDikonfirmasi ? 'Sudah closing' : 'Belum closing',
          closingDikonfirmasi
              ? _formatRupiah.format(kasir['kasClosing'] ?? 0)
              : 'Belum dicatat',
          closingDikonfirmasi
              ? _formatRupiah.format(kasir['selisih'] ?? 0)
              : 'Belum dapat dihitung',
        ]);
      }
      if (_data.isNotEmpty) {
        final rekapMetode = _rekapMetodeGabunganSemuaKasir;
        final rekapAngka = _rekapTotalGabunganSemuaKasir;
        final semuaSudahClosing =
            _jumlahKasirBelumClosing == 0 && _jumlahKasirSudahClosing > 0;
        final metodeGabungTeks = rekapMetode
            .map((m) =>
                '${m['nama']}: ${_formatRupiah.format(m['total'] ?? 0)} (${m['jumlahTransaksi']} trx)')
            .join('; ');
        rows.add([
          'TOTAL GABUNGAN (${_data.length} KASIR)',
          '$_jumlahTransaksi',
          _formatRupiah.format(rekapAngka['modalAwal'] ?? 0),
          metodeGabungTeks.isEmpty ? '-' : metodeGabungTeks,
          _formatRupiah.format(rekapAngka['kasSeharusnya'] ?? 0),
          semuaSudahClosing
              ? 'Semua closing'
              : '$_jumlahKasirSudahClosing/${_data.length} closing',
          semuaSudahClosing
              ? _formatRupiah.format(rekapAngka['kasClosing'] ?? 0)
              : 'Belum lengkap',
          semuaSudahClosing
              ? _formatRupiah.format(_totalSelisih)
              : 'Belum dapat dihitung',
        ]);
      }
      await CetakUtilIs.cetakPdfTabel(
        judul: 'Laporan Transaksi Per Kasir',
        parameter:
            '${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}',
        headers: const [
          'Kasir',
          'Trx',
          'Modal',
          'Penerimaan per Metode',
          'Kas Seharusnya',
          'Status Closing',
          'Kas Closing',
          'Selisih'
        ],
        rows: rows,
        namaFile:
            'transaksi-per-kasir-${_formatTanggalServer.format(_mulai)}-${_formatTanggalServer.format(_sampai)}.pdf',
        barisTotal: '$_jumlahTransaksi transaksi · '
            '${_formatRupiah.format(_totalTransaksi)} · '
            '${_jumlahKasirSudahClosing == 0 ? 'Selisih belum dapat dihitung karena belum ada closing' : 'Selisih sesi tertutup ${_formatRupiah.format(_totalSelisih)}'}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mencetak PDF: $e')));
      }
    } finally {
      setStateIfMounted(() => _mencetak = false);
    }
  }

  static const List<String> _headerRincian = [
    'Waktu',
    'Jenis',
    'Referensi',
    'Kasir',
    'Pelanggan',
    'Metode',
    'Trx',
    'Qty',
    'Nilai Transaksi',
    'Tunai',
    'Non Tunai',
    'Modal',
    'Kas Seharusnya',
    'Kas Closing',
    'Selisih',
  ];

  List<String> _barisEksporRincian(Map<String, dynamic> row,
      {bool rupiah = true}) {
    final jenis = '${row['jenis'] ?? ''}'.toUpperCase();
    final barisRekonsiliasi = jenis.startsWith('SESI KAS') || jenis == 'TOTAL';
    final closingDikonfirmasi =
        row['closingDikonfirmasi'] == true || jenis.contains('TUTUP');
    final pelangganRaw =
        '${row['pelanggan'] ?? row['pembeli'] ?? row['namaMember'] ?? row['member'] ?? ''}'
            .trim();
    final pelangganTampil = pelangganRaw.isNotEmpty
        ? pelangganRaw
        : (jenis == 'TOTAL' ? '' : (barisRekonsiliasi ? '-' : 'Umum'));
    return [
      _formatWaktu(row['waktu']),
      '${row['jenis'] ?? '-'}',
      '${row['referensi'] ?? '-'}',
      '${row['kasir'] ?? '-'}',
      pelangganTampil,
      '${row['metode'] ?? '-'}',
      '${row['jumlahTransaksi'] ?? 0}',
      '${row['qty'] ?? 0}',
      for (final key in const [
        'totalTransaksi',
        'tunai',
        'nonTunai',
        'modalAwal',
        'kasSeharusnya',
        'kasClosing',
        'selisih'
      ])
        if (barisRekonsiliasi &&
            !closingDikonfirmasi &&
            (key == 'kasClosing' || key == 'selisih'))
          ''
        else if (rupiah)
          _formatRupiah.format(row[key] ?? 0)
        else
          '${(row[key] as num?)?.toDouble() ?? 0}',
    ];
  }

  Map<String, dynamic> _barisTotalRincian(Map<String, dynamic> total) => {
        'waktu': '',
        'jenis': 'TOTAL',
        'referensi': '${total['jumlahSesi'] ?? 0} sesi',
        'kasir': '',
        'pelanggan': '',
        'metode': '',
        'jumlahTransaksi': total['jumlahTransaksi'] ?? 0,
        'qty': 0,
        'totalTransaksi': total['totalTransaksi'] ?? 0,
        'tunai': total['tunai'] ?? 0,
        'nonTunai': total['nonTunai'] ?? 0,
        'modalAwal': total['modalAwal'] ?? 0,
        'kasSeharusnya': total['kasSeharusnya'] ?? 0,
        'kasClosing': total['kasClosing'] ?? 0,
        'selisih': total['selisih'] ?? 0,
        'closingDikonfirmasi': total['closingDikonfirmasi'] == true,
      };

  Future<void> _eksporRincianPdf(String judul, List<Map<String, dynamic>> data,
      Map<String, dynamic> total) async {
    final closingDikonfirmasi = total['closingDikonfirmasi'] == true;
    final rows = <List<String>>[
      ...data.map(_barisEksporRincian),
      _barisEksporRincian(_barisTotalRincian(total)),
    ];
    await CetakUtilIs.cetakPdfTabel(
      judul: judul,
      parameter:
          '${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}',
      headers: _headerRincian,
      rows: rows,
      namaFile:
          'rincian-rekonsiliasi-${_formatTanggalServer.format(_mulai)}-${_formatTanggalServer.format(_sampai)}.pdf',
      barisTotal: closingDikonfirmasi
          ? 'Kas seharusnya ${_formatRupiah.format(total['kasSeharusnya'] ?? 0)} · Kas closing ${_formatRupiah.format(total['kasClosing'] ?? 0)} · Selisih ${_formatRupiah.format(total['selisih'] ?? 0)}'
          : 'Kas seharusnya ${_formatRupiah.format(total['kasSeharusnya'] ?? 0)} · Kas closing belum dicatat · Selisih belum dapat dihitung',
    );
  }

  Future<void> _eksporRincianExcel(BuildContext popupContext, String judul,
      List<Map<String, dynamic>> data, Map<String, dynamic> total) async {
    await CetakUtilIs.eksporExcel(
      context: popupContext,
      namaFile:
          'rincian-rekonsiliasi-${_formatTanggalServer.format(_mulai)}-${_formatTanggalServer.format(_sampai)}.xlsx',
      headers: _headerRincian,
      rows: [
        ...data.map((row) => _barisEksporRincian(row, rupiah: false)),
        _barisEksporRincian(_barisTotalRincian(total), rupiah: false),
      ],
    );
  }

  Future<void> _bukaRincian({
    required String judul,
    String kasir = '',
    String komponen = 'semua',
    String metode = '',
  }) async {
    final future = ApiClient.instance.aksi(
      'laporan_transaksi_per_kasir_detail',
      {
        'tglMulai': _formatTanggalServer.format(_mulai),
        'tglSampai': _formatTanggalServer.format(_sampai),
        if (kasir.isNotEmpty) 'kasir': kasir,
        if (metode.isNotEmpty) 'metode': metode,
        'komponen': komponen,
      },
    );
    await showDialog<void>(
      context: context,
      builder: (popupContext) => AlertDialog(
        insetPadding: const EdgeInsets.all(16),
        title: Text(judul),
        content: SizedBox(
          width: MediaQuery.sizeOf(popupContext).width * .94,
          height: MediaQuery.sizeOf(popupContext).height * .78,
          child: FutureBuilder<Map<String, dynamic>>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                    child: Text('Gagal memuat rincian: ${snapshot.error}'));
              }
              final hasil = snapshot.data ?? const <String, dynamic>{};
              final data = ((hasil['data'] as List?) ?? const [])
                  .cast<Map<String, dynamic>>();
              final total = (hasil['total'] as Map?)?.cast<String, dynamic>() ??
                  const <String, dynamic>{};
              final closingDikonfirmasi = total['closingDikonfirmasi'] == true;
              final semuaBaris = [
                ...data.map((row) => {
                      ...row,
                      'kasir': labelKasirRincianTransaksi(
                        kasirBaris: row['kasir']?.toString(),
                        kasirFilter: kasir,
                      ),
                    }),
                _barisTotalRincian(total),
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _chipTotalRincian(
                          'Transaksi', '${total['jumlahTransaksi'] ?? 0}'),
                      _chipTotalRincian('Nilai',
                          _formatRupiah.format(total['totalTransaksi'] ?? 0)),
                      _chipTotalRincian(
                          'Tunai', _formatRupiah.format(total['tunai'] ?? 0)),
                      _chipTotalRincian('Non Tunai',
                          _formatRupiah.format(total['nonTunai'] ?? 0)),
                      _chipTotalRincian('Modal',
                          _formatRupiah.format(total['modalAwal'] ?? 0)),
                      _chipTotalRincian('Kas Seharusnya',
                          _formatRupiah.format(total['kasSeharusnya'] ?? 0)),
                      _chipTotalRincian(
                          'Kas Closing',
                          closingDikonfirmasi
                              ? _formatRupiah.format(total['kasClosing'] ?? 0)
                              : 'Belum dicatat'),
                      _chipTotalRincian(
                          'Selisih',
                          closingDikonfirmasi
                              ? _formatRupiah.format(total['selisih'] ?? 0)
                              : 'Belum dapat dihitung'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _eksporRincianPdf(judul, data, total),
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        label: const Text('Cetak PDF'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _eksporRincianExcel(
                            popupContext, judul, data, total),
                        icon: const Icon(Icons.table_view_outlined),
                        label: const Text('Download Excel'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      child: AppDataTable(
                        minWidth: 1885,
                        emptyText: 'Tidak ada data penyusun angka ini.',
                        columns: const [
                          AppTableColumn('Waktu', width: 125),
                          AppTableColumn('Jenis', width: 100),
                          AppTableColumn('Referensi', width: 135),
                          AppTableColumn('Kasir', width: 105),
                          AppTableColumn('Pelanggan', width: 145),
                          AppTableColumn('Metode', width: 105),
                          AppTableColumn('Trx',
                              width: 55, align: TextAlign.right),
                          AppTableColumn('Qty',
                              width: 55, align: TextAlign.right),
                          AppTableColumn('Nilai',
                              width: 125, align: TextAlign.right),
                          AppTableColumn('Tunai',
                              width: 115, align: TextAlign.right),
                          AppTableColumn('Non Tunai',
                              width: 115, align: TextAlign.right),
                          AppTableColumn('Modal',
                              width: 115, align: TextAlign.right),
                          AppTableColumn('Kas Seharusnya',
                              width: 130, align: TextAlign.right),
                          AppTableColumn('Kas Closing',
                              width: 125, align: TextAlign.right),
                          AppTableColumn('Selisih',
                              width: 115, align: TextAlign.right),
                        ],
                        rows: semuaBaris.map((row) {
                          final totalRow = row['jenis'] == 'TOTAL';
                          final style = TextStyle(
                            fontSize: 11.5,
                            fontWeight: totalRow ? FontWeight.w900 : null,
                            color: totalRow ? AppColors.primary : null,
                          );
                          final values = _barisEksporRincian(row);
                          final widths = <double>[
                            125,
                            100,
                            135,
                            105,
                            145,
                            105,
                            55,
                            55,
                            125,
                            115,
                            115,
                            115,
                            130,
                            125,
                            115
                          ];
                          return AppTableRowData(
                            cells: List.generate(
                                values.length,
                                (i) => AppTableCell.text(
                                      values[i],
                                      width: widths[i],
                                      align: i >= 6
                                          ? TextAlign.right
                                          : TextAlign.left,
                                      style: style,
                                    )),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(popupContext).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Widget _chipTotalRincian(String label, String nilai) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: AppColors.primary.withValues(alpha: .18)),
        ),
        child: Text('$label: $nilai',
            style:
                const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
      );

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          _FilterTanggal(
            mulai: _mulai,
            sampai: _sampai,
            onMulaiBerubah: (d) => setStateIfMounted(() => _mulai = d!),
            onSampaiBerubah: (d) => setStateIfMounted(() => _sampai = d!),
            onTerapkan: _terapkan,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      _angkaLaporan(context,
                          label: 'Jumlah transaksi per kasir',
                          nilai: '$_jumlahTransaksi transaksi',
                          keterangan:
                              'Jumlah seluruh transaksi pada periode yang dipilih.',
                          onTap: () => _bukaRincian(
                              judul: 'Rincian Seluruh Transaksi',
                              komponen: 'jumlah_transaksi')),
                      _angkaLaporan(context,
                          label: 'Total transaksi per kasir',
                          nilai: _formatRupiah.format(_totalTransaksi),
                          keterangan:
                              'Akumulasi seluruh metode pembayaran pada periode yang dipilih.',
                          onTap: () => _bukaRincian(
                              judul: 'Rincian Nilai Seluruh Transaksi',
                              komponen: 'total_transaksi')),
                      _angkaLaporan(context,
                          label: 'Total selisih sesi tertutup',
                          nilai: _jumlahKasirSudahClosing == 0
                              ? 'Belum ada closing'
                              : _formatRupiah.format(_totalSelisih),
                          keterangan: _jumlahKasirSudahClosing == 0
                              ? 'Selisih belum dapat dihitung karena kas closing belum dicatat.'
                              : 'Hanya menjumlahkan kasir yang seluruh sesinya sudah ditutup.',
                          onTap: _jumlahKasirSudahClosing == 0
                              ? () => _tampilkanRincianAngka(
                                    context,
                                    judul: 'Rekonsiliasi Seluruh Kasir',
                                    nilai: 'Belum ada closing',
                                    keterangan:
                                        'Selisih bukan angka penjualan. Selisih baru tersedia setelah uang fisik dicatat melalui Tutup Kas.',
                                  )
                              : () => _bukaRincian(
                                  judul: 'Rekonsiliasi Seluruh Kasir',
                                  komponen: 'selisih')),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    final ctrl = DefaultTabController.maybeOf(context);
                    if (ctrl != null && ctrl.length > 1) {
                      ctrl.animateTo(1);
                    } else {
                      final parent = context.findAncestorStateOfType<
                          _LaporanTransaksiScreenState>();
                      parent?._tab.animateTo(1);
                    }
                  },
                  icon: const Icon(Icons.receipt_long_outlined, size: 16),
                  label: const Text('Riwayat & Cetak Tutup Kas'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _mencetak || _memuat ? null : _cetakPdf,
                  icon: _mencetak
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('PDF'),
                ),
              ],
            ),
          ),
          if (_jumlahKasirBelumClosing > 0)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E1),
                border: Border.all(color: const Color(0xFFFFCC80)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline, color: Color(0xFFB26A00)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '$_jumlahKasirBelumClosing kasir belum memiliki closing yang terkonfirmasi. '
                      'Kas closing Rp0 pada kondisi ini bukan berarti uang fisik nol, sehingga '
                      'selisih tidak ditampilkan sebagai minus sampai Tutup Kas selesai.',
                    ),
                  ),
                ],
              ),
            ),
          if (_memuat || _error != null)
            _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
          else if (_data.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child:
                  Center(child: Text('Belum ada transaksi pada periode ini.')),
            )
          else ...[
            _kartuRekapanMetodeGabungan(context),
            ..._dataHalaman.map((kasir) {
              final metode = ((kasir['metodePembayaran'] as List?) ?? [])
                  .cast<Map<String, dynamic>>();
              final selisih = (kasir['selisih'] as num?)?.toDouble() ?? 0;
              final closingDikonfirmasi = kasir['closingDikonfirmasi'] == true;
              return Card(
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: ExpansionTile(
                  initiallyExpanded: true,
                  title: Text('${kasir['kasir'] ?? '-'}',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Wrap(spacing: 8, children: [
                    _angkaLaporan(context,
                        label: 'Jumlah transaksi ${kasir['kasir'] ?? '-'}',
                        nilai: '${kasir['jumlahTransaksi'] ?? 0} transaksi',
                        onTap: () => _bukaRincian(
                            judul: 'Transaksi ${kasir['kasir'] ?? '-'}',
                            kasir: '${kasir['kasir'] ?? ''}',
                            komponen: 'jumlah_transaksi')),
                    _angkaLaporan(context,
                        label: 'Total transaksi ${kasir['kasir'] ?? '-'}',
                        nilai:
                            _formatRupiah.format(kasir['totalTransaksi'] ?? 0),
                        onTap: () => _bukaRincian(
                            judul: 'Nilai Transaksi ${kasir['kasir'] ?? '-'}',
                            kasir: '${kasir['kasir'] ?? ''}',
                            komponen: 'total_transaksi')),
                  ]),
                  trailing: _angkaLaporan(context,
                      label: 'Selisih kas ${kasir['kasir'] ?? '-'}',
                      nilai: closingDikonfirmasi
                          ? _formatRupiah.format(selisih)
                          : 'Belum closing',
                      keterangan: closingDikonfirmasi
                          ? 'Kas closing dikurangi kas yang seharusnya.'
                          : 'Uang fisik belum dicatat melalui Tutup Kas; belum ada selisih yang sah.',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: !closingDikonfirmasi
                              ? const Color(0xFFB26A00)
                              : selisih == 0
                                  ? const Color(0xFF2E7D32)
                                  : Colors.red),
                      onTap: closingDikonfirmasi
                          ? () => _bukaRincian(
                              judul: 'Rekonsiliasi ${kasir['kasir'] ?? '-'}',
                              kasir: '${kasir['kasir'] ?? ''}',
                              komponen: 'selisih')
                          : () => _tampilkanRincianAngka(
                                context,
                                judul: 'Rekonsiliasi ${kasir['kasir'] ?? '-'}',
                                nilai: 'Belum closing',
                                keterangan:
                                    'Selisih bukan angka penjualan. Kas closing belum pernah dikonfirmasi. Selesaikan transaksi Pending, hitung uang fisik, lalu gunakan menu Tutup Kas.',
                              )),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Column(
                        children: [
                          _barisNilai('Modal awal', kasir['modalAwal'],
                              kasir: '${kasir['kasir'] ?? ''}',
                              komponen: 'modal_awal'),
                          ...metode.map((m) => _barisNilai(
                              '${m['nama'] ?? '-'} (${m['jumlahTransaksi'] ?? 0} trx)',
                              m['total'],
                              kasir: '${kasir['kasir'] ?? ''}',
                              komponen: 'metode',
                              metode: '${m['nama'] ?? ''}')),
                          const Divider(),
                          _barisNilai('Kas seharusnya', kasir['kasSeharusnya'],
                              kasir: '${kasir['kasir'] ?? ''}',
                              komponen: 'kas_seharusnya'),
                          _barisNilai('Kas closing', kasir['kasClosing'],
                              nilaiTampil:
                                  closingDikonfirmasi ? null : 'Belum dicatat',
                              keterangan: closingDikonfirmasi
                                  ? null
                                  : 'Nominal uang fisik belum dicatat melalui Tutup Kas.',
                              rincianTersedia: closingDikonfirmasi,
                              kasir: '${kasir['kasir'] ?? ''}',
                              komponen: 'kas_closing'),
                          _barisNilai('Selisih', kasir['selisih'],
                              nilaiTampil: closingDikonfirmasi
                                  ? null
                                  : 'Belum dapat dihitung',
                              keterangan: closingDikonfirmasi
                                  ? null
                                  : 'Selisih baru dihitung setelah kas closing dikonfirmasi.',
                              rincianTersedia: closingDikonfirmasi,
                              tebal: true,
                              kasir: '${kasir['kasir'] ?? ''}',
                              komponen: 'selisih'),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('${_data.length} kasir'),
                const SizedBox(width: 12),
                IconButton(
                  tooltip: 'Halaman sebelumnya',
                  onPressed: _halaman > 1
                      ? () => setStateIfMounted(() => _halaman--)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('Halaman $_halaman / $_totalHalaman'),
                IconButton(
                  tooltip: 'Halaman berikutnya',
                  onPressed: _halaman < _totalHalaman
                      ? () => setStateIfMounted(() => _halaman++)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          _AnalitikLaporanFooter(statistik: widget.statistik),
        ],
      ),
    );
  }

  Widget _kartuRekapanMetodeGabungan(BuildContext context) {
    final rekapMetode = _rekapMetodeGabunganSemuaKasir;
    final rekapAngka = _rekapTotalGabunganSemuaKasir;
    final semuaSudahClosing =
        _jumlahKasirBelumClosing == 0 && _jumlahKasirSudahClosing > 0;
    final warnaPrimer = AppColors.primary;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      decoration: BoxDecoration(
        color: AppColors.cardBgOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: warnaPrimer.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: warnaPrimer.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ExpansionTile(
        initiallyExpanded: true,
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: warnaPrimer.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            Icons.summarize_outlined,
            color: warnaPrimer,
            size: 20,
          ),
        ),
        title: Text(
          'Rekapan Gabungan Semua Kasir (${_data.length} Kasir) per Metode Pembayaran',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
        subtitle: Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            _angkaLaporan(
              context,
              label: 'Total transaksi gabungan seluruh kasir',
              nilai: '$_jumlahTransaksi transaksi',
              onTap: () => _bukaRincian(
                judul: 'Rincian Seluruh Transaksi (${_data.length} Kasir)',
                komponen: 'jumlah_transaksi',
              ),
            ),
            _angkaLaporan(
              context,
              label: 'Total nilai gabungan seluruh kasir',
              nilai: _formatRupiah.format(_totalTransaksi),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: warnaPrimer,
              ),
              onTap: () => _bukaRincian(
                judul: 'Nilai Seluruh Transaksi (${_data.length} Kasir)',
                komponen: 'total_transaksi',
              ),
            ),
          ],
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Column(
              children: [
                if ((rekapAngka['modalAwal'] ?? 0) > 0)
                  _barisNilai(
                    'Total Modal Awal (${_data.length} Kasir)',
                    rekapAngka['modalAwal'],
                    komponen: 'modal_awal',
                  ),
                ...rekapMetode.map(
                  (m) => _barisNilai(
                    '${m['nama'] ?? '-'} (${m['jumlahTransaksi'] ?? 0} trx)',
                    m['total'],
                    komponen: 'metode',
                    metode: '${m['nama'] ?? ''}',
                  ),
                ),
                const Divider(),
                _barisNilai(
                  'Total Semua Metode ($_jumlahTransaksi trx)',
                  _totalTransaksi,
                  tebal: true,
                  komponen: 'total_transaksi',
                ),
                _barisNilai(
                  'Total Kas Seharusnya (Tunai + Modal)',
                  rekapAngka['kasSeharusnya'],
                  komponen: 'kas_seharusnya',
                ),
                if (semuaSudahClosing) ...[
                  _barisNilai(
                    'Total Kas Closing',
                    rekapAngka['kasClosing'],
                    komponen: 'kas_closing',
                  ),
                  _barisNilai(
                    'Total Selisih',
                    _totalSelisih,
                    tebal: true,
                    komponen: 'selisih',
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _barisNilai(String label, dynamic nilai,
      {bool tebal = false,
      String? nilaiTampil,
      String? keterangan,
      bool rincianTersedia = true,
      String kasir = '',
      String komponen = 'semua',
      String metode = ''}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(label)),
        _angkaLaporan(context,
            label: label,
            nilai: nilaiTampil ?? _formatRupiah.format(nilai ?? 0),
            keterangan:
                keterangan ?? 'Komponen rekonsiliasi transaksi per kasir.',
            textAlign: TextAlign.right,
            style: TextStyle(fontWeight: tebal ? FontWeight.bold : null),
            onTap: rincianTersedia
                ? () => _bukaRincian(
                    judul: '$label${kasir.isEmpty ? '' : ' · $kasir'}',
                    kasir: kasir,
                    komponen: komponen,
                    metode: metode)
                : () => _tampilkanRincianAngka(
                      context,
                      judul: '$label${kasir.isEmpty ? '' : ' · $kasir'}',
                      nilai: nilaiTampil ?? '-',
                      keterangan: keterangan,
                    )),
      ]),
    );
  }
}

class _TabPayment extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabPayment({super.key, required this.statistik});
  @override
  State<_TabPayment> createState() => _TabPaymentState();
}

class _TabPaymentState extends State<_TabPayment> with JejakGalat {
  static const _pageSize = 15;
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  int _halaman = 1;
  int _total = 0;
  DateTime? _mulai;
  DateTime? _sampai;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('laporan_payment_list', {
        if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
        if (_sampai != null) 'tglSampai': _formatTanggalServer.format(_sampai!),
        'page': _halaman,
        'pageSize': _pageSize,
      });
      setStateIfMounted(() {
        _data = ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        _total = (hasil['total'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pindah(int h) async {
    setStateIfMounted(() => _halaman = h);
    await _muat();
  }

  Future<void> _terapkan() async {
    setStateIfMounted(() => _halaman = 1);
    await _muat();
  }

  int get _totalHalaman =>
      _total <= 0 ? 1 : ((_total + _pageSize - 1) ~/ _pageSize);

  Future<DynamicReportData> _reportData() async {
    final rows = await _ambilSemuaBarisLaporan('laporan_payment_list', {
      if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
      if (_sampai != null) 'tglSampai': _formatTanggalServer.format(_sampai!),
    });
    return DynamicReportData(
      title: 'Report Payment',
      subtitle: 'Daftar pembayaran sesuai periode yang dipilih',
      columns: const [
        DynamicReportColumn('waktuTampil', 'Waktu'),
        DynamicReportColumn('orderKode', 'Order'),
        DynamicReportColumn('pembeli', 'Pembeli'),
        DynamicReportColumn('kodeMember', 'Kode Member'),
        DynamicReportColumn('identitasMember', 'No. Identitas'),
        DynamicReportColumn('jenisMember', 'Jenis Member'),
        DynamicReportColumn('tipeMember', 'Tipe Member'),
        DynamicReportColumn('sesiKode', 'Sesi'),
        DynamicReportColumn('metodeTampil', 'Metode'),
        DynamicReportColumn('bayarTunai', 'Tunai', numeric: true),
        DynamicReportColumn('bayarNonTunai', 'Non Tunai', numeric: true),
        DynamicReportColumn('jumlah', 'Jumlah', numeric: true),
      ],
      rows: rows
          .map((row) => {
                ...row,
                'waktuTampil': _formatWaktu(row['waktu']),
                'metodeTampil': StrukScreen.labelPembayaran(row),
              })
          .toList(),
    );
  }

  Widget _tabelPayment() {
    return AppDataTable(
      minWidth: 1380,
      emptyText: 'Belum ada pembayaran pada rentang ini.',
      columns: const [
        AppTableColumn('Order', flex: 3),
        AppTableColumn('Pembeli', flex: 3),
        AppTableColumn('Kode Member', flex: 2),
        AppTableColumn('No. Identitas', flex: 2),
        AppTableColumn('Jenis / Tipe', flex: 2),
        AppTableColumn('Waktu', flex: 2),
        AppTableColumn('Sesi', flex: 2),
        AppTableColumn('Metode', flex: 2),
        AppTableColumn('Jumlah', flex: 2, align: TextAlign.right),
      ],
      rows: _data.map((row) {
        return AppTableRowData(
          cells: [
            AppTableCell.text(
              '${row['orderKode'] ?? '-'}',
              flex: 3,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
            AppTableCell.text('${row['pembeli'] ?? 'Umum'}', flex: 3),
            AppTableCell.text('${row['kodeMember'] ?? '-'}', flex: 2),
            AppTableCell.text('${row['identitasMember'] ?? '-'}', flex: 2),
            AppTableCell.text(
              [row['jenisMember'], row['tipeMember']]
                  .where((nilai) => nilai != null && '$nilai'.trim().isNotEmpty)
                  .join(' / '),
              flex: 2,
            ),
            AppTableCell.text(_formatWaktu(row['waktu']), flex: 2),
            AppTableCell.text('${row['sesiKode'] ?? '-'}', flex: 2),
            AppTableCell(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusPill(
                  label: StrukScreen.labelPembayaran(row),
                  warna: AppColors.primary,
                ),
              ),
            ),
            AppTableCell(
              flex: 2,
              align: TextAlign.right,
              child: _angkaLaporan(context,
                  label: 'Pembayaran ${row['orderKode'] ?? '-'}',
                  nilai: _formatRupiah.format(row['jumlah'] ?? 0),
                  rincian: {
                    'Metode': StrukScreen.labelPembayaran(row),
                    'Sesi': '${row['sesiKode'] ?? '-'}',
                    'Waktu': _formatWaktu(row['waktu']),
                  },
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w800)),
            ),
          ],
        );
      }).toList(),
      pagination: AppTablePagination(
        halaman: _halaman,
        totalHalaman: _totalHalaman,
        totalData: _total,
        labelData: 'pembayaran',
        onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
        onBerikutnya:
            _halaman < _totalHalaman ? () => _pindah(_halaman + 1) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          _FilterTanggal(
            mulai: _mulai,
            sampai: _sampai,
            onMulaiBerubah: (d) => setStateIfMounted(() => _mulai = d),
            onSampaiBerubah: (d) => setStateIfMounted(() => _sampai = d),
            onTerapkan: _terapkan,
          ),
          if (_memuat || _error != null)
            _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _tabelPayment(),
            ),
          _AnalitikLaporanFooter(statistik: widget.statistik),
        ],
      ),
    );
  }
}

class _TabPenjualanKasir extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabPenjualanKasir({super.key, required this.statistik});

  @override
  State<_TabPenjualanKasir> createState() => _TabPenjualanKasirState();
}

class _TabPenjualanKasirState extends State<_TabPenjualanKasir>
    with JejakGalat {
  static const _labelJenisPenjualan = <String, String>{
    'TOKO': 'Toko (Standar)',
    'DINE_IN': 'Dine In',
    'TAKEAWAY': 'Take Away',
    'SATELIT': 'Satelit',
    'GOFOOD': 'GoFood',
    'GRABFOOD': 'GrabFood',
    'SHOPEEFOOD': 'ShopeeFood',
    'TIKTOK': 'TikTok',
    'QPON': 'QPON',
    'BAZAR_EVENT': 'Bazar Event',
    'BAZAR_MINGGUAN': 'Bazar Mingguan',
    'ONLINE_LAIN': 'Online Lain',
  };
  static const _pageSize = 15;
  late DateTime _mulai;
  late DateTime _sampai;
  bool _memuat = true;
  bool _mencetak = false;
  bool _bolehFilterKasir = false;
  String? _error;
  String _kasir = '';
  List<String> _daftarKasir = [];
  List<Map<String, dynamic>> _data = [];
  List<Map<String, dynamic>> _ringkasan = [];
  int _halaman = 1;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    final hariIni = DateTime.now();
    _mulai = DateTime(hariIni.year, hariIni.month, hariIni.day);
    _sampai = _mulai;
    _muat();
    _muatOpsiMetode();
  }

  /// Filter metode bayar (permintaan rekonsiliasi tim keuangan). Kosong = semua metode.
  String _metode = '';
  List<String> _daftarMetode = [];
  String _jenisPenjualan = '';
  List<String> _daftarJenisPenjualan =
      _labelJenisPenjualan.keys.toList(growable: false);

  Map<String, dynamic> _payload({int? page, int pageSize = _pageSize}) => {
        'tglMulai': _formatTanggalServer.format(_mulai),
        'tglSampai': _formatTanggalServer.format(_sampai),
        if (_kasir.isNotEmpty) 'kasir': _kasir,
        if (_metode.isNotEmpty) 'metode': _metode,
        if (_jenisPenjualan.isNotEmpty) 'jenisPenjualan': _jenisPenjualan,
        'page': page ?? _halaman,
        'pageSize': pageSize,
      };

  /// Isi dropdown metode diambil dari metode yang benar-benar dipakai pada rentang
  /// tanggal terpilih (aksi laporan_metode_bayar_opsi), bukan daftar master penuh.
  Future<void> _muatOpsiMetode() async {
    try {
      final hasil = await ApiClient.instance.aksi('laporan_metode_bayar_opsi', {
        'tglMulai': _formatTanggalServer.format(_mulai),
        'tglSampai': _formatTanggalServer.format(_sampai),
      });
      if (!mounted) return;
      final opsi = ((hasil['data'] as List?) ?? [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      setStateIfMounted(() {
        _daftarMetode = opsi;
        if (_metode.isNotEmpty && !opsi.contains(_metode)) _metode = '';
      });
    } catch (_) {
      // Gagal memuat opsi tidak boleh menggagalkan laporan; dropdown cukup kosong.
    }
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance
          .aksi('laporan_penjualan_kasir_list', _payload());
      final daftar = ((hasil['daftarKasir'] as List?) ?? [])
          .map((e) => '$e')
          .where((e) => e.trim().isNotEmpty)
          .toSet()
          .toList();
      final aktif = '${hasil['kasirAktif'] ?? ''}'.trim();
      setStateIfMounted(() {
        _data = ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        _ringkasan = ((hasil['ringkasanKasir'] as List?) ?? [])
            .cast<Map<String, dynamic>>();
        _total = (hasil['total'] as num?)?.toInt() ?? 0;
        _bolehFilterKasir = hasil['bolehFilterKasir'] == true;
        _daftarKasir = daftar;
        if (!_bolehFilterKasir || (_kasir.isEmpty && aktif.isNotEmpty)) {
          _kasir = aktif;
        }
        if (_kasir.isNotEmpty && !_daftarKasir.contains(_kasir)) {
          _daftarKasir = [_kasir, ..._daftarKasir];
        }
        final kanal = ((hasil['daftarJenisPenjualan'] as List?) ?? [])
            .map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (kanal.isNotEmpty) _daftarJenisPenjualan = kanal;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _terapkan() async {
    if (_sampai.isBefore(_mulai)) {
      setStateIfMounted(() => _error =
          'Tanggal akhir tidak boleh lebih awal daripada tanggal mulai.');
      return;
    }
    setStateIfMounted(() => _halaman = 1);
    await _muat();
  }

  Future<void> _pindah(int halaman) async {
    setStateIfMounted(() => _halaman = halaman);
    await _muat();
  }

  Future<void> _cetakPdf() async {
    setStateIfMounted(() => _mencetak = true);
    try {
      final semua = <Map<String, dynamic>>[];
      var page = 1;
      var total = 0;
      do {
        final hasil = await ApiClient.instance.aksi(
            'laporan_penjualan_kasir_list',
            _payload(page: page, pageSize: 100));
        semua.addAll(
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
        total = (hasil['total'] as num?)?.toInt() ?? semua.length;
        page++;
      } while (semua.length < total);
      final totalNilai = semua.fold<double>(
          0, (jumlah, row) => jumlah + ((row['totalBiaya'] as num?) ?? 0));
      await CetakUtilIs.cetakPdfTabel(
        judul: 'Penerimaan Penjualan per Kasir',
        parameter:
            'Periode ${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}; Kasir: ${_kasir.isEmpty ? "Semua kasir" : _kasir}; Metode: ${_metode.isEmpty ? "Semua metode" : _metode}',
        headers: const [
          'Waktu',
          'Kasir',
          'Nota',
          'Pembeli',
          'Kanal',
          'Metode',
          'Penerimaan'
        ],
        rows: semua
            .map((row) => [
                  _formatWaktu(row['waktu']),
                  '${row['kasir'] ?? '-'}',
                  '${row['nomorNota'] ?? '-'}',
                  '${row['pembeli'] ?? 'Umum'}',
                  _labelJenisPenjualan['${row['jenisPenjualan']}'] ??
                      '${row['jenisPenjualan'] ?? 'Toko'}',
                  StrukScreen.labelPembayaran(row),
                  _formatRupiah.format(row['totalBiaya'] ?? 0),
                ])
            .toList(),
        namaFile:
            'penjualan-per-kasir-${_formatTanggalServer.format(_mulai)}-${_formatTanggalServer.format(_sampai)}.pdf',
        barisTotal:
            'Jumlah transaksi: ${semua.length} · Total penerimaan: ${_formatRupiah.format(totalNilai)}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mencetak PDF: $e')));
      }
    } finally {
      setStateIfMounted(() => _mencetak = false);
    }
  }

  int get _totalHalaman =>
      _total <= 0 ? 1 : ((_total + _pageSize - 1) ~/ _pageSize);

  Future<DynamicReportData> _reportData() async {
    final rows = await _ambilSemuaBarisLaporan(
        'laporan_penjualan_kasir_list', _payload(page: 1, pageSize: 100));
    return DynamicReportData(
      title: 'Penjualan per Kasir',
      subtitle:
          '${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}${_kasir.isEmpty ? '' : ' · Kasir $_kasir'}',
      columns: const [
        DynamicReportColumn('waktuTampil', 'Waktu'),
        DynamicReportColumn('kasir', 'Kasir'),
        DynamicReportColumn('nomorNota', 'Nota'),
        DynamicReportColumn('pembeli', 'Pembeli'),
        DynamicReportColumn('jenisPenjualanTampil', 'Kanal'),
        DynamicReportColumn('metodeTampil', 'Metode'),
        DynamicReportColumn('qty', 'Qty', numeric: true),
        DynamicReportColumn('bayarTunai', 'Tunai', numeric: true),
        DynamicReportColumn('bayarNonTunai', 'Non Tunai', numeric: true),
        DynamicReportColumn('totalBiaya', 'Penerimaan', numeric: true),
      ],
      rows: rows
          .map((row) => {
                ...row,
                'waktuTampil': _formatWaktu(row['waktu']),
                'jenisPenjualanTampil':
                    _labelJenisPenjualan['${row['jenisPenjualan']}'] ??
                        '${row['jenisPenjualan'] ?? 'Toko'}',
                'metodeTampil': StrukScreen.labelPembayaran(row),
              })
          .toList(),
    );
  }

  Widget _filter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 170,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Text(_formatTanggalServer.format(_mulai)),
              onPressed: () async {
                final d = await showDatePicker(
                    context: context,
                    initialDate: _mulai,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now());
                if (d != null) setStateIfMounted(() => _mulai = d);
              },
            ),
          ),
          const Text('s.d.'),
          SizedBox(
            width: 170,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined, size: 16),
              label: Text(_formatTanggalServer.format(_sampai)),
              onPressed: () async {
                final d = await showDatePicker(
                    context: context,
                    initialDate: _sampai,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now());
                if (d != null) setStateIfMounted(() => _sampai = d);
              },
            ),
          ),
          SizedBox(
            width: 230,
            child: DropdownButtonFormField<String>(
              value: _kasir.isEmpty && !_bolehFilterKasir ? null : _kasir,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Kasir',
                  prefixIcon: Icon(Icons.person_outline),
                  isDense: true),
              items: [
                if (_bolehFilterKasir)
                  const DropdownMenuItem(value: '', child: Text('Semua kasir')),
                ..._daftarKasir
                    .map((k) => DropdownMenuItem(value: k, child: Text(k))),
              ],
              onChanged: _bolehFilterKasir
                  ? (v) => setStateIfMounted(() => _kasir = v ?? '')
                  : null,
            ),
          ),
          // Filter METODE BAYAR -- rekonsiliasi per kanal pembayaran.
          SizedBox(
            width: 210,
            child: DropdownButtonFormField<String>(
              value: _metode.isEmpty ? '' : _metode,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Metode Bayar',
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  isDense: true),
              items: [
                const DropdownMenuItem(value: '', child: Text('Semua metode')),
                ..._daftarMetode
                    .map((m) => DropdownMenuItem(value: m, child: Text(m))),
              ],
              onChanged: (v) => setStateIfMounted(() => _metode = v ?? ''),
            ),
          ),
          SizedBox(
            width: 200,
            child: DropdownButtonFormField<String>(
              value: _jenisPenjualan,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Kanal Penjualan',
                  prefixIcon: Icon(Icons.sell_outlined),
                  isDense: true),
              items: [
                const DropdownMenuItem(value: '', child: Text('Semua kanal')),
                ..._daftarJenisPenjualan.map((k) => DropdownMenuItem(
                    value: k, child: Text(_labelJenisPenjualan[k] ?? k))),
              ],
              onChanged: (v) =>
                  setStateIfMounted(() => _jenisPenjualan = v ?? ''),
            ),
          ),
          FilledButton.icon(
              onPressed: _memuat ? null : _terapkan,
              icon: const Icon(Icons.filter_alt_outlined, size: 17),
              label: const Text('Terapkan')),
          OutlinedButton.icon(
              onPressed: _memuat || _mencetak ? null : _cetakPdf,
              icon: _mencetak
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('Cetak PDF')),
        ],
      ),
    );
  }

  Widget _ringkasanWidget() {
    if (_ringkasan.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 82,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        scrollDirection: Axis.horizontal,
        itemCount: _ringkasan.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final r = _ringkasan[i];
          return Container(
            width: 210,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(10),
              border:
                  Border.all(color: AppColors.primary.withValues(alpha: .2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r['kasir'] ?? '-'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                _angkaLaporan(context,
                    label: 'Total penjualan ${r['kasir'] ?? '-'}',
                    nilai: _formatRupiah.format(r['total'] ?? 0),
                    keterangan:
                        'Total penerimaan kasir pada periode yang dipilih.',
                    style: TextStyle(
                        color: AppColors.primary, fontWeight: FontWeight.w800)),
                _angkaLaporan(context,
                    label: 'Jumlah transaksi ${r['kasir'] ?? '-'}',
                    nilai: '${r['jumlahTransaksi'] ?? 0} transaksi',
                    keterangan:
                        'Jumlah nota yang dilayani kasir pada periode yang dipilih.',
                    style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondaryOf(context))),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tabel() {
    return AppDataTable(
      minWidth: 1160,
      emptyText: 'Belum ada penjualan pada periode dan kasir ini.',
      columns: const [
        AppTableColumn('Waktu', flex: 2),
        AppTableColumn('Kasir', flex: 2),
        AppTableColumn('Nota', flex: 4),
        AppTableColumn('Pembeli', flex: 2),
        AppTableColumn('Kanal', flex: 2),
        AppTableColumn('Metode', flex: 2),
        AppTableColumn('Penerimaan', flex: 2, align: TextAlign.right),
        AppTableColumn('Aksi', width: 70, align: TextAlign.center),
      ],
      rows: _data
          .map((row) => AppTableRowData(
                onTap: () => _lihatDetailPenjualanKasir(context, row),
                cells: [
                  AppTableCell.text(_formatWaktu(row['waktu']), flex: 2),
                  AppTableCell.text('${row['kasir'] ?? '-'}', flex: 2),
                  AppTableCell.text('${row['nomorNota'] ?? '-'}',
                      flex: 4,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  AppTableCell.text('${row['pembeli'] ?? 'Umum'}', flex: 2),
                  AppTableCell.text(
                      _labelJenisPenjualan['${row['jenisPenjualan']}'] ??
                          '${row['jenisPenjualan'] ?? 'Toko'}',
                      flex: 2),
                  AppTableCell.text(StrukScreen.labelPembayaran(row), flex: 2),
                  AppTableCell(
                      flex: 2,
                      align: TextAlign.right,
                      child: _angkaLaporan(context,
                          label: 'Penerimaan ${row['nomorNota'] ?? '-'}',
                          nilai: _formatRupiah.format(row['totalBiaya'] ?? 0),
                          keterangan:
                              'Klik baris untuk membuka rincian produk transaksi.',
                          rincian: {
                            'Kasir': '${row['kasir'] ?? '-'}',
                            'Pembeli': '${row['pembeli'] ?? 'Umum'}',
                            'Kanal': _labelJenisPenjualan[
                                    '${row['jenisPenjualan']}'] ??
                                '${row['jenisPenjualan'] ?? 'Toko'}',
                            'Metode': StrukScreen.labelPembayaran(row),
                          },
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w800))),
                  AppTableCell(
                    width: 70,
                    align: TextAlign.center,
                    child: IconButton(
                        tooltip: 'Lihat rincian penjualan',
                        icon: const Icon(Icons.visibility_outlined, size: 18),
                        onPressed: () =>
                            _lihatDetailPenjualanKasir(context, row)),
                  ),
                ],
              ))
          .toList(),
      pagination: AppTablePagination(
        halaman: _halaman,
        totalHalaman: _totalHalaman,
        totalData: _total,
        labelData: 'penjualan',
        onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
        onBerikutnya:
            _halaman < _totalHalaman ? () => _pindah(_halaman + 1) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          _filter(),
          if (!_bolehFilterKasir && !_memuat)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                'Akun kasir hanya dapat melihat penjualan miliknya sendiri.',
                style: TextStyle(fontSize: 12, color: Colors.orange),
              ),
            ),
          if (_memuat || _error != null)
            _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
          else
            Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: _tabel()),
          _ringkasanWidget(),
          _AnalitikLaporanFooter(statistik: widget.statistik),
        ],
      ),
    );
  }
}

Future<void> _lihatDetailPenjualanKasir(
    BuildContext context, Map<String, dynamic> row) async {
  try {
    final hasil = await ApiClient.instance
        .aksi('laporan_penjualan_kasir_detail', {'id': row['idTransaksi']});
    final items = ((hasil['item'] as List?) ?? []).cast<Map<String, dynamic>>();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Rincian ${hasil['kode'] ?? row['nomorNota'] ?? ''}'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Kasir: ${row['kasir'] ?? '-'}'),
                Text('Waktu: ${_formatWaktu(row['waktu'])}'),
                Text('Pembeli: ${row['pembeli'] ?? 'Umum'}'),
                Text('Metode: ${StrukScreen.labelPembayaran(row)}'),
                const Divider(),
                ...items.map((item) {
                  final qty = (item['qty'] as num?)?.toDouble() ?? 0;
                  final harga = (item['harga'] as num?)?.toDouble() ?? 0;
                  final diskon = (item['diskon'] as num?)?.toDouble() ?? 0;
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${item['nama'] ?? '-'}'),
                    subtitle: Text(
                        '${qty.toStringAsFixed(qty == qty.roundToDouble() ? 0 : 2)} × ${_formatRupiah.format(harga)}${diskon > 0 ? ' · Diskon ${_formatRupiah.format(diskon)}' : ''}'),
                    trailing:
                        Text(_formatRupiah.format((qty * harga) - diskon)),
                  );
                }),
                const Divider(),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Total ${_formatRupiah.format(hasil['totalBiaya'] ?? row['totalBiaya'] ?? 0)}',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Tutup'))
        ],
      ),
    );
  } catch (e) {
    if (context.mounted) {
      snackbarGalat(context, e);
    }
  }
}

class _TabPenerimaanKasir extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabPenerimaanKasir({super.key, required this.statistik});

  @override
  State<_TabPenerimaanKasir> createState() => _TabPenerimaanKasirState();
}

class _TabPenerimaanKasirState extends State<_TabPenerimaanKasir>
    with JejakGalat {
  static const _pageSize = 15;
  late DateTime _mulai;
  late DateTime _sampai;
  bool _memuat = true;
  bool _mencetak = false;
  bool _bolehFilterKasir = false;
  String? _error;
  String _kasir = '';
  List<String> _daftarKasir = [];
  List<Map<String, dynamic>> _data = [];
  int _halaman = 1;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    final hariIni = DateTime.now();
    _mulai = DateTime(hariIni.year, hariIni.month, hariIni.day);
    _sampai = _mulai;
    _muat();
    _muatOpsiMetode();
  }

  /// Filter metode bayar (permintaan rekonsiliasi tim keuangan). Kosong = semua metode.
  String _metode = '';
  List<String> _daftarMetode = [];

  /// Isi dropdown metode diambil dari metode yang benar-benar dipakai pada rentang
  /// tanggal terpilih (aksi laporan_metode_bayar_opsi), bukan daftar master penuh.
  Future<void> _muatOpsiMetode() async {
    try {
      final hasil = await ApiClient.instance.aksi('laporan_metode_bayar_opsi', {
        'tglMulai': _formatTanggalServer.format(_mulai),
        'tglSampai': _formatTanggalServer.format(_sampai),
      });
      if (!mounted) return;
      final opsi = ((hasil['data'] as List?) ?? [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      setStateIfMounted(() {
        _daftarMetode = opsi;
        if (_metode.isNotEmpty && !opsi.contains(_metode)) _metode = '';
      });
    } catch (_) {
      // Gagal memuat opsi tidak boleh menggagalkan laporan; dropdown cukup kosong.
    }
  }

  Map<String, dynamic> _payload({int? page, int pageSize = _pageSize}) => {
        'tglMulai': _formatTanggalServer.format(_mulai),
        'tglSampai': _formatTanggalServer.format(_sampai),
        if (_kasir.isNotEmpty) 'kasir': _kasir,
        if (_metode.isNotEmpty) 'metode': _metode,
        'page': page ?? _halaman,
        'pageSize': pageSize,
      };

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance
          .aksi('laporan_penerimaan_kasir_list', _payload());
      final daftar = ((hasil['daftarKasir'] as List?) ?? [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      final aktif = '${hasil['kasirAktif'] ?? ''}'.trim();
      setStateIfMounted(() {
        _data = ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        _total = (hasil['total'] as num?)?.toInt() ?? 0;
        _bolehFilterKasir = hasil['bolehFilterKasir'] == true;
        _daftarKasir = daftar;
        if (!_bolehFilterKasir || (_kasir.isEmpty && aktif.isNotEmpty)) {
          _kasir = aktif;
        }
        if (_kasir.isNotEmpty && !_daftarKasir.contains(_kasir)) {
          _daftarKasir = [_kasir, ..._daftarKasir];
        }
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _terapkan() async {
    if (_sampai.isBefore(_mulai)) {
      setStateIfMounted(() => _error =
          'Tanggal akhir tidak boleh lebih awal daripada tanggal mulai.');
      return;
    }
    setStateIfMounted(() => _halaman = 1);
    await _muat();
  }

  Future<void> _pindah(int halaman) async {
    setStateIfMounted(() => _halaman = halaman);
    await _muat();
  }

  Future<List<Map<String, dynamic>>> _semuaData() async {
    final semua = <Map<String, dynamic>>[];
    var page = 1;
    var total = 0;
    do {
      final hasil = await ApiClient.instance.aksi(
          'laporan_penerimaan_kasir_list', _payload(page: page, pageSize: 100));
      semua.addAll(
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
      total = (hasil['total'] as num?)?.toInt() ?? semua.length;
      page++;
    } while (semua.length < total);
    return semua;
  }

  Future<void> _cetakPdf() async {
    setStateIfMounted(() => _mencetak = true);
    try {
      final semua = await _semuaData();
      final totalTrx = semua.fold<int>(
          0,
          (nilai, row) =>
              nilai + ((row['jumlahTransaksi'] as num?)?.toInt() ?? 0));
      final totalNilai = semua.fold<double>(
          0, (nilai, row) => nilai + ((row['total'] as num?)?.toDouble() ?? 0));
      await CetakUtilIs.cetakPdfTabel(
        judul: 'Penerimaan Penjualan per Kasir',
        parameter:
            'Periode ${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}; Kasir: ${_kasir.isEmpty ? "Semua kasir" : _kasir}',
        headers: const [
          'Tanggal',
          'Nama Kasir',
          'Metode / Bank',
          'Jumlah Transaksi',
          'Jumlah Penerimaan'
        ],
        rows: semua
            .map((row) => [
                  '${row['tanggal'] ?? '-'}',
                  '${row['kasir'] ?? '-'}',
                  '${row['metode'] ?? '-'}',
                  '${row['jumlahTransaksi'] ?? 0}',
                  _formatRupiah.format(row['total'] ?? 0),
                ])
            .toList(),
        namaFile:
            'penerimaan-per-kasir-${_formatTanggalServer.format(_mulai)}-${_formatTanggalServer.format(_sampai)}.pdf',
        barisTotal:
            'Total transaksi: $totalTrx · Total penerimaan: ${_formatRupiah.format(totalNilai)}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mencetak PDF: $e')));
      }
    } finally {
      setStateIfMounted(() => _mencetak = false);
    }
  }

  Widget _filter() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 170,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(_formatTanggalServer.format(_mulai)),
                onPressed: () async {
                  final d = await showDatePicker(
                      context: context,
                      initialDate: _mulai,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now());
                  if (d != null) setStateIfMounted(() => _mulai = d);
                },
              ),
            ),
            const Text('s.d.'),
            SizedBox(
              width: 170,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined, size: 16),
                label: Text(_formatTanggalServer.format(_sampai)),
                onPressed: () async {
                  final d = await showDatePicker(
                      context: context,
                      initialDate: _sampai,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now());
                  if (d != null) setStateIfMounted(() => _sampai = d);
                },
              ),
            ),
            SizedBox(
              width: 230,
              child: DropdownButtonFormField<String>(
                value: _kasir.isEmpty && !_bolehFilterKasir ? null : _kasir,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Kasir',
                    prefixIcon: Icon(Icons.person_outline),
                    isDense: true),
                items: [
                  if (_bolehFilterKasir)
                    const DropdownMenuItem(
                        value: '', child: Text('Semua kasir')),
                  ..._daftarKasir
                      .map((k) => DropdownMenuItem(value: k, child: Text(k))),
                ],
                onChanged: _bolehFilterKasir
                    ? (v) => setStateIfMounted(() => _kasir = v ?? '')
                    : null,
              ),
            ),
            // Filter METODE BAYAR -- mempermudah rekonsiliasi harian per kanal
            // pembayaran (Tunai, Transfer, QRIS, dst). Isinya mengikuti metode yang
            // benar-benar dipakai pada rentang tanggal terpilih.
            SizedBox(
              width: 210,
              child: DropdownButtonFormField<String>(
                value: _metode.isEmpty ? '' : _metode,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Metode Bayar',
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                    isDense: true),
                items: [
                  const DropdownMenuItem(
                      value: '', child: Text('Semua metode')),
                  ..._daftarMetode
                      .map((m) => DropdownMenuItem(value: m, child: Text(m))),
                ],
                onChanged: (v) => setStateIfMounted(() => _metode = v ?? ''),
              ),
            ),
            FilledButton.icon(
                onPressed: _memuat ? null : _terapkan,
                icon: const Icon(Icons.filter_alt_outlined, size: 17),
                label: const Text('Terapkan')),
            OutlinedButton.icon(
                onPressed: _memuat || _mencetak ? null : _cetakPdf,
                icon: _mencetak
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('Cetak PDF')),
          ],
        ),
      );

  int get _totalHalaman =>
      _total <= 0 ? 1 : ((_total + _pageSize - 1) ~/ _pageSize);

  Future<DynamicReportData> _reportData({bool rinci = false}) async {
    final ringkasan = await _ambilSemuaBarisLaporan(
        'laporan_penerimaan_kasir_list', _payload(page: 1, pageSize: 100));
    if (rinci) {
      final rows = <Map<String, dynamic>>[];
      for (final grup in ringkasan) {
        final transaksi = await _ambilSemuaRincianPenerimaan(grup);
        rows.addAll(
            transaksi.map((row) => barisEksporRincianPenerimaan(grup, row)));
      }
      final metode = _metode.isEmpty ? 'Semua metode' : _metode;
      final totalMetode = rows.fold<num>(0,
          (jumlah, row) => jumlah + ((row['penerimaanMetode'] as num?) ?? 0));
      return DynamicReportData(
        title: 'Rincian Penerimaan per Kasir',
        subtitle:
            '${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)} · Metode $metode${_kasir.isEmpty ? '' : ' · Kasir $_kasir'} · ${rows.length} transaksi · ${_formatRupiah.format(totalMetode)}',
        columns: const [
          DynamicReportColumn('tanggal', 'Tanggal'),
          DynamicReportColumn('waktuTampil', 'Waktu'),
          DynamicReportColumn('nomorNota', 'Nota'),
          DynamicReportColumn('kasir', 'Kasir'),
          DynamicReportColumn('pembeli', 'Pembeli'),
          DynamicReportColumn('metodeTampil', 'Metode / Bank'),
          DynamicReportColumn('qty', 'Qty', numeric: true),
          DynamicReportColumn('totalNota', 'Total Nota', numeric: true),
          DynamicReportColumn('penerimaanMetode', 'Penerimaan Metode',
              numeric: true),
        ],
        rows: rows,
      );
    }
    return DynamicReportData(
      title: 'Penerimaan per Kasir',
      subtitle:
          '${_formatTanggalServer.format(_mulai)} s.d. ${_formatTanggalServer.format(_sampai)}${_kasir.isEmpty ? '' : ' · Kasir $_kasir'}',
      columns: const [
        DynamicReportColumn('tanggal', 'Tanggal'),
        DynamicReportColumn('kasir', 'Kasir'),
        DynamicReportColumn('metode', 'Metode / Bank'),
        DynamicReportColumn('jumlahTransaksi', 'Jumlah Transaksi',
            numeric: true),
        DynamicReportColumn('total', 'Penerimaan', numeric: true),
      ],
      rows: ringkasan,
    );
  }

  Widget _tabel() => AppDataTable(
        minWidth: 940,
        emptyText: 'Belum ada penerimaan pada periode dan kasir ini.',
        columns: const [
          AppTableColumn('Tanggal', flex: 2),
          AppTableColumn('Kasir', flex: 3),
          AppTableColumn('Metode / Bank', flex: 3),
          AppTableColumn('Jumlah Transaksi', flex: 2, align: TextAlign.right),
          AppTableColumn('Penerimaan', flex: 3, align: TextAlign.right),
          AppTableColumn('Aksi', width: 70, align: TextAlign.center),
        ],
        rows: _data
            .map((row) => AppTableRowData(
                  onTap: () => lihatRincianPenerimaan(context, row),
                  cells: [
                    AppTableCell.text('${row['tanggal'] ?? '-'}', flex: 2),
                    AppTableCell.text('${row['kasir'] ?? '-'}',
                        flex: 3,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    AppTableCell.text('${row['metode'] ?? '-'}', flex: 3),
                    AppTableCell(
                        flex: 2,
                        align: TextAlign.right,
                        child: _angkaLaporan(context,
                            label: 'Jumlah transaksi ${row['kasir'] ?? '-'}',
                            nilai: '${row['jumlahTransaksi'] ?? 0}',
                            keterangan:
                                'Jumlah transaksi penyusun penerimaan ini.',
                            textAlign: TextAlign.right)),
                    AppTableCell(
                        flex: 3,
                        align: TextAlign.right,
                        child: _angkaLaporan(context,
                            label: 'Penerimaan ${row['kasir'] ?? '-'}',
                            nilai: _formatRupiah.format(row['total'] ?? 0),
                            keterangan:
                                'Klik baris untuk melihat seluruh transaksi penyusun.',
                            rincian: {
                              'Tanggal': '${row['tanggal'] ?? '-'}',
                              'Metode / bank': '${row['metode'] ?? '-'}',
                            },
                            textAlign: TextAlign.right,
                            style:
                                const TextStyle(fontWeight: FontWeight.w800))),
                    AppTableCell(
                      width: 70,
                      align: TextAlign.center,
                      child: IconButton(
                          tooltip: 'Lihat transaksi penyusun',
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          onPressed: () =>
                              lihatRincianPenerimaan(context, row)),
                    ),
                  ],
                ))
            .toList(),
        pagination: AppTablePagination(
          halaman: _halaman,
          totalHalaman: _totalHalaman,
          totalData: _total,
          labelData: 'ringkasan penerimaan',
          onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
          onBerikutnya: _halaman < _totalHalaman
              ? () => _pindah(_halaman + 1)
              : null,
        ),
      );

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _muat,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 20),
          children: [
            _filter(),
            if (!_bolehFilterKasir && !_memuat)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text(
                    'Akun kasir hanya dapat melihat penerimaan miliknya sendiri.',
                    style: TextStyle(fontSize: 12, color: Colors.orange)),
              ),
            if (!_memuat)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text(
                  'Tombol Excel mengekspor rincian per nota sesuai filter aktif. Pilih metode Tunai untuk breakdown pembelanjaan tunai saja.',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
              ),
            if (_memuat || _error != null)
              _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
            else
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: _tabel()),
            _AnalitikLaporanFooter(statistik: widget.statistik),
          ],
        ),
      );
}

@visibleForTesting
Future<void> lihatRincianPenerimaan(
    BuildContext context, Map<String, dynamic> ringkasan) async {
  try {
    final data = await _ambilSemuaRincianPenerimaan(ringkasan);
    if (!context.mounted) return;
    final laporan = buatLaporanRincianPenerimaan(ringkasan, data);
    var mengekspor = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) =>
          StatefulBuilder(builder: (context, setDialogState) {
        Future<void> ekspor(String format) async {
          setDialogState(() => mengekspor = true);
          try {
            final model = DynamicReportModel.fromData(laporan)
              ..showAnalysis = false;
            final nama =
                'rincian-penerimaan-${ringkasan['tanggal'] ?? 'harian'}';
            if (format == 'pdf') {
              if (!context.mounted) return;
              await DynamicReportDesigner.exportPdf(
                  laporan, model, '$nama.pdf', context: context);
            } else {
              await DynamicReportDesigner.exportExcel(
                  context, laporan, model, '$nama.xlsx');
            }
          } catch (e) {
            if (context.mounted) snackbarGalat(context, e);
          } finally {
            if (context.mounted) setDialogState(() => mengekspor = false);
          }
        }

        return AlertDialog(
          title: Text('Rincian penerimaan · ${ringkasan['tanggal'] ?? '-'}'),
          content: SizedBox(
            width: 650,
            height: 430,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Kasir: ${ringkasan['kasir'] ?? '-'}'),
                Text('Metode / bank: ${ringkasan['metode'] ?? '-'}'),
                Text(
                    '${ringkasan['jumlahTransaksi'] ?? data.length} transaksi · ${_formatRupiah.format(ringkasan['total'] ?? 0)}'),
                const Divider(),
                Expanded(
                  child: data.isEmpty
                      ? const Center(
                          child: Text('Tidak ada rincian transaksi.'))
                      : ListView.separated(
                          itemCount: data.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final row = data[i];
                            final ekspor =
                                barisEksporRincianPenerimaan(ringkasan, row);
                            final nominalMetode =
                                (ekspor['penerimaanMetode'] as num?) ??
                                    (row['totalBiaya'] as num?) ??
                                    0;
                            final totalNota = (ekspor['totalNota'] as num?) ??
                                (row['totalBiaya'] as num?) ??
                                0;
                            final adaSplit = totalNota != nominalMetode;
                            return ListTile(
                              dense: true,
                              title: Text('${row['nomorNota'] ?? '-'}'),
                              subtitle: Text(
                                  '${_formatWaktu(row['waktu'])} · ${row['pembeli'] ?? 'Umum'}${adaSplit && row['metode'] != null ? " · ${row['metode']}" : ""}'),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _formatRupiah.format(nominalMetode),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800),
                                  ),
                                  if (adaSplit)
                                    Text(
                                      'Total nota: ${_formatRupiah.format(totalNota)}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color:
                                            AppColors.textSecondaryOf(context),
                                      ),
                                    ),
                                ],
                              ),
                              onTap: () => _lihatDetailPenjualanKasir(
                                  dialogContext, row),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton.icon(
                key: const ValueKey('rincian-penerimaan-pdf'),
                onPressed:
                    mengekspor || data.isEmpty ? null : () => ekspor('pdf'),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Cetak PDF')),
            OutlinedButton.icon(
                key: const ValueKey('rincian-penerimaan-excel'),
                onPressed:
                    mengekspor || data.isEmpty ? null : () => ekspor('excel'),
                icon: const Icon(Icons.table_view_outlined),
                label: const Text('Excel')),
            if (mengekspor)
              const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2)),
            TextButton(
                onPressed:
                    mengekspor ? null : () => Navigator.of(dialogContext).pop(),
                child: const Text('Tutup')),
          ],
        );
      }),
    );
  } catch (e) {
    if (context.mounted) {
      snackbarGalat(context, e);
    }
  }
}

/// Ekspor memakai seluruh nota yang sama dengan dialog, termasuk halaman lanjut.
/// Nominal penerimaan adalah porsi metode terpilih; total nota tetap dipisahkan.
@visibleForTesting
DynamicReportData buatLaporanRincianPenerimaan(
    Map<String, dynamic> ringkasan, List<Map<String, dynamic>> transaksi) {
  final rows = transaksi
      .map((row) => barisEksporRincianPenerimaan(ringkasan, row))
      .toList();
  final total = rows.fold<num>(
      0, (sum, row) => sum + ((row['penerimaanMetode'] as num?) ?? 0));
  return DynamicReportData(
    title: 'Rincian Penerimaan per Member',
    subtitle:
        '${ringkasan['tanggal'] ?? '-'} · Kasir ${ringkasan['kasir'] ?? '-'} · '
        'Metode ${ringkasan['metode'] ?? '-'} · ${rows.length} transaksi · '
        '${_formatRupiah.format(total)}. Penerimaan metode adalah porsi pembayaran, bukan total nota split.',
    columns: const [
      DynamicReportColumn('waktuTampil', 'Waktu'),
      DynamicReportColumn('nomorNota', 'Nota'),
      DynamicReportColumn('kasir', 'Kasir'),
      DynamicReportColumn('pembeli', 'Member / Pembeli'),
      DynamicReportColumn('metodeTampil', 'Metode / Bank'),
      DynamicReportColumn('qty', 'Qty', numeric: true),
      DynamicReportColumn('totalNota', 'Total Nota', numeric: true),
      DynamicReportColumn('penerimaanMetode', 'Penerimaan Metode',
          numeric: true),
    ],
    rows: rows,
  );
}

/// Jumlah halaman rincian produk untuk sebuah jumlah transaksi.
///
/// Dipisah supaya aturan berhentinya dapat diuji tanpa jaringan: salah hitung di
/// sini membuat ekspor PDF/Excel berhenti sebelum halaman terakhir dan hasilnya
/// tampak "berhasil" padahal terpotong.
@visibleForTesting
int totalHalamanRincian(int totalTransaksi, int ukuranHalaman) {
  if (totalTransaksi <= 0 || ukuranHalaman <= 0) return 1;
  return (totalTransaksi + ukuranHalaman - 1) ~/ ukuranHalaman;
}

/// Merangkum baris rincian menjadi rekap per produk.
///
/// Rekap sengaja dihitung dari BARIS RINCIAN YANG SAMA, bukan dari kueri agregat
/// tersendiri: dua sumber angka untuk hal yang sama pasti berselisih begitu salah
/// satu filternya berubah, dan pemilik tidak punya cara tahu mana yang benar.
/// Jumlah transaksi dihitung dari identitas nota yang unik, bukan jumlah baris --
/// satu nota yang memuat produk sama dua kali tetap dihitung satu transaksi.
@visibleForTesting
String kodeKanonisRekapProduk(Object? kodeMentah, Object? namaMentah) {
  final kode = (kodeMentah ?? '').toString().trim();
  final nama = (namaMentah ?? '').toString().trim();

  // Data lama An Nahl/Al-Bahjah menyimpan snapshot seperti
  // EB26090616164846OBLH-AN000820. Awalan EB berubah pada tiap transaksi,
  // sedangkan AN000820 adalah kode barang yang stabil.
  final kodeDiUjung = RegExp(r'-([A-Za-z]{1,12}\d{3,})$').firstMatch(kode);
  if (kodeDiUjung != null) return kodeDiUjung.group(1)!.toUpperCase();

  // Sebagian snapshot hanya menyisakan kode stabil pada awal nama produk,
  // misalnya "AN000820 Tas Serut Umi".
  final kodeDiNama =
      RegExp(r'^([A-Za-z]{1,12}\d{3,})(?:\s|$)').firstMatch(nama);
  if (kodeDiNama != null &&
      (kode.isEmpty || RegExp(r'^EB\d', caseSensitive: false).hasMatch(kode))) {
    return kodeDiNama.group(1)!.toUpperCase();
  }

  return kode.toUpperCase();
}

@visibleForTesting
double hitungTotalBarisRincian(Map<String, dynamic> row) {
  final qty = (row['qty'] as num?)?.toDouble() ?? 1.0;
  final harga = (row['hargaSatuan'] as num?)?.toDouble() ?? 0.0;
  final diskon = (row['diskon'] as num?)?.toDouble() ?? 0.0;
  final totalDb = (row['total'] as num?)?.toDouble() ?? 0.0;
  // Anomali DB historis/koneksi lama: baris tersimpan dengan total = harga satuan padahal qty > 1
  if (qty > 1 && (totalDb - harga).abs() < 0.01) {
    return (qty * harga) - diskon;
  }
  return totalDb > 0 ? totalDb : ((qty * harga) - diskon);
}

/// Token khusus filter rincian produk untuk menampilkan item yang belum
/// memiliki kategori pada master `koperasi.jenis_produk` (selaras dengan
/// `PosApi.TOKEN_TANPA_KATEGORI` di sisi server).
const String kTokenTanpaKategoriRincian = '__TANPA_KATEGORI__';

/// Menormalisasi nilai teks kategori untuk sel tabel & ekspor agar tidak pernah
/// tampil kosong melompong (`''` di Dart bukan `null`, sehingga `row['kategori'] ?? '-'`
/// sebelumnya menghasilkan string kosong).
@visibleForTesting
String labelKategoriRincian(Object? raw) {
  final teks = '${raw ?? ''}'.trim();
  return teks.isEmpty ? '-' : teks;
}

/// Mengekstrak nama kategori mentah dari satu baris rincian/rekap produk.
@visibleForTesting
String kategoriMentahBarisRincian(Map<String, dynamic> row) {
  return '${row['kategori'] ?? row['kategoriNama'] ?? row['jenisProduk'] ?? ''}'
      .trim();
}

/// Memperkaya satu baris rincian produk dengan nama kategori dari katalog lokal
/// (`produk_cache`) apabila respons server lama belum menyertakan kolom `kategori`.
///
/// Urutan pencocokan:
/// 1. `id:<produkId>`
/// 2. `k:<kodeKanonis>` (mengatasi kode berawalan transaksi historis seperti `EB...-...`)
/// 3. `n:<namaLower>`
@visibleForTesting
Map<String, dynamic> perkayaKategoriBarisRincian(
  Map<String, dynamic> row,
  Map<String, String> petaKategoriProduk,
) {
  final katServer = kategoriMentahBarisRincian(row);
  if (katServer.isNotEmpty) {
    return <String, dynamic>{
      ...row,
      'kategori': katServer,
      'kategoriTampil': labelKategoriRincian(katServer),
    };
  }
  String katLokal = '';
  if (petaKategoriProduk.isNotEmpty) {
    final produkId = (row['produkId'] as num?)?.toInt();
    if (produkId != null && produkId > 0) {
      katLokal = petaKategoriProduk['id:$produkId'] ?? '';
    }
    if (katLokal.isEmpty) {
      final kode =
          '${row['produkKodeRekap'] ?? row['produkKode'] ?? ''}'.trim();
      final nama =
          '${row['produkNamaRekap'] ?? row['produkNama'] ?? ''}'.trim();
      final kodeKanonis = kodeKanonisRekapProduk(kode, nama);
      if (kodeKanonis.isNotEmpty) {
        katLokal = petaKategoriProduk['k:$kodeKanonis'] ?? '';
      }
      if (katLokal.isEmpty && nama.isNotEmpty) {
        katLokal = petaKategoriProduk['n:${nama.toLowerCase()}'] ?? '';
      }
    }
  }
  return <String, dynamic>{
    ...row,
    'kategori': katLokal,
    'kategoriTampil': labelKategoriRincian(katLokal),
  };
}

/// Menyaring satu baris rincian produk terhadap filter kategori aktif.
///
/// Dipakai sebagai pengaman kompatibilitas mundur apabila aplikasi terbaru
/// sedang terhubung ke server lama yang belum menyaring parameter `kategori`,
/// sekaligus menjaga konsistensi pada mode rincian, rekap per produk, dan ekspor.
@visibleForTesting
bool cocokFilterKategoriRincian(
    Map<String, dynamic> row, String filterKategori) {
  final f = filterKategori.trim();
  if (f.isEmpty) return true;
  final kat = kategoriMentahBarisRincian(row);
  if (f == kTokenTanpaKategoriRincian) {
    return kat.isEmpty;
  }
  return kat.toLowerCase() == f.toLowerCase();
}

/// Membangun indeks pencarian cepat (`id:`, `k:`, `n:`) -> nama kategori dari
/// baris `produk_cache` SQLite lokal beserta daftar unik nama kategorinya.
@visibleForTesting
({Map<String, String> peta, List<String> daftarKategori})
    bangunIndeksKategoriDariProdukCache(List<Map<String, Object?>> barisCache) {
  final peta = <String, String>{};
  final setKategori = <String>{};
  for (final r in barisCache) {
    var kat = '${r['kategori_nama'] ?? ''}'.trim();
    if (kat.isEmpty) {
      final dj = '${r['detail_json'] ?? ''}'.trim();
      if (dj.isNotEmpty) {
        try {
          final m = jsonDecode(dj);
          if (m is Map) {
            kat =
                '${m['jenisProdukNama'] ?? m['kategoriNama'] ?? m['kategori'] ?? ''}'
                    .trim();
          }
        } catch (_) {}
      }
    }
    if (kat.isEmpty) continue;
    setKategori.add(kat);
    final id = (r['id'] as num?)?.toInt();
    if (id != null && id > 0) {
      peta.putIfAbsent('id:$id', () => kat);
    }
    final kode = '${r['kode'] ?? ''}'.trim();
    final nama = '${r['nama'] ?? ''}'.trim();
    final kodeKanonis = kodeKanonisRekapProduk(kode, nama);
    if (kodeKanonis.isNotEmpty) {
      peta.putIfAbsent('k:$kodeKanonis', () => kat);
    }
    if (nama.isNotEmpty) {
      peta.putIfAbsent('n:${nama.toLowerCase()}', () => kat);
    }
  }
  final daftar = setKategori.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return (peta: peta, daftarKategori: daftar);
}

@visibleForTesting
List<Map<String, dynamic>> rekapProdukDariRincian(
    List<Map<String, dynamic>> baris) {
  final peta = <String, Map<String, dynamic>>{};
  final nota = <String, Set<String>>{};
  for (final b in baris) {
    final produkId = (b['produkId'] as num?)?.toInt();
    final kode =
        (b['produkKodeRekap'] ?? b['produkKode'] ?? '').toString().trim();
    final nama =
        (b['produkNamaRekap'] ?? b['produkNama'] ?? 'Produk tanpa nama')
            .toString()
            .trim();
    final kodeKanonis = kodeKanonisRekapProduk(kode, nama);
    // Kode kanonis didahulukan karena data historis dapat mempunyai beberapa
    // produkId untuk barang yang sama. ID tetap menjadi cadangan saat kode
    // benar-benar tidak tersedia.
    final kunci = kodeKanonis.isNotEmpty
        ? 'k:$kodeKanonis'
        : (produkId != null ? 'id:$produkId' : 'n:${nama.toLowerCase()}');
    final kat = kategoriMentahBarisRincian(b);
    final row = peta.putIfAbsent(
        kunci,
        () => <String, dynamic>{
              'produkKode': kodeKanonis,
              'produkNama': nama.isEmpty ? 'Produk tanpa nama' : nama,
              'kategori': kat,
              'kategoriTampil': labelKategoriRincian(kat),
              'satuan': (b['satuan'] ?? '').toString(),
              'qty': 0.0,
              'total': 0.0,
              'diskonRekap': 0.0,
              'brutoRekap': 0.0,
              'jumlahTransaksi': 0,
            });
    if ((row['kategori'] as String).isEmpty && kat.isNotEmpty) {
      row['kategori'] = kat;
      row['kategoriTampil'] = labelKategoriRincian(kat);
    }
    final qtyBaris = (b['qty'] as num?)?.toDouble() ?? 0;
    row['qty'] = (row['qty'] as double) + qtyBaris;
    // Diskon IKUT direkap, bukan hanya diserap ke dalam total.
    //
    // Laporan An Nahl 17-09-2026: "Roti bakar 7.000 x 4 = 28.000 tapi jadi
    // 24.000". Hitungannya benar -- KantinHelper menyimpan
    // total = (harga * qty) - diskon -- tetapi rekap ini hanya menampilkan
    // total bersihnya, sehingga selisih 4.000 itu tidak dapat dijelaskan dari
    // apa pun yang tampil di layar. Bruto dan Diskon sekarang ikut, supaya
    // aritmatikanya utuh: Bruto - Diskon = Total.
    final diskonBaris = (b['diskon'] as num?)?.toDouble() ?? 0;
    final totalBaris = hitungTotalBarisRincian(b);
    row['diskonRekap'] = (row['diskonRekap'] as double) + diskonBaris;
    row['brutoRekap'] =
        (row['brutoRekap'] as double) + totalBaris + diskonBaris;
    row['total'] = (row['total'] as double) + totalBaris;
    nota
        .putIfAbsent(kunci, () => <String>{})
        .add('${b['idTransaksi'] ?? b['nomorNota'] ?? ''}');
  }
  final hasil = peta.entries.map((e) {
    e.value['jumlahTransaksi'] = nota[e.key]?.length ?? 0;
    return e.value;
  }).toList();
  hasil.sort((a, b) => (b['total'] as double).compareTo(a['total'] as double));
  return hasil;
}

/// Hasil pengambilan rincian: barisnya, dan apakah pengambilan berhenti karena
/// menyentuh batas pengaman halaman.
///
/// Penanda ini ada supaya ekspor yang tidak lengkap TIDAK tampak sebagai ekspor
/// yang berhasil. Laporan yang diam-diam terpotong lebih berbahaya daripada
/// laporan yang gagal, karena angkanya terlihat wajar dan tetap dipakai.
@visibleForTesting
class HasilBarisRincian {
  final List<Map<String, dynamic>> baris;
  final bool terpotong;
  const HasilBarisRincian(this.baris, this.terpotong);
}

/// Mengambil SELURUH halaman rincian produk untuk ekspor.
///
/// Sengaja tidak memakai [_ambilSemuaBarisLaporan]: helper itu berhenti ketika
/// jumlah baris yang terkumpul mencapai `total`, sedangkan pada laporan rincian
/// `total` berarti jumlah TRANSAKSI sementara barisnya adalah ITEM. Karena satu
/// transaksi lazimnya berisi beberapa item, syarat itu terpenuhi sejak halaman
/// pertama dan sisa halaman tidak pernah terunduh -- PDF/Excel akan tampak
/// "berhasil" padahal isinya terpotong. Di sini batas berhentinya adalah nomor
/// halaman, dihitung dari jumlah transaksi.
Future<HasilBarisRincian> _ambilSemuaBarisRincianProduk(
  Map<String, dynamic> payload, {
  Map<String, String> petaKategoriProduk = const {},
}) async {
  const ukuranHalaman = 100;
  const batasHalaman =
      1000; // pengaman; disentuh berarti hasilnya TIDAK lengkap
  final hasil = <Map<String, dynamic>>[];
  var halaman = 1;
  var totalHalaman = 1;
  final filterKategori = '${payload['kategori'] ?? ''}'.trim();
  // (batas berhenti dihitung oleh totalHalamanRincian -- diuji terpisah)
  do {
    final respons = await ApiClient.instance.aksi('laporan_rincian_produk', {
      ...payload,
      'page': halaman,
      'pageSize': ukuranHalaman,
    });
    final batch =
        ((respons['data'] as List?) ?? const []).cast<Map<String, dynamic>>();
    for (final row in batch) {
      final diperkaya = perkayaKategoriBarisRincian(
        <String, dynamic>{
          ...row,
          'total': hitungTotalBarisRincian(row),
        },
        petaKategoriProduk,
      );
      if (!cocokFilterKategoriRincian(diperkaya, filterKategori)) {
        continue;
      }
      hasil.add(diperkaya);
    }
    final totalTransaksi = (respons['total'] as num?)?.toInt() ?? 0;
    totalHalaman = totalHalamanRincian(totalTransaksi, ukuranHalaman);
    halaman++;
    // Halaman kosong TIDAK menghentikan pengambilan: sebuah transaksi bisa saja
    // tidak punya baris item, sedangkan halaman sesudahnya masih berisi.
  } while (halaman <= totalHalaman && halaman <= batasHalaman);
  return HasilBarisRincian(hasil, totalHalaman > batasHalaman);
}

/// Rekap produk terjual kumulatif -- permintaan An Nahl (6 September 2026):
/// tampilan awal menjumlahkan produk yang sama dari seluruh transaksi pada filter
/// aktif. Mode rincian per-nota tetap tersedia untuk penelusuran/audit.
class _TabRincianProduk extends StatefulWidget {
  final Map<String, dynamic>? statistik;

  const _TabRincianProduk({super.key, required this.statistik});
  @override
  State<_TabRincianProduk> createState() => _TabRincianProdukState();
}

class _TabRincianProdukState extends State<_TabRincianProduk> with JejakGalat {
  // Paginasi dihitung dalam TRANSAKSI (sama seperti Report Order); satu halaman
  // memuat seluruh item milik transaksi di halaman itu supaya sebuah nota tidak
  // pernah terpotong di tengah.
  static const _pageSize = 15;
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  int _halaman = 1;
  int _totalTransaksi = 0;
  DateTime? _mulai;
  DateTime? _sampai;
  String _cariProduk = '';
  bool _bolehFilterKasir = false;
  String _kasir = '';
  List<String> _daftarKasir = [];
  String _metode = '';
  List<String> _daftarMetode = [];
  String _kategori = '';
  List<String> _daftarKategori = [];
  bool _adaTanpaKategori = false;
  Map<String, String> _petaKategoriLokal = const {};
  // Mode rekap merangkum baris rincian yang sama, sehingga angkanya tidak pernah
  // berselisih dengan mode rincian pada filter yang sama.
  bool _modeRekap = true;
  bool _memuatRekap = false;
  bool _terpotong = false;
  List<Map<String, dynamic>> _rekap = [];

  @override
  void initState() {
    super.initState();
    // Rentang bawaan HARI INI. Tanpa ini tab membuka seluruh riwayat toko, dan
    // pada laporan tingkat item itu berarti puluhan ribu baris hanya untuk
    // menampilkan halaman pertama. Pengguna tetap bebas melebarkan rentangnya.
    final kini = DateTime.now();
    _mulai = DateTime(kini.year, kini.month, kini.day);
    _sampai = _mulai;
    _inisialisasiAwal();
  }

  Future<void> _inisialisasiAwal() async {
    await _muatKategoriLokalDanMaster();
    if (!mounted) return;
    _muat();
    _muatOpsiMetode();
    _muatRekap();
  }

  Map<String, dynamic> get _filter => {
        if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
        if (_sampai != null) 'tglSampai': _formatTanggalServer.format(_sampai!),
        if (_cariProduk.trim().isNotEmpty) 'produk': _cariProduk.trim(),
        if (_kategori.trim().isNotEmpty) 'kategori': _kategori.trim(),
        if (_kasir.trim().isNotEmpty) 'kasir': _kasir.trim(),
        if (_metode.trim().isNotEmpty) ...{
          'metode': _metode.trim(),
          'metodeExact': _metode.trim(),
        },
      };

  void _gabungkanOpsiKategori(Iterable<String> tambahan,
      {bool? adaTanpaKategori}) {
    final petaUnik = <String, String>{};
    for (final k in _daftarKategori) {
      final t = k.trim();
      if (t.isNotEmpty) petaUnik.putIfAbsent(t.toLowerCase(), () => t);
    }
    for (final k in tambahan) {
      final t = k.trim();
      if (t.isNotEmpty && t != kTokenTanpaKategoriRincian) {
        petaUnik.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    final urut = petaUnik.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _daftarKategori = urut;
    if (adaTanpaKategori != null) {
      _adaTanpaKategori = _adaTanpaKategori || adaTanpaKategori;
    }
    if (_kategori.isNotEmpty &&
        _kategori != kTokenTanpaKategoriRincian &&
        !_daftarKategori
            .any((e) => e.toLowerCase() == _kategori.toLowerCase())) {
      _daftarKategori = [_kategori, ..._daftarKategori];
    }
  }

  /// Memuat indeks kategori dari SQLite `produk_cache` lokal (instan & bekerja
  /// bahkan pada server versi lama sebelum deployment), lalu melengkapi daftar
  /// opsi dari endpoint `laporan_kategori_produk_opsi` atau `jenis_produk_list`.
  Future<void> _muatKategoriLokalDanMaster() async {
    try {
      final db = await CoreDb.instance.db;
      final barisCache = await db.query(
        'produk_cache',
        columns: const ['id', 'kode', 'nama', 'kategori_nama', 'detail_json'],
      );
      final indeks = bangunIndeksKategoriDariProdukCache(barisCache);
      if (mounted) {
        setStateIfMounted(() {
          _petaKategoriLokal = indeks.peta;
          _gabungkanOpsiKategori(indeks.daftarKategori);
        });
      }
    } catch (_) {
      // Pada lingkungan pengujian widget tanpa SQLite terinisialisasi, lewati aman.
    }

    // Lengkapi opsi dari server: coba endpoint khusus laporan terlebih dahulu,
    // lalu fallback ke master jenis_produk_list (kompatibel dengan seluruh versi server).
    try {
      final resOpsi = await ApiClient.instance.aksi(
        'laporan_kategori_produk_opsi',
        {
          if (_mulai != null) 'tglMulai': _formatTanggalServer.format(_mulai!),
          if (_sampai != null)
            'tglSampai': _formatTanggalServer.format(_sampai!),
        },
      );
      if (!mounted) return;
      final dariNama = ((resOpsi['daftarNama'] as List?) ?? const [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty);
      final dariObjek = ((resOpsi['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => '${m['nama'] ?? ''}'.trim())
          .where((e) => e.isNotEmpty);
      final adaTanpa = resOpsi['adaTanpaKategori'] == true;
      setStateIfMounted(() {
        _gabungkanOpsiKategori([...dariNama, ...dariObjek],
            adaTanpaKategori: adaTanpa);
      });
      return;
    } catch (_) {
      // Fallback ke master jenis_produk_list bila server belum memiliki action baru.
    }

    try {
      final resMaster = await MasterOffline.daftarDenganCache(
        'jenis_produk_list',
        const {'page': 1, 'page_size': 500},
        'master:jenis_produk:opsi_laporan',
      );
      if (!mounted) return;
      final namaMaster = ((resMaster['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => '${m['nama'] ?? ''}'.trim())
          .where((e) => e.isNotEmpty);
      setStateIfMounted(() {
        _gabungkanOpsiKategori(namaMaster);
      });
    } catch (_) {
      // Opsi kategori bersifat bantuan filter; laporan tetap dapat dibuka.
    }
  }

  Future<void> _muatOpsiMetode() async {
    if (_mulai == null || _sampai == null) return;
    try {
      final hasil = await ApiClient.instance.aksi('laporan_metode_bayar_opsi', {
        'tglMulai': _formatTanggalServer.format(_mulai!),
        'tglSampai': _formatTanggalServer.format(_sampai!),
      });
      if (!mounted) return;
      final opsi = ((hasil['data'] as List?) ?? [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      setStateIfMounted(() {
        _daftarMetode = opsi;
        if (_metode.isNotEmpty && !opsi.contains(_metode)) _metode = '';
      });
    } catch (_) {
      // Opsi metode bersifat bantuan filter; laporan tetap dapat dibuka.
    }
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('laporan_rincian_produk', {
        ..._filter,
        'page': _halaman,
        'pageSize': _pageSize,
      });
      final listRaw =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      final daftarKasir = ((hasil['daftarKasir'] as List?) ?? [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      if (daftarKasir.isEmpty) {
        daftarKasir.addAll(listRaw
            .map((row) => '${row['kasir'] ?? ''}'.trim())
            .where((e) => e.isNotEmpty)
            .toSet());
      }
      final aktif = '${hasil['kasirAktif'] ?? ''}'.trim();
      final opsiKategoriServer = ((hasil['daftarKategori'] as List?) ?? const [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final adaTanpaDariServer = hasil['adaTanpaKategori'] == true;
      final barisDiperkaya = listRaw
          .map((row) => perkayaKategoriBarisRincian(
                <String, dynamic>{
                  ...row,
                  'total': hitungTotalBarisRincian(row),
                },
                _petaKategoriLokal,
              ))
          .toList();
      final kategoriDariBaris = barisDiperkaya
          .map(kategoriMentahBarisRincian)
          .where((e) => e.isNotEmpty)
          .toList();
      final adaBarisTanpaKat =
          barisDiperkaya.any((r) => kategoriMentahBarisRincian(r).isEmpty);
      final barisTersaring = barisDiperkaya
          .where((r) => cocokFilterKategoriRincian(r, _kategori))
          .toList();
      setStateIfMounted(() {
        _gabungkanOpsiKategori(
          [...opsiKategoriServer, ...kategoriDariBaris],
          adaTanpaKategori: adaTanpaDariServer || adaBarisTanpaKat,
        );
        _data = barisTersaring;
        _totalTransaksi = (hasil['total'] as num?)?.toInt() ?? 0;
        _bolehFilterKasir = hasil['bolehFilterKasir'] != false;
        if (daftarKasir.isNotEmpty) _daftarKasir = daftarKasir;
        if (!_bolehFilterKasir || (_kasir.isEmpty && aktif.isNotEmpty)) {
          _kasir = aktif;
        }
        if (_kasir.isNotEmpty && !_daftarKasir.contains(_kasir)) {
          _daftarKasir = [_kasir, ..._daftarKasir];
        }
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pindah(int h) async {
    setStateIfMounted(() => _halaman = h);
    await _muat();
  }

  Future<void> _terapkan() async {
    setStateIfMounted(() => _halaman = 1);
    await _muatOpsiMetode();
    await _muat();
    if (_modeRekap) await _muatRekap();
  }

  /// Rekap memerlukan SELURUH baris pada filter aktif, bukan hanya halaman yang
  /// sedang tampil -- karena itu pengambilannya dipisah dan diberi penanda muat
  /// tersendiri agar pengguna tahu angkanya sedang dihitung.
  Future<void> _muatRekap() async {
    setStateIfMounted(() => _memuatRekap = true);
    try {
      final semua = await _ambilSemuaBarisRincianProduk(
        _filter,
        petaKategoriProduk: _petaKategoriLokal,
      );
      final kategoriDariSemua = semua.baris
          .map(kategoriMentahBarisRincian)
          .where((e) => e.isNotEmpty)
          .toList();
      final adaTanpaDariSemua =
          semua.baris.any((r) => kategoriMentahBarisRincian(r).isEmpty);
      setStateIfMounted(() {
        _gabungkanOpsiKategori(
          kategoriDariSemua,
          adaTanpaKategori: _kategori.isEmpty ? adaTanpaDariSemua : null,
        );
        _rekap = rekapProdukDariRincian(semua.baris);
        _terpotong = semua.terpotong;
      });
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuatRekap = false);
    }
  }

  int get _totalHalaman => _totalTransaksi <= 0
      ? 1
      : ((_totalTransaksi + _pageSize - 1) ~/ _pageSize);

  double get _totalNilai => _data.fold<double>(
      0, (jumlah, row) => jumlah + ((row['total'] as num?)?.toDouble() ?? 0));

  String get _labelFilterKategoriAktif {
    final k = _kategori.trim();
    if (k.isEmpty) return '';
    if (k == kTokenTanpaKategoriRincian) return 'Tanpa kategori';
    return k;
  }

  String get _subjudulFilter {
    final bagian = <String>[
      if (_cariProduk.trim().isNotEmpty) 'Produk "${_cariProduk.trim()}"',
      if (_labelFilterKategoriAktif.isNotEmpty)
        'Kategori "$_labelFilterKategoriAktif"',
      if (_kasir.trim().isNotEmpty) 'Kasir "${_kasir.trim()}"',
      if (_metode.trim().isNotEmpty) 'Metode "${_metode.trim()}"',
    ];
    return bagian.isEmpty ? '' : ' · ${bagian.join(' · ')}';
  }

  Future<DynamicReportData> _reportData() async {
    final hasil = await _ambilSemuaBarisRincianProduk(
      _filter,
      petaKategoriProduk: _petaKategoriLokal,
    );
    final rows = hasil.baris;
    if (mounted) setStateIfMounted(() => _terpotong = hasil.terpotong);
    final catatanPotong = hasil.terpotong
        ? ' · SEBAGIAN: data melebihi batas unduhan, persempit rentang tanggal'
        : '';
    if (_modeRekap) {
      return DynamicReportData(
        title: 'Rekap Produk Terjual',
        subtitle:
            'Total per produk pada filter aktif$_subjudulFilter$catatanPotong',
        columns: const [
          DynamicReportColumn('produkKode', 'Kode'),
          DynamicReportColumn('produkNama', 'Produk'),
          DynamicReportColumn('kategoriTampil', 'Kategori'),
          DynamicReportColumn('satuan', 'Satuan'),
          DynamicReportColumn('qty', 'Qty Terjual', numeric: true),
          DynamicReportColumn('jumlahTransaksi', 'Jml Transaksi',
              numeric: true),
          DynamicReportColumn('brutoRekap', 'Bruto', numeric: true),
          DynamicReportColumn('diskonRekap', 'Diskon', numeric: true),
          DynamicReportColumn('total', 'Total', numeric: true),
        ],
        rows: rekapProdukDariRincian(rows),
      );
    }
    return DynamicReportData(
      title: 'Rincian Produk Terjual',
      subtitle:
          'Satu baris per produk pada tiap transaksi$_subjudulFilter$catatanPotong',
      columns: const [
        DynamicReportColumn('waktuTampil', 'Waktu'),
        DynamicReportColumn('nomorNota', 'Nota'),
        DynamicReportColumn('kasir', 'Kasir'),
        DynamicReportColumn('metode', 'Metode'),
        DynamicReportColumn('produkKode', 'Kode'),
        DynamicReportColumn('produkNama', 'Produk'),
        DynamicReportColumn('kategoriTampil', 'Kategori'),
        DynamicReportColumn('qtyTampil', 'Qty'),
        DynamicReportColumn('hargaSatuan', 'Harga', numeric: true),
        DynamicReportColumn('diskon', 'Diskon', numeric: true),
        DynamicReportColumn('total', 'Total', numeric: true),
      ],
      rows: rows
          .map((row) => {
                ...row,
                'total': hitungTotalBarisRincian(row),
                'kategoriTampil': labelKategoriRincian(row['kategori']),
                'waktuTampil': _formatWaktu(row['waktu']),
              })
          .toList(),
    );
  }

  Widget _tabelRekap() {
    return AppDataTable(
      minWidth: 860,
      emptyText: 'Belum ada produk terjual pada filter ini.',
      columns: const [
        AppTableColumn('Kode', flex: 2),
        AppTableColumn('Produk', flex: 4),
        AppTableColumn('Kategori', flex: 2),
        AppTableColumn('Qty', flex: 2, align: TextAlign.right),
        AppTableColumn('Transaksi', flex: 2, align: TextAlign.right),
        AppTableColumn('Total', flex: 3, align: TextAlign.right),
      ],
      rows: _rekap
          .map((row) => AppTableRowData(
                cells: [
                  AppTableCell.text('${row['produkKode'] ?? '-'}', flex: 2),
                  AppTableCell.text('${row['produkNama'] ?? '-'}',
                      flex: 4,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  AppTableCell.text(labelKategoriRincian(row['kategori']),
                      flex: 2),
                  AppTableCell.text(
                      '${_angkaRingkasRekap(row['qty'])}'
                      '${(row['satuan'] ?? '').toString().isEmpty ? '' : ' ${row['satuan']}'}',
                      flex: 2,
                      align: TextAlign.right),
                  AppTableCell.text('${row['jumlahTransaksi'] ?? 0}',
                      flex: 2, align: TextAlign.right),
                  AppTableCell.text(_formatRupiah.format(row['total'] ?? 0),
                      flex: 3,
                      align: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ],
              ))
          .toList(),
    );
  }

  static String _angkaRingkasRekap(Object? nilai) {
    final n = (nilai as num?)?.toDouble() ?? 0;
    return n == n.roundToDouble()
        ? n.round().toString()
        : n.toStringAsFixed(2).replaceAll('.', ',');
  }

  Widget _tabel() {
    return AppDataTable(
      minWidth: 1020,
      emptyText: 'Belum ada produk terjual pada rentang ini.',
      columns: const [
        AppTableColumn('Nota', flex: 3),
        AppTableColumn('Produk', flex: 4),
        AppTableColumn('Kategori', flex: 2),
        AppTableColumn('Metode', flex: 2),
        AppTableColumn('Qty', flex: 2),
        AppTableColumn('Harga', flex: 2, align: TextAlign.right),
        AppTableColumn('Total', flex: 2, align: TextAlign.right),
      ],
      rows: _data.map((row) {
        final katLabel = labelKategoriRincian(row['kategori']);
        return AppTableRowData(
          cells: [
            AppTableCell.text(
              '${row['nomorNota'] ?? '-'}',
              flex: 3,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            AppTableCell.text(
              '${row['produkNama'] ?? '-'}',
              flex: 4,
              style: const TextStyle(fontSize: 12.5),
            ),
            AppTableCell.text(
              katLabel,
              flex: 2,
              style: const TextStyle(fontSize: 12),
            ),
            AppTableCell.text(
              '${row['metode'] ?? '-'}',
              flex: 2,
              style: const TextStyle(fontSize: 12),
            ),
            AppTableCell.text('${row['qtyTampil'] ?? row['qty'] ?? '-'}',
                flex: 2),
            AppTableCell.text(_formatRupiah.format(row['hargaSatuan'] ?? 0),
                flex: 2, align: TextAlign.right),
            AppTableCell(
              flex: 2,
              align: TextAlign.right,
              child: _angkaLaporan(context,
                  label: '${row['produkNama'] ?? 'Produk'}',
                  nilai: _formatRupiah.format(row['total'] ?? 0),
                  rincian: {
                    'Nota': '${row['nomorNota'] ?? '-'}',
                    'Waktu': _formatWaktu(row['waktu']),
                    'Kategori': katLabel,
                    'Kasir': '${row['kasir'] ?? '-'}',
                    'Metode': '${row['metode'] ?? '-'}',
                    'Jumlah': '${row['qtyTampil'] ?? row['qty'] ?? '-'}',
                    'Harga satuan':
                        _formatRupiah.format(row['hargaSatuan'] ?? 0),
                    'Diskon': _formatRupiah.format(row['diskon'] ?? 0),
                  },
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w800)),
            ),
          ],
        );
      }).toList(),
      pagination: AppTablePagination(
        halaman: _halaman,
        totalHalaman: _totalHalaman,
        totalData: _totalTransaksi,
        labelData: 'transaksi',
        onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
        onBerikutnya:
            _halaman < _totalHalaman ? () => _pindah(_halaman + 1) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inputCariProduk = TextField(
      key: const ValueKey('filter-rincian-produk-cari'),
      decoration: const InputDecoration(
        isDense: true,
        labelText: 'Cari produk',
        hintText: 'nama atau kode',
        border: OutlineInputBorder(),
      ),
      onChanged: (v) => _cariProduk = v,
      onSubmitted: (_) => _terapkan(),
    );
    final nilaiKategoriTerpilih = _kategori.isEmpty
        ? ''
        : (_kategori == kTokenTanpaKategoriRincian
            ? kTokenTanpaKategoriRincian
            : _daftarKategori.firstWhere(
                (e) => e.toLowerCase() == _kategori.toLowerCase(),
                orElse: () => _kategori,
              ));
    final itemDropdownKategori = <DropdownMenuItem<String>>[
      const DropdownMenuItem<String>(
        value: '',
        child: Text('Semua kategori', overflow: TextOverflow.ellipsis),
      ),
      ..._daftarKategori.map(
        (kat) => DropdownMenuItem<String>(
          value: kat,
          child: Text(kat, overflow: TextOverflow.ellipsis),
        ),
      ),
      if (_adaTanpaKategori || _kategori == kTokenTanpaKategoriRincian)
        const DropdownMenuItem<String>(
          value: kTokenTanpaKategoriRincian,
          child: Text('Tanpa kategori', overflow: TextOverflow.ellipsis),
        ),
    ];
    final dropdownKategoriProduk = DropdownButtonFormField<String>(
      key: ValueKey(
          'filter-rincian-kategori-$nilaiKategoriTerpilih-${itemDropdownKategori.length}'),
      value: nilaiKategoriTerpilih,
      isExpanded: true,
      decoration: const InputDecoration(
        isDense: true,
        labelText: 'Kategori Produk',
        prefixIcon: Icon(Icons.category_outlined),
        border: OutlineInputBorder(),
      ),
      items: itemDropdownKategori,
      onChanged: (v) {
        final baru = v ?? '';
        if (baru == _kategori) return;
        setStateIfMounted(() => _kategori = baru);
        _terapkan();
      },
    );
    final dropdownKasir = DropdownButtonFormField<String>(
      value: _kasir.isEmpty && !_bolehFilterKasir ? null : _kasir,
      isExpanded: true,
      decoration: const InputDecoration(
          isDense: true,
          labelText: 'Kasir',
          prefixIcon: Icon(Icons.person_outline),
          border: OutlineInputBorder()),
      items: [
        if (_bolehFilterKasir)
          const DropdownMenuItem(value: '', child: Text('Semua kasir')),
        ..._daftarKasir.map((k) => DropdownMenuItem(value: k, child: Text(k))),
      ],
      onChanged: _bolehFilterKasir
          ? (v) {
              final baru = v ?? '';
              if (baru == _kasir) return;
              setStateIfMounted(() => _kasir = baru);
              _terapkan();
            }
          : null,
    );
    final dropdownMetode = DropdownButtonFormField<String>(
      value: _metode.isEmpty ? '' : _metode,
      isExpanded: true,
      decoration: const InputDecoration(
          isDense: true,
          labelText: 'Metode Bayar',
          prefixIcon: Icon(Icons.account_balance_wallet_outlined),
          border: OutlineInputBorder()),
      items: [
        const DropdownMenuItem(value: '', child: Text('Semua metode')),
        ..._daftarMetode.map((m) => DropdownMenuItem(value: m, child: Text(m))),
      ],
      onChanged: (v) {
        final baru = v ?? '';
        if (baru == _metode) return;
        setStateIfMounted(() => _metode = baru);
        _terapkan();
      },
    );

    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          _FilterTanggal(
            mulai: _mulai,
            sampai: _sampai,
            onMulaiBerubah: (d) => setStateIfMounted(() => _mulai = d),
            onSampaiBerubah: (d) => setStateIfMounted(() => _sampai = d),
            onTerapkan: _terapkan,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 820) {
                  return Row(children: [
                    Expanded(child: inputCariProduk),
                    const SizedBox(width: 8),
                    Expanded(child: dropdownKategoriProduk),
                    const SizedBox(width: 8),
                    Expanded(child: dropdownKasir),
                    const SizedBox(width: 8),
                    Expanded(child: dropdownMetode),
                  ]);
                }
                if (constraints.maxWidth >= 520) {
                  return Column(children: [
                    Row(children: [
                      Expanded(child: inputCariProduk),
                      const SizedBox(width: 8),
                      Expanded(child: dropdownKategoriProduk),
                    ]),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: dropdownKasir),
                      const SizedBox(width: 8),
                      Expanded(child: dropdownMetode),
                    ]),
                  ]);
                }
                return Column(children: [
                  inputCariProduk,
                  const SizedBox(height: 8),
                  dropdownKategoriProduk,
                  const SizedBox(height: 8),
                  dropdownKasir,
                  const SizedBox(height: 8),
                  dropdownMetode,
                ]);
              },
            ),
          ),
          if (!_bolehFilterKasir && !_memuat)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                'Akun kasir hanya dapat melihat rincian produk miliknya sendiri.',
                style: TextStyle(fontSize: 12, color: Colors.orange),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Wrap(spacing: 8, children: [
              ChoiceChip(
                label: const Text('Rincian'),
                selected: !_modeRekap,
                onSelected: (_) => setStateIfMounted(() => _modeRekap = false),
              ),
              ChoiceChip(
                label: const Text('Rekap per produk'),
                selected: _modeRekap,
                onSelected: (_) {
                  setStateIfMounted(() => _modeRekap = true);
                  _muatRekap();
                },
              ),
            ]),
          ),
          if (_terpotong)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Data pada filter ini melebihi batas unduhan, sehingga hasil '
                  'ekspor/rekap TIDAK lengkap. Persempit rentang tanggal atau '
                  'saring per produk / kasir.',
                  style: TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          if (_memuat || _error != null)
            _kartuStatusMuat(memuat: _memuat, error: _error, onCoba: _muat)
          else if (_modeRekap) ...[
            if (_memuatRekap)
              _kartuStatusMuat(memuat: true, error: null, onCoba: _muatRekap)
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _tabelRekap(),
              ),
            if (!_memuatRekap && _rekap.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Text(
                  '${_rekap.length} produk · total '
                  '${_formatRupiah.format(_rekap.fold<double>(0, (j, r) => j + (r['total'] as double)))}'
                  ' — dihitung dari seluruh transaksi pada filter aktif',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSecondaryOf(context)),
                ),
              ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _tabel(),
            ),
            if (_data.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Text(
                  '${_data.length} baris produk pada halaman ini '
                  '· total ${_formatRupiah.format(_totalNilai)}',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSecondaryOf(context)),
                ),
              ),
          ],
          _AnalitikLaporanFooter(statistik: widget.statistik),
        ],
      ),
    );
  }
}
