import 'dart:async';
import 'dart:convert';

import 'package:core_db/core_db.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api_client.dart';
import '../../app_variant.dart';
import '../../services/master_offline.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/laundry_pengambilan_dialog.dart';
import '../../widgets/safe_state.dart';
import '../struk_screen.dart';

/// Ruang Kerja & Dashboard Operasional **Transaksi Laundry Pondok Pesantren**
/// (paritas 100% dengan sistem *AB Laundry* milik Pondok Pesantren Mabda
/// Al-Bahjah Bogor + *Optimistic UI* & *Local-First SQLite Cache*).
///
/// ### 6 Kartu KPI & 5 Tahapan Proses Cucian
/// 1. **TOTAL TRANSAKSI** (`#334155`) — Seluruh transaksi tercatat
/// 2. **ANTREAN** (`#F59E0B`) — Pakaian baru datang / menunggu diproses (`ANTRIAN`)
/// 3. **PROSES CUCI** (`#0EA5E9`) — Sedang dicuci (`PROSES_CUCI`)
/// 4. **PROSES SETRIKA** (`#8B5CF6`) — Sedang dirapikan (`PROSES_SETRIKA`)
/// 5. **SIAP DIAMBIL** (`#10B981`) — Menunggu pelanggan/santri (`SIAP_DIAMBIL`)
/// 6. **SELESAI** (`#16A34A`) — Sudah diambil (`SUDAH_DIAMBIL`)
///
/// ### Kemampuan Utama
/// - **Penerimaan Santri / Pejuang (Drop-off)** (pilih santri/pejuang dgn pencarian
///   cepat Nomor Bordir / Nama / Ghurfah + pilih jenis pakaian & cetak Nota Penitipan).
/// - **Penerimaan Umum** (input nama pelanggan umum / tamu / ustadz + jenis pakaian).
/// - **Pengambilan Baju (Scan Barcode Nota / Out)** (scan 1-klik langsung selesai & cetak bukti).
/// - **Centang Banyak (Batch Multi-Select)** untuk mengubah tahapan banyak cucian sekaligus
///   (`Antrean -> Proses Cuci -> Proses Setrika -> Siap Diambil -> Selesai`).
/// - **Optimistic UI (`0 ms`)**: setiap klik perubahan status atau hapus langsung
///   memperbarui tabel & angka 6 kartu KPI seketika di layar dan cache SQLite lokal.
class DashboardLaundryScreen extends StatefulWidget {
  const DashboardLaundryScreen({super.key});

  @override
  State<DashboardLaundryScreen> createState() => _DashboardLaundryScreenState();
}

class _DashboardLaundryScreenState extends State<DashboardLaundryScreen> {
  static const Color _warnaTotal = Color(0xFF334155);
  static const Color _warnaAntrean = Color(0xFFF59E0B);
  static const Color _warnaCuci = Color(0xFF0EA5E9);
  static const Color _warnaSetrika = Color(0xFF8B5CF6);
  static const Color _warnaSiap = Color(0xFF10B981);
  static const Color _warnaSelesai = Color(0xFF16A34A);

  final TextEditingController _cariCtrl = TextEditingController();
  String _filterStatus = 'SEMUA';
  String _filterGhurfah = '';
  int _batasTampil = 50;
  bool _memuat = true;
  bool _modeOffline = false;
  String? _galat;

  List<Map<String, dynamic>> _semuaData = <Map<String, dynamic>>[];
  Map<String, dynamic> _ringkasanServer = <String, dynamic>{};
  final Set<int> _terpilihIds = <int>{};

  String get _cacheKeyDaftar =>
      'laundry:daftar:${AppVariant.storageNamespace}:toko-${Sesi.instance.tokoId ?? 0}';

  @override
  void initState() {
    super.initState();
    MasterOffline.status.addListener(_saatStatusSinkronBerubah);
    _muatLocalFirst();
  }

  void _saatStatusSinkronBerubah() {
    final fase = MasterOffline.status.value.fase;
    if (fase == FaseSinkron.baruTersinkron || fase == FaseSinkron.diam) {
      _muatLocalFirst(sembunyiLoading: true);
    }
  }

  @override
  void dispose() {
    MasterOffline.status.removeListener(_saatStatusSinkronBerubah);
    _cariCtrl.dispose();
    super.dispose();
  }

  static String normalisasiStatus(dynamic raw) {
    final s = '${raw ?? ''}'.trim().toUpperCase();
    if (s.isEmpty ||
        s == 'DITITIPKAN' ||
        s == 'ANTRIAN' ||
        s == 'ANTREAN' ||
        s == 'BARU') {
      return 'ANTRIAN';
    }
    if (s == 'PROSES_CUCI' || s == 'CUCI' || s == 'DICUCI') {
      return 'PROSES_CUCI';
    }
    if (s == 'PROSES_SETRIKA' || s == 'SETRIKA' || s == 'DISETRIKA') {
      return 'PROSES_SETRIKA';
    }
    if (s == 'SIAP_DIAMBIL' || s == 'SIAP_AMBIL' || s == 'SIAP') {
      return 'SIAP_DIAMBIL';
    }
    if (s == 'SUDAH_DIAMBIL' || s == 'DIAMBIL' || s == 'SELESAI') {
      return 'SUDAH_DIAMBIL';
    }
    return 'ANTRIAN';
  }

  static String labelStatus(String norm) {
    switch (normalisasiStatus(norm)) {
      case 'PROSES_CUCI':
        return 'Proses Cuci';
      case 'PROSES_SETRIKA':
        return 'Proses Setrika';
      case 'SIAP_DIAMBIL':
        return 'Siap Diambil';
      case 'SUDAH_DIAMBIL':
        return 'Selesai';
      default:
        return 'Antrean';
    }
  }

  static Color warnaStatus(String norm) {
    switch (normalisasiStatus(norm)) {
      case 'PROSES_CUCI':
        return _warnaCuci;
      case 'PROSES_SETRIKA':
        return _warnaSetrika;
      case 'SIAP_DIAMBIL':
        return _warnaSiap;
      case 'SUDAH_DIAMBIL':
        return _warnaSelesai;
      default:
        return _warnaAntrean;
    }
  }

  static String? tahapBerikutnya(String norm) {
    switch (normalisasiStatus(norm)) {
      case 'ANTRIAN':
        return 'PROSES_CUCI';
      case 'PROSES_CUCI':
        return 'PROSES_SETRIKA';
      case 'PROSES_SETRIKA':
        return 'SIAP_DIAMBIL';
      case 'SIAP_DIAMBIL':
        return 'SUDAH_DIAMBIL';
      default:
        return null;
    }
  }

  static String labelAksiBerikutnya(String norm) {
    switch (normalisasiStatus(norm)) {
      case 'ANTRIAN':
        return 'Proses Cuci';
      case 'PROSES_CUCI':
        return 'Proses Setrika';
      case 'PROSES_SETRIKA':
        return 'Siap Diambil';
      case 'SIAP_DIAMBIL':
        return 'Serahkan / Ambil';
      default:
        return 'Selesai';
    }
  }

  Future<void> _simpanCacheLokal() async {
    try {
      await CoreDb.instance.simpanCacheReferensi(
        _cacheKeyDaftar,
        jsonEncode({
          'data': _semuaData,
          'ringkasan': _ringkasanServer,
        }),
      );
    } catch (_) {}
  }

  Future<void> _muatLocalFirst({bool sembunyiLoading = false}) async {
    if (!sembunyiLoading) {
      setStateIfMounted(() {
        _memuat = _semuaData.isEmpty;
        _galat = null;
      });
    }
    if (_semuaData.isEmpty) {
      try {
        final raw = await CoreDb.instance.ambilCacheReferensi(_cacheKeyDaftar);
        if (raw != null && raw.isNotEmpty) {
          final dec = jsonDecode(raw);
          if (dec is Map) {
            final cachedList = ((dec['data'] as List?) ?? const [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
            final cachedRingkasan = dec['ringkasan'] is Map
                ? Map<String, dynamic>.from(dec['ringkasan'] as Map)
                : <String, dynamic>{};
            if (cachedList.isNotEmpty) {
              setStateIfMounted(() {
                _semuaData = cachedList;
                _ringkasanServer = cachedRingkasan;
                _memuat = false;
                _modeOffline = true;
              });
            }
          }
        }
      } catch (_) {}
    }

    try {
      final hasil = await Future.wait<Map<String, dynamic>>([
        ApiClient.instance.aksi('laundry_daftar_penitipan', {
          'status': 'SEMUA',
          'limit': 500,
        }),
        ApiClient.instance
            .aksi('laundry_ringkasan_operasional', const {})
            .catchError((_) => <String, dynamic>{}),
      ]);
      final listServer = ((hasil[0]['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final ringkasan = hasil[1]['data'] is Map
          ? Map<String, dynamic>.from(hasil[1]['data'] as Map)
          : <String, dynamic>{};
      setStateIfMounted(() {
        _semuaData = listServer;
        _ringkasanServer = ringkasan;
        _terpilihIds
            .removeWhere((id) => !_semuaData.any((r) => _idBaris(r) == id));
        _memuat = false;
        _modeOffline = false;
        _galat = null;
      });
      unawaited(_simpanCacheLokal());
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        _modeOffline = true;
        if (_semuaData.isEmpty) {
          _galat = '$e';
        }
      });
    }
  }

  int _idBaris(Map<String, dynamic> r) => (r['id'] as num?)?.toInt() ?? 0;

  Map<String, int> _hitungKpiOptimistis() {
    int total = 0;
    int antrean = 0;
    int cuci = 0;
    int setrika = 0;
    int siap = 0;
    int selesai = 0;
    for (final r in _semuaData) {
      total++;
      switch (normalisasiStatus(r['status'])) {
        case 'PROSES_CUCI':
          cuci++;
          break;
        case 'PROSES_SETRIKA':
          setrika++;
          break;
        case 'SIAP_DIAMBIL':
          siap++;
          break;
        case 'SUDAH_DIAMBIL':
          selesai++;
          break;
        default:
          antrean++;
      }
    }
    // Jika server punya total historis > batas 500 yang dimuat, gunakan selisih selesai historis.
    final serverTotal = (_ringkasanServer['totalTransaksi'] as num?)?.toInt() ?? 0;
    if (serverTotal > total && _semuaData.length >= 500) {
      return {
        'total': serverTotal,
        'antrean': (_ringkasanServer['antrean'] as num?)?.toInt() ?? antrean,
        'cuci': (_ringkasanServer['prosesCuci'] as num?)?.toInt() ?? cuci,
        'setrika':
            (_ringkasanServer['prosesSetrika'] as num?)?.toInt() ?? setrika,
        'siap': (_ringkasanServer['siapDiambil'] as num?)?.toInt() ?? siap,
        'selesai': (_ringkasanServer['selesai'] as num?)?.toInt() ?? selesai,
      };
    }
    return {
      'total': total,
      'antrean': antrean,
      'cuci': cuci,
      'setrika': setrika,
      'siap': siap,
      'selesai': selesai,
    };
  }

  List<Map<String, dynamic>> get _daftarTersaring {
    final kw = _cariCtrl.text.trim().toLowerCase();
    final out = <Map<String, dynamic>>[];
    for (final r in _semuaData) {
      final st = normalisasiStatus(r['status']);
      if (_filterStatus != 'SEMUA' && st != _filterStatus) continue;
      if (_filterGhurfah.isNotEmpty) {
        final gh = '${r['ghurfah'] ?? ''}'.trim().toLowerCase();
        if (gh != _filterGhurfah.toLowerCase()) continue;
      }
      if (kw.isNotEmpty) {
        final gabung = [
          r['nomorNota'],
          r['namaPemilik'],
          r['nomorBordir'],
          r['ghurfah'],
          r['kodeCabang'],
          r['kategori'],
        ].map((e) => '${e ?? ''}'.toLowerCase()).join(' ');
        if (!gabung.contains(kw)) continue;
      }
      out.add(r);
    }
    return out;
  }

  /// Optimistic UI (0 ms): ubah tahapan 1 atau banyak transaksi sekaligus.
  Future<void> _ubahStatusOptimistis(
    List<int> ids,
    String statusTujuan, {
    bool cetakBuktiJikaSelesai = false,
  }) async {
    final cleanIds = ids.where((e) => e != 0).toSet().toList();
    if (cleanIds.isEmpty) return;
    final norm = normalisasiStatus(statusTujuan);
    final sekarang = DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now());
    final tglHariIni = DateFormat('dd-MM-yyyy').format(DateTime.now());

    // Simpan salinan untuk rollback bila ditolak permanen
    final backup = _semuaData.map((e) => Map<String, dynamic>.from(e)).toList();
    Map<String, dynamic>? notaUntukCetak;

    setStateIfMounted(() {
      for (final r in _semuaData) {
        if (cleanIds.contains(_idBaris(r))) {
          r['status'] = norm;
          r['statusLabel'] = labelStatus(norm);
          r['waktuDiubah'] = sekarang;
          if (norm == 'PROSES_CUCI' && '${r['waktuCuci'] ?? ''}'.isEmpty) {
            r['waktuCuci'] = sekarang;
          } else if (norm == 'PROSES_SETRIKA' &&
              '${r['waktuSetrika'] ?? ''}'.isEmpty) {
            r['waktuSetrika'] = sekarang;
          } else if (norm == 'SIAP_DIAMBIL' &&
              '${r['waktuSiap'] ?? ''}'.isEmpty) {
            r['waktuSiap'] = sekarang;
          } else if (norm == 'SUDAH_DIAMBIL') {
            r['tanggalAmbilAktual'] = tglHariIni;
            r['waktuAmbil'] = sekarang;
          }
          notaUntukCetak ??= Map<String, dynamic>.from(r);
        }
      }
      _terpilihIds.removeAll(cleanIds);
    });
    unawaited(_simpanCacheLokal());

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            '${cleanIds.length} cucian dipindahkan ke tahapan "${labelStatus(norm)}".',
          ),
        ),
      );
    }

    if (cetakBuktiJikaSelesai &&
        norm == 'SUDAH_DIAMBIL' &&
        cleanIds.length == 1 &&
        notaUntukCetak != null) {
      _bukaStrukLaundry(notaUntukCetak!, buktiAmbil: true);
    }

    final idsServer = cleanIds.where((id) => id > 0).toList();
    if (idsServer.isEmpty) return;

    try {
      await MasterOffline.simpanAtauAntre(
        'laundry_ubah_status',
        {
          'ids': idsServer,
          'statusBaru': norm,
        },
        kunci: 'laundry_status:${idsServer.join("_")}',
      );
      unawaited(_muatLocalFirst(sembunyiLoading: true));
    } catch (e) {
      setStateIfMounted(() => _semuaData = backup);
      unawaited(_simpanCacheLokal());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.danger,
            content: Text('Gagal mengubah status cucian: $e'),
          ),
        );
      }
    }
  }

  Future<void> _konfirmasiHapus(Map<String, dynamic> row) async {
    final id = _idBaris(row);
    final kode = '${row['nomorNota'] ?? '-'}';
    final pemilik = '${row['namaPemilik'] ?? '-'}';
    final yakin = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Transaksi Laundry?'),
        content: Text(
          'Hapus transaksi $kode atas nama "$pemilik"?\n'
          'Gunakan fitur ini hanya bila terjadi kesalahan pencatatan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Ya, Hapus'),
          ),
        ],
      ),
    );
    if (yakin != true || !mounted) return;

    final backup = List<Map<String, dynamic>>.from(_semuaData);
    setStateIfMounted(() {
      _semuaData.removeWhere((r) => _idBaris(r) == id);
      _terpilihIds.remove(id);
    });
    unawaited(_simpanCacheLokal());

    if (id > 0) {
      try {
        await MasterOffline.simpanAtauAntre(
          'laundry_hapus_penitipan',
          {'id': id},
          kunci: 'laundry_hapus:$id',
        );
        unawaited(_muatLocalFirst(sembunyiLoading: true));
      } catch (e) {
        setStateIfMounted(() => _semuaData = backup);
        unawaited(_simpanCacheLokal());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppColors.danger,
              content: Text('Gagal menghapus transaksi: $e'),
            ),
          );
        }
      }
    }
  }

  void _bukaStrukLaundry(
    Map<String, dynamic> nota, {
    required bool buktiAmbil,
  }) {
    final items = ((nota['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => {
              'nama': '${e['nama'] ?? 'Pakaian'}',
              'qty': (e['qty'] as num?)?.toInt() ?? 1,
              'harga': 0.0,
            })
        .toList();
    final pemilik = '${nota['namaPemilik'] ?? '-'}'.trim();
    final ghurfah = '${nota['ghurfah'] ?? ''}'.trim();
    final rawBordir = '${nota['nomorBordir'] ?? ''}'.trim();
    final kodeBordir =
        (rawBordir.isEmpty || rawBordir == '-') ? null : rawBordir;
    final pelangganLabel =
        ghurfah.isNotEmpty && ghurfah != '-' ? '$pemilik ($ghurfah)' : pemilik;
    final waktu = buktiAmbil
        ? '${nota['waktuAmbil'] ?? nota['waktuDiubah'] ?? nota['tanggalAmbilAktual'] ?? nota['waktuSimpan'] ?? ''}'
        : '${nota['waktuSimpan'] ?? nota['tanggalSimpan'] ?? ''}';
    final targetAmbil =
        '${nota['waktuEstimasiSelesai'] ?? nota['tanggalAmbilTarget'] ?? ''}'
            .trim();
    final ketAsli = '${nota['keterangan'] ?? ''}'.trim();
    final catatanGabung = [
      if (!buktiAmbil && targetAmbil.isNotEmpty) 'Est. Selesai: $targetAmbil',
      if (ketAsli.isNotEmpty) ketAsli,
    ].join(' | ');
    final rawPetugas = '${nota['petugas'] ?? ''}'.trim();
    final stNorm = normalisasiStatus(nota['status']);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StrukScreen(
          kode: '${nota['nomorNota'] ?? ''}',
          waktu: waktu,
          item: items,
          total: 0,
          metode: 'LAUNDRY PONDOK',
          tersinkron: (_idBaris(nota) > 0),
          modeCetakUlang: true,
          bukaLaciSaatCetak: false,
          tanpaHarga: true,
          pelanggan: pelangganLabel,
          kodeBordir: kodeBordir,
          kasirTransaksi: rawPetugas.isEmpty ? null : rawPetugas,
          statusLabel:
              buktiAmbil ? 'SELESAI (SUDAH DIAMBIL)' : labelStatus(stNorm).toUpperCase(),
          jenisDokumen: buktiAmbil
              ? 'BUKTI PENGAMBILAN LAUNDRY'
              : 'NOTA PENITIPAN LAUNDRY',
          catatanPesanan: catatanGabung.isEmpty ? null : catatanGabung,
        ),
      ),
    );
  }

  Future<void> _tampilkanDetailTransaksi(Map<String, dynamic> row) async {
    final stNorm = normalisasiStatus(row['status']);
    final items = ((row['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.local_laundry_service, color: _warnaCuci),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Detail Laundry — ${row['nomorNota'] ?? '-'}',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
            _badgeStatusWidget(stNorm),
          ],
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.pageBgOf(ctx),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderOf(ctx)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _badgeKategoriPelanggan('${row['kategori'] ?? 'SANTRI'}'),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${row['namaPemilik'] ?? '-'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          if ('${row['nomorBordir'] ?? ''}'.trim().isNotEmpty)
                            Text(
                              'Nomor Bordir: ${row['nomorBordir']}',
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          if ('${row['ghurfah'] ?? ''}'.trim().isNotEmpty)
                            Text(
                              'Ghurfah/Kamar: ${row['ghurfah']}',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          Text(
                            'Cabang: ${row['kodeCabang'] ?? 'LND-01'}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          Text(
                            'Petugas: ${row['petugas'] ?? '-'}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                      const Divider(height: 16),
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          Text('Masuk: ${row['waktuSimpan'] ?? row['tanggalSimpan'] ?? '-'}',
                              style: const TextStyle(fontSize: 12)),
                          Text(
                              'Estimasi Selesai: ${row['waktuEstimasiSelesai'] ?? row['tanggalAmbilTarget'] ?? '-'}',
                              style: const TextStyle(fontSize: 12)),
                          if ('${row['waktuCuci'] ?? ''}'.isNotEmpty)
                            Text('Mulai Cuci: ${row['waktuCuci']}',
                                style: const TextStyle(fontSize: 12)),
                          if ('${row['waktuSetrika'] ?? ''}'.isNotEmpty)
                            Text('Mulai Setrika: ${row['waktuSetrika']}',
                                style: const TextStyle(fontSize: 12)),
                          if ('${row['waktuSiap'] ?? ''}'.isNotEmpty)
                            Text('Siap Ambil: ${row['waktuSiap']}',
                                style: const TextStyle(fontSize: 12)),
                          if ('${row['tanggalAmbilAktual'] ?? ''}'.isNotEmpty)
                            Text('Diambil: ${row['tanggalAmbilAktual']}',
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: _warnaSelesai)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Rincian Pakaian (${row['jumlahItem'] ?? items.length} Potong)',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 6),
                if (items.isEmpty)
                  const Text('Tidak ada rincian potong pakaian.',
                      style: TextStyle(fontSize: 12.5))
                else
                  ...items.map(
                    (it) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(Icons.checkroom_outlined, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${it['nama'] ?? 'Pakaian'}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${it['qty'] ?? 1} ptg',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Ubah Tahapan Proses Cucian:',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final st in const [
                      'ANTRIAN',
                      'PROSES_CUCI',
                      'PROSES_SETRIKA',
                      'SIAP_DIAMBIL',
                      'SUDAH_DIAMBIL',
                    ])
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: st == stNorm
                              ? warnaStatus(st)
                              : warnaStatus(st).withValues(alpha: 0.14),
                          foregroundColor:
                              st == stNorm ? Colors.white : warnaStatus(st),
                        ),
                        onPressed: st == stNorm
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                _ubahStatusOptimistis(
                                  [_idBaris(row)],
                                  st,
                                  cetakBuktiJikaSelesai: st == 'SUDAH_DIAMBIL',
                                );
                              },
                        icon: Icon(
                          st == stNorm
                              ? Icons.check_circle
                              : Icons.arrow_forward_rounded,
                          size: 16,
                        ),
                        label: Text(labelStatus(st)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _bukaStrukLaundry(row, buktiAmbil: stNorm == 'SUDAH_DIAMBIL');
            },
            icon: const Icon(Icons.print_outlined, size: 17),
            label: const Text('Cetak Struk'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  /// Dialog Penerimaan Cucian Cepat (Santri/Pejuang maupun Umum) langsung dari
  /// Dashboard Laundry tanpa harus bolak-balik layar, lengkap cetak struk!
  Future<void> _bukaDialogPenerimaan({required bool modeSantri}) async {
    final hasil = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogPenerimaanLaundry(modeSantri: modeSantri),
    );
    if (hasil == null || !mounted) return;

    setStateIfMounted(() {
      _semuaData.insert(0, hasil);
    });
    unawaited(_simpanCacheLokal());
    _bukaStrukLaundry(hasil, buktiAmbil: false);
    unawaited(_muatLocalFirst(sembunyiLoading: true));
  }

  Widget _kartuKpiTahapan({
    required String judul,
    required int angka,
    required String subjudul,
    required Color warna,
    required bool terpilih,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              warna,
              warna.withValues(alpha: 0.86),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: terpilih ? Colors.white : Colors.transparent,
            width: terpilih ? 2.5 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: warna.withValues(alpha: terpilih ? 0.42 : 0.22),
              blurRadius: terpilih ? 12 : 7,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    judul,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                if (terpilih)
                  const Icon(Icons.filter_alt, color: Colors.white, size: 15),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              NumberFormat.decimalPattern('id_ID').format(angka),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 27,
                fontWeight: FontWeight.w900,
                height: 1.05,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subjudul,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _badgeKategoriPelanggan(String rawKategori) {
    final kat = rawKategori.trim().toUpperCase();
    Color bg;
    String teks;
    if (kat.contains('SANTRI')) {
      bg = const Color(0xFF0284C7);
      teks = 'SANTRI';
    } else if (kat.contains('PEJUANG') ||
        kat.contains('ASATIDZ') ||
        kat.contains('PEGAWAI')) {
      bg = const Color(0xFF7C3AED);
      teks = 'PEJUANG';
    } else {
      bg = const Color(0xFF64748B);
      teks = 'UMUM';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        teks,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  Widget _badgeStatusWidget(String statusNorm) {
    final norm = normalisasiStatus(statusNorm);
    final warna = warnaStatus(norm);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: warna,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        labelStatus(norm),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kpi = _hitungKpiOptimistis();
    final tersaring = _daftarTersaring;
    final tampil = tersaring.take(_batasTampil).toList();
    final semuaTampilTercentang = tampil.isNotEmpty &&
        tampil.every((r) => _terpilihIds.contains(_idBaris(r)));

    final ghurfahAktif = <String, int>{};
    for (final r in _semuaData) {
      if (normalisasiStatus(r['status']) == 'SUDAH_DIAMBIL') continue;
      final g = '${r['ghurfah'] ?? ''}'.trim();
      if (g.isEmpty) continue;
      ghurfahAktif[g] = (ghurfahAktif[g] ?? 0) + 1;
    }

    return AppShell(
      menuAktif: MenuEBisnis.dashboardLaundry,
      judul: 'Transaksi Laundry',
      subjudul:
          'Daftar Cucian, Tahapan Proses (Antrean - Cuci - Setrika - Siap Ambil - Selesai) & Operasional Harian Cabang',
      aksiHeader: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0284C7),
              foregroundColor: Colors.white,
            ),
            onPressed: () => _bukaDialogPenerimaan(modeSantri: true),
            icon: const Icon(Icons.add_circle_outline, size: 18),
            label: const Text('Penerimaan Santri / Pejuang (Drop-off)'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A),
              foregroundColor: Colors.white,
            ),
            onPressed: () => _bukaDialogPenerimaan(modeSantri: false),
            icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
            label: const Text('Penerimaan Umum'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              await LaundryPengambilanDialog.tampilkan(context);
              if (mounted) _muatLocalFirst(sembunyiLoading: true);
            },
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: const Text('Pengambilan Baju (Out)'),
          ),
          IconButton(
            tooltip: 'Segarkan Data Laundry',
            onPressed: () => _muatLocalFirst(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modeOffline)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: AppColors.warning.withValues(alpha: 0.35)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.cloud_off_outlined,
                      size: 17, color: _warnaAntrean),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Mode Lokal Aktif: Perubahan tahapan cucian langsung tersimpan di perangkat dan disinkronkan otomatis saat jaringan terhubung.',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

          // 6 KARTU KPI TAHAPAN PROSES (Paritas AB Laundry)
          LayoutBuilder(
            builder: (context, constraints) {
              final lebar = constraints.maxWidth;
              final kolom = lebar >= 1150
                  ? 6
                  : lebar >= 760
                      ? 3
                      : 2;
              return GridView.count(
                crossAxisCount: kolom,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: kolom == 6
                    ? 1.55
                    : (lebar < 420 ? 1.42 : 1.85),
                children: [
                  _kartuKpiTahapan(
                    judul: 'TOTAL TRANSAKSI',
                    angka: kpi['total'] ?? 0,
                    subjudul: 'Seluruh transaksi aktif',
                    warna: _warnaTotal,
                    terpilih: _filterStatus == 'SEMUA',
                    onTap: () => setState(() => _filterStatus = 'SEMUA'),
                  ),
                  _kartuKpiTahapan(
                    judul: 'ANTREAN',
                    angka: kpi['antrean'] ?? 0,
                    subjudul: 'Menunggu diproses',
                    warna: _warnaAntrean,
                    terpilih: _filterStatus == 'ANTRIAN',
                    onTap: () => setState(() => _filterStatus = 'ANTRIAN'),
                  ),
                  _kartuKpiTahapan(
                    judul: 'PROSES CUCI',
                    angka: kpi['cuci'] ?? 0,
                    subjudul: 'Sedang dicuci',
                    warna: _warnaCuci,
                    terpilih: _filterStatus == 'PROSES_CUCI',
                    onTap: () => setState(() => _filterStatus = 'PROSES_CUCI'),
                  ),
                  _kartuKpiTahapan(
                    judul: 'PROSES SETRIKA',
                    angka: kpi['setrika'] ?? 0,
                    subjudul: 'Sedang dirapikan',
                    warna: _warnaSetrika,
                    terpilih: _filterStatus == 'PROSES_SETRIKA',
                    onTap: () =>
                        setState(() => _filterStatus = 'PROSES_SETRIKA'),
                  ),
                  _kartuKpiTahapan(
                    judul: 'SIAP DIAMBIL',
                    angka: kpi['siap'] ?? 0,
                    subjudul: 'Menunggu pelanggan',
                    warna: _warnaSiap,
                    terpilih: _filterStatus == 'SIAP_DIAMBIL',
                    onTap: () => setState(() => _filterStatus = 'SIAP_DIAMBIL'),
                  ),
                  _kartuKpiTahapan(
                    judul: 'SELESAI',
                    angka: kpi['selesai'] ?? 0,
                    subjudul: 'Sudah diambil',
                    warna: _warnaSelesai,
                    terpilih: _filterStatus == 'SUDAH_DIAMBIL',
                    onTap: () =>
                        setState(() => _filterStatus = 'SUDAH_DIAMBIL'),
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 14),

          // PANEL FILTER STATUS CUCIAN & PETUNJUK (Paritas AB Laundry)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.cardBgOf(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.borderOf(context)),
            ),
            child: LayoutBuilder(
              builder: (context, c) {
                final sempit = c.maxWidth < 720;
                final filterDropdown = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Filter Status Cucian',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      value: _filterStatus,
                      isDense: true,
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(
                            value: 'SEMUA', child: Text('Semua Status')),
                        DropdownMenuItem(
                            value: 'ANTRIAN',
                            child: Text('Antrean (Baru Datang)')),
                        DropdownMenuItem(
                            value: 'PROSES_CUCI', child: Text('Proses Cuci')),
                        DropdownMenuItem(
                            value: 'PROSES_SETRIKA',
                            child: Text('Proses Setrika')),
                        DropdownMenuItem(
                            value: 'SIAP_DIAMBIL', child: Text('Siap Diambil')),
                        DropdownMenuItem(
                            value: 'SUDAH_DIAMBIL',
                            child: Text('Selesai (Sudah Diambil)')),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() => _filterStatus = v);
                      },
                    ),
                  ],
                );

                final kotakPetunjuk = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Petunjuk',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.pageBgOf(context),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.borderOf(context)),
                      ),
                      child: RichText(
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textPrimaryOf(context),
                          ),
                          children: const [
                            TextSpan(text: 'Gunakan '),
                            TextSpan(
                              text: 'pencarian tabel',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0284C7),
                              ),
                            ),
                            TextSpan(text: ' atau '),
                            TextSpan(
                              text: 'pilih kartu/status cucian',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFDC2626),
                              ),
                            ),
                            TextSpan(
                                text:
                                    ' untuk menyaring daftar transaksi. Centang beberapa transaksi untuk mengubah tahapan statusnya sekaligus.'),
                          ],
                        ),
                      ),
                    ),
                  ],
                );

                if (sempit) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      filterDropdown,
                      const SizedBox(height: 10),
                      kotakPetunjuk,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 4, child: filterDropdown),
                    const SizedBox(width: 16),
                    Expanded(flex: 6, child: kotakPetunjuk),
                  ],
                );
              },
            ),
          ),

          if (ghurfahAktif.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: const Text('Semua Ghurfah',
                          style: TextStyle(fontSize: 11.5)),
                      selected: _filterGhurfah.isEmpty,
                      onSelected: (_) => setState(() => _filterGhurfah = ''),
                    ),
                  ),
                  ...ghurfahAktif.entries.map(
                    (e) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text('${e.key} (${e.value})',
                            style: const TextStyle(fontSize: 11.5)),
                        selected: _filterGhurfah == e.key,
                        onSelected: (_) => setState(() {
                          _filterGhurfah = _filterGhurfah == e.key ? '' : e.key;
                        }),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // ACTION BAR MASSAL KETIKA CHECKBOX DICENTANG
          if (_terpilihIds.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E3A5F),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${_terpilihIds.length} Transaksi Dipilih:',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _warnaAntrean,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _ubahStatusOptimistis(
                        _terpilihIds.toList(), 'ANTRIAN'),
                    icon: const Icon(Icons.schedule, size: 16),
                    label: const Text('Ke Antrean'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _warnaCuci,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _ubahStatusOptimistis(
                        _terpilihIds.toList(), 'PROSES_CUCI'),
                    icon: const Icon(Icons.water_drop_outlined, size: 16),
                    label: const Text('Ke Proses Cuci'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _warnaSetrika,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _ubahStatusOptimistis(
                        _terpilihIds.toList(), 'PROSES_SETRIKA'),
                    icon: const Icon(Icons.iron_outlined, size: 16),
                    label: const Text('Ke Proses Setrika'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _warnaSiap,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _ubahStatusOptimistis(
                        _terpilihIds.toList(), 'SIAP_DIAMBIL'),
                    icon: const Icon(Icons.inventory_2_outlined, size: 16),
                    label: const Text('Ke Siap Diambil'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _warnaSelesai,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _ubahStatusOptimistis(
                        _terpilihIds.toList(), 'SUDAH_DIAMBIL'),
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text('Ke Selesai (Diambil)'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _terpilihIds.clear()),
                    child: const Text(
                      'Batalkan Pilihan',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),

          // TABEL RIWAYAT LAUNDRY CABANG ANDA (Paritas AB Laundry)
          Container(
            decoration: BoxDecoration(
              color: AppColors.cardBgOf(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header Navy khas AB Laundry
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1D4E89),
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(11)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.list_alt, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Riwayat Laundry Cabang Anda (${tersaring.length} transaksi)',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Baris Tampilkan N data + Cari Transaksi
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Tampilkan ',
                              style: TextStyle(fontSize: 12.5)),
                          DropdownButton<int>(
                            value: _batasTampil,
                            isDense: true,
                            items: const [
                              DropdownMenuItem(value: 25, child: Text('25')),
                              DropdownMenuItem(value: 50, child: Text('50')),
                              DropdownMenuItem(value: 100, child: Text('100')),
                              DropdownMenuItem(value: 250, child: Text('250')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _batasTampil = v);
                            },
                          ),
                          const Text(' data', style: TextStyle(fontSize: 12.5)),
                        ],
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 340),
                        child: TextField(
                          controller: _cariCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText:
                                'Cari transaksi (Kode, Nama, Nomor Bordir, Ghurfah)...',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: _cariCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 16),
                                    onPressed: () {
                                      _cariCtrl.clear();
                                      setState(() {});
                                    },
                                  )
                                : null,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const Divider(height: 1),

                if (_memuat)
                  const Padding(
                    padding: EdgeInsets.all(36),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_galat != null && _semuaData.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(28),
                    child: Center(
                      child: Text(
                        _galat!,
                        style: const TextStyle(color: AppColors.danger),
                      ),
                    ),
                  )
                else if (tampil.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(36),
                    child: Center(
                      child: Text(
                        'Belum ada transaksi laundry untuk filter ini.',
                        style: TextStyle(
                            color: AppColors.textSecondaryOf(context)),
                      ),
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 1040),
                      child: DataTable(
                        headingRowHeight: 44,
                        dataRowMinHeight: 58,
                        dataRowMaxHeight: 82,
                        columnSpacing: 18,
                        horizontalMargin: 14,
                        columns: [
                          DataColumn(
                            label: Checkbox(
                              value: semuaTampilTercentang,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    for (final r in tampil) {
                                      _terpilihIds.add(_idBaris(r));
                                    }
                                  } else {
                                    for (final r in tampil) {
                                      _terpilihIds.remove(_idBaris(r));
                                    }
                                  }
                                });
                              },
                            ),
                          ),
                          const DataColumn(
                            label: Text('Kode',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const DataColumn(
                            label: Text('Cabang',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const DataColumn(
                            label: Text('Pelanggan',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const DataColumn(
                            label: Text('Masuk',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const DataColumn(
                            label: Text('Selesai (Est)',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const DataColumn(
                            label: Text('Status Cucian',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const DataColumn(
                            label: Text('Aksi',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        ],
                        rows: tampil.map((row) {
                          final id = _idBaris(row);
                          final dicentang = _terpilihIds.contains(id);
                          final stNorm = normalisasiStatus(row['status']);
                          final nextStage = tahapBerikutnya(stNorm);
                          final bordir = '${row['nomorBordir'] ?? ''}'.trim();
                          final ghurfah = '${row['ghurfah'] ?? ''}'.trim();
                          final jmlPotong =
                              (row['jumlahItem'] as num?)?.toInt() ?? 0;

                          return DataRow(
                            selected: dicentang,
                            cells: [
                              DataCell(
                                Checkbox(
                                  value: dicentang,
                                  onChanged: (v) {
                                    setState(() {
                                      if (v == true) {
                                        _terpilihIds.add(id);
                                      } else {
                                        _terpilihIds.remove(id);
                                      }
                                    });
                                  },
                                ),
                              ),
                              DataCell(
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${row['nomorNota'] ?? '-'}',
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                      ),
                                    ),
                                    Text(
                                      '$jmlPotong potong',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color:
                                            AppColors.textSecondaryOf(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              DataCell(
                                Text(
                                  '${row['kodeCabang'] ?? 'LND-01'}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0284C7),
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                              DataCell(
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _badgeKategoriPelanggan(
                                              '${row['kategori'] ?? 'SANTRI'}'),
                                          const SizedBox(width: 6),
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 220),
                                            child: Text(
                                              '${row['namaPemilik'] ?? '-'}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (bordir.isNotEmpty && bordir != '-')
                                        Text(
                                          'Nomor Bordir: $bordir',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondaryOf(
                                                context),
                                          ),
                                        ),
                                      if (ghurfah.isNotEmpty && ghurfah != '-')
                                        Text(
                                          '($ghurfah)',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondaryOf(
                                                context),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                Text(
                                  '${row['waktuSimpan'] ?? row['tanggalSimpan'] ?? '-'}',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                              DataCell(
                                Text(
                                  '${row['waktuEstimasiSelesai'] ?? row['tanggalAmbilTarget'] ?? '-'}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: row['terlambatSla'] == true &&
                                            stNorm != 'SUDAH_DIAMBIL'
                                        ? AppColors.danger
                                        : null,
                                    fontWeight: row['terlambatSla'] == true &&
                                            stNorm != 'SUDAH_DIAMBIL'
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              DataCell(
                                PopupMenuButton<String>(
                                  tooltip: 'Klik untuk ubah tahapan cucian',
                                  onSelected: (baru) => _ubahStatusOptimistis(
                                    [id],
                                    baru,
                                    cetakBuktiJikaSelesai:
                                        baru == 'SUDAH_DIAMBIL',
                                  ),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'ANTRIAN',
                                      child: Text('1. Antrean (Baru Datang)'),
                                    ),
                                    PopupMenuItem(
                                      value: 'PROSES_CUCI',
                                      child: Text('2. Proses Cuci'),
                                    ),
                                    PopupMenuItem(
                                      value: 'PROSES_SETRIKA',
                                      child: Text('3. Proses Setrika'),
                                    ),
                                    PopupMenuItem(
                                      value: 'SIAP_DIAMBIL',
                                      child: Text('4. Siap Diambil'),
                                    ),
                                    PopupMenuItem(
                                      value: 'SUDAH_DIAMBIL',
                                      child: Text('5. Selesai (Sudah Diambil)'),
                                    ),
                                  ],
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _badgeStatusWidget(stNorm),
                                      const SizedBox(width: 4),
                                      const Icon(Icons.arrow_drop_down,
                                          size: 18),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (nextStage != null) ...[
                                      FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          backgroundColor:
                                              warnaStatus(nextStage),
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 9, vertical: 6),
                                          minimumSize: const Size(0, 30),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        onPressed: () => _ubahStatusOptimistis(
                                          [id],
                                          nextStage,
                                          cetakBuktiJikaSelesai:
                                              nextStage == 'SUDAH_DIAMBIL',
                                        ),
                                        icon: const Icon(
                                            Icons.skip_next_rounded,
                                            size: 15),
                                        label: Text(
                                          labelAksiBerikutnya(stNorm),
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                    ],
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFF0284C7),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                        minimumSize: const Size(0, 30),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () =>
                                          _tampilkanDetailTransaksi(row),
                                      icon: const Icon(Icons.visibility,
                                          size: 14),
                                      label: const Text('Detail',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                    const SizedBox(width: 5),
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFF16A34A),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                        minimumSize: const Size(0, 30),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () => _bukaStrukLaundry(
                                        row,
                                        buktiAmbil: stNorm == 'SUDAH_DIAMBIL',
                                      ),
                                      icon: const Icon(Icons.receipt_long,
                                          size: 14),
                                      label: const Text('Struk',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                    const SizedBox(width: 5),
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFDC2626),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                        minimumSize: const Size(0, 30),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () => _konfirmasiHapus(row),
                                      icon: const Icon(Icons.delete_outline,
                                          size: 14),
                                      label: const Text('Hapus',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialog Penerimaan Cucian (Santri/Pejuang Drop-off maupun Penerimaan Umum)
/// lengkap dengan pencarian instan Nomor Bordir / Nama Santri / Pejuang dan
/// katalog pakaian laundry cepat (1-klik tambah potong).
class _DialogPenerimaanLaundry extends StatefulWidget {
  final bool modeSantri;
  const _DialogPenerimaanLaundry({required this.modeSantri});

  @override
  State<_DialogPenerimaanLaundry> createState() =>
      _DialogPenerimaanLaundryState();
}

class _DialogPenerimaanLaundryState extends State<_DialogPenerimaanLaundry> {
  static const List<String> _jenisPakaianStandar = <String>[
    'Gamis / Jubah',
    'Koko / Kemeja',
    'Kaos / Oblong',
    'Celana Panjang',
    'Celana Pendek',
    'Sarung',
    'Sajadah / Sorban',
    'Kerudung / Khimar',
    'Rok / Kulot',
    'Jaket / Sweater',
    'Handuk',
    'Sprei / Sarung Bantal',
    'Selimut',
    'Seragam Sekolah',
  ];

  final TextEditingController _cariMemberCtrl = TextEditingController();
  final TextEditingController _namaUmumCtrl = TextEditingController();
  final TextEditingController _bordirCtrl = TextEditingController();
  final TextEditingController _ghurfahCtrl = TextEditingController();
  final TextEditingController _catatanCtrl = TextEditingController();
  final TextEditingController _itemBaruCtrl = TextEditingController();

  List<Map<String, dynamic>> _hasilMember = <Map<String, dynamic>>[];
  Map<String, dynamic>? _memberTerpilih;
  String _kategoriPelanggan = 'SANTRI';
  bool _mencariMember = false;
  bool _menyimpan = false;
  Timer? _debounce;

  final Map<String, int> _pakaianQty = <String, int>{};
  List<String> _daftarJenisPakaian = List<String>.from(_jenisPakaianStandar);

  @override
  void initState() {
    super.initState();
    _kategoriPelanggan = widget.modeSantri ? 'SANTRI' : 'UMUM';
    _muatKatalogPakaianToko();
    if (widget.modeSantri) {
      _cariMember('');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cariMemberCtrl.dispose();
    _namaUmumCtrl.dispose();
    _bordirCtrl.dispose();
    _ghurfahCtrl.dispose();
    _catatanCtrl.dispose();
    _itemBaruCtrl.dispose();
    super.dispose();
  }

  Future<void> _muatKatalogPakaianToko() async {
    try {
      final res = await ApiClient.instance.aksi('katalog', const {});
      final prods = ((res['produk'] as List?) ?? const [])
          .whereType<Map>()
          .map((p) => '${p['nama'] ?? ''}'.trim())
          .where((n) => n.isNotEmpty)
          .toList();
      if (prods.isNotEmpty && mounted && Sesi.instance.unitLaundry) {
        final unik = <String>{...prods, ..._jenisPakaianStandar};
        setState(() => _daftarJenisPakaian = unik.toList());
      }
    } catch (_) {}
  }

  Future<void> _cariMember(String q) async {
    setStateIfMounted(() => _mencariMember = true);
    final bersih = q.trim();
    try {
      Map<String, dynamic> res;
      if (bersih.isEmpty) {
        res = await ApiClient.instance.aksi('anggota_transaksi_terbaru', {
          if (Sesi.instance.idTokoTerpilih != null)
            'id_toko': Sesi.instance.idTokoTerpilih,
          'limit': 20,
        });
      } else {
        res = await ApiClient.instance.aksi('cari_member', {
          'keyword': bersih,
          'q': bersih,
          if (Sesi.instance.idTokoTerpilih != null)
            'id_toko': Sesi.instance.idTokoTerpilih,
          'limit': 40,
        });
      }
      final raw =
          (res['member'] ?? res['data'] ?? res['members'] ?? res['anggota'])
              as List?;
      var list = (raw ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (list.isEmpty && bersih.isEmpty) {
        final cacheAwal =
            await CoreDb.instance.cariAnggotaCache('', limit: 25);
        list = cacheAwal
            .map((b) => <String, dynamic>{
                  'id': b['id'],
                  'nama': b['nama'],
                  'kode': b['kode'],
                  'kodeIdentitas': b['kode_identitas'],
                  'nomorBordir': b['nomor_bordir'],
                  'ghurfah': b['ghurfah'],
                  'tipeNama': b['tipe_nama'],
                  'jenisNama': b['jenis_nama'],
                  'unit': b['unit'],
                })
            .toList();
      }
      setStateIfMounted(() {
        _hasilMember = list;
        _mencariMember = false;
      });
    } catch (_) {
      try {
        final cache =
            await CoreDb.instance.cariAnggotaCache(bersih, limit: 30);
        final listCache = cache
            .map((b) => <String, dynamic>{
                  'id': b['id'],
                  'nama': b['nama'],
                  'kode': b['kode'],
                  'kodeIdentitas': b['kode_identitas'],
                  'nomorBordir': b['nomor_bordir'],
                  'ghurfah': b['ghurfah'],
                  'tipeNama': b['tipe_nama'],
                  'jenisNama': b['jenis_nama'],
                  'unit': b['unit'],
                })
            .toList();
        setStateIfMounted(() {
          _hasilMember = listCache;
          _mencariMember = false;
        });
      } catch (_) {
        setStateIfMounted(() => _mencariMember = false);
      }
    }
  }

  void _pilihMember(Map<String, dynamic> m) {
    final nama = '${m['nama'] ?? ''}'.trim();
    final bordirAsli = [
      '${m['nomorBordir'] ?? ''}'.trim(),
      '${m['nomorIndukSantri'] ?? ''}'.trim(),
      '${m['nomor_bordir'] ?? ''}'.trim(),
    ].firstWhere((s) => s.isNotEmpty && s != '-', orElse: () => '');
    final kodeFallback =
        '${m['nis'] ?? m['kodePegawai'] ?? m['kode'] ?? ''}'.trim();
    final kode = bordirAsli.isNotEmpty ? bordirAsli : kodeFallback;
    final ghurfah = '${m['ghurfah'] ?? m['asrama'] ?? ''}'.trim();
    final tipe =
        '${m['tipeNama'] ?? m['kategoriNama'] ?? m['tipe'] ?? m['jenisNama'] ?? m['jenis'] ?? ''}'
            .toUpperCase();
    setState(() {
      _memberTerpilih = m;
      _namaUmumCtrl.text = nama;
      _bordirCtrl.text = kode;
      if (ghurfah.isNotEmpty) _ghurfahCtrl.text = ghurfah;
      if (tipe.contains('PEJUANG') ||
          tipe.contains('PEGAWAI') ||
          tipe.contains('GURU')) {
        _kategoriPelanggan = 'PEJUANG';
      } else {
        _kategoriPelanggan = 'SANTRI';
      }
    });
  }

  int get _totalPotong =>
      _pakaianQty.values.fold<int>(0, (sum, q) => sum + (q > 0 ? q : 0));

  Future<void> _simpanPenerimaan() async {
    if (_menyimpan) return;
    final nama = _namaUmumCtrl.text.trim();
    if (nama.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih Santri/Pejuang atau isi Nama Pelanggan dulu.'),
        ),
      );
      return;
    }
    final items = _pakaianQty.entries
        .where((e) => e.value > 0)
        .map((e) => {
              'nama': e.key,
              'jumlah': e.value,
              'qty': e.value,
              'harga': 0,
            })
        .toList();
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih minimal 1 jenis pakaian yang diterima.'),
        ),
      );
      return;
    }

    setState(() => _menyimpan = true);
    final sekarang = DateTime.now();
    final kunciMutasi =
        'laundry_masuk:${sekarang.microsecondsSinceEpoch}';
    final nomorNotaCadangan =
        'LND-${DateFormat('yyMMdd-HHmmss').format(sekarang)}-${(sekarang.microsecond % 900) + 100}';
    final estSelesai = sekarang.add(
      Duration(days: Sesi.instance.laundryBatasAmbilHari.clamp(1, 14)),
    );
    final payload = <String, dynamic>{
      if (_memberTerpilih != null && _memberTerpilih!['id'] != null)
        'memberId': (_memberTerpilih!['id'] as num).toInt(),
      'namaPemilik': nama,
      'kategori': _kategoriPelanggan,
      'nomorBordir': _bordirCtrl.text.trim(),
      'ghurfah': _ghurfahCtrl.text.trim(),
      'keterangan': _catatanCtrl.text.trim(),
      if (Sesi.instance.tokoId != null) 'tokoId': Sesi.instance.tokoId,
      'items': items,
    };

    try {
      final res = await MasterOffline.simpanAtauAntre(
        'laundry_simpan_penitipan',
        payload,
        kunci: kunciMutasi,
      );
      final detailServer = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : null;
      final nomorNotaFinal =
          '${res['nomorNota'] ?? detailServer?['nomorNota'] ?? ''}'.trim();
      final hasilRow = detailServer ??
          <String, dynamic>{
            'id': MasterOffline.idSementaraBaru(),
            'nomorNota':
                nomorNotaFinal.isNotEmpty ? nomorNotaFinal : nomorNotaCadangan,
            'kodeCabang': Sesi.instance.tokoNama.isNotEmpty
                ? Sesi.instance.tokoNama
                : 'LND-01',
            'namaPemilik': nama,
            'kategori': _kategoriPelanggan,
            'nomorBordir': _bordirCtrl.text.trim(),
            'ghurfah': _ghurfahCtrl.text.trim(),
            'petugas': Sesi.instance.labelKasirAktif,
            'jumlahItem': _totalPotong,
            'waktuSimpan': DateFormat('dd-MM-yyyy HH:mm').format(sekarang),
            'tanggalSimpan': DateFormat('dd-MM-yyyy').format(sekarang),
            'tanggalAmbilTarget': DateFormat('dd-MM-yyyy').format(estSelesai),
            'waktuEstimasiSelesai':
                '${DateFormat('dd-MM-yyyy').format(estSelesai)} 20:00',
            'status': 'ANTRIAN',
            'statusLabel': 'Antrean',
            'keterangan': _catatanCtrl.text.trim(),
            'items': items,
          };
      if (!mounted) return;
      Navigator.pop(context, hasilRow);
    } catch (e) {
      if (!mounted) return;
      setState(() => _menyimpan = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.danger,
          content: Text('Gagal menyimpan penerimaan laundry: $e'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMobileDialog = MediaQuery.sizeOf(context).width < 600;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: isMobileDialog ? 12 : 40,
        vertical: 16,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    widget.modeSantri
                        ? Icons.school_outlined
                        : Icons.person_add_alt_1_outlined,
                    color: widget.modeSantri
                        ? const Color(0xFF0284C7)
                        : const Color(0xFF16A34A),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.modeSantri
                          ? 'Penerimaan Cucian Santri / Pejuang (Drop-off)'
                          : 'Penerimaan Cucian Umum',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Divider(height: 16),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.modeSantri) ...[
                        TextField(
                          controller: _cariMemberCtrl,
                          autofocus: true,
                          onChanged: (v) {
                            _debounce?.cancel();
                            _debounce = Timer(
                              const Duration(milliseconds: 250),
                              () => _cariMember(v),
                            );
                          },
                          decoration: InputDecoration(
                            labelText:
                                'Cari Santri / Pejuang (Ketik Nomor Bordir, NIS, atau Nama)',
                            prefixIcon: _mencariMember
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                  )
                                : const Icon(Icons.person_search_outlined),
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        if (_hasilMember.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            constraints: const BoxConstraints(maxHeight: 140),
                            decoration: BoxDecoration(
                              border:
                                  Border.all(color: AppColors.borderOf(context)),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: _hasilMember.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final m = _hasilMember[i];
                                final dipilih = _memberTerpilih != null &&
                                    _memberTerpilih!['id'] == m['id'];
                                final kode =
                                    '${m['kode'] ?? m['nomorIndukSantri'] ?? ''}'
                                        .trim();
                                return ListTile(
                                  dense: true,
                                  selected: dipilih,
                                  leading: const Icon(Icons.person_outline,
                                      size: 18),
                                  title: Text(
                                    '${m['nama'] ?? '-'}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13),
                                  ),
                                  subtitle: kode.isEmpty
                                      ? null
                                      : Text('Kode / Bordir: $kode',
                                          style: const TextStyle(fontSize: 11)),
                                  trailing: dipilih
                                      ? const Icon(Icons.check_circle,
                                          color: Color(0xFF16A34A), size: 18)
                                      : null,
                                  onTap: () => _pilihMember(m),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                      ],

                      // Baris Identitas Pelanggan, Kategori, Nomor Bordir, Ghurfah
                      if (isMobileDialog) ...[
                        TextField(
                          controller: _namaUmumCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Nama Pelanggan / Santri *',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: _kategoriPelanggan,
                          isDense: true,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Kategori',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'SANTRI', child: Text('SANTRI')),
                            DropdownMenuItem(
                                value: 'PEJUANG', child: Text('PEJUANG')),
                            DropdownMenuItem(
                                value: 'UMUM', child: Text('UMUM')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _kategoriPelanggan = v);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _bordirCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Nomor Bordir',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _ghurfahCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Ghurfah / Kamar',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _catatanCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Catatan Cucian',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: TextField(
                                controller: _namaUmumCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Nama Pelanggan / Santri *',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: DropdownButtonFormField<String>(
                                value: _kategoriPelanggan,
                                isDense: true,
                                decoration: const InputDecoration(
                                  labelText: 'Kategori',
                                  border: OutlineInputBorder(),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'SANTRI', child: Text('SANTRI')),
                                  DropdownMenuItem(
                                      value: 'PEJUANG', child: Text('PEJUANG')),
                                  DropdownMenuItem(
                                      value: 'UMUM', child: Text('UMUM')),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _kategoriPelanggan = v);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _bordirCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Nomor Bordir (opsional)',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _ghurfahCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Ghurfah / Kamar (opsional)',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _catatanCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Catatan Cucian',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],

                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Pilih Jenis & Jumlah Pakaian (Total: $_totalPotong potong)',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                          SizedBox(
                            width: isMobileDialog ? double.infinity : 220,
                            child: TextField(
                              controller: _itemBaruCtrl,
                              onSubmitted: (v) {
                                final t = v.trim();
                                if (t.isEmpty) return;
                                setState(() {
                                  if (!_daftarJenisPakaian.contains(t)) {
                                    _daftarJenisPakaian.insert(0, t);
                                  }
                                  _pakaianQty[t] = (_pakaianQty[t] ?? 0) + 1;
                                  _itemBaruCtrl.clear();
                                });
                              },
                              decoration: InputDecoration(
                                hintText: '+ Tambah pakaian lain...',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _daftarJenisPakaian.map((namaItem) {
                          final qty = _pakaianQty[namaItem] ?? 0;
                          final aktif = qty > 0;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: aktif
                                  ? const Color(0xFF0284C7)
                                      .withValues(alpha: 0.11)
                                  : AppColors.pageBgOf(context),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: aktif
                                    ? const Color(0xFF0284C7)
                                    : AppColors.borderOf(context),
                                width: aktif ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  onTap: () => setState(() {
                                    _pakaianQty[namaItem] = qty + 1;
                                  }),
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Text(
                                      namaItem,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: aktif
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                                if (aktif) ...[
                                  InkWell(
                                    onTap: () => setState(() {
                                      if (qty <= 1) {
                                        _pakaianQty.remove(namaItem);
                                      } else {
                                        _pakaianQty[namaItem] = qty - 1;
                                      }
                                    }),
                                    child: const Icon(
                                        Icons.remove_circle_outline,
                                        size: 18,
                                        color: AppColors.danger),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6),
                                    child: Text(
                                      '$qty',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        color: Color(0xFF0284C7),
                                      ),
                                    ),
                                  ),
                                ],
                                InkWell(
                                  onTap: () => setState(() {
                                    _pakaianQty[namaItem] = qty + 1;
                                  }),
                                  child: const Icon(
                                    Icons.add_circle_outline,
                                    size: 18,
                                    color: Color(0xFF0284C7),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _menyimpan ? null : () => Navigator.pop(context),
                    child: const Text('Batal'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _menyimpan ? null : _simpanPenerimaan,
                    icon: _menyimpan
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.print_outlined, size: 18),
                    label: Text(
                      'Simpan ke Antrean & Cetak Nota ($_totalPotong ptg)',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
