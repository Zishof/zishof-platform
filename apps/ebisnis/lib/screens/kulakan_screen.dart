import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_db/core_db.dart';
import 'package:core_hw/core_hw.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../api_client.dart';
import '../parse_util.dart';
import '../sesi.dart';
import '../widgets/app_shell.dart';
import '../widgets/app_components.dart';
import '../widgets/aksi_baris_menu.dart';
import '../widgets/kilau_perubahan.dart';
import '../widgets/pencarian_produk_banbox.dart';
import '../theme/app_colors.dart';
import '../widgets/safe_state.dart';
import '../services/diff_daftar_lokal.dart';
import '../services/master_offline.dart';
import '../services/pencarian_produk_lokal.dart';
import '../widgets/proses_simpan_master.dart';
import '../services/simple_xlsx.dart';
import 'retur_pembelian_screen.dart';
import 'kulakan_bulk_entry_screen.dart';
import 'pengadaan_cetak_util.dart';
import '../widgets/jejak_galat.dart';
import '../services/simpan_berkas_helper.dart';

final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
final _formatAngka = NumberFormat.decimalPattern('id_ID');
final _formatTanggal = DateFormat('dd/MM/yyyy');

/// Menghitung estimasi HPP Master per satuan dasar saat menyimpan faktur kulakan,
/// agar ketika ada sisa stok lama dengan harga beli lebih tinggi lalu masuk stok
/// baru yang mendapat diskon supplier (kasus TokoQu Al-Bahjah An Nahl), nilai
/// struk kulakan tetap cocok 100% dengan nota fisik tanpa menjatuhkan HPP stok lama.
double hitungEstimasiHppMasterKulakan({
  required String modeUpdateHpp,
  required double stokLamaDasar,
  required double hppLamaDasar,
  required double qtyBaruDasar,
  required double hargaNormalDasar,
  required double hargaNettoDasar,
}) {
  final stokAman = stokLamaDasar > 0 ? stokLamaDasar : 0.0;
  final hppAman = hppLamaDasar > 0 ? hppLamaDasar : 0.0;
  final mode = modeUpdateHpp.trim().toUpperCase();
  if (mode == 'PERTAHANKAN_HARGA_LAMA') {
    return hppAman > 0
        ? (hppAman > hargaNormalDasar ? hppAman : hargaNormalDasar)
        : hargaNormalDasar;
  }
  if (mode == 'HARGA_FAKTUR_TERAKHIR') {
    return hargaNettoDasar;
  }
  // Default: RATA_RATA_STOK (Moving Weighted Average)
  if (stokAman > 0.0001 && hppAman > 0 && qtyBaruDasar > 0) {
    return (((stokAman * hppAman) + (qtyBaruDasar * hargaNettoDasar)) /
                (stokAman + qtyBaruDasar) *
            100)
        .roundToDouble() /
        100;
  }
  return hargaNettoDasar;
}

/// Item satu baris produk yang SUDAH ditambahkan ke faktur yang SEDANG disusun --
/// murni state lokal, belum tersimpan ke server sampai "Simpan Faktur" ditekan.
class _ItemFaktur {
  final int produkId;
  final String nama;
  final String kode;
  final double qty;
  final double harga;
  final double diskonBaris;

  /// Null means that invoice entry must preserve the product's current sale price.
  final double? hargaJualBaru;
  final int? satuanInputId;
  final String satuanInputNama;
  final String satuanDasarNama;
  final double faktorKonversi;
  final String? nomorBatch;
  final DateTime? tanggalProduksi;
  final DateTime? tanggalExpired;
  _ItemFaktur(
      {required this.produkId,
      required this.nama,
      required this.kode,
      required this.qty,
      required this.harga,
      this.diskonBaris = 0,
      this.hargaJualBaru,
      this.satuanInputId,
      this.satuanInputNama = '',
      this.satuanDasarNama = '',
      this.faktorKonversi = 1,
      this.nomorBatch,
      this.tanggalProduksi,
      this.tanggalExpired});
  double get subtotalKotor => qty * harga;
  double get total =>
      ((qty * harga) - diskonBaris).clamp(0, double.infinity).toDouble();
  double get hargaNettoSatuan => qty > 0 ? (total / qty) : harga;
}

/// Layar Kulakan (gap-closure 2026-08-11: restrukturisasi per-Faktur, permintaan user) --
/// header (Nomor Faktur/Tanggal/Supplier) diisi SEKALI, diikuti banyak baris produk sebelum
/// disimpan sbg satu transaksi (`kulakan_faktur_simpan`). Sekarang 2 tab: "Kulakan" (form+riwayat
/// per-faktur) dan "Retur Pembelian" (barang kembali ke supplier, layar terpisah [ReturPembelianTab]).
class KulakanScreen extends StatefulWidget {
  const KulakanScreen({super.key});
  @override
  State<KulakanScreen> createState() => _KulakanScreenState();
}

class _KulakanScreenState extends State<KulakanScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.kulakan,
      judul: 'Kulakan',
      subjudul: 'Catat pengadaan/pembelian stok dari supplier',
      scrollable: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            controller: _tab,
            labelColor: AppColors.primary,
            unselectedLabelColor: AppColors.textSecondaryOf(context),
            indicatorColor: AppColors.primary,
            tabs: const [
              Tab(text: 'Kulakan'),
              Tab(text: 'Retur Pembelian'),
            ],
          ),
          Expanded(
            child: TabBarView(controller: _tab, children: const [
              _TabKulakanFaktur(),
              ReturPembelianTab(),
            ]),
          ),
        ],
      ),
    );
  }
}

class _TabKulakanFaktur extends StatefulWidget {
  const _TabKulakanFaktur();
  @override
  State<_TabKulakanFaktur> createState() => _TabKulakanFakturState();
}

class _TabKulakanFakturState extends State<_TabKulakanFaktur> with JejakGalat {
  static const _pageSize = 15;

  // ==== Header faktur (diisi SEKALI, diikuti banyak baris produk) ====
  int? _fakturIdDiedit;
  String? _nomorFakturAsliDiedit;
  final _fakturController = TextEditingController();
  final _totalManualController = TextEditingController();
  final _keteranganController = TextEditingController();
  DateTime _tanggalFaktur = DateTime.now();
  Map<String, dynamic>? _supplierTerpilih;

  // ==== Tambah baris produk (belum tersimpan -- lokal saja sampai "Simpan Faktur") ====
  final _barcodeController = TextEditingController();
  String _modeUpdateHpp = 'RATA_RATA_STOK';

  /// KULAKAN 2 LANGKAH (permintaan Pak Fikri, 24-12-2026): bila true, faktur
  /// disimpan sebagai USULAN dan STOK BELUM bertambah sampai disetujui pada
  /// tab Riwayat Faktur (tombol "Setujui" / "Tolak").
  bool _ajukanPersetujuan = false;
  final _qtyController = TextEditingController();
  final _hargaController = TextEditingController();
  final _diskonBarisController = TextEditingController();
  final _hargaJualBaruController = TextEditingController();
  final _batchController = TextEditingController();
  bool _kelolaBatch = true;
  DateTime? _tanggalProduksi;
  DateTime? _tanggalExpired;
  bool _mencari = false;
  String? _errorForm;
  Map<String, dynamic>? _produkDitemukan;
  final List<_ItemFaktur> _itemsFaktur = [];
  bool _menyimpanFaktur = false;
  VoidCallback? _refreshHalamanEntri;

  // ==== Riwayat (per-faktur) ====
  bool _memuatRiwayat = true;
  String? _errorRiwayat;
  List<Map<String, dynamic>> _riwayat = [];
  int _halaman = 1;
  int _total = 0;
  String _kataKunciRiwayat = '';
  // Diff emisi baca lokal-dulu (daftarCacheDulu) -- menggerakkan kilau baris
  // + banner "pembaruan dari server" (faktur yang dicatat petugas lain).
  final DiffDaftarLokal _diff = DiffDaftarLokal();

  /// Kunci satu baris utk [KilauBaris]. Riwayat faktur kulakan TIDAK punya
  /// kolom 'id' -- identitasnya `fakturId` (dipakai juga oleh
  /// `kulakan_faktur_detail`), atau `_kunci` bila barisnya adalah draf lokal
  /// yang masih mengantre di outbox_master. MasterOffline menyusun kunci
  /// diff-nya sbg `namaKolom=nilai` (lihat MasterOffline.kunciBaris) sehingga
  /// format di sini WAJIB memakai MasterOffline.kunciBaris(f, 'fakturId').
  String get _kunciCacheRiwayatKulakan {
    final idToko = Sesi.instance.idTokoTerpilih;
    return idToko == null || idToko <= 0
        ? 'master:kulakan_faktur'
        : 'master:kulakan_faktur:$idToko';
  }

  String _formatTanggalTabelRiwayat(Object? raw) {
    final s = '${raw ?? ''}'.trim();
    if (s.isEmpty) return '-';
    if (s.contains('T')) {
      final dt = DateTime.tryParse(s);
      if (dt != null) return DateFormat('yyyy-MM-dd HH:mm').format(dt);
    }
    return s;
  }

  String _kunciKilau(Map<String, dynamic> f) =>
      MasterOffline.kunciBaris(f, 'fakturId');

  void _setStateEntri(VoidCallback fn) {
    setStateIfMounted(fn);
    _refreshHalamanEntri?.call();
  }

  FaseSinkron? _faseSinkronTerakhir;

  @override
  void initState() {
    super.initState();
    _faseSinkronTerakhir = MasterOffline.status.value.fase;
    MasterOffline.status.addListener(_saatStatusSinkronBerubah);
    MasterOffline.revisiBaris.addListener(_saatRevisiBarisBerubah);
    _muatRiwayat();
  }

  void _saatRevisiBarisBerubah() {
    if (mounted) _setStateEntri(() {});
  }

  void _saatStatusSinkronBerubah() {
    final faseBaru = MasterOffline.status.value.fase;
    final berubahKeTersinkron = faseBaru == FaseSinkron.baruTersinkron &&
        _faseSinkronTerakhir != FaseSinkron.baruTersinkron;
    final antreanBerkurang = _faseSinkronTerakhir == FaseSinkron.mengirim &&
        faseBaru != FaseSinkron.mengirim &&
        MasterOffline.terkirimPadaFlushTerakhir > 0;
    _faseSinkronTerakhir = faseBaru;
    if ((berubahKeTersinkron || antreanBerkurang) && mounted) {
      _muatRiwayat();
    }
  }

  @override
  void dispose() {
    MasterOffline.status.removeListener(_saatStatusSinkronBerubah);
    MasterOffline.revisiBaris.removeListener(_saatRevisiBarisBerubah);
    _fakturController.dispose();
    _totalManualController.dispose();
    _keteranganController.dispose();
    _barcodeController.dispose();
    _qtyController.dispose();
    _hargaController.dispose();
    _diskonBarisController.dispose();
    _hargaJualBaruController.dispose();
    _batchController.dispose();
    super.dispose();
  }

  Future<void> _muatRiwayat() async {
    if (!mounted) return;
    _setStateEntri(() {
      _memuatRiwayat = true;
      _errorRiwayat = null;
    });
    try {
      // BACA LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot cache tampil
      // seketika, hasil server menyusul + diff utk kilau baris. Jalur SIMPAN
      // FAKTUR tetap online-only lewat ApiClient (transaksional).
      await MasterOffline.daftarCacheDulu(
          'kulakan_faktur_list',
          {
            'page': _halaman,
            'page_size': _pageSize,
            if (_kataKunciRiwayat.isNotEmpty) 'keyword': _kataKunciRiwayat,
          },
          _kunciCacheRiwayatKulakan,
          kolomKunci: 'fakturId', onData: (hasil) {
        if (!mounted) return;
        _setStateEntri(() {
          _riwayat = _diff.terapkan(hasil);
          _total = _diff.total ?? _riwayat.length;
          _memuatRiwayat = false;
        });
      });
    } catch (e) {
      if (!mounted) return;
      _setStateEntri(() => _errorRiwayat = terapkanGalat(e));
    } finally {
      if (mounted) _setStateEntri(() => _memuatRiwayat = false);
    }
  }

  Future<void> _pindah(int h) async {
    _halaman = h;
    await _muatRiwayat();
  }

  Future<void> _cariProduk(String barcode) async {
    final kode = barcode.trim();
    if (kode.isEmpty) return;
    if (!mounted) return;
    _setStateEntri(() {
      _mencari = true;
      _errorForm = null;
      _produkDitemukan = null;
    });
    try {
      final hasil =
          await ApiClient.instance.aksi('so_produk_scan', {'barcode': kode});
      if (!mounted) return;
      _setStateEntri(() {
        _produkDitemukan = hasil;
        _qtyController.clear();
        _hargaController.clear();
        _diskonBarisController.clear();
        _hargaJualBaruController.clear();
        if (!Sesi.instance.bolehUbahHargaKulakan) {
          // Akun ini tidak boleh mengubah harga, jadi kolomnya tampil sbg
          // label. Nilainya diisikan otomatis dari harga penerimaan terakhir
          // (jatuh ke harga beli master bila belum pernah diterima) supaya
          // penerimaan barang tetap bisa diselesaikan tanpa mengetik harga.
          final terakhir =
              (hasil['hargaBeliTerakhir'] as num?)?.toDouble() ?? 0;
          final faktor =
              (hasil['faktorPembelianKeDasar'] as num?)?.toDouble() ?? 1;
          final master =
              ((hasil['hargaBeli'] as num?)?.toDouble() ?? 0) * faktor;
          final dipakai = terakhir > 0 ? terakhir : master;
          if (dipakai > 0) {
            _hargaController.text = dipakai.toStringAsFixed(0);
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      final lokal = await cariProdukLokalPersis(kode);
      if (!mounted) return;
      if (lokal != null) {
        _setStateEntri(() {
          _produkDitemukan = lokal;
          _qtyController.clear();
          _hargaController.clear();
          _diskonBarisController.clear();
          _hargaJualBaruController.clear();
          _errorForm = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Produk ditemukan dari cache lokal. Isi harga beli '
              'sesuai faktur, lalu tekan Sinkronkan agar master server '
              'diperbarui.'),
        ));
      } else {
        _setStateEntri(() => _errorForm = terapkanGalat(e));
      }
    } finally {
      if (mounted) _setStateEntri(() => _mencari = false);
    }
  }

  bool get _bolehTambahProdukCepat =>
      Sesi.instance.bolehKelola ||
      Sesi.instance.bolehEntriKulakan ||
      Sesi.instance.bolehAksiPos('produk', 'create');

  Future<void> _bukaDialogMasterProdukCepat({String kodeAwal = ''}) async {
    final teksAwal = kodeAwal.trim();
    final adalahBarcodeAngka = RegExp(r'^[0-9]{6,}$').hasMatch(teksAwal);
    final kodeOtomatis =
        'PRD-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    final kodeCtrl = TextEditingController(
      text: adalahBarcodeAngka ? teksAwal : kodeOtomatis,
    );
    final barcodeCtrl =
        TextEditingController(text: adalahBarcodeAngka ? teksAwal : '');
    final namaCtrl =
        TextEditingController(text: adalahBarcodeAngka ? '' : teksAwal);
    final hargaBeliCtrl = TextEditingController();
    final diskonBarisCtrl = TextEditingController();
    final hargaJualCtrl = TextEditingController();
    final qtyAwalCtrl = TextEditingController(text: '1');
    final batchDialogCtrl = TextEditingController();
    DateTime? expiredDialog;
    bool pakaiBatchDialog = false;

    List<Map<String, dynamic>> daftarKategori = const [];
    int? kategoriId;
    try {
      final resKat = await MasterOffline.daftarDenganCache(
        'jenis_produk_list',
        const {'page': 1, 'page_size': 100},
        'master:jenis_produk',
      );
      daftarKategori = ((resKat['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (daftarKategori.isNotEmpty) {
        kategoriId = (daftarKategori.first['id'] as num?)?.toInt();
      }
    } catch (_) {}

    List<Map<String, dynamic>> daftarUom = const [];
    int? satuanId;
    String satuanNama = 'Pcs';
    try {
      // Keluhan grup "Bidang Ekopel C1" 24-12-2026: "bagian satuan/UOM nya ga
      // muncul semua, sebelumnya sudah tambahkan pcs tapi belum muncul".
      // Sebelumnya hanya kirim {'hanya_aktif': true} -> server memakai page_size
      // default 25 dan urut nama, sementara di data banyak nama UOM ganda
      // (BALL/Bnd/DUS/gram x3) -> 25 baris pertama habis oleh duplikat dan "Pcs"
      // tidak pernah tampil. Minta daftar penuh (tanpa_paging) + ukuran besar,
      // sama seperti layar Produk/Keranjang.
      final resUom = await MasterOffline.daftarDenganCache(
        'uom_list',
        const {'hanya_aktif': true, 'tanpa_paging': true, 'page': 1, 'page_size': 500},
        'master:uom:aktif',
      );
      daftarUom = ((resUom['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (daftarUom.isNotEmpty) {
        final pcs = daftarUom.where((u) {
          final nm = '${u['nama'] ?? ''}'.trim().toLowerCase();
          return nm == 'pcs' || nm == 'buah' || nm == 'unit';
        });
        final defaultUom = pcs.isNotEmpty ? pcs.first : daftarUom.first;
        satuanId = (defaultUom['id'] as num?)?.toInt();
        final nm = '${defaultUom['nama'] ?? ''}'.trim();
        if (nm.isNotEmpty) satuanNama = nm;
      }
    } catch (_) {}

    if (!mounted) {
      kodeCtrl.dispose();
      barcodeCtrl.dispose();
      namaCtrl.dispose();
      hargaBeliCtrl.dispose();
      diskonBarisCtrl.dispose();
      hargaJualCtrl.dispose();
      qtyAwalCtrl.dispose();
      batchDialogCtrl.dispose();
      return;
    }

    String? galatDialog;
    final hasilDialog = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) => AlertDialog(
          title: const Text(
            'Tambah Produk Baru & Masukkan ke Faktur',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Isi data produk baru sekali saja — otomatis tersimpan ke Master Produk dan langsung masuk ke daftar barang faktur ini.',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                  if (galatDialog != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        galatDialog!,
                        style:
                            TextStyle(color: AppColors.danger, fontSize: 12.5),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: barcodeCtrl,
                          onChanged: (val) {
                            final bc = val.trim();
                            final kdSaatIni = kodeCtrl.text.trim();
                            if (bc.isNotEmpty &&
                                (kdSaatIni.isEmpty ||
                                    kdSaatIni
                                        .toUpperCase()
                                        .startsWith('PRD-'))) {
                              kodeCtrl.text = bc;
                            }
                            setStateDialog(() {});
                          },
                          decoration: const InputDecoration(
                            labelText: 'Barcode Produk (scan / ketik)',
                            hintText: 'Kosongkan bila tanpa barcode',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: kodeCtrl,
                          onChanged: (_) => setStateDialog(() {}),
                          decoration: InputDecoration(
                            labelText: 'Kode / SKU *',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: kodeCtrl.text
                                    .trim()
                                    .toUpperCase()
                                    .startsWith('PRD-')
                                ? IconButton(
                                    tooltip:
                                        'Kosongkan kode otomatis untuk isi manual',
                                    icon: const Icon(Icons.clear, size: 16),
                                    onPressed: () {
                                      kodeCtrl.clear();
                                      setStateDialog(() {});
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ],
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
                  if (daftarKategori.isNotEmpty || daftarUom.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (daftarKategori.isNotEmpty)
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              value: kategoriId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Jenis / Kategori',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: daftarKategori
                                  .map((k) => DropdownMenuItem<int>(
                                        value: (k['id'] as num).toInt(),
                                        child: Text('${k['nama'] ?? ''}',
                                            overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) =>
                                  setStateDialog(() => kategoriId = v),
                            ),
                          ),
                        if (daftarKategori.isNotEmpty && daftarUom.isNotEmpty)
                          const SizedBox(width: 8),
                        if (daftarUom.isNotEmpty)
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              value: satuanId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Satuan / UOM',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: daftarUom
                                  .map((u) => DropdownMenuItem<int>(
                                        value: (u['id'] as num).toInt(),
                                        child: Text('${u['nama'] ?? ''}',
                                            overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) => setStateDialog(() {
                                satuanId = v;
                                final cocok =
                                    daftarUom.where((u) => u['id'] == v);
                                if (cocok.isNotEmpty) {
                                  satuanNama =
                                      '${cocok.first['nama'] ?? 'Pcs'}'.trim();
                                }
                              }),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: hargaBeliCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Harga Beli Satuan (Rp) *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: hargaJualCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Harga Jual (Rp) *',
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
                          controller: qtyAwalCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText:
                                'Qty Masuk Faktur (0 = hanya simpan master)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: diskonBarisCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Diskon Baris (Rp, opsional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    value: pakaiBatchDialog,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Isi Nomor Batch & Tanggal Kedaluwarsa (opsional)',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    onChanged: (v) =>
                        setStateDialog(() => pakaiBatchDialog = v ?? false),
                  ),
                  if (pakaiBatchDialog) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: batchDialogCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nomor Batch *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final pilih = await showDatePicker(
                                context: ctx,
                                initialDate: expiredDialog ??
                                    DateTime.now()
                                        .add(const Duration(days: 365)),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                              );
                              if (pilih != null) {
                                setStateDialog(() => expiredDialog = pilih);
                              }
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Tgl Kedaluwarsa *',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              child: Text(expiredDialog == null
                                  ? 'Pilih tanggal'
                                  : _formatTanggal.format(expiredDialog!)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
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
              label: const Text('Simpan & Tambah ke Faktur'),
              onPressed: () {
                final barcodeInput = barcodeCtrl.text.trim();
                var kode = kodeCtrl.text.trim();
                if (kode.isEmpty && barcodeInput.isNotEmpty) {
                  kode = barcodeInput;
                }
                final barcodeEfektif = barcodeInput.isNotEmpty
                    ? barcodeInput
                    : (!kode.toUpperCase().startsWith('PRD-') ? kode : '');
                final nama = namaCtrl.text.trim();
                final hb = parseDesimal(hargaBeliCtrl.text) ?? 0;
                final hj = parseDesimal(hargaJualCtrl.text) ?? 0;
                final qty = parseDesimal(qtyAwalCtrl.text) ?? 0;
                final diskon = (parseDesimal(diskonBarisCtrl.text) ?? 0)
                    .clamp(0.0, double.infinity);
                if (kode.isEmpty || nama.isEmpty) {
                  setStateDialog(
                      () => galatDialog = 'Kode/Barcode dan Nama produk wajib diisi.');
                  return;
                }
                if (hb <= 0 || hj <= 0) {
                  setStateDialog(() => galatDialog =
                      'Harga beli dan harga jual wajib lebih dari 0.');
                  return;
                }
                if (qty > 0 && diskon >= (qty * hb)) {
                  setStateDialog(() => galatDialog =
                      'Diskon baris harus lebih kecil dari subtotal barang.');
                  return;
                }
                if (pakaiBatchDialog &&
                    qty > 0 &&
                    (batchDialogCtrl.text.trim().isEmpty ||
                        expiredDialog == null)) {
                  setStateDialog(() => galatDialog =
                      'Lengkapi Nomor Batch dan Tanggal Kedaluwarsa atau matikan centang batch.');
                  return;
                }
                Navigator.pop(ctx, {
                  'kode': kode,
                  'barcode': barcodeEfektif,
                  'nama': nama,
                  'kategori_id': kategoriId,
                  'satuan_id': satuanId,
                  'satuan_nama': satuanNama,
                  'harga_beli': hb,
                  'harga_jual': hj,
                  'qty': qty,
                  'diskon_baris': diskon,
                  'nomor_batch':
                      pakaiBatchDialog ? batchDialogCtrl.text.trim() : null,
                  'tanggal_expired': pakaiBatchDialog ? expiredDialog : null,
                });
              },
            ),
          ],
        ),
      ),
    );

    kodeCtrl.dispose();
    barcodeCtrl.dispose();
    namaCtrl.dispose();
    hargaBeliCtrl.dispose();
    diskonBarisCtrl.dispose();
    hargaJualCtrl.dispose();
    qtyAwalCtrl.dispose();
    batchDialogCtrl.dispose();
    if (hasilDialog == null || !mounted) return;

    try {
      final qtyInput = (hasilDialog['qty'] as double?) ?? 0;
      final hbInput = hasilDialog['harga_beli'] as double;
      final diskonInput = (hasilDialog['diskon_baris'] as double?) ?? 0;
      final hjInput = hasilDialog['harga_jual'] as double;
      final hppAwalMaster = (_modeUpdateHpp == 'PERTAHANKAN_HARGA_LAMA' ||
              qtyInput <= 0 ||
              diskonInput <= 0)
          ? hbInput
          : (((qtyInput * hbInput) - diskonInput) / qtyInput);
      final idSementara = MasterOffline.idSementaraBaru();
      final simpan = await prosesSimpanMaster(
        context,
        aksi: 'produk_simpan',
        kunci: 'produk:kulakan_cepat:${DateTime.now().microsecondsSinceEpoch}',
        idLokal: idSementara,
        entitas: 'produk',
        batasTungguKirim: const Duration(seconds: 6),
        body: {
          'kode': hasilDialog['kode'],
          'barcode': hasilDialog['barcode'],
          'nama': hasilDialog['nama'],
          if (hasilDialog['kategori_id'] != null)
            'kategori_id': hasilDialog['kategori_id'],
          if (hasilDialog['satuan_id'] != null)
            'satuan_id': hasilDialog['satuan_id']
          else
            'satuan_nama': '${hasilDialog['satuan_nama'] ?? 'Pcs'}',
          if (_supplierTerpilih != null)
            'pemasok_nama': '${_supplierTerpilih!['nama'] ?? ''}'.trim(),
          'harga_beli': hppAwalMaster,
          'harga_jual': hjInput,
          'stok': 0,
          'aktif': true,
          'jenis_item': 'JUAL',
          'bahan_baku': const [],
          'ekstra_pilihan': const [],
          'kemasan': const [],
        },
      );
      final idProdukFinal = (simpan['id'] as num?)?.toInt() ?? idSementara;
      final uomNama = '${hasilDialog['satuan_nama'] ?? 'Pcs'}'.trim();
      final idTokoCache = Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId;
      await CoreDb.instance.upsertProdukCache(
        [
          {
            'id': idProdukFinal,
            if (idTokoCache != null) 'toko_id': idTokoCache,
            'kode': hasilDialog['kode'],
            'barcode': '${hasilDialog['barcode'] ?? ''}'.isEmpty
                ? hasilDialog['kode']
                : hasilDialog['barcode'],
            'nama': hasilDialog['nama'],
            'harga_jual': hjInput,
            'stok': 0.0,
            'kategori_id': hasilDialog['kategori_id'],
            'aktif': 1,
            'jenis_item': 'JUAL',
          }
        ],
        tokoId: idTokoCache,
      );
      MasterOffline.revisiBaris.value++;
      if (!mounted) return;
      _setStateEntri(() {
        _errorForm = null;
        _barcodeController.clear();
        if (qtyInput > 0) {
          _itemsFaktur.add(_ItemFaktur(
            produkId: idProdukFinal,
            nama: '${hasilDialog['nama']}',
            kode: '${hasilDialog['kode']}',
            qty: qtyInput,
            harga: hbInput,
            diskonBaris: diskonInput,
            hargaJualBaru: hjInput,
            satuanInputId: hasilDialog['satuan_id'] as int?,
            satuanInputNama: uomNama.isEmpty ? 'satuan' : uomNama,
            satuanDasarNama: uomNama,
            nomorBatch: hasilDialog['nomor_batch'] as String?,
            tanggalExpired: hasilDialog['tanggal_expired'] as DateTime?,
          ));
          _produkDitemukan = null;
        } else {
          _produkDitemukan = {
            'produkId': idProdukFinal,
            'kode': hasilDialog['kode'],
            'barcode': hasilDialog['barcode'],
            'nama': hasilDialog['nama'],
            'stokSistem': 0,
            'hargaBeli': hppAwalMaster,
            'hargaJual': hjInput,
            'satuanPembelianNama': uomNama.isEmpty ? 'Pcs' : uomNama,
            'satuanDasarNama': uomNama.isEmpty ? 'Pcs' : uomNama,
            'faktorPembelianKeDasar': 1,
          };
          _hargaController.text = hbInput.toStringAsFixed(0);
        }
      });
      if (mounted && qtyInput > 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            'Produk "${hasilDialog['nama']}" tersimpan dan langsung ditambahkan ke faktur.',
          ),
        ));
      }
    } catch (e) {
      if (mounted) {
        _setStateEntri(() => _errorForm = terapkanGalat(e));
      }
    }
  }

  Future<void> _scanKamera() async {
    final kode = await BarcodeScannerScreen.pindai(context,
        judul: 'Scan Barcode Produk');
    if (!mounted) return;
    if (kode != null) {
      _barcodeController.text = kode;
      await _cariProduk(kode);
    }
  }

  void _tambahKeDaftar() {
    final p = _produkDitemukan;
    if (p == null) return;
    final qty = parseDesimal(_qtyController.text);
    final harga = parseDesimal(_hargaController.text);
    if (qty == null || qty <= 0) {
      _setStateEntri(() => _errorForm = 'Jumlah masuk harus lebih dari 0.');
      return;
    }
    if (harga == null || harga <= 0) {
      _setStateEntri(
          () => _errorForm = 'Harga beli satuan harus lebih dari 0.');
      return;
    }
    final diskonTeks = _diskonBarisController.text.trim();
    final diskonBaris =
        diskonTeks.isEmpty ? 0.0 : (parseDesimal(diskonTeks) ?? -1);
    if (diskonBaris < 0 || diskonBaris >= (qty * harga)) {
      _setStateEntri(() => _errorForm =
          'Diskon baris harus >= 0 dan lebih kecil dari subtotal barang (${_formatRupiah.format(qty * harga)}).');
      return;
    }
    final hargaJualText = _hargaJualBaruController.text.trim();
    final hargaJualBaru =
        hargaJualText.isEmpty ? null : parseDesimal(hargaJualText);
    if (hargaJualText.isNotEmpty &&
        (!Sesi.instance.bolehUbahHargaKulakan ||
            hargaJualBaru == null ||
            hargaJualBaru <= 0)) {
      _setStateEntri(() => _errorForm =
          'Harga jual baru harus lebih dari 0 dan akun harus berwenang mengubah harga.');
      return;
    }
    if (_kelolaBatch &&
        (_batchController.text.trim().isEmpty || _tanggalExpired == null)) {
      _setStateEntri(() => _errorForm =
          'Nomor batch dan tanggal kedaluwarsa wajib diisi untuk stok terpantau.');
      return;
    }
    _setStateEntri(() {
      _itemsFaktur.add(_ItemFaktur(
        produkId: p['produkId'] as int,
        nama: '${p['nama'] ?? ''}',
        kode: '${p['kode'] ?? ''}',
        qty: qty,
        harga: harga,
        diskonBaris: diskonBaris,
        hargaJualBaru: hargaJualBaru,
        satuanInputId: (p['satuanPembelianId'] as num?)?.toInt(),
        satuanInputNama: '${p['satuanPembelianNama'] ?? ''}',
        satuanDasarNama: '${p['satuanDasarNama'] ?? ''}',
        faktorKonversi: (p['faktorPembelianKeDasar'] as num?)?.toDouble() ?? 1,
        nomorBatch: _kelolaBatch ? _batchController.text.trim() : null,
        tanggalProduksi: _kelolaBatch ? _tanggalProduksi : null,
        tanggalExpired: _kelolaBatch ? _tanggalExpired : null,
      ));
      _produkDitemukan = null;
      _barcodeController.clear();
      _qtyController.clear();
      _hargaController.clear();
      _diskonBarisController.clear();
      _hargaJualBaruController.clear();
      _batchController.clear();
      _tanggalProduksi = null;
      _tanggalExpired = null;
      _errorForm = null;
    });
  }

  Future<void> _pilihTanggalBatch({required bool expired}) async {
    final sekarang = DateTime.now();
    final hasil = await showDatePicker(
      context: context,
      initialDate: expired
          ? (_tanggalExpired ?? sekarang.add(const Duration(days: 365)))
          : (_tanggalProduksi ?? sekarang),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (hasil != null) {
      _setStateEntri(
          () => expired ? _tanggalExpired = hasil : _tanggalProduksi = hasil);
    }
  }

  void _hapusDariDaftar(int index) {
    _setStateEntri(() => _itemsFaktur.removeAt(index));
  }

  void _ubahQtyDaftar(int index, double delta) {
    if (index < 0 || index >= _itemsFaktur.length) return;
    final lama = _itemsFaktur[index];
    final baruQty = lama.qty + delta;
    if (baruQty <= 0) {
      _hapusDariDaftar(index);
      return;
    }
    _setStateEntri(() {
      final propDiskon = lama.qty > 0
          ? ((lama.diskonBaris * baruQty / lama.qty) * 100).roundToDouble() /
              100
          : 0.0;
      _itemsFaktur[index] = _ItemFaktur(
        produkId: lama.produkId,
        nama: lama.nama,
        kode: lama.kode,
        qty: baruQty,
        harga: lama.harga,
        diskonBaris: propDiskon,
        hargaJualBaru: lama.hargaJualBaru,
        satuanInputId: lama.satuanInputId,
        satuanInputNama: lama.satuanInputNama,
        satuanDasarNama: lama.satuanDasarNama,
        faktorKonversi: lama.faktorKonversi,
        nomorBatch: lama.nomorBatch,
        tanggalProduksi: lama.tanggalProduksi,
        tanggalExpired: lama.tanggalExpired,
      );
    });
  }

  Future<void> _editItemDaftar(int index) async {
    if (index < 0 || index >= _itemsFaktur.length) return;
    final lama = _itemsFaktur[index];
    final qtyCtrl = TextEditingController(
        text: lama.qty == lama.qty.roundToDouble()
            ? lama.qty.toInt().toString()
            : lama.qty.toString());
    final hargaCtrl =
        TextEditingController(text: lama.harga.toStringAsFixed(0));
    final diskonCtrl = TextEditingController(
        text: lama.diskonBaris > 0 ? lama.diskonBaris.toStringAsFixed(0) : '');
    final hargaJualCtrl = TextEditingController(
        text: lama.hargaJualBaru?.toStringAsFixed(0) ?? '');
    final batchCtrl = TextEditingController(text: lama.nomorBatch ?? '');

    final simpan = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Ubah Jumlah / Harga — ${lama.nama}',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: qtyCtrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText:
                      'Jumlah (${lama.satuanInputNama.isEmpty ? 'Qty' : lama.satuanInputNama}) *',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              if (Sesi.instance.bolehUbahHargaKulakan) ...[
                TextField(
                  controller: hargaCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Harga Beli Normal Satuan (Rp) *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: diskonCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Total Diskon Baris Ini (Rp, opsional)',
                    helperText:
                        'Mengurangi nilai faktur agar sama dengan struk supplier.',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              if (Sesi.instance.bolehUbahHargaKulakan) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: hargaJualCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Harga Jual Baru per Satuan Dasar (opsional)',
                    helperText:
                        'Kosongkan agar harga jual tetap seperti sekarang.',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              if (lama.nomorBatch != null) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: batchCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nomor Batch / Lot',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Batal')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(c, true),
            icon: const Icon(Icons.check, size: 16),
            label: const Text('Terapkan'),
          ),
        ],
      ),
    );
    final hargaJualText = hargaJualCtrl.text.trim();
    final hargaJualSimpan = hargaJualText.isEmpty
        ? lama.hargaJualBaru
        : parseDesimal(hargaJualText);
    final diskonBaruText = diskonCtrl.text.trim();
    final diskonBaruVal = diskonBaruText.isEmpty
        ? 0.0
        : (parseDesimal(diskonBaruText) ?? lama.diskonBaris);
    diskonCtrl.dispose();
    hargaJualCtrl.dispose();

    if (simpan == true && mounted) {
      final qBaru = parseDesimal(qtyCtrl.text) ?? lama.qty;
      final hBaru = Sesi.instance.bolehUbahHargaKulakan
          ? (parseDesimal(hargaCtrl.text) ?? lama.harga)
          : lama.harga;
      final dBaru = Sesi.instance.bolehUbahHargaKulakan
          ? diskonBaruVal.clamp(0.0, (qBaru * hBaru) - 0.01).toDouble()
          : lama.diskonBaris;
      final hargaJualBaru = hargaJualSimpan;
      if (hargaJualText.isNotEmpty &&
          (hargaJualBaru == null || hargaJualBaru <= 0)) {
        _setStateEntri(
            () => _errorForm = 'Harga jual baru harus lebih dari 0.');
        return;
      }
      if (qBaru <= 0) {
        _hapusDariDaftar(index);
        return;
      }
      _setStateEntri(() {
        _itemsFaktur[index] = _ItemFaktur(
          produkId: lama.produkId,
          nama: lama.nama,
          kode: lama.kode,
          qty: qBaru,
          harga: hBaru,
          diskonBaris: dBaru,
          hargaJualBaru: hargaJualBaru,
          satuanInputId: lama.satuanInputId,
          satuanInputNama: lama.satuanInputNama,
          satuanDasarNama: lama.satuanDasarNama,
          faktorKonversi: lama.faktorKonversi,
          nomorBatch: lama.nomorBatch == null
              ? null
              : (batchCtrl.text.trim().isEmpty
                  ? lama.nomorBatch
                  : batchCtrl.text.trim()),
          tanggalProduksi: lama.tanggalProduksi,
          tanggalExpired: lama.tanggalExpired,
        );
      });
    }
  }

  double get _totalHitung =>
      _itemsFaktur.fold<double>(0, (a, it) => a + it.total);

  double? get _totalManual => parseDesimal(_totalManualController.text);

  double get _diskonPreview {
    final manual = _totalManual;
    if (manual == null) return 0;
    final selisih = _totalHitung - manual;
    return selisih > 0 ? selisih : 0;
  }

  Future<void> _pilihTanggal() async {
    final hasil = await showDatePicker(
      context: context,
      initialDate: _tanggalFaktur,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (hasil != null) _setStateEntri(() => _tanggalFaktur = hasil);
  }

  Future<void> _pilihSupplier() async {
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SheetPilihSupplier(),
    );
    if (dipilih != null) _setStateEntri(() => _supplierTerpilih = dipilih);
  }

  void _batalEditFaktur() {
    _setStateEntri(() {
      _fakturIdDiedit = null;
      _nomorFakturAsliDiedit = null;
      _fakturController.clear();
      _totalManualController.clear();
      _keteranganController.clear();
      _supplierTerpilih = null;
      _tanggalFaktur = DateTime.now();
      _itemsFaktur.clear();
      _errorForm = null;
    });
  }

  Future<void> _simpanFaktur({bool tutupSetelahSimpan = false}) async {
    final nomorFaktur = _fakturController.text.trim();
    if (nomorFaktur.isEmpty) {
      _setStateEntri(() => _errorForm = 'Nomor Faktur wajib diisi.');
      return;
    }
    if (_itemsFaktur.isEmpty) {
      _setStateEntri(() =>
          _errorForm = 'Belum ada barang yang dimasukkan untuk faktur ini.');
      return;
    }
    _setStateEntri(() {
      _menyimpanFaktur = true;
      _errorForm = null;
    });
    try {
      final sedangEdit = _fakturIdDiedit != null;
      final idFakturEdit = _fakturIdDiedit;
      final kunciOutbox = sedangEdit
          ? 'kulakan_faktur:edit:$idFakturEdit'
          : 'kulakan_faktur:baru:${Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId ?? 0}:${nomorFaktur.toLowerCase()}';
      // LOKAL DULU: faktur ditulis ke antrean + snapshot riwayat sebelum menyentuh
      // jaringan, baru dikirim. Supplier yang baru dibuat offline dirujuk lewat id
      // sementara dan ditukar otomatis saat antreannya terkirim.
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'kulakan_faktur_simpan',
        kunci: kunciOutbox,
        cacheKey: _kunciCacheRiwayatKulakan,
        rowLokal: {
          if (sedangEdit) 'id': idFakturEdit,
          if (sedangEdit) 'fakturId': idFakturEdit,
          'nomorFaktur': nomorFaktur,
          'tanggalFaktur':
              DateFormat('yyyy-MM-dd HH:mm').format(_tanggalFaktur),
          'namaSupplier': '${_supplierTerpilih?['nama'] ?? ''}',
          'supplierNama': '${_supplierTerpilih?['nama'] ?? ''}',
          'jumlahItem': _itemsFaktur.length,
          'totalHitung': _totalHitung,
          if (_totalManual != null) 'totalFakturManual': _totalManual,
          'totalFakturFinal': _totalManual ?? _totalHitung,
          'diskon': _diskonPreview > 0 ? _diskonPreview : 0,
          'keterangan': _keteranganController.text.trim(),
          'statusPersetujuan':
              _ajukanPersetujuan ? 'DIUSULKAN' : 'DISETUJUI',
        },
        body: {
          if (sedangEdit) 'faktur_id': idFakturEdit,
          'nomor_faktur': nomorFaktur,
          'tanggal_faktur': _tanggalFaktur.toIso8601String(),
          if (_supplierTerpilih != null)
            'supplier_id': _supplierTerpilih!['id'],
          if (_totalManual != null) 'total_faktur_manual': _totalManual,
          'mode_update_hpp': _modeUpdateHpp,
          'ajukan_persetujuan': _ajukanPersetujuan,
          'keterangan': _keteranganController.text.trim(),
          'items': _itemsFaktur
              .map((it) => {
                    'produk_id': it.produkId,
                    'qty': it.qty,
                    'harga_beli_satuan': it.hargaNettoSatuan,
                    'harga_beli_normal_satuan': it.harga,
                    if (it.diskonBaris > 0) 'diskon_baris': it.diskonBaris,
                    if (it.hargaJualBaru != null)
                      'harga_jual_baru': it.hargaJualBaru,
                    if (it.satuanInputId != null)
                      'satuan_input_id': it.satuanInputId,
                    if (it.nomorBatch != null) 'nomor_batch': it.nomorBatch,
                    if (it.tanggalProduksi != null)
                      'tanggal_produksi':
                          DateFormat('yyyy-MM-dd').format(it.tanggalProduksi!),
                    if (it.tanggalExpired != null)
                      'tanggal_expired':
                          DateFormat('yyyy-MM-dd').format(it.tanggalExpired!),
                  })
              .toList(),
        },
      );
      final diskon = (hasil['diskon'] as num?)?.toDouble() ?? 0;
      if (mounted) {
        final pesan = hasil['offline'] == true
            ? (sedangEdit
                ? 'Perubahan faktur tersimpan di perangkat dan akan dikirim otomatis.'
                : 'Faktur tersimpan di perangkat (${_itemsFaktur.length} item) dan akan '
                    'dikirim otomatis. Stok baru bertambah setelah terkirim.')
            : diskon > 0
                ? (sedangEdit
                    ? 'Faktur $nomorFaktur berhasil diperbarui. Diskon/potongan: ${_formatRupiah.format(diskon)}.'
                    : 'Faktur tersimpan (${_itemsFaktur.length} item). Diskon/potongan: ${_formatRupiah.format(diskon)}.')
                : (sedangEdit
                    ? 'Faktur $nomorFaktur berhasil diperbarui.'
                    : 'Faktur tersimpan (${_itemsFaktur.length} item).');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(pesan)));
      }
      if (!mounted) return;
      _batalEditFaktur();
      _halaman = 1;
      await _muatRiwayat();
      if (tutupSetelahSimpan && mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      _setStateEntri(() => _errorForm = terapkanGalat(e));
    } finally {
      if (mounted) _setStateEntri(() => _menyimpanFaktur = false);
    }
  }

  Future<void> _bukaEntriFaktur() async {
    final berubah = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _KulakanFakturEntryPage(state: this),
      ),
    );
    if (berubah == true && mounted) {
      _halaman = 1;
      await _muatRiwayat();
    }
  }

  Widget _buildFormEntriFaktur() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_fakturIdDiedit != null)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade400),
            ),
            child: Row(
              children: [
                Icon(Icons.edit_note, color: Colors.amber.shade900, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Mengedit Faktur: ${_nomorFakturAsliDiedit ?? ''}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.amber.shade900,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Perubahan akan langsung memperbarui faktur ini secara aman tanpa membuat faktur baru.',
                        style: TextStyle(
                            color: Colors.amber.shade900, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _batalEditFaktur,
                  icon: const Icon(Icons.close, size: 16),
                  label: const Text('Batal Edit'),
                  style: TextButton.styleFrom(
                      foregroundColor: Colors.amber.shade900),
                ),
              ],
            ),
          ),
        AppFormSection(
          judul: _fakturIdDiedit != null
              ? 'Edit Faktur #${_nomorFakturAsliDiedit ?? ''}'
              : 'Faktur Baru',
          deskripsi: _fakturIdDiedit != null
              ? 'Periksa dan sesuaikan nomor, tanggal, supplier, serta daftar barang di bawah ini.'
              : 'Isi info faktur sekali, lalu tambahkan barang-barang di faktur ini di bawah.',
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _fakturController,
                    decoration: AppFormStyle.fieldDecoration(context,
                        labelText: 'Nomor Faktur *'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: _pilihTanggal,
                    child: InputDecorator(
                      decoration: AppFormStyle.fieldDecoration(context,
                          labelText: 'Tanggal Faktur *'),
                      child: Text(_formatTanggal.format(_tanggalFaktur)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: _pilihSupplier,
              child: InputDecorator(
                decoration: AppFormStyle.fieldDecoration(context,
                    labelText: 'Supplier (opsional)',
                    prefixIcon: const Icon(Icons.local_shipping_outlined)),
                child: Row(
                  children: [
                    Expanded(
                        child: Text(_supplierTerpilih == null
                            ? '-- Pilih Supplier --'
                            : '${_supplierTerpilih!['nama']}')),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _totalManualController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: AppFormStyle.fieldDecoration(context,
                  labelText: 'Total Faktur (opsional)',
                  hintText: 'Kosongkan bila sama dgn hitungan baris di bawah'),
              onChanged: (_) => _setStateEntri(() {}),
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              value: _ajukanPersetujuan,
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'Ajukan persetujuan dulu (stok baru bertambah setelah disetujui)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _ajukanPersetujuan
                    ? 'Faktur tersimpan sebagai USULAN. Setujui/tolak dari tab Riwayat Faktur.'
                    : 'Langsung menambah stok seperti biasa.',
                style: const TextStyle(fontSize: 11),
              ),
              onChanged: (v) => _setStateEntri(() => _ajukanPersetujuan = v == true),
            ),
            const SizedBox(height: 12),
            if (Sesi.instance.bolehUbahHargaKulakan) ...[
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
                  if (v != null) _setStateEntri(() => _modeUpdateHpp = v);
                },
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _modeUpdateHpp == 'RATA_RATA_STOK'
                      ? 'Total faktur tetap sama persis dengan struk supplier. Jika ada diskon & masih ada stok lama, HPP produk dihitung rata-rata tertimbang agar stok lama tidak merugi.'
                      : _modeUpdateHpp == 'PERTAHANKAN_HARGA_LAMA'
                          ? 'Total faktur tetap dipotong diskon sesuai struk supplier, namun HPP Master barang tetap memakai harga normal sebelum diskon.'
                          : 'HPP Master barang akan langsung diganti mengikuti harga beli bersih setelah diskon pada faktur ini.',
                  style: TextStyle(
                      fontSize: 11, color: AppColors.textSecondaryOf(context)),
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _keteranganController,
              decoration: AppFormStyle.fieldDecoration(context,
                  labelText: 'Keterangan (opsional)'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        AppFormSection(
          judul: 'Tambah Barang',
          children: [
            Row(
              children: [
                Expanded(
                  child: PencarianProdukBanbox(
                    controller: _barcodeController,
                    tampilkanScanner: false,
                    label: 'Kode / Barcode / Nama Produk',
                    icon: Icons.search,
                    onPilih: _cariProduk,
                    onTambahProdukBaru: _bolehTambahProdukCepat
                        ? (kata) =>
                            _bukaDialogMasterProdukCepat(kodeAwal: kata)
                        : null,
                    labelTambahProdukBaru: 'Tambah Produk Baru',
                    decorationBuilder: (context) =>
                        AppFormStyle.fieldDecoration(context,
                            labelText: 'Kode / Barcode / Nama Produk',
                            prefixIcon: const Icon(Icons.search)),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                    onPressed: _scanKamera,
                    icon: const Icon(Icons.qr_code_scanner),
                    tooltip: 'Scan pakai kamera'),
                if (_bolehTambahProdukCepat) ...[
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () => _bukaDialogMasterProdukCepat(
                        kodeAwal: _barcodeController.text),
                    icon: const Icon(Icons.add_box_outlined, size: 18),
                    label: const Text('Tambah Produk'),
                  ),
                ],
              ],
            ),
            if (_bolehTambahProdukCepat)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    Icon(Icons.info_outline,
                        size: 14, color: AppColors.textSecondaryOf(context)),
                    Text(
                      'Produk belum tersedia di daftar?',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondaryOf(context),
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => _bukaDialogMasterProdukCepat(
                          kodeAwal: _barcodeController.text),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 2),
                        child: Text(
                          '+ Tambah Produk Baru Cepat',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_mencari)
              const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Center(child: CircularProgressIndicator())),
            if (_errorForm != null)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(top: 12),
                decoration: BoxDecoration(
                    color: AppColors.latarLembut(AppColors.danger),
                    borderRadius: BorderRadius.circular(8)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_errorForm!, style: TextStyle(color: AppColors.danger)),
                  if (_produkDitemukan == null && _bolehTambahProdukCepat)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: FilledButton.icon(
                        onPressed: () => _bukaDialogMasterProdukCepat(
                            kodeAwal: _barcodeController.text),
                        icon: const Icon(Icons.add_box_outlined, size: 16),
                        label: const Text(
                            'Produk belum tersedia? + Tambah Produk Baru Sekarang'),
                      ),
                    ),
                  AppDetailGalatOpsional(detail: detailUntuk(_errorForm)),
                ]),
              ),
            if (_produkDitemukan != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: AppColors.latarLembut(AppColors.warning),
                    borderRadius: BorderRadius.circular(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${_produkDitemukan!['nama'] ?? ''}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(
                        'Kode: ${_produkDitemukan!['kode'] ?? ''} Â· Stok: ${_formatAngka.format(_produkDitemukan!['stokSistem'] ?? 0)}',
                        style: const TextStyle(fontSize: 11.5)),
                    if ('${_produkDitemukan!['satuanPembelianNama'] ?? ''}'
                        .isNotEmpty)
                      Text(
                        'Input pembelian: ${_produkDitemukan!['satuanPembelianNama']} · '
                        '1 ${_produkDitemukan!['satuanPembelianNama']} = '
                        '${_formatAngka.format(_produkDitemukan!['faktorPembelianKeDasar'] ?? 1)} '
                        '${_produkDitemukan!['satuanDasarNama'] ?? ''}',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _qtyController,
                            onChanged: (_) => _setStateEntri(() {}),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: AppFormStyle.fieldDecoration(context,
                                labelText:
                                    'Jumlah (${_produkDitemukan!['satuanPembelianNama'] ?? 'UOM pembelian'}) *',
                                isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          // Tanpa hak ubah harga: nilainya ditampilkan sbg
                          // label, bukan kolom isian yang di-disable.
                          child: Sesi.instance.bolehUbahHargaKulakan
                              ? TextField(
                                  controller: _hargaController,
                                  onChanged: (_) => _setStateEntri(() {}),
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: AppFormStyle.fieldDecoration(
                                      context,
                                      labelText:
                                          'Harga per ${_produkDitemukan!['satuanPembelianNama'] ?? 'UOM pembelian'} *',
                                      isDense: true),
                                )
                              : AppHargaTerkunci(
                                  label: 'Harga Beli Satuan',
                                  nilai: _formatRupiah.format(double.tryParse(
                                          _hargaController.text
                                              .replaceAll(',', '.')
                                              .trim()) ??
                                      0),
                                  catatan:
                                      Sesi.instance.pesanTidakBolehUbahHarga,
                                ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                            onPressed: _tambahKeDaftar,
                            icon: const Icon(Icons.add),
                            tooltip: 'Tambah ke daftar'),
                      ],
                    ),
                    if (Sesi.instance.bolehUbahHargaKulakan) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _diskonBarisController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              onChanged: (_) => _setStateEntri(() {}),
                              decoration: AppFormStyle.fieldDecoration(
                                context,
                                labelText:
                                    'Total Diskon Baris Ini (Rp, opsional)',
                                hintText:
                                    'Isi nominal potongan struk utk item ini',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _hargaJualBaruController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: AppFormStyle.fieldDecoration(
                                context,
                                labelText:
                                    'Harga Jual Baru per Satuan Dasar (opsional)',
                                hintText: 'Kosongkan agar harga jual tetap',
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Builder(
                        builder: (context) {
                          final stokLama = ((_produkDitemukan!['stokSistem']
                                      as num?)
                                  ?.toDouble() ??
                              0.0);
                          final hppLama =
                              ((_produkDitemukan!['hargaBeli'] as num?)
                                      ?.toDouble() ??
                                  0.0);
                          final hargaJualKini =
                              ((_produkDitemukan!['hargaJual'] as num?)
                                      ?.toDouble() ??
                                  0.0);
                          final faktor = ((_produkDitemukan![
                                      'faktorPembelianKeDasar'] as num?)
                                  ?.toDouble() ??
                              1.0);
                          final satuanDasar =
                              '${_produkDitemukan!['satuanDasarNama'] ?? 'pcs'}'
                                      .trim()
                                      .isEmpty
                                  ? 'satuan dasar'
                                  : '${_produkDitemukan!['satuanDasarNama']}';
                          final qIn = parseDesimal(_qtyController.text) ?? 0;
                          final hIn = parseDesimal(_hargaController.text) ?? 0;
                          final dIn =
                              (parseDesimal(_diskonBarisController.text) ?? 0)
                                  .clamp(0.0, double.infinity);
                          final adaSimulasi = qIn > 0 && hIn > 0;
                          final subNetto = ((qIn * hIn) - dIn)
                              .clamp(0.0, double.infinity)
                              .toDouble();
                          final nettoDasar = faktor > 0 && qIn > 0
                              ? (subNetto / qIn) / faktor
                              : 0.0;
                          final normalDasar = faktor > 0 ? hIn / faktor : hIn;
                          final estHpp = adaSimulasi
                              ? hitungEstimasiHppMasterKulakan(
                                  modeUpdateHpp: _modeUpdateHpp,
                                  stokLamaDasar: stokLama,
                                  hppLamaDasar: hppLama,
                                  qtyBaruDasar: qIn * faktor,
                                  hargaNormalDasar: normalDasar,
                                  hargaNettoDasar: nettoDasar,
                                )
                              : hppLama;
                          return Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 6),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.blue.shade200),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'HPP saat ini: ${_formatRupiah.format(hppLama)}/$satuanDasar (Stok lama: ${_formatAngka.format(stokLama)}) · '
                                  'Harga jual saat ini: ${_formatRupiah.format(hargaJualKini)}/$satuanDasar (tetap aman & tidak turun otomatis).',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.blue.shade900),
                                ),
                                if (adaSimulasi) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    'Subtotal struk baris ini: ${_formatRupiah.format(subNetto)} '
                                    '(Netto ${_formatRupiah.format(nettoDasar)}/$satuanDasar) → '
                                    'Estimasi HPP Master baru: ${_formatRupiah.format(estHpp)}/$satuanDasar.',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: (hargaJualKini > 0 &&
                                              estHpp > hargaJualKini)
                                          ? AppColors.danger
                                          : Colors.blue.shade900,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                    CheckboxListTile(
                      value: _kelolaBatch,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                          'Pantau batch & kedaluwarsa (disarankan)',
                          style: TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Stok dari penerimaan ini akan dikeluarkan otomatis dengan FEFO.',
                          style: TextStyle(fontSize: 11)),
                      onChanged: (v) =>
                          _setStateEntri(() => _kelolaBatch = v ?? true),
                    ),
                    if (_kelolaBatch) ...[
                      Row(children: [
                        Expanded(
                            child: TextField(
                          controller: _batchController,
                          decoration: AppFormStyle.fieldDecoration(context,
                              labelText: 'Nomor Batch / Lot *', isDense: true),
                        )),
                        const SizedBox(width: 8),
                        Expanded(
                            child: InkWell(
                          onTap: () => _pilihTanggalBatch(expired: false),
                          child: InputDecorator(
                            decoration: AppFormStyle.fieldDecoration(context,
                                labelText: 'Tanggal Produksi', isDense: true),
                            child: Text(_tanggalProduksi == null
                                ? 'Opsional'
                                : _formatTanggal.format(_tanggalProduksi!)),
                          ),
                        )),
                        const SizedBox(width: 8),
                        Expanded(
                            child: InkWell(
                          onTap: () => _pilihTanggalBatch(expired: true),
                          child: InputDecorator(
                            decoration: AppFormStyle.fieldDecoration(context,
                                labelText: 'Tanggal Kedaluwarsa *',
                                isDense: true),
                            child: Text(_tanggalExpired == null
                                ? 'Pilih tanggal'
                                : _formatTanggal.format(_tanggalExpired!)),
                          ),
                        )),
                      ]),
                    ],
                  ],
                ),
              ),
            ],
            if (_itemsFaktur.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Barang di Faktur Ini',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 6),
              ..._itemsFaktur.asMap().entries.map((e) {
                final it = e.value;
                return Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    title: Text(it.nama, style: const TextStyle(fontSize: 13)),
                    subtitle: Text(
                        '${_formatAngka.format(it.qty)} ${it.satuanInputNama} x @ ${_formatRupiah.format(it.harga)}'
                        '${it.diskonBaris > 0 ? ' · Diskon -${_formatRupiah.format(it.diskonBaris)} (Netto ${_formatRupiah.format(it.hargaNettoSatuan)}/unit)' : ''}'
                        '${it.faktorKonversi == 1 || it.satuanDasarNama.isEmpty ? '' : ' = ${_formatAngka.format(it.qty * it.faktorKonversi)} ${it.satuanDasarNama} stok'}'
                        '${it.nomorBatch == null ? '' : ' · Batch ${it.nomorBatch} · Exp ${_formatTanggal.format(it.tanggalExpired!)}'}',
                        style: const TextStyle(fontSize: 11.5)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Kurangi jumlah (-1)',
                          icon:
                              const Icon(Icons.remove_circle_outline, size: 18),
                          onPressed: () => _ubahQtyDaftar(e.key, -1),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => _editItemDaftar(e.key),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              _formatAngka.format(it.qty),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Tambah jumlah (+1)',
                          icon: const Icon(Icons.add_circle_outline, size: 18),
                          onPressed: () => _ubahQtyDaftar(e.key, 1),
                        ),
                        const SizedBox(width: 6),
                        Text(_formatRupiah.format(it.total),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 12.5)),
                        IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Ubah Jumlah / Harga Beli',
                            icon: Icon(Icons.edit_outlined,
                                size: 18, color: AppColors.primary),
                            onPressed: () => _editItemDaftar(e.key)),
                        IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Hapus dari faktur',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () => _hapusDariDaftar(e.key)),
                      ],
                    ),
                  ),
                );
              }),
              const Divider(height: 20),
              _barisRingkas(
                  'Total Hitungan Baris', _formatRupiah.format(_totalHitung)),
              if (_diskonPreview > 0)
                _barisRingkas('Diskon/Potongan (kelebihan hitungan)',
                    '- ${_formatRupiah.format(_diskonPreview)}'),
              _barisRingkas('Total Faktur',
                  _formatRupiah.format(_totalManual ?? _totalHitung),
                  tebal: true),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  onPressed: _menyimpanFaktur
                      ? null
                      : () => _simpanFaktur(tutupSetelahSimpan: true),
                  icon: _menyimpanFaktur
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(
                          _fakturIdDiedit != null
                              ? Icons.save_as_outlined
                              : Icons.save_outlined,
                          size: 18),
                  label: Text(_fakturIdDiedit != null
                      ? 'Simpan Perubahan Faktur'
                      : 'Simpan Faktur'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 12)),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Batalkan faktur (aksi `kulakan_faktur_batal`): stok & batch yang diterima
  /// faktur ini DIBALIKKAN server lalu baris + header dihapus ber-audit Envers
  /// (jejak tetap ada di Riwayat Data sbg revisi HAPUS).
  ///
  /// Sejak 2026-08-21 pembatalan ikut ditulis LOKAL DULU atas permintaan pemilik
  /// produk. Risikonya tetap nyata dan tidak disembunyikan: selama antreannya belum
  /// terkirim, stok di server MASIH berisi barang faktur ini, sehingga angka stok
  /// dua sisi berbeda sementara. Karena itu pesan offline-nya menyebut hal tersebut,
  /// dan barisnya hanya ditandai terhapus di perangkat (bisa diurungkan) sampai
  /// server mengonfirmasi.
  /// Setujui faktur kulakan berstatus USULAN -> server menambah stok.
  Future<void> _setujuiFaktur(Map<String, dynamic> f) async {
    final nomorFaktur = '${f['nomorFaktur'] ?? ''}'.trim();
    final yakin = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Setujui Faktur Kulakan?'),
        content: Text('Faktur $nomorFaktur akan DISETUJUI dan stok barang yang '
            'masuk akan langsung ditambahkan ke persediaan.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: const Text('Kembali')),
          FilledButton(
              onPressed: () => Navigator.of(c).pop(true),
              child: const Text('Ya, Setujui')),
        ],
      ),
    );
    if (yakin != true || !mounted) return;
    try {
      final res = await ApiClient.instance.aksi(
        'kulakan_faktur_setujui',
        {'faktur_id': f['fakturId'], if (Sesi.instance.idTokoTerpilih != null) 'toko_id': Sesi.instance.idTokoTerpilih},
      );
      final sukses = res['status'] == '00' || res['status'] == 'success';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(sukses
              ? '${res['description'] ?? 'Faktur disetujui.'}'
              : 'Gagal: ${res['description'] ?? res['status']}')));
      if (sukses) await _muatRiwayat();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    }
  }

  /// Tolak faktur kulakan berstatus USULAN (tidak menambah stok).
  Future<void> _tolakFaktur(Map<String, dynamic> f) async {
    final nomorFaktur = '${f['nomorFaktur'] ?? ''}'.trim();
    final cAlasan = TextEditingController();
    final yakin = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tolak Usulan Faktur?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Faktur $nomorFaktur akan DITOLAK dan tidak menambah stok.'),
          const SizedBox(height: 10),
          TextField(
            controller: cAlasan,
            decoration: const InputDecoration(
                labelText: 'Alasan (opsional)', border: OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: const Text('Kembali')),
          FilledButton(
              onPressed: () => Navigator.of(c).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Ya, Tolak')),
        ],
      ),
    );
    if (yakin != true || !mounted) return;
    try {
      final res = await ApiClient.instance.aksi('kulakan_faktur_tolak', {
        'faktur_id': f['fakturId'],
        'alasan': cAlasan.text.trim(),
        if (Sesi.instance.idTokoTerpilih != null) 'toko_id': Sesi.instance.idTokoTerpilih,
      });
      final sukses = res['status'] == '00' || res['status'] == 'success';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(sukses
              ? '${res['description'] ?? 'Faktur ditolak.'}'
              : 'Gagal: ${res['description'] ?? res['status']}')));
      if (sukses) await _muatRiwayat();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal: $e')));
    }
  }

  Future<void> _batalkanFaktur(Map<String, dynamic> f,
      [Map<String, dynamic>? header, bool dariDialogDetail = true]) async {
    final nomorFaktur =
        '${header?['nomorFaktur'] ?? f['nomorFaktur'] ?? ''}'.trim();
    final yakin = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Batalkan Faktur?'),
        content: Text('Faktur $nomorFaktur akan dibatalkan: stok barang '
            'yang diterima dari faktur ini dikurangi kembali dan datanya dihapus '
            '(riwayat tetap tercatat di audit). Batch yang stoknya sudah '
            'terpakai transaksi lain akan membuat pembatalan DITOLAK server.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: const Text('Kembali')),
          FilledButton(
              onPressed: () => Navigator.of(c).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Ya, Batalkan')),
        ],
      ),
    );
    if (yakin != true || !mounted) return;
    try {
      final res = await prosesSimpanMaster(
        context,
        aksi: 'kulakan_faktur_batal',
        body: {'faktur_id': f['fakturId']},
        kunci: 'kulakan_faktur:${f['fakturId']}',
        cacheKey: _kunciCacheRiwayatKulakan,
        rowLokal: {'id': f['fakturId'], 'fakturId': f['fakturId']},
        hapusLokal: true,
      );
      final sukses = res['status'] == '00' || res['status'] == 'success';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(res['offline'] == true
              ? 'Pembatalan tersimpan di perangkat dan akan dikirim otomatis. '
                  'Stok di server baru dibalikkan setelah terkirim.'
              : sukses
                  ? '${res['description'] ?? 'Faktur dibatalkan.'}'
                  : 'Gagal: ${res['description'] ?? res['status']}')));
      if (sukses) {
        if (dariDialogDetail) {
          Navigator.of(context).pop(); // tutup dialog detail faktur.
        }
        await _muatRiwayat();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal membatalkan: $e')));
    }
  }

  /// Perbaiki faktur yang sudah tersimpan.
  ///
  /// Mode Edit mengisi ulang form Entri Faktur dengan data faktur yang dipilih.
  /// Saat disimpan, server memperbarui faktur tersebut (menyesuaikan item dan stok
  /// secara atomik dalam satu transaksi) tanpa membentuk faktur baru ganda.
  /// Bila pengguna menutup form tanpa menyimpan, data faktur lama tetap aman.
  Future<void> _editFaktur(Map<String, dynamic> f, Map<String, dynamic> header,
      List<Map<String, dynamic>> items) async {
    final nomor = '${header['nomorFaktur'] ?? ''}';
    final fakturId = ((f['fakturId'] ?? header['id']) as num?)?.toInt();
    if (fakturId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ID faktur tidak valid.')));
      return;
    }

    _setStateEntri(() {
      _fakturIdDiedit = fakturId;
      _nomorFakturAsliDiedit = nomor;
      _fakturController.text = nomor;
      final tglTeks = '${header['tanggalFaktur'] ?? ''}';
      _tanggalFaktur = DateTime.tryParse(tglTeks) ?? _tanggalFaktur;
      final idSupplier = header['supplierId'];
      _supplierTerpilih = idSupplier == null
          ? null
          : {'id': idSupplier, 'nama': '${header['namaSupplier'] ?? ''}'};
      _keteranganController.text = '${header['keterangan'] ?? ''}';
      final totalManualVal = (header['totalFakturManual'] as num?)?.toDouble();
      if (totalManualVal != null && totalManualVal > 0) {
        _totalManualController.text = totalManualVal.toStringAsFixed(0);
      } else {
        _totalManualController.clear();
      }
      _itemsFaktur
        ..clear()
        ..addAll(items.map((it) {
          final qtyBaris = ((it['qty'] as num?) ?? 0).toDouble();
          final diskonBaris = ((it['diskonBaris'] as num?) ?? 0).toDouble();
          final hargaNormal = (it['hargaBeliNormalSatuan'] as num?)?.toDouble();
          final hargaNetto = ((it['hargaBeliSatuan'] as num?) ?? 0).toDouble();
          final hargaForm = (hargaNormal != null && hargaNormal > 0)
              ? hargaNormal
              : hargaNetto;
          return _ItemFaktur(
            produkId: ((it['produkId'] as num?) ?? 0).toInt(),
            nama: '${it['namaProduk'] ?? ''}',
            kode: '${it['kodeProduk'] ?? ''}',
            qty: qtyBaris,
            harga: hargaForm,
            diskonBaris: diskonBaris > 0 && qtyBaris > 0 ? diskonBaris : 0,
            hargaJualBaru: (it['hargaJualBaru'] as num?)?.toDouble(),
            satuanInputId: (it['satuanInputId'] as num?)?.toInt(),
            satuanInputNama: '${it['satuanInputNama'] ?? 'satuan'}',
            satuanDasarNama: '${it['satuanDasarNama'] ?? ''}',
            faktorKonversi: ((it['faktorKonversi'] as num?) ?? 1).toDouble(),
            nomorBatch: it['nomorBatch']?.toString(),
            tanggalProduksi: it['tanggalProduksi'] != null
                ? DateTime.tryParse('${it['tanggalProduksi']}')
                : null,
            tanggalExpired: it['tanggalExpired'] != null
                ? DateTime.tryParse('${it['tanggalExpired']}')
                : null,
          );
        }));
    });

    Navigator.of(context).pop(); // tutup dialog detail
    await _bukaEntriFaktur();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Mode Edit Faktur $nomor aktif. Sesuaikan isian lalu simpan.')));
  }

  Future<void> _lihatDetailFaktur(Map<String, dynamic> f) async {
    if (f['fakturId'] == null) {
      await _lihatDetailFakturLokal(f);
      return;
    }
    Map<String, dynamic>? detail;
    try {
      detail = await ApiClient.instance
          .aksi('kulakan_faktur_detail', {'faktur_id': f['fakturId']});
    } catch (e) {
      if (mounted) await _bukaRingkasanDetailTerbatas(f, e);
      return;
    }
    if (!mounted) return;
    final header = (detail['header'] as Map?)?.cast<String, dynamic>() ?? {};
    final items =
        ((detail['items'] as List?) ?? []).cast<Map<String, dynamic>>();
    final referensiMasterLengkap = header['masterSupplierTersedia'] != false &&
        items.every((it) => it['masterProdukTersedia'] != false);
    await showDialog<void>(
      context: context,
      builder: (_) => AppDetailDialogShell(
        title: 'Detail Faktur ${header['nomorFaktur'] ?? ''}',
        actions: [
          // Pembatalan faktur: supervisor / pemegang hak akses HAPUS kulakan
          // (server menegakkan lagi lewat bolehAksiCrud -- gating di sini
          // hanya menyembunyikan tombol dari yang jelas tidak berhak).
          if (Sesi.instance.bolehKelola ||
              Sesi.instance.bolehAksiPos('kulakan', 'delete'))
            OutlinedButton.icon(
              onPressed: () => _batalkanFaktur(f, header),
              style:
                  OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
              icon: const Icon(Icons.block_outlined, size: 18),
              label: const Text('Batalkan'),
            ),
          // Perbaikan faktur: pemegang hak akses UBAH atau TAMBAH kulakan
          if ((Sesi.instance.bolehKelola ||
                  Sesi.instance.bolehAksiPos('kulakan', 'update') ||
                  Sesi.instance.bolehAksiPos('kulakan', 'create')) &&
              referensiMasterLengkap)
            OutlinedButton.icon(
              onPressed: () => _editFaktur(f, header, items),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit'),
            ),
          OutlinedButton.icon(
            onPressed: () => _unduhFakturPdf(header, items),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('Pdf'),
          ),
          OutlinedButton.icon(
            onPressed: () => _unduhFakturExcel(header, items),
            icon: const Icon(Icons.table_view_outlined, size: 18),
            label: const Text('Excel'),
          ),
          OutlinedButton.icon(
            onPressed: () => _cetakFaktur(header, items),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Pratinjau & Print'),
          ),
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Tutup'))
        ],
        children: [
          if ('${header['peringatan'] ?? ''}'.trim().isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Text('${header['peringatan']}',
                  style: TextStyle(color: Colors.amber.shade900)),
            ),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppDetailChip(
                  icon: Icons.schedule_outlined,
                  label: 'Tanggal: ${header['tanggalFaktur'] ?? '-'}'),
              AppDetailChip(
                  icon: Icons.local_shipping_outlined,
                  label:
                      'Supplier: ${(header['namaSupplier'] as String?)?.isNotEmpty == true ? header['namaSupplier'] : '-'}'),
            ],
          ),
          const SizedBox(height: 12),
          AppSectionCard(
            judul: 'Barang (${items.length})',
            child: Column(
              children: items
                  .map((it) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${it['namaProduk']}',
                                      style: const TextStyle(fontSize: 13)),
                                  if ('${it['peringatan'] ?? ''}'
                                      .trim()
                                      .isNotEmpty)
                                    Text('${it['peringatan']}',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.amber.shade900)),
                                ],
                              ),
                            ),
                            Text('${_formatAngka.format(it['qty'] ?? 0)}x',
                                style: const TextStyle(fontSize: 12)),
                            const SizedBox(width: 10),
                            SizedBox(
                                width: 90,
                                child: Text(
                                    _formatRupiah.format(it['totalHarga'] ?? 0),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12))),
                          ],
                        ),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 12),
          AppSectionCard(
            judul: 'Ringkasan',
            child: Column(
              children: [
                _barisRingkas('Total Hitungan Baris',
                    _formatRupiah.format(header['totalHitung'] ?? 0)),
                if ((header['diskon'] as num? ?? 0) > 0)
                  _barisRingkas('Diskon/Potongan Faktur',
                      '- ${_formatRupiah.format(header['diskon'])}'),
                const Divider(height: 20),
                _barisRingkas('Total Faktur',
                    _formatRupiah.format(header['totalFakturFinal'] ?? 0),
                    tebal: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _lihatDetailFakturLokal(Map<String, dynamic> faktur) async {
    final kunci = '${faktur['_kunci'] ?? ''}'.trim();
    final nomorFaktur = '${faktur['nomorFaktur'] ?? ''}'.trim();
    Map<String, Object?>? barisOutbox;
    try {
      final daftar = await CoreDb.instance.outboxMasterAktif(
        aksi: 'kulakan_faktur_simpan',
        awalanKunci: kunci.isNotEmpty ? kunci : 'kulakan_faktur:',
      );
      for (final r in daftar) {
        if (kunci.isNotEmpty && '${r['kunci'] ?? ''}' == kunci) {
          barisOutbox = r;
          break;
        }
        if (nomorFaktur.isNotEmpty) {
          try {
            final p = jsonDecode('${r['payload_json'] ?? '{}'}');
            if (p is Map &&
                '${p['nomor_faktur'] ?? ''}'.trim().toLowerCase() ==
                    nomorFaktur.toLowerCase()) {
              barisOutbox = r;
              break;
            }
          } catch (_) {}
        }
      }
    } catch (_) {}

    Map<String, dynamic>? payload;
    if (barisOutbox != null) {
      try {
        final decoded = jsonDecode('${barisOutbox['payload_json'] ?? '{}'}');
        if (decoded is Map) payload = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }

    final statusOutbox =
        '${barisOutbox?['status'] ?? ''}'.trim().toUpperCase();
    final pesanError = '${barisOutbox?['pesan_error'] ?? ''}'.trim();
    final ditolakServer = statusOutbox == 'GAGAL' || pesanError.isNotEmpty;

    final itemsRaw = ((payload?['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final ids = itemsRaw
        .map((e) => (e['produk_id'] as num?)?.toInt())
        .whereType<int>()
        .where((id) => id > 0)
        .toSet()
        .toList();
    final petaProduk = <int, Map<String, Object?>>{};
    if (ids.isNotEmpty) {
      try {
        final rows = await CoreDb.instance.produkCacheResolveByIds(ids);
        for (final r in rows) {
          final id = (r['id'] as num?)?.toInt();
          if (id != null) petaProduk[id] = r;
        }
      } catch (_) {}
    }

    if (!mounted) return;
    final supplierNama = '${faktur['namaSupplier'] ?? faktur['supplierNama'] ?? ''}'.trim();
    final totalFaktur = faktur['totalFakturFinal'] ??
        faktur['totalFakturManual'] ??
        faktur['totalHitung'] ??
        0;
    final outboxId = (barisOutbox?['id'] as num?)?.toInt();

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AppDetailDialogShell(
        title: 'Draf Faktur Lokal ${nomorFaktur.isEmpty ? '-' : nomorFaktur}',
        actions: [
          if (Sesi.instance.bolehEntriKulakan)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Hapus Draf Lokal'),
              onPressed: () async {
                final yakin = await showDialog<bool>(
                      context: dialogCtx,
                      builder: (c2) => AlertDialog(
                        title: const Text('Hapus Draf Faktur Lokal?'),
                        content: Text(
                            'Draf faktur $nomorFaktur belum tersimpan di server pusat. '
                            'Menghapus draf ini tidak memengaruhi stok di server.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(c2, false),
                              child: const Text('Batal')),
                          FilledButton(
                              style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.danger),
                              onPressed: () => Navigator.pop(c2, true),
                              child: const Text('Hapus Draf')),
                        ],
                      ),
                    ) ??
                    false;
                if (!yakin) return;
                await MasterOffline.hapusDrafKulakanLokal(
                  outboxId: outboxId,
                  kunci: kunci.isEmpty ? null : kunci,
                  nomorFaktur: nomorFaktur,
                );
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                if (mounted) await _muatRiwayat();
              },
            ),
          if (payload != null && Sesi.instance.bolehEntriKulakan)
            FilledButton.icon(
              icon: const Icon(Icons.edit_note_outlined, size: 18),
              label: const Text('Buka & Perbaiki di Bulk Entry'),
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                final berubah = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => KulakanBulkEntryScreen(
                      initialOutboxPayload: payload,
                      initialSupplierNama: supplierNama,
                      initialPesanError:
                          pesanError.isNotEmpty ? pesanError : null,
                    ),
                  ),
                );
                if (berubah == true && mounted) {
                  _halaman = 1;
                  await _muatRiwayat();
                }
              },
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Tutup'),
          ),
        ],
        children: [
          AppInfoBanner(
            icon: ditolakServer
                ? Icons.error_outline
                : Icons.cloud_upload_outlined,
            color: ditolakServer ? AppColors.danger : AppColors.warning,
            text: ditolakServer
                ? 'Faktur ini belum masuk ke server pusat karena ditolak validasi:\n'
                    '${pesanError.isNotEmpty ? pesanError : "Periksa kembali harga beli/harga jual barang."}\n\n'
                    'Seluruh ${itemsRaw.isNotEmpty ? itemsRaw.length : (faktur['jumlahItem'] ?? 0)} baris barang Anda TETAP TERSIMPAN AMAN di perangkat ini. '
                    'Klik "Buka & Perbaiki di Bulk Entry" di bawah untuk memperbaiki baris tersebut lalu klik Posting Penerimaan.'
                : 'Faktur ini tersimpan aman di antrean perangkat lokal dan sedang menunggu pengiriman ke server pusat. '
                    'Tekan tombol "Sinkronkan" di pojok kanan atas untuk mengirimkannya sekarang.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppDetailChip(
                  icon: Icons.schedule_outlined,
                  label: 'Tanggal: ${faktur['tanggalFaktur'] ?? '-'}'),
              AppDetailChip(
                  icon: Icons.local_shipping_outlined,
                  label:
                      'Supplier: ${supplierNama.isNotEmpty ? supplierNama : '-'}'),
              AppDetailChip(
                  icon: Icons.inventory_2_outlined,
                  label:
                      'Jumlah item: ${itemsRaw.isNotEmpty ? itemsRaw.length : (faktur['jumlahItem'] ?? '-')}'),
            ],
          ),
          if (itemsRaw.isNotEmpty) ...[
            const SizedBox(height: 12),
            AppSectionCard(
              judul: 'Rincian Barang Draf Lokal (${itemsRaw.length})',
              child: Column(
                children: itemsRaw.map((it) {
                  final pid = (it['produk_id'] as num?)?.toInt();
                  final cache = pid != null ? petaProduk[pid] : null;
                  final namaSnap = '${it['nama_produk'] ?? ''}'.trim();
                  final nama = '${cache?['nama'] ?? ''}'.trim().isNotEmpty
                      ? '${cache?['nama']}'.trim()
                      : (namaSnap.isNotEmpty
                          ? namaSnap
                          : (pid != null && pid > 0
                              ? 'Produk #$pid'
                              : 'Produk Baru (Draf)'));
                  final kodeSnap =
                      '${it['barcode_produk'] ?? it['kode_produk'] ?? ''}'
                          .trim();
                  final kode =
                      '${cache?['barcode'] ?? cache?['kode'] ?? ''}'.trim().isNotEmpty
                          ? '${cache?['barcode'] ?? cache?['kode']}'.trim()
                          : kodeSnap;
                  final qty = (it['qty'] as num?)?.toDouble() ?? 0;
                  final hb = (it['harga_beli_satuan'] as num?)?.toDouble() ?? 0;
                  final hjBaru = (it['harga_jual_baru'] as num?)?.toDouble();
                  final perluPerhatianHj =
                      hjBaru != null && hjBaru + 0.01 < hb;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                kode.isNotEmpty ? '$kode — $nama' : nama,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: perluPerhatianHj
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: perluPerhatianHj
                                      ? AppColors.danger
                                      : null,
                                ),
                              ),
                              Text(
                                'HPP unit: ${_formatRupiah.format(hb)}'
                                '${hjBaru != null ? '  ·  Harga Jual Baru: ${_formatRupiah.format(hjBaru)}' : ''}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: perluPerhatianHj
                                      ? AppColors.danger
                                      : Colors.black54,
                                  fontWeight: perluPerhatianHj
                                      ? FontWeight.w700
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text('${_formatAngka.format(qty)}x',
                            style: const TextStyle(fontSize: 12)),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 95,
                          child: Text(
                            _formatRupiah.format(qty * hb),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          AppSectionCard(
            judul: 'Total Faktur',
            child: Text(
              _formatRupiah.format(totalFaktur),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  /// Faktur adalah jurnal historis dan tidak boleh terlihat seolah hilang hanya
  /// karena endpoint detail atau relasi master lama sedang bermasalah. Tampilkan
  /// kepala faktur yang sudah ada di daftar, lengkap dengan langkah pemulihan;
  /// rincian item tetap dinyatakan belum tersedia agar pengguna tidak mengira
  /// data ringkasan ini sebagai detail penuh.
  Future<void> _bukaRingkasanDetailTerbatas(
      Map<String, dynamic> faktur, Object error) async {
    final info = infoGalat(error, aktivitas: 'memuat detail faktur kulakan');
    await showDialog<void>(
      context: context,
      builder: (_) => AppDetailDialogShell(
        title: 'Ringkasan Faktur ${faktur['nomorFaktur'] ?? ''}',
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Tutup')),
        ],
        children: [
          AppInfoBanner(
            icon: Icons.warning_amber_outlined,
            color: AppColors.warning,
            text: 'Rincian item belum dapat dimuat, tetapi faktur tidak '
                'dihapus atau diubah. Tekan Sinkronkan dan Muat Ulang, lalu '
                'buka Detail kembali. Jika tetap gagal, salin Detail Error '
                'di bawah dan kirim bersama nomor faktur kepada admin; jangan '
                'membuat faktur pengganti.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppDetailChip(
                  icon: Icons.schedule_outlined,
                  label: 'Tanggal: ${faktur['tanggalFaktur'] ?? '-'}'),
              AppDetailChip(
                  icon: Icons.local_shipping_outlined,
                  label: 'Supplier: ${faktur['namaSupplier'] ?? '-'}'),
              AppDetailChip(
                  icon: Icons.inventory_2_outlined,
                  label: 'Jumlah item: ${faktur['jumlahItem'] ?? '-'}'),
            ],
          ),
          const SizedBox(height: 12),
          AppSectionCard(
            judul: 'Total Faktur',
            child: Text(
              _formatRupiah.format(faktur['totalFakturFinal'] ??
                  faktur['totalFakturManual'] ??
                  faktur['totalHitung'] ??
                  0),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 12),
          AppInfoBanner(
            icon: Icons.info_outline,
            color: AppColors.danger,
            text: '${info.pesan}\n${info.solusi.join('\n')}',
            detail: 'Referensi ${info.kodeReferensi}\n${info.teknis}',
          ),
        ],
      ),
    );
  }

  _LaporanFakturKulakan _buatLaporanFaktur(
      Map<String, dynamic> header, List<Map<String, dynamic>> items) {
    String teks(Map<String, dynamic> sumber, List<String> kunci,
        {String fallback = ''}) {
      for (final k in kunci) {
        final nilai = sumber[k];
        if (nilai != null && '$nilai'.trim().isNotEmpty) return '$nilai'.trim();
      }
      return fallback;
    }

    double angka(Map<String, dynamic> sumber, List<String> kunci) {
      for (final k in kunci) {
        final nilai = sumber[k];
        if (nilai is num) return nilai.toDouble();
        final raw = '$nilai'.trim();
        if (raw.isEmpty || raw == 'null') continue;
        final normal = raw.contains(',')
            ? raw.replaceAll('.', '').replaceAll(',', '.')
            : raw;
        final parsed = double.tryParse(normal) ??
            double.tryParse(raw.replaceAll('.', '').replaceAll(',', '.'));
        if (parsed != null) return parsed;
      }
      return 0;
    }

    final nomorFaktur = teks(header, ['nomorFaktur', 'nomor_faktur'],
        fallback: 'Faktur Kulakan');
    final nomorReferensi = teks(
      header,
      ['nomorReferensi', 'nomorRiwayat', 'nomorPembelian', 'nomorRef'],
      fallback: nomorFaktur.startsWith('PI.')
          ? nomorFaktur.replaceFirst('PI.', 'RI.')
          : '',
    );
    final daftarItem = items.map((it) {
      final qty = angka(it, ['qty', 'jumlah', 'kts']);
      final harga = angka(it, [
        'hargaBeliSatuan',
        'hargaSatuan',
        'harga_beli_satuan',
        'hargaBeli',
        'harga'
      ]);
      final diskon = angka(it, ['diskon', 'diskonBaris', 'potongan']);
      final total = angka(it, ['totalHarga', 'total', 'jumlahHarga']);
      return _ItemLaporanFakturKulakan(
        kode: teks(it, ['kodeBarang', 'kodeProduk', 'barcode', 'sku', 'kode'],
            fallback: '-'),
        nama: teks(it, ['namaProduk', 'namaBarang', 'nama', 'produk'],
            fallback: '-'),
        qty: qty,
        harga: harga,
        diskon: diskon,
        total: total > 0 ? total : (qty * harga) - diskon,
      );
    }).toList();
    final subtotalHeader = angka(header, ['totalHitung', 'subtotal']);
    final subtotal = subtotalHeader > 0
        ? subtotalHeader
        : daftarItem.fold<double>(0, (sum, it) => sum + it.total);
    final diskon = angka(header, ['diskon', 'potongan']);
    final ppn = angka(header, ['ppn', 'pajak']);
    final biayaLain = angka(header, ['biayaLain', 'biaya_lain']);
    final totalHeader =
        angka(header, ['totalFakturFinal', 'totalFaktur', 'total']);
    final total =
        totalHeader > 0 ? totalHeader : subtotal - diskon + ppn + biayaLain;

    return _LaporanFakturKulakan(
      toko: Sesi.instance.tokoNama.trim().isEmpty
          ? 'Ekonomi Syariah'
          : Sesi.instance.tokoNama.trim(),
      alamat: Sesi.instance.tokoAlamat.trim().isEmpty
          ? 'Kab. Cirebon Jawa Barat 45611\nIndonesia'
          : Sesi.instance.tokoAlamat.trim(),
      supplier: teks(header, ['namaSupplier', 'supplier', 'supplierNama'],
          fallback: '-'),
      nomorFaktur: nomorFaktur,
      nomorReferensi: nomorReferensi,
      tanggal: _formatTanggalLaporan(header['tanggalFaktur']),
      keterangan: teks(header, ['keterangan', 'catatan']),
      subtotal: subtotal,
      diskon: diskon,
      ppn: ppn,
      biayaLain: biayaLain,
      total: total,
      items: daftarItem,
    );
  }

  String _formatTanggalLaporan(Object? nilai) {
    if (nilai is DateTime) {
      return DateFormat('dd MMM yyyy', 'id_ID').format(nilai);
    }
    final raw = '$nilai'.trim();
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) {
      return DateFormat('dd MMM yyyy', 'id_ID').format(parsed);
    }
    return raw.isEmpty || raw == 'null' ? '-' : raw;
  }

  String _formatQtyLaporan(double nilai) {
    if (nilai == nilai.roundToDouble()) {
      return _formatAngka.format(nilai.round());
    }
    return _formatAngka.format(nilai);
  }

  String _namaFileAman(String nilai) => nilai
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');

  Future<void> _simpanUnduhanLaporan({
    required String namaFile,
    required Uint8List bytes,
    required String ekstensi,
    required String judulDialog,
    required String pesanSukses,
  }) async {
    final path = await SimpanBerkasHelper.simpanBytes(
      dialogTitle: judulDialog,
      fileName: namaFile,
      allowedExtensions: [ekstensi],
      bytes: bytes,
    );
    if (path == null) return;
    await File(path).writeAsBytes(bytes);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(pesanSukses)));
  }

  Future<void> _unduhFakturExcel(
      Map<String, dynamic> header, List<Map<String, dynamic>> items) async {
    try {
      final data = _buatLaporanFaktur(header, items);
      const tableRow = 9;
      final totalRow = tableRow + data.items.length + 5;
      final rows = <List<Object?>>[
        ['', '', data.toko],
        ['', '', data.alamat],
        const [],
        ['Dari', '', '', '', 'Faktur Pembelian'],
        [data.supplier, '', '', '', ': ${data.nomorFaktur}'],
        [
          '',
          '',
          '',
          '',
          if (data.nomorReferensi.isEmpty) '' else ': ${data.nomorReferensi}'
        ],
        ['', '', '', '', ': ${data.tanggal}'],
        const [],
        const [
          'Kode Barang',
          'Nama Barang',
          'Kts.',
          '@Harga',
          'Diskon',
          'Total Harga'
        ],
        ...data.items.map((it) => [
              it.kode,
              it.nama,
              it.qty,
              it.harga,
              it.diskon,
              it.total,
            ]),
        ['Keterangan', data.keterangan, '', '', 'Sub Total', data.subtotal],
        ['', '', '', '', 'Diskon', data.diskon],
        ['', '', '', '', 'PPN (0%)', data.ppn],
        ['Bagian Pembelian,', '', '', '', 'Biaya Lain-lain', data.biayaLain],
        ['Tgl.', '', '', '', 'Total', data.total],
        ['', '', '', '', 'Halaman 1 dari', 1],
      ];
      final bytes = buildSimpleXlsxReport(
        sheetName: 'Faktur Pembelian',
        rows: rows,
        boldRows: {1, 4, totalRow},
        darkRows: {tableRow, totalRow},
        columnWidths: const [16, 36, 10, 14, 12, 16],
      );
      final aman = _namaFileAman(data.nomorFaktur);
      await _simpanUnduhanLaporan(
        namaFile: 'Faktur-Pembelian-$aman.xlsx',
        bytes: bytes,
        ekstensi: 'xlsx',
        judulDialog: 'Simpan Faktur Pembelian Excel',
        pesanSukses: 'File Excel faktur berhasil dibuat.',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal membuat Excel faktur: $e')));
    }
  }

  /// Bangun dokumen faktur. Dipisah dari penyimpanan supaya tombol Pdf
  /// (simpan berkas) dan Print (kirim ke printer) memakai SATU sumber tata
  /// letak -- kalau digandakan, format cetak akan diam-diam menyimpang dari
  /// format PDF setiap kali salah satunya diubah.
  pw.Document _dokumenFakturPdf(
      Map<String, dynamic> header, List<Map<String, dynamic>> items) {
    final data = _buatLaporanFaktur(header, items);
    final biru = PdfColor.fromInt(0xff0f3b5f);
    final abu = PdfColor.fromInt(0xffe5e7eb);
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        // Faktur pembelian menggunakan A4 potret. Byte yang sama dipakai oleh
        // unduh PDF dan pratinjau cetak agar bentuk dokumen tidak berubah saat
        // pengguna melanjutkan dari preview ke dialog printer.
        pageFormat: PdfPageFormat.a4.portrait,
        margin: const pw.EdgeInsets.all(24),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Halaman ${ctx.pageNumber} dari ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8)),
        ),
        build: (_) => [
          pw.Center(
            child: pw.Column(children: [
              pw.Text(data.toko,
                  style: pw.TextStyle(
                      fontSize: 20, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              pw.Text(data.alamat,
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 9)),
            ]),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: double.infinity,
                      padding: const pw.EdgeInsets.symmetric(vertical: 4),
                      decoration: pw.BoxDecoration(
                          border: pw.Border(bottom: pw.BorderSide(width: 1))),
                      child: pw.Text('Dari',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 10)),
                    ),
                    pw.Container(
                      width: double.infinity,
                      height: 42,
                      color: PdfColor.fromInt(0xffd8dde5),
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text(data.supplier,
                          style: const pw.TextStyle(fontSize: 9)),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 42),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: double.infinity,
                      padding: const pw.EdgeInsets.symmetric(vertical: 4),
                      decoration: pw.BoxDecoration(
                          border: pw.Border(bottom: pw.BorderSide(width: 1))),
                      child: pw.Text('Faktur Pembelian',
                          style: const pw.TextStyle(fontSize: 18)),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(': ${data.nomorFaktur}'),
                    if (data.nomorReferensi.isNotEmpty)
                      pw.Text(': ${data.nomorReferensi}'),
                    pw.Text(': ${data.tanggal}'),
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            border: pw.TableBorder.all(color: abu, width: 0.4),
            headerDecoration: pw.BoxDecoration(color: biru),
            headerStyle: pw.TextStyle(
                color: PdfColors.white,
                fontWeight: pw.FontWeight.bold,
                fontSize: 8),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding:
                const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            columnWidths: {
              0: const pw.FixedColumnWidth(75),
              1: const pw.FlexColumnWidth(2.2),
              2: const pw.FixedColumnWidth(45),
              3: const pw.FixedColumnWidth(70),
              4: const pw.FixedColumnWidth(60),
              5: const pw.FixedColumnWidth(80),
            },
            cellAlignments: {
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
              5: pw.Alignment.centerRight,
            },
            headers: const [
              'Kode Barang',
              'Nama Barang',
              'Kts.',
              '@Harga',
              'Diskon',
              'Total Harga'
            ],
            data: data.items
                .map((it) => [
                      it.kode,
                      it.nama,
                      _formatQtyLaporan(it.qty),
                      _formatAngka.format(it.harga),
                      _formatAngka.format(it.diskon),
                      _formatAngka.format(it.total),
                    ])
                .toList(),
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('Keterangan',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    pw.Container(
                      width: double.infinity,
                      height: 54,
                      padding: const pw.EdgeInsets.all(5),
                      decoration: pw.BoxDecoration(
                          border: pw.Border.all(color: biru, width: 0.8)),
                      child: pw.Text(data.keterangan),
                    ),
                    pw.SizedBox(height: 8),
                    pw.Text('Bagian Pembelian,'),
                    pw.SizedBox(height: 12),
                    pw.Text('Tgl.'),
                  ],
                ),
              ),
              pw.SizedBox(width: 28),
              pw.Container(
                width: 230,
                child: pw.Column(children: [
                  _barisTotalPdf('Sub Total', data.subtotal),
                  _barisTotalPdf('Diskon', data.diskon),
                  _barisTotalPdf('PPN (0%)', data.ppn),
                  _barisTotalPdf('Biaya Lain-lain', data.biayaLain),
                  _barisTotalPdf('Total', data.total,
                      gelap: true, warnaGelap: biru),
                ]),
              ),
            ],
          ),
        ],
      ),
    );
    return doc;
  }

  Future<void> _unduhFakturPdf(
      Map<String, dynamic> header, List<Map<String, dynamic>> items) async {
    try {
      final doc = _dokumenFakturPdf(header, items);
      final aman = _namaFileAman(_buatLaporanFaktur(header, items).nomorFaktur);
      await _simpanUnduhanLaporan(
        namaFile: 'Faktur-Pembelian-$aman.pdf',
        bytes: await doc.save(),
        ekstensi: 'pdf',
        judulDialog: 'Simpan Faktur Pembelian PDF',
        pesanSukses: 'File PDF faktur berhasil dibuat.',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal membuat PDF faktur: $e')));
    }
  }

  /// Tampilkan faktur lebih dahulu di pratinjau aplikasi. Dialog printer baru
  /// dibuka setelah pengguna menekan tombol cetak di dalam pratinjau. Ini
  /// menghindari dialog Print Setup Windows yang tidak memperlihatkan isi dan
  /// tetap memakai tata letak yang PERSIS SAMA dengan tombol Pdf.
  Future<void> _cetakFaktur(
      Map<String, dynamic> header, List<Map<String, dynamic>> items) async {
    try {
      final doc = _dokumenFakturPdf(header, items);
      final aman = _namaFileAman(_buatLaporanFaktur(header, items).nomorFaktur);
      final isi = await doc.save();
      if (!mounted) return;
      await tampilkanPratinjauPdf(
        context,
        judul: 'Faktur-Pembelian-$aman',
        isi: isi,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal mencetak faktur: $e')));
    }
  }

  pw.Widget _barisTotalPdf(String label, double nilai,
      {bool gelap = false, PdfColor? warnaGelap}) {
    return pw.Container(
      color: gelap ? warnaGelap : PdfColors.white,
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label,
              style: pw.TextStyle(
                  color: gelap ? PdfColors.white : PdfColors.black,
                  fontWeight: gelap ? pw.FontWeight.bold : pw.FontWeight.normal,
                  fontSize: 8)),
          pw.Text(_formatAngka.format(nilai),
              style: pw.TextStyle(
                  color: gelap ? PdfColors.white : PdfColors.black,
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 8)),
        ],
      ),
    );
  }

  Widget _barisRingkas(String label, String nilai, {bool tebal = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(color: AppColors.textSecondaryOf(context))),
          Text(nilai,
              style: TextStyle(
                  fontWeight: tebal ? FontWeight.w800 : FontWeight.w600,
                  color: tebal
                      ? AppColors.primary
                      : AppColors.textPrimaryOf(context))),
        ],
      ),
    );
  }

  int get _totalHalaman => (_total / _pageSize).ceil().clamp(1, 999999);

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muatRiwayat,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (Sesi.instance.bolehEntriKulakan) ...[
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _bukaEntriFaktur,
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    label: const Text('Entri Faktur'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final berubah = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => const KulakanBulkEntryScreen(),
                        ),
                      );
                      if (berubah == true) {
                        _halaman = 1;
                        await _muatRiwayat();
                      }
                    },
                    icon: const Icon(Icons.playlist_add_outlined, size: 18),
                    label: const Text('Bulk Entry Faktur'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ] else
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                  'Hanya admin/supervisor toko yang dapat mencatat kulakan baru. Riwayat di bawah tetap bisa dilihat.',
                  style: TextStyle(
                      fontSize: 12,
                      color: Colors.black54,
                      fontStyle: FontStyle.italic)),
            ),
          const Text('Riwayat Faktur',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 8),
          SizedBox(
            height: 96,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                SizedBox(
                    width: 190,
                    child: AppKpiCard(
                        icon: Icons.receipt_long_outlined,
                        warna: AppColors.primary,
                        nilai: '$_total',
                        label: 'Total Faktur')),
                const SizedBox(width: 8),
                SizedBox(
                  width: 190,
                  child: AppKpiCard(
                    icon: Icons.payments_outlined,
                    warna: AppColors.teal,
                    nilai: _formatRupiah.format(_riwayat.fold<num>(
                        0, (a, f) => a + ((f['totalHitung'] as num?) ?? 0))),
                    label: 'Nilai (hal. ini)',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          AppSearchField(
            labelText: 'Cari Riwayat',
            hintText: 'Cari nomor faktur/nama supplier...',
            gayaForm: true,
            onChanged: (v) {
              _kataKunciRiwayat = v;
              _halaman = 1;
              _muatRiwayat();
            },
          ),
          const SizedBox(height: 8),
          BannerPerubahanServer(
            key: ValueKey('perubahan:${_diff.versi}'),
            baru: _diff.idBaru.length,
            berubah: _diff.idBerubah.length,
            dihapus: _diff.jumlahHapus,
          ),
          if (_memuatRiwayat)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()))
          else if (_errorRiwayat != null)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_errorRiwayat!),
                  AppDetailGalatOpsional(detail: detailUntuk(_errorRiwayat)),
                ])))
          else
            AppDataTable(
              minWidth: 900,
              emptyText: 'Belum ada riwayat faktur.',
              columns: const [
                AppTableColumn('Faktur', flex: 2),
                AppTableColumn('Tanggal', flex: 2),
                AppTableColumn('Supplier', flex: 2),
                AppTableColumn('Item', flex: 1, align: TextAlign.right),
                AppTableColumn('Total', flex: 2, align: TextAlign.right),
                AppTableColumn('Aksi', width: 64, align: TextAlign.center),
              ],
              rows: _riwayat.map((f) {
                final supplier =
                    (f['namaSupplier'] as String?)?.isNotEmpty == true
                        ? '${f['namaSupplier']}'
                        : (f['supplierNama'] as String?)?.isNotEmpty == true
                            ? '${f['supplierNama']}'
                            : '-';
                final diskon = (f['diskon'] as num?) ?? 0;
                final totalFinal = diskon > 0
                    ? ((f['totalHitung'] as num? ?? 0) - diskon)
                    : (f['totalFakturFinal'] ??
                        f['totalHitung'] ??
                        f['total'] ??
                        f['totalFaktur'] ??
                        0);
                final ket = '${f['keterangan'] ?? ''}'.trim();
                final kunciBaris = f['_kunci'] is String ? '${f['_kunci']}' : '';
                final sedangAntreLokal =
                    f['fakturId'] == null && kunciBaris.isNotEmpty;
                final statusSinkronLokal = sedangAntreLokal
                    ? MasterOffline.statusBaris(kunciBaris)
                    : null;
                final gagalSinkronLokal =
                    statusSinkronLokal == StatusBarisSinkron.gagal;
                final bolehHapus = !sedangAntreLokal &&
                    (Sesi.instance.bolehKelola ||
                        Sesi.instance.bolehAksiPos('kulakan', 'delete'));
                return AppTableRowData(cells: [
                  AppTableCell(
                    flex: 2,
                    child: KilauBaris(
                      kunci: _kunciKilau(f),
                      idBaru: _diff.idBaru,
                      idBerubah: _diff.idBerubah,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text('${f['nomorFaktur']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13)),
                              ),
                              Builder(builder: (_) {
                                final st = '${f['statusPersetujuan'] ?? ''}'
                                    .trim()
                                    .toUpperCase();
                                if (st != 'DIUSULKAN' && st != 'DITOLAK') {
                                  return const SizedBox.shrink();
                                }
                                final merah = st == 'DITOLAK';
                                return Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: merah
                                          ? Colors.red.shade50
                                          : Colors.orange.shade50,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                          color: merah
                                              ? Colors.red.shade600
                                              : Colors.orange.shade700,
                                          width: 0.8),
                                    ),
                                    child: Text(
                                      merah ? 'DITOLAK' : 'USULAN',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: merah
                                            ? Colors.red.shade900
                                            : Colors.orange.shade900,
                                      ),
                                    ),
                                  ),
                                );
                              }),
                              if (sedangAntreLokal) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: gagalSinkronLokal
                                        ? Colors.red.shade50
                                        : Colors.amber.shade100,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                        color: gagalSinkronLokal
                                            ? Colors.red.shade600
                                            : Colors.amber.shade700,
                                        width: 0.8),
                                  ),
                                  child: Text(
                                    gagalSinkronLokal
                                        ? 'Perlu Perbaikan'
                                        : 'Menunggu Sinkron',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: gagalSinkronLokal
                                          ? Colors.red.shade900
                                          : Colors.amber.shade900,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (ket.isNotEmpty)
                            Text(ket,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondaryOf(context))),
                        ],
                      ),
                    ),
                  ),
                  AppTableCell.text(_formatTanggalTabelRiwayat(f['tanggalFaktur']), flex: 2),
                  AppTableCell.text(supplier, flex: 2),
                  AppTableCell.text('${f['jumlahItem'] ?? 0}',
                      flex: 1, align: TextAlign.right),
                  AppTableCell.text(_formatRupiah.format(totalFinal),
                      flex: 2,
                      align: TextAlign.right,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 12.5)),
                  AppTableCell(
                    width: 64,
                    align: TextAlign.center,
                    child: AksiBarisMenu(
                      aksi: [
                        if ('${f['statusPersetujuan'] ?? ''}'.trim().toUpperCase() ==
                            'DIUSULKAN') ...[
                          AksiBaris(
                            ikon: Icons.check_circle_outline,
                            label: 'Setujui Faktur (tambah stok)',
                            onTap: () => _setujuiFaktur(f),
                          ),
                          AksiBaris(
                            ikon: Icons.cancel_outlined,
                            label: 'Tolak Usulan Faktur',
                            merusak: true,
                            onTap: () => _tolakFaktur(f),
                          ),
                        ],
                        AksiBaris(
                          ikon: Icons.visibility_outlined,
                          label: 'Detail / Edit Faktur',
                          onTap: () => _lihatDetailFaktur(f),
                        ),
                        if (bolehHapus)
                          AksiBaris(
                            ikon: Icons.delete_outline,
                            label: 'Batalkan / Hapus Faktur',
                            merusak: true,
                            onTap: () => _batalkanFaktur(f, null, false),
                          ),
                      ],
                    ),
                  ),
                ], onTap: () => _lihatDetailFaktur(f));
              }).toList(),
              pagination: AppTablePagination(
                halaman: _halaman,
                totalHalaman: _totalHalaman,
                totalData: _total,
                labelData: 'faktur',
                onSebelumnya: _halaman > 1 ? () => _pindah(_halaman - 1) : null,
                onBerikutnya: _halaman < _totalHalaman
                    ? () => _pindah(_halaman + 1)
                    : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _KulakanFakturEntryPage extends StatefulWidget {
  final _TabKulakanFakturState state;

  const _KulakanFakturEntryPage({required this.state});

  @override
  State<_KulakanFakturEntryPage> createState() =>
      _KulakanFakturEntryPageState();
}

class _KulakanFakturEntryPageState extends State<_KulakanFakturEntryPage> {
  @override
  void initState() {
    super.initState();
    widget.state._refreshHalamanEntri = () {
      if (mounted) setState(() {});
    };
  }

  @override
  void dispose() {
    if (widget.state._refreshHalamanEntri != null) {
      widget.state._refreshHalamanEntri = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.kulakan,
      judul: 'Entri Faktur Kulakan',
      subjudul: 'Input faktur pembelian dan barang yang diterima',
      scrollable: false,
      body: widget.state._buildFormEntriFaktur(),
      aksiHeader: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).pop(false),
        icon: const Icon(Icons.arrow_back, size: 18),
        label: const Text('Kembali'),
      ),
    );
  }
}

/// Bottom-sheet picker Supplier (`library.Penyedia`, gap-closure "supplier belum ngelink ke
/// master supplier") -- cari via `penyedia_list`, tambah cepat via `penyedia_simpan` (inline,
/// tanpa perlu pindah ke modul lain) supaya alur "supplier baru belum terdaftar" tidak memblokir.
class _SheetPilihSupplier extends StatefulWidget {
  const _SheetPilihSupplier();
  @override
  State<_SheetPilihSupplier> createState() => _SheetPilihSupplierState();
}

class _SheetPilihSupplierState extends State<_SheetPilihSupplier> {
  final _cariController = TextEditingController();
  final _namaBaruController = TextEditingController();
  bool _memuat = true;
  bool _menyimpanBaru = false;
  bool _tampilFormBaru = false;
  List<Map<String, dynamic>> _daftar = [];

  @override
  void initState() {
    super.initState();
    _cari('');
  }

  @override
  void dispose() {
    _cariController.dispose();
    _namaBaruController.dispose();
    super.dispose();
  }

  Future<void> _cari(String keyword) async {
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
      // gagal muat -- biarkan daftar kosong, bukan blocker fatal utk sheet ini.
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _simpanSupplierBaru() async {
    final nama = _namaBaruController.text.trim();
    if (nama.isEmpty) return;
    setStateIfMounted(() => _menyimpanBaru = true);
    try {
      // Supplier baru boleh dibuat offline: id SEMENTARA-nya langsung dapat dipakai
      // faktur yang diketik menyusul, dan ditukar dengan id server saat antreannya
      // terkirim (lihat MasterOffline.tukarIdSementara).
      final idLokal = MasterOffline.idSementaraBaru();
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'penyedia_simpan',
        body: {'nama': nama},
        kunci: 'penyedia:baru:${DateTime.now().microsecondsSinceEpoch}',
        idLokal: idLokal,
        entitas: 'penyedia',
      );
      if (mounted) {
        Navigator.of(context).pop({
          'id': hasil['id'] ?? idLokal,
          'nama': hasil['nama'] ?? nama,
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal menambah supplier: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpanBaru = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Pilih Supplier',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 12),
            AppSearchField(
              controller: _cariController,
              labelText: 'Cari nama supplier...',
              gayaForm: true,
              onChanged: _cari,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      controller: scrollController,
                      children: [
                        ..._daftar.map((s) => ListTile(
                              leading:
                                  const Icon(Icons.local_shipping_outlined),
                              title: Text('${s['nama']}'),
                              subtitle:
                                  (s['telp'] as String?)?.isNotEmpty == true
                                      ? Text('${s['telp']}')
                                      : null,
                              onTap: () => Navigator.of(context).pop(s),
                            )),
                        if (_daftar.isEmpty)
                          const Padding(
                              padding: EdgeInsets.all(20),
                              child: Text('Tidak ada supplier ditemukan.')),
                      ],
                    ),
            ),
            const Divider(),
            if (!_tampilFormBaru)
              TextButton.icon(
                onPressed: () =>
                    setStateIfMounted(() => _tampilFormBaru = true),
                icon: const Icon(Icons.add),
                label: const Text('Tambah Supplier Baru'),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _namaBaruController,
                      decoration: AppFormStyle.fieldDecoration(context,
                          labelText: 'Nama Supplier Baru', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _menyimpanBaru ? null : _simpanSupplierBaru,
                    icon: _menyimpanBaru
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.check),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _LaporanFakturKulakan {
  final String toko;
  final String alamat;
  final String supplier;
  final String nomorFaktur;
  final String nomorReferensi;
  final String tanggal;
  final String keterangan;
  final double subtotal;
  final double diskon;
  final double ppn;
  final double biayaLain;
  final double total;
  final List<_ItemLaporanFakturKulakan> items;

  const _LaporanFakturKulakan({
    required this.toko,
    required this.alamat,
    required this.supplier,
    required this.nomorFaktur,
    required this.nomorReferensi,
    required this.tanggal,
    required this.keterangan,
    required this.subtotal,
    required this.diskon,
    required this.ppn,
    required this.biayaLain,
    required this.total,
    required this.items,
  });
}

class _ItemLaporanFakturKulakan {
  final String kode;
  final String nama;
  final double qty;
  final double harga;
  final double diskon;
  final double total;

  const _ItemLaporanFakturKulakan({
    required this.kode,
    required this.nama,
    required this.qty,
    required this.harga,
    required this.diskon,
    required this.total,
  });
}
