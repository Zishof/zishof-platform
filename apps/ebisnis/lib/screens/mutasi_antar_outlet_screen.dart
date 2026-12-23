import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../api_client.dart';
import '../parse_util.dart';
import '../services/diff_daftar_lokal.dart';
import '../services/master_offline.dart';
import '../widgets/proses_simpan_master.dart';
import '../sesi.dart';
import '../widgets/app_shell.dart';
import '../widgets/app_components.dart';
import '../theme/app_colors.dart';
import '../widgets/kilau_perubahan.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';

final _formatAngka = NumberFormat.decimalPattern('id_ID');

/// Layar "Mutasi Stok Antar Outlet" (Fase 3 roadmap F&B, gap-closure permintaan user 2026-08-11)
/// -- kirim/transfer stok dari toko ini ke toko lain. Padanan langsung JSP `mutasi_antar_outlet.jsp`
/// & Electron `mutasi-antar-outlet-renderer.js`, lewat aksi server `mutasi_stok_simpan`/`_list`/
/// `_toko_list`/`_produk_list` (lihat JavaDoc `KantinHelper.mutasiStokSimpan` dkk).
///
/// Karena tiap outlet punya baris Produk TERPISAH utk "barang yang sama", server MENCOCOKKAN
/// OTOMATIS produk tujuan via kode/barcode -- kalau gagal/ambigu (`butuhPilihManual`), kotak "pilih
/// manual" muncul, form resubmit dgn `produk_tujuan_id` eksplisit.
///
/// Server MENOLAK aksi simpan/produk_list bila pemanggil bukan supervisor/admin -- layar ini
/// menyembunyikan form entri utk kasir biasa (`Sesi.instance.bolehKelola`) dan hanya menampilkan
/// riwayat (readonly).
class MutasiAntarOutletScreen extends StatefulWidget {
  const MutasiAntarOutletScreen({super.key});
  @override
  State<MutasiAntarOutletScreen> createState() =>
      _MutasiAntarOutletScreenState();
}

class _MutasiAntarOutletScreenState extends State<MutasiAntarOutletScreen>
    with JejakGalat {
  Map<String, dynamic>?
      _tokoAsalTerpilih; // hanya diisi manual utk admin; non-admin pakai Sesi.instance.tokoId
  Map<String, dynamic>? _tokoTujuanTerpilih;
  Map<String, dynamic>? _produkAsalTerpilih;
  Map<String, dynamic>? _produkTujuanManualTerpilih;

  // ---- MUTASI BANYAK PRODUK (permintaan grup WA "Bidang Ekopel C1", 23-12-2026)
  // Daftar produk yang akan dikirim sekaligus; tiap baris punya qty sendiri.
  // Dikirim lewat aksi `mutasi_stok_simpan_batch` (satu transaksi atomik).
  final List<_BarisMutasi> _barisProduk = [];

  final _qtyController = TextEditingController();
  final _keteranganController = TextEditingController();
  bool _menyimpan = false;
  String? _errorForm;
  bool _butuhPilihManual = false;

  bool _memuatRiwayat = false;
  String? _errorRiwayat;
  List<Map<String, dynamic>> _riwayat = [];
  // Diff emisi baca lokal-dulu (daftarCacheDulu) -- menggerakkan kilau baris
  // + banner "pembaruan dari server" (mutasi yang dikirim outlet lain).
  final DiffDaftarLokal _diff = DiffDaftarLokal();

  bool get _isAdmin => Sesi.instance.isAdmin;

  String? get _tokoAsalId => _isAdmin
      ? (_tokoAsalTerpilih == null ? null : '${_tokoAsalTerpilih!['id']}')
      : (Sesi.instance.tokoId == null ? null : '${Sesi.instance.tokoId}');

  @override
  void initState() {
    super.initState();
    if (!_isAdmin) _muatRiwayat();
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _keteranganController.dispose();
    for (final b in _barisProduk) {
      b.dispose();
    }
    super.dispose();
  }

  Future<void> _muatRiwayat() async {
    final tokoId = _tokoAsalId;
    if (tokoId == null) {
      setStateIfMounted(() => _riwayat = []);
      return;
    }
    setStateIfMounted(() {
      _memuatRiwayat = true;
      _errorRiwayat = null;
    });
    try {
      // BACA LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot cache tampil
      // seketika, hasil server menyusul + diff utk kilau baris. Cache dipisah
      // per TOKO ASAL supaya riwayat outlet lain tidak saling tercampur.
      // Jalur KIRIM STOK tetap online-only lewat ApiClient (transaksional).
      await MasterOffline.daftarCacheDulu(
          'mutasi_stok_list',
          {'toko_id': tokoId, 'limit': 100},
          'master:mutasi_stok:$tokoId', onData: (hasil) {
        if (!mounted) return;
        setStateIfMounted(() {
          _riwayat = _diff.terapkan(hasil);
          _memuatRiwayat = false;
        });
      });
    } catch (e) {
      setStateIfMounted(() => _errorRiwayat = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuatRiwayat = false);
    }
  }

  Future<void> _pilihTokoAsal() async {
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SheetPilihToko(judul: 'Pilih Toko Asal'),
    );
    if (dipilih == null) return;
    setStateIfMounted(() {
      _tokoAsalTerpilih = dipilih;
      _produkAsalTerpilih = null;
      _resetPilihManual();
    });
    await _muatRiwayat();
  }

  Future<void> _pilihTokoTujuan() async {
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SheetPilihToko(judul: 'Pilih Toko Tujuan'),
    );
    if (dipilih == null) return;
    setStateIfMounted(() {
      _tokoTujuanTerpilih = dipilih;
      _resetPilihManual();
    });
  }

  Future<void> _pilihProdukAsal() async {
    final tokoId = _tokoAsalId;
    if (tokoId == null) {
      setStateIfMounted(() => _errorForm = 'Pilih Toko Asal terlebih dahulu.');
      return;
    }
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _SheetPilihProduk(tokoId: tokoId, judul: 'Pilih Produk Asal'),
    );
    if (dipilih != null) setStateIfMounted(() => _produkAsalTerpilih = dipilih);
  }

  /// Tambah BEBERAPA produk sekaligus ke daftar yang akan dimutasi.
  Future<void> _tambahProdukBanyak() async {
    final tokoId = _tokoAsalId;
    if (tokoId == null) {
      setStateIfMounted(() => _errorForm = 'Pilih Toko Asal terlebih dahulu.');
      return;
    }
    final dipilih = await showModalBottomSheet<List<Map<String, dynamic>>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SheetPilihProdukBanyak(
        tokoId: tokoId,
        judul: 'Pilih Produk (boleh lebih dari satu)',
        sudahDipilih: {for (final b in _barisProduk) '${b.produk['id']}'},
      ),
    );
    if (dipilih == null || dipilih.isEmpty) return;
    setStateIfMounted(() {
      for (final p in dipilih) {
        final id = '${p['id']}';
        if (_barisProduk.any((b) => '${b.produk['id']}' == id)) continue;
        _barisProduk.add(_BarisMutasi(p, '1'));
      }
      _errorForm = null;
    });
  }

  void _hapusBaris(int index) {
    setStateIfMounted(() {
      _barisProduk.removeAt(index).dispose();
    });
  }

  Future<void> _pilihProdukTujuanManual() async {
    final tokoTujuanId = _tokoTujuanTerpilih?['id'];
    if (tokoTujuanId == null) return;
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SheetPilihProduk(
          tokoId: '$tokoTujuanId', judul: 'Pilih Produk Tujuan'),
    );
    if (dipilih != null)
      setStateIfMounted(() => _produkTujuanManualTerpilih = dipilih);
  }

  void _resetPilihManual() {
    _butuhPilihManual = false;
    _produkTujuanManualTerpilih = null;
  }

  Future<void> _kirimStok() async {
    final tokoAsalId = _tokoAsalId;
    final tokoTujuanId = _tokoTujuanTerpilih?['id'];

    if (tokoAsalId == null || tokoTujuanId == null) {
      setStateIfMounted(
          () => _errorForm = 'Toko asal dan toko tujuan wajib diisi.');
      return;
    }

    // Susun daftar baris yang akan dikirim: daftar multi-produk (_barisProduk)
    // bila ada; bila kosong -> pakai formulir satu-produk lama (kompatibel).
    final items = <Map<String, dynamic>>[];
    for (final b in _barisProduk) {
      final q = parseDesimal(b.qtyController.text);
      if (q == null || q <= 0) {
        final nama = '${b.produk['nama'] ?? b.produk['kode'] ?? ''}';
        setStateIfMounted(() => _errorForm =
            'Jumlah (qty) untuk "$nama" wajib diisi lebih dari 0.');
        return;
      }
      items.add({
        'produk_asal_id': b.produk['id'],
        'qty': q,
      });
    }
    if (items.isEmpty) {
      final produkAsalId = _produkAsalTerpilih?['id'];
      final qty = parseDesimal(_qtyController.text);
      if (produkAsalId == null) {
        setStateIfMounted(
            () => _errorForm = 'Toko asal, toko tujuan, dan produk wajib diisi.');
        return;
      }
      if (qty == null || qty <= 0) {
        setStateIfMounted(
            () => _errorForm = 'Jumlah (qty) wajib diisi lebih dari 0.');
        return;
      }
      items.add({
        'produk_asal_id': produkAsalId,
        'qty': qty,
        if (_produkTujuanManualTerpilih != null)
          'produk_tujuan_id': _produkTujuanManualTerpilih!['id'],
      });
    }

    setStateIfMounted(() {
      _menyimpan = true;
      _errorForm = null;
    });
    try {
      final keterangan = _keteranganController.text.trim();
      final payload = <String, dynamic>{
        'toko_id': tokoAsalId,
        'toko_tujuan_id': tokoTujuanId,
        'keterangan': keterangan,
        'items': items,
      };
      final namaBaris = _barisProduk.isNotEmpty
          ? _barisProduk
              .map((b) => '${b.produk['nama'] ?? b.produk['kode'] ?? ''}')
              .join(', ')
          : '${_produkAsalTerpilih?['nama'] ?? ''}';

      // LOKAL DULU: kiriman ditulis ke antrean + snapshot daftar sebelum menyentuh
      // jaringan, lalu dikirim. Offline tidak menahan pengguna.
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'mutasi_stok_simpan_batch',
        body: payload,
        kunci: 'mutasi_stok:baru:${DateTime.now().microsecondsSinceEpoch}',
        cacheKey: 'master:mutasi_stok:$tokoAsalId',
        rowLokal: {
          'toko_id': tokoAsalId,
          'toko_tujuan_id': tokoTujuanId,
          'qty': items.fold<double>(
              0, (t, e) => t + (e['qty'] as num).toDouble()),
          'keterangan': keterangan,
          'waktu': DateTime.now().toIso8601String(),
          'produkAsalNama': namaBaris,
          'produkTujuanNama': '${_produkTujuanManualTerpilih?['nama'] ?? ''}',
        },
      );
      if (hasil['offline'] == true && mounted) {
        // Pencocokan produk tujuan diputuskan SERVER; saat offline pertanyaan itu
        // baru bisa muncul setelah antreannya terkirim. Disebut apa adanya supaya
        // pengguna tidak menganggap perpindahan stok sudah pasti selesai.
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Kiriman tersimpan di perangkat dan akan dikirim otomatis. '
                'Bila produk tujuan perlu dipilih manual, pertanyaannya muncul setelah terkirim.')));
        setStateIfMounted(() {
          _qtyController.clear();
          for (final b in _barisProduk) {
            b.dispose();
          }
          _barisProduk.clear();
        });
        return;
      }
      // Server memetakan "00" DAN "92" (butuh pilih manual) ke status "success"
      // supaya ApiClient.aksi tidak membuang body (butuhPilihManual/kandidatPerBaris).
      if (hasil['butuhPilihManual'] == true) {
        setStateIfMounted(() {
          _butuhPilihManual = true;
          _errorForm = (hasil['description'] as String?) ??
              'Ada produk yang perlu dipilih manual di toko tujuan.';
        });
        return;
      }
      final jumlah = (hasil['jumlah'] as num?)?.toInt() ?? items.length;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(jumlah > 1
                ? 'Stok berhasil dikirim: $jumlah produk ke ${_tokoTujuanTerpilih?['nama'] ?? 'toko tujuan'}.'
                : 'Stok berhasil dikirim ke ${_tokoTujuanTerpilih?['nama'] ?? 'toko tujuan'}.')));
      }
      setStateIfMounted(() {
        _qtyController.clear();
        _keteranganController.clear();
        _produkAsalTerpilih = null;
        for (final b in _barisProduk) {
          b.dispose();
        }
        _barisProduk.clear();
        _resetPilihManual();
      });
      await _muatRiwayat();
    } catch (e) {
      setStateIfMounted(() => _errorForm = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  Widget _kotakPilih(String label, String? nilai, VoidCallback onTap,
      {bool aktif = true}) {
    return InkWell(
      onTap: aktif ? onTap : null,
      child: InputDecorator(
        decoration: AppFormStyle.fieldDecoration(context, labelText: label),
        child: Row(
          children: [
            Expanded(
                child: Text(nilai ?? '-- Belum dipilih --',
                    style: TextStyle(
                        color: nilai == null ? Colors.black38 : null))),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.mutasiAntarOutlet,
      judul: 'Mutasi Stok Antar Outlet',
      subjudul: 'Kirim/transfer stok produk ke toko/outlet lain',
      scrollable: false,
      body: RefreshIndicator(
        onRefresh: _muatRiwayat,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (Sesi.instance.bolehKelola) ...[
              AppFormSection(
                judul: 'Kirim Stok ke Toko Lain',
                deskripsi:
                    'Sistem mencocokkan produk tujuan otomatis via kode/barcode. Bila tidak ditemukan/ambigu, pilih produk tujuan secara manual.',
                children: [
                  if (_isAdmin) ...[
                    _kotakPilih(
                        'Toko Asal *',
                        _tokoAsalTerpilih == null
                            ? null
                            : '${_tokoAsalTerpilih!['nama']}',
                        _pilihTokoAsal),
                    const SizedBox(height: 12),
                  ],
                  _kotakPilih(
                      'Toko Tujuan *',
                      _tokoTujuanTerpilih == null
                          ? null
                          : '${_tokoTujuanTerpilih!['nama']}',
                      _pilihTokoTujuan),
                  const SizedBox(height: 12),
                  _kotakPilih(
                    'Produk / Barang (Toko Asal) *',
                    _produkAsalTerpilih == null
                        ? null
                        : '${_produkAsalTerpilih!['nama']}',
                    _pilihProdukAsal,
                    aktif: _tokoAsalId != null,
                  ),
                  if (_produkAsalTerpilih != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                          'Stok saat ini: ${_formatAngka.format(_produkAsalTerpilih!['stok'] ?? 0)}',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.black54)),
                    ),
                  const SizedBox(height: 12),

                  // ---- MUTASI BANYAK PRODUK: tombol tambah + daftar baris (qty per produk)
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _tokoAsalId == null ? null : _tambahProdukBanyak,
                        icon: const Icon(Icons.playlist_add, size: 18),
                        label: const Text('Tambah Produk (bisa banyak)'),
                      ),
                      if (_barisProduk.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text('${_barisProduk.length} produk dipilih',
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                      ],
                    ],
                  ),
                  if (_barisProduk.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.borderOf(context)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < _barisProduk.length; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                            '${_barisProduk[i].produk['nama'] ?? ''}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600)),
                                        Text(
                                            'Kode: ${_barisProduk[i].produk['kode'] ?? '-'} · Stok: ${_formatAngka.format(_barisProduk[i].produk['stok'] ?? 0)}',
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.black54)),
                                      ],
                                    ),
                                  ),
                                  SizedBox(
                                    width: 84,
                                    child: TextField(
                                      controller:
                                          _barisProduk[i].qtyController,
                                      keyboardType: const TextInputType
                                          .numberWithOptions(decimal: true),
                                      decoration: AppFormStyle.fieldDecoration(
                                          context,
                                          labelText: 'Qty'),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Hapus produk ini',
                                    onPressed: () => _hapusBaris(i),
                                    icon: const Icon(Icons.close,
                                        size: 18, color: Colors.red),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _qtyController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: AppFormStyle.fieldDecoration(context,
                        labelText: 'Jumlah (Qty) *'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _keteranganController,
                    decoration: AppFormStyle.fieldDecoration(context,
                        labelText: 'Keterangan (opsional)'),
                  ),
                  if (_butuhPilihManual) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: AppColors.latarLembut(AppColors.warning),
                          borderRadius: BorderRadius.circular(10)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                              'Produk yang sama tidak ditemukan otomatis di toko tujuan -- pilih produk tujuan secara manual:',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.warning)),
                          const SizedBox(height: 10),
                          _kotakPilih(
                              'Produk Tujuan',
                              _produkTujuanManualTerpilih == null
                                  ? null
                                  : '${_produkTujuanManualTerpilih!['nama']}',
                              _pilihProdukTujuanManual),
                        ],
                      ),
                    ),
                  ],
                  if (_errorForm != null && !_butuhPilihManual)
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(top: 12),
                      decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8)),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_errorForm!,
                            style: TextStyle(color: Colors.red.shade700)),
                        AppDetailGalatOpsional(detail: detailUntuk(_errorForm)),
                      ]),
                    ),
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton.icon(
                      onPressed: _menyimpan ? null : _kirimStok,
                      icon: _menyimpan
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.compare_arrows, size: 18),
                      label: const Text('Kirim Stok'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 12)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ] else
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                    'Hanya admin/supervisor toko yang dapat mencatat Mutasi Stok Antar Outlet. Riwayat di bawah tetap bisa dilihat.',
                    style: TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                        fontStyle: FontStyle.italic)),
              ),
            const Text('Riwayat Mutasi Stok',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            BannerPerubahanServer(
              key: ValueKey('perubahan:${_diff.versi}'),
              baru: _diff.idBaru.length,
              berubah: _diff.idBerubah.length,
              dihapus: _diff.jumlahHapus,
            ),
            if (_tokoAsalId == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                    'Pilih Toko Asal di atas untuk melihat riwayat mutasi toko itu.'),
              )
            else if (_memuatRiwayat)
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
                emptyText: 'Belum ada riwayat mutasi stok.',
                columns: const [
                  AppTableColumn('Waktu', flex: 2),
                  AppTableColumn('Arah', flex: 1),
                  AppTableColumn('Produk Asal', flex: 2),
                  AppTableColumn('Produk Tujuan', flex: 2),
                  AppTableColumn('Qty', flex: 1, align: TextAlign.right),
                  AppTableColumn('Keterangan', flex: 2),
                ],
                rows: _riwayat.map((m) {
                  final masuk = m['arah'] == 'masuk';
                  return AppTableRowData(cells: [
                    AppTableCell(
                      flex: 2,
                      child: KilauBaris(
                        kunci: '${m['id'] ?? m['_kunci'] ?? ''}',
                        idBaru: _diff.idBaru,
                        idBerubah: _diff.idBerubah,
                        child: Text('${m['waktu']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                    ),
                    AppTableCell(
                      flex: 1,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                            color: AppColors.latarLembut(
                                masuk ? AppColors.success : AppColors.danger),
                            borderRadius: BorderRadius.circular(999)),
                        child: Text(masuk ? 'Masuk' : 'Keluar',
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: masuk
                                    ? AppColors.success
                                    : AppColors.danger)),
                      ),
                    ),
                    AppTableCell.text('${m['produkAsalNama'] ?? '-'}', flex: 2),
                    AppTableCell.text('${m['produkTujuanNama'] ?? '-'}',
                        flex: 2),
                    AppTableCell.text(_formatAngka.format(m['qty'] ?? 0),
                        flex: 1, align: TextAlign.right),
                    AppTableCell.text('${m['keterangan'] ?? '-'}', flex: 2),
                  ]);
                }).toList(),
              ),
          ],
        ),
      ),
    );
  }
}

/// Bottom-sheet picker Toko (SEMUA toko aktif, bukan cuma toko sendiri -- lihat JavaDoc server
/// `KantinHelper.mutasiStokTokoList`).
class _SheetPilihToko extends StatefulWidget {
  final String judul;
  const _SheetPilihToko({required this.judul});
  @override
  State<_SheetPilihToko> createState() => _SheetPilihTokoState();
}

class _SheetPilihTokoState extends State<_SheetPilihToko> with JejakGalat {
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _daftar = [];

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
      final hasil = await ApiClient.instance.aksi('mutasi_stok_toko_list', {});
      setStateIfMounted(() => _daftar =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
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
            Text(widget.judul,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 12),
            Expanded(
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(_error!),
                          AppDetailGalatOpsional(detail: detailUntuk(_error)),
                        ]))
                      : ListView(
                          controller: scrollController,
                          children: [
                            ..._daftar.map((t) => ListTile(
                                  leading:
                                      const Icon(Icons.storefront_outlined),
                                  title: Text('${t['nama']}'),
                                  onTap: () => Navigator.of(context).pop(t),
                                )),
                            if (_daftar.isEmpty)
                              const Padding(
                                  padding: EdgeInsets.all(20),
                                  child: Text('Tidak ada toko ditemukan.')),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Satu baris produk pada formulir Mutasi Stok Antar Outlet (mutasi banyak produk).
class _BarisMutasi {
  final Map<String, dynamic> produk;
  final TextEditingController qtyController;
  _BarisMutasi(this.produk, String qtyAwal)
      : qtyController = TextEditingController(text: qtyAwal);

  void dispose() => qtyController.dispose();
}

/// Bottom-sheet picker Produk DI TOKO MANAPUN (lihat JavaDoc server `KantinHelper.mutasiStokProdukList`
/// -- beda dari `PencarianProdukBanbox` yg bersumber dari cache lokal toko SENDIRI, di sini `toko_id`
/// eksplisit boleh toko lain).
class _SheetPilihProduk extends StatefulWidget {
  final String tokoId;
  final String judul;
  const _SheetPilihProduk({required this.tokoId, required this.judul});
  @override
  State<_SheetPilihProduk> createState() => _SheetPilihProdukState();
}

class _SheetPilihProdukState extends State<_SheetPilihProduk> with JejakGalat {
  final _cariController = TextEditingController();
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _daftar = [];

  @override
  void initState() {
    super.initState();
    _cari('');
  }

  @override
  void dispose() {
    _cariController.dispose();
    super.dispose();
  }

  Future<void> _cari(String keyword) async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('mutasi_stok_produk_list',
          {'toko_id': widget.tokoId, 'keyword': keyword});
      setStateIfMounted(() => _daftar =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.judul,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 12),
            AppSearchField(
              controller: _cariController,
              labelText: 'Cari nama/kode produk...',
              scanProduk: true,
              gayaForm: true,
              onChanged: _cari,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(_error!),
                          AppDetailGalatOpsional(detail: detailUntuk(_error)),
                        ]))
                      : ListView(
                          controller: scrollController,
                          children: [
                            ..._daftar.map((p) => ListTile(
                                  leading:
                                      const Icon(Icons.inventory_2_outlined),
                                  title: Text('${p['nama']}'),
                                  subtitle: Text(
                                      'Kode: ${p['kode'] ?? '-'} · Stok: ${_formatAngka.format(p['stok'] ?? 0)}'),
                                  onTap: () => Navigator.of(context).pop(p),
                                )),
                            if (_daftar.isEmpty)
                              const Padding(
                                  padding: EdgeInsets.all(20),
                                  child: Text('Tidak ada produk ditemukan.')),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom-sheet picker BEBERAPA produk sekaligus (mutasi banyak produk).
/// Mengembalikan `List<Map<String,dynamic>>` berisi produk yang dicentang.
class _SheetPilihProdukBanyak extends StatefulWidget {
  final String tokoId;
  final String judul;
  final Set<String> sudahDipilih;
  const _SheetPilihProdukBanyak({
    required this.tokoId,
    required this.judul,
    this.sudahDipilih = const {},
  });
  @override
  State<_SheetPilihProdukBanyak> createState() =>
      _SheetPilihProdukBanyakState();
}

class _SheetPilihProdukBanyakState extends State<_SheetPilihProdukBanyak>
    with JejakGalat {
  final _cariController = TextEditingController();
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _daftar = [];
  final Set<String> _dipilih = {};

  @override
  void initState() {
    super.initState();
    _cari('');
  }

  @override
  void dispose() {
    _cariController.dispose();
    super.dispose();
  }

  Future<void> _cari(String keyword) async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('mutasi_stok_produk_list',
          {'toko_id': widget.tokoId, 'keyword': keyword});
      setStateIfMounted(() => _daftar =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (e) {
      setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.judul,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                Text('${_dipilih.length} dipilih',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 12),
            AppSearchField(
              controller: _cariController,
              labelText: 'Cari nama/kode produk...',
              scanProduk: true,
              gayaForm: true,
              onChanged: _cari,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(_error!),
                          AppDetailGalatOpsional(detail: detailUntuk(_error)),
                        ]))
                      : ListView(
                          controller: scrollController,
                          children: [
                            ..._daftar.map((p) {
                              final id = '${p['id']}';
                              final sudah =
                                  widget.sudahDipilih.contains(id) ||
                                      _dipilih.contains(id);
                              return CheckboxListTile(
                                value: sudah,
                                dense: true,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: Text('${p['nama']}'),
                                subtitle: Text(
                                    'Kode: ${p['kode'] ?? '-'} · Stok: ${_formatAngka.format(p['stok'] ?? 0)}'),
                                onChanged: widget.sudahDipilih.contains(id)
                                    ? null
                                    : (cek) => setStateIfMounted(() {
                                          if (cek == true) {
                                            _dipilih.add(id);
                                          } else {
                                            _dipilih.remove(id);
                                          }
                                        }),
                              );
                            }),
                            if (_daftar.isEmpty)
                              const Padding(
                                  padding: EdgeInsets.all(20),
                                  child: Text('Tidak ada produk ditemukan.')),
                          ],
                        ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(null),
                    child: const Text('Batal'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: _dipilih.isEmpty
                        ? null
                        : () {
                            final terpilih = _daftar
                                .where((p) => _dipilih.contains('${p['id']}'))
                                .toList();
                            Navigator.of(context).pop(terpilih);
                          },
                    child: Text('Tambahkan (${_dipilih.length})'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
