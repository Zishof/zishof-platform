import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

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

final _fmtRp =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

/// Layar **Kasir Layanan Medis, Tagihan Kunjungan, Deposit Pasien, Penjamin & Laporan Klinis**
/// yang melayani 4 kunci menu `emedik_*`:
/// - `emedik_kasir` & `emedik_tagihan` (Tab 0: Tagihan Kunjungan & Kasir Layanan Medis)
/// - `emedik_deposit` (Tab 1: Deposit Kesehatan Pasien / Santri)
/// - `emedik_penjamin` (Tab 2: Penjamin & Asuransi / Subsidi Yayasan Pondok)
/// - `emedik_laporan` (Tab 3: Laporan Kasir Medis & 15 Besar Penyakit Standar Kemenkes ICD-10)
class KasirMedisPoskestrenScreen extends StatefulWidget {
  final int tabAwal;
  const KasirMedisPoskestrenScreen({super.key, this.tabAwal = 0});

  @override
  State<KasirMedisPoskestrenScreen> createState() =>
      _KasirMedisPoskestrenScreenState();
}

class _KasirMedisPoskestrenScreenState extends State<KasirMedisPoskestrenScreen>
    with SingleTickerProviderStateMixin, JejakGalat {
  late final TabController _tab;
  bool _memuat = true;
  String? _error;

  List<Map<String, dynamic>> _kunjungan = [];
  List<Map<String, dynamic>> _deposit = [];
  List<Map<String, dynamic>> _penjamin = [];
  Map<String, dynamic> _laporan = const {};

  String _kunciCache(String nama) =>
      'master:emedik_$nama:${AppVariant.storageNamespace}:'
      'tenant-${Sesi.instance.tenantId ?? 0}';

  @override
  void initState() {
    super.initState();
    _tab = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.tabAwal.clamp(0, 3),
    );
    _muat();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      if (_kunjungan.isEmpty) _memuat = true;
      _error = null;
    });
    try {
      await Future.wait([
        MasterOffline.daftarCacheDulu(
          'emedik_kunjungan_list',
          const {'page_size': 250},
          _kunciCache('kunjungan'),
          kolomKunci: 'id',
          responsLengkap: true,
          onData: (res) {
            final raw = res['data'];
            if (raw is List) {
              setStateIfMounted(() {
                _kunjungan = raw
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList();
              });
            }
          },
        ),
        MasterOffline.daftarCacheDulu(
          'emedik_deposit_list',
          const {},
          _kunciCache('deposit'),
          kolomKunci: 'id',
          responsLengkap: true,
          onData: (res) {
            final raw = res['data'];
            if (raw is List) {
              setStateIfMounted(() {
                _deposit = raw
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList();
              });
            }
          },
        ),
        MasterOffline.daftarCacheDulu(
          'emedik_penjamin_list',
          const {},
          _kunciCache('penjamin'),
          kolomKunci: 'id',
          responsLengkap: true,
          onData: (res) {
            final raw = res['data'];
            if (raw is List) {
              setStateIfMounted(() {
                _penjamin = raw
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList();
              });
            }
          },
        ),
      ]);

      try {
        final lap = await MasterOffline.objekDenganCache(
          'emedik_laporan_ringkasan',
          const {},
          _kunciCache('laporan_ringkasan'),
        );
        setStateIfMounted(() => _laporan = lap);
      } catch (_) {}

      setStateIfMounted(() => _memuat = false);
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        if (_kunjungan.isEmpty) _error = terapkanGalat(e);
      });
    }
  }

  Future<void> _bayarTagihan(Map<String, dynamic> k) async {
    final biayaCtrl = TextEditingController(
      text: '${((k['totalTagihan'] as num?)?.toDouble() ?? 0).round()}',
    );
    String metode = 'SUBSIDI PONDOK / SPP';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text('Penyelesaian Tagihan — ${k['namaPasien'] ?? '-'}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: biayaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Nominal Biaya Layanan Medis (Rp)',
                    helperText: 'Isi 0 bila ditanggung penuh Subsidi Pondok / SPP',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: metode,
                  decoration: const InputDecoration(
                    labelText: 'Metode / Penjamin Pembayaran',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'SUBSIDI PONDOK / SPP',
                        child: Text('Subsidi Kesehatan Pondok / SPP')),
                    DropdownMenuItem(
                        value: 'TUNAI', child: Text('Tunai / Cash')),
                    DropdownMenuItem(
                        value: 'DEPOSIT PASIEN',
                        child: Text('Potong Deposit Pasien')),
                    DropdownMenuItem(
                        value: 'BPJS / ASURANSI',
                        child: Text('BPJS Kesehatan / Penjamin')),
                  ],
                  onChanged: (v) {
                    if (v != null) setModal(() => metode = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Selesaikan Tagihan'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final nominal = double.tryParse(biayaCtrl.text.trim()) ?? 0;
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_tagihan_bayar',
        body: {
          'kunjungan_id': k['id'],
          'nominal_bayar': nominal,
          'metode_bayar': metode,
        },
        kunci: 'emedik_tagihan:${k['id']}',
        cacheKey: _kunciCache('kunjungan'),
        rowLokal: {
          ...k,
          'totalTagihan': nominal,
          'statusBayar': 'LUNAS',
          'metodeBayar': metode,
        },
      );
      await _muat();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _tambahMutasiDeposit() async {
    final noRmCtrl = TextEditingController();
    final namaCtrl = TextEditingController();
    final nominalCtrl = TextEditingController(text: '100000');
    String jenis = 'TOPUP';
    final ketCtrl = TextEditingController(text: 'Titipan dana kesehatan santri');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Catat Deposit Kesehatan Pasien'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: noRmCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nomor Rekam Medis (No. RM) *',
                    hintText: 'Mis. RM-2026-01-0001',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: namaCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nama Pasien',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: jenis,
                  decoration: const InputDecoration(
                    labelText: 'Jenis Mutasi',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'TOPUP', child: Text('Setor / Tambah Deposit')),
                    DropdownMenuItem(
                        value: 'PAKAI',
                        child: Text('Pemakaian Biaya Berobat / Rujukan')),
                  ],
                  onChanged: (v) {
                    if (v != null) setModal(() => jenis = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nominalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Nominal (Rp) *',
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
                child: const Text('Simpan')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final idLokal = MasterOffline.idSementaraBaru();
    final nom = double.tryParse(nominalCtrl.text.trim()) ?? 0;
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_deposit_mutasi',
        body: {
          'no_rm': noRmCtrl.text.trim(),
          'nama_pasien': namaCtrl.text.trim(),
          'jenis_mutasi': jenis,
          'nominal': nom,
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'emedik_deposit:$idLokal',
        cacheKey: _kunciCache('deposit'),
        rowLokal: {
          'id': idLokal,
          'noRm': noRmCtrl.text.trim(),
          'namaPasien': namaCtrl.text.trim(),
          'jenisMutasi': jenis,
          'nominal': nom,
          'keterangan': ketCtrl.text.trim(),
        },
        idLokal: idLokal,
      );
      await _muat();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _tambahPenjamin() async {
    final kodeCtrl = TextEditingController();
    final namaCtrl = TextEditingController();
    String tipe = 'YAYASAN / PONDOK';
    final ketCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Tambah Penjamin & Asuransi Kesehatan'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: kodeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Kode Penjamin *',
                    hintText: 'Mis. YYS-AB / BPJS / UMUM',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: namaCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nama Penjamin / Asuransi *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: tipe,
                  decoration: const InputDecoration(
                    labelText: 'Kelompok Penjamin',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'YAYASAN / PONDOK',
                        child: Text('Subsidi Yayasan / Pondok')),
                    DropdownMenuItem(
                        value: 'BPJS', child: Text('BPJS Kesehatan')),
                    DropdownMenuItem(
                        value: 'ASURANSI SWASTA',
                        child: Text('Asuransi Kesehatan Swasta')),
                    DropdownMenuItem(
                        value: 'MANDIRI', child: Text('Pasien Umum / Mandiri')),
                  ],
                  onChanged: (v) {
                    if (v != null) setModal(() => tipe = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ketCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Cakupan / Keterangan',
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
                child: const Text('Simpan Penjamin')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted || namaCtrl.text.trim().isEmpty) return;
    final idLokal = MasterOffline.idSementaraBaru();
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_penjamin_simpan',
        body: {
          'kode': kodeCtrl.text.trim(),
          'nama': namaCtrl.text.trim(),
          'tipe': tipe,
          'keterangan': ketCtrl.text.trim(),
        },
        kunci: 'emedik_penjamin:$idLokal',
        cacheKey: _kunciCache('penjamin'),
        rowLokal: {
          'id': idLokal,
          'kode': kodeCtrl.text.trim(),
          'nama': namaCtrl.text.trim(),
          'tipe': tipe,
          'keterangan': ketCtrl.text.trim(),
          'aktif': true,
        },
        idLokal: idLokal,
      );
      await _muat();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMabda = AppVariant.isMabda;
    if (isMabda) {
      return AppShell(
        menuAktif: MenuEBisnis.kasirMedisPoskestren,
        judul: 'Laporan Penyakit & Surveilans Kesehatan Poskestren (ICD-10)',
        subjudul:
            'Rekapitulasi 15 Besar Penyakit Standar Kemenkes RI (ICD-10) & Radar Surveilans Kesehatan Asrama / Ghurfah',
        scrollable: false,
        actionsAppBar: [
          const IndikatorSinkronMaster(),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Muat Ulang',
            onPressed: _muat,
          ),
        ],
        aksiHeader: Wrap(
          spacing: 8,
          children: [
            const IndikatorSinkronMaster(),
            OutlinedButton.icon(
              onPressed: _muat,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Segarkan Laporan'),
            ),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 680;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 0),
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null && _kunjungan.isEmpty
                      ? Center(child: Text(_error!))
                      : _tabLaporan(lebarTersedia: constraints.maxWidth),
            );
          },
        ),
      );
    }

    return AppShell(
      menuAktif: MenuEBisnis.kasirMedisPoskestren,
      judul: 'Kasir Layanan Medis, Penjamin & Laporan Poskestren',
      subjudul:
          'Tagihan Kunjungan, Deposit Kesehatan, Penjamin Yayasan/BPJS & Statistik 15 Besar Penyakit Kemenkes',
      scrollable: false,
      actionsAppBar: [
        const IndikatorSinkronMaster(),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Muat Ulang',
          onPressed: _muat,
        ),
      ],
      aksiHeader: Wrap(
        spacing: 8,
        children: [
          const IndikatorSinkronMaster(),
          OutlinedButton.icon(
            onPressed: _tambahMutasiDeposit,
            icon: const Icon(Icons.savings_outlined, size: 18),
            label: const Text('+ Deposit Pasien'),
          ),
          OutlinedButton.icon(
            onPressed: _tambahPenjamin,
            icon: const Icon(Icons.verified_user_outlined, size: 18),
            label: const Text('+ Penjamin'),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = constraints.maxWidth < 680;
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 0),
            child: Column(
              children: [
                TabBar(
                  controller: _tab,
                  isScrollable: true,
                  tabAlignment: isMobile ? TabAlignment.start : null,
                  labelColor: AppColors.primary,
                  tabs: [
                    Tab(text: 'Kasir & Tagihan Kunjungan (${_kunjungan.length})'),
                    Tab(text: 'Deposit Pasien (${_deposit.length})'),
                    Tab(text: 'Penjamin & Asuransi (${_penjamin.length})'),
                    const Tab(text: 'Laporan Kasir & 15 Besar Penyakit ICD-10'),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: _memuat
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null && _kunjungan.isEmpty
                          ? Center(child: Text(_error!))
                          : TabBarView(
                              controller: _tab,
                              children: [
                                _tabTagihan(isMobile: isMobile),
                                _tabDeposit(),
                                _tabPenjamin(),
                                _tabLaporan(lebarTersedia: constraints.maxWidth),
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

  Widget _tabTagihan({bool isMobile = false}) {
    if (_kunjungan.isEmpty) {
      return const Center(child: Text('Belum ada tagihan kunjungan medis.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: _kunjungan.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final k = _kunjungan[i];
        final lunas = '${k['statusBayar'] ?? 'LUNAS'}'.toUpperCase() == 'LUNAS';
        final nominal = (k['totalTagihan'] as num?)?.toDouble() ?? 0;
        if (isMobile) {
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.cardBgOf(context),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      lunas
                          ? Icons.verified_outlined
                          : Icons.pending_actions_outlined,
                      color: lunas ? AppColors.success : AppColors.warning,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${k['namaPasien'] ?? '-'} (${k['noRm'] ?? '-'}) — ${_fmtRp.format(nominal)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Diagnosa: ${k['diagnosaDisplay'] ?? '-'}  |  Penjamin/Metode: ${k['metodeBayar'] ?? 'SUBSIDI PONDOK'}  |  Status: ${k['statusBayar'] ?? 'LUNAS'}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _bayarTagihan(k),
                    child: Text(lunas ? 'Ubah / Cetak' : 'Proses Bayar'),
                  ),
                ),
              ],
            ),
          );
        }
        return ListTile(
          tileColor: AppColors.cardBgOf(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
          ),
          leading: Icon(
            lunas ? Icons.verified_outlined : Icons.pending_actions_outlined,
            color: lunas ? AppColors.success : AppColors.warning,
          ),
          title: Text(
            '${k['namaPasien'] ?? '-'} (${k['noRm'] ?? '-'}) — ${_fmtRp.format(nominal)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            'Diagnosa: ${k['diagnosaDisplay'] ?? '-'}  |  Penjamin/Metode: ${k['metodeBayar'] ?? 'SUBSIDI PONDOK'}  |  Status: ${k['statusBayar'] ?? 'LUNAS'}',
          ),
          trailing: FilledButton.tonal(
            onPressed: () => _bayarTagihan(k),
            child: Text(lunas ? 'Ubah / Cetak' : 'Proses Bayar'),
          ),
        );
      },
    );
  }

  Widget _tabDeposit() {
    if (_deposit.isEmpty) {
      return Center(
        child: FilledButton.icon(
          onPressed: _tambahMutasiDeposit,
          icon: const Icon(Icons.add),
          label: const Text('Catat Deposit Kesehatan Pertama'),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: _deposit.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final d = _deposit[i];
        final isTopup = '${d['jenisMutasi'] ?? 'TOPUP'}' == 'TOPUP';
        final nom = (d['nominal'] as num?)?.toDouble() ?? 0;
        return ListTile(
          tileColor: AppColors.cardBgOf(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
          ),
          leading: Icon(
            isTopup ? Icons.arrow_downward : Icons.arrow_upward,
            color: isTopup ? AppColors.success : AppColors.danger,
          ),
          title: Text(
            '${d['namaPasien'] ?? d['noRm'] ?? '-'} — ${isTopup ? '+' : '-'}${_fmtRp.format(nom)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            'No. RM: ${d['noRm'] ?? '-'}  |  ${d['keterangan'] ?? ''}',
          ),
        );
      },
    );
  }

  Widget _tabPenjamin() {
    if (_penjamin.isEmpty) {
      return Center(
        child: FilledButton.icon(
          onPressed: _tambahPenjamin,
          icon: const Icon(Icons.add),
          label: const Text('Tambah Penjamin Kesehatan'),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: _penjamin.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final p = _penjamin[i];
        return ListTile(
          tileColor: AppColors.cardBgOf(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
          ),
          leading: const Icon(Icons.verified_user_outlined,
              color: Color(0xFF047857)),
          title: Text(
            '${p['kode'] ?? ''} — ${p['nama'] ?? '-'}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle:
              Text('Kelompok: ${p['tipe'] ?? '-'}  |  ${p['keterangan'] ?? ''}'),
        );
      },
    );
  }

  Widget _tabLaporan({double lebarTersedia = 900}) {
    final isMobile = lebarTersedia < 560;
    final lebarKartu = isMobile
        ? ((lebarTersedia - 36) / 2).clamp(135.0, 260.0)
        : 240.0;
    final topIcd = ((_laporan['topDiagnosa'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final radarWabah = ((_laporan['radarWabah7Hari'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final sebaranGhurfah = ((_laporan['sebaranGhurfah'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    // Bila offline dan topDiagnosa dari server belum tersedia, hitung langsung dari cache kunjungan lokal
    final rekapLokal = <String, int>{};
    final ghurfahLokal = <String, int>{};
    if (topIcd.isEmpty) {
      for (final k in _kunjungan) {
        final diag = '${k['diagnosaDisplay'] ?? ''}'.trim();
        if (diag.isNotEmpty) {
          rekapLokal[diag] = (rekapLokal[diag] ?? 0) + 1;
        }
        final gh = '${k['ghurfah'] ?? k['unitDivisi'] ?? ''}'.trim();
        if (gh.isNotEmpty) {
          ghurfahLokal[gh] = (ghurfahLokal[gh] ?? 0) + 1;
        }
      }
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _kartuAngka(
                'Total Pasien Terdaftar',
                '${_laporan['totalPasien'] ?? '-'}',
                const Color(0xFF047857),
                lebar: lebarKartu),
            _kartuAngka(
                'Total Kunjungan Klinis',
                '${_laporan['totalKunjungan'] ?? _kunjungan.length}',
                const Color(0xFF0284C7),
                lebar: lebarKartu),
            _kartuAngka(
                'Total Surat Medis & Rujukan',
                '${_laporan['totalSurat'] ?? '-'}',
                const Color(0xFFD97706),
                lebar: lebarKartu),
            _kartuAngka(
                'Pantauan Klaster Asrama (7 Hari)',
                radarWabah.isEmpty ? '0 Aman' : '${radarWabah.length} Pantauan',
                radarWabah.isEmpty
                    ? const Color(0xFF059669)
                    : const Color(0xFFDC2626),
                lebar: lebarKartu),
          ],
        ),
        const SizedBox(height: 16),
        AppSectionCard(
          judul:
              'Radar Surveilans Dini Penyakit Menular per Ghurfah / Asrama (7 Hari Terakhir)',
          child: radarWabah.isEmpty
              ? Row(
                  children: const [
                    Icon(Icons.verified_user_outlined,
                        color: Color(0xFF059669)),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Alhamdulillah tidak terdeteksi lonjakan klaster penyakit menular (ISPA, Skabies, Diare, Tifoid, Konjungtivitis) pada satu Ghurfah dalam 7 hari terakhir.',
                        style: TextStyle(
                            color: Color(0xFF065F46),
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: radarWabah.map((kl) {
                    final waspada = '${kl['level']}' == 'WASPADA_KLASTER';
                    final warna = waspada
                        ? const Color(0xFFDC2626)
                        : const Color(0xFFD97706);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: warna.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: warna.withValues(alpha: 0.35)),
                      ),
                      child: ListTile(
                        leading: Icon(
                          waspada
                              ? Icons.coronavirus_outlined
                              : Icons.health_and_safety_outlined,
                          color: warna,
                        ),
                        title: Text(
                          '${kl['ghurfah']} — ${kl['icdKode']} ${kl['diagnosa']} (${kl['jumlah7Hari']} kasus / 7 hari)',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, color: warna),
                        ),
                        subtitle: Text('${kl['rekomendasi'] ?? ''}'),
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 16),
        AppSectionCard(
          judul: 'Sebaran Kunjungan Kesehatan per Ghurfah / Unit Pondok',
          child: sebaranGhurfah.isNotEmpty
              ? Column(
                  children: sebaranGhurfah
                      .map((g) => ListTile(
                            dense: true,
                            leading: Icon(
                              g['waspadaKlaster'] == true
                                  ? Icons.warning_amber_rounded
                                  : Icons.bed_outlined,
                              color: g['waspadaKlaster'] == true
                                  ? const Color(0xFFDC2626)
                                  : const Color(0xFF0284C7),
                            ),
                            title: Text(
                              '${g['ghurfah'] ?? '-'}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                                'Kasus penyakit menular: ${g['jumlahMenular'] ?? 0} kasus'),
                            trailing: Text(
                              '${g['jumlahKunjungan'] ?? 0} kunjungan',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ))
                      .toList(),
                )
              : ghurfahLokal.isEmpty
                  ? const Text('Belum ada data kunjungan per Ghurfah.')
                  : Column(
                      children: ghurfahLokal.entries
                          .map((e) => ListTile(
                                dense: true,
                                title: Text(e.key,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                trailing: Text('${e.value} kunjungan'),
                              ))
                          .toList(),
                    ),
        ),
        const SizedBox(height: 16),
        AppSectionCard(
          judul:
              'Rekapitulasi 15 Besar Penyakit Poskestren (Standar Kemenkes RI / ICD-10)',
          child: topIcd.isNotEmpty
              ? Column(
                  children: topIcd
                      .map((d) => ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 15,
                              backgroundColor: const Color(0xFF047857),
                              child: Text(
                                '${d['jumlah'] ?? 0}',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                            title: Text(
                              '${d['icdKode'] ?? ''} — ${d['diagnosa'] ?? ''}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            trailing: Text('${d['jumlah'] ?? 0} kasus'),
                          ))
                      .toList(),
                )
              : rekapLokal.isEmpty
                  ? const Text('Belum ada data kunjungan klinis untuk direkap.')
                  : Column(
                      children: rekapLokal.entries
                          .map((e) => ListTile(
                                dense: true,
                                title: Text(e.key,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                trailing: Text('${e.value} kasus'),
                              ))
                          .toList(),
                    ),
        ),
      ],
    );
  }

  Widget _kartuAngka(String label, String nilai, Color warna,
      {double lebar = 240}) {
    return Container(
      width: lebar,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardBgOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: warna.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(nilai,
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w800, color: warna)),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }
}
