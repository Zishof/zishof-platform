import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:core_db/core_db.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../api_client.dart';
import '../app_variant.dart';
import '../services/master_offline.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import '../widgets/app_components.dart';
import '../widgets/penanda_data_tersimpan.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/dialog_analisis_data.dart';
import '../services/simpan_berkas_helper.dart';
import 'pengadaan_cetak_util.dart';
import 'pergerakan_stok_tab.dart';

/// Jalankan+tampilkan SATU laporan dari katalog (spec §Laporan-Laporan) --
/// form filter dibangun murni dari metadata katalog (`produk`/`pelanggan`/
/// `perToko` flags), TIDAK ada satu pun kode khusus per-laporan di sini.
/// Kontrak `laporan_jalankan`/`laporan_pdf` (r/tglMulai/tglSampai/qProduk/
/// qPelanggan/perToko -> kolom+baris+grup+grandTotal) generik utk ~150
/// laporan sekaligus -- lihat JavaDoc PosApi.prosesLaporanJalankan di server.
class LaporanDetailScreen extends StatefulWidget {
  final Map<String, dynamic> item;

  /// Daftar Satuan Kerja (unit usaha) dari respons katalog: `[{id, kode, nama}]`
  /// dengan baris pertama "Semua Unit (Konsolidasi)" berid 0. Kosong berarti
  /// server belum mengirimkannya (versi lama) -- pemilih unit tidak ditampilkan
  /// dan laporan berjalan persis seperti sebelumnya.
  final List<Map<String, dynamic>> satuanKerja;

  /// Unit yang dipra-pilih (konfigurasi `satuan_kerja_kantin` di server).
  final int satuanKerjaDefault;

  /// Daftar Divisi (`akunting.devisi`) untuk menyaring laporan per divisi atau
  /// konsolidasi seluruh divisi (`id == 0`).
  final List<Map<String, dynamic>> devisi;

  /// Hasil laporan awal untuk mode offline / mock / testing
  final Map<String, dynamic>? hasilAwal;

  /// Jika true, laporan otomatis langsung dijalankan saat layar dibuka (mis.
  /// ketika dibuka dari kartu Menu Utama Shortcut).
  final bool autoTampilkan;

  const LaporanDetailScreen({
    super.key,
    required this.item,
    this.satuanKerja = const [],
    this.satuanKerjaDefault = 0,
    this.devisi = const [],
    this.hasilAwal,
    this.autoTampilkan = false,
  });

  @override
  State<LaporanDetailScreen> createState() => _LaporanDetailScreenState();
}

class _LaporanDetailScreenState extends State<LaporanDetailScreen>
    with JejakGalat {
  final _formatTgl = DateFormat('yyyy-MM-dd');
  DateTime? _tglMulai;
  DateTime? _tglSampai;
  final _controllerProduk = TextEditingController();
  final _controllerPelanggan = TextEditingController();
  final _controllerKasir = TextEditingController();
  int _tokoFilterId = 0;
  List<Map<String, dynamic>> _daftarTokoFilter = const [];
  bool _perToko = false;
  bool _tampilkanMemberNol = false;
  String _modeLaporan = '';
  final _controllerKop = TextEditingController();

  Map<String, String> get _pilihanMode => switch (widget.item['id']) {
        'pnj_per_cabang' => {
            '': 'Ringkasan cabang',
            'harian': 'Harian: Penjualan, BPP, Laba'
          },
        'pnj_per_pemasok' => {
            '': 'Rincian produk',
            'global': 'Ringkasan global per pemasok'
          },
        'pnj_per_kategori_pelanggan' => {
            '': 'Ringkasan kategori',
            'member': 'Rincian setiap member'
          },
        'pergerakan_stok_barang' => {
            '': 'Semua Barang (Bergerak & Tidak Bergerak)',
            'tidak_bergerak':
                'Hanya Item Tidak Bergerak (Tidak Ada Mutasi di Periode Ini)',
            'tidak_terjual':
                'Hanya Item Tanpa Penjualan / Dead Stock (Stok Akhir > 0)',
            'bergerak': 'Hanya Item yang Bergerak (Ada Transaksi di Periode Ini)'
          },
        _ => {},
      };
  int? _satkerId;
  int _devisiId = 0;
  List<Map<String, dynamic>> _daftarDevisi = const [];
  int _jenisProdukId = 0;
  List<Map<String, dynamic>> _daftarJenisProduk = const [];

  int _versiPermintaan = 0;
  bool _memuat = false;
  bool _memprosesPdf = false;
  String? _pesanError;
  Map<String, dynamic>? _hasil;

  /// Benar selama yang tampil masih salinan lokal (server belum menjawab, atau
  /// gagal karena offline) -- menyalakan PenandaDataTersimpan.
  bool _dariCache = false;
  DateTime? _cacheDisimpanPada;

  bool get _adaFilterProduk => widget.item['produk'] == true;
  bool get _adaFilterKategoriProduk => widget.item['kategoriProduk'] == true;
  bool get _adaFilterPelanggan => widget.item['pelanggan'] == true;
  bool get _adaFilterKasir => widget.item['kasir'] == true;
  bool get _adaFilterToko =>
      Sesi.instance.multiToko || Sesi.instance.isAdmin;
  bool get _adaFilterPerToko => widget.item['perToko'] == true;
  bool get _adalahLaporanKategoriMember =>
      widget.item['id'] == 'pnj_per_kategori_member' ||
      (widget.item['id'] == 'pnj_per_kategori_pelanggan' &&
          _modeLaporan == 'member');

  /// Laporan berbasis JURNAL akuntansi bergantung pada Satuan Kerja: satu
  /// instalasi melayani banyak unit usaha (sekolah, mart, katering, laundry)
  /// yang masing-masing punya paket laporannya sendiri plus konsolidasi.
  bool get _adaFilterSatker =>
      widget.item['satker'] == true && widget.satuanKerja.isNotEmpty;

  bool get _adaFilterDevisi =>
      (widget.item['devisi'] == true || widget.item['satker'] == true) &&
      _daftarDevisi.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _controllerKop.text = AppVariant.isAlBahjah ? 'Ekonomi Syariah' : '';
    _controllerKop.addListener(_filterBerubah);
    _controllerProduk.addListener(_filterBerubah);
    _controllerPelanggan.addListener(_filterBerubah);
    _controllerKasir.addListener(_filterBerubah);
    if (_adaFilterToko) {
      _daftarTokoFilter = Sesi.instance.daftarToko
          .map((t) => Map<String, dynamic>.from(t))
          .toList();
      if (_daftarTokoFilter.isEmpty) {
        _muatOpsiTokoFilter();
      }
    }
    final sekarang = DateTime.now();
    _tglMulai = widget.item['tglMulai'] != null
        ? DateTime.tryParse('${widget.item['tglMulai']}') ??
            DateTime(sekarang.year, sekarang.month, 1)
        : DateTime(sekarang.year, sekarang.month, 1);
    _tglSampai = widget.item['tglSampai'] != null
        ? DateTime.tryParse('${widget.item['tglSampai']}') ?? sekarang
        : sekarang;
    // Pra-pilih unit bawaan server bila ada di daftar; kalau tidak, "Semua Unit".
    final adaBawaan = widget.satuanKerja
        .any((e) => (e['id'] as num?)?.toInt() == widget.satuanKerjaDefault);
    _satkerId = adaBawaan ? widget.satuanKerjaDefault : 0;
    _daftarDevisi = List<Map<String, dynamic>>.from(widget.devisi);
    if (_daftarDevisi.isEmpty &&
        (widget.item['devisi'] == true || widget.item['satker'] == true)) {
      _muatOpsiDevisi();
    }
    if (_adaFilterKategoriProduk) {
      _muatOpsiJenisProduk();
    }
    if (widget.hasilAwal != null) {
      _hasil = Map<String, dynamic>.from(widget.hasilAwal!);
    } else if (widget.autoTampilkan) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _tampilkan();
        }
      });
    }
  }

  Future<void> _muatOpsiJenisProduk() async {
    try {
      final res = await ApiClient.instance
          .aksi('laporan_kategori_produk_opsi', const <String, dynamic>{});
      if (!mounted) return;
      final list = ((res['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => <String, dynamic>{
                'id': (e['id'] as num?)?.toInt() ?? 0,
                'nama': '${e['nama'] ?? ''}'.trim(),
              })
          .where((e) => (e['id'] as int) > 0 && (e['nama'] as String).isNotEmpty)
          .toList();
      if (list.isNotEmpty) {
        setStateIfMounted(() => _daftarJenisProduk = list);
        return;
      }
    } catch (_) {}
    try {
      final resMaster = await MasterOffline.daftarDenganCache(
        'jenis_produk_list',
        const {'page': 1, 'page_size': 500},
        'master:jenis_produk:opsi_laporan_detail',
      );
      if (!mounted) return;
      final list = ((resMaster['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => <String, dynamic>{
                'id': (e['id'] as num?)?.toInt() ?? 0,
                'nama': '${e['nama'] ?? ''}'.trim(),
              })
          .where((e) => (e['id'] as int) > 0 && (e['nama'] as String).isNotEmpty)
          .toList()
        ..sort((a, b) => (a['nama'] as String)
            .toLowerCase()
            .compareTo((b['nama'] as String).toLowerCase()));
      setStateIfMounted(() => _daftarJenisProduk = list);
    } catch (_) {}
  }

  Future<void> _muatOpsiDevisi() async {
    try {
      final res = await MasterOffline.daftarDenganCache(
        'jurnal_umum_devisi',
        const {},
        'master:jurnal_devisi',
      );
      if (!mounted) return;
      final list = ((res['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (list.isNotEmpty) {
        setStateIfMounted(() {
          _daftarDevisi = [
            const {'id': 0, 'kode': '', 'nama': 'Semua Divisi (Konsolidasi)'},
            ...list,
          ];
        });
      }
    } catch (_) {}
  }

  Future<void> _muatOpsiTokoFilter() async {
    try {
      final res = await ApiClient.instance
          .aksi('daftar_toko_saya', const <String, dynamic>{});
      if (!mounted) return;
      final list = ((res['daftarToko'] ?? res['data']) as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (list.isNotEmpty) {
        setStateIfMounted(() => _daftarTokoFilter = list);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _controllerKop.dispose();
    _controllerProduk.dispose();
    _controllerPelanggan.dispose();
    _controllerKasir.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buatPayload() {
    return {
      'r': widget.item['id'],
      if (_modeLaporan.isNotEmpty) 'modeLaporan': _modeLaporan,
      if (_controllerKop.text.trim().isNotEmpty)
        'kopNama': _controllerKop.text.trim(),
      if (_tglMulai != null) 'tglMulai': _formatTgl.format(_tglMulai!),
      if (_tglSampai != null) 'tglSampai': _formatTgl.format(_tglSampai!),
      if (_adaFilterToko && _tokoFilterId > 0) 'tokoId': '$_tokoFilterId',
      if (_adaFilterProduk && _controllerProduk.text.trim().isNotEmpty)
        'qProduk': _controllerProduk.text.trim(),
      if (_adaFilterKategoriProduk && _jenisProdukId > 0)
        'jenisProdukId': '$_jenisProdukId',
      if (_adaFilterPelanggan && _controllerPelanggan.text.trim().isNotEmpty)
        'qPelanggan': _controllerPelanggan.text.trim(),
      if (_adaFilterKasir && _controllerKasir.text.trim().isNotEmpty)
        'qKasir': _controllerKasir.text.trim(),
      if (_adaFilterPerToko && _modeLaporan.isEmpty && _perToko)
        'perToko': 'true',
      if (_adalahLaporanKategoriMember && _tampilkanMemberNol)
        'tampilkanMemberNol': 'true',
      if (_adaFilterSatker && _satkerId != null) 'satkerId': '$_satkerId',
      if (_adaFilterDevisi && _devisiId > 0) 'devisiId': '$_devisiId',
    };
  }

  /// Kunci cache "baca lokal dulu" utk SATU laporan + SATU kombinasi filter.
  /// WAJIB memuat seluruh parameter yang mengubah isi laporan (id laporan,
  /// periode, cari produk/pelanggan, per toko) -- salah kunci berarti hasil
  /// periode A menimpa periode B.
  String _kunciCache(Map<String, dynamic> payload) =>
      'laporan:jalankan:v3:${jsonEncode([
            ApiClient.baseUrl,
            Sesi.instance.tenantId,
            Sesi.instance.userId,
            Sesi.instance.tokoId,
            payload
          ])}';

  void _hapusHasil() {
    _versiPermintaan++;
    _hasil = null;
    _dariCache = false;
    _cacheDisimpanPada = null;
    _pesanError = null;
    _memuat = false;
  }

  void _filterBerubah() => setStateIfMounted(_hapusHasil);

  /// Fallback kompatibilitas untuk laporan `posisi_mutasi_per_tanggal` apabila
  /// server belum di-redeploy (`status == 'soon'`): menyusun 13 kolom Posisi
  /// Mutasi per Tanggal (Saldo Awal, Nilai Awal, Masuk, Nilai Masuk, Keluar,
  /// Nilai Keluar, Retur, Nilai Retur, Koreksi SO/Ajusmen, Nilai Ajusmen,
  /// Saldo Akhir, Nilai Akhir) beserta baris TOTAL / RESUME KESELURUHAN dari
  /// endpoint `produk_mutasi_ringkasan` dan `produk_mutasi_per_tanggal` yang
  /// sudah aktif di server.
  Future<Map<String, dynamic>> _bangunFallbackPosisiMutasiPerTanggal() async {
    final mulai = _tglMulai ?? DateTime(DateTime.now().year, DateTime.now().month, 1);
    final sampai = _tglSampai ?? DateTime.now();
    final dariStr = _formatTgl.format(mulai);
    final sampaiStr = _formatTgl.format(sampai);
    final kw = _controllerProduk.text.trim();

    final ringkasanRes = await ApiClient.instance.aksi(
      'produk_mutasi_ringkasan',
      <String, dynamic>{
        'dari': dariStr,
        'sampai': sampaiStr,
        'page': 1,
        'page_size': 6,
        if (kw.isNotEmpty) 'keyword': kw,
        if (_jenisProdukId > 0) 'kategori_id': _jenisProdukId,
      },
    );
    final perTglRes = await ApiClient.instance.aksi(
      'produk_mutasi_per_tanggal',
      <String, dynamic>{
        'dari': dariStr,
        'sampai': sampaiStr,
        'page': 1,
        'page_size': 1,
        if (kw.isNotEmpty) 'keyword': kw,
        if (_jenisProdukId > 0) 'kategori_id': _jenisProdukId,
      },
    );

    final sumPeriode =
        (ringkasanRes['summary'] as Map?)?.cast<String, dynamic>() ?? {};
    double runningQty = (sumPeriode['saldoAwal'] as num?)?.toDouble() ?? 0.0;
    double runningNilai = (sumPeriode['nilaiAwal'] as num?)?.toDouble() ?? 0.0;
    final awalQtyPeriode = runningQty;
    final awalNilaiPeriode = runningNilai;

    final byDate = <String, Map<String, dynamic>>{};
    for (final item
        in ((perTglRes['rekapHarian'] ?? perTglRes['summaryPerTanggal'])
                    as List? ??
                const [])
            .whereType<Map>()) {
      final m = Map<String, dynamic>.from(item);
      final tgl = '${m['tanggal'] ?? ''}'.trim();
      if (tgl.isNotEmpty) byDate[tgl] = m;
    }

    final baris = <List<dynamic>>[];
    double totMasuk = 0,
        totNilaiMasuk = 0,
        totKeluar = 0,
        totNilaiKeluar = 0,
        totRetur = 0,
        totNilaiRetur = 0,
        totAdj = 0,
        totNilaiAdj = 0;

    final fmtTglLabel = DateFormat('dd-MMM-yyyy', 'id_ID');
    var cur = DateTime(mulai.year, mulai.month, mulai.day);
    final end = DateTime(sampai.year, sampai.month, sampai.day);
    while (!cur.isAfter(end)) {
      final tglIso = _formatTgl.format(cur);
      final d = byDate[tglIso] ?? const <String, dynamic>{};
      final msk = (d['masuk'] as num?)?.toDouble() ?? 0.0;
      final nMsk = (d['nilaiMasuk'] as num?)?.toDouble() ?? 0.0;
      final klr = (d['keluar'] as num?)?.toDouble() ?? 0.0;
      final nKlr = (d['nilaiKeluar'] as num?)?.toDouble() ?? 0.0;
      final rtr = (d['retur'] as num?)?.toDouble() ?? 0.0;
      final nRtr = (d['nilaiRetur'] as num?)?.toDouble() ?? 0.0;
      final adj = (d['penyesuaian'] as num?)?.toDouble() ?? 0.0;
      final nAdj = (d['nilaiPenyesuaian'] as num?)?.toDouble() ?? 0.0;

      final sAwal = runningQty;
      final nAwal = runningNilai;
      final sAkhir = sAwal + msk - klr + rtr + adj;
      final nAkhir = nAwal + nMsk - nKlr + nRtr + nAdj;
      runningQty = sAkhir;
      runningNilai = nAkhir;

      totMasuk += msk;
      totNilaiMasuk += nMsk;
      totKeluar += klr;
      totNilaiKeluar += nKlr;
      totRetur += rtr;
      totNilaiRetur += nRtr;
      totAdj += adj;
      totNilaiAdj += nAdj;

      baris.add(<dynamic>[
        fmtTglLabel.format(cur),
        sAwal,
        nAwal,
        msk,
        nMsk,
        klr,
        nKlr,
        rtr,
        nRtr,
        adj,
        nAdj,
        sAkhir,
        nAkhir,
      ]);
      cur = cur.add(const Duration(days: 1));
    }

    if (baris.isNotEmpty) {
      baris.add(<dynamic>[
        'TOTAL / RESUME KESELURUHAN',
        awalQtyPeriode,
        awalNilaiPeriode,
        totMasuk,
        totNilaiMasuk,
        totKeluar,
        totNilaiKeluar,
        totRetur,
        totNilaiRetur,
        totAdj,
        totNilaiAdj,
        runningQty,
        runningNilai,
      ]);
    }

    final sampelList = ((ringkasanRes['data'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final totalCocok =
        (ringkasanRes['total'] as num?)?.toInt() ?? sampelList.length;
    String infoCakupan;
    if (totalCocok == 1 && sampelList.isNotEmpty) {
      final p = sampelList.first;
      final kd = '${p['kode'] ?? ''}'.trim();
      final nm = '${p['nama'] ?? ''}'.trim();
      infoCakupan =
          'Cakupan Produk (1 Item Spesifik): ${kd.isEmpty ? '' : '[$kd] '}$nm. ';
    } else if (totalCocok > 1 && kw.isNotEmpty) {
      final daftarNama = sampelList.take(5).map((p) {
        final kd = '${p['kode'] ?? ''}'.trim();
        final nm = '${p['nama'] ?? ''}'.trim();
        return '${kd.isEmpty ? '' : '[$kd] '}$nm';
      }).join(', ');
      final sisa = totalCocok - sampelList.take(5).length;
      infoCakupan =
          'PERHATIAN CAKUPAN FILTER ("$kw"): Angka di bawah adalah GABUNGAN dari $totalCocok produk yang cocok '
          '($daftarNama${sisa > 0 ? ', ... (+$sisa produk lainnya)' : ''}). '
          'Untuk melihat mutasi 1 produk saja, ketik Kode Barang atau Barcode lengkap produk tersebut. ';
    } else if (totalCocok > 1) {
      infoCakupan =
          'Cakupan Persediaan: Gabungan seluruh $totalCocok produk pada filter aktif. ';
    } else {
      infoCakupan = '';
    }

    return <String, dynamic>{
      'status': '00',
      'judul': 'Laporan Posisi Mutasi per Tanggal',
      'catatan': '${infoCakupan}Rekap posisi dan pergerakan inventory per tanggal secara Kuantitas (Qty) maupun Rupiah (HPP): '
          'Saldo Akhir = Saldo Awal + Masuk - Keluar + Retur + Koreksi SO (Ajusmen). '
          'Pada baris TOTAL / RESUME KESELURUHAN, Saldo Awal adalah posisi awal periode, '
          'Masuk/Keluar/Retur/Koreksi SO adalah total akumulasi pergerakan selama periode, '
          'dan Saldo Akhir adalah posisi akhir periode.',
      'grup': -1,
      'grandTotal': false,
      'kopKustomDidukung': true,
      'kopNama': _controllerKop.text.trim(),
      'periode':
          'Dari ${DateFormat('dd MMM yyyy', 'id_ID').format(mulai)} s/d ${DateFormat('dd MMM yyyy', 'id_ID').format(sampai)}',
      'kolom': const <Map<String, String>>[
        {'l': 'Tanggal', 't': 'text'},
        {'l': 'Saldo Awal', 't': 'num'},
        {'l': 'Nilai Awal', 't': 'num'},
        {'l': 'Masuk', 't': 'num'},
        {'l': 'Nilai Masuk', 't': 'num'},
        {'l': 'Keluar', 't': 'num'},
        {'l': 'Nilai Keluar', 't': 'num'},
        {'l': 'Retur', 't': 'num'},
        {'l': 'Nilai Retur', 't': 'num'},
        {'l': 'Koreksi SO (Ajusmen)', 't': 'num'},
        {'l': 'Nilai Ajusmen', 't': 'num'},
        {'l': 'Saldo Akhir', 't': 'num'},
        {'l': 'Nilai Akhir', 't': 'num'},
      ],
      'baris': baris,
    };
  }
  /// Menyaring baris konsumen/member yang nilai transaksi belanjanya Rp 0 pada
  /// laporan Penjualan per Kategori & Member ketika opsi [_tampilkanMemberNol]
  /// tidak dicentang, sehingga aplikasi desktop langsung menyembunyikan baris
  /// Rp 0 meskipun server belum di-redeploy.
  Map<String, dynamic> _saringHasilMemberNol(Map<String, dynamic> asal) {
    if (!_adalahLaporanKategoriMember || _tampilkanMemberNol) return asal;
    final barisAsal = (asal['baris'] as List?) ?? const [];
    final barisSaring = <List<dynamic>>[];
    var noUrut = 1;
    for (final b in barisAsal) {
      if (b is! List || b.isEmpty) continue;
      final nilaiRaw = b.last;
      final nilai = nilaiRaw is num
          ? nilaiRaw.toDouble()
          : double.tryParse('$nilaiRaw'.replaceAll(',', '.')) ?? 0.0;
      if (nilai <= 0) continue;
      final salinan = List<dynamic>.from(b);
      if (salinan.isNotEmpty) salinan[0] = noUrut++;
      barisSaring.add(salinan);
    }
    return <String, dynamic>{
      ...asal,
      'baris': barisSaring,
      'catatan':
          'Menampilkan konsumen/member yang memiliki nilai transaksi belanja pada periode terpilih. Centang "Tampilkan juga anggota tanpa transaksi belanja (Rp 0)" bila ingin melihat seluruh anggota.',
    };
  }


  Future<void> _tampilkan() async {
    setStateIfMounted(() {
      _hapusHasil();
      _memuat = true;
    });
    final versi = _versiPermintaan;
    final payload = _buatPayload();
    final kunci = _kunciCache(payload);
    // BACA LOKAL DULU (pola MasterOffline.daftarCacheDulu, dihitung MANUAL di
    // sini): `laporan_jalankan` mengembalikan satu AMPLOP utuh
    // (kolom+baris+grup+grandTotal+catatan) yang hanya bermakna bersama-sama,
    // sedangkan daftarCacheDulu menyimpan SATU daftar saja -- emisi lokalnya
    // akan kehilangan definisi `kolom` sehingga tabel tidak bisa dirender.
    // Preseden manual yang sama dipakai riwayat_penjualan_screen.dart dan
    // riwayat_sinkronisasi_screen.dart. TANPA kilau baris: `baris` di sini
    // berupa LIST posisional (bukan map ber-id), jadi tidak ada identitas baris
    // yang stabil untuk dianimasikan -- cukup cache-nya saja.
    var adaCacheLokal = false;
    String? tersimpan;
    try {
      tersimpan = await CoreDb.instance.ambilCacheReferensi(kunci);
    } catch (_) {
      // Cache tidak tersedia: tetap coba membaca laporan server.
    }
    if (!mounted || versi != _versiPermintaan) return;
    if (tersimpan != null) {
      try {
        final hasilLokal = jsonDecode(tersimpan) as Map<String, dynamic>;
        adaCacheLokal = true;
        final stempel =
            DateTime.tryParse('${hasilLokal['_disimpanPada'] ?? ''}');
        setStateIfMounted(() {
          _hasil = _saringHasilMemberNol(hasilLokal);
          _dariCache = true;
          _cacheDisimpanPada = stempel;
        });
      } catch (_) {
        adaCacheLokal = false; // cache rusak -- lanjut jalur server biasa.
      }
    }
    try {
      Map<String, dynamic> hasil;
      try {
        hasil = await ApiClient.instance.aksi('laporan_jalankan', payload);
      } on ApiException catch (e) {
        if (widget.item['id'] == 'posisi_mutasi_per_tanggal' && !e.offline) {
          hasil = await _bangunFallbackPosisiMutasiPerTanggal();
        } else {
          rethrow;
        }
      }
      if (widget.item['id'] == 'posisi_mutasi_per_tanggal' &&
          hasil['status'] == 'soon') {
        hasil = await _bangunFallbackPosisiMutasiPerTanggal();
      }
      if (!mounted || versi != _versiPermintaan) return;
      if ((_modeLaporan.isNotEmpty && hasil['modeLaporan'] != _modeLaporan) ||
          (_controllerKop.text.trim().isNotEmpty &&
              hasil['kopKustomDidukung'] != true)) {
        setStateIfMounted(() => _pesanError =
            'Server belum mendukung bentuk/kop laporan yang dipilih. Hubungi admin untuk pembaruan server; hasil lama tidak digunakan sebagai laporan baru.');
        return;
      }
      setStateIfMounted(() {
        _hasil = _saringHasilMemberNol(hasil);
        // Angka server sudah terpasang -> penanda salinan tersimpan padam.
        _dariCache = false;
        _cacheDisimpanPada = null;
      });
      // Stempel waktu ikut disimpan DI DALAM amplop supaya pemuatan berikutnya
      // bisa memberi tahu KAPAN salinan ini dibuat. Kunci berawalan garis bawah
      // tidak pernah dibaca _TabelLaporan/ekspor (semua baca kunci spesifik).
      await CoreDb.instance.simpanCacheReferensi(
          kunci,
          jsonEncode({
            ...hasil,
            '_disimpanPada': DateTime.now().toIso8601String(),
          }));
    } on ApiException catch (e) {
      if (!mounted || versi != _versiPermintaan) return;
      // Offline dgn snapshot sudah tampil -> cukup diam (indikator offline
      // global sudah menceritakan kondisinya).
      if (!e.offline || !adaCacheLokal) {
        setStateIfMounted(() {
          _pesanError = e.offline && !adaCacheLokal
              ? terapkanGalatDenganPesan(
                  e,
                  'Laporan ini belum mempunyai salinan pada perangkat. '
                  'Sambungkan aplikasi ke server lalu tekan Tampilkan sekali '
                  'agar hasil terposting dapat disimpan untuk dibaca saat '
                  'offline. Transaksi yang masih menunggu sinkronisasi belum '
                  'dimasukkan ke laporan resmi.',
                )
              : terapkanGalat(e);
        });
      }
    } catch (e) {
      if (mounted && versi == _versiPermintaan) {
        setStateIfMounted(() => _pesanError = terapkanGalat(e));
      }
    } finally {
      if (mounted && versi == _versiPermintaan) {
        setStateIfMounted(() => _memuat = false);
      }
    }
  }

  Future<Uint8List> _bangunPdfLokalDariHasil(Map<String, dynamic> hasil) async {
    final kolom = ((hasil['kolom'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final baris = ((hasil['baris'] as List?) ?? [])
        .map((e) => List<dynamic>.from(e as List))
        .toList();
    final headers = kolom.map((k) => '${k['l'] ?? ''}').toList();
    final fmtAngka = NumberFormat.decimalPattern('id_ID');
    final dataTabel = baris.map((row) {
      return List.generate(kolom.length, (i) {
        final v = i < row.length ? row[i] : null;
        if (v == null) return '';
        if (kolom[i]['t'] == 'num' && v is num) {
          return fmtAngka.format(v);
        }
        return '$v';
      });
    }).toList();

    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        header: (_) => pw.Column(
          children: [
            if (_controllerKop.text.trim().isNotEmpty)
              pw.Text(_controllerKop.text.trim(),
                  style: const pw.TextStyle(fontSize: 10)),
            pw.Text('${hasil['judul'] ?? widget.item['judul'] ?? 'Laporan'}',
                style:
                    pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            if ('${hasil['periode'] ?? ''}'.isNotEmpty)
              pw.Text('${hasil['periode']}',
                  style: const pw.TextStyle(fontSize: 9)),
            pw.SizedBox(height: 10),
          ],
        ),
        build: (_) => [
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: dataTabel,
            headerStyle:
                pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 7),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blue100),
            cellAlignment: pw.Alignment.centerRight,
            cellAlignments: const {0: pw.Alignment.centerLeft},
          ),
        ],
      ),
    );
    return doc.save();
  }

  Future<void> _cetakPdf() async {
    setStateIfMounted(() => _memprosesPdf = true);
    try {
      Uint8List? bytes;
      try {
        final hasil =
            await ApiClient.instance.aksi('laporan_pdf', _buatPayload());
        if ((_modeLaporan.isNotEmpty && hasil['modeLaporan'] != _modeLaporan) ||
            (_controllerKop.text.trim().isNotEmpty &&
                hasil['kopKustomDidukung'] != true)) {
          if (mounted) {
            setStateIfMounted(() => _pesanError =
                'Server belum mendukung bentuk/kop PDF yang dipilih. Hubungi admin untuk pembaruan server.');
          }
          return;
        }
        final b64 = hasil['pdfBase64'] as String?;
        if (b64 != null && b64.isNotEmpty) {
          bytes = base64Decode(b64);
        }
      } catch (_) {
        if (_hasil != null) {
          bytes = await _bangunPdfLokalDariHasil(_hasil!);
        } else {
          rethrow;
        }
      }
      if (bytes == null && _hasil != null) {
        bytes = await _bangunPdfLokalDariHasil(_hasil!);
      }
      if (bytes == null || bytes.isEmpty) {
        throw Exception('Server tidak mengembalikan berkas PDF.');
      }
      if (!mounted) return;
      final judulFile =
          (widget.item['judul'] as String? ?? widget.item['id']).toString().trim();
      await tampilkanPratinjauPdf(
        context,
        judul: judulFile.isEmpty ? '${widget.item['id']}' : judulFile,
        isi: Uint8List.fromList(bytes),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal membuat PDF: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memprosesPdf = false);
    }
  }

  /// Ekspor Excel (.xlsx) SUNGGUHAN -- sebelumnya tombol ini menyimpan CSV
  /// (data koma) berekstensi .csv; sekarang benar-benar berkas OOXML yang
  /// bisa dibuka Excel/LibreOffice langsung. Dibangun MANUAL dari XML minimal
  /// (BUKAN lewat package `excel`, yang SETIAP versinya mewajibkan
  /// `archive ^3.x`, padahal proyek ini sudah terkunci ke `archive ^4.0.9`
  /// demi rantai `image`/pdf/printing -- lihat komentar dependency di
  /// pubspec.yaml, jangan downgrade). Format .xlsx sendiri cuma ZIP berisi
  /// beberapa file XML (OOXML) -- `archive` package yang SUDAH ada cukup utk
  /// nge-zip-nya, tak perlu dependency baru. Data dari `_hasil` yg sudah
  /// dimuat lewat "Tampilkan" (kolom/baris SAMA persis dgn `_TabelLaporan`).
  /// Membuka popup rekap. Memakai `kolom`/`baris` yang SAMA dengan tabel dan
  /// dengan ekspor Excel -- bukan memanggil ulang server -- supaya angka di
  /// popup tidak mungkin berbeda dari angka yang sedang dilihat pengguna.
  void _bukaAnalisis() {
    final hasil = _hasil;
    if (hasil == null) return;
    final kolom = ((hasil['kolom'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final baris = ((hasil['baris'] as List?) ?? [])
        .map((e) => List<dynamic>.from(e as List))
        .toList();
    if (kolom.isEmpty) return;
    tampilkanAnalisisData(
      context,
      judul: '${widget.item['judul'] ?? 'Laporan'}',
      subjudul: '${hasil['catatan'] ?? widget.item['ket'] ?? ''}',
      kolom: kolom,
      baris: baris,
    );
  }

  Future<void> _eksporExcel() async {
    final hasil = _hasil;
    if (hasil == null) return;
    final kolom = ((hasil['kolom'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final baris = ((hasil['baris'] as List?) ?? [])
        .map((e) => List<dynamic>.from(e as List))
        .toList();
    if (kolom.isEmpty) return;

    try {
      final bytes = buildLaporanDetailXlsx(kolom, baris,
          kopNama: '${hasil['kopNama'] ?? ''}',
          judul: '${hasil['judul'] ?? ''}',
          periode: '${hasil['periode'] ?? ''}');
      final namaFile =
          '${(widget.item['judul'] as String? ?? widget.item['id']).toString().replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '')}.xlsx';
      final path = await SimpanBerkasHelper.simpanBytes(
          dialogTitle: 'Simpan Laporan (Excel)',
          fileName: namaFile,
          bytes: bytes,
          allowedExtensions: ['xlsx']);
      if (path == null) return;
      // Sama seperti ekspor Excel Produk -- Desktop hanya mengembalikan path,
      // mobile sudah menulis via `bytes`; tulis ulang idempoten (isi sama).
      await File(path).writeAsBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Excel disimpan: $path')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mengekspor Excel: $e')));
      }
    }
  }

  Future<void> _pilihTanggal({required bool mulai}) async {
    final awal = (mulai ? _tglMulai : _tglSampai) ?? DateTime.now();
    final dipilih = await showDatePicker(
        context: context,
        initialDate: awal,
        firstDate: DateTime(2015),
        lastDate: DateTime(2100));
    if (dipilih != null) {
      setStateIfMounted(() {
        _hapusHasil();
        if (mulai) {
          _tglMulai = dipilih;
        } else {
          _tglSampai = dipilih;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBgOf(context),
      appBar: AppBar(
        title: Text(widget.item['judul'] as String? ?? 'Laporan',
            overflow: TextOverflow.ellipsis),
        backgroundColor: AppColors.sidebarBg,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if ((widget.item['ket'] as String? ?? '').isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(widget.item['ket'] as String,
                      style: TextStyle(
                          color: AppColors.textSecondaryOf(context)))),
            AppSectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: _kotakTanggal('Tanggal Mulai', _tglMulai,
                              () => _pilihTanggal(mulai: true))),
                      const SizedBox(width: 12),
                      Expanded(
                          child: _kotakTanggal('Tanggal Sampai', _tglSampai,
                              () => _pilihTanggal(mulai: false))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('kop-nama-laporan'),
                    controller: _controllerKop,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Nama usaha pada kop laporan',
                      helperText:
                          'Kosongkan untuk memakai kop lembaga bawaan. Nama kustom tidak memakai logo kampus.',
                      helperMaxLines: 2,
                      counterText: '',
                    ),
                  ),
                  if (_pilihanMode.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('mode-laporan-tambahan'),
                      value: _modeLaporan,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'Bentuk laporan'),
                      items: _pilihanMode.entries
                          .map((e) => DropdownMenuItem(
                              value: e.key, child: Text(e.value)))
                          .toList(),
                      onChanged: (value) => setStateIfMounted(() {
                        _hapusHasil();
                        _modeLaporan = value ?? '';
                      }),
                    ),
                  ],
                  if (_adaFilterProduk) ...[
                    const SizedBox(height: 12),
                    AppSearchField(
                      controller: _controllerProduk,
                      labelText: 'Cari Produk',
                      scanProduk: true,
                    ),
                  ],
                  if (_adaFilterKategoriProduk) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      key: ValueKey(
                          'filter-laporan-jenis-produk-$_jenisProdukId-${_daftarJenisProduk.length}'),
                      value: _daftarJenisProduk.any(
                                  (e) => (e['id'] as int) == _jenisProdukId) ||
                              _jenisProdukId == 0
                          ? _jenisProdukId
                          : 0,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Kategori Produk',
                        prefixIcon: Icon(Icons.category_outlined),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<int>(
                          value: 0,
                          child: Text('Semua Kategori'),
                        ),
                        ..._daftarJenisProduk.map(
                          (jp) => DropdownMenuItem<int>(
                            value: jp['id'] as int,
                            child: Text(
                              '${jp['nama'] ?? ''}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) => setStateIfMounted(() {
                        _hapusHasil();
                        _jenisProdukId = v ?? 0;
                      }),
                    ),
                  ],
                  if (_adaFilterToko && _daftarTokoFilter.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: _daftarTokoFilter.any(
                              (t) => ((t['id'] as num?)?.toInt() ?? 0) == _tokoFilterId)
                          ? _tokoFilterId
                          : 0,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Outlet / Toko',
                        prefixIcon: Icon(Icons.storefront_outlined),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<int>(
                          value: 0,
                          child: Text('Semua Outlet (Konsolidasi)'),
                        ),
                        ..._daftarTokoFilter.map((tk) {
                          final idTk = (tk['id'] as num?)?.toInt() ?? 0;
                          return DropdownMenuItem<int>(
                            value: idTk,
                            child: Text(
                              '${tk['nama'] ?? 'Outlet #$idTk'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (v) => setStateIfMounted(() {
                        _hapusHasil();
                        _tokoFilterId = v ?? 0;
                      }),
                    ),
                  ],
                  if (_adaFilterKasir) ...[
                    const SizedBox(height: 12),
                    AppSearchField(
                      controller: _controllerKasir,
                      labelText: 'Cari Kasir (mis. Niken / Hendar)',
                    ),
                  ],
                  if (_adaFilterPelanggan) ...[
                    const SizedBox(height: 12),
                    AppSearchField(
                      controller: _controllerPelanggan,
                      labelText: 'Cari Pelanggan',
                    ),
                  ],
                  if (_adaFilterSatker) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: _satkerId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Unit / Satuan Kerja',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: widget.satuanKerja
                          .map((s) => DropdownMenuItem<int>(
                                value: (s['id'] as num?)?.toInt() ?? 0,
                                child: Text(
                                  '${s['nama'] ?? ''}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: (v) => setStateIfMounted(() {
                        _hapusHasil();
                        _satkerId = v;
                      }),
                    ),
                  ],
                  if (_adaFilterDevisi) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: _daftarDevisi
                              .any((d) => (d['id'] as num?)?.toInt() == _devisiId)
                          ? _devisiId
                          : 0,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Divisi',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _daftarDevisi.map((d) {
                        final id = (d['id'] as num?)?.toInt() ?? 0;
                        final kd = '${d['kode'] ?? ''}'.trim();
                        final nm = '${d['nama'] ?? ''}'.trim();
                        return DropdownMenuItem<int>(
                          value: id,
                          child: Text(
                            kd.isEmpty ? nm : '$kd - $nm',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (v) => setStateIfMounted(() {
                        _hapusHasil();
                        _devisiId = v ?? 0;
                      }),
                    ),
                  ],
                  if (_adaFilterPerToko && _modeLaporan.isEmpty)
                    CheckboxListTile(
                        value: _perToko,
                        onChanged: (v) => setStateIfMounted(() {
                              _hapusHasil();
                              _perToko = v ?? false;
                            }),
                        title: const Text('Tampilkan per Toko'),
                        contentPadding: EdgeInsets.zero,
                        dense: true),
                  if (_adalahLaporanKategoriMember)
                    CheckboxListTile(
                        value: _tampilkanMemberNol,
                        onChanged: (v) => setStateIfMounted(() {
                              _hapusHasil();
                              _tampilkanMemberNol = v ?? false;
                            }),
                        title: const Text(
                            'Tampilkan juga anggota tanpa transaksi belanja (Rp 0)'),
                        contentPadding: EdgeInsets.zero,
                        dense: true),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _memuat ? null : _tampilkan,
                          icon: _memuat
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.play_arrow),
                          label: const Text('Tampilkan'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed:
                            _hasil == null || _memprosesPdf ? null : _cetakPdf,
                        icon: _memprosesPdf
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.picture_as_pdf_outlined),
                        label: const Text('PDF'),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _hasil == null ? null : _eksporExcel,
                        icon: const Icon(Icons.grid_on_outlined),
                        label: const Text('Excel'),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _hasil == null ? null : _bukaAnalisis,
                        icon: const Icon(Icons.insights_outlined),
                        label: const Text('Analisis Data'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (_pesanError != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: AppColors.latarLembut(AppColors.danger),
                    borderRadius: BorderRadius.circular(8)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_pesanError!,
                      style: const TextStyle(color: AppColors.danger)),
                  AppDetailGalatOpsional(detail: detailUntuk(_pesanError)),
                ]),
              ),
            // Penanda salinan tersimpan -- di kolom utama, tepat DI ATAS tabel
            // laporan, supaya angkanya tidak terbaca sebagai data terkini.
            PenandaDataTersimpan(
                tampil: _dariCache, diperbaruiPada: _cacheDisimpanPada),
            if (_hasil != null)
              _TabelLaporan(
                  hasil: _hasil!,
                  idLaporan: '${widget.item['id']}',
                  payloadFilter: _buatPayload()),
          ],
        ),
      ),
    );
  }

  Widget _kotakTanggal(String label, DateTime? nilai, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true),
        child:
            Text(nilai == null ? '-' : DateFormat('dd-MM-yyyy').format(nilai)),
      ),
    );
  }
}

/// Render generik tabel `kolom`/`baris` + logika grup/subtotal/grand-total
/// (padanan `laporan-renderer.js`/`LaporanKantinPdf.buildTable` -- lihat
/// JavaDoc kelas ini di server utk aturan lengkap): kolom `t=="tgl"` sudah
/// diformat server (`dd-MM-yyyy HH:mm`), `t=="num"` diformat id-ID di sini
/// (integer utk label berawalan Jml/Jumlah, 2 desimal lainnya, negatif
/// dikurung). Kolom `grup>=0` memicu baris header-grup + subtotal per
/// perubahan nilai; `grandTotal` menambah baris total keseluruhan di akhir.
class _TabelLaporan extends StatefulWidget {
  final Map<String, dynamic> hasil;

  /// Id laporan + filter aktif -- agar popup rincian memanggil laporan penyusun
  /// di server dengan FILTER YANG SAMA (lihat _bukaRincianBaris).
  final String idLaporan;
  final Map<String, dynamic> payloadFilter;
  const _TabelLaporan(
      {required this.hasil,
      required this.idLaporan,
      required this.payloadFilter});

  @override
  State<_TabelLaporan> createState() => _TabelLaporanState();
}

class _TabelLaporanState extends State<_TabelLaporan> {
  // Lebar tetap hanya dipakai di dialog penyusun yang memang bisa digulir
  // horizontal. Tabel laporan utama memakai flex agar seluruh ruang layar
  // sampai sisi kanan terisi dan uraian tidak berhimpitan di sisi kiri.
  static const _lebarKolomDialog = 150.0;
  static const _pageSize = 15;

  int _halaman = 1;

  Future<void> _bukaDialogBuktiKasMutasi(
      BuildContext context, int idMutasi) async {
    try {
      final res = await ApiClient.instance
          .aksi('sesi_kas_mutasi_bukti_unduh', {'id_mutasi': idMutasi});
      final b64 = '${res['fileBase64'] ?? ''}'.trim();
      if (b64.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Foto bukti struk belum tersedia di server.')));
        }
        return;
      }
      final bytes = base64Decode(b64);
      final namaFile = '${res['namaFile'] ?? 'Bukti Struk #$idMutasi'}';
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Bukti Foto Struk #$idMutasi ($namaFile)',
              style:
                  const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 580),
            child: InteractiveViewer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Tutup'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memuat foto bukti struk: $e')));
      }
    }
  }

  @override
  void didUpdateWidget(covariant _TabelLaporan oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.hasil, widget.hasil)) _halaman = 1;
  }

  /// Popup untuk angka SUBTOTAL / GRAND TOTAL: memperlihatkan baris-baris yang
  /// dijumlahkan menjadi angka itu, lengkap dgn totalnya sendiri. Padanan
  /// `tabelPenyusun()` pada versi JSP -- pertanyaannya sama ("angka ini dari
  /// mana"), jadi jawabannya harus sama pula di semua kanal.
  Future<void> _bukaPenyusun(
    BuildContext context,
    List<Map<String, dynamic>> kolom,
    List<List<dynamic>> penyusun,
    int kolomKe,
    String judul,
    String keterangan,
  ) async {
    double total = 0;
    for (final r in penyusun) {
      if (kolomKe < r.length) {
        total += (r[kolomKe] as num?)?.toDouble() ?? 0;
      }
    }
    final labelKolom = '${kolom[kolomKe]['l'] ?? ''}';
    final hitung = _isHitungKolom(labelKolom);

    Widget sel(String teks, {required bool angka, required bool tebal}) {
      return SizedBox(
        width: _lebarKolomDialog,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
          child: Text(
            teks,
            textAlign: angka ? TextAlign.right : TextAlign.left,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontFamily: angka ? 'monospace' : null,
              fontWeight: tebal ? FontWeight.w800 : FontWeight.w400,
            ),
          ),
        ),
      );
    }

    Widget barisSel(List<dynamic> r, {bool tebal = false}) {
      return Row(
        children: List.generate(kolom.length, (i) {
          final angka = '${kolom[i]['t'] ?? 'text'}' == 'num';
          final isi = i < r.length
              ? _fmtSel(
                  r[i], '${kolom[i]['t'] ?? 'text'}', '${kolom[i]['l'] ?? ''}')
              : '';
          // Kolom yang angkanya sedang ditelusuri ditebalkan supaya pengguna
          // tahu deret mana yang benar-benar dijumlahkan.
          return sel(isi, angka: angka, tebal: tebal || i == kolomKe);
        }),
      );
    }

    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Asal Angka: $judul'),
        content: SizedBox(
          width: 860,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(keterangan, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: List.generate(
                            kolom.length,
                            (i) => sel('${kolom[i]['l'] ?? ''}',
                                angka: '${kolom[i]['t'] ?? 'text'}' == 'num',
                                tebal: true),
                          ),
                        ),
                        const Divider(height: 8),
                        for (final r in penyusun) barisSel(r),
                        const Divider(height: 8),
                        Row(children: [
                          sel('TOTAL ($labelKolom)', angka: false, tebal: true),
                          Expanded(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                _fmtNum(total, hitung),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text('${penyusun.length} baris penyusun.',
                  style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(),
              child: const Text('Tutup')),
        ],
      ),
    );
  }

  /// Popup "data penghitungan" saat angka laporan diklik. Bila baris ini terdaftar
  /// punya laporan RINCIAN di server (mis. HPP Laba Rugi), rincian itu diambil dgn
  /// filter yang sama; selain itu ditampilkan asal-usul baris (seluruh kolomnya).
  Future<void> _bukaRincianBaris(
      BuildContext context,
      List<Map<String, dynamic>> kolom,
      List<dynamic> baris,
      int kolomKe) async {
    final labelBaris =
        (baris.isNotEmpty ? '${baris[0] ?? ''}' : '').trim().toLowerCase();
    String? idRincian;
    for (final e in (_petaRincianLaporan[widget.idLaporan] ?? const [])) {
      if (labelBaris.contains(e[0])) {
        idRincian = e[1];
        break;
      }
    }
    final judul = baris.isNotEmpty && '${baris[0] ?? ''}'.trim().isNotEmpty
        ? '${baris[0]}'.trim()
        : (kolom.length > kolomKe ? '${kolom[kolomKe]['l'] ?? ''}' : 'Rincian');

    if (idRincian == null) {
      if (!context.mounted) return;

      if (widget.idLaporan == 'posisi_mutasi_per_tanggal') {
        await _bukaRincianPosisiMutasiTanggal(context, kolom, baris, kolomKe, judul);
        return;
      }

      // Bila kolom yang diklik adalah Penyesuaian / Stok Opname atau laporan mutasi item/gudang,
      // jangan paksa memanggil transaksi penjualan kasir karena penyesuaian berasal dari
      // stok fisik opname, bukan nota kasir.
      final labelKolomDiklik =
          (kolom.length > kolomKe ? '${kolom[kolomKe]['l'] ?? ''}' : '')
              .toLowerCase();
      final apakahKolomPenyesuaian = labelKolomDiklik.contains('penyesuaian') ||
          labelKolomDiklik.contains('opname') ||
          labelKolomDiklik.contains('stok awal') ||
          labelKolomDiklik.contains('stok akhir') ||
          labelKolomDiklik.contains('pakai bahan') ||
          (widget.idLaporan.startsWith('gud_') &&
              !labelKolomDiklik.contains('keluar') &&
              !labelKolomDiklik.contains('jual'));
      // Dimensi baris dikenali dari LABEL kolomnya, lalu dikirim ke aksi
      // laporan_rincian_transaksi supaya popup menampilkan NOTA-nya, bukan
      // sekadar mengulang isi baris ringkasan (permintaan 21-08-2026).
      // Rincian transaksi butuh RENTANG TANGGAL. Laporan yang tidak punya
      // filter tanggal (mis. stok, data master) tidak mengirimnya, dan
      // memaksakan permintaan hanya menghasilkan pesan error membingungkan.
      final adaRentang =
          '${widget.payloadFilter['tglMulai'] ?? ''}'.isNotEmpty &&
              '${widget.payloadFilter['tglSampai'] ?? ''}'.isNotEmpty;
      final dimensi = (adaRentang && !apakahKolomPenyesuaian)
          ? _dimensiBaris(kolom, baris, widget.idLaporan, kolomKe)
          : const <String, dynamic>{};
      // Deteksi nomor jurnal atau bukti transaksi (HANYA kolom teks nomor jurnal/bukti,
      // jangan pernah mencocokkan kolom angka hitungan seperti "Total Transaksi Penerimaan").
      String noJurnalDitemukan = '';
      for (var ci = 0; ci < kolom.length; ci++) {
        final tipeCol = '${kolom[ci]['t'] ?? 'text'}'.toLowerCase();
        if (tipeCol != 'text') continue;
        final labelCol = '${kolom[ci]['l'] ?? ''}'.toLowerCase().trim();
        final adalahKolomJurnal = labelCol.contains('jurnal') ||
            labelCol.contains('no. bukti') ||
            labelCol.contains('nomor bukti') ||
            labelCol.contains('kode bukti') ||
            labelCol == 'bukti';
        if (adalahKolomJurnal) {
          if (ci < baris.length &&
              baris[ci] != null &&
              '${baris[ci]}'.trim().isNotEmpty &&
              '${baris[ci]}' != '-') {
            noJurnalDitemukan = '${baris[ci]}'.trim();
            break;
          }
        }
      }

      // Deteksi kode akun akuntansi
      final apakahLaporanAkuntansi = widget.idLaporan.startsWith('akn_') ||
          widget.idLaporan.startsWith('lk_');
      String kodeAkunDitemukan = '';
      if (apakahLaporanAkuntansi && judul.isNotEmpty) {
        final match = RegExp(r'\b[1-9]\d{3,7}\b').firstMatch(judul);
        if (match != null) {
          kodeAkunDitemukan = match.group(0)!;
        } else if (judul.contains('-')) {
          kodeAkunDitemukan = judul.split('-').first.trim();
        } else if (judul.toUpperCase().contains('KAS') ||
            judul.toUpperCase().contains('BANK')) {
          kodeAkunDitemukan = '1101'; // Kode pos Kas & Bank
        } else {
          kodeAkunDitemukan = judul.trim();
        }
      }

      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Asal Angka: $judul'),
          content: SizedBox(
            width: dimensi.isEmpty ? 500 : 980,
            height: dimensi.isEmpty ? null : 500,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < kolom.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      SizedBox(
                          width: 170,
                          child: Text('${kolom[i]['l'] ?? ''}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 12))),
                      Expanded(
                          child: Text(
                              i < baris.length
                                  ? _fmtSel(
                                      baris[i],
                                      '${kolom[i]['t'] ?? 'text'}',
                                      '${kolom[i]['l'] ?? ''}')
                                  : '',
                              style: const TextStyle(fontSize: 12))),
                    ]),
                  ),
                if (dimensi.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                        apakahKolomPenyesuaian
                            ? (labelKolomDiklik.contains('penyesuaian') ||
                                    labelKolomDiklik.contains('opname')
                                ? 'Angka Penyesuaian berasal dari selisih fisik saat Stok Opname (koreksi stok plus/minus), bukan dari nota transaksi penjualan.'
                                : (labelKolomDiklik.contains('stok awal')
                                    ? 'Stok Awal adalah akumulasi mutasi sebelum tanggal mulai periode yang dipilih.'
                                    : (labelKolomDiklik.contains('pakai bahan')
                                        ? 'Angka ini berasal dari pemakaian bahan baku di dapur/produksi toko.'
                                        : 'Angka ini merupakan ringkasan mutasi logistik barang di gudang.')))
                            : (apakahLaporanAkuntansi
                                ? (kodeAkunDitemukan.isNotEmpty
                                    ? 'Tekan tombol "Telusuri Mutasi Buku Besar" di bawah untuk melihat mutasi dan voucher jurnal akun ini.'
                                    : (noJurnalDitemukan.isNotEmpty
                                        ? 'Tekan tombol "Buka Voucher Jurnal" di bawah untuk melihat rincian transaksi debet-kredit.'
                                        : 'Data ini merupakan ringkasan saldo akun akuntansi.'))
                                : 'Angka ini tidak berasal dari transaksi penjualan kasir '
                                    '(mis. stok opname, mutasi logistik, atau data master), sehingga tidak ada '
                                    'nota penjualan yang bisa ditampilkan.'),
                        style: const TextStyle(
                            fontSize: 11, fontStyle: FontStyle.italic)),
                  ),
                if (dimensi.isNotEmpty) ...[
                  const Divider(height: 22),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Transaksi penyusun angka ini',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                  const SizedBox(height: 6),
                  _RincianTransaksi(
                      payloadFilter: widget.payloadFilter, dimensi: dimensi),
                ],
                if ('${widget.hasil['catatan'] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text('${widget.hasil['catatan']}',
                        style: const TextStyle(
                            fontSize: 11, fontStyle: FontStyle.italic)),
                  ),
              ]),
            ),
          ),
          actions: [
            if (kodeAkunDitemukan.isNotEmpty &&
                widget.idLaporan != 'akn_buku_besar')
              FilledButton.icon(
                icon: const Icon(Icons.menu_book, size: 16),
                label: const Text('Telusuri Mutasi Buku Besar'),
                onPressed: () {
                  Navigator.pop(c);
                  _bukaBukuBesarAkun(context, kodeAkunDitemukan, judul);
                },
              ),
            if (noJurnalDitemukan.isNotEmpty)
              FilledButton.icon(
                icon: const Icon(Icons.receipt_long, size: 16),
                label: const Text('Buka Voucher Jurnal'),
                onPressed: () {
                  Navigator.pop(c);
                  _bukaVoucherJurnal(context, noJurnalDitemukan);
                },
              ),
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('Tutup'))
          ],
        ),
      );
      return;
    }

    final payload = Map<String, dynamic>.from(widget.payloadFilter);
    payload['r'] = idRincian;
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Rincian: $judul'),
        content: SizedBox(
          width: 720,
          height: 420,
          child: FutureBuilder<Map<String, dynamic>>(
            future: ApiClient.instance.aksi('laporan_jalankan', payload),
            builder: (ctx, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                    child: Text('Gagal memuat rincian: ${snap.error}'));
              }
              final d = snap.data ?? const <String, dynamic>{};
              final kol = ((d['kolom'] as List?) ?? [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
              final rows = ((d['baris'] as List?) ?? [])
                  .map((e) => List<dynamic>.from(e as List))
                  .toList();
              if (rows.isEmpty) {
                return const Center(child: Text('Tidak ada data penyusun.'));
              }
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ('${d['catatan'] ?? ''}'.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('${d['catatan']}',
                            style: const TextStyle(
                                fontSize: 11, fontStyle: FontStyle.italic)),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SingleChildScrollView(
                          child: AppPagedDataTable(
                            columnSpacing: 18,
                            columns: [
                              for (final k in kol)
                                DataColumn(
                                    label: Text('${k['l'] ?? ''}',
                                        style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700)))
                            ],
                            rows: [
                              for (final r in rows)
                                DataRow(cells: [
                                  for (var i = 0; i < kol.length; i++)
                                    DataCell(Text(
                                        i < r.length
                                            ? _fmtSel(
                                                r[i],
                                                '${kol[i]['t'] ?? 'text'}',
                                                '${kol[i]['l'] ?? ''}')
                                            : '',
                                        style: const TextStyle(fontSize: 11.5)))
                                ])
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('${rows.length} baris penyusun.',
                          style: const TextStyle(fontSize: 11)),
                    ),
                  ]);
            },
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Tutup'))
        ],
      ),
    );
  }

  /// Konversi label tanggal seperti `24-Nov-2026` atau `2026-11-24` menjadi `yyyy-MM-dd`.
  String _konversiKeIsoTanggal(String raw) {
    final s = raw.trim();
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return s;
    final m = RegExp(r'^(\d{1,2})-([A-Za-z]{3})-(\d{4})$').firstMatch(s);
    if (m != null) {
      final dd = m.group(1)!.padLeft(2, '0');
      final monStr = m.group(2)!.toLowerCase();
      final yyyy = m.group(3)!;
      const bulanMap = {
        'jan': '01',
        'feb': '02',
        'mar': '03',
        'apr': '04',
        'may': '05',
        'mei': '05',
        'jun': '06',
        'jul': '07',
        'aug': '08',
        'agu': '08',
        'sep': '09',
        'oct': '10',
        'okt': '10',
        'nov': '11',
        'nop': '11',
        'dec': '12',
        'des': '12',
      };
      final mm = bulanMap[monStr] ?? '01';
      return '$yyyy-$mm-$dd';
    }
    return '';
  }

  /// Menampilkan rincian produk yang menyusun angka pada Laporan Posisi Mutasi per Tanggal
  /// (baik saat mengklik Masuk, Keluar, Retur, maupun Koreksi SO / Nilai Ajusmen).
  Future<void> _bukaRincianPosisiMutasiTanggal(
    BuildContext context,
    List<Map<String, dynamic>> kolom,
    List<dynamic> baris,
    int kolomKe,
    String judul,
  ) async {
    final tglIso = _konversiKeIsoTanggal(judul);
    final apakahTotal = tglIso.isEmpty;
    final dariStr = apakahTotal
        ? '${widget.payloadFilter['tglMulai'] ?? ''}'
        : tglIso;
    final sampaiStr = apakahTotal
        ? '${widget.payloadFilter['tglSampai'] ?? ''}'
        : tglIso;
    final labelKolom =
        (kolom.length > kolomKe ? '${kolom[kolomKe]['l'] ?? ''}' : '')
            .toLowerCase();
    String filterAwal = 'semua';
    if (labelKolom.contains('ajusmen') ||
        labelKolom.contains('koreksi') ||
        labelKolom.contains('opname')) {
      filterAwal = 'penyesuaian';
    } else if (labelKolom.contains('masuk')) {
      filterAwal = 'masuk';
    } else if (labelKolom.contains('keluar')) {
      filterAwal = 'keluar';
    } else if (labelKolom.contains('retur')) {
      filterAwal = 'retur';
    }

    final fmtAngka = NumberFormat('#,##0.##', 'id_ID');
    final fmtRp =
        NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        String modeFilter = filterAwal;
        return StatefulBuilder(
          builder: (c, setModalState) {
            return AlertDialog(
              title: Text('Asal Angka: $judul'),
              content: SizedBox(
                width: 960,
                height: 560,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          for (var i = 0; i < kolom.length; i++)
                            if (i < baris.length)
                              Text(
                                '${kolom[i]['l'] ?? ''}: ${_fmtSel(baris[i], '${kolom[i]['t'] ?? 'text'}', '${kolom[i]['l'] ?? ''}')}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: i == kolomKe
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color:
                                      i == kolomKe ? AppColors.primary : null,
                                ),
                              ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Rincian Produk Penyusun:',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        ChoiceChip(
                          label: const Text('Semua Pergerakan'),
                          selected: modeFilter == 'semua',
                          onSelected: (_) =>
                              setModalState(() => modeFilter = 'semua'),
                        ),
                        ChoiceChip(
                          label: const Text('Koreksi SO (Ajusmen)'),
                          selected: modeFilter == 'penyesuaian',
                          onSelected: (_) =>
                              setModalState(() => modeFilter = 'penyesuaian'),
                        ),
                        ChoiceChip(
                          label: const Text('Barang Masuk'),
                          selected: modeFilter == 'masuk',
                          onSelected: (_) =>
                              setModalState(() => modeFilter = 'masuk'),
                        ),
                        ChoiceChip(
                          label: const Text('Barang Keluar'),
                          selected: modeFilter == 'keluar',
                          onSelected: (_) =>
                              setModalState(() => modeFilter = 'keluar'),
                        ),
                        ChoiceChip(
                          label: const Text('Retur'),
                          selected: modeFilter == 'retur',
                          onSelected: (_) =>
                              setModalState(() => modeFilter = 'retur'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: FutureBuilder<Map<String, dynamic>>(
                        future: ApiClient.instance
                            .aksi('produk_mutasi_per_tanggal', {
                          'dari': dariStr,
                          'sampai': sampaiStr,
                          'page': 1,
                          'page_size': 500,
                          'keyword':
                              '${widget.payloadFilter['qProduk'] ?? ''}',
                          'per_tanggal': true,
                        }),
                        builder: (context, snap) {
                          if (snap.connectionState == ConnectionState.waiting) {
                            return const Center(
                                child: CircularProgressIndicator());
                          }
                          final semua = (((snap.data?['data']) as List?) ?? [])
                              .map((e) => Map<String, dynamic>.from(e as Map))
                              .toList();
                          bool cocok(Map<String, dynamic> r, String f) {
                            final m = ((r['masuk'] as num?) ?? 0).toDouble();
                            final k = ((r['keluar'] as num?) ?? 0).toDouble();
                            final rt = ((r['retur'] as num?) ?? 0).toDouble();
                            final p =
                                ((r['penyesuaian'] as num?) ?? 0).toDouble();
                            final np = ((r['nilaiPenyesuaian'] as num?) ?? 0)
                                .toDouble();
                            switch (f) {
                              case 'masuk':
                                return m.abs() > 0.0001;
                              case 'keluar':
                                return k.abs() > 0.0001;
                              case 'retur':
                                return rt.abs() > 0.0001;
                              case 'penyesuaian':
                                return p.abs() > 0.0001 || np.abs() > 0.01;
                              default:
                                return m.abs() > 0.0001 ||
                                    k.abs() > 0.0001 ||
                                    rt.abs() > 0.0001 ||
                                    p.abs() > 0.0001 ||
                                    np.abs() > 0.01;
                            }
                          }

                          final tampil =
                              semua.where((r) => cocok(r, modeFilter)).toList();
                          if (tampil.isEmpty) {
                            return Center(
                              child: Text(
                                'Tidak ada produk pada filter "$modeFilter" untuk tanggal $judul.\nSilakan pilih "Semua Pergerakan" di atas.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12),
                              ),
                            );
                          }
                          final dtDari =
                              DateTime.tryParse(dariStr) ?? DateTime.now();
                          final dtSampai =
                              DateTime.tryParse(sampaiStr) ?? dtDari;
                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SingleChildScrollView(
                              child: DataTable(
                                columnSpacing: 16,
                                headingRowHeight: 36,
                                dataRowMinHeight: 34,
                                dataRowMaxHeight: 42,
                                columns: const [
                                  DataColumn(
                                      label: Text('Tanggal',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      label: Text('Kode',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      label: Text('Nama Barang',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      numeric: true,
                                      label: Text('Masuk',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      numeric: true,
                                      label: Text('Keluar',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      numeric: true,
                                      label: Text('Retur',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      numeric: true,
                                      label: Text('Koreksi SO',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      numeric: true,
                                      label: Text('Nilai Ajusmen',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                  DataColumn(
                                      label: Text('Aksi Detail',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12))),
                                ],
                                rows: [
                                  for (final r in tampil)
                                    DataRow(
                                      cells: [
                                        DataCell(Text(
                                            '${r['tanggal'] ?? tglIso}',
                                            style:
                                                const TextStyle(fontSize: 12))),
                                        DataCell(Text('${r['kode'] ?? '-'}',
                                            style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600))),
                                        DataCell(Text('${r['nama'] ?? '-'}',
                                            style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700))),
                                        DataCell(Text(
                                            fmtAngka.format(
                                                (r['masuk'] as num?) ?? 0),
                                            style:
                                                const TextStyle(fontSize: 12))),
                                        DataCell(Text(
                                            fmtAngka.format(
                                                (r['keluar'] as num?) ?? 0),
                                            style:
                                                const TextStyle(fontSize: 12))),
                                        DataCell(Text(
                                            fmtAngka.format(
                                                (r['retur'] as num?) ?? 0),
                                            style:
                                                const TextStyle(fontSize: 12))),
                                        DataCell(Text(
                                            fmtAngka.format(
                                                (r['penyesuaian'] as num?) ??
                                                    0),
                                            style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: (((r['penyesuaian']
                                                                    as num?) ??
                                                                0) !=
                                                            0)
                                                    ? AppColors.primary
                                                    : null))),
                                        DataCell(Text(
                                            fmtRp.format((r['nilaiPenyesuaian']
                                                    as num?) ??
                                                0),
                                            style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: (((r['nilaiPenyesuaian']
                                                                    as num?) ??
                                                                0) !=
                                                            0)
                                                    ? AppColors.primary
                                                    : null))),
                                        DataCell(
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              TextButton.icon(
                                                onPressed: () {
                                                  final id =
                                                      (r['id'] as num?)?.toInt();
                                                  if (id == null || id <= 0) {
                                                    return;
                                                  }
                                                  showDialog<void>(
                                                    context: context,
                                                    builder: (_) =>
                                                        DialogDetailPergerakanStok(
                                                      idProduk: id,
                                                      namaProduk:
                                                          '${r['nama'] ?? '-'}',
                                                      kodeProduk:
                                                          '${r['kode'] ?? ''}',
                                                      kategori:
                                                          '${r['kategori'] ?? '-'}',
                                                      tglMulai: dtDari,
                                                      tglSampai: dtSampai,
                                                    ),
                                                  );
                                                },
                                                icon: const Icon(
                                                    Icons.receipt_long_outlined,
                                                    size: 15),
                                                label: const Text('Kartu Stok',
                                                    style: TextStyle(
                                                        fontSize: 11.5)),
                                              ),
                                              TextButton.icon(
                                                onPressed: () {
                                                  final id =
                                                      (r['id'] as num?)?.toInt();
                                                  if (id == null || id <= 0) {
                                                    return;
                                                  }
                                                  showDialog<void>(
                                                    context: context,
                                                    builder: (_) =>
                                                        DialogAnalisisCerdasStok(
                                                      idProduk: id,
                                                      namaProduk:
                                                          '${r['nama'] ?? '-'}',
                                                      kodeProduk:
                                                          '${r['kode'] ?? ''}',
                                                      tglMulai: dtDari,
                                                      tglSampai: dtSampai,
                                                    ),
                                                  );
                                                },
                                                icon: const Icon(
                                                    Icons.auto_awesome_outlined,
                                                    size: 15),
                                                label: const Text('Kronologi',
                                                    style: TextStyle(
                                                        fontSize: 11.5)),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Tutup'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _bukaVoucherJurnal(BuildContext context, String noJurnal) async {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.receipt_long, color: Colors.blue),
            const SizedBox(width: 8),
            Expanded(
                child: Text('Voucher Jurnal Transaksi: $noJurnal',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold))),
          ],
        ),
        content: SizedBox(
          width: 780,
          height: 480,
          child: FutureBuilder<Map<String, dynamic>>(
            future: ApiClient.instance
                .aksi('jurnal_umum_detail', {'kode': noJurnal}),
            builder: (c, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError ||
                  snap.data == null ||
                  snap.data!['status'] == '99') {
                final msg = snap.data?['message'] ??
                    snap.error?.toString() ??
                    'Transaksi tidak ditemukan.';
                return Center(
                    child: Text('Gagal memuat rincian voucher: $msg'));
              }
              final d = snap.data!;
              final kepala =
                  (d['kepala'] as Map?)?.cast<String, dynamic>() ?? {};
              final baris =
                  ((d['baris'] as List?) ?? []).cast<Map<String, dynamic>>();
              final fmtRp = NumberFormat.decimalPattern('id');

              double totDebet = 0;
              double totKredit = 0;
              for (final b in baris) {
                totDebet += (b['debet'] as num?)?.toDouble() ?? 0;
                totKredit += (b['kredit'] as num?)?.toDouble() ?? 0;
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx)
                          .colorScheme
                          .surfaceVariant
                          .withOpacity(0.4),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text('Nomor Bukti: ${kepala['kode'] ?? noJurnal}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13)),
                            const Spacer(),
                            Text('Tanggal: ${kepala['tanggal'] ?? '-'}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text('Keterangan: ${kepala['keterangan'] ?? '-'}',
                            style: const TextStyle(fontSize: 12.5)),
                        if ('${kepala['workspaceLabel'] ?? ''}'.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                                'Mata Anggaran: ${kepala['workspaceLabel']}',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.blueGrey)),
                          ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      const Text(
                          'Rincian Pos Transaksi (Debet - Kredit Seimbang):',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      const Spacer(),
                      FilledButton.icon(
                        icon: const Icon(Icons.print, size: 16),
                        label: const Text('Cetak Voucher PDF'),
                        onPressed: () => _cetakVoucherPdf(
                            kepala, baris, totDebet, totKredit),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: SingleChildScrollView(
                      child: AppPagedDataTable(
                        columnSpacing: 16,
                        headingRowHeight: 38,
                        columns: const [
                          DataColumn(
                              label: Text('Kode Akun',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(
                              label: Text('Nama Akun',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(
                              label: Text('Debet (Rp)',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold)),
                              numeric: true),
                          DataColumn(
                              label: Text('Kredit (Rp)',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold)),
                              numeric: true),
                          DataColumn(
                              label: Text('Keterangan',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold))),
                        ],
                        rows: [
                          for (final b in baris)
                            DataRow(cells: [
                              DataCell(Text('${b['kodeAkun'] ?? '-'}',
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 12))),
                              DataCell(Text('${b['namaAkun'] ?? '-'}',
                                  style: const TextStyle(fontSize: 12))),
                              DataCell(Text(
                                (b['debet'] as num?)?.toDouble() != null &&
                                        (b['debet'] as num) > 0
                                    ? fmtRp
                                        .format((b['debet'] as num).toDouble())
                                    : '-',
                                style: const TextStyle(
                                    fontFamily: 'monospace', fontSize: 12),
                              )),
                              DataCell(Text(
                                (b['kredit'] as num?)?.toDouble() != null &&
                                        (b['kredit'] as num) > 0
                                    ? fmtRp
                                        .format((b['kredit'] as num).toDouble())
                                    : '-',
                                style: const TextStyle(
                                    fontFamily: 'monospace', fontSize: 12),
                              )),
                              DataCell(Text('${b['keterangan'] ?? ''}',
                                  style: const TextStyle(fontSize: 12))),
                            ]),
                          DataRow(
                            color: MaterialStateProperty.all(Theme.of(ctx)
                                .colorScheme
                                .surfaceVariant
                                .withOpacity(0.5)),
                            cells: [
                              const DataCell(Text('TOTAL',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold))),
                              const DataCell(Text('')),
                              DataCell(Text(fmtRp.format(totDebet),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'monospace'))),
                              DataCell(Text(fmtRp.format(totKredit),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'monospace'))),
                              DataCell(Text(
                                (totDebet - totKredit).abs() < 0.01
                                    ? 'SEIMBANG'
                                    : 'SELISIH: ${fmtRp.format((totDebet - totKredit).abs())}',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: (totDebet - totKredit).abs() < 0.01
                                        ? Colors.green
                                        : Colors.red),
                              )),
                            ],
                          ),
                        ],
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
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Future<void> _cetakVoucherPdf(
      Map<String, dynamic> kepala,
      List<Map<String, dynamic>> baris,
      double totDebet,
      double totKredit) async {
    try {
      final namaToko = Sesi.instance.namaTokoFilter.isNotEmpty &&
              Sesi.instance.namaTokoFilter != 'Semua Toko'
          ? Sesi.instance.namaTokoFilter
          : (Sesi.instance.tokoNama.isNotEmpty
              ? Sesi.instance.tokoNama
              : 'Toko Al-Bahjah');
      final kode = '${kepala['kode'] ?? '-'}';
      final tanggal = '${kepala['tanggal'] ?? '-'}';
      final keterangan = '${kepala['keterangan'] ?? '-'}';
      final fmtRp = NumberFormat.decimalPattern('id');

      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (pw.Context context) {
            final tableRows = <pw.TableRow>[
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey200),
                children: [
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('No',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('Kode Akun',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('Nama Perkiraan / Akun',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('Keterangan Baris',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('Debet (Rp)',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('Kredit (Rp)',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                ],
              ),
            ];

            int no = 1;
            for (final b in baris) {
              final dLine = (b['debet'] as num?)?.toDouble() ?? 0.0;
              final kLine = (b['kredit'] as num?)?.toDouble() ?? 0.0;
              tableRows.add(
                pw.TableRow(
                  children: [
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text('$no',
                            style: const pw.TextStyle(fontSize: 8.5))),
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text('${b['kodeAkun'] ?? ''}',
                            style: const pw.TextStyle(fontSize: 8.5))),
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text('${b['namaAkun'] ?? ''}',
                            style: const pw.TextStyle(fontSize: 8.5))),
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text('${b['keterangan'] ?? ''}',
                            style: const pw.TextStyle(fontSize: 8.5))),
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(dLine > 0 ? fmtRp.format(dLine) : '-',
                            textAlign: pw.TextAlign.right,
                            style: const pw.TextStyle(fontSize: 8.5))),
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(kLine > 0 ? fmtRp.format(kLine) : '-',
                            textAlign: pw.TextAlign.right,
                            style: const pw.TextStyle(fontSize: 8.5))),
                  ],
                ),
              );
              no++;
            }

            tableRows.add(
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey100),
                children: [
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6), child: pw.Text('')),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6), child: pw.Text('')),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text('TOTAL',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6), child: pw.Text('')),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text(fmtRp.format(totDebet),
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text(fmtRp.format(totKredit),
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 9))),
                ],
              ),
            );

            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(namaToko,
                            style: pw.TextStyle(
                                fontSize: 16, fontWeight: pw.FontWeight.bold)),
                        pw.SizedBox(height: 2),
                        pw.Text('BUKTI VOUCHER TRANSAKSI KAS & BANK',
                            style: pw.TextStyle(
                                fontSize: 12,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.blueGrey800)),
                      ],
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text('No. Voucher: $kode',
                            style: pw.TextStyle(
                                fontSize: 11, fontWeight: pw.FontWeight.bold)),
                        pw.Text('Tanggal: $tanggal',
                            style: const pw.TextStyle(fontSize: 10)),
                        pw.Text(
                            'Status: ${kepala['terposting'] == true ? 'TERPOSTING' : 'DRAF'}',
                            style: pw.TextStyle(
                                fontSize: 9,
                                fontWeight: pw.FontWeight.bold,
                                color: kepala['terposting'] == true
                                    ? PdfColors.green800
                                    : PdfColors.orange800)),
                      ],
                    ),
                  ],
                ),
                pw.Divider(height: 16, thickness: 1),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.SizedBox(
                          width: 100,
                          child: pw.Text('Keterangan / Uraian:',
                              style: pw.TextStyle(
                                  fontSize: 9,
                                  fontWeight: pw.FontWeight.bold))),
                      pw.Expanded(
                          child: pw.Text(keterangan,
                              style: const pw.TextStyle(fontSize: 9))),
                    ],
                  ),
                ),
                pw.SizedBox(height: 10),
                pw.Table(
                  border:
                      pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
                  columnWidths: const {
                    0: pw.FlexColumnWidth(0.6),
                    1: pw.FlexColumnWidth(2),
                    2: pw.FlexColumnWidth(3.5),
                    3: pw.FlexColumnWidth(3.5),
                    4: pw.FlexColumnWidth(2),
                    5: pw.FlexColumnWidth(2),
                  },
                  children: tableRows,
                ),
                pw.SizedBox(height: 36),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    _kolomTandaTanganPdf('Dibuat Oleh:', '( Kasir / Staf )'),
                    _kolomTandaTanganPdf(
                        'Diperiksa Oleh:', '( Akuntansi / Admin )'),
                    _kolomTandaTanganPdf(
                        'Disetujui Oleh:', '( Pimpinan / Manager )'),
                    _kolomTandaTanganPdf('Diterima Oleh:', '( Penerima Dana )'),
                  ],
                ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (_) async => pdf.save(),
        name: 'Voucher_$kode.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mencetak voucher: $e')));
      }
    }
  }

  static pw.Widget _kolomTandaTanganPdf(String judul, String peran) {
    return pw.Column(
      children: [
        pw.Text(judul, style: const pw.TextStyle(fontSize: 9)),
        pw.SizedBox(height: 40),
        pw.Container(width: 90, height: 0.5, color: PdfColors.black),
        pw.SizedBox(height: 2),
        pw.Text(peran, style: const pw.TextStyle(fontSize: 8)),
      ],
    );
  }

  Future<void> _bukaBukuBesarAkun(
      BuildContext context, String kodeAkun, String labelAkun) async {
    final payload = Map<String, dynamic>.from(widget.payloadFilter);
    payload['r'] = 'akn_buku_besar';
    payload['qProduk'] = kodeAkun;

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.menu_book, color: Colors.indigo),
            const SizedBox(width: 8),
            Expanded(
                child: Text('Mutasi Buku Besar: $labelAkun',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold))),
          ],
        ),
        content: SizedBox(
          width: 880,
          height: 480,
          child: FutureBuilder<Map<String, dynamic>>(
            future: ApiClient.instance.aksi('laporan_jalankan', payload),
            builder: (c, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError || snap.data == null) {
                return Center(
                    child:
                        Text('Gagal memuat mutasi buku besar: ${snap.error}'));
              }
              final d = snap.data!;
              final rows = ((d['baris'] as List?) ?? []).cast<List<dynamic>>();
              if (rows.isEmpty) {
                return const Center(
                    child: Text(
                        'Tidak ada mutasi buku besar untuk akun ini pada periode yang dipilih.'));
              }
              final fmtRp = NumberFormat.decimalPattern('id');

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                      'Pilih "Voucher" pada salah satu baris untuk membuka Bukti Transaksi:',
                      style:
                          TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SingleChildScrollView(
                        child: AppPagedDataTable(
                          columnSpacing: 16,
                          headingRowHeight: 38,
                          columns: const [
                            DataColumn(
                                label: Text('Tanggal',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold))),
                            DataColumn(
                                label: Text('No. Jurnal',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold))),
                            DataColumn(
                                label: Text('Keterangan',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold))),
                            DataColumn(
                                label: Text('Debet (Rp)',
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold)),
                                numeric: true),
                            DataColumn(
                                label: Text('Kredit (Rp)',
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold)),
                                numeric: true),
                            DataColumn(
                                label: Text('Aksi',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold))),
                          ],
                          rows: [
                            for (final r in rows)
                              DataRow(cells: [
                                DataCell(Text(
                                    r.length > 1 ? '${r[1] ?? ''}' : '',
                                    style: const TextStyle(fontSize: 12))),
                                DataCell(Text(
                                    r.length > 2 ? '${r[2] ?? ''}' : '',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontFamily: 'monospace',
                                        fontSize: 12))),
                                DataCell(Text(
                                    r.length > 3 ? '${r[3] ?? ''}' : '',
                                    style: const TextStyle(fontSize: 12))),
                                DataCell(Text(
                                  r.length > 4 &&
                                          r[4] is num &&
                                          (r[4] as num) > 0
                                      ? fmtRp.format((r[4] as num).toDouble())
                                      : '-',
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 12),
                                )),
                                DataCell(Text(
                                  r.length > 5 &&
                                          r[5] is num &&
                                          (r[5] as num) > 0
                                      ? fmtRp.format((r[5] as num).toDouble())
                                      : '-',
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 12),
                                )),
                                DataCell(
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                        visualDensity: VisualDensity.compact),
                                    onPressed: r.length > 2 &&
                                            '${r[2] ?? ''}'.trim().isNotEmpty &&
                                            '${r[2]}' != '-'
                                        ? () => _bukaVoucherJurnal(
                                            context, '${r[2]}'.trim())
                                        : null,
                                    icon: const Icon(Icons.receipt_long,
                                        size: 14),
                                    label: const Text('Voucher',
                                        style: TextStyle(fontSize: 11)),
                                  ),
                                ),
                              ]),
                          ],
                        ),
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
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  int _totalHalaman(int total) {
    if (total <= 0) return 1;
    return ((total - 1) ~/ _pageSize) + 1;
  }

  bool _isHitungKolom(String label) {
    final l = label.trim().toLowerCase();
    return l.startsWith('jml') ||
        l.startsWith('jumlah') ||
        l.startsWith('kuantitas') ||
        l == 'saldo awal' ||
        l == 'masuk' ||
        l == 'keluar' ||
        l == 'retur' ||
        l.startsWith('koreksi so') ||
        l == 'ajusmen so' ||
        l == 'saldo akhir' ||
        l == 'nilai awal' ||
        l == 'nilai masuk' ||
        l == 'nilai keluar' ||
        l == 'nilai retur' ||
        l == 'nilai ajusmen' ||
        l == 'nilai akhir';
  }

  /// Proporsi kolom generik untuk seluruh laporan katalog. Kolom uraian/nama
  /// mendapat ruang terbesar, sedangkan angka tetap cukup lebar dan rata
  /// kanan. Karena renderer ini dipakai semua laporan, satu aturan ini juga
  /// berlaku untuk Laba Rugi, Neraca, Arus Kas, Buku Besar, serta laporan lain.
  int _flexKolom(Map<String, dynamic> kolom, int index) {
    final label = '${kolom['l'] ?? ''}'.trim().toLowerCase();
    final tipe = '${kolom['t'] ?? 'text'}';
    if (tipe == 'num') return 2;
    if (index == 0 ||
        label.contains('keterangan') ||
        label.contains('deskripsi') ||
        label.contains('uraian') ||
        label.contains('nama')) {
      return 4;
    }
    return 3;
  }

  double _lebarMinimumTabel(List<Map<String, dynamic>> kolom) {
    var hasil = 32.0; // padding kiri/kanan tabel.
    for (var i = 0; i < kolom.length; i++) {
      final tipe = '${kolom[i]['t'] ?? 'text'}';
      final label = '${kolom[i]['l'] ?? ''}'.toLowerCase();
      if (tipe == 'num') {
        hasil += 160;
      } else if (tipe == 'tgl' || label.contains('tanggal')) {
        hasil += 180;
      } else if (i == 0 || label.contains('toko') || label.contains('nama')) {
        hasil += 190;
      } else {
        hasil += 170;
      }
    }
    return hasil;
  }

  String _fmtNum(num? v, bool hitung) {
    if (v == null) return '';
    final neg = v < 0;
    final abs = v.abs();
    final formatter = hitung
        ? NumberFormat.decimalPattern('id_ID')
        : NumberFormat('#,##0.00', 'id_ID');
    final s = formatter.format(abs);
    return neg ? '($s)' : s;
  }

  String _fmtSel(dynamic v, String tipe, String label) {
    if (v == null) return '';
    if (tipe == 'num') {
      if (v is num) return _fmtNum(v, _isHitungKolom(label));
      final parsed = num.tryParse(v.toString());
      if (parsed != null) return _fmtNum(parsed, _isHitungKolom(label));
      return v.toString();
    }
    if (tipe == 'tgl') {
      final teks = v.toString().trim();
      final tengahMalam =
          RegExp(r'^(\d{2}-\d{2}-\d{4}) 00:00$').firstMatch(teks);
      if (tengahMalam != null) return tengahMalam.group(1)!;
    }
    return v.toString();
  }

  Color _warnaBiruGelap(BuildContext context) => AppColors.gelap(context)
      ? AppColors.darkTextPrimary
      : AppColors.sidebarBg;

  @override
  Widget build(BuildContext context) {
    final kolom = ((widget.hasil['kolom'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final baris = ((widget.hasil['baris'] as List?) ?? [])
        .map((e) => List<dynamic>.from(e as List))
        .toList();
    final catatan = widget.hasil['catatan'] as String?;
    final grup = (widget.hasil['grup'] as num?)?.toInt() ?? -1;
    final grandTotal = widget.hasil['grandTotal'] == true;
    final judul = widget.hasil['judul'] as String?;

    if (kolom.isEmpty) {
      return AppSectionCard(
        child: Center(
          child: Text(
            'Tidak ada kolom pada laporan ini.',
            style: TextStyle(color: AppColors.textSecondaryOf(context)),
          ),
        ),
      );
    }
    if (baris.isEmpty) {
      return AppSectionCard(
        child: Center(
          child: Text(
            'Tidak ada data untuk filter yang dipilih.',
            style: TextStyle(color: AppColors.textSecondaryOf(context)),
          ),
        ),
      );
    }

    final numIdx = <int>[
      for (var i = 0; i < kolom.length; i++)
        if (kolom[i]['t'] == 'num') i
    ];
    final semuaBaris = <AppTableRowData>[];

    List<AppTableCell> selKosong({String? labelAwal, TextStyle? styleAwal}) {
      return List.generate(kolom.length, (i) {
        return AppTableCell.text(
          i == 0 ? (labelAwal ?? '') : '',
          flex: _flexKolom(kolom[i], i),
          maxLines: 2,
          style: i == 0 ? styleAwal : null,
        );
      });
    }

    AppTableRowData barisData(List<dynamic> r) {
      return AppTableRowData(
        // Empat laporan Omzet adalah laporan audit-operasional: pengguna boleh
        // menekan bagian mana pun pada baris, tidak harus memburu angka kecil.
        // Kolom angka tetap mempunyai handler sendiri untuk mempertahankan
        // perilaku generik seluruh laporan.
        onTap: widget.idLaporan.startsWith('omzet_')
            ? () => _bukaRincianBaris(
                context, kolom, r, numIdx.isEmpty ? 0 : numIdx.last)
            : null,
        cells: List.generate(kolom.length, (i) {
          final tipe = kolom[i]['t'] as String? ?? 'text';
          final label = kolom[i]['l'] as String? ?? '';
          final isNum = tipe == 'num';
          final teksSel = i < r.length ? _fmtSel(r[i], tipe, label) : '';
          final gaya = TextStyle(
            fontSize: 12.5,
            color: AppColors.textPrimaryOf(context),
            fontFamily: isNum ? 'monospace' : null,
          );
          // SETIAP ANGKA BISA DIKLIK: popup memperlihatkan data penghitungannya --
          // seluruh kolom baris tsb + catatan rumus laporan, dan untuk laporan yang
          // punya rincian server (mis. HPP Laba Rugi) dibuka rincian penyusunnya.
          if (!isNum || teksSel.isEmpty) {
            final matchBukti =
                RegExp(r'(?:BUKTI_KAS#|Foto #)(\d+)').firstMatch(teksSel);
            if (matchBukti != null) {
              final idBuktiMutasi = int.tryParse(matchBukti.group(1) ?? '');
              if (idBuktiMutasi != null && idBuktiMutasi > 0) {
                final labelBersih = teksSel.replaceFirst(
                    'BUKTI_KAS#$idBuktiMutasi', 'Lihat Foto #$idBuktiMutasi');
                return AppTableCell(
                  flex: _flexKolom(kolom[i], i),
                  align: TextAlign.left,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () =>
                        _bukaDialogBuktiKasMutasi(context, idBuktiMutasi),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Icon(Icons.receipt_long_outlined,
                              size: 15, color: AppColors.primary),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              labelBersih,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: gaya.copyWith(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
            }
            return AppTableCell.text(teksSel,
                flex: _flexKolom(kolom[i], i),
                align: isNum ? TextAlign.right : TextAlign.left,
                maxLines: 1,
                style: gaya);
          }
          return AppTableCell(
            flex: _flexKolom(kolom[i], i),
            align: TextAlign.right,
            child: _SelAngkaRincian(
              teks: teksSel,
              gaya: gaya,
              onTap: () => _bukaRincianBaris(context, kolom, r, i),
            ),
          );
        }),
      );
    }

    void tambahBarisPita(String teks) {
      semuaBaris.add(AppTableRowData(
        cells: selKosong(
          labelAwal: teks,
          styleAwal: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: _warnaBiruGelap(context),
          ),
        ),
      ));
    }

    void tambahBarisSubtotal(String key, Map<int, double> sums) {
      // Baris penyusun subtotal ini: anggota grup yang sama, dikumpulkan sekali
      // supaya popup tidak perlu menyaring ulang tiap kali dibuka.
      final anggotaGrup = <List<dynamic>>[];
      for (final r in baris) {
        if ((r[grup]?.toString() ?? '') == key) anggotaGrup.add(r);
      }
      semuaBaris.add(AppTableRowData(
        cells: List.generate(kolom.length, (i) {
          String teks = '';
          if (i == grup) {
            teks = 'Subtotal $key';
          } else if (sums.containsKey(i)) {
            teks = _fmtNum(
                sums[i], _isHitungKolom(kolom[i]['l'] as String? ?? ''));
          }
          final isNum = kolom[i]['t'] == 'num';
          final gayaTotal = TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimaryOf(context),
          );
          // ANGKA SUBTOTAL IKUT DAPAT DIKLIK -- padanan data-grup versi JSP.
          if (isNum && teks.isNotEmpty) {
            return AppTableCell(
              flex: _flexKolom(kolom[i], i),
              align: TextAlign.right,
              child: _SelAngkaRincian(
                teks: teks,
                gaya: gayaTotal,
                onTap: () => _bukaPenyusun(
                    context,
                    kolom,
                    anggotaGrup,
                    i,
                    'Subtotal $key',
                    'Baris yang dijumlahkan menjadi subtotal grup ini.'),
              ),
            );
          }
          return AppTableCell.text(
            teks,
            flex: _flexKolom(kolom[i], i),
            align: isNum ? TextAlign.right : TextAlign.left,
            maxLines: 2,
            style: gayaTotal,
          );
        }),
      ));
    }

    if (grup >= 0 && grup < kolom.length) {
      void tambahGrup(String key, List<List<dynamic>> anggota) {
        // Satu baris dalam satu grup sudah merupakan total hari tersebut.
        // Pita+subtotal hanya menggandakan data dan menghabiskan ruang layar.
        if (anggota.length == 1) {
          semuaBaris.add(barisData(anggota.single));
          return;
        }
        tambahBarisPita(_fmtSel(
            key, '${kolom[grup]['t'] ?? 'text'}', '${kolom[grup]['l'] ?? ''}'));
        final jumlah = <int, double>{};
        for (final r in anggota) {
          for (final i in numIdx) {
            jumlah[i] = (jumlah[i] ?? 0) + ((r[i] as num?)?.toDouble() ?? 0);
          }
          final salinan = List<dynamic>.from(r);
          salinan[grup] = null;
          semuaBaris.add(barisData(salinan));
        }
        tambahBarisSubtotal(key, jumlah);
      }

      String? kunciSaatIni;
      var anggotaSaatIni = <List<dynamic>>[];
      for (final r in baris) {
        final kunci = r[grup]?.toString() ?? '';
        if (kunciSaatIni != null && kunci != kunciSaatIni) {
          tambahGrup(kunciSaatIni, anggotaSaatIni);
          anggotaSaatIni = <List<dynamic>>[];
        }
        kunciSaatIni = kunci;
        anggotaSaatIni.add(r);
      }
      if (kunciSaatIni != null) tambahGrup(kunciSaatIni, anggotaSaatIni);
    } else {
      for (final r in baris) {
        semuaBaris.add(barisData(r));
      }
    }

    if (grandTotal && numIdx.isNotEmpty) {
      final total = <int, double>{};
      for (final r in baris) {
        for (final i in numIdx) {
          total[i] = (total[i] ?? 0) + ((r[i] as num?)?.toDouble() ?? 0);
        }
      }
      semuaBaris.add(AppTableRowData(
        cells: List.generate(kolom.length, (i) {
          String teks = '';
          if (i == 0) {
            teks = 'TOTAL';
          } else if (total.containsKey(i)) {
            teks = _fmtNum(
                total[i], _isHitungKolom(kolom[i]['l'] as String? ?? ''));
          }
          final isNum = kolom[i]['t'] == 'num';
          final gayaGrand = TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w900,
            color: _warnaBiruGelap(context),
          );
          // ANGKA GRAND TOTAL IKUT DAPAT DIKLIK -- padanan data-total versi JSP.
          if (isNum && teks.isNotEmpty) {
            return AppTableCell(
              flex: _flexKolom(kolom[i], i),
              align: TextAlign.right,
              child: _SelAngkaRincian(
                teks: teks,
                gaya: gayaGrand,
                onTap: () => _bukaPenyusun(
                    context,
                    kolom,
                    baris,
                    i,
                    'Grand Total ${kolom[i]['l'] ?? ''}',
                    'Seluruh baris yang dijumlahkan menjadi angka ini.'),
              ),
            );
          }
          return AppTableCell.text(
            teks,
            flex: _flexKolom(kolom[i], i),
            align: isNum ? TextAlign.right : TextAlign.left,
            maxLines: 2,
            style: gayaGrand,
          );
        }),
      ));
    }

    final totalHalaman = _totalHalaman(semuaBaris.length);
    if (_halaman > totalHalaman) _halaman = totalHalaman;
    final mulai = (_halaman - 1) * _pageSize;
    final sampai = (mulai + _pageSize).clamp(0, semuaBaris.length);
    final rows = mulai >= semuaBaris.length
        ? <AppTableRowData>[]
        : semuaBaris.sublist(mulai, sampai);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (judul != null || (catatan != null && catatan.isNotEmpty))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppSectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (judul != null)
                    Text(
                      judul,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: AppColors.textPrimaryOf(context),
                      ),
                    ),
                  if (catatan != null && catatan.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        catatan,
                        style: TextStyle(
                          fontStyle: FontStyle.italic,
                          color: AppColors.textSecondaryOf(context),
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        AppDataTable(
          minWidth: _lebarMinimumTabel(kolom),
          horizontalScroll: kolom.length > 8,
          emptyText: 'Tidak ada data untuk halaman ini.',
          columns: kolom
              .asMap()
              .entries
              .map((entry) => AppTableColumn(
                    entry.value['l'] as String? ?? '',
                    flex: _flexKolom(entry.value, entry.key),
                    align: entry.value['t'] == 'num'
                        ? TextAlign.right
                        : TextAlign.left,
                  ))
              .toList(),
          rows: rows,
          pagination: AppTablePagination(
            halaman: _halaman,
            totalHalaman: totalHalaman,
            totalData: baris.length,
            labelData: 'baris',
            onSebelumnya:
                _halaman > 1 ? () => setStateIfMounted(() => _halaman--) : null,
            onBerikutnya: _halaman < totalHalaman
                ? () => setStateIfMounted(() => _halaman++)
                : null,
          ),
        ),
      ],
    );
  }
}

/// Ubah index kolom 0-based jadi huruf kolom Excel (0->A, 25->Z, 26->AA, dst).
String _kolomExcel(int index) {
  var i = index;
  var s = '';
  while (true) {
    s = String.fromCharCode(65 + (i % 26)) + s;
    i = i ~/ 26 - 1;
    if (i < 0) break;
  }
  return s;
}

String _escapeXml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// Bangun .xlsx SATU sheet dari kontrak `kolom`/`baris` yang sama dgn
/// [_TabelLaporan] -- kolom `t=="num"` ditulis sbg sel numerik ASLI (bukan
/// teks berformat) supaya bisa dihitung/diurutkan langsung di Excel, sisanya
/// (termasuk `t=="tgl"`, sudah diformat server) sbg teks apa adanya. String
/// inline (`t="inlineStr"`) dipakai drpd `sharedStrings.xml` -- lebih
/// sederhana utk laporan sekali-pakai spt ini (tak perlu tabel string
/// terpisah), tetap valid OOXML.
/// Pembangun XLSX yang dipakai layar laporan dan dapat diaudit dengan data UAT
/// live. Fungsi sengaja publik agar berkas hasil ekspor bisa dibuka ulang dalam
/// pengujian tanpa melewati dialog pemilih berkas.
Uint8List buildLaporanDetailXlsx(
  List<Map<String, dynamic>> kolom,
  List<List<dynamic>> baris, {
  String kopNama = '',
  String judul = '',
  String periode = '',
}) {
  final metadata =
      [kopNama, judul, periode].where((s) => s.trim().isNotEmpty).toList();
  final headerRow = metadata.length + 1;
  final sheetXml = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');

  sheetXml.write('<cols>');
  for (var i = 0; i < kolom.length; i++) {
    final colNum = i + 1;
    final label = (kolom[i]['l'] as String?)?.toLowerCase() ?? '';
    var width = 16.0;
    if (label.contains('cabang') ||
        label.contains('toko') ||
        label.contains('nama')) {
      width = 24.0;
    } else if (label.contains('tanggal') || label.contains('tgl')) {
      width = 15.0;
    } else if (label.contains('transaksi') || label.contains('kategori')) {
      width = 18.0;
    } else if (label.contains('penjualan') ||
        label.contains('bpp') ||
        label.contains('laba') ||
        label.contains('omzet') ||
        label.contains('total')) {
      width = 17.0;
    }
    sheetXml.write(
        '<col min="$colNum" max="$colNum" width="$width" customWidth="1"/>');
  }
  sheetXml.write('</cols>');

  sheetXml.write('<sheetData>');
  for (var m = 0; m < metadata.length; m++) {
    final row = m + 1;
    final style = m == 0 ? '1' : (m == 1 ? '2' : '3');
    sheetXml.write(
        '<row r="$row"><c r="A$row" t="inlineStr" s="$style"><is><t>${_escapeXml(metadata[m])}</t></is></c></row>');
  }
  sheetXml.write('<row r="$headerRow">');
  for (var i = 0; i < kolom.length; i++) {
    final label = _escapeXml((kolom[i]['l'] as String?) ?? '');
    sheetXml.write(
        '<c r="${_kolomExcel(i)}$headerRow" t="inlineStr" s="4"><is><t xml:space="preserve">$label</t></is></c>');
  }
  sheetXml.write('</row>');

  for (var r = 0; r < baris.length; r++) {
    final row = baris[r];
    final excelRow = r + headerRow + 1;
    final isTotal = row.isNotEmpty &&
        row[0] != null &&
        row[0].toString().toLowerCase().contains('total');

    sheetXml.write('<row r="$excelRow">');
    for (var i = 0; i < kolom.length; i++) {
      final v = i < row.length ? row[i] : null;
      if (v == null) continue;
      final ref = '${_kolomExcel(i)}$excelRow';
      final tipe = kolom[i]['t'] as String? ?? 'text';
      if (tipe == 'num' && v is num) {
        final s = isTotal ? '9' : '7';
        sheetXml.write('<c r="$ref" s="$s"><v>$v</v></c>');
      } else {
        var teks = v.toString();
        if (tipe == 'tgl' &&
            RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(teks.trim())) {
          final dt = DateTime.tryParse(teks.trim().substring(0, 10));
          if (dt != null) {
            teks = DateFormat('dd MMM yyyy').format(dt);
          }
        }
        final escaped = _escapeXml(teks);
        final s = isTotal ? '8' : (tipe == 'tgl' ? '6' : '5');
        sheetXml.write(
            '<c r="$ref" t="inlineStr" s="$s"><is><t xml:space="preserve">$escaped</t></is></c>');
      }
    }
    sheetXml.write('</row>');
  }
  sheetXml
    ..write('</sheetData>')
    ..write('</worksheet>');

  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';

  const rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';

  const workbookXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="Laporan" sheetId="1" r:id="rId1"/></sheets>'
      '</workbook>';

  const workbookRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';

  const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0"/></numFmts>'
      '<fonts count="4">'
      '<font><sz val="10"/><name val="Calibri"/></font>'
      '<font><b/><sz val="10"/><name val="Calibri"/></font>'
      '<font><b/><sz val="12"/><color rgb="FF800000"/><name val="Calibri"/></font>'
      '<font><i/><sz val="9"/><color rgb="FF555555"/><name val="Calibri"/></font>'
      '</fonts>'
      '<fills count="4">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFB4C6E7"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFD9E1F2"/></patternFill></fill>'
      '</fills>'
      '<borders count="3">'
      '<border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border><left style="thin"><color rgb="FFA6A6A6"/></left><right style="thin"><color rgb="FFA6A6A6"/></right><top style="thin"><color rgb="FFA6A6A6"/></top><bottom style="thin"><color rgb="FFA6A6A6"/></bottom></border>'
      '<border><left style="thin"><color rgb="FFA6A6A6"/></left><right style="thin"><color rgb="FFA6A6A6"/></right><top style="thin"><color rgb="FFA6A6A6"/></top><bottom style="double"><color rgb="FF000000"/></bottom></border>'
      '</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="10">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '<xf numFmtId="0" fontId="3" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
      '<xf numFmtId="0" fontId="1" fillId="3" borderId="2" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>'
      '<xf numFmtId="164" fontId="1" fillId="3" borderId="2" xfId="0" applyFont="1" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>'
      '</cellXfs>'
      '</styleSheet>';

  final archive = Archive()
    ..addFile(
        ArchiveFile.bytes('[Content_Types].xml', utf8.encode(contentTypes)))
    ..addFile(ArchiveFile.bytes('_rels/.rels', utf8.encode(rootRels)))
    ..addFile(ArchiveFile.bytes('xl/workbook.xml', utf8.encode(workbookXml)))
    ..addFile(ArchiveFile.bytes(
        'xl/_rels/workbook.xml.rels', utf8.encode(workbookRels)))
    ..addFile(ArchiveFile.bytes('xl/styles.xml', utf8.encode(stylesXml)))
    ..addFile(ArchiveFile.bytes(
        'xl/worksheets/sheet1.xml', utf8.encode(sheetXml.toString())));

  return ZipEncoder().encodeBytes(archive);
}

/// Sel angka laporan yang dapat diklik (bergaris putus-putus + kursor tangan),
/// seragam dgn gaya angka clickable di Laporan Transaksi.
class _SelAngkaRincian extends StatelessWidget {
  final String teks;
  final TextStyle gaya;
  final VoidCallback onTap;
  const _SelAngkaRincian(
      {required this.teks, required this.gaya, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Tooltip(
        message: 'Klik untuk melihat data penghitungannya',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: InkWell(
            borderRadius: BorderRadius.circular(5),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Text(
                teks,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gaya.copyWith(
                  decoration: TextDecoration.underline,
                  decorationStyle: TextDecorationStyle.dotted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Peta baris laporan ringkasan -> id laporan RINCIAN di server. Menambah
/// drill-down baru cukup mendaftarkannya di sini (padanan PETA_RINCIAN di
/// laporan_laporan.jsp) + membuat cabangnya di LaporanKantinUtil.
/// Kenali dimensi baris laporan dari LABEL kolomnya, supaya satu aksi server
/// dapat melayani seluruh keluarga laporan berbasis transaksi tanpa daftar
/// khusus per laporan. Label dicocokkan longgar (mengandung kata kunci) karena
/// tiap laporan memakai penyebutan yang berbeda-beda.
///
/// Mengembalikan peta kosong bila baris tidak punya dimensi yang dapat dipakai
/// menyaring transaksi (mis. laporan stok atau baris total) -- pemanggil lalu
/// menampilkan asal-usul baris apa adanya spt sebelumnya.
Map<String, dynamic> _dimensiBaris(List<Map<String, dynamic>> kolom,
    List<dynamic> baris, String idLaporan, int kolomDiklik) {
  final hasil = <String, dynamic>{};
  // Laporan saldo piutang hanya boleh menelusuri transaksi Kasbon. Tanpa
  // penyaring ini, drill-down memunculkan Voucher/QRIS/Tunai milik pelanggan
  // yang sama dan jumlahnya tidak cocok dengan angka yang diklik.
  if (idLaporan == 'ar_saldo') {
    // Laporan piutang ditentukan oleh slot metode Kasbon, bukan kolom ringkas
    // bayar_tunai/bayar_non_tunai. Ini juga membuat Voucher dan QRIS tertutup
    // secara fail-closed walau header lama tidak mengisi kolom ringkas tersebut.
    hasil['hanyaPiutang'] = true;
  }
  // Sheet TUNAI/SALDO memakai klasifikasi bisnis, bukan sekadar pencocokan
  // teks nama metode. Ini penting untuk split payment dan nama metode khusus
  // tenant (Voucher/QRIS/Saldo Santri).
  if (idLaporan == 'omzet_tunai_produk') {
    hasil['kelompokPembayaran'] = 'NON_SALDO';
  } else if (idLaporan == 'omzet_saldo_produk') {
    hasil['kelompokPembayaran'] = 'SALDO';
  } else if (idLaporan == 'omzet_rekapan' &&
      kolomDiklik >= 0 &&
      kolomDiklik < kolom.length) {
    final labelDiklik = '${kolom[kolomDiklik]['l'] ?? ''}'.toLowerCase();
    if (labelDiklik.trim() == 'saldo') {
      hasil['kelompokPembayaran'] = 'SALDO';
    } else if (labelDiklik.contains('tunai') ||
        labelDiklik.contains('non-saldo')) {
      hasil['kelompokPembayaran'] = 'NON_SALDO';
    }
  }
  for (var i = 0; i < kolom.length && i < baris.length; i++) {
    final label = '${kolom[i]['l'] ?? ''}'.toLowerCase();
    final tipe = '${kolom[i]['t'] ?? 'text'}';
    if (tipe != 'text') {
      continue;
    }
    final nilai = '${baris[i] ?? ''}'.trim();
    if (nilai.isEmpty || nilai == '-') {
      continue;
    }
    if ((label.contains('no. transaksi') || label == 'id transaksi') &&
        !hasil.containsKey('idTransaksi')) {
      hasil['idTransaksi'] = nilai;
    } else if (idLaporan == 'ar_saldo' &&
        label.contains('kode') &&
        !hasil.containsKey('kodePelanggan')) {
      hasil['kodePelanggan'] = nilai;
    } else if (label.contains('kode') && !hasil.containsKey('kodeProduk')) {
      hasil['kodeProduk'] = nilai;
    } else if ((label == 'produk' ||
            label.contains('nama produk') ||
            label.contains('barang')) &&
        !hasil.containsKey('namaProduk')) {
      hasil['namaProduk'] = nilai;
    } else if (label.contains('kasir') && !hasil.containsKey('kasir')) {
      hasil['kasir'] = nilai;
    } else if ((label.contains('metode') || label.contains('kas/bank')) &&
        !hasil.containsKey('metode')) {
      hasil['metode'] = nilai;
    } else if ((label == 'toko' || label.contains('toko /')) &&
        !hasil.containsKey('toko')) {
      hasil['toko'] = nilai;
    } else if ((label.contains('pelanggan') ||
            label.contains('anggota') ||
            label.contains('member')) &&
        !hasil.containsKey('pelanggan') &&
        !hasil.containsKey('pelangganKosong')) {
      // "Umum / Non-Anggota" BUKAN nama seseorang -- itu label yang dipasang
      // laporan untuk transaksi tanpa anggota. Mencarinya sebagai nama tidak
      // akan pernah cocok, dan drill-down baris itu selalu kosong; padahal
      // justru baris itu yang paling perlu ditelusuri. Dicocokkan pada
      // "non-anggota" saja, bukan "umum", supaya pelanggan yang benar-benar
      // bernama "Umum" tetap diperlakukan sebagai nama.
      if (nilai.toLowerCase().contains('non-anggota')) {
        hasil['pelangganKosong'] = true;
      } else {
        hasil['pelanggan'] = nilai;
      }
    }
  }
  return hasil;
}

/// Daftar transaksi penyusun satu angka laporan.
class _RincianTransaksi extends StatefulWidget {
  final Map<String, dynamic> payloadFilter;
  final Map<String, dynamic> dimensi;

  const _RincianTransaksi({required this.payloadFilter, required this.dimensi});

  @override
  State<_RincianTransaksi> createState() => _RincianTransaksiState();
}

class _RincianTransaksiState extends State<_RincianTransaksi> {
  final ScrollController _scrollHorizontal = ScrollController();
  late Future<Map<String, dynamic>> _future;

  @override
  void initState() {
    super.initState();
    _future = _muat();
  }

  @override
  void didUpdateWidget(covariant _RincianTransaksi oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.payloadFilter != widget.payloadFilter ||
        oldWidget.dimensi != widget.dimensi) {
      _future = _muat();
    }
  }

  Future<Map<String, dynamic>> _muat() {
    final payload = <String, dynamic>{
      'tglMulai': widget.payloadFilter['tglMulai'],
      'tglSampai': widget.payloadFilter['tglSampai'],
      'tokoId': widget.payloadFilter['tokoId'],
      ...widget.dimensi,
    };
    return ApiClient.instance.aksi('laporan_rincian_transaksi', payload);
  }

  @override
  void dispose() {
    _scrollHorizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text('Rincian transaksi tidak dapat dimuat: ${snap.error}',
                style: const TextStyle(fontSize: 12)),
          );
        }
        final data = ((snap.data?['data'] as List?) ?? const [])
            .cast<Map<String, dynamic>>();
        if (data.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text(
                'Tidak ada transaksi yang cocok. Angka ini kemungkinan berasal '
                'dari sumber selain penjualan (mis. stok atau data master).',
                style: TextStyle(fontSize: 12)),
          );
        }
        final rp = NumberFormat.currency(
            locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
        final fmtQty = NumberFormat('#,##0.##', 'id_ID');
        final rincianPiutang = widget.dimensi['hanyaPiutang'] == true;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Scrollbar(
              controller: _scrollHorizontal,
              thumbVisibility: true,
              trackVisibility: true,
              child: SingleChildScrollView(
                controller: _scrollHorizontal,
                scrollDirection: Axis.horizontal,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AppPagedDataTable(
                    columnSpacing: 14,
                    headingRowHeight: 34,
                    dataRowMinHeight: 30,
                    dataRowMaxHeight: 44,
                    columns: [
                      const DataColumn(label: Text('Waktu')),
                      const DataColumn(label: Text('No. Nota')),
                      const DataColumn(label: Text('Kasir')),
                      const DataColumn(label: Text('Pelanggan')),
                      const DataColumn(label: Text('Produk')),
                      if (rincianPiutang) ...const [
                        DataColumn(label: Text('Metode Pembayaran')),
                        DataColumn(label: Text('Jenis Piutang')),
                        DataColumn(label: Text('Piutang Faktur'), numeric: true),
                      ],
                      const DataColumn(label: Text('Qty'), numeric: true),
                      const DataColumn(label: Text('Harga'), numeric: true),
                      const DataColumn(
                          label: Text('Total Produk'), numeric: true),
                    ],
                    rows: [
                      for (final r in data)
                        DataRow(cells: [
                          DataCell(Text('${r['waktu'] ?? ''}'.split('.').first,
                              style: const TextStyle(fontSize: 12))),
                          DataCell(Text('${r['nota'] ?? ''}',
                              style: const TextStyle(fontSize: 12))),
                          DataCell(Text('${r['kasir'] ?? ''}',
                              style: const TextStyle(fontSize: 12))),
                          DataCell(ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 120),
                            child: Text(
                              '${r['pelanggan'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          )),
                          DataCell(Tooltip(
                            message: '${r['produk'] ?? ''}',
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 230),
                              child: Text(
                                '${r['produk'] ?? ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          )),
                          if (rincianPiutang) ...[
                            DataCell(Text('${r['metode'] ?? ''}',
                                style: const TextStyle(fontSize: 12))),
                            DataCell(Text('${r['jenisPiutang'] ?? ''}',
                                style: const TextStyle(fontSize: 12))),
                            DataCell(Text(
                                rp.format((r['nilaiPiutang'] as num?)
                                        ?.toDouble() ??
                                    0),
                                style: const TextStyle(fontSize: 12))),
                          ],
                          DataCell(Text(
                              fmtQty.format(
                                  (r['qty'] as num?)?.toDouble() ?? 0),
                              style: const TextStyle(fontSize: 12))),
                          DataCell(Text(
                              rp.format((r['harga'] as num?)?.toDouble() ?? 0),
                              style: const TextStyle(fontSize: 12))),
                          DataCell(Text(
                              rp.format((r['total'] as num?)?.toDouble() ?? 0),
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600))),
                        ]),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${data.length} baris produk  ·  total nilai produk '
              '${rp.format((snap.data?['totalNilai'] as num?)?.toDouble() ?? 0)}'
              '${rincianPiutang ? '  ·  total piutang unik per faktur ${rp.format((snap.data?['totalPiutang'] as num?)?.toDouble() ?? 0)}' : ''}'
              '${snap.data?['dibatasi'] == true ? '  (dibatasi, masih ada baris lain)' : ''}',
              style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
            ),
          ],
        );
      },
    );
  }
}

const Map<String, List<List<String>>> _petaRincianLaporan = {
  'fin_laba_rugi': [
    ['retur', 'fin_laba_rugi_rincian_retur'],
    ['hpp', 'fin_laba_rugi_rincian_hpp'],
    ['penjualan', 'fin_laba_rugi_rincian_penjualan'],
    ['pendapatan bersih', 'fin_laba_rugi_rincian_penjualan'],
  ],
};
