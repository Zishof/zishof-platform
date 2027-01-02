import 'dart:convert';

import 'package:core_db/core_db.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../app_variant.dart';
import '../../services/master_offline.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/indikator_sinkron_master.dart';
import '../../widgets/jejak_galat.dart';
import '../../widgets/proses_simpan_master.dart';
import '../../widgets/safe_state.dart';

final _rpDapur =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
final _fmtAngka = NumberFormat.decimalPattern('id_ID');

/// Ruang Kerja Terpadu **Dapur & Catering Pondok (100% Local-First / Offline-First POS)**
/// yang terhubung 1-ke-1 dengan skema `public.dapur_*` Web AIS Dapur & Purchasing.
///
/// Seluruh data operasional disimpan penuh dalam SQLite perangkat (`MasterOffline.objekDenganCache`
/// + `CoreDb.instance.simpanCacheReferensi`), dan setiap pencatatan ditulis ke `outbox_master`
/// (`prosesSimpanMaster`) sekaligus diperbarui optimistis di memori & cache lokal (`0 ms`),
/// sehingga staf Dapur & Catering tetap dapat bekerja normal saat internet padam dan otomatis
/// menyinkronkan antrean ke server begitu koneksi kembali!
///
/// Mencakup 6 Tab terstruktur (13 fitur lengkap permintaan Pak Fikri Rizky Pratama):
/// - **Tab 0 — Ringkasan & Porsi Harian**: Info porsi harian Pejuang Non-Mabit/Mabit & Santri SMP/SMA + serapan RAB.
/// - **Tab 1 — Pesanan Divisi & Kegiatan Pondok**: Pesanan konsumsi divisi + Info Kegiatan Pondok & Request Menu.
/// - **Tab 2 — Jadwal Menu 3x & Daftar Hadir Makan**: Jadwal Pagi/Siang/Malam/Snack + Presensi makan lokal-first.
/// - **Tab 3 — Master Menu (Protein/Karbo/Serat) & Resep**: Kategori gizi, master menu, dan komposisi takaran resep per porsi.
/// - **Tab 4 — Stok Bahan, PO Purchasing & Pembelian**: 74 Bahan Produksi (Sayuran & Sembako RAB), Pemakaian Masak,
///   **Pengajuan PO Catering ke Purchasing** (`DRAFT -> DIAJUKAN_PURCHASING -> DISETUJUI_PURCHASING -> DITERIMA_DAPUR`),
///   dan Database Pembelian Bahan Produksi.
/// - **Tab 5 — SO Harian/Pekanan/Bulanan & Aset Alat Dapur**: Stok Opname berkala (Harian, Pekanan, Bulanan)
///   + Inventory Aset Alat Dapur.
class DapurCateringScreen extends StatefulWidget {
  final int tabAwal;
  const DapurCateringScreen({super.key, this.tabAwal = 0});

  @override
  State<DapurCateringScreen> createState() => _DapurCateringScreenState();
}

class _DapurCateringScreenState extends State<DapurCateringScreen>
    with SingleTickerProviderStateMixin, JejakGalat {
  late final TabController _tab;

  bool _memuat = true;
  bool _modeOfflineCache = false;
  String? _error;

  Map<String, dynamic> _ringkasan = {};
  List<Map<String, dynamic>> _porsiTarget = [];
  List<Map<String, dynamic>> _kategoriGizi = [];
  List<Map<String, dynamic>> _waktuMakan = [];
  List<Map<String, dynamic>> _bahanStok = [];
  List<Map<String, dynamic>> _menuList = [];
  List<Map<String, dynamic>> _jadwalMenu = [];
  List<Map<String, dynamic>> _kehadiranMakan = [];
  List<Map<String, dynamic>> _pesananDivisi = [];
  List<Map<String, dynamic>> _kegiatanPondok = [];
  List<Map<String, dynamic>> _asetDapur = [];
  List<Map<String, dynamic>> _pembelianList = [];
  List<Map<String, dynamic>> _pemakaianList = [];
  List<Map<String, dynamic>> _poPurchasingList = [];
  List<Map<String, dynamic>> _soList = [];

  final TextEditingController _cariBahanCtrl = TextEditingController();
  final TextEditingController _cariMenuCtrl = TextEditingController();
  String _filterKategoriBahan = 'SEMUA';
  String _filterKategoriMenu = 'SEMUA';
  String _filterJenisSo = 'SEMUA';

  String get _bundleCacheKey =>
      'master:dapur_bundle:${AppVariant.storageNamespace}:'
      'tenant-${Sesi.instance.tenantId ?? 0}';

  @override
  void initState() {
    super.initState();
    _tab = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.tabAwal.clamp(0, 5),
    );
    _tab.addListener(() {
      if (!_tab.indexIsChanging && mounted) setState(() {});
    });
    _muatBundleLocalFirst();
  }

  @override
  void dispose() {
    _cariBahanCtrl.dispose();
    _cariMenuCtrl.dispose();
    _tab.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _keListMap(dynamic raw) {
    if (raw is! List) return <Map<String, dynamic>>[];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  void _terapkanBundle(Map<String, dynamic> data, {required bool dariCache}) {
    setStateIfMounted(() {
      _ringkasan = data['ringkasan'] is Map
          ? Map<String, dynamic>.from(data['ringkasan'] as Map)
          : <String, dynamic>{};
      _porsiTarget = _keListMap(data['porsiTarget']);
      _kategoriGizi = _keListMap(data['kategoriGizi']);
      _waktuMakan = _keListMap(data['waktuMakan']);
      _bahanStok = _keListMap(data['bahanStok']);
      _menuList = _keListMap(data['menuList']);
      _jadwalMenu = _keListMap(data['jadwalMenu']);
      _kehadiranMakan = _keListMap(data['kehadiranMakan']);
      _pesananDivisi = _keListMap(data['pesananDivisi']);
      _kegiatanPondok = _keListMap(data['kegiatanPondok']);
      _asetDapur = _keListMap(data['asetDapur']);
      _pembelianList = _keListMap(data['pembelianList']);
      _pemakaianList = _keListMap(data['pemakaianList']);
      _poPurchasingList = _keListMap(data['poPurchasingList']);
      _soList = _keListMap(data['soList']);
      _modeOfflineCache = dariCache;
      _memuat = false;
    });
  }

  /// Menyimpan snapshot mutakhir ke SQLite agar perubahan offline langsung
  /// bertahan melewati restart aplikasi sekalipun belum tersinkron ke server.
  Future<void> _simpanSnapshotBundleLokal() async {
    final snap = <String, dynamic>{
      'status': 'success',
      'ringkasan': _ringkasan,
      'porsiTarget': _porsiTarget,
      'kategoriGizi': _kategoriGizi,
      'waktuMakan': _waktuMakan,
      'bahanStok': _bahanStok,
      'menuList': _menuList,
      'jadwalMenu': _jadwalMenu,
      'kehadiranMakan': _kehadiranMakan,
      'pesananDivisi': _pesananDivisi,
      'kegiatanPondok': _kegiatanPondok,
      'asetDapur': _asetDapur,
      'pembelianList': _pembelianList,
      'pemakaianList': _pemakaianList,
      'poPurchasingList': _poPurchasingList,
      'soList': _soList,
    };
    try {
      await CoreDb.instance
          .simpanCacheReferensi(_bundleCacheKey, jsonEncode(snap));
    } catch (_) {}
  }

  Future<void> _muatBundleLocalFirst() async {
    setStateIfMounted(() => _error = null);
    // 1. Tampilkan cache SQLite lokal seketika (0 ms Stale-While-Revalidate)
    try {
      final cachedRaw =
          await CoreDb.instance.ambilCacheReferensi(_bundleCacheKey);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final decoded = jsonDecode(cachedRaw);
        if (decoded is Map<String, dynamic>) {
          _terapkanBundle(decoded, dariCache: true);
        }
      }
    } catch (_) {}

    // 2. Segarkan dari server (atau jatuh ke cache bila offline)
    try {
      final segar = await MasterOffline.objekDenganCache(
        'dapur_bundle_offline',
        const {},
        _bundleCacheKey,
      );
      _terapkanBundle(
        segar,
        dariCache: segar['_dariCache'] == true,
      );
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        if (_bahanStok.isEmpty && _porsiTarget.isEmpty) {
          _error = terapkanGalat(e);
        } else {
          _modeOfflineCache = true;
        }
      });
    }
  }

  String _hariIniIso() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  // =========================================================================
  // DIALOG MUTASI LOCAL-FIRST (Optimistic UI + Outbox Queue)
  // =========================================================================

  String _labelWaktu(String v) {
    switch (v) {
      case 'PAGI':
        return 'Futhur';
      case 'SIANG':
        return 'Ghoda';
      case 'MALAM':
        return 'Asya';
      case 'SNACK':
      case 'Selamatan / Snack':
        return 'Snack';
      default:
        return v;
    }
  }

  Future<void> _dialogUbahPorsi({Map<String, dynamic>? row}) async {
    final katCtrl =
        TextEditingController(text: '${row?['kategori'] ?? 'SANTRI SMP'}');
    final orangCtrl =
        TextEditingController(text: '${row?['jumlahOrang'] ?? 220}');
    final makanCtrl =
        TextEditingController(text: '${row?['makanPerHari'] ?? 3}');
    final hariCtrl = TextEditingController(text: '${row?['jumlahHari'] ?? 30}');
    final hargaCtrl = TextEditingController(
        text: '${((row?['hargaPorsi'] as num?)?.toDouble() ?? 4000).round()}');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(row == null
            ? 'Tambah Kelompok Porsi Harian'
            : 'Atur Target Porsi — ${row['kategori']}'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: katCtrl,
                decoration: const InputDecoration(
                  labelText: 'Kelompok Penerima (SMP / SMA / PEJUANG MABIT / NON MABIT) *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: orangCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Jumlah Orang *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: makanCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Makan / Hari',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: hariCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Hari / Bulan',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: hargaCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Alokasi Biaya per Porsi (Rp)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan Lokal & Sinkron')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final id = (row?['id'] as num?)?.toInt() ?? MasterOffline.idSementaraBaru();
    final orang = int.tryParse(orangCtrl.text.trim()) ?? 0;
    final makan = int.tryParse(makanCtrl.text.trim()) ?? 3;
    final hari = int.tryParse(hariCtrl.text.trim()) ?? 30;
    final harga = double.tryParse(hargaCtrl.text.trim()) ?? 4000;
    final totalPorsi = orang * makan * hari;
    final porsiHari = hari > 0 ? totalPorsi / hari : (orang * makan).toDouble();

    final lokalBaru = <String, dynamic>{
      'id': id,
      'periode': '2027',
      'kategori': katCtrl.text.trim().toUpperCase(),
      'jumlahOrang': orang,
      'makanPerHari': makan,
      'jumlahHari': hari,
      'totalPorsi': totalPorsi,
      'hargaPorsi': harga,
      'porsiPerHari': porsiHari,
      'biayaPerHari': porsiHari * harga,
      'biayaPeriode': totalPorsi * harga,
      'aktif': true,
    };

    setStateIfMounted(() {
      final idx = _porsiTarget.indexWhere((e) => e['id'] == id);
      if (idx >= 0) {
        _porsiTarget[idx] = lokalBaru;
      } else {
        _porsiTarget.add(lokalBaru);
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_porsi_simpan',
        body: {
          if (id > 0) 'id': id,
          'kategori': katCtrl.text.trim().toUpperCase(),
          'jumlah_orang': orang,
          'makan_per_hari': makan,
          'jumlah_hari': hari,
          'harga_porsi': harga,
        },
        kunci: 'dapur_porsi:$id',
        idLokal: id < 0 ? id : null,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogPesananDivisi() async {
    final divisiCtrl = TextEditingController();
    final menuCtrl =
        TextEditingController(text: 'Nasi Box / Konsumsi Rapat Divisi');
    final porsiCtrl = TextEditingController(text: '25');
    final hargaCtrl = TextEditingController(text: '15000');
    final ketCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Pesanan Konsumsi Divisi'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: divisiCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Divisi Pemesan (mis. DIKDASMEN / SDM / TAMU) *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: menuCtrl,
                decoration: const InputDecoration(
                  labelText: 'Menu Pesanan *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: porsiCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Jumlah Porsi *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: hargaCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Harga / Porsi (Rp)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ketCtrl,
                decoration: const InputDecoration(
                  labelText: 'Catatan Jam Antar / Ruangan',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan Pesanan')),
        ],
      ),
    );
    if (ok != true || !mounted || divisiCtrl.text.trim().isEmpty) return;

    final idLokal = MasterOffline.idSementaraBaru();
    final porsi = int.tryParse(porsiCtrl.text.trim()) ?? 1;
    final harga = double.tryParse(hargaCtrl.text.trim()) ?? 0;
    final rowLokal = <String, dynamic>{
      'id': idLokal,
      'tanggal': _hariIniIso(),
      'divisi': divisiCtrl.text.trim(),
      'jumlahPorsi': porsi,
      'menu': menuCtrl.text.trim(),
      'hargaPorsi': harga,
      'total': porsi * harga,
      'status': 'DIAJUKAN',
      'keterangan': ketCtrl.text.trim(),
    };

    setStateIfMounted(() => _pesananDivisi.insert(0, rowLokal));
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_pesanan_divisi_simpan',
        body: {
          'tanggal': _hariIniIso(),
          'divisi': divisiCtrl.text.trim(),
          'jumlah_porsi': porsi,
          'menu': menuCtrl.text.trim(),
          'harga_porsi': harga,
          'status': 'DIAJUKAN',
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'dapur_pesanan_divisi:$idLokal',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogKegiatanPondok() async {
    final namaCtrl = TextEditingController();
    final mulaiCtrl = TextEditingController(text: _hariIniIso());
    final selesaiCtrl = TextEditingController(text: _hariIniIso());
    final porsiCtrl = TextEditingController(text: '350');
    final reqMenuCtrl = TextEditingController();
    final ketCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Info Kegiatan Pondok & Request Menu Khusus'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: namaCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Kegiatan Pondok (mis. Kajian Bulanan / Kunjungan Wali) *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: mulaiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tanggal Mulai (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: selesaiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tanggal Selesai (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: porsiCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Tambahan / Target Porsi Kegiatan *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: reqMenuCtrl,
                decoration: const InputDecoration(
                  labelText: 'Request Menu Khusus Kegiatan *',
                  hintText: 'Contoh: Nasi Kebuli Ayam + Buah Jeruk + Air Mineral',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ketCtrl,
                decoration: const InputDecoration(
                  labelText: 'Keterangan Tambahan',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan Info Kegiatan')),
        ],
      ),
    );
    if (ok != true || !mounted || namaCtrl.text.trim().isEmpty) return;

    final idLokal = MasterOffline.idSementaraBaru();
    final porsi = int.tryParse(porsiCtrl.text.trim()) ?? 0;
    final rowLokal = <String, dynamic>{
      'id': idLokal,
      'namaKegiatan': namaCtrl.text.trim(),
      'tanggalMulai': mulaiCtrl.text.trim(),
      'tanggalSelesai': selesaiCtrl.text.trim(),
      'jumlahPorsi': porsi,
      'requestMenu': reqMenuCtrl.text.trim(),
      'status': 'AKTIF',
      'keterangan': ketCtrl.text.trim(),
    };

    setStateIfMounted(() => _kegiatanPondok.insert(0, rowLokal));
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_kegiatan_simpan',
        body: {
          'nama_kegiatan': namaCtrl.text.trim(),
          'tanggal_mulai': mulaiCtrl.text.trim(),
          'tanggal_selesai': selesaiCtrl.text.trim(),
          'jumlah_porsi': porsi,
          'request_menu': reqMenuCtrl.text.trim(),
          'status': 'AKTIF',
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'dapur_kegiatan:$idLokal',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogJadwalMenu() async {
    final tglCtrl = TextEditingController(text: _hariIniIso());
    String waktu = 'PAGI';
    int? menuId =
        _menuList.isNotEmpty ? (_menuList.first['id'] as num?)?.toInt() : null;
    final porsiCtrl = TextEditingController(text: '380');
    final ketCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Susun Jadwal Menu Makan Harian (3x Sehari)'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: tglCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tanggal (YYYY-MM-DD)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: waktu,
                        decoration: const InputDecoration(
                          labelText: 'Waktu Makan *',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                              value: 'PAGI',
                              child: Text('Makan Pagi (06:00)')),
                          DropdownMenuItem(
                              value: 'SIANG',
                              child: Text('Makan Siang (11:30)')),
                          DropdownMenuItem(
                              value: 'MALAM',
                              child: Text('Makan Malam (17:30)')),
                          DropdownMenuItem(
                              value: 'SNACK',
                              child: Text('Selamatan / Snack')),
                        ],
                        onChanged: (v) {
                          if (v != null) setModal(() => waktu = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: menuId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Pilih Master Menu Masakan *',
                    border: OutlineInputBorder(),
                  ),
                  items: _menuList
                      .map((m) => DropdownMenuItem<int>(
                            value: (m['id'] as num?)?.toInt(),
                            child: Text(
                              '[${m['kategoriGizi'] ?? ''}] ${m['nama'] ?? ''}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (v) => setModal(() => menuId = v),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: porsiCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Target Jumlah Porsi Masak *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ketCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Dapur / Kegiatan',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Simpan Jadwal Menu')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    final idLokal = MasterOffline.idSementaraBaru();
    final porsi = int.tryParse(porsiCtrl.text.trim()) ?? 380;
    final menuObj = _menuList.where((m) => (m['id'] as num?)?.toInt() == menuId);
    final namaMenu =
        menuObj.isNotEmpty ? '${menuObj.first['nama']}' : 'Menu Harian';

    final rowLokal = <String, dynamic>{
      'id': idLokal,
      'tanggal': tglCtrl.text.trim(),
      'waktuMakan': waktu,
      'menuId': menuId ?? 0,
      'namaMenu': namaMenu,
      'jumlahPorsi': porsi,
      'keterangan': ketCtrl.text.trim(),
    };
    setStateIfMounted(() => _jadwalMenu.insert(0, rowLokal));
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_jadwal_simpan',
        body: {
          'tanggal': tglCtrl.text.trim(),
          'waktu_makan': waktu,
          'menu_id': menuId,
          'jumlah_porsi': porsi,
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'dapur_jadwal:${tglCtrl.text.trim()}:$waktu',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogDaftarHadirMakan() async {
    final tglCtrl = TextEditingController(text: _hariIniIso());
    String waktu = 'SIANG';
    String kategori = 'SANTRI SMP';
    final namaCtrl = TextEditingController();
    final hadirCtrl = TextEditingController(text: '220');
    final izinCtrl = TextEditingController(text: '0');
    final ketCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Catat Daftar Hadir Makan (Local-First)'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: tglCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tanggal',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: waktu,
                        decoration: const InputDecoration(
                          labelText: 'Waktu Makan',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'PAGI', child: Text('PAGI')),
                          DropdownMenuItem(value: 'SIANG', child: Text('SIANG')),
                          DropdownMenuItem(value: 'MALAM', child: Text('MALAM')),
                        ],
                        onChanged: (v) {
                          if (v != null) setModal(() => waktu = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: kategori,
                  decoration: const InputDecoration(
                    labelText: 'Kelompok Penerima Makan',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'SANTRI SMP', child: Text('Santri SMP (220)')),
                    DropdownMenuItem(
                        value: 'SANTRI SMA', child: Text('Santri SMA (52)')),
                    DropdownMenuItem(
                        value: 'PEJUANG MABIT',
                        child: Text('Pejuang Mabit (90)')),
                    DropdownMenuItem(
                        value: 'PEJUANG NON MABIT',
                        child: Text('Pejuang Non-Mabit (53)')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setModal(() {
                        kategori = v;
                        hadirCtrl.text = v == 'SANTRI SMP'
                            ? '220'
                            : v == 'SANTRI SMA'
                                ? '52'
                                : v == 'PEJUANG MABIT'
                                    ? '90'
                                    : '53';
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: namaCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Ghurfah / Kelas / Nama Perwakilan (Opsional)',
                    hintText: 'Kosongkan untuk rekap seluruh kelompok',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: hadirCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Jumlah Hadir Makan *',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: izinCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Tidak Hadir / Puasa / Sakit',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ketCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Keterangan',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Simpan Kehadiran')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    final idLokal = MasterOffline.idSementaraBaru();
    final hadir = int.tryParse(hadirCtrl.text.trim()) ?? 0;
    final izin = int.tryParse(izinCtrl.text.trim()) ?? 0;
    final labelNama = namaCtrl.text.trim().isEmpty
        ? '$kategori ($waktu)'
        : namaCtrl.text.trim();
    final ketGabung =
        'Hadir: $hadir porsi${izin > 0 ? ', Izin/Sakit: $izin porsi' : ''}'
        '${ketCtrl.text.trim().isNotEmpty ? ' | ${ketCtrl.text.trim()}' : ''}';

    final rowLokal = <String, dynamic>{
      'id': idLokal,
      'tanggal': tglCtrl.text.trim(),
      'waktuMakan': waktu,
      'kategori': kategori,
      'nama': labelNama,
      'statusHadir': 'HADIR',
      'keterangan': ketGabung,
    };
    setStateIfMounted(() => _kehadiranMakan.insert(0, rowLokal));
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_kehadiran_simpan',
        body: {
          'tanggal': tglCtrl.text.trim(),
          'waktu_makan': waktu,
          'kategori': kategori,
          'nama': labelNama,
          'status_hadir': 'HADIR',
          'jumlah_hadir': hadir,
          'jumlah_izin': izin,
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'dapur_kehadiran:$idLokal',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  String _formatQtyResep(num? raw, {int maxDigits = 4}) {
    final v = (raw ?? 0).toDouble();
    if (v.abs() < 0.0000005) return '0';
    // Tampilkan angka bersih tanpa trailing zero berlebihan (mis. 35, 0.25, 0.0007)
    var s = v.toStringAsFixed(maxDigits);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      if (s.endsWith('.')) {
        s = s.substring(0, s.length - 1);
      }
    }
    return s.replaceAll('.', ',');
  }

  String _namaKategoriMenu(String kode) {
    final k = kode.trim().toUpperCase();
    for (final g in _kategoriGizi) {
      if ('${g['kode'] ?? ''}'.trim().toUpperCase() == k) {
        final nama = '${g['nama'] ?? ''}'.trim();
        return nama.isEmpty ? k : nama;
      }
    }
    switch (k) {
      case 'PROTEIN':
        return 'Protein';
      case 'KARBO':
        return 'Karbohidrat';
      case 'SERAT':
        return 'Serat / Sayur';
      case 'BUAH':
        return 'Buah';
      case 'SUSU':
        return 'Susu & Olahan';
      case 'BUMBU':
        return 'Bumbu & Rempah';
      case 'LEMAK':
        return 'Lemak & Minyak';
      default:
        return kode.trim().isEmpty ? 'Menu Umum' : kode.trim();
    }
  }

  List<Map<String, String>> _opsiKategoriMenuLengkap({String? kodeTambahan}) {
    final hasil = <Map<String, String>>[];
    final seen = <String>{};
    void tambah(String kode, String nama) {
      final k = kode.trim().toUpperCase();
      if (k.isEmpty || !seen.add(k)) return;
      hasil.add({
        'kode': k,
        'nama': nama.trim().isEmpty ? k : nama.trim(),
      });
    }

    for (final g in _kategoriGizi) {
      tambah('${g['kode'] ?? ''}', '${g['nama'] ?? ''}');
    }
    // Pastikan kategori standar & kategori menu catering tetap tersedia meski cache awal kosong
    const bawaan = <List<String>>[
      ['PROTEIN', 'Protein / Lauk Utama'],
      ['KARBO', 'Karbohidrat'],
      ['SERAT', 'Serat / Sayuran'],
      ['PAKET_LENGKAP', 'Paket Menu Lengkap'],
      ['LAUK_PENDAMPING', 'Lauk Pendamping'],
      ['SUP_BERKUAH', 'Sup & Masakan Berkuah'],
      ['BUAH', 'Buah'],
      ['SUSU', 'Susu & Olahan'],
      ['BUMBU', 'Bumbu Dasar & Sambal'],
      ['LEMAK', 'Lemak & Minyak'],
      ['SNACK_MINUMAN', 'Snack & Minuman'],
    ];
    for (final b in bawaan) {
      tambah(b[0], b[1]);
    }
    for (final m in _menuList) {
      final km = '${m['kategoriGizi'] ?? ''}'.trim();
      if (km.isNotEmpty) {
        tambah(km, _namaKategoriMenu(km));
      }
    }
    if (kodeTambahan != null && kodeTambahan.trim().isNotEmpty) {
      tambah(kodeTambahan, _namaKategoriMenu(kodeTambahan));
    }
    return hasil;
  }

  int _estimasiDefaultPorsiHarian() {
    if (_porsiTarget.isEmpty) return 100;
    int maxOrang = 0;
    for (final r in _porsiTarget) {
      if (r['aktif'] == false) continue;
      maxOrang += ((r['jumlahOrang'] as num?)?.toInt() ?? 0);
    }
    return maxOrang > 0 ? maxOrang : 100;
  }

  Future<Map<String, String>?> _dialogTambahKategoriMenuBaru() async {
    final namaCtrl = TextEditingController();
    final ketCtrl = TextEditingController();
    final hasil = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Kategori Menu Catering Baru'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: namaCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nama Kategori Menu *',
                  hintText: 'Contoh: Lauk Ayam, Tumisan, Paket Spesial, Sambal',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ketCtrl,
                decoration: const InputDecoration(
                  labelText: 'Keterangan (Opsional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              final nama = namaCtrl.text.trim();
              if (nama.isEmpty) return;
              var kode = nama
                  .toUpperCase()
                  .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
                  .replaceAll(RegExp(r'^_+|_+$'), '');
              if (kode.isEmpty) kode = 'MENU_BARU';
              if (kode.length > 36) kode = kode.substring(0, 36);
              Navigator.pop(ctx, {
                'kode': kode,
                'nama': nama,
                'keterangan': ketCtrl.text.trim(),
              });
            },
            child: const Text('Simpan Kategori'),
          ),
        ],
      ),
    );
    if (hasil == null || !mounted) return null;

    final idLokal = MasterOffline.idSementaraBaru();
    final rowKat = <String, dynamic>{
      'id': idLokal,
      'kode': hasil['kode']!,
      'nama': hasil['nama']!,
      'urutan': _kategoriGizi.length + 1,
      'keterangan': hasil['keterangan'] ?? '',
    };
    setStateIfMounted(() {
      final idx = _kategoriGizi.indexWhere((g) =>
          '${g['kode']}'.toUpperCase() == hasil['kode']!.toUpperCase());
      if (idx >= 0) {
        _kategoriGizi[idx] = rowKat;
      } else {
        _kategoriGizi.add(rowKat);
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return hasil;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_kategori_menu_simpan',
        body: {
          'kode': hasil['kode'],
          'nama': hasil['nama'],
          'urutan': _kategoriGizi.length + 1,
          'keterangan': hasil['keterangan'] ?? '',
        },
        kunci: 'dapur_kat_menu:${hasil['kode']}',
        idLokal: idLokal,
      );
    } catch (_) {
      // Tetap tersimpan lokal & akan tersinkron dari outbox atau saat simpan menu
    }
    return hasil;
  }

  Future<void> _dialogMasterMenuDanResep({Map<String, dynamic>? menuAwal}) async {
    final namaCtrl = TextEditingController(text: '${menuAwal?['nama'] ?? ''}');
    String gizi = '${menuAwal?['kategoriGizi'] ?? 'PROTEIN'}'.trim();
    if (gizi.isEmpty) gizi = 'PROTEIN';
    // Pertahankan nilai jenisWaktu lama bila mengedit menu existing, namun tidak ditampilkan
    // di form Master Menu karena waktu makan diatur pada Jadwal Menu Harian.
    final String waktu = '${menuAwal?['jenisWaktu'] ?? ''}'.trim();
    final int basisAwalRaw = (menuAwal?['porsiBasis'] as num?)?.toInt() ?? 0;
    final int basisAwal = basisAwalRaw > 0
        ? basisAwalRaw
        : (menuAwal == null ? 100 : 1);
    final porsiBasisCtrl = TextEditingController(text: '$basisAwal');
    final ketCtrl =
        TextEditingController(text: '${menuAwal?['keterangan'] ?? ''}');

    final resepItems = <Map<String, dynamic>>[];
    for (final r in ((menuAwal?['resep'] as List?) ?? const [])) {
      if (r is! Map) continue;
      final item = Map<String, dynamic>.from(r);
      final qPerPorsi =
          ((item['qtyPerPorsi'] ?? item['qty_per_porsi']) as num?)
                  ?.toDouble() ??
              0.0;
      final basisItemLama =
          ((item['porsiBasis'] ?? item['porsi_basis']) as num?)?.toInt() ??
              basisAwal;
      final qBasisRaw =
          ((item['qtyBasis'] ?? item['qty_basis']) as num?)?.toDouble() ?? 0.0;
      double qBasis;
      if (qBasisRaw > 0 && basisItemLama == basisAwal) {
        qBasis = qBasisRaw;
      } else {
        qBasis = qPerPorsi * basisAwal;
      }
      item['qtyBasis'] = qBasis;
      item['qty_basis'] = qBasis;
      item['porsiBasis'] = basisAwal;
      item['porsi_basis'] = basisAwal;
      item['qtyPerPorsi'] = basisAwal > 0 ? (qBasis / basisAwal) : qPerPorsi;
      item['qty_per_porsi'] = item['qtyPerPorsi'];
      resepItems.add(item);
    }

    Map<String, dynamic>? bahanPilih =
        _bahanStok.isNotEmpty ? _bahanStok.first : null;
    final cariBahanModalCtrl = TextEditingController();
    final qtyBasisInputCtrl = TextEditingController();
    final ketBahanCtrl = TextEditingController();
    String? fotoMenu = menuAwal?['foto']?.toString();
    String? pesanValidasiModal;

    int bacaPorsiBasis() {
      final parsed = int.tryParse(
              porsiBasisCtrl.text.trim().replaceAll('.', '').replaceAll(',', '')) ??
          0;
      return parsed > 0 ? parsed : 1;
    }

    void tambahBahanKeResep(StateSetter setModal) {
      if (bahanPilih == null) {
        setModal(() => pesanValidasiModal = 'Pilih bahan/bumbu terlebih dahulu.');
        return;
      }
      final basisNow = bacaPorsiBasis();
      final qBasis = double.tryParse(
              qtyBasisInputCtrl.text.trim().replaceAll(',', '.')) ??
          0.0;
      if (qBasis <= 0) {
        setModal(() => pesanValidasiModal =
            'Isi jumlah pemakaian bahan untuk $basisNow porsi (lebih dari 0).');
        return;
      }
      final bId = bahanPilih!['id'];
      final satuan = '${bahanPilih!['satuan'] ?? 'kg'}';
      final harga = (bahanPilih!['hargaSatuan'] as num?)?.toDouble() ?? 0.0;
      final ketItem = ketBahanCtrl.text.trim();

      setModal(() {
        pesanValidasiModal = null;
        final existingIdx = resepItems.indexWhere(
            (x) => '${x['bahanId'] ?? x['bahan_id']}' == '$bId');
        if (existingIdx >= 0) {
          final prev =
              (resepItems[existingIdx]['qtyBasis'] as num?)?.toDouble() ?? 0.0;
          final gabung = prev + qBasis;
          final perPorsi = gabung / basisNow;
          resepItems[existingIdx] = {
            ...resepItems[existingIdx],
            'qtyBasis': gabung,
            'qty_basis': gabung,
            'porsiBasis': basisNow,
            'porsi_basis': basisNow,
            'qtyPerPorsi': perPorsi,
            'qty_per_porsi': perPorsi,
            'hargaSatuan': harga,
            if (ketItem.isNotEmpty) 'keterangan': ketItem,
          };
        } else {
          final perPorsi = qBasis / basisNow;
          resepItems.add({
            'bahanId': bId,
            'bahan_id': bId,
            'namaBahan': bahanPilih!['nama'],
            'kategoriBahan': bahanPilih!['kategori'] ?? '',
            'qtyBasis': qBasis,
            'qty_basis': qBasis,
            'porsiBasis': basisNow,
            'porsi_basis': basisNow,
            'qtyPerPorsi': perPorsi,
            'qty_per_porsi': perPorsi,
            'satuan': satuan,
            'hargaSatuan': harga,
            'keterangan': ketItem,
          });
        }
        qtyBasisInputCtrl.clear();
        ketBahanCtrl.clear();
      });
    }

    final targetHarianPondok = _estimasiDefaultPorsiHarian();
    final presetPorsi = <int>{1, 10, 50, 100, 250, targetHarianPondok, 350, 500}
        .where((p) => p > 0)
        .toList()
      ..sort();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final opsiKategori = _opsiKategoriMenuLengkap(kodeTambahan: gizi);
          final porsiBasisNow = bacaPorsiBasis();
          final kataCari = cariBahanModalCtrl.text.trim().toLowerCase();
          final bahanTersaring = _bahanStok.where((b) {
            if (kataCari.isEmpty) return true;
            return '${b['nama']} ${b['kategori']} ${b['satuan']}'
                .toLowerCase()
                .contains(kataCari);
          }).toList();
          if (bahanPilih != null &&
              !bahanTersaring.any((b) => b['id'] == bahanPilih!['id'])) {
            bahanPilih = bahanTersaring.isNotEmpty ? bahanTersaring.first : null;
          } else if (bahanPilih == null && bahanTersaring.isNotEmpty) {
            bahanPilih = bahanTersaring.first;
          }

          double totalBiayaBatch = 0;
          for (final item in resepItems) {
            final qb = (item['qtyBasis'] as num?)?.toDouble() ?? 0.0;
            double harga = (item['hargaSatuan'] as num?)?.toDouble() ?? 0.0;
            if (harga <= 0) {
              for (final b in _bahanStok) {
                if ('${b['id']}' == '${item['bahanId'] ?? item['bahan_id']}') {
                  harga = (b['hargaSatuan'] as num?)?.toDouble() ?? 0.0;
                  break;
                }
              }
            }
            totalBiayaBatch += (qb * harga);
          }
          final biayaPerPorsi =
              porsiBasisNow > 0 ? (totalBiayaBatch / porsiBasisNow) : 0.0;
          final isMobileModal = MediaQuery.sizeOf(ctx).width < 640;

          final fieldKategoriMenu = DropdownButtonFormField<String>(
            value: gizi,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Kategori Menu *',
              border: OutlineInputBorder(),
            ),
            items: opsiKategori
                .map((kat) => DropdownMenuItem<String>(
                      value: kat['kode'],
                      child: Text(
                        '${kat['nama']} (${kat['kode']})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ))
                .toList(),
            onChanged: (v) {
              if (v != null) setModal(() => gizi = v);
            },
          );
          final btnTambahKategoriMenu = Tooltip(
            message: 'Buat kategori menu sendiri',
            child: OutlinedButton.icon(
              onPressed: () async {
                final baru = await _dialogTambahKategoriMenuBaru();
                if (baru != null) {
                  setModal(() => gizi = baru['kode']!);
                }
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('+ Kategori'),
            ),
          );
          final fieldBasisPorsi = TextField(
            controller: porsiBasisCtrl,
            keyboardType: TextInputType.number,
            onChanged: (_) {
              final bBaru = bacaPorsiBasis();
              setModal(() {
                for (var i = 0; i < resepItems.length; i++) {
                  final qb =
                      (resepItems[i]['qtyBasis'] as num?)?.toDouble() ?? 0.0;
                  final perPorsi = qb / bBaru;
                  resepItems[i] = {
                    ...resepItems[i],
                    'porsiBasis': bBaru,
                    'porsi_basis': bBaru,
                    'qtyPerPorsi': perPorsi,
                    'qty_per_porsi': perPorsi,
                  };
                }
              });
            },
            decoration: const InputDecoration(
              labelText: 'Resep Ini Untuk Berapa Porsi? *',
              suffixText: 'porsi',
              helperText: 'Misal: 100 atau 350 porsi sekali masak',
              border: OutlineInputBorder(),
            ),
          );

          return AlertDialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: isMobileModal ? 12 : 40,
              vertical: 16,
            ),
            title: Text(menuAwal == null
                ? 'Tambah Master Menu Catering & Komposisi Resep'
                : 'Ubah Master Menu Catering & Komposisi Resep'),
            content: SizedBox(
              width: 760,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: namaCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nama Menu Masakan *',
                        hintText:
                            'Contoh: Ayam Goreng Lengkuas / Sop Sayur / Nasi Kebuli',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (isMobileModal) ...[
                      Row(
                        children: [
                          Expanded(child: fieldKategoriMenu),
                          const SizedBox(width: 8),
                          SizedBox(height: 50, child: btnTambahKategoriMenu),
                        ],
                      ),
                      const SizedBox(height: 10),
                      fieldBasisPorsi,
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 3, child: fieldKategoriMenu),
                          const SizedBox(width: 8),
                          SizedBox(height: 54, child: btnTambahKategoriMenu),
                          const SizedBox(width: 10),
                          Expanded(flex: 2, child: fieldBasisPorsi),
                        ],
                      ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Pilih cepat basis porsi:',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        for (final p in presetPorsi)
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: porsiBasisNow == p
                                ? const Color(0xFF047857)
                                    .withValues(alpha: 0.16)
                                : null,
                            label: Text(
                              '$p Porsi',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: porsiBasisNow == p
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: porsiBasisNow == p
                                    ? const Color(0xFF047857)
                                    : null,
                              ),
                            ),
                            onPressed: () {
                              porsiBasisCtrl.text = '$p';
                              setModal(() {
                                for (var i = 0; i < resepItems.length; i++) {
                                  final qb = (resepItems[i]['qtyBasis'] as num?)
                                          ?.toDouble() ??
                                      0.0;
                                  final perPorsi = qb / p;
                                  resepItems[i] = {
                                    ...resepItems[i],
                                    'porsiBasis': p,
                                    'porsi_basis': p,
                                    'qtyPerPorsi': perPorsi,
                                    'qty_per_porsi': perPorsi,
                                  };
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ketCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Catatan Menu / Standar Penyajian',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await FilePicker.platform.pickFiles(
                              type: FileType.image,
                            );
                            if (picked != null && picked.files.isNotEmpty) {
                              setModal(
                                  () => fotoMenu = picked.files.first.path);
                            }
                          },
                          icon: Icon(
                            fotoMenu != null && fotoMenu!.isNotEmpty
                                ? Icons.check_circle_outline
                                : Icons.image_outlined,
                            size: 18,
                          ),
                          label: Text(fotoMenu != null && fotoMenu!.isNotEmpty
                              ? 'Foto Terpilih'
                              : 'Foto Menu'),
                        ),
                      ],
                    ),
                    const Divider(height: 22),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF047857).withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              const Color(0xFF047857).withValues(alpha: 0.25),
                        ),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.soup_kitchen_outlined,
                                  color: Color(0xFF047857), size: 20),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Komposisi Resep Bahan & Bumbu untuk $porsiBasisNow Porsi Makan '
                                  '(sistem otomatis menghitung takaran per 1 porsi).',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              await _dialogTambahBahanBaku();
                              setModal(() {
                                if (bahanPilih == null &&
                                    _bahanStok.isNotEmpty) {
                                  bahanPilih = _bahanStok.last;
                                }
                              });
                            },
                            icon: const Icon(Icons.add_box_outlined, size: 16),
                            label: const Text('+ Bahan/Bumbu Baru'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (isMobileModal) ...[
                      TextField(
                        controller: cariBahanModalCtrl,
                        onChanged: (_) => setModal(() {}),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search, size: 18),
                          hintText: 'Cari ayam, garam, bawang...',
                          isDense: true,
                          border: const OutlineInputBorder(),
                          suffixIcon: cariBahanModalCtrl.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear, size: 16),
                                  onPressed: () {
                                    cariBahanModalCtrl.clear();
                                    setModal(() {});
                                  },
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      bahanTersaring.isEmpty
                          ? const Text(
                              'Bahan belum ada di daftar. Klik "+ Bahan/Bumbu Baru" di atas.',
                              style: TextStyle(fontSize: 12.5),
                            )
                          : DropdownButtonFormField<int>(
                              value: (bahanPilih?['id'] as num?)?.toInt(),
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText:
                                    'Pilih Bahan Utama / Bumbu Produksi',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: bahanTersaring
                                  .map((b) => DropdownMenuItem<int>(
                                        value: (b['id'] as num?)?.toInt(),
                                        child: Text(
                                          '${b['nama']} (${b['satuan']})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (id) {
                                for (final b in bahanTersaring) {
                                  if ((b['id'] as num?)?.toInt() == id) {
                                    setModal(() => bahanPilih = b);
                                    break;
                                  }
                                }
                              },
                            ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: qtyBasisInputCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        onSubmitted: (_) => tambahBahanKeResep(setModal),
                        decoration: InputDecoration(
                          labelText:
                              'Jumlah utk $porsiBasisNow porsi (${bahanPilih?['satuan'] ?? 'kg'}) *',
                          hintText: 'Misal: 35 atau 0,25',
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: ketBahanCtrl,
                              onSubmitted: (_) => tambahBahanKeResep(setModal),
                              decoration: const InputDecoration(
                                labelText: 'Catatan Takaran (opsional)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF047857),
                            ),
                            onPressed: () => tambahBahanKeResep(setModal),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Tambah'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Row(
                        children: [
                          SizedBox(
                            width: 210,
                            child: TextField(
                              controller: cariBahanModalCtrl,
                              onChanged: (_) => setModal(() {}),
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search, size: 18),
                                hintText: 'Cari ayam, garam, bawang...',
                                isDense: true,
                                border: const OutlineInputBorder(),
                                suffixIcon: cariBahanModalCtrl.text.isEmpty
                                    ? null
                                    : IconButton(
                                        icon: const Icon(Icons.clear, size: 16),
                                        onPressed: () {
                                          cariBahanModalCtrl.clear();
                                          setModal(() {});
                                        },
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: bahanTersaring.isEmpty
                                ? const Text(
                                    'Bahan belum ada di daftar. Klik "+ Bahan/Bumbu Baru" di kanan atas.',
                                    style: TextStyle(fontSize: 12.5),
                                  )
                                : DropdownButtonFormField<int>(
                                    value: (bahanPilih?['id'] as num?)?.toInt(),
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Pilih Bahan Utama / Bumbu Produksi',
                                      isDense: true,
                                      border: OutlineInputBorder(),
                                    ),
                                    items: bahanTersaring
                                        .map((b) => DropdownMenuItem<int>(
                                              value: (b['id'] as num?)?.toInt(),
                                              child: Text(
                                                '${b['nama']} (${b['satuan']})',
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ))
                                        .toList(),
                                    onChanged: (id) {
                                      for (final b in bahanTersaring) {
                                        if ((b['id'] as num?)?.toInt() == id) {
                                          setModal(() => bahanPilih = b);
                                          break;
                                        }
                                      }
                                    },
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          SizedBox(
                            width: 210,
                            child: TextField(
                              controller: qtyBasisInputCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              onSubmitted: (_) => tambahBahanKeResep(setModal),
                              decoration: InputDecoration(
                                labelText:
                                    'Jumlah utk $porsiBasisNow porsi (${bahanPilih?['satuan'] ?? 'kg'}) *',
                                hintText: 'Misal: 35 atau 0,25',
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: ketBahanCtrl,
                              onSubmitted: (_) => tambahBahanKeResep(setModal),
                              decoration: const InputDecoration(
                                labelText:
                                    'Catatan Takaran (opsional, mis. bumbu halus / marinasi)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF047857),
                            ),
                            onPressed: () => tambahBahanKeResep(setModal),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Tambah Bahan'),
                          ),
                        ],
                      ),
                    ],
                    if (pesanValidasiModal != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        pesanValidasiModal!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (resepItems.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Belum ada bahan/bumbu ditambahkan. Pilih bahan di atas, isi takaran total untuk $porsiBasisNow porsi '
                          '(contoh: Ayam Potongan 35 kg, Bawang Putih 1,2 kg, Garam 0,35 kg, Lengkuas 0,8 kg), lalu klik "Tambah Bahan" berulang kali.',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      )
                    else ...[
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: Colors.grey.withValues(alpha: 0.3)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF047857)
                                    .withValues(alpha: 0.1),
                                borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(7)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Daftar Bahan & Bumbu Resep (${resepItems.length} bahan — untuk $porsiBasisNow porsi)',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                                  if (totalBiayaBatch > 0)
                                    Text(
                                      'Est. HPP: ${_rpDapur.format(biayaPerPorsi)}/porsi (${_rpDapur.format(totalBiayaBatch)} / $porsiBasisNow porsi)',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                        color: Color(0xFF047857),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            ...resepItems.asMap().entries.map((e) {
                              final item = e.value;
                              final sat = '${item['satuan'] ?? 'kg'}';
                              final qb = (item['qtyBasis'] as num?)
                                      ?.toDouble() ??
                                  0.0;
                              final qp = porsiBasisNow > 0
                                  ? (qb / porsiBasisNow)
                                  : ((item['qtyPerPorsi'] as num?)
                                          ?.toDouble() ??
                                      0.0);
                              final ketB =
                                  '${item['keterangan'] ?? ''}'.trim();
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 0),
                                leading: CircleAvatar(
                                  radius: 13,
                                  backgroundColor: const Color(0xFF047857)
                                      .withValues(alpha: 0.14),
                                  child: Text(
                                    '${e.key + 1}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF047857),
                                    ),
                                  ),
                                ),
                                title: Text(
                                  '${item['namaBahan']} — ${_formatQtyResep(qb, maxDigits: 3)} $sat '
                                  '(utk $porsiBasisNow porsi)',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700),
                                ),
                                subtitle: Text(
                                  'Otomatis per 1 porsi: ${_formatQtyResep(qp, maxDigits: 5)} $sat/porsi'
                                  '${ketB.isNotEmpty ? '  •  $ketB' : ''}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                trailing: IconButton(
                                  tooltip: 'Hapus bahan dari resep',
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red, size: 20),
                                  onPressed: () => setModal(
                                      () => resepItems.removeAt(e.key)),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Batal')),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF047857),
                ),
                onPressed: () {
                  if (namaCtrl.text.trim().isEmpty) {
                    setModal(() =>
                        pesanValidasiModal = 'Nama Menu Masakan wajib diisi.');
                    return;
                  }
                  // Auto-commit: bila staf sudah mengisi angka takaran bahan di input
                  // tetapi langsung klik "Simpan Menu & Resep" tanpa klik "Tambah Bahan",
                  // otomatis masukkan bahan tersebut ke daftar resep!
                  final pendingQty = double.tryParse(
                          qtyBasisInputCtrl.text.trim().replaceAll(',', '.')) ??
                      0.0;
                  if (pendingQty > 0 && bahanPilih != null) {
                    tambahBahanKeResep(setModal);
                  }
                  Navigator.pop(ctx, true);
                },
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Simpan Menu & Resep'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted || namaCtrl.text.trim().isEmpty) return;

    final porsiBasisFinal = bacaPorsiBasis();
    final resepTersimpan = resepItems.map((item) {
      final qb = (item['qtyBasis'] as num?)?.toDouble() ?? 0.0;
      final qp = porsiBasisFinal > 0 ? (qb / porsiBasisFinal) : qb;
      return <String, dynamic>{
        ...item,
        'porsiBasis': porsiBasisFinal,
        'porsi_basis': porsiBasisFinal,
        'qtyBasis': qb,
        'qty_basis': qb,
        'qtyPerPorsi': qp,
        'qty_per_porsi': qp,
      };
    }).toList();

    final id =
        (menuAwal?['id'] as num?)?.toInt() ?? MasterOffline.idSementaraBaru();
    final namaKategoriLabel = _namaKategoriMenu(gizi);
    final rowLokal = <String, dynamic>{
      'id': id,
      'nama': namaCtrl.text.trim(),
      'kategoriGizi': gizi,
      'jenisWaktu': waktu,
      'porsiBasis': porsiBasisFinal,
      'keterangan': ketCtrl.text.trim(),
      'foto': fotoMenu,
      'jumlahBahanResep': resepTersimpan.length,
      'resep': resepTersimpan,
    };

    setStateIfMounted(() {
      final idx = _menuList.indexWhere((e) => e['id'] == id);
      if (idx >= 0) {
        _menuList[idx] = rowLokal;
      } else {
        _menuList.insert(0, rowLokal);
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_menu_simpan',
        body: {
          if (id > 0) 'id': id,
          'nama': namaCtrl.text.trim(),
          'kategori_gizi': gizi,
          'nama_kategori_gizi': namaKategoriLabel,
          'jenis_waktu': waktu,
          'porsi_basis': porsiBasisFinal,
          'keterangan': ketCtrl.text.trim(),
          'foto': fotoMenu,
          'resep': resepTersimpan,
        },
        kunci: 'dapur_menu:$id',
        idLokal: id < 0 ? id : null,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  List<String> _opsiKategoriBahanProduksi({String? kategoriTambahan}) {
    final hasil = <String>[];
    final seen = <String>{};
    void tambah(String v) {
      final k = v.trim().toUpperCase();
      if (k.isEmpty || !seen.add(k)) return;
      hasil.add(k);
    }

    const bawaan = <String>[
      'SAYURAN & PROTEIN',
      'BUMBU & REMPAH',
      'SEMBAKO',
      'LAUK HEWANI',
      'LAUK NABATI',
      'BUAH & PELENGKAP',
      'KEMASAN & KEBERSIHAN',
    ];
    for (final b in bawaan) {
      tambah(b);
    }
    for (final row in _bahanStok) {
      tambah('${row['kategori'] ?? ''}');
    }
    if (kategoriTambahan != null && kategoriTambahan.trim().isNotEmpty) {
      tambah(kategoriTambahan);
    }
    return hasil;
  }

  /// Modul **Tambah / Ubah Bahan Produksi** (memuat **Nama Bahan — Kategori Bahan**, Satuan,
  /// Harga Satuan, Plafon Qty RAB Bulanan, dan Stok Minimum) berbasis Local-First.
  Future<void> _dialogTambahBahanBaku({Map<String, dynamic>? bahanAwal}) async {
    final ctrlNama =
        TextEditingController(text: '${bahanAwal?['nama'] ?? ''}');
    String kategoriBahan =
        '${bahanAwal?['kategori'] ?? 'SAYURAN & PROTEIN'}'.trim().toUpperCase();
    if (kategoriBahan.isEmpty) kategoriBahan = 'SAYURAN & PROTEIN';
    bool pakaiKategoriBaru = false;
    final ctrlKategoriBaru = TextEditingController();
    final ctrlSatuan =
        TextEditingController(text: '${bahanAwal?['satuan'] ?? 'kg'}');
    final hargaAwal = (bahanAwal?['hargaSatuan'] as num?)?.toDouble() ?? 0;
    final ctrlHarga = TextEditingController(
        text: hargaAwal > 0 ? '${hargaAwal.round()}' : '');
    final qtyRabAwal = (bahanAwal?['qtyRab'] as num?)?.toDouble() ?? 0;
    final ctrlQtyRab = TextEditingController(
        text: qtyRabAwal > 0 ? _formatQtyResep(qtyRabAwal, maxDigits: 2) : '');
    final stokMinAwal = (bahanAwal?['stokMinimum'] as num?)?.toDouble() ?? 0;
    final ctrlStokMin = TextEditingController(
        text: stokMinAwal > 0 ? _formatQtyResep(stokMinAwal, maxDigits: 2) : '');
    String? pesanErrorModal;

    final r = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setModal) {
          final daftarKategori =
              _opsiKategoriBahanProduksi(kategoriTambahan: kategoriBahan);
          return AlertDialog(
            title: Text(bahanAwal == null
                ? 'Tambah Bahan Produksi'
                : 'Ubah Bahan Produksi'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: ctrlNama,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Nama Bahan Produksi *',
                        hintText:
                            'Contoh: Ayam Potongan, Bawang Putih, Garam, Beras',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (!pakaiKategoriBaru)
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: kategoriBahan,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Kategori Bahan *',
                                border: OutlineInputBorder(),
                              ),
                              items: daftarKategori
                                  .map((k) => DropdownMenuItem<String>(
                                        value: k,
                                        child: Text(k,
                                            overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setModal(() => kategoriBahan = v);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 54,
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  setModal(() => pakaiKategoriBaru = true),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('+ Kategori'),
                            ),
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: ctrlKategoriBaru,
                              decoration: const InputDecoration(
                                labelText: 'Ketik Kategori Bahan Baru *',
                                hintText:
                                    'Contoh: SAYURAN, BUMBU DAPUR, PROTEIN, SEMBAKO',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => setModal(() {
                              pakaiKategoriBaru = false;
                              ctrlKategoriBaru.clear();
                            }),
                            child: const Text('Pilih Daftar'),
                          ),
                        ],
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ctrlSatuan,
                            decoration: const InputDecoration(
                              labelText: 'Satuan *',
                              hintText: 'kg / gram / liter / pcs / dus',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: ctrlHarga,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Harga Satuan (Rp)',
                              hintText: 'Opsional',
                              border: OutlineInputBorder(),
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
                            controller: ctrlQtyRab,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Target Qty RAB / Bulan (Opsional)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: ctrlStokMin,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Stok Minimum Alert (Opsional)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (pesanErrorModal != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        pesanErrorModal!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dctx),
                  child: const Text('Batal')),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF047857),
                ),
                onPressed: () {
                  final nm = ctrlNama.text.trim();
                  if (nm.isEmpty) {
                    setModal(() =>
                        pesanErrorModal = 'Nama Bahan Produksi wajib diisi.');
                    return;
                  }
                  final katFinal = pakaiKategoriBaru
                      ? ctrlKategoriBaru.text.trim().toUpperCase()
                      : kategoriBahan.trim().toUpperCase();
                  if (katFinal.isEmpty) {
                    setModal(
                        () => pesanErrorModal = 'Kategori Bahan wajib diisi.');
                    return;
                  }
                  Navigator.pop(dctx, <String, dynamic>{
                    'nama': nm,
                    'kategori': katFinal,
                    'satuan': ctrlSatuan.text.trim().isEmpty
                        ? 'kg'
                        : ctrlSatuan.text.trim(),
                    'harga': double.tryParse(ctrlHarga.text
                            .trim()
                            .replaceAll('.', '')
                            .replaceAll(',', '.')) ??
                        0.0,
                    'qtyRab': double.tryParse(
                            ctrlQtyRab.text.trim().replaceAll(',', '.')) ??
                        0.0,
                    'stokMinimum': double.tryParse(
                            ctrlStokMin.text.trim().replaceAll(',', '.')) ??
                        0.0,
                  });
                },
                icon: const Icon(Icons.save_outlined, size: 18),
                label: Text(bahanAwal == null
                    ? 'Simpan Bahan Produksi'
                    : 'Simpan Perubahan'),
              ),
            ],
          );
        },
      ),
    );
    if (r == null || !mounted) return;
    final id =
        (bahanAwal?['id'] as num?)?.toInt() ?? MasterOffline.idSementaraBaru();
    final harga = (r['harga'] as num?)?.toDouble() ?? 0.0;
    final qtyRab = (r['qtyRab'] as num?)?.toDouble() ?? 0.0;
    final stokMin = (r['stokMinimum'] as num?)?.toDouble() ?? 0.0;
    final stokLama = (bahanAwal?['stokSistem'] as num?)?.toDouble() ?? 0.0;
    final bahan = <String, dynamic>{
      'id': id,
      'kategori': '${r['kategori']}',
      'nama': '${r['nama']}',
      'satuan': '${r['satuan']}',
      'qtyRab': qtyRab,
      'hargaSatuan': harga,
      'jumlahRab': qtyRab * harga,
      'stokMinimum': stokMin,
      'stokSistem': stokLama,
      'statusStok': stokLama <= 0.0001
          ? 'HABIS'
          : (stokLama <= stokMin ? 'PERLU_BELI' : 'AMAN'),
      'aktif': true,
    };
    setStateIfMounted(() {
      final idx = _bahanStok.indexWhere((e) => e['id'] == id);
      if (idx >= 0) {
        _bahanStok[idx] = bahan;
      } else {
        _bahanStok.insert(0, bahan);
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_bahan_simpan',
        body: {
          if (id > 0) 'id': id,
          'kategori': '${r['kategori']}',
          'nama': '${r['nama']}',
          'satuan': '${r['satuan']}',
          'harga_satuan': harga,
          'qty_rab': qtyRab,
          'jumlah_rab': qtyRab * harga,
          'stok_minimum': stokMin,
        },
        kunci: 'dapur_bahan:$id',
        idLokal: id < 0 ? id : null,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  /// Konfirmasi & eksekusi **Hapus Data / Riwayat** secara Local-First (`0 ms` optimistic + outbox)
  /// untuk seluruh tab modul Dapur & Catering Pondok.
  Future<void> _konfirmasiHapusItemDapur({
    required String judulDialog,
    required String labelItem,
    required String aksiApi,
    required String prefixKunci,
    required Map<String, dynamic> row,
    required void Function(int id) hapusDariStateLokal,
  }) async {
    final id = (row['id'] as num?)?.toInt() ?? 0;
    final yakin = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(judulDialog),
        content: Text('Yakin ingin menghapus "$labelItem"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (yakin != true || !mounted) return;

    setStateIfMounted(() => hapusDariStateLokal(id));
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    if (id <= 0) {
      return;
    }
    try {
      await prosesSimpanMaster(
        context,
        aksi: aksiApi,
        body: {'id': id},
        kunci: '$prefixKunci:hapus:$id',
        hapusLokal: true,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogBuatPoPurchasing() async {
    final tglButuhCtrl = TextEditingController(text: _hariIniIso());
    final pemasokCtrl =
        TextEditingController(text: 'Bagian Purchasing Pondok (Dinda Siti Maisaroh)');
    String katBelanja = 'SAYURAN & SEMBAKO';
    final catatanCtrl =
        TextEditingController(text: 'Pengadaan bahan baku produksi dapur catering');

    final itemsPo = <Map<String, dynamic>>[];
    // Otomatis sarankan bahan yang stoknya menipis / habis bila ada
    for (final b in _bahanStok.where(
        (x) => x['statusStok'] == 'HABIS' || x['statusStok'] == 'PERLU_BELI').take(5)) {
      final qtyDefault =
          ((b['qtyRab'] as num?)?.toDouble() ?? 4.0) / 4.0; // estimasi 1 pekan
      final qtyBulat = qtyDefault < 1 ? 5.0 : qtyDefault.ceilToDouble();
      final harga = (b['hargaSatuan'] as num?)?.toDouble() ?? 0;
      itemsPo.add({
        'bahan_id': b['id'],
        'bahanId': b['id'],
        'namaBahan': b['nama'],
        'kategori': b['kategori'],
        'qtyPesan': qtyBulat,
        'qty_pesan': qtyBulat,
        'satuan': b['satuan'],
        'hargaEstimasi': harga,
        'harga_estimasi': harga,
        'subtotal': qtyBulat * harga,
      });
    }

    Map<String, dynamic>? bahanPilih =
        _bahanStok.isNotEmpty ? _bahanStok.first : null;
    final qtyCtrl = TextEditingController(text: '10');
    final hargaCtrl = TextEditingController(
      text:
          '${((bahanPilih?['hargaSatuan'] as num?)?.toDouble() ?? 0).round()}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final totalEst = itemsPo.fold<double>(
              0,
              (acc, it) =>
                  acc + ((it['subtotal'] as num?)?.toDouble() ?? 0));
          return AlertDialog(
            title: const Text(
                'Buat Purchase Order (PO) Catering ke Bagian Purchasing'),
            content: SizedBox(
              width: 720,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tglButuhCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tanggal Dibutuhkan Dapur (YYYY-MM-DD)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: katBelanja,
                            decoration: const InputDecoration(
                              labelText: 'Kelompok Pengadaan',
                              border: OutlineInputBorder(),
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: 'SAYURAN & LAUK BASAH',
                                  child: Text('Sayuran & Lauk Basah')),
                              DropdownMenuItem(
                                  value: 'SEMBAKO & BAHAN KERING',
                                  child: Text('Sembako & Bahan Kering')),
                              DropdownMenuItem(
                                  value: 'SAYURAN & SEMBAKO',
                                  child: Text('Gabungan Sayuran & Sembako')),
                            ],
                            onChanged: (v) {
                              if (v != null) setModal(() => katBelanja = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: pemasokCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tujuan Purchasing / Vendor Penyedia',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: catatanCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Catatan Pengajuan PO Catering',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const Divider(height: 22),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Tambah Rincian Bahan Produksi yang Dipesan:',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            setModal(() {
                              final existingIds = itemsPo
                                  .map((e) => '${e['bahanId'] ?? e['bahan_id']}')
                                  .toSet();
                              for (final b in _bahanStok) {
                                final idB = '${b['id']}';
                                if (existingIds.contains(idB)) continue;
                                final stokNow =
                                    (b['stokSistem'] as num?)?.toDouble() ?? 0;
                                final qtyRabBln =
                                    (b['qtyRab'] as num?)?.toDouble() ?? 0;
                                final kebutuhanPekan = qtyRabBln / 4.0;
                                final kekurangan = kebutuhanPekan - stokNow;
                                if (kekurangan > 0.25) {
                                  final qtySaran = kekurangan.ceilToDouble();
                                  final h =
                                      (b['hargaSatuan'] as num?)?.toDouble() ??
                                          0;
                                  itemsPo.add({
                                    'bahan_id': b['id'],
                                    'bahanId': b['id'],
                                    'namaBahan': b['nama'],
                                    'kategori': b['kategori'],
                                    'qtyPesan': qtySaran,
                                    'qty_pesan': qtySaran,
                                    'satuan': b['satuan'],
                                    'hargaEstimasi': h,
                                    'harga_estimasi': h,
                                    'subtotal': qtySaran * h,
                                  });
                                }
                              }
                            });
                          },
                          icon: const Icon(Icons.auto_awesome_outlined,
                              size: 16),
                          label: const Text(
                            'Auto-Hitung Kebutuhan 7 Hari (MRP)',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_bahanStok.isNotEmpty)
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: DropdownButtonFormField<int>(
                              value: (bahanPilih?['id'] as num?)?.toInt(),
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Pilih Bahan Produksi (74 Item RAB)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: _bahanStok
                                  .map((b) => DropdownMenuItem<int>(
                                        value: (b['id'] as num?)?.toInt(),
                                        child: Text(
                                          '[${b['kategori']}] ${b['nama']} — Stok: ${b['stokSistem']} ${b['satuan']}',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (id) {
                                for (final b in _bahanStok) {
                                  if ((b['id'] as num?)?.toInt() == id) {
                                    setModal(() {
                                      bahanPilih = b;
                                      hargaCtrl.text =
                                          '${((b['hargaSatuan'] as num?)?.toDouble() ?? 0).round()}';
                                    });
                                    break;
                                  }
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 95,
                            child: TextField(
                              controller: qtyCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText:
                                    'Qty (${bahanPilih?['satuan'] ?? ''})',
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 130,
                            child: TextField(
                              controller: hargaCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Harga Est. (Rp)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              if (bahanPilih == null) return;
                              final q =
                                  double.tryParse(qtyCtrl.text.trim()) ?? 1;
                              final h =
                                  double.tryParse(hargaCtrl.text.trim()) ?? 0;
                              setModal(() {
                                itemsPo.add({
                                  'bahan_id': bahanPilih!['id'],
                                  'bahanId': bahanPilih!['id'],
                                  'namaBahan': bahanPilih!['nama'],
                                  'kategori': bahanPilih!['kategori'],
                                  'qtyPesan': q,
                                  'qty_pesan': q,
                                  'satuan': bahanPilih!['satuan'],
                                  'hargaEstimasi': h,
                                  'harga_estimasi': h,
                                  'subtotal': q * h,
                                });
                              });
                            },
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('Tambah'),
                          ),
                        ],
                      ),
                    const SizedBox(height: 10),
                    if (itemsPo.isEmpty)
                      const Text(
                          'Belum ada item dipilih. Tambahkan minimal 1 bahan produksi.')
                    else
                      ...itemsPo.asMap().entries.map((e) {
                        final it = e.value;
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${it['namaBahan']} — ${_fmtAngka.format(it['qtyPesan'])} ${it['satuan']} x ${_rpDapur.format(it['hargaEstimasi'])}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                              'Subtotal Estimasi: ${_rpDapur.format(it['subtotal'])}'),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.red),
                            onPressed: () =>
                                setModal(() => itemsPo.removeAt(e.key)),
                          ),
                        );
                      }),
                    const Divider(),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'Total Estimasi PO (${itemsPo.length} Item): ${_rpDapur.format(totalEst)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: Color(0xFF047857),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Batal')),
              FilledButton.icon(
                onPressed: () {
                  if (itemsPo.isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                icon: const Icon(Icons.send_outlined),
                label: const Text('Kirim PO ke Purchasing (Local-First)'),
              ),
            ],
          );
        },
      ),
    );

    if (ok != true || !mounted || itemsPo.isEmpty) return;

    final idLokal = MasterOffline.idSementaraBaru();
    final totalEst = itemsPo.fold<double>(
        0, (acc, it) => acc + ((it['subtotal'] as num?)?.toDouble() ?? 0));
    final rowLokal = <String, dynamic>{
      'id': idLokal,
      'nomorPo': 'PO-DPR/AUTO/${DateTime.now().millisecondsSinceEpoch % 10000}',
      'tanggalPo': _hariIniIso(),
      'tanggalDibutuhkan': tglButuhCtrl.text.trim(),
      'kategoriBelanja': katBelanja,
      'pemasok': pemasokCtrl.text.trim(),
      'divisiPemohon': 'CATERING FORMAL',
      'status': 'DIAJUKAN_PURCHASING',
      'totalItem': itemsPo.length,
      'totalEstimasi': totalEst,
      'catatan': catatanCtrl.text.trim(),
      'items': itemsPo,
    };

    setStateIfMounted(() => _poPurchasingList.insert(0, rowLokal));
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_po_purchasing_simpan',
        body: {
          'tanggal_po': _hariIniIso(),
          'tanggal_dibutuhkan': tglButuhCtrl.text.trim(),
          'kategori_belanja': katBelanja,
          'pemasok': pemasokCtrl.text.trim(),
          'catatan': catatanCtrl.text.trim(),
          'status': 'DIAJUKAN_PURCHASING',
          'items': itemsPo,
        },
        kunci: 'dapur_po:$idLokal',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _ubahStatusPo(Map<String, dynamic> po, String statusBaru) async {
    setStateIfMounted(() {
      final idx = _poPurchasingList.indexWhere((x) => x['id'] == po['id']);
      if (idx >= 0) {
        _poPurchasingList[idx] = {...po, 'status': statusBaru};
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_po_purchasing_status',
        body: {
          'id': po['id'],
          'status': statusBaru,
        },
        kunci: 'dapur_po_status:${po['id']}:$statusBaru',
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  /// Mencetak dokumen resmi **Purchase Order (PO) Catering ke Bagian Purchasing** dalam format PDF A4.
  Future<void> _cetakPdfPoPurchasing(Map<String, dynamic> po) async {
    final doc = pw.Document();
    final items = ((po['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final nomor = '${po['nomorPo'] ?? 'PO-DPR'}';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
        build: (_) => [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text(
                'PONDOK PESANTREN AL-BAHJAH BOGOR — UNIT DAPUR & CATERING',
                style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.green900,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'FORMULIR PENGAJUAN PURCHASE ORDER (PO) PENGADAAN BAHAN PRODUKSI KE PURCHASING',
                style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700),
              ),
              pw.SizedBox(height: 6),
              pw.Container(height: 1.5, color: PdfColors.green900),
              pw.SizedBox(height: 12),
            ],
          ),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('Nomor PO : $nomor',
                      style: pw.TextStyle(
                          fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Tanggal Pengajuan : ${po['tanggalPo'] ?? '-'}',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.Text(
                      'Tanggal Dibutuhkan Dapur : ${po['tanggalDibutuhkan'] ?? '-'}',
                      style: const pw.TextStyle(fontSize: 10)),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Tujuan : ${po['pemasok'] ?? 'Bagian Purchasing'}',
                      style: pw.TextStyle(
                          fontSize: 10, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Kategori : ${po['kategoriBelanja'] ?? '-'}',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.Text('Status : ${po['status'] ?? '-'}',
                      style: const pw.TextStyle(fontSize: 10)),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          if (items.isEmpty)
            pw.Text(
              'Total Item: ${po['totalItem'] ?? 0} item  |  Estimasi Nilai PO: ${_rpDapur.format(po['totalEstimasi'] ?? 0)}',
              style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
            )
          else
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration:
                  const pw.BoxDecoration(color: PdfColors.green800),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headers: const [
                'No',
                'Nama Bahan Produksi',
                'Kategori',
                'Qty Pesan',
                'Satuan',
                'Harga Estimasi',
                'Subtotal'
              ],
              data: items.asMap().entries.map((e) {
                final it = e.value;
                final q =
                    (it['qtyPesan'] ?? it['qty_pesan'] ?? 0) as num? ?? 0;
                final h = (it['hargaEstimasi'] ?? it['harga_estimasi'] ?? 0)
                        as num? ??
                    0;
                final sub = (it['subtotal'] as num?) ?? (q * h);
                return [
                  '${e.key + 1}',
                  '${it['namaBahan'] ?? '-'}',
                  '${it['kategori'] ?? '-'}',
                  _fmtAngka.format(q),
                  '${it['satuan'] ?? '-'}',
                  _rpDapur.format(h),
                  _rpDapur.format(sub),
                ];
              }).toList(),
            ),
          pw.SizedBox(height: 10),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'TOTAL ESTIMASI PO : ${_rpDapur.format(po['totalEstimasi'] ?? 0)}',
              style: pw.TextStyle(
                  fontSize: 11.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.green900),
            ),
          ),
          if ('${po['catatan'] ?? ''}'.trim().isNotEmpty) ...[
            pw.SizedBox(height: 8),
            pw.Text('Catatan Dapur : ${po['catatan']}',
                style: const pw.TextStyle(fontSize: 9.5)),
          ],
          pw.SizedBox(height: 28),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.SizedBox(
                width: 150,
                child: pw.Column(children: [
                  pw.Text('Diajukan Oleh (Dapur),',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 46),
                  pw.Text('( Koordinator Catering )',
                      style: pw.TextStyle(
                          fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                ]),
              ),
              pw.SizedBox(
                width: 150,
                child: pw.Column(children: [
                  pw.Text('Diverifikasi Purchasing,',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 46),
                  pw.Text('( Bagian Purchasing )',
                      style: pw.TextStyle(
                          fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                ]),
              ),
              pw.SizedBox(
                width: 150,
                child: pw.Column(children: [
                  pw.Text('Mengetahui Ekopel,',
                      style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 46),
                  pw.Text('( Kepala Ekopel )',
                      style: pw.TextStyle(
                          fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                ]),
              ),
            ],
          ),
        ],
      ),
    );

    await Printing.layoutPdf(
      name: 'PO_Catering_${nomor.replaceAll('/', '-')}.pdf',
      onLayout: (_) async => doc.save(),
    );
  }

  Future<void> _dialogPembelianAtauPemakaian({required bool isPembelian}) async {
    if (_bahanStok.isEmpty) return;
    Map<String, dynamic> bahanPilih = _bahanStok.first;
    final qtyCtrl = TextEditingController(text: '5');
    final hargaCtrl = TextEditingController(
      text: '${((bahanPilih['hargaSatuan'] as num?)?.toDouble() ?? 0).round()}',
    );
    final pemasokAtauSumberCtrl = TextEditingController(
      text: isPembelian ? 'Belanja Pasar / Supplier Dapur' : 'MASAK HARIAN',
    );
    final ketCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(isPembelian
              ? 'Catat Pembelian Bahan Produksi (Tambah Stok)'
              : 'Catat Pemakaian Bahan Masak (Kurangi Stok)'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  value: (bahanPilih['id'] as num?)?.toInt(),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Pilih Bahan Produksi *',
                    border: OutlineInputBorder(),
                  ),
                  items: _bahanStok
                      .map((b) => DropdownMenuItem<int>(
                            value: (b['id'] as num?)?.toInt(),
                            child: Text(
                              '${b['nama']} (Stok: ${b['stokSistem']} ${b['satuan']})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (id) {
                    for (final b in _bahanStok) {
                      if ((b['id'] as num?)?.toInt() == id) {
                        setModal(() {
                          bahanPilih = b;
                          hargaCtrl.text =
                              '${((b['hargaSatuan'] as num?)?.toDouble() ?? 0).round()}';
                        });
                        break;
                      }
                    }
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Jumlah (${bahanPilih['satuan']}) *',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    if (isPembelian) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: hargaCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Harga Satuan (Rp)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: pemasokAtauSumberCtrl,
                  decoration: InputDecoration(
                    labelText:
                        isPembelian ? 'Pemasok / Toko' : 'Keperluan Masak',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ketCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Keterangan',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Simpan Lokal & Sinkron')),
          ],
        ),
      ),
    );

    if (ok != true || !mounted) return;
    final idLokal = MasterOffline.idSementaraBaru();
    final qty =
        double.tryParse(qtyCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    if (qty <= 0) return;
    final harga = double.tryParse(hargaCtrl.text.trim()) ?? 0;

    setStateIfMounted(() {
      final idxB =
          _bahanStok.indexWhere((x) => x['id'] == bahanPilih['id']);
      if (idxB >= 0) {
        final lama =
            (_bahanStok[idxB]['stokSistem'] as num?)?.toDouble() ?? 0;
        final baru = isPembelian ? lama + qty : (lama - qty);
        _bahanStok[idxB] = {
          ..._bahanStok[idxB],
          'stokSistem': baru,
        };
      }
      if (isPembelian) {
        _pembelianList.insert(0, {
          'id': idLokal,
          'tanggal': _hariIniIso(),
          'bahanId': bahanPilih['id'],
          'namaBahan': bahanPilih['nama'],
          'qty': qty,
          'satuan': bahanPilih['satuan'],
          'hargaSatuan': harga,
          'total': qty * harga,
          'pemasok': pemasokAtauSumberCtrl.text.trim(),
          'keterangan': ketCtrl.text.trim(),
        });
      } else {
        _pemakaianList.insert(0, {
          'id': idLokal,
          'tanggal': _hariIniIso(),
          'bahanId': bahanPilih['id'],
          'namaBahan': bahanPilih['nama'],
          'qty': qty,
          'satuan': bahanPilih['satuan'],
          'sumber': pemasokAtauSumberCtrl.text.trim(),
          'keterangan': ketCtrl.text.trim(),
        });
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: isPembelian ? 'dapur_pembelian_simpan' : 'dapur_pemakaian_simpan',
        body: {
          'tanggal': _hariIniIso(),
          'bahan_id': bahanPilih['id'],
          'qty': qty,
          if (isPembelian) 'harga_satuan': harga,
          if (isPembelian) 'pemasok': pemasokAtauSumberCtrl.text.trim(),
          if (!isPembelian) 'sumber': pemasokAtauSumberCtrl.text.trim(),
          'keterangan': ketCtrl.text.trim(),
        },
        kunci:
            '${isPembelian ? "dapur_beli" : "dapur_pakai"}:$idLokal',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogStokOpnameDapur() async {
    if (_bahanStok.isEmpty) return;
    String jenisSo = 'HARIAN';
    Map<String, dynamic> bahanPilih = _bahanStok.first;
    final fisikCtrl = TextEditingController(
      text: '${bahanPilih['stokSistem'] ?? 0}',
    );
    final ketCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title:
              const Text('Stok Opname (SO) Dapur — Harian, Pekanan & Bulanan'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: jenisSo,
                  decoration: const InputDecoration(
                    labelText: 'Periode Stok Opname (SO) *',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'HARIAN',
                        child: Text('SO HARIAN (Bahan Basah / Lauk Harian)')),
                    DropdownMenuItem(
                        value: 'PEKANAN',
                        child: Text('SO PEKANAN (Evaluasi Mingguan Dapur)')),
                    DropdownMenuItem(
                        value: 'BULANAN',
                        child: Text('SO BULANAN (Tutup Buku Sembako & RAB)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setModal(() => jenisSo = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: (bahanPilih['id'] as num?)?.toInt(),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Pilih Bahan Produksi *',
                    border: OutlineInputBorder(),
                  ),
                  items: _bahanStok
                      .map((b) => DropdownMenuItem<int>(
                            value: (b['id'] as num?)?.toInt(),
                            child: Text(
                              '${b['nama']} — Stok Sistem: ${b['stokSistem']} ${b['satuan']}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (id) {
                    for (final b in _bahanStok) {
                      if ((b['id'] as num?)?.toInt() == id) {
                        setModal(() {
                          bahanPilih = b;
                          fisikCtrl.text = '${b['stokSistem'] ?? 0}';
                        });
                        break;
                      }
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: fisikCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText:
                        'Hasil Hitung Stok Fisik (${bahanPilih['satuan']}) *',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ketCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Selisih / Kondisi Bahan',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Simpan SO & Sesuaikan Stok')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    final idLokal = MasterOffline.idSementaraBaru();
    final sistem = (bahanPilih['stokSistem'] as num?)?.toDouble() ?? 0;
    final fisik =
        double.tryParse(fisikCtrl.text.trim().replaceAll(',', '.')) ?? 0;

    setStateIfMounted(() {
      _soList.insert(0, {
        'id': idLokal,
        'jenisSo': jenisSo,
        'tanggal': _hariIniIso(),
        'bahanId': bahanPilih['id'],
        'namaBahan': bahanPilih['nama'],
        'stokSistem': sistem,
        'stokFisik': fisik,
        'selisih': fisik - sistem,
        'keterangan': ketCtrl.text.trim(),
      });
      final idxB =
          _bahanStok.indexWhere((x) => x['id'] == bahanPilih['id']);
      if (idxB >= 0) {
        _bahanStok[idxB] = {..._bahanStok[idxB], 'stokSistem': fisik};
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_so_simpan',
        body: {
          'jenis_so': jenisSo,
          'tanggal': _hariIniIso(),
          'bahan_id': bahanPilih['id'],
          'stok_fisik': fisik,
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'dapur_so:$idLokal',
        idLokal: idLokal,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _dialogAsetDapur({Map<String, dynamic>? asetAwal}) async {
    final namaCtrl = TextEditingController(text: '${asetAwal?['nama'] ?? ''}');
    String kategori = '${asetAwal?['kategori'] ?? 'PERALATAN MASAK'}';
    final jmlCtrl = TextEditingController(text: '${asetAwal?['jumlah'] ?? 1}');
    final satCtrl =
        TextEditingController(text: '${asetAwal?['satuan'] ?? 'Unit'}');
    String kondisi = '${asetAwal?['kondisi'] ?? 'BAIK'}';
    final lokasiCtrl =
        TextEditingController(text: '${asetAwal?['lokasi'] ?? 'Dapur Utama'}');
    final ketCtrl =
        TextEditingController(text: '${asetAwal?['keterangan'] ?? ''}');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(asetAwal == null
              ? 'Tambah Inventory Aset Alat Dapur'
              : 'Ubah Inventory Aset Alat Dapur'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: namaCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nama Alat / Aset Dapur *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: kategori,
                        decoration: const InputDecoration(
                          labelText: 'Kategori Alat',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                              value: 'PERALATAN MASAK',
                              child: Text('Peralatan Masak')),
                          DropdownMenuItem(
                              value: 'PERALATAN SAJI',
                              child: Text('Peralatan Saji / Ompreng')),
                          DropdownMenuItem(
                              value: 'PENDINGIN',
                              child: Text('Chiller / Freezer')),
                          DropdownMenuItem(
                              value: 'DISTRIBUSI',
                              child: Text('Troli / Distribusi')),
                        ],
                        onChanged: (v) {
                          if (v != null) setModal(() => kategori = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: kondisi,
                        decoration: const InputDecoration(
                          labelText: 'Kondisi Fisik',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'BAIK', child: Text('BAIK')),
                          DropdownMenuItem(
                              value: 'RUSAK RINGAN',
                              child: Text('RUSAK RINGAN')),
                          DropdownMenuItem(
                              value: 'PERLU GANTI',
                              child: Text('PERLU GANTI')),
                        ],
                        onChanged: (v) {
                          if (v != null) setModal(() => kondisi = v);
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
                        controller: jmlCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Jumlah *',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: satCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Satuan',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: lokasiCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Lokasi Penempatan',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ketCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Keterangan',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Simpan Aset Dapur')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted || namaCtrl.text.trim().isEmpty) return;

    final id =
        (asetAwal?['id'] as num?)?.toInt() ?? MasterOffline.idSementaraBaru();
    final jml = int.tryParse(jmlCtrl.text.trim()) ?? 1;
    final rowLokal = <String, dynamic>{
      'id': id,
      'nama': namaCtrl.text.trim(),
      'kategori': kategori,
      'jumlah': jml,
      'satuan': satCtrl.text.trim(),
      'kondisi': kondisi,
      'lokasi': lokasiCtrl.text.trim(),
      'keterangan': ketCtrl.text.trim(),
    };

    setStateIfMounted(() {
      final idx = _asetDapur.indexWhere((x) => x['id'] == id);
      if (idx >= 0) {
        _asetDapur[idx] = rowLokal;
      } else {
        _asetDapur.insert(0, rowLokal);
      }
    });
    await _simpanSnapshotBundleLokal();
    if (!mounted) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'dapur_aset_simpan',
        body: {
          if (id > 0) 'id': id,
          'nama': namaCtrl.text.trim(),
          'kategori': kategori,
          'jumlah': jml,
          'satuan': satCtrl.text.trim(),
          'kondisi': kondisi,
          'lokasi': lokasiCtrl.text.trim(),
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'dapur_aset:$id',
        idLokal: id < 0 ? id : null,
      );
      await _muatBundleLocalFirst();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  // =========================================================================
  // RENDER UTAMA
  // =========================================================================

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.dapurCatering,
      judul: 'Sistem Dapur & Catering Pondok (Local-First POS)',
      subjudul:
          'Porsi Harian, Pesanan Divisi, Kegiatan Pondok, Jadwal 3x Makan, Resep, Stok RAB, PO Purchasing & SO',
      scrollable: false,
      actionsAppBar: [
        const IndikatorSinkronMaster(),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Sinkron Ulang',
          onPressed: _muatBundleLocalFirst,
        ),
      ],
      aksiHeader: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const IndikatorSinkronMaster(),
          if (_modeOfflineCache)
            Chip(
              avatar: const Icon(Icons.offline_bolt_outlined,
                  size: 16, color: Color(0xFFB45309)),
              label: const Text(
                'Mode Offline Aktif — Data Tersimpan di Perangkat',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
              backgroundColor: const Color(0xFFFEF3C7),
            ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF047857),
            ),
            onPressed: _dialogBuatPoPurchasing,
            icon: const Icon(Icons.shopping_bag_outlined, size: 18),
            label: const Text('+ Buat PO ke Purchasing'),
          ),
          OutlinedButton.icon(
            onPressed: () => _dialogTambahBahanBaku(),
            icon: const Icon(Icons.add_outlined, size: 18),
            label: const Text('+ Tambah Bahan Produksi'),
          ),
          OutlinedButton.icon(
            onPressed: _dialogStokOpnameDapur,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('+ Input SO Dapur'),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = constraints.maxWidth < 680;
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TabBar(
                  controller: _tab,
                  isScrollable: true,
                  tabAlignment: isMobile ? TabAlignment.start : null,
                  labelColor: AppColors.primary,
                  tabs: [
                    const Tab(text: '1. Porsi Harian & RAB'),
                    Tab(
                        text:
                            '2. Pesanan Divisi & Kegiatan (${_pesananDivisi.length + _kegiatanPondok.length})'),
                    Tab(
                        text:
                            '3. Jadwal 3x Makan & Daftar Hadir (${_jadwalMenu.length})'),
                    Tab(text: '4. Master Menu & Resep (${_menuList.length})'),
                    Tab(
                        text:
                            '5. Stok Bahan, PO Purchasing & Belanja (${_bahanStok.length})'),
                    Tab(
                        text:
                            '6. SO Harian/Pekanan/Bulanan & Aset (${_asetDapur.length})'),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: _memuat && _bahanStok.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null && _bahanStok.isEmpty
                          ? Center(child: Text(_error!))
                          : TabBarView(
                              controller: _tab,
                              children: [
                                _tabPorsiDanRingkasan(
                                    lebarTersedia: constraints.maxWidth),
                                _tabPesananDivisiDanKegiatan(),
                                _tabJadwalDanKehadiran(),
                                _tabMasterMenuDanResep(),
                                _tabStokPoDanPembelian(),
                                _tabSoDanAsetDapur(),
                              ],
                            ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tabPorsiDanRingkasan({double lebarTersedia = 900}) {
    final isMobile = lebarTersedia < 580;
    final lebarMetrik = isMobile ? double.infinity : 265.0;
    final totalPorsiHari = _porsiTarget.fold<double>(
        0, (s, r) => s + ((r['porsiPerHari'] as num?)?.toDouble() ?? 0));
    final totalPorsiBulan = _porsiTarget.fold<int>(
        0, (s, r) => s + ((r['totalPorsi'] as num?)?.toInt() ?? 0));
    final totalRabBahan = _bahanStok.fold<double>(
        0, (s, b) => s + ((b['jumlahRab'] as num?)?.toDouble() ?? 0));
    final belanjaBulanIni =
        (_ringkasan['belanjaBulanIni'] as num?)?.toDouble() ?? 0;

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _kartuMetrik(
              'Porsi Harian (Santri & Pejuang)',
              '${_fmtAngka.format(totalPorsiHari.round())} Porsi/Hari',
              'Total ${_fmtAngka.format(totalPorsiBulan)} porsi/bulan',
              Icons.restaurant_outlined,
              const Color(0xFF047857),
              lebar: lebarMetrik,
            ),
            _kartuMetrik(
              'Plafon RAB Bahan Baku / Bulan',
              _rpDapur.format(totalRabBahan),
              '${_bahanStok.length} item Sayuran/Lauk & Sembako',
              Icons.account_balance_wallet_outlined,
              const Color(0xFF0284C7),
              lebar: lebarMetrik,
            ),
            _kartuMetrik(
              'Realisasi Belanja Bulan Ini',
              _rpDapur.format(belanjaBulanIni),
              'PO Purchasing aktif: ${_poPurchasingList.length} dokumen',
              Icons.shopping_cart_checkout,
              const Color(0xFF7C3AED),
              lebar: lebarMetrik,
            ),
            _kartuMetrik(
              'Bahan Perlu Beli / Stok Menipis',
              '${_bahanStok.where((b) => b['statusStok'] != 'AMAN').length} Bahan',
              'Siap diajukan ke PO Purchasing',
              Icons.warning_amber_rounded,
              const Color(0xFFD97706),
              lebar: lebarMetrik,
            ),
          ],
        ),
        const SizedBox(height: 16),
        AppSectionCard(
          judul: 'Bahan Perlu Beli (5 teratas)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _bahanStok
                .where((b) => b['statusStok'] != 'AMAN')
                .take(5)
                .map((b) {
                  final stok = (b['stokSistem'] as num?)?.toDouble() ?? 0;
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${b['nama'] ?? '-'}'),
                    subtitle: Text(
                        'Stok: ${_fmtAngka.format(stok)} ${b['satuan'] ?? ''} • ${b['statusStok'] ?? '-'}'),
                    trailing: const Icon(Icons.shopping_cart_outlined, size: 18),
                  );
                }).toList(),
          ),
        ),
        const SizedBox(height: 16),
        AppSectionCard(
          judul: 'Info Porsi Harian Pejuang & Santri (Proyeksi RAB Catering)',
          aksiJudul: OutlinedButton.icon(
            onPressed: () => _dialogUbahPorsi(),
            icon: const Icon(Icons.add, size: 17),
            label: const Text('Tambah Kelompok'),
          ),
          child: Column(
            children: _porsiTarget.map((r) {
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: CircleAvatar(
                  backgroundColor:
                      const Color(0xFF047857).withValues(alpha: 0.12),
                  child: const Icon(Icons.groups_outlined,
                      color: Color(0xFF047857)),
                ),
                title: Text(
                  '${r['kategori']} — ${r['jumlahOrang']} Orang x ${r['makanPerHari']}x Makan/Hari (${r['jumlahHari']} Hari)',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'Porsi Harian: ${_fmtAngka.format(((r['porsiPerHari'] as num?)?.toDouble() ?? 0).round())} porsi/hari  •  '
                  'Bulanan: ${_fmtAngka.format(r['totalPorsi'] ?? 0)} porsi  •  '
                  'Harga: ${_rpDapur.format(r['hargaPorsi'] ?? 4000)}/porsi  •  '
                  'Anggaran: ${_rpDapur.format(r['biayaPeriode'] ?? 0)}/bln',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Sesuaikan Jumlah Orang / Porsi',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _dialogUbahPorsi(row: r),
                    ),
                    IconButton(
                      tooltip: 'Hapus Kelompok Porsi',
                      icon: const Icon(Icons.delete_outline,
                          color: Colors.red),
                      onPressed: () => _konfirmasiHapusItemDapur(
                        judulDialog: 'Hapus Kelompok Porsi Harian',
                        labelItem: '${r['kategori']}',
                        aksiApi: 'dapur_porsi_hapus',
                        prefixKunci: 'dapur_porsi',
                        row: r,
                        hapusDariStateLokal: (id) =>
                            _porsiTarget.removeWhere((x) => x['id'] == id),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _tabPesananDivisiDanKegiatan() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        AppSectionCard(
          judul:
              'Info Kegiatan Pondok & Request Menu Khusus (${_kegiatanPondok.length})',
          aksiJudul: FilledButton.tonalIcon(
            onPressed: _dialogKegiatanPondok,
            icon: const Icon(Icons.event_available_outlined, size: 17),
            label: const Text('+ Kegiatan & Request Menu'),
          ),
          child: _kegiatanPondok.isEmpty
              ? const Text(
                  'Belum ada kegiatan khusus pondok tercatat. Klik "+ Kegiatan & Request Menu" bila ada acara pondok.')
              : Column(
                  children: _kegiatanPondok
                      .map((k) => ListTile(
                            leading: const Icon(Icons.celebration_outlined,
                                color: Color(0xFFD97706)),
                            title: Text(
                              '${k['namaKegiatan']} (${k['jumlahPorsi']} Porsi)',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              'Tanggal: ${k['tanggalMulai']} s/d ${k['tanggalSelesai']}  •  Request Menu: ${k['requestMenu']}',
                            ),
                            trailing: IconButton(
                              tooltip: 'Hapus Kegiatan Pondok',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: () => _konfirmasiHapusItemDapur(
                                judulDialog: 'Hapus Kegiatan Pondok',
                                labelItem: '${k['namaKegiatan']}',
                                aksiApi: 'dapur_kegiatan_hapus',
                                prefixKunci: 'dapur_kegiatan',
                                row: k,
                                hapusDariStateLokal: (id) => _kegiatanPondok
                                    .removeWhere((x) => x['id'] == id),
                              ),
                            ),
                          ))
                      .toList(),
                ),
        ),
        const SizedBox(height: 14),
        AppSectionCard(
          judul: 'Pesanan Konsumsi Antar Divisi (${_pesananDivisi.length})',
          aksiJudul: FilledButton.tonalIcon(
            onPressed: _dialogPesananDivisi,
            icon: const Icon(Icons.add_business_outlined, size: 17),
            label: const Text('+ Pesanan Divisi'),
          ),
          child: _pesananDivisi.isEmpty
              ? const Text('Belum ada pesanan konsumsi divisi.')
              : Column(
                  children: _pesananDivisi
                      .map((p) => ListTile(
                            leading: const Icon(Icons.room_service_outlined,
                                color: Color(0xFF0284C7)),
                            title: Text(
                              'Divisi ${p['divisi']} — ${p['jumlahPorsi']} Porsi (${p['menu']})',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              'Tanggal: ${p['tanggal']}  •  Total: ${_rpDapur.format(p['total'] ?? 0)}  •  Status: ${p['status']}',
                            ),
                            trailing: IconButton(
                              tooltip: 'Hapus Pesanan Divisi',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: () => _konfirmasiHapusItemDapur(
                                judulDialog: 'Hapus Pesanan Divisi',
                                labelItem:
                                    'Divisi ${p['divisi']} — ${p['menu']}',
                                aksiApi: 'dapur_pesanan_divisi_hapus',
                                prefixKunci: 'dapur_pesanan_divisi',
                                row: p,
                                hapusDariStateLokal: (id) => _pesananDivisi
                                    .removeWhere((x) => x['id'] == id),
                              ),
                            ),
                          ))
                      .toList(),
                ),
        ),
      ],
    );
  }

  Widget _tabJadwalDanKehadiran() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        AppSectionCard(
          judul:
              'Jadwal Menu 3x Makan dalam Sehari — Pagi, Siang, Malam (${_jadwalMenu.length})',
          aksiJudul: FilledButton.icon(
            onPressed: _dialogJadwalMenu,
            icon: const Icon(Icons.calendar_month_outlined, size: 17),
            label: const Text('+ Jadwal Menu'),
          ),
          child: _jadwalMenu.isEmpty
              ? const Text('Belum ada jadwal menu makan harian.')
              : Column(
                  children: _jadwalMenu
                      .map((j) => ListTile(
                            leading: Chip(
                              label: Text(
                                _labelWaktu(j['waktuMakan']),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 11),
                              ),
                            ),
                            title: Text(
                              '${j['namaMenu']}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              'Tanggal: ${j['tanggal']}  •  Target: ${j['jumlahPorsi']} Porsi  ${'${j['keterangan'] ?? ''}'.isNotEmpty ? '• ${j['keterangan']}' : ''}',
                            ),
                            trailing: IconButton(
                              tooltip: 'Hapus Jadwal Menu',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: () => _konfirmasiHapusItemDapur(
                                judulDialog: 'Hapus Jadwal Menu Makan',
                                labelItem:
                                    '${j['tanggal']} (${_labelWaktu('${j['waktuMakan']}')}) — ${j['namaMenu']}',
                                aksiApi: 'dapur_jadwal_hapus',
                                prefixKunci: 'dapur_jadwal',
                                row: j,
                                hapusDariStateLokal: (id) =>
                                    _jadwalMenu.removeWhere((x) => x['id'] == id),
                              ),
                            ),
                          ))
                      .toList(),
                ),
        ),
        const SizedBox(height: 14),
        AppSectionCard(
          judul: 'Daftar Hadir Makan Santri & Pejuang (${_kehadiranMakan.length})',
          aksiJudul: FilledButton.tonalIcon(
            onPressed: _dialogDaftarHadirMakan,
            icon: const Icon(Icons.how_to_reg_outlined, size: 17),
            label: const Text('+ Catat Daftar Hadir Makan'),
          ),
          child: _kehadiranMakan.isEmpty
              ? const Text('Belum ada pencatatan daftar hadir makan hari ini.')
              : Column(
                  children: _kehadiranMakan
                      .map((h) => ListTile(
                            leading: const Icon(Icons.check_circle_outline,
                                color: Color(0xFF047857)),
                            title: Text(
                              '${h['tanggal']} [${_labelWaktu(h['waktuMakan'])}] — ${h['nama']}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text('${h['keterangan'] ?? h['statusHadir']}'),
                            trailing: IconButton(
                              tooltip: 'Hapus Riwayat Daftar Hadir Makan',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: () => _konfirmasiHapusItemDapur(
                                judulDialog: 'Hapus Daftar Hadir Makan',
                                labelItem: '${h['tanggal']} — ${h['nama']}',
                                aksiApi: 'dapur_kehadiran_hapus',
                                prefixKunci: 'dapur_kehadiran',
                                row: h,
                                hapusDariStateLokal: (id) => _kehadiranMakan
                                    .removeWhere((x) => x['id'] == id),
                              ),
                            ),
                          ))
                      .toList(),
                ),
        ),
      ],
    );
  }

  Widget _tabMasterMenuDanResep() {
    final opsiKategori = _opsiKategoriMenuLengkap();
    final kataCari = _cariMenuCtrl.text.trim().toLowerCase();
    final menuTersaring = _menuList.where((m) {
      final kodeKat = '${m['kategoriGizi'] ?? ''}'.trim().toUpperCase();
      if (_filterKategoriMenu != 'SEMUA' && kodeKat != _filterKategoriMenu) {
        return false;
      }
      if (kataCari.isEmpty) return true;
      final resepStr = (((m['resep'] as List?) ?? const []))
          .whereType<Map>()
          .map((r) => '${r['namaBahan'] ?? ''}')
          .join(' ');
      return '${m['nama']} $kodeKat ${_namaKategoriMenu(kodeKat)} $resepStr'
          .toLowerCase()
          .contains(kataCari);
    }).toList();

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: Text('Semua Kategori (${_menuList.length})'),
              selected: _filterKategoriMenu == 'SEMUA',
              onSelected: (_) =>
                  setStateIfMounted(() => _filterKategoriMenu = 'SEMUA'),
            ),
            for (final kat in opsiKategori)
              Builder(builder: (_) {
                final kode = kat['kode']!;
                final jml = _menuList
                    .where((m) =>
                        '${m['kategoriGizi'] ?? ''}'.trim().toUpperCase() ==
                        kode)
                    .length;
                if (jml == 0 &&
                    !_kategoriGizi.any(
                        (g) => '${g['kode']}'.trim().toUpperCase() == kode)) {
                  return const SizedBox.shrink();
                }
                return ChoiceChip(
                  avatar: const Icon(Icons.restaurant_outlined,
                      size: 15, color: Color(0xFF047857)),
                  label: Text('${kat['nama']} ($jml)'),
                  selected: _filterKategoriMenu == kode,
                  onSelected: (_) =>
                      setStateIfMounted(() => _filterKategoriMenu = kode),
                );
              }),
            ActionChip(
              avatar: const Icon(Icons.add, size: 16, color: Color(0xFF047857)),
              label: const Text('+ Kategori Menu Baru'),
              onPressed: () async {
                final baru = await _dialogTambahKategoriMenuBaru();
                if (baru != null) {
                  setStateIfMounted(
                      () => _filterKategoriMenu = baru['kode']!);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        AppSectionCard(
          judul:
              'Data Master Menu Catering, Kategori Menu & Komposisi Resep (${menuTersaring.length})',
          aksiJudul: Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _dialogTambahKategoriMenuBaru,
                icon: const Icon(Icons.category_outlined, size: 17),
                label: const Text('+ Kategori Menu'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF047857),
                ),
                onPressed: () => _dialogMasterMenuDanResep(),
                icon: const Icon(Icons.restaurant_menu_outlined, size: 17),
                label: const Text('+ Master Menu & Resep'),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _cariMenuCtrl,
                onChanged: (_) => setStateIfMounted(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText:
                      'Cari nama menu, kategori menu, atau bahan/bumbu di dalam resep...',
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: _cariMenuCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _cariMenuCtrl.clear();
                            setStateIfMounted(() {});
                          },
                        ),
                ),
              ),
              const SizedBox(height: 10),
              if (menuTersaring.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Belum ada master menu pada kategori/pencarian ini.'),
                )
              else
                ...menuTersaring.map((m) {
                  final resep = ((m['resep'] as List?) ?? const [])
                      .whereType<Map>()
                      .toList();
                  final kodeKat = '${m['kategoriGizi'] ?? 'PROTEIN'}';
                  final labelKat = _namaKategoriMenu(kodeKat);
                  final porsiBasis =
                      ((m['porsiBasis'] as num?)?.toInt() ?? 0) > 0
                          ? (m['porsiBasis'] as num).toInt()
                          : 1;
                  final ringkasanBahan = resep.map((r) {
                    final sat = '${r['satuan'] ?? 'kg'}';
                    final qp =
                        ((r['qtyPerPorsi'] ?? r['qty_per_porsi']) as num?)
                                ?.toDouble() ??
                            0.0;
                    final qbRaw =
                        ((r['qtyBasis'] ?? r['qty_basis']) as num?)
                                ?.toDouble() ??
                            0.0;
                    final qb = qbRaw > 0 ? qbRaw : (qp * porsiBasis);
                    if (porsiBasis > 1) {
                      return '${r['namaBahan']} (${_formatQtyResep(qb, maxDigits: 3)} $sat)';
                    }
                    return '${r['namaBahan']} (${_formatQtyResep(qp, maxDigits: 4)} $sat)';
                  }).join(', ');

                  final ketMenu = '${m['keterangan'] ?? ''}'.trim();
                  return ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    leading: CircleAvatar(
                      backgroundColor:
                          const Color(0xFF047857).withValues(alpha: 0.12),
                      child: const Icon(Icons.dinner_dining_outlined,
                          color: Color(0xFF047857)),
                    ),
                    title: Text(
                      '[$labelKat] ${m['nama']}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      resep.isEmpty
                          ? 'Kategori: $labelKat  •  Basis: $porsiBasis porsi  •  Klik pensil untuk mengisi komposisi bahan & bumbu resep'
                          : 'Basis resep: $porsiBasis porsi  •  Komposisi (${resep.length} bahan & bumbu): $ringkasanBahan'
                              '${ketMenu.isNotEmpty ? '  •  $ketMenu' : ''}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip:
                              'Ubah kategori menu, basis porsi & bahan resep',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () =>
                              _dialogMasterMenuDanResep(menuAwal: m),
                        ),
                        IconButton(
                          tooltip: 'Hapus Master Menu & Resep',
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red),
                          onPressed: () => _konfirmasiHapusItemDapur(
                            judulDialog: 'Hapus Master Menu & Resep',
                            labelItem: '${m['nama']}',
                            aksiApi: 'dapur_menu_hapus',
                            prefixKunci: 'dapur_menu',
                            row: m,
                            hapusDariStateLokal: (id) =>
                                _menuList.removeWhere((x) => x['id'] == id),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tabStokPoDanPembelian() {
    final q = _cariBahanCtrl.text.trim().toLowerCase();
    final bahanTersaring = _bahanStok.where((b) {
      if (_filterKategoriBahan != 'SEMUA' &&
          '${b['kategori']}'.toUpperCase() != _filterKategoriBahan) {
        return false;
      }
      if (q.isEmpty) return true;
      return '${b['nama']} ${b['kategori']}'.toLowerCase().contains(q);
    }).toList();

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        // 1. Bagian PO Catering ke Purchasing
        AppSectionCard(
          judul:
              'Purchase Order (PO) Catering ke Bagian Purchasing (${_poPurchasingList.length})',
          aksiJudul: FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF047857)),
            onPressed: _dialogBuatPoPurchasing,
            icon: const Icon(Icons.add_shopping_cart, size: 17),
            label: const Text('+ Buat PO ke Purchasing'),
          ),
          child: _poPurchasingList.isEmpty
              ? const Text(
                  'Belum ada PO Catering ke Purchasing. Klik "+ Buat PO ke Purchasing" untuk mengajukan pengadaan bahan dapur.')
              : Column(
                  children: _poPurchasingList.map((po) {
                    final st = '${po['status'] ?? 'DIAJUKAN_PURCHASING'}';
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: Icon(
                        st == 'DITERIMA_DAPUR'
                            ? Icons.inventory_outlined
                            : Icons.receipt_long_outlined,
                        color: st == 'DITERIMA_DAPUR'
                            ? AppColors.success
                            : const Color(0xFF0284C7),
                      ),
                      title: Text(
                        '${po['nomorPo']} — ${_rpDapur.format(po['totalEstimasi'] ?? 0)} (${po['totalItem']} Item)',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        'Tgl PO: ${po['tanggalPo']}  •  Butuh: ${po['tanggalDibutuhkan']}  •  Status: $st',
                      ),
                      trailing: Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          IconButton(
                            tooltip: 'Cetak PDF Dokumen PO Purchasing',
                            icon: const Icon(Icons.picture_as_pdf_outlined,
                                color: Color(0xFF047857)),
                            onPressed: () => _cetakPdfPoPurchasing(po),
                          ),
                          if (st == 'DIAJUKAN_PURCHASING' || st == 'DRAFT')
                            OutlinedButton(
                              onPressed: () =>
                                  _ubahStatusPo(po, 'DISETUJUI_PURCHASING'),
                              child: const Text('Setujui (Purchasing)'),
                            ),
                          if (st != 'DITERIMA_DAPUR' && st != 'DITOLAK')
                            FilledButton.tonal(
                              onPressed: () =>
                                  _ubahStatusPo(po, 'DITERIMA_DAPUR'),
                              child: const Text('Terima ke Stok Dapur'),
                            ),
                          IconButton(
                            tooltip: 'Hapus Dokumen PO Purchasing',
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.red),
                            onPressed: () => _konfirmasiHapusItemDapur(
                              judulDialog: 'Hapus PO Catering ke Purchasing',
                              labelItem: '${po['nomorPo']}',
                              aksiApi: 'dapur_po_purchasing_hapus',
                              prefixKunci: 'dapur_po',
                              row: po,
                              hapusDariStateLokal: (id) => _poPurchasingList
                                  .removeWhere((x) => x['id'] == id),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 14),
        // 2. Database Bahan Produksi, Stok Real-Time & RAB
        AppSectionCard(
          judul:
              'Database Bahan Produksi, Stok Dapur & Plafon RAB (${bahanTersaring.length} Bahan)',
          aksiJudul: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF047857),
                ),
                onPressed: () => _dialogTambahBahanBaku(),
                icon: const Icon(Icons.add_circle_outline, size: 17),
                label: const Text('+ Tambah Bahan Produksi'),
              ),
              FilledButton.tonalIcon(
                onPressed: () =>
                    _dialogPembelianAtauPemakaian(isPembelian: true),
                icon: const Icon(Icons.add_box_outlined, size: 17),
                label: const Text('+ Pembelian Langsung'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    _dialogPembelianAtauPemakaian(isPembelian: false),
                icon: const Icon(Icons.soup_kitchen_outlined, size: 17),
                label: const Text('- Pemakaian Masak'),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 380,
                    child: TextField(
                      controller: _cariBahanCtrl,
                      onChanged: (_) => setStateIfMounted(() {}),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText:
                            'Cari bahan produksi atau kategori bahan...',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  ChoiceChip(
                    label: Text('Semua (${_bahanStok.length})'),
                    selected: _filterKategoriBahan == 'SEMUA',
                    onSelected: (_) => setStateIfMounted(
                        () => _filterKategoriBahan = 'SEMUA'),
                  ),
                  for (final kat in <String>{
                    for (final b in _bahanStok)
                      if ('${b['kategori'] ?? ''}'.trim().isNotEmpty)
                        '${b['kategori']}'.trim().toUpperCase(),
                  })
                    ChoiceChip(
                      label: Text(
                        '$kat (${_bahanStok.where((x) => '${x['kategori']}'.trim().toUpperCase() == kat).length})',
                      ),
                      selected: _filterKategoriBahan == kat,
                      onSelected: (_) => setStateIfMounted(
                          () => _filterKategoriBahan = kat),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (bahanTersaring.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                      vertical: 20, horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Belum ada data bahan produksi terdaftar.',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Klik tombol "+ Tambah Bahan Produksi" untuk menginput bahan beserta kategorinya satu per satu.',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF047857),
                        ),
                        onPressed: () => _dialogTambahBahanBaku(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Tambah Bahan Produksi Pertama'),
                      ),
                    ],
                  ),
                )
              else
                ...bahanTersaring.map((b) {
                  final stok = (b['stokSistem'] as num?)?.toDouble() ?? 0;
                  final warnaStok =
                      stok <= 0 ? AppColors.danger : AppColors.success;
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: Text(
                      '[${b['kategori']}] ${b['nama']}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      'Satuan: ${b['satuan']}  •  Harga: ${_rpDapur.format(b['hargaSatuan'] ?? 0)}'
                      '${((b['qtyRab'] as num?)?.toDouble() ?? 0) > 0 ? '  •  RAB Bulanan: ${_fmtAngka.format(b['qtyRab'] ?? 0)} ${b['satuan']} = ${_rpDapur.format(b['jumlahRab'] ?? 0)}' : ''}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: warnaStok.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Stok: ${_fmtAngka.format(stok)} ${b['satuan']}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: warnaStok,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Ubah Bahan Produksi / Kategori',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.edit_outlined, size: 19),
                          onPressed: () =>
                              _dialogTambahBahanBaku(bahanAwal: b),
                        ),
                        IconButton(
                          tooltip: 'Hapus Bahan Produksi',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red, size: 20),
                          onPressed: () => _konfirmasiHapusItemDapur(
                            judulDialog: 'Hapus Bahan Produksi',
                            labelItem: '[${b['kategori']}] ${b['nama']}',
                            aksiApi: 'dapur_bahan_hapus',
                            prefixKunci: 'dapur_bahan',
                            row: b,
                            hapusDariStateLokal: (id) =>
                                _bahanStok.removeWhere((x) => x['id'] == id),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // 3. Riwayat Pembelian Bahan Produksi
        AppSectionCard(
          judul: 'Riwayat Pembelian Bahan Produksi (${_pembelianList.length})',
          child: _pembelianList.isEmpty
              ? const Text('Belum ada riwayat pembelian tercatat.')
              : Column(
                  children: _pembelianList
                      .take(25)
                      .map((p) => ListTile(
                            dense: true,
                            leading: const Icon(Icons.shopping_bag_outlined,
                                color: Color(0xFF047857)),
                            title: Text(
                              '${p['tanggal']} — ${p['namaBahan']} (${_fmtAngka.format(p['qty'] ?? 0)} ${p['satuan']})',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              'Pemasok: ${p['pemasok']}  •  Total: ${_rpDapur.format(p['total'] ?? 0)}  ${'${p['keterangan'] ?? ''}'.isNotEmpty ? '• ${p['keterangan']}' : ''}',
                            ),
                            trailing: IconButton(
                              tooltip: 'Hapus Riwayat Pembelian',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red, size: 20),
                              onPressed: () => _konfirmasiHapusItemDapur(
                                judulDialog: 'Hapus Riwayat Pembelian Bahan',
                                labelItem:
                                    '${p['tanggal']} — ${p['namaBahan']} (${p['qty']} ${p['satuan']})',
                                aksiApi: 'dapur_pembelian_hapus',
                                prefixKunci: 'dapur_beli',
                                row: p,
                                hapusDariStateLokal: (id) => _pembelianList
                                    .removeWhere((x) => x['id'] == id),
                              ),
                            ),
                          ))
                      .toList(),
                ),
        ),
        if (_pemakaianList.isNotEmpty) ...[
          const SizedBox(height: 14),
          AppSectionCard(
            judul:
                'Riwayat Pemakaian Bahan Masak (${_pemakaianList.length})',
            child: Column(
              children: _pemakaianList
                  .take(25)
                  .map((pm) => ListTile(
                        dense: true,
                        leading: const Icon(Icons.soup_kitchen_outlined,
                            color: Color(0xFFD97706)),
                        title: Text(
                          '${pm['tanggal']} — ${pm['namaBahan']} (${_fmtAngka.format(pm['qty'] ?? 0)} ${pm['satuan']})',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          'Keperluan: ${pm['sumber'] ?? '-'}  ${'${pm['keterangan'] ?? ''}'.isNotEmpty ? '• ${pm['keterangan']}' : ''}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Hapus Riwayat Pemakaian',
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red, size: 20),
                          onPressed: () => _konfirmasiHapusItemDapur(
                            judulDialog: 'Hapus Riwayat Pemakaian Bahan',
                            labelItem:
                                '${pm['tanggal']} — ${pm['namaBahan']} (${pm['qty']} ${pm['satuan']})',
                            aksiApi: 'dapur_pemakaian_hapus',
                            prefixKunci: 'dapur_pakai',
                            row: pm,
                            hapusDariStateLokal: (id) => _pemakaianList
                                .removeWhere((x) => x['id'] == id),
                          ),
                        ),
                      ))
                  .toList(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _tabSoDanAsetDapur() {
    final soTersaring = _soList.where((s) {
      if (_filterJenisSo == 'SEMUA') return true;
      return '${s['jenisSo']}'.toUpperCase() == _filterJenisSo;
    }).toList();

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        AppSectionCard(
          judul:
              'Stok Opname (SO) Dapur — Harian, Pekanan & Bulanan (${soTersaring.length})',
          aksiJudul: FilledButton.icon(
            onPressed: _dialogStokOpnameDapur,
            icon: const Icon(Icons.fact_check_outlined, size: 17),
            label: const Text('+ Input SO Baru'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final j in const [
                    'SEMUA',
                    'HARIAN',
                    'PEKANAN',
                    'BULANAN'
                  ])
                    ChoiceChip(
                      label: Text(j == 'SEMUA' ? 'Semua SO' : 'SO $j'),
                      selected: _filterJenisSo == j,
                      onSelected: (_) =>
                          setStateIfMounted(() => _filterJenisSo = j),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (soTersaring.isEmpty)
                const Text('Belum ada riwayat Stok Opname pada filter ini.')
              else
                ...soTersaring.map((s) {
                  final selisih = (s['selisih'] as num?)?.toDouble() ?? 0;
                  return ListTile(
                    dense: true,
                    leading: Chip(label: Text('${s['jenisSo']}')),
                    title: Text(
                      '${s['namaBahan']} — Fisik: ${_fmtAngka.format(s['stokFisik'] ?? 0)} (Sistem: ${_fmtAngka.format(s['stokSistem'] ?? 0)})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                        'Tanggal: ${s['tanggal']}  •  Selisih: ${selisih >= 0 ? '+' : ''}${_fmtAngka.format(selisih)}  •  ${s['keterangan'] ?? ''}'),
                    trailing: IconButton(
                      tooltip: 'Hapus Riwayat SO Dapur',
                      icon: const Icon(Icons.delete_outline,
                          color: Colors.red, size: 20),
                      onPressed: () => _konfirmasiHapusItemDapur(
                        judulDialog: 'Hapus Riwayat Stok Opname Dapur',
                        labelItem:
                            '[${s['jenisSo']}] ${s['tanggal']} — ${s['namaBahan']}',
                        aksiApi: 'dapur_so_hapus',
                        prefixKunci: 'dapur_so',
                        row: s,
                        hapusDariStateLokal: (id) =>
                            _soList.removeWhere((x) => x['id'] == id),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        AppSectionCard(
          judul: 'Inventory Aset Alat Dapur (${_asetDapur.length} Jenis Alat)',
          aksiJudul: FilledButton.tonalIcon(
            onPressed: () => _dialogAsetDapur(),
            icon: const Icon(Icons.kitchen_outlined, size: 17),
            label: const Text('+ Tambah Alat Dapur'),
          ),
          child: _asetDapur.isEmpty
              ? const Text('Belum ada data aset alat dapur.')
              : Column(
                  children: _asetDapur
                      .map((a) => ListTile(
                            leading: const Icon(Icons.kitchen_outlined,
                                color: Color(0xFF047857)),
                            title: Text(
                              '${a['nama']} — ${a['jumlah']} ${a['satuan']}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              'Kategori: ${a['kategori']}  •  Kondisi: ${a['kondisi']}  •  Lokasi: ${a['lokasi']}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Ubah Aset Alat Dapur',
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: () =>
                                      _dialogAsetDapur(asetAwal: a),
                                ),
                                IconButton(
                                  tooltip: 'Hapus Aset Alat Dapur',
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  onPressed: () => _konfirmasiHapusItemDapur(
                                    judulDialog: 'Hapus Aset Alat Dapur',
                                    labelItem: '${a['nama']}',
                                    aksiApi: 'dapur_aset_hapus',
                                    prefixKunci: 'dapur_aset',
                                    row: a,
                                    hapusDariStateLokal: (id) => _asetDapur
                                        .removeWhere((x) => x['id'] == id),
                                  ),
                                ),
                              ],
                            ),
                          ))
                      .toList(),
                ),
        ),
      ],
    );
  }

  Widget _kartuMetrik(
    String judul,
    String nilai,
    String sub,
    IconData icon,
    Color warna, {
    double lebar = 265,
  }) {
    return Container(
      width: lebar,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppColors.cardBgOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: warna.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: warna.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: warna),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nilai,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: warna,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  judul,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700),
                ),
                Text(
                  sub,
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondaryOf(context),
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
