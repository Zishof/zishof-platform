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
  String _filterKategoriBahan = 'SEMUA';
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

  Future<void> _dialogMasterMenuDanResep({Map<String, dynamic>? menuAwal}) async {
    final namaCtrl = TextEditingController(text: '${menuAwal?['nama'] ?? ''}');
    String gizi = '${menuAwal?['kategoriGizi'] ?? 'PROTEIN'}';
    String waktu = '${menuAwal?['jenisWaktu'] ?? 'SIANG'}';
    final ketCtrl =
        TextEditingController(text: '${menuAwal?['keterangan'] ?? ''}');
    final resepItems = <Map<String, dynamic>>[
      for (final r in ((menuAwal?['resep'] as List?) ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];

    Map<String, dynamic>? bahanPilih =
        _bahanStok.isNotEmpty ? _bahanStok.first : null;
    final qtyPorsiCtrl = TextEditingController(text: '0.10');
    String? fotoMenu;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(menuAwal == null
              ? 'Tambah Master Menu (Kategori Gizi) & Resep'
              : 'Ubah Master Menu & Komposisi Resep'),
          content: SizedBox(
            width: 660,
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
                          'Contoh: Ayam Goreng Lengkuas + Sayur Sop Wortel Buncis',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: gizi,
                          decoration: const InputDecoration(
                            labelText: 'Kategori Gizi (Protein/Karbo/Serat) *',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'PROTEIN', child: Text('PROTEIN')),
                            DropdownMenuItem(
                                value: 'KARBO', child: Text('KARBOHIDRAT')),
                            DropdownMenuItem(
                                value: 'SERAT', child: Text('SERAT / SAYUR')),
                            DropdownMenuItem(
                                value: 'BUAH', child: Text('BUAH')),
                            DropdownMenuItem(
                                value: 'SUSU', child: Text('SUSU & OLAHAN')),
                            DropdownMenuItem(
                                value: 'BUMBU', child: Text('BUMBU & REMPAH')),
                          ],
                          onChanged: (v) {
                            if (v != null) setModal(() => gizi = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: waktu,
                          decoration: const InputDecoration(
                            labelText: 'Rekomendasi Waktu Makan',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'PAGI', child: Text('PAGI')),
                            DropdownMenuItem(
                                value: 'SIANG', child: Text('SIANG')),
                            DropdownMenuItem(
                                value: 'MALAM', child: Text('MALAM')),
                            DropdownMenuItem(
                                value: 'SNACK', child: Text('SNACK')),
                          ],
                          onChanged: (v) {
                            if (v != null) setModal(() => waktu = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ketCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Gizi / Standar Penyajian',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const Divider(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await FilePicker.platform.pickFiles(
                              type: FileType.image,
                            );
                            if (picked != null && picked.files.isNotEmpty) {
                              setModal(() => fotoMenu = picked.files.first.path);
                            }
                          },
                          icon: const Icon(Icons.image),
                          label: const Text('Pilih Foto Menu'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Komposisi Resep Bahan Produksi per 1 Porsi Makan:',
                    style: TextStyle(fontWeight: FontWeight.w700),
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
                              labelText: 'Pilih Bahan Produksi',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: _bahanStok
                                .map((b) => DropdownMenuItem<int>(
                                      value: (b['id'] as num?)?.toInt(),
                                      child: Text(
                                        '${b['nama']} (${b['satuan']})',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ))
                                .toList(),
                            onChanged: (id) {
                              for (final b in _bahanStok) {
                                if ((b['id'] as num?)?.toInt() == id) {
                                  setModal(() => bahanPilih = b);
                                  break;
                                }
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 135,
                          child: TextField(
                            controller: qtyPorsiCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: InputDecoration(
                              labelText:
                                  'Takaran (${bahanPilih?['satuan'] ?? 'kg'})/porsi',
                              isDense: true,
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          onPressed: () {
                            if (bahanPilih == null) return;
                            final q = double.tryParse(qtyPorsiCtrl.text
                                    .trim()
                                    .replaceAll(',', '.')) ??
                                0.05;
                            setModal(() {
                              resepItems.add({
                                'bahanId': bahanPilih!['id'],
                                'bahan_id': bahanPilih!['id'],
                                'namaBahan': bahanPilih!['nama'],
                                'qtyPerPorsi': q,
                                'qty_per_porsi': q,
                                'satuan': bahanPilih!['satuan'],
                              });
                            });
                          },
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('Tambah'),
                        ),
                      ],
                    ),
                  if (resepItems.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...resepItems.asMap().entries.map((e) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${e.value['namaBahan']} — ${e.value['qtyPerPorsi']} ${e.value['satuan']} / porsi',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.red),
                            onPressed: () =>
                                setModal(() => resepItems.removeAt(e.key)),
                          ),
                        )),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Simpan Menu & Resep')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted || namaCtrl.text.trim().isEmpty) return;

    final id =
        (menuAwal?['id'] as num?)?.toInt() ?? MasterOffline.idSementaraBaru();
    final rowLokal = <String, dynamic>{
      'id': id,
      'nama': namaCtrl.text.trim(),
      'kategoriGizi': gizi,
      'jenisWaktu': waktu,
      'keterangan': ketCtrl.text.trim(),
      'foto': fotoMenu,
      'jumlahBahanResep': resepItems.length,
      'resep': resepItems,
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
          'jenis_waktu': waktu,
          'keterangan': ketCtrl.text.trim(),
          'foto': fotoMenu,
          'resep': resepItems,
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

  /// Dialog **Pengajuan PO Catering ke Bagian Purchasing** (mendukung multi-item bahan produksi).
  Future<void> _dialogTambahBahanBaku() async {
    final ctrlNama = TextEditingController();
    final ctrlSatuan = TextEditingController(text: 'KG');
    final ctrlHarga = TextEditingController();
    final r = await showDialog<Map<String, String>>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Tambah Bahan Baku'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: ctrlNama, decoration: const InputDecoration(labelText: 'Nama Bahan')),
            TextField(controller: ctrlSatuan, decoration: const InputDecoration(labelText: 'Satuan')),
            TextField(controller: ctrlHarga, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Harga Satuan')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('Batal')),
          TextButton(
            onPressed: () {
              if (ctrlNama.text.trim().isEmpty) return;
              Navigator.pop(dctx, <String, String>{
                'nama': ctrlNama.text.trim(),
                'satuan': ctrlSatuan.text.trim().isEmpty ? 'KG' : ctrlSatuan.text.trim(),
                'harga': ctrlHarga.text.trim(),
              });
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (r == null) return;
    final bahan = <String, dynamic>{
      'id': -DateTime.now().microsecondsSinceEpoch,
      'nama': r['nama'],
      'satuan': r['satuan'],
      'hargaSatuan': double.tryParse(r['harga'] ?? '') ?? 0,
    };
    if (!_bahanStok.any((e) => e['nama'] == r['nama'])) _bahanStok.add(bahan);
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
            onPressed: _dialogTambahBahanBaku,
            icon: const Icon(Icons.add_outlined, size: 18),
            label: const Text('+ Bahan Baku'),
          ),
          OutlinedButton.icon(
            onPressed: _dialogStokOpnameDapur,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('+ Input SO Dapur'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            controller: _tab,
            isScrollable: true,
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
                          _tabPorsiDanRingkasan(),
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
  }

  Widget _tabPorsiDanRingkasan() {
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
            ),
            _kartuMetrik(
              'Plafon RAB Bahan Baku / Bulan',
              _rpDapur.format(totalRabBahan),
              '${_bahanStok.length} item Sayuran/Lauk & Sembako',
              Icons.account_balance_wallet_outlined,
              const Color(0xFF0284C7),
            ),
            _kartuMetrik(
              'Realisasi Belanja Bulan Ini',
              _rpDapur.format(belanjaBulanIni),
              'PO Purchasing aktif: ${_poPurchasingList.length} dokumen',
              Icons.shopping_cart_checkout,
              const Color(0xFF7C3AED),
            ),
            _kartuMetrik(
              'Bahan Perlu Beli / Stok Menipis',
              '${_bahanStok.where((b) => b['statusStok'] != 'AMAN').length} Bahan',
              'Siap diajukan ke PO Purchasing',
              Icons.warning_amber_rounded,
              const Color(0xFFD97706),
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
                trailing: IconButton(
                  tooltip: 'Sesuaikan Jumlah Orang / Porsi',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _dialogUbahPorsi(row: r),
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
                          ))
                      .toList(),
                ),
        ),
      ],
    );
  }

  Widget _tabMasterMenuDanResep() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _kategoriGizi
              .map((g) => Chip(
                    avatar: const Icon(Icons.eco_outlined,
                        size: 16, color: Color(0xFF047857)),
                    label: Text('${g['kode']} — ${g['nama']}'),
                  ))
              .toList(),
        ),
        const SizedBox(height: 12),
        AppSectionCard(
          judul:
              'Data Master Menu Kategori Protein, Karbohidrat, Serat & Komposisi Resep (${_menuList.length})',
          aksiJudul: FilledButton.icon(
            onPressed: () => _dialogMasterMenuDanResep(),
            icon: const Icon(Icons.restaurant_menu_outlined, size: 17),
            label: const Text('+ Master Menu & Resep'),
          ),
          child: _menuList.isEmpty
              ? const Text('Belum ada master menu terdaftar.')
              : Column(
                  children: _menuList.map((m) {
                    final resep = ((m['resep'] as List?) ?? const [])
                        .whereType<Map>()
                        .toList();
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            const Color(0xFF047857).withValues(alpha: 0.12),
                        child: const Icon(Icons.dinner_dining_outlined,
                            color: Color(0xFF047857)),
                      ),
                      title: Text(
                        '[${m['kategoriGizi']}] ${m['nama']}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        resep.isEmpty
                            ? 'Waktu: ${m['jenisWaktu']}  •  Klik pensil untuk mengisi takaran bahan resep/porsi'
                            : 'Waktu: ${m['jenisWaktu']}  •  Resep (${resep.length} bahan): '
                                '${resep.map((r) => '${r['namaBahan']} (${r['qtyPerPorsi']} ${r['satuan']})').join(', ')}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _dialogMasterMenuDanResep(menuAwal: m),
                      ),
                    );
                  }).toList(),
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
            children: [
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
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cariBahanCtrl,
                      onChanged: (_) => setStateIfMounted(() {}),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText:
                            'Cari bahan produksi (Ayam, Beras, Telor, Minyak Goreng, Daging Sapi...)...',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ChoiceChip(
                    label: const Text('Semua'),
                    selected: _filterKategoriBahan == 'SEMUA',
                    onSelected: (_) => setStateIfMounted(
                        () => _filterKategoriBahan = 'SEMUA'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Sayuran & Lauk'),
                    selected: _filterKategoriBahan == 'SAYURAN',
                    onSelected: (_) => setStateIfMounted(
                        () => _filterKategoriBahan = 'SAYURAN'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Sembako Kering'),
                    selected: _filterKategoriBahan == 'SEMBAKO',
                    onSelected: (_) => setStateIfMounted(
                        () => _filterKategoriBahan = 'SEMBAKO'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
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
                    'RAB Bulanan: ${_fmtAngka.format(b['qtyRab'] ?? 0)} ${b['satuan']} x ${_rpDapur.format(b['hargaSatuan'] ?? 0)} = ${_rpDapur.format(b['jumlahRab'] ?? 0)}',
                  ),
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
                          ))
                      .toList(),
                ),
        ),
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
                            trailing: IconButton(
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _dialogAsetDapur(asetAwal: a),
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
    Color warna,
  ) {
    return Container(
      width: 265,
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
