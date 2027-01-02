import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api_client.dart';
import '../../services/master_offline.dart';
import '../../services/simpan_berkas_helper.dart';
import '../../services/simple_xlsx.dart';
import '../../widgets/riwayat_data_dialog.dart';
import '../../widgets/kilau_perubahan.dart';
import '../../widgets/proses_simpan_master.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/safe_state.dart';
import '../../widgets/app_shell.dart';
import 'pos_help.dart';

final _rp =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

/// <h3>Persediaan Apotik -- FASE B (formularium, batch/ED, PBF, opname, retur).</h3>
///
/// Lima tab di atas aksi server FASE B (`apotik_terima_barang`,
/// `apotik_opname_simpan`, `apotik_retur_simpan`, `apotik_batch_monitor`) +
/// formularium (`apotik_item_cari`/`apotik_item_profil_simpan`). Semua mutasi
/// stok terjadi di server lewat ledger SIRS bertanda -- layar ini tidak pernah
/// menghitung stok sendiri.
/// Hak per menu Apotik dari peladen, dipakai bersama oleh ketiga formulir di
/// berkas ini (Terima Barang, Opname, Retur). Peta kosong = belum dimuat.
Map<String, Map<String, bool>> _hakApotik = {};

/// Tombol dipadamkan HANYA bila peladen benar-benar bilang tidak boleh. Selama
/// haknya belum tiba, tombol dibiarkan hidup -- peladen tetap gerbang sebenarnya.
bool _bolehApotik(String kunciMenu, String aksi) {
  if (_hakApotik.isEmpty) return true;
  final menu = _hakApotik[kunciMenu];
  if (menu == null) return true;
  return menu[aksi] != false;
}

class PersediaanApotikScreen extends StatefulWidget {
  final int tabAwal;
  const PersediaanApotikScreen({super.key, this.tabAwal = 0});

  @override
  State<PersediaanApotikScreen> createState() => _PersediaanApotikScreenState();
}

class _PersediaanApotikScreenState extends State<PersediaanApotikScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  final GlobalKey<_TabFormulariumState> _formulariumKey =
      GlobalKey<_TabFormulariumState>();
  bool _provisionBerjalan = false;
  String _statusProvision = '';

  @override
  void initState() {
    super.initState();
    _tab = TabController(
        length: 5, vsync: this, initialIndex: widget.tabAwal.clamp(0, 4));
    _tab.addListener(_ubahTab);
    unawaited(_pulihkanPemantauanProvision());
  }

  void _ubahTab() {
    if (!_tab.indexIsChanging && mounted) setState(() {});
  }

  Future<void> _isiDataContoh() async {
    final setuju = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Isi data contoh Apotik?'),
        content: const Text(
            'Server akan menyiapkan 10.000 obat, 5.000 racikan, batch, stok, '
            'tenaga medis, dan akun demo secara idempoten. Data lama tidak '
            'digandakan. Fitur ini hanya dapat berjalan pada toko demo.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Batal')),
          FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.auto_awesome_outlined),
              label: const Text('Mulai di Latar')),
        ],
      ),
    );
    if (setuju != true) return;
    setStateIfMounted(() => _provisionBerjalan = true);
    setStateIfMounted(() => _statusProvision = 'Memulai...');
    try {
      final hasil = await ApiClient.instance.aksi('apotik_provision_demo', {
        'konfirmasi': 'SEED-DEMO-APOTIK',
        'background': true,
      });
      if (!mounted) return;
      setStateIfMounted(() => _statusProvision = 'Sedang diproses...');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('${hasil['description'] ?? 'Data contoh sedang dibuat.'}')));
      await _pantauProvisionSampaiSelesai();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memulai data contoh: $e')));
      setStateIfMounted(() => _provisionBerjalan = false);
      setStateIfMounted(() => _statusProvision = 'Gagal');
    }
  }

  Future<void> _pulihkanPemantauanProvision() async {
    try {
      final hasil = await _statusProvisionServer();
      if (!mounted || hasil['berjalan'] != true) return;
      setStateIfMounted(() {
        _provisionBerjalan = true;
        _statusProvision = _statusTahapProvision(hasil);
      });
      await _pantauProvisionSampaiSelesai();
    } catch (_) {
      // Status latar bukan blocker saat layar pertama kali dibuka.
    }
  }

  Future<Map<String, dynamic>> _statusProvisionServer() {
    return ApiClient.instance.aksi('apotik_provision_demo', {
      'konfirmasi': 'SEED-DEMO-APOTIK',
      'status_only': true,
    });
  }

  String _ringkasProvision(dynamic value) {
    final teks = '$value'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (teks.isEmpty) return 'Tanpa rincian dari server.';
    return teks.length > 500 ? '${teks.substring(0, 500)}...' : teks;
  }

  String _statusTahapProvision(Map<String, dynamic> hasil) {
    final tahap = '${hasil['tahap'] ?? ''}'.trim();
    return tahap.isEmpty ? 'Sedang diproses...' : tahap;
  }

  Future<void> _pantauProvisionSampaiSelesai() async {
    var gagalStatusBeruntun = 0;
    while (mounted) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      Map<String, dynamic> hasil;
      try {
        hasil = await _statusProvisionServer();
        gagalStatusBeruntun = 0;
      } catch (e) {
        gagalStatusBeruntun++;
        if (gagalStatusBeruntun < 5) continue;
        rethrow;
      }
      if (hasil['berjalan'] == true) {
        final tahap = _statusTahapProvision(hasil);
        if (_statusProvision != tahap) {
          setStateIfMounted(() => _statusProvision = tahap);
        }
        continue;
      }

      final berhasil = await _provisionBerhasilKompatibel(hasil);
      setStateIfMounted(() {
        _provisionBerjalan = false;
        _statusProvision = berhasil ? 'Selesai' : 'Gagal';
      });
      if (!mounted) return;
      if (berhasil) {
        _tab.animateTo(0);
        await _formulariumKey.currentState?.muatUlang();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Data contoh selesai dan daftar obat sudah dimuat ulang.'),
          backgroundColor: Colors.green,
        ));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Pembuatan data contoh gagal: ${_ringkasProvision(hasil['ringkasan'])}'),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 12),
        ));
      }
      return;
    }
  }

  /// Server lama belum mengirim field `selesai` dan `berhasil`. Tetap baca
  /// ringkasan hasil worker dan, sebagai verifikasi terakhir, cek satu item
  /// formularium. Ini mencegah UI melaporkan gagal padahal commit sudah sukses.
  Future<bool> _provisionBerhasilKompatibel(Map<String, dynamic> hasil) async {
    if (hasil.containsKey('selesai') || hasil.containsKey('berhasil')) {
      return hasil['selesai'] == true && hasil['berhasil'] == true;
    }
    final ringkasan = '${hasil['ringkasan'] ?? ''}'.trim();
    if (ringkasan.toUpperCase().startsWith('GAGAL')) return false;
    if (ringkasan.startsWith('{')) {
      try {
        final parsed = jsonDecode(ringkasan);
        if (parsed is Map && '${parsed['status']}' == '00') return true;
      } catch (_) {
        // Ringkasan bukan JSON; lanjutkan ke pemeriksaan data aktual.
      }
    }
    try {
      final daftar = await ApiClient.instance.aksi('apotik_item_cari', {
        'keyword': '',
        'page_size': 1,
      });
      final data = daftar['data'];
      return data is List && data.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _tab.removeListener(_ubahTab);
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bantuan = const [
      'apotik_formularium',
      'apotik_batch',
      'apotik_pengadaan',
      'apotik_stok_opname',
      'apotik_retur'
    ][_tab.index];
    final bolehDataContoh = Sesi.instance.bolehDataSample;
    return AppShell(
      menuAktif: MenuEBisnis.persediaanApotik,
      judul: 'Obat & Persediaan',
      subjudul: 'Formularium, batch, PBF, stok opname, dan retur obat',
      scrollable: false,
      actionsAppBar: [PosHelp.button(context, bantuan, compact: true)],
      aksiHeader: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (bolehDataContoh)
            OutlinedButton.icon(
              onPressed: _provisionBerjalan ? null : _isiDataContoh,
              icon: _provisionBerjalan
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome_outlined, size: 18),
              label: Text(_provisionBerjalan
                  ? (_statusProvision.isEmpty
                      ? 'Memproses Data Contoh...'
                      : _statusProvision)
                  : 'Data Contoh'),
            ),
          PosHelp.button(context, bantuan),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: AppColors.cardBgOf(context),
            borderRadius: BorderRadius.circular(10),
            child: TabBar(
              controller: _tab,
              isScrollable: true,
              tabs: const [
                Tab(text: 'Formularium'),
                Tab(text: 'Batch & Kedaluwarsa'),
                Tab(text: 'Penerimaan PBF'),
                Tab(text: 'Stok Opname'),
                Tab(text: 'Retur Obat'),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                _TabFormularium(key: _formulariumKey),
                const _TabBatchMonitor(),
                const _TabPenerimaanPbf(),
                const _TabOpname(),
                const _TabRetur(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Picker item bersama -- cari via `apotik_item_cari`, kembalikan Map item.
Future<Map<String, dynamic>?> _pilihItem(BuildContext context) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _SheetCariItem(),
  );
}

class _SheetCariItem extends StatefulWidget {
  const _SheetCariItem();

  @override
  State<_SheetCariItem> createState() => _SheetCariItemState();
}

class _SheetCariItemState extends State<_SheetCariItem> {
  final _cari = TextEditingController();
  Timer? _debounce;
  bool _memuat = false;
  List<Map<String, dynamic>> _data = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _cari.dispose();
    super.dispose();
  }

  void _berubah(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (v.trim().isEmpty) return;
      setStateIfMounted(() => _memuat = true);
      try {
        final hasil = await ApiClient.instance
            .aksi('apotik_item_cari', {'keyword': v.trim(), 'page_size': 20});
        setStateIfMounted(() => _data =
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
      } catch (_) {
        // Biarkan daftar lama; kegagalan cari bukan blocker sheet.
      } finally {
        setStateIfMounted(() => _memuat = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.8,
      expand: false,
      builder: (context, sc) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: AppSearchField(
            controller: _cari,
            hintText: 'Cari obat: kode / barcode / nama...',
            scanProduk: true,
            autofocus: true,
            debounce: Duration.zero,
            onChanged: _berubah,
          ),
        ),
        Expanded(
          child: _memuat
              ? const Center(child: CircularProgressIndicator())
              : ListView.separated(
                  controller: sc,
                  itemCount: _data.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final it = _data[i];
                    return ListTile(
                      dense: true,
                      title: Text('${it['nama']}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                          '${it['kode']} • stok ${it['stok']} • ${it['golonganObat']}',
                          style: const TextStyle(fontSize: 11.5)),
                      onTap: () => Navigator.pop(context, it),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

// =============================================================================
// Helper validasi & DatePicker Tanggal Kedaluwarsa (ED) tahun 2020..2100
// =============================================================================

/// Validasi tanggal kedaluwarsa `YYYY-MM-DD` dengan tahun wajar `2020..2100`
/// agar salah ketik seperti `0016-04-19` ditolak sebelum dikirim.
bool _edValid(String raw) {
  final s = raw.trim();
  if (!RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(s)) return false;
  final dt = DateTime.tryParse(s);
  if (dt == null) return false;
  return dt.year >= 2020 && dt.year <= 2100;
}

Future<String?> _pilihTanggalEdKalender(
  BuildContext context, {
  String? nilaiAwal,
}) async {
  DateTime init = DateTime.now().add(const Duration(days: 365));
  if (nilaiAwal != null && _edValid(nilaiAwal)) {
    init = DateTime.parse(nilaiAwal.trim());
  }
  if (init.year < 2020) init = DateTime(2026, 12, 31);
  if (init.year > 2100) init = DateTime(2030, 12, 31);
  final pilih = await showDatePicker(
    context: context,
    initialDate: init,
    firstDate: DateTime(2020, 1, 1),
    lastDate: DateTime(2100, 12, 31),
    helpText: 'Pilih Tanggal Kedaluwarsa (ED)',
  );
  if (pilih == null) return null;
  return DateFormat('yyyy-MM-dd').format(pilih);
}

String _fmtQty(dynamic v) {
  final d = (v as num?)?.toDouble() ?? 0;
  return d == d.roundToDouble() ? '${d.toInt()}' : d.toStringAsFixed(1);
}

// =============================================================================
// Tab 1 -- Formularium: daftar obat/alkes + Tambah, Edit, Hapus & Profil
// =============================================================================

class _TabFormularium extends StatefulWidget {
  const _TabFormularium({super.key});

  @override
  State<_TabFormularium> createState() => _TabFormulariumState();
}

class _TabFormulariumState extends State<_TabFormularium> {
  final _cari = TextEditingController();
  bool _memuat = false;
  String _filterJenis = 'SEMUA';
  List<Map<String, dynamic>> _data = [];
  Set<String> _idBaru = {};
  Set<String> _idBerubah = {};
  int _jumlahHapus = 0;
  int _versiPerubahan = 0;

  Future<void> _muat() async {
    setStateIfMounted(() => _memuat = true);
    try {
      await MasterOffline.daftarCacheDulu(
          'apotik_item_cari',
          {
            if (_cari.text.trim().isNotEmpty) 'keyword': _cari.text.trim(),
            'page_size': 300,
          },
          'master:apotik_item', onData: (hasil) {
        if (!mounted) return;
        final dariServer = hasil['dariServer'] == true;
        final hakBaru = hasil['hak'];
        if (hakBaru is Map) {
          _hakApotik = hakBaru.map((k, v) => MapEntry(
              '$k',
              v is Map
                  ? v.map((a, b) => MapEntry('$a', b == true))
                  : <String, bool>{}));
        }
        setStateIfMounted(() {
          _data = ((hasil['data'] as List?) ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where((e) => e['nonaktif'] != true)
              .toList();
          _idBaru = dariServer
              ? Set<String>.from(hasil['idBaru'] as Set? ?? const <String>{})
              : {};
          _idBerubah = dariServer
              ? Set<String>.from(hasil['idBerubah'] as Set? ?? const <String>{})
              : {};
          _jumlahHapus = dariServer ? (hasil['jumlahHapus'] as int? ?? 0) : 0;
          if (dariServer &&
              (_idBaru.isNotEmpty ||
                  _idBerubah.isNotEmpty ||
                  _jumlahHapus > 0)) {
            _versiPerubahan++;
          }
          _memuat = false;
        });
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal: $e')));
      }
    } finally {
      setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> muatUlang() => _muat();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _cari.dispose();
    super.dispose();
  }

  String _jenisKatalogItem(Map<String, dynamic> it) {
    final jk = '${it['jenisItemKatalog'] ?? ''}'.trim().toUpperCase();
    if (jk == 'ALKES' || jk == 'OBAT') return jk;
    final gab = '${it['jenisKode'] ?? ''} ${it['jenisNama'] ?? ''}'.toUpperCase();
    return (gab.contains('ALK') || gab.contains('ALAT')) ? 'ALKES' : 'OBAT';
  }

  Future<void> _bukaFormObat({Map<String, dynamic>? itemUbah}) async {
    final modeTambah = itemUbah == null;
    final kodeCtrl =
        TextEditingController(text: '${itemUbah?['kode'] ?? ''}'.trim());
    final namaCtrl =
        TextEditingController(text: '${itemUbah?['nama'] ?? ''}'.trim());
    String jenisKatalog =
        itemUbah == null ? 'OBAT' : _jenisKatalogItem(itemUbah);
    final kategoriCtrl = TextEditingController(
      text: '${itemUbah?['kategoriKlinis'] ?? itemUbah?['kandungan'] ?? ''}'
          .trim(),
    );
    final kodeRegistCtrl = TextEditingController(
      text: '${itemUbah?['kodeRegistrasi'] ?? ''}'.trim(),
    );
    final hetAwal =
        (itemUbah?['het'] as num?) ?? (itemUbah?['hargaJual'] as num?) ?? 0;
    final hetCtrl = TextEditingController(
      text: hetAwal.toDouble() <= 0 ? '0' : '${hetAwal.round()}',
    );
    final hrgBeliAwal = (itemUbah?['hargaBeli'] as num?) ?? 0;
    final hargaBeliCtrl = TextEditingController(
      text: hrgBeliAwal.toDouble() <= 0 ? '0' : '${hrgBeliAwal.round()}',
    );
    String satuanKemasan =
        '${itemUbah?['satuanKemasan'] ?? itemUbah?['satuan'] ?? 'TAB'}'
            .trim()
            .toUpperCase();
    if (satuanKemasan.isEmpty) satuanKemasan = 'TAB';
    const daftarSatuanStandar = <String>[
      'TAB',
      'CAPS',
      'STRIP',
      'BOTOL',
      'TUBE',
      'POT',
      'SUPP',
      'SACHET',
      'AMPUL',
      'LABU',
      'ROLL',
      'BOX',
      'PCS',
    ];
    if (!daftarSatuanStandar.contains(satuanKemasan)) {
      if (satuanKemasan.startsWith('TAB')) {
        satuanKemasan = 'TAB';
      } else if (satuanKemasan.startsWith('KAP')) {
        satuanKemasan = 'CAPS';
      } else {
        satuanKemasan = 'TAB';
      }
    }
    var golongan = '${itemUbah?['golonganObat'] ?? 'BEBAS'}'.toUpperCase();
    if (!const [
      'BEBAS',
      'BEBAS_TERBATAS',
      'KERAS',
      'NARKOTIKA',
      'PSIKOTROPIKA'
    ].contains(golongan)) {
      golongan = 'BEBAS';
    }
    var lasa = itemUbah?['lasa'] == true;
    final stokSaatIni = (itemUbah?['stok'] as num?)?.toDouble() ?? 0;
    final stokAwalCtrl = TextEditingController(
      text: modeTambah ? '0' : _fmtQty(stokSaatIni),
    );
    final edCtrl = TextEditingController(
      text: '${itemUbah?['edKeterangan'] ?? ''}'.trim(),
    );
    final edBatchTanggalCtrl = TextEditingController();

    final simpan = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(modeTambah
              ? 'Tambah Obat / Alkes Baru'
              : 'Ubah Obat / Alkes — ${itemUbah['nama']}'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: kodeCtrl,
                          decoration: InputDecoration(
                            labelText: modeTambah
                                ? 'Kode (Kosongkan = Otomatis APTxxxx)'
                                : 'Kode Obat / Alkes *',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          value: jenisKatalog,
                          decoration: const InputDecoration(
                            labelText: 'Jenis Barang *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'OBAT', child: Text('OBAT')),
                            DropdownMenuItem(
                                value: 'ALKES',
                                child: Text('ALKES (Alat Kesehatan)')),
                          ],
                          onChanged: (v) =>
                              setD(() => jenisKatalog = v ?? 'OBAT'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: namaCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Obat / Barang *',
                      hintText: 'Contoh: PARACETAMOL 500 MG / KASSA STERIL',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: kategoriCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Kategori / Indikasi (DEMAM, FLU, dll.)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: satuanKemasan,
                          decoration: const InputDecoration(
                            labelText: 'Satuan *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: daftarSatuanStandar
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) =>
                              setD(() => satuanKemasan = v ?? 'TAB'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: kodeRegistCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Kode Regist / NIE BPOM',
                            hintText: 'Contoh: GBL0806505704A1',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: hetCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'HET / Harga Satuan (Rp)',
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
                        child: DropdownButtonFormField<String>(
                          value: golongan,
                          decoration: const InputDecoration(
                            labelText: 'Golongan Obat',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'BEBAS', child: Text('Bebas')),
                            DropdownMenuItem(
                                value: 'BEBAS_TERBATAS',
                                child: Text('Bebas Terbatas')),
                            DropdownMenuItem(
                                value: 'KERAS', child: Text('Keras')),
                            DropdownMenuItem(
                                value: 'NARKOTIKA', child: Text('Narkotika')),
                            DropdownMenuItem(
                                value: 'PSIKOTROPIKA',
                                child: Text('Psikotropika')),
                          ],
                          onChanged: (v) =>
                              setD(() => golongan = v ?? 'BEBAS'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: edCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Keterangan Expired (mis. MEI,2027)',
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
                          controller: stokAwalCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText: modeTambah
                                ? 'Stok Awal (Opsional)'
                                : 'Jumlah Stok Fisik Saat Ini (Sistem: ${_fmtQty(stokSaatIni)})',
                            helperText: modeTambah
                                ? null
                                : 'Ubah angka ini untuk menyesuaikan jumlah stok obat secara langsung',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: edBatchTanggalCtrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: modeTambah
                                ? 'Tanggal ED Batch Awal (Kalender)'
                                : 'Tanggal ED Batch Baru (Opsional)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.calendar_month_outlined,
                                  size: 18),
                              onPressed: () async {
                                final tgl = await _pilihTanggalEdKalender(
                                  ctx,
                                  nilaiAwal: edBatchTanggalCtrl.text,
                                );
                                if (tgl != null) {
                                  setD(() => edBatchTanggalCtrl.text = tgl);
                                }
                              },
                            ),
                          ),
                          onTap: () async {
                            final tgl = await _pilihTanggalEdKalender(
                              ctx,
                              nilaiAwal: edBatchTanggalCtrl.text,
                            );
                            if (tgl != null) {
                              setD(() => edBatchTanggalCtrl.text = tgl);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('LASA (Look-Alike Sound-Alike)'),
                    subtitle: const Text(
                        'Beri penanda khusus agar nama obat mirip tidak tertukar',
                        style: TextStyle(fontSize: 11)),
                    value: lasa,
                    onChanged: (v) => setD(() => lasa = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              onPressed: () {
                if (namaCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content: Text('Nama obat / barang wajib diisi.')),
                  );
                  return;
                }
                if (edBatchTanggalCtrl.text.trim().isNotEmpty &&
                    !_edValid(edBatchTanggalCtrl.text.trim())) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content: Text(
                            'Tanggal ED wajib antara tahun 2020 s.d. 2100.')),
                  );
                  return;
                }
                Navigator.pop(ctx, true);
              },
              icon: const Icon(Icons.save_outlined),
              label: Text(modeTambah ? 'Tambah Obat' : 'Simpan Perubahan'),
            ),
          ],
        ),
      ),
    );
    if (simpan != true || !mounted) return;

    final hetVal =
        double.tryParse(hetCtrl.text.trim().replaceAll('.', '')) ?? 0;
    final beliVal =
        double.tryParse(hargaBeliCtrl.text.trim().replaceAll('.', '')) ?? 0;
    final rawStokTeks = stokAwalCtrl.text.trim().replaceAll(',', '.');
    final stokInput = double.tryParse(rawStokTeks);
    final stokAwal = stokInput ?? 0;
    final adaPerubahanStokEdit = !modeTambah &&
        stokInput != null &&
        stokInput >= 0 &&
        (stokInput - stokSaatIni).abs() > 0.0001;
    final idKunci = itemUbah?['id'] ?? 'baru:${DateTime.now().microsecondsSinceEpoch}';

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_item_simpan',
        kunci: 'apotik_item:$idKunci:${DateTime.now().millisecondsSinceEpoch}',
        body: {
          if (itemUbah != null) 'item_id': itemUbah['id'],
          if (kodeCtrl.text.trim().isNotEmpty)
            'kode': kodeCtrl.text.trim().toUpperCase(),
          'nama': namaCtrl.text.trim(),
          'jenis_item_katalog': jenisKatalog,
          'kategori_klinis': kategoriCtrl.text.trim(),
          'kandungan': kategoriCtrl.text.trim(),
          'kode_registrasi': kodeRegistCtrl.text.trim(),
          'satuan_nama': satuanKemasan,
          'satuan_kemasan': satuanKemasan,
          'het': hetVal,
          'harga_jual': hetVal,
          'harga_beli': beliVal,
          'golongan_obat': golongan,
          'lasa': lasa,
          'ed_keterangan': edCtrl.text.trim(),
          if (modeTambah && stokAwal > 0) 'stok_awal': stokAwal,
          if (adaPerubahanStokEdit) 'stok_fisik': stokInput,
          if (edBatchTanggalCtrl.text.trim().isNotEmpty)
            'tanggal_kadaluarsa': edBatchTanggalCtrl.text.trim(),
        },
      );
      await _muat();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal simpan: $e')));
      }
    }
  }

  Future<void> _sesuaikanStokCepat(Map<String, dynamic> it) async {
    final id = (it['id'] as num?)?.toInt();
    if (id == null) return;
    final stokLama = (it['stok'] as num?)?.toDouble() ?? 0;
    final sat = '${it['satuanKemasan'] ?? it['satuan'] ?? 'TAB'}'.trim();
    final stokCtrl = TextEditingController(text: _fmtQty(stokLama));
    final ketCtrl = TextEditingController();

    final simpan = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Input / Sesuaikan Jumlah Obat — ${it['nama']}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Kode: ${it['kode']}  •  Stok Sistem Saat Ini: ${_fmtQty(stokLama)} $sat',
                style:
                    const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: stokCtrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Jumlah Stok Fisik Terbaru ($sat) *',
                  helperText:
                      'Masukkan total jumlah obat yang tersedia saat ini (bisa 0 atau angka fisik)',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ketCtrl,
                decoration: const InputDecoration(
                  labelText: 'Catatan Penyesuaian (Opsional)',
                  hintText: 'Mis. Hitung fisik rak / stok awal',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF047857),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Simpan Jumlah Stok'),
          ),
        ],
      ),
    );
    if (simpan != true || !mounted) return;

    final fisikBaru =
        double.tryParse(stokCtrl.text.trim().replaceAll(',', '.'));
    if (fisikBaru == null || fisikBaru < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Jumlah stok fisik harus berupa angka >= 0.')),
      );
      return;
    }

    // Optimistic UI (0 ms)
    setStateIfMounted(() => it['stok'] = fisikBaru);
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_opname_simpan',
        kunci:
            'apotik_opname:cepat:$id:${DateTime.now().microsecondsSinceEpoch}',
        body: {
          'keterangan': ketCtrl.text.trim().isEmpty
              ? 'Penyesuaian cepat Formularium'
              : ketCtrl.text.trim(),
          'items': [
            {
              'item_id': id,
              'qty_fisik': fisikBaru,
            }
          ],
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF047857),
          content: Text(
              'Stok ${it['nama']} diperbarui menjadi ${_fmtQty(fisikBaru)} $sat.'),
        ),
      );
      await _muat();
    } catch (e) {
      setStateIfMounted(() => it['stok'] = stokLama);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal menyesuaikan stok: $e')));
      }
    }
  }

  Future<void> _hapusObat(Map<String, dynamic> it) async {
    final ya = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Obat / Alkes dari Formularium?'),
        content: Text(
          'Hapus "${it['kode']} — ${it['nama']}" dari daftar aktif?\n'
          'Riwayat rekam medis lama yang pernah memakai obat ini tetap aman.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ya != true || !mounted) return;

    // Optimistic UI: langsung hilangkan dari layar
    final idHapus = it['id'];
    setStateIfMounted(() {
      _data.removeWhere((e) => e['id'] == idHapus);
    });
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_item_hapus',
        kunci: 'apotik_item:$idHapus',
        body: {'item_id': idHapus},
      );
      await _muat();
    } catch (e) {
      await _muat();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal menghapus: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tersaring = _data.where((it) {
      if (_filterJenis == 'SEMUA') return true;
      return _jenisKatalogItem(it) == _filterJenis;
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 600;
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isMobile) ...[
                AppSearchField(
                  controller: _cari,
                  hintText: 'Cari kode, nama obat/alkes, atau kategori...',
                  scanProduk: true,
                  onChanged: (_) => _muat(),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<String>(
                      value: _filterJenis,
                      items: const [
                        DropdownMenuItem(value: 'SEMUA', child: Text('Semua')),
                        DropdownMenuItem(value: 'OBAT', child: Text('Obat')),
                        DropdownMenuItem(value: 'ALKES', child: Text('Alkes')),
                      ],
                      onChanged: (v) =>
                          setStateIfMounted(() => _filterJenis = v ?? 'SEMUA'),
                    ),
                    if (_bolehApotik('apotik_formularium', 'create'))
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _bukaFormObat(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Tambah Obat / Alkes'),
                      ),
                  ],
                ),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: AppSearchField(
                        controller: _cari,
                        hintText:
                            'Cari kode, nama obat/alkes, atau kategori...',
                        scanProduk: true,
                        onChanged: (_) => _muat(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _filterJenis,
                      items: const [
                        DropdownMenuItem(value: 'SEMUA', child: Text('Semua')),
                        DropdownMenuItem(value: 'OBAT', child: Text('Obat')),
                        DropdownMenuItem(value: 'ALKES', child: Text('Alkes')),
                      ],
                      onChanged: (v) =>
                          setStateIfMounted(() => _filterJenis = v ?? 'SEMUA'),
                    ),
                    const SizedBox(width: 8),
                    if (_bolehApotik('apotik_formularium', 'create'))
                      FilledButton.icon(
                        onPressed: () => _bukaFormObat(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Tambah Obat / Alkes'),
                      ),
                  ],
                ),
              const SizedBox(height: 8),
              BannerPerubahanServer(
                key: ValueKey('perubahan:$_versiPerubahan'),
                baru: _idBaru.length,
                berubah: _idBerubah.length,
                dihapus: _jumlahHapus,
              ),
              Expanded(
                child: _memuat
                    ? const Center(child: CircularProgressIndicator())
                    : tersaring.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                    'Belum ada data obat/alkes yang cocok.'),
                                const SizedBox(height: 10),
                                if (_bolehApotik('apotik_formularium', 'create'))
                                  FilledButton.icon(
                                    onPressed: () => _bukaFormObat(),
                                    icon: const Icon(Icons.add),
                                    label:
                                        const Text('Tambah Obat / Alkes Baru'),
                                  ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: tersaring.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final it = tersaring[i];
                              final terkendali = it['terkendali'] == true;
                              final jenisKat = _jenisKatalogItem(it);
                              final katKlinis =
                                  '${it['kategoriKlinis'] ?? it['kandungan'] ?? ''}'
                                      .trim();
                              final nie =
                                  '${it['kodeRegistrasi'] ?? ''}'.trim();
                              final sat =
                                  '${it['satuanKemasan'] ?? it['satuan'] ?? 'TAB'}'
                                      .trim();
                              final het = (it['het'] as num?)?.toDouble() ??
                                  (it['hargaJual'] as num?)?.toDouble() ??
                                  0;
                              final edKet =
                                  '${it['edKeterangan'] ?? ''}'.trim();

                              final aksiItem = Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (it['lasa'] == true)
                                    const StatusPill(
                                        label: 'LASA',
                                        warna: Color(0xFFB8860B)),
                                  StatusPill(
                                      label: '${it['golonganObat']}',
                                      warna: terkendali
                                          ? AppColors.danger
                                          : AppColors.teal),
                                  if (_bolehApotik(
                                      'apotik_stok_opname', 'create'))
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip:
                                          'Input / Sesuaikan Jumlah Stok Obat',
                                      icon: const Icon(
                                          Icons.inventory_2_outlined,
                                          size: 17,
                                          color: Color(0xFF047857)),
                                      onPressed: () => _sesuaikanStokCepat(it),
                                    ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Ubah Data & Stok Obat',
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 17, color: Color(0xFF0284C7)),
                                    onPressed: () =>
                                        _bukaFormObat(itemUbah: it),
                                  ),
                                  if (_bolehApotik(
                                      'apotik_formularium', 'delete'))
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Hapus Obat',
                                      icon: const Icon(Icons.delete_outline,
                                          size: 17, color: Colors.red),
                                      onPressed: () => _hapusObat(it),
                                    ),
                                  IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Riwayat data ini (AuditTrails)',
                                      icon: const Icon(Icons.history, size: 16),
                                      onPressed: () => tampilkanRiwayatData(
                                          context,
                                          entitas: 'apotik_item',
                                          id: it['id'],
                                          judul: '${it['nama'] ?? ''}')),
                                ],
                              );

                              final subTeks = [
                                jenisKat,
                                if (katKlinis.isNotEmpty) katKlinis,
                                'Stok: ${_fmtQty(it['stok'])} $sat',
                                'HET: ${_rp.format(het)}',
                                if (nie.isNotEmpty && nie != '-') 'NIE: $nie',
                                if (edKet.isNotEmpty && edKet != '-')
                                  'ED: $edKet',
                              ].join(' • ');

                              return KilauBaris(
                                kunci: '${it['id'] ?? it['_kunci'] ?? ''}',
                                idBaru: _idBaru,
                                idBerubah: _idBerubah,
                                child: isMobile
                                    ? InkWell(
                                        onTap: () =>
                                            _bukaFormObat(itemUbah: it),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 8, horizontal: 4),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${it['kode']} — ${it['nama']}',
                                                style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 13.5),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                subTeks,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: AppColors
                                                      .textSecondaryOf(context),
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: aksiItem,
                                              ),
                                            ],
                                          ),
                                        ),
                                      )
                                    : ListTile(
                                        dense: true,
                                        title: Text(
                                          '${it['kode']} — ${it['nama']}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700),
                                        ),
                                        subtitle: Text(
                                          subTeks,
                                          style:
                                              const TextStyle(fontSize: 11.5),
                                        ),
                                        trailing: aksiItem,
                                        onTap: () =>
                                            _bukaFormObat(itemUbah: it),
                                      ),
                              );
                            },
                          ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// =============================================================================
// Tab 2 -- Batch & Kedaluwarsa (monitor + Ubah ED + Hapus Batch)
// =============================================================================

class _TabBatchMonitor extends StatefulWidget {
  const _TabBatchMonitor();

  @override
  State<_TabBatchMonitor> createState() => _TabBatchMonitorState();
}

class _TabBatchMonitorState extends State<_TabBatchMonitor> {
  bool _memuat = true;
  int _hari = 0; // 0 = Tampilkan Semua Batch Aktif
  List<Map<String, dynamic>> _data = [];

  Future<void> _muat() async {
    setStateIfMounted(() => _memuat = true);
    try {
      final hasil = await ApiClient.instance.aksi(
          'apotik_batch_monitor', {'hari_ke_depan': _hari, 'page_size': 100});
      setStateIfMounted(() => _data =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal: $e')));
      }
    } finally {
      setStateIfMounted(() => _memuat = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _ubahTanggalEd(Map<String, dynamic> b) async {
    final tglBaru = await _pilihTanggalEdKalender(
      context,
      nilaiAwal: '${b['tanggalKadaluarsa'] ?? ''}',
    );
    if (tglBaru == null || !mounted) return;
    final kadId = b['kadaluarsaId'];
    setStateIfMounted(() => b['tanggalKadaluarsa'] = tglBaru);
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_batch_ed_ubah',
        kunci: 'apotik_batch_ed:$kadId',
        body: {
          'kadaluarsa_id': kadId,
          'tanggal_kadaluarsa': tglBaru,
        },
      );
      await _muat();
    } catch (e) {
      await _muat();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal ubah ED: $e')));
      }
    }
  }

  Future<void> _hapusBatch(Map<String, dynamic> b) async {
    bool batalkanStok = false;
    final sisa = _fmtQty(b['sisa']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Hapus Catatan Batch & Kedaluwarsa?'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${b['kode']} — ${b['nama']}\n'
                  'ED: ${b['tanggalKadaluarsa']}  •  Sisa Batch: $sisa',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: batalkanStok,
                  onChanged: (v) => setD(() => batalkanStok = v == true),
                  title: Text(
                      'Sekalian kurangi/batalkan stok masuk sebesar $sisa'),
                  subtitle: const Text(
                    'Centang bila batch ini berasal dari salah input Penerimaan PBF.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              style:
                  FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Hapus Batch'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    final kadId = b['kadaluarsaId'];
    setStateIfMounted(() {
      _data.removeWhere((x) => x['kadaluarsaId'] == kadId);
    });
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_batch_hapus',
        kunci: 'apotik_batch_hapus:$kadId',
        body: {
          'kadaluarsa_id': kadId,
          'batalkan_stok': batalkanStok,
        },
      );
      await _muat();
    } catch (e) {
      await _muat();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal hapus batch: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        Row(children: [
          const Text('Filter Kedaluwarsa:'),
          const SizedBox(width: 8),
          DropdownButton<int>(
            value: _hari,
            items: const [
              DropdownMenuItem(value: 0, child: Text('Semua Batch Aktif')),
              DropdownMenuItem(value: 30, child: Text('<= 30 hari')),
              DropdownMenuItem(value: 90, child: Text('<= 90 hari')),
              DropdownMenuItem(value: 180, child: Text('<= 180 hari')),
              DropdownMenuItem(value: 365, child: Text('<= 1 tahun')),
            ],
            onChanged: (v) {
              _hari = v ?? 0;
              _muat();
            },
          ),
          const Spacer(),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _muat),
        ]),
        Expanded(
          child: _memuat
              ? const Center(child: CircularProgressIndicator())
              : _data.isEmpty
                  ? const Center(
                      child:
                          Text('Tidak ada batch pada filter ini.'))
                  : ListView.separated(
                      itemCount: _data.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final b = _data[i];
                        final expired = b['kedaluwarsa'] == true;
                        return ListTile(
                          dense: true,
                          leading: Icon(
                              expired
                                  ? Icons.dangerous_outlined
                                  : Icons.schedule,
                              color: expired
                                  ? AppColors.danger
                                  : AppColors.warning),
                          title: Text('${b['nama']}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                              '${b['kode']} • sisa ${_fmtQty(b['sisa'])} • ED ${b['tanggalKadaluarsa']}',
                              style: const TextStyle(fontSize: 11.5)),
                          trailing: Wrap(
                            spacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              StatusPill(
                                  label: expired ? 'KEDALUWARSA' : 'AKTIF',
                                  warna: expired
                                      ? AppColors.danger
                                      : AppColors.teal),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Ubah Tanggal ED',
                                icon: const Icon(Icons.edit_calendar_outlined,
                                    size: 18, color: Color(0xFF0284C7)),
                                onPressed: () => _ubahTanggalEd(b),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Hapus Batch',
                                icon: const Icon(Icons.delete_outline,
                                    size: 18, color: Colors.red),
                                onPressed: () => _hapusBatch(b),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

// =============================================================================
// Baris input bersama utk tab Penerimaan/Retur
// =============================================================================

class _BarisInput {
  final Map<String, dynamic> item;
  final TextEditingController qty = TextEditingController(text: '1');
  final TextEditingController harga = TextEditingController(text: '0');
  final TextEditingController ed = TextEditingController();
  _BarisInput(this.item);

  void dispose() {
    qty.dispose();
    harga.dispose();
    ed.dispose();
  }
}

// =============================================================================
// Tab 3 -- Penerimaan PBF (dengan pemilih tanggal ED kalender tahun 2020..2100)
// =============================================================================

class _TabPenerimaanPbf extends StatefulWidget {
  const _TabPenerimaanPbf();

  @override
  State<_TabPenerimaanPbf> createState() => _TabPenerimaanPbfState();
}

class _TabPenerimaanPbfState extends State<_TabPenerimaanPbf> {
  final _penyedia = TextEditingController();
  final _noFaktur = TextEditingController();
  final List<_BarisInput> _baris = [];
  bool _proses = false;

  @override
  void dispose() {
    _penyedia.dispose();
    _noFaktur.dispose();
    for (final b in _baris) {
      b.dispose();
    }
    super.dispose();
  }

  Future<void> _tambah() async {
    final it = await _pilihItem(context);
    if (it != null) setStateIfMounted(() => _baris.add(_BarisInput(it)));
  }

  Future<void> _simpan() async {
    if (_baris.isEmpty) return;
    for (var i = 0; i < _baris.length; i++) {
      final edTeks = _baris[i].ed.text.trim();
      if (edTeks.isNotEmpty && !_edValid(edTeks)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Baris ${i + 1} (${_baris[i].item['nama']}): Tanggal ED "$edTeks" tidak valid. Pilih dari kalender (tahun 2020..2100).'),
          ),
        );
        return;
      }
    }
    setStateIfMounted(() => _proses = true);
    try {
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'apotik_terima_barang',
        kunci: 'apotik_terima:baru:${DateTime.now().microsecondsSinceEpoch}',
        body: {
          'penyedia': _penyedia.text.trim(),
          'no_faktur': _noFaktur.text.trim(),
          'items': _baris
              .map((b) => {
                    'item_id': b.item['id'],
                    'qty': double.tryParse(b.qty.text) ?? 0,
                    'harga_beli':
                        double.tryParse(b.harga.text.replaceAll(',', '.')) ?? 0,
                    if (b.ed.text.trim().isNotEmpty)
                      'tanggal_kadaluarsa': b.ed.text.trim(),
                  })
              .toList(),
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(hasil['offline'] == true
                ? 'Penerimaan tersimpan di perangkat dan akan dikirim otomatis. '
                    'Rincian batch ED muncul setelah terkirim.'
                : 'Penerimaan tercatat: ${hasil['jumlahBaris']} baris, ${hasil['jumlahBatch']} batch ED.')));
        setStateIfMounted(() {
          for (final b in _baris) {
            b.dispose();
          }
          _baris.clear();
          _penyedia.clear();
          _noFaktur.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ditolak: $e')));
      }
    } finally {
      setStateIfMounted(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(12), children: [
      Row(children: [
        Expanded(
            child: TextField(
                controller: _penyedia,
                decoration: const InputDecoration(
                    labelText: 'PBF / Pemasok',
                    border: OutlineInputBorder(),
                    isDense: true))),
        const SizedBox(width: 8),
        Expanded(
            child: TextField(
                controller: _noFaktur,
                decoration: const InputDecoration(
                    labelText: 'No. Faktur',
                    border: OutlineInputBorder(),
                    isDense: true))),
      ]),
      const SizedBox(height: 10),
      ..._baris.asMap().entries.map((e) {
        final b = e.value;
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(children: [
              Row(children: [
                Expanded(
                    child: Text('${b.item['kode']} — ${b.item['nama']}',
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(
                    icon: const Icon(Icons.delete_outline,
                        size: 18, color: Colors.red),
                    onPressed: () => setStateIfMounted(() {
                          _baris.removeAt(e.key).dispose();
                        })),
              ]),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: b.qty,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Qty',
                            border: OutlineInputBorder(),
                            isDense: true))),
                const SizedBox(width: 6),
                Expanded(
                    child: TextField(
                        controller: b.harga,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Harga Beli',
                            border: OutlineInputBorder(),
                            isDense: true))),
                const SizedBox(width: 6),
                Expanded(
                    child: TextField(
                        controller: b.ed,
                        readOnly: true,
                        onTap: () async {
                          final tgl = await _pilihTanggalEdKalender(
                            context,
                            nilaiAwal: b.ed.text,
                          );
                          if (tgl != null) {
                            setStateIfMounted(() => b.ed.text = tgl);
                          }
                        },
                        decoration: InputDecoration(
                            labelText: 'ED (Pilih Kalender)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (b.ed.text.isNotEmpty)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.clear, size: 15),
                                    onPressed: () =>
                                        setStateIfMounted(() => b.ed.clear()),
                                  ),
                                const Padding(
                                  padding: EdgeInsets.only(right: 8),
                                  child: Icon(Icons.calendar_month_outlined,
                                      size: 17),
                                ),
                              ],
                            )))),
              ]),
            ]),
          ),
        );
      }),
      OutlinedButton.icon(
          onPressed: _tambah,
          icon: const Icon(Icons.add),
          label: const Text('Tambah Obat')),
      const SizedBox(height: 10),
      ElevatedButton.icon(
        onPressed: _baris.isEmpty ||
                _proses ||
                !_bolehApotik('apotik_pengadaan', 'create')
            ? null
            : _simpan,
        icon: _proses
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.inventory_2_outlined),
        label: const Text('Catat Penerimaan'),
        style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14)),
      ),
    ]);
  }
}

// =============================================================================
// Tab 4 -- Stok Opname Format Excel Poskestren + Ekspor/Impor XLSX + Hapus Riwayat
// =============================================================================

class _TabOpname extends StatefulWidget {
  const _TabOpname();

  @override
  State<_TabOpname> createState() => _TabOpnameState();
}

class _TabOpnameState extends State<_TabOpname> {
  static const _namaBulan = <String>[
    'JANUARI',
    'FEBRUARI',
    'MARET',
    'APRIL',
    'MEI',
    'JUNI',
    'JULI',
    'AGUSTUS',
    'SEPTEMBER',
    'OKTOBER',
    'NOVEMBER',
    'DESEMBER',
  ];

  int _bulan = DateTime.now().month;
  int _tahun = DateTime.now().year;
  String _filterJenis = 'SEMUA';
  final TextEditingController _cariCtrl = TextEditingController();
  bool _memuat = true;
  bool _proses = false;
  List<Map<String, dynamic>> _rekap = [];
  final Map<int, TextEditingController> _fisikCtrls = {};
  List<Map<String, dynamic>> _riwayat = [];

  @override
  void initState() {
    super.initState();
    _muatSemua();
  }

  @override
  void dispose() {
    _cariCtrl.dispose();
    for (final c in _fisikCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _muatSemua() async {
    setStateIfMounted(() => _memuat = true);
    try {
      final res = await ApiClient.instance.aksi('apotik_opname_rekap_bulanan', {
        'bulan': _bulan,
        'tahun': _tahun,
      });
      final riwRes = await ApiClient.instance.aksi('apotik_opname_riwayat', {
        'limit': 30,
      });
      final rows = ((res['data'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final riw = ((riwRes['data'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      for (final c in _fisikCtrls.values) {
        c.dispose();
      }
      _fisikCtrls.clear();
      for (final r in rows) {
        final id = (r['itemId'] as num?)?.toInt();
        if (id != null) {
          _fisikCtrls[id] =
              TextEditingController(text: _fmtQty(r['saldoSistem']));
        }
      }

      setStateIfMounted(() {
        _rekap = rows;
        _riwayat = riw;
        _memuat = false;
      });
    } catch (e) {
      setStateIfMounted(() => _memuat = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memuat kertas kerja opname: $e')),
        );
      }
    }
  }

  List<Map<String, dynamic>> _barisBerselisih() {
    final hasil = <Map<String, dynamic>>[];
    for (final r in _rekap) {
      final id = (r['itemId'] as num?)?.toInt();
      if (id == null) continue;
      final ctrl = _fisikCtrls[id];
      final teks = (ctrl?.text ?? '').trim();
      if (teks.isEmpty) continue;
      final fisik = double.tryParse(teks.replaceAll(',', '.'));
      if (fisik == null || fisik < 0) continue;
      final sistem = (r['saldoSistem'] as num?)?.toDouble() ?? 0;
      if ((fisik - sistem).abs() > 0.0001) {
        hasil.add({
          'item_id': id,
          'kode': r['kode'],
          'nama': r['nama'],
          'stok_sistem': sistem,
          'qty_fisik': fisik,
          'selisih': fisik - sistem,
        });
      }
    }
    return hasil;
  }

  Future<void> _simpanOpname() async {
    final berubah = _barisBerselisih();
    if (berubah.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Belum ada selisih antara Stok Fisik dan Saldo Sistem untuk disimpan.')),
      );
      return;
    }
    setStateIfMounted(() => _proses = true);
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_opname_simpan',
        kunci: 'apotik_opname:baru:${DateTime.now().microsecondsSinceEpoch}',
        body: {
          'keterangan': '${_namaBulan[_bulan - 1]} $_tahun',
          'items': berubah
              .map((b) => {
                    'item_id': b['item_id'],
                    'qty_fisik': b['qty_fisik'],
                  })
              .toList(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF047857),
          content: Text(
              'Stok Opname berhasil disimpan (${berubah.length} item disesuaikan).'),
        ),
      );
      await _muatSemua();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ditolak: $e')));
      }
    } finally {
      setStateIfMounted(() => _proses = false);
    }
  }

  Future<void> _hapusRiwayatOpname(Map<String, dynamic> r) async {
    final lid = r['ledgerId'];
    if (lid == null) return;
    final ya = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Koreksi Stok Opname?'),
        content: Text(
          'Hapus hasil opname "${r['kode']} — ${r['nama']}" '
          '(${r['keterangan']})?\nStok sistem akan dikembalikan seperti semula.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ya != true || !mounted) return;

    setStateIfMounted(() {
      _riwayat.removeWhere((x) => x['ledgerId'] == lid);
    });
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_opname_hapus',
        kunci: 'apotik_opname_hapus:$lid',
        body: {'ledger_id': lid},
      );
      await _muatSemua();
    } catch (e) {
      await _muatSemua();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal menghapus: $e')));
      }
    }
  }

  Future<void> _unduhExcelSo() async {
    final blnNama = _namaBulan[_bulan - 1];
    final headers = <String>[
      'NO',
      'KODE',
      'NAMA BARANG',
      'JENIS',
      'KATEGORI',
      'KODE REGIST',
      'HET',
      'SATUAN',
      'EXPIRED',
      'SALDO AWAL',
      'IN',
      'OUT',
      'SALDO SISTEM',
      'STOK FISIK',
      'SELISIH',
    ];
    final rows = <List<Object?>>[];
    for (var i = 0; i < _rekap.length; i++) {
      final r = _rekap[i];
      final id = (r['itemId'] as num?)?.toInt();
      final sistem = (r['saldoSistem'] as num?)?.toDouble() ?? 0;
      final fisik =
          double.tryParse((_fisikCtrls[id]?.text ?? '').trim()) ?? sistem;
      rows.add([
        i + 1,
        '${r['kode'] ?? ''}',
        '${r['nama'] ?? ''}',
        '${r['jenisItem'] ?? 'OBAT'}',
        '${r['kategoriKlinis'] ?? ''}',
        '${r['kodeRegistrasi'] ?? ''}',
        ((r['het'] as num?) ?? 0).round(),
        '${r['satuan'] ?? ''}',
        '${r['expired'] ?? ''}',
        ((r['saldoAwal'] as num?) ?? 0).toDouble(),
        ((r['masuk'] as num?) ?? 0).toDouble(),
        ((r['keluar'] as num?) ?? 0).toDouble(),
        sistem,
        fisik,
        fisik - sistem,
      ]);
    }
    final bytes = buildSimpleXlsxReport(
      sheetName: 'SO $blnNama $_tahun',
      rows: [
        ['LAPORAN STOK OPNAME OBAT & ALKES POSKESTREN — $blnNama $_tahun'],
        headers,
        ...rows,
      ],
      boldRows: const {1, 2},
      darkRows: const {2},
      columnWidths: const [
        5,
        11,
        30,
        9,
        15,
        18,
        11,
        9,
        13,
        12,
        8,
        8,
        13,
        12,
        10,
      ],
    );
    final namaSaran = 'SO_${blnNama}_${_tahun}_POSKESTREN.xlsx';
    final pathSimpan = await SimpanBerkasHelper.pilihLokasiSimpan(
      dialogTitle: 'Simpan Excel Stok Opname Poskestren',
      fileName: namaSaran,
      allowedExtensions: const ['xlsx'],
      bytesMobile: bytes,
    );
    if (pathSimpan == null || pathSimpan.isEmpty) return;
    if (!pathSimpan.startsWith('content://')) {
      await File(pathSimpan).writeAsBytes(bytes, flush: true);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Excel Stok Opname tersimpan: $pathSimpan')),
      );
    }
  }

  Future<void> _unggahExcelSo() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;
    final f = picked.files.single;
    final bytes = f.bytes ??
        (f.path != null ? await File(f.path!).readAsBytes() : null);
    if (bytes == null) return;

    try {
      final sheet = readSimpleXlsx(bytes);
      String normNie(String s) {
        var c = s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
        if (c.startsWith('KEMENKESRI')) c = c.substring(10);
        if (c.startsWith('POM')) c = c.substring(3);
        return c;
      }

      double? parseAngkaStokExcel(String raw) {
        var t = raw.trim().toUpperCase();
        if (t.isEmpty || t == '-') return null;
        if (t.startsWith('O ')) t = '0 ${t.substring(2)}';
        final m = RegExp(r'^([0-9]+(?:[.,][0-9]+)?)').firstMatch(t);
        if (m == null) return null;
        return double.tryParse(m.group(1)!.replaceAll(',', '.'));
      }

      // Mendukung header 1 baris maupun header 2 baris ter-merge (seperti SO OBAT POSKESTREN DESEMBER 2026.xlsx)
      int idxHeader = -1;
      int colKode = -1;
      int colNama = -1;
      int colNie = -1;
      int colFisik = -1;
      for (var r = 0; r < sheet.length && r < 10; r++) {
        final cur = sheet[r].map((c) => c.trim().toUpperCase()).toList();
        final prev = r > 0
            ? sheet[r - 1].map((c) => c.trim().toUpperCase()).toList()
            : const <String>[];
        final maxLen = cur.length > prev.length ? cur.length : prev.length;
        final gabung = List<String>.generate(maxLen, (i) {
          final a = i < prev.length ? prev[i] : '';
          final b = i < cur.length ? cur[i] : '';
          return b.isNotEmpty ? b : a;
        });

        final kIdx = gabung.indexWhere(
            (c) => c == 'KODE' || c == 'KODE OBAT' || c == 'KODE BARANG');
        final nIdx = gabung.indexWhere(
            (c) => c.contains('NAMA BARANG') || c == 'NAMA OBAT');
        final nieIdx = gabung.indexWhere((c) =>
            c.contains('KODE REGIST') ||
            c.contains('REGISTRASI') ||
            c == 'NIE');
        final fIdx = gabung.lastIndexWhere((c) =>
            c.contains('STOK FISIK') ||
            c.contains('STOK AKHIR') ||
            c.contains('SALDO AKHIR') ||
            c == 'FISIK');
        if ((kIdx >= 0 || nIdx >= 0 || nieIdx >= 0) && fIdx >= 0) {
          idxHeader = r;
          colKode = kIdx;
          colNama = nIdx;
          colNie = nieIdx;
          colFisik = fIdx;
          break;
        }
      }
      if (idxHeader < 0 || colFisik < 0) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Header kolom KODE/NAMA BARANG/KODE REGISTRASI dan STOK AKHIR/STOK FISIK tidak ditemukan pada Excel.'),
          ),
        );
        return;
      }

      int terisi = 0;
      setStateIfMounted(() {
        final sudahDipakai = <int>{};
        for (var r = idxHeader + 1; r < sheet.length; r++) {
          final baris = sheet[r];
          if (colFisik >= baris.length) continue;
          final nilaiFisik = parseAngkaStokExcel(baris[colFisik]);
          if (nilaiFisik == null || nilaiFisik < 0) continue;

          final kode = (colKode >= 0 && colKode < baris.length)
              ? baris[colKode].trim().toUpperCase()
              : '';
          final nie = (colNie >= 0 && colNie < baris.length)
              ? normNie(baris[colNie])
              : '';
          final nama = (colNama >= 0 && colNama < baris.length)
              ? baris[colNama].trim().toUpperCase()
              : '';

          Map<String, dynamic>? target;
          for (final item in _rekap) {
            final id = (item['itemId'] as num?)?.toInt();
            if (id == null || sudahDipakai.contains(id)) continue;
            if (kode.isNotEmpty &&
                '${item['kode'] ?? ''}'.trim().toUpperCase() == kode) {
              target = item;
              break;
            }
            if (nie.isNotEmpty &&
                normNie('${item['kodeRegistrasi'] ?? ''}') == nie) {
              target = item;
              break;
            }
          }
          if (target == null && nama.isNotEmpty) {
            for (final item in _rekap) {
              final id = (item['itemId'] as num?)?.toInt();
              if (id == null || sudahDipakai.contains(id)) continue;
              final nmItem = '${item['nama'] ?? ''}'.trim().toUpperCase();
              if (nmItem == nama || nmItem.startsWith('$nama (')) {
                target = item;
                break;
              }
            }
          }
          if (target != null) {
            final id = (target['itemId'] as num?)?.toInt();
            if (id != null && _fisikCtrls.containsKey(id)) {
              _fisikCtrls[id]!.text = _fmtQty(nilaiFisik);
              sudahDipakai.add(id);
              terisi++;
            }
          }
        }
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              '$terisi baris Stok Fisik berhasil dimuat dari Excel. Periksa kolom Selisih lalu klik Simpan Opname.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membaca berkas Excel: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _cariCtrl.text.trim().toLowerCase();
    final tampil = _rekap.where((r) {
      if (_filterJenis != 'SEMUA' &&
          '${r['jenisItem'] ?? 'OBAT'}'.toUpperCase() != _filterJenis) {
        return false;
      }
      if (q.isEmpty) return true;
      return '${r['kode']} ${r['nama']} ${r['kategoriKlinis']} ${r['kodeRegistrasi']}'
          .toLowerCase()
          .contains(q);
    }).toList();

    final jmlSelisih = _barisBerselisih().length;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<int>(
                value: _bulan,
                items: List.generate(
                  12,
                  (i) => DropdownMenuItem(
                    value: i + 1,
                    child: Text(_namaBulan[i]),
                  ),
                ),
                onChanged: (v) {
                  if (v == null) return;
                  setStateIfMounted(() => _bulan = v);
                  _muatSemua();
                },
              ),
              DropdownButton<int>(
                value: _tahun,
                items: [for (int y = 2025; y <= 2030; y++) y]
                    .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setStateIfMounted(() => _tahun = v);
                  _muatSemua();
                },
              ),
              DropdownButton<String>(
                value: _filterJenis,
                items: const [
                  DropdownMenuItem(value: 'SEMUA', child: Text('Obat + Alkes')),
                  DropdownMenuItem(value: 'OBAT', child: Text('Hanya Obat')),
                  DropdownMenuItem(value: 'ALKES', child: Text('Hanya Alkes')),
                ],
                onChanged: (v) =>
                    setStateIfMounted(() => _filterJenis = v ?? 'SEMUA'),
              ),
              SizedBox(
                width: 240,
                child: AppSearchField(
                  controller: _cariCtrl,
                  hintText: 'Cari kode / nama / kategori...',
                  onChanged: (_) => setStateIfMounted(() {}),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _rekap.isEmpty ? null : _unduhExcelSo,
                icon: const Icon(Icons.download_outlined, size: 17),
                label: const Text('Unduh Excel SO'),
              ),
              OutlinedButton.icon(
                onPressed: _rekap.isEmpty ? null : _unggahExcelSo,
                icon: const Icon(Icons.upload_file_outlined, size: 17),
                label: const Text('Upload Excel SO'),
              ),
              FilledButton.icon(
                onPressed: _proses ||
                        !_bolehApotik('apotik_stok_opname', 'create')
                    ? null
                    : _simpanOpname,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF047857),
                ),
                icon: _proses
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.fact_check_outlined, size: 17),
                label: Text(jmlSelisih > 0
                    ? 'Simpan Opname ($jmlSelisih Selisih)'
                    : 'Simpan Opname'),
              ),
              IconButton(
                tooltip: 'Muat Ulang',
                icon: const Icon(Icons.refresh),
                onPressed: _muatSemua,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _memuat
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowHeight: 38,
                          dataRowMinHeight: 40,
                          dataRowMaxHeight: 46,
                          columnSpacing: 14,
                          headingRowColor: WidgetStateProperty.all(
                              const Color(0xFFECFDF5)),
                          columns: const [
                            DataColumn(label: Text('NO')),
                            DataColumn(label: Text('KODE')),
                            DataColumn(label: Text('NAMA BARANG')),
                            DataColumn(label: Text('KATEGORI')),
                            DataColumn(label: Text('KODE REGIST')),
                            DataColumn(label: Text('HET'), numeric: true),
                            DataColumn(label: Text('SATUAN')),
                            DataColumn(label: Text('EXPIRED')),
                            DataColumn(
                                label: Text('SALDO AWAL'), numeric: true),
                            DataColumn(label: Text('IN'), numeric: true),
                            DataColumn(label: Text('OUT'), numeric: true),
                            DataColumn(
                                label: Text('SALDO SISTEM'), numeric: true),
                            DataColumn(label: Text('STOK FISIK')),
                            DataColumn(label: Text('SELISIH'), numeric: true),
                          ],
                          rows: List.generate(tampil.length, (idx) {
                            final r = tampil[idx];
                            final id = (r['itemId'] as num?)?.toInt() ?? 0;
                            final ctrl = _fisikCtrls[id];
                            final sistem =
                                (r['saldoSistem'] as num?)?.toDouble() ?? 0;
                            final fisik = double.tryParse(
                                    (ctrl?.text ?? '').replaceAll(',', '.')) ??
                                sistem;
                            final selisih = fisik - sistem;
                            final adaSelisih = selisih.abs() > 0.0001;
                            final kat = [
                              if ('${r['jenisItem'] ?? ''}' == 'ALKES') 'ALKES',
                              if ('${r['kategoriKlinis'] ?? ''}'
                                  .trim()
                                  .isNotEmpty)
                                '${r['kategoriKlinis']}',
                            ].join(' • ');
                            return DataRow(
                              color: adaSelisih
                                  ? WidgetStateProperty.all(
                                      const Color(0xFFFFFBEB))
                                  : null,
                              cells: [
                                DataCell(Text('${idx + 1}')),
                                DataCell(Text('${r['kode'] ?? ''}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700))),
                                DataCell(Text('${r['nama'] ?? ''}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600))),
                                DataCell(Text(kat.isEmpty ? '-' : kat)),
                                DataCell(Text(
                                    '${r['kodeRegistrasi'] ?? ''}'.isEmpty
                                        ? '-'
                                        : '${r['kodeRegistrasi']}')),
                                DataCell(Text(
                                    _rp.format((r['het'] as num?) ?? 0))),
                                DataCell(Text('${r['satuan'] ?? '-'}')),
                                DataCell(Text(
                                    '${r['expired'] ?? ''}'.isEmpty
                                        ? '-'
                                        : '${r['expired']}')),
                                DataCell(Text(_fmtQty(r['saldoAwal']))),
                                DataCell(Text(_fmtQty(r['masuk']))),
                                DataCell(Text(_fmtQty(r['keluar']))),
                                DataCell(Text(_fmtQty(sistem),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700))),
                                DataCell(
                                  SizedBox(
                                    width: 78,
                                    child: TextField(
                                      controller: ctrl,
                                      keyboardType: TextInputType.number,
                                      textAlign: TextAlign.right,
                                      onChanged: (_) =>
                                          setStateIfMounted(() {}),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 7),
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                ),
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        selisih > 0
                                            ? '+${_fmtQty(selisih)}'
                                            : _fmtQty(selisih),
                                        style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: !adaSelisih
                                              ? Colors.black54
                                              : (selisih > 0
                                                  ? const Color(0xFF047857)
                                                  : Colors.red.shade700),
                                        ),
                                      ),
                                      if (adaSelisih)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip:
                                              'Reset kembali ke Saldo Sistem',
                                          icon: const Icon(Icons.undo,
                                              size: 15, color: Colors.orange),
                                          onPressed: () {
                                            ctrl?.text = _fmtQty(sistem);
                                            setStateIfMounted(() {});
                                          },
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }),
                        ),
                      ),
                      if (_riwayat.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        const Divider(),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'Riwayat Koreksi Stok Opname Terakhir (Dapat Dihapus Bila Salah Input):',
                            style: TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                        ..._riwayat.map((rw) {
                          final sel = (rw['selisih'] as num?)?.toDouble() ?? 0;
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              sel >= 0
                                  ? Icons.trending_up
                                  : Icons.trending_down,
                              color: sel >= 0
                                  ? const Color(0xFF047857)
                                  : Colors.red.shade700,
                            ),
                            title: Text(
                              '${rw['kode']} — ${rw['nama']}  (${sel >= 0 ? '+${_fmtQty(sel)}' : _fmtQty(sel)})',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              '${rw['tanggal']} • ${rw['keterangan']} • oleh ${rw['oleh']}',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            trailing: IconButton(
                              tooltip: 'Hapus Hasil Opname Ini',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: () => _hapusRiwayatOpname(rw),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Tab 5 -- Retur Obat
// =============================================================================

class _TabRetur extends StatefulWidget {
  const _TabRetur();

  @override
  State<_TabRetur> createState() => _TabReturState();
}

class _TabReturState extends State<_TabRetur> {
  String _jenis = 'penjualan';
  final _keterangan = TextEditingController();
  final List<_BarisInput> _baris = [];
  bool _proses = false;

  @override
  void dispose() {
    _keterangan.dispose();
    for (final b in _baris) {
      b.dispose();
    }
    super.dispose();
  }

  Future<void> _tambah() async {
    final it = await _pilihItem(context);
    if (it != null) setStateIfMounted(() => _baris.add(_BarisInput(it)));
  }

  Future<void> _simpan() async {
    if (_baris.isEmpty) return;
    setStateIfMounted(() => _proses = true);
    try {
      // LOKAL DULU: retur ditulis ke antrean lebih dulu, baru dikirim.
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_retur_simpan',
        kunci: 'apotik_retur:baru:${DateTime.now().microsecondsSinceEpoch}',
        body: {
          'jenis': _jenis,
          'keterangan': _keterangan.text.trim(),
          'items': _baris
              .map((b) => {
                    'item_id': b.item['id'],
                    'qty': double.tryParse(b.qty.text) ?? 0,
                  })
              .toList(),
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Retur tercatat.')));
        setStateIfMounted(() {
          for (final b in _baris) {
            b.dispose();
          }
          _baris.clear();
          _keterangan.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ditolak: $e')));
      }
    } finally {
      setStateIfMounted(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(12), children: [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(
              value: 'penjualan',
              label: Text('Dari Pembeli (masuk)'),
              icon: Icon(Icons.assignment_return_outlined)),
          ButtonSegment(
              value: 'pbf',
              label: Text('Ke PBF (keluar)'),
              icon: Icon(Icons.local_shipping_outlined)),
        ],
        selected: {_jenis},
        onSelectionChanged: (s) => setStateIfMounted(() => _jenis = s.first),
      ),
      const SizedBox(height: 10),
      TextField(
          controller: _keterangan,
          decoration: const InputDecoration(
              labelText: 'Keterangan / alasan retur',
              border: OutlineInputBorder(),
              isDense: true)),
      const SizedBox(height: 10),
      ..._baris.asMap().entries.map((e) {
        final b = e.value;
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            dense: true,
            title: Text('${b.item['nama']}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('Stok: ${b.item['stok']}'),
            trailing: SizedBox(
              width: 100,
              child: TextField(
                  controller: b.qty,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Qty',
                      border: OutlineInputBorder(),
                      isDense: true)),
            ),
            onLongPress: () => setStateIfMounted(() {
              _baris.removeAt(e.key).dispose();
            }),
          ),
        );
      }),
      OutlinedButton.icon(
          onPressed: _tambah,
          icon: const Icon(Icons.add),
          label: const Text('Tambah Obat')),
      const SizedBox(height: 10),
      ElevatedButton.icon(
        onPressed: _baris.isEmpty ||
                _proses ||
                !_bolehApotik('apotik_retur', 'create')
            ? null
            : _simpan,
        icon: _proses
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.assignment_return_outlined),
        label: const Text('Catat Retur'),
        style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14)),
      ),
    ]);
  }
}
