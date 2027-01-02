import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api_client.dart';
import '../../app_variant.dart';
import '../../product_profile.dart';
import '../../sesi.dart';
import '../../services/master_offline.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/app_error_info.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/indikator_sinkron_master.dart';
import '../../widgets/jejak_galat.dart';
import '../../widgets/proses_simpan_master.dart';
import '../../widgets/safe_state.dart';
import 'pos_help.dart';

final _rp =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

/// <h3>Kasir Apotik -- obat jadi, resep, racikan, dan produksi farmasi.</h3>
///
/// Empat aturan yang MEMBEDAKAN apotek (perintah awal LANGKAH 3), semuanya
/// ditegakkan server (`apotik_bayar`) dan dicerminkan UI ini:
/// - TEBUS RESEP: memilih resep (`apotik_resep_list/detail`), termasuk resep
///   campuran obat jadi + racikan yang dibayar atomik di server.
/// - BATCH & KEDALUWARSA: item ber-batch wajib pilih batch; urutan FEFO
///   (terdekat kedaluwarsa dulu) dgn prefill otomatis; batch kedaluwarsa
///   TIDAK BISA dipilih sama sekali (dan server tetap menolaknya).
/// - OBAT TERKENDALI: menambah item narkotika/psikotropika memunculkan blok
///   register (pembeli + dokter/resep) yang WAJIB terisi -- transaksi DITAHAN
///   server bila register tak bisa dibuat.
/// - LASA: nama obat mirip ditampilkan BERBEDA (badge kuning + huruf tebal
///   sebagian) supaya tidak tertukar di daftar hasil cari.
class KasirApotikScreen extends StatefulWidget {
  const KasirApotikScreen({super.key});

  @override
  State<KasirApotikScreen> createState() => _KasirApotikScreenState();
}

enum _ModeKasir { obatBebas, resepDokter, racikan, produksi }

class _BarisKeranjang {
  final Map<String, dynamic> item;
  double qty;
  double harga;
  // batch terpilih: [{kadaluarsa_id, qty, tanggal}]
  List<Map<String, dynamic>> batch;
  _BarisKeranjang(this.item, this.qty, this.harga, this.batch);

  bool get terkendali => item['terkendali'] == true;
  bool get racikan => item['racikan'] == true;
  double get subtotal => qty * harga;
}

class _KasirApotikScreenState extends State<KasirApotikScreen> {
  final _cari = TextEditingController();
  final _namaPembeli = TextEditingController();
  final _alamatPembeli = TextEditingController();
  final _namaDokter = TextEditingController();
  final _uangDiterima = TextEditingController();
  Timer? _debounce;
  int _generasiCari = 0;
  bool _mencari = false;
  List<Map<String, dynamic>> _hasilCari = [];
  final List<_BarisKeranjang> _keranjang = [];
  int? _resepId;
  String _resepKode = '';
  bool _memproses = false;
  _ModeKasir _mode = _ModeKasir.obatBebas;
  List<Map<String, dynamic>> _caraBayar = [];
  int? _caraBayarId;

  String _kunciCache(String aksi, String rincian) =>
      'apotik:$aksi:${AppVariant.storageNamespace}:'
      'tenant-${Sesi.instance.tenantId ?? 0}:'
      'pengguna-${Uri.encodeComponent(Sesi.instance.userId)}:'
      'toko-${Sesi.instance.idTokoTerpilih ?? 0}:$rincian';

  bool get _adaTerkendali => _keranjang.any((b) => b.terkendali);
  bool get _adaRacikan => _keranjang.any((b) => b.racikan);
  Map<String, dynamic>? get _caraBayarAktif {
    for (final c in _caraBayar) {
      if ((c['id'] as num?)?.toInt() == _caraBayarId) return c;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _muatCaraBayar();
    scheduleMicrotask(() => _jalankanCari('', ++_generasiCari));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cari.dispose();
    _namaPembeli.dispose();
    _alamatPembeli.dispose();
    _namaDokter.dispose();
    _uangDiterima.dispose();
    super.dispose();
  }

  Future<void> _muatCaraBayar() async {
    try {
      final cacheKey = 'apotik:cara_bayar:${AppVariant.storageNamespace}:'
          'tenant-${Sesi.instance.tenantId ?? 0}:'
          'pengguna-${Uri.encodeComponent(Sesi.instance.userId)}:'
          'toko-${Sesi.instance.idTokoTerpilih ?? 0}';
      await MasterOffline.daftarCacheDulu(
        'apotik_cara_bayar_list',
        const {},
        cacheKey,
        responsLengkap: true,
        kolomKunci: 'id',
        onData: (hasil) {
          final data =
              ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
          final idLama = _caraBayarId;
          final idTersedia =
              data.map((e) => (e['id'] as num?)?.toInt()).toSet();
          setStateIfMounted(() {
            _caraBayar = data;
            _caraBayarId = idLama != null && idTersedia.contains(idLama)
                ? idLama
                : data.isEmpty
                    ? null
                    : (data.first['id'] as num).toInt();
          });
        },
      );
    } catch (e) {
      if (mounted) {
        snackbarGalat(context, e, aktivitas: 'memuat metode pembayaran apotek');
      }
    }
  }

  void _cariBerubah(String v) {
    final generasi = ++_generasiCari;
    _debounce?.cancel();
    _debounce = Timer(
        const Duration(milliseconds: 350), () => _jalankanCari(v, generasi));
  }

  Future<void> _jalankanCari(String v, int generasi) async {
    setStateIfMounted(() => _mencari = true);
    try {
      final action = _mode == _ModeKasir.racikan
          ? 'apotik_racikan_list'
          : _mode == _ModeKasir.produksi
              ? 'apotik_produksi_katalog'
              : 'apotik_item_cari';
      await MasterOffline.daftarCacheDulu(
        action,
        {'keyword': v.trim(), 'page_size': 40},
        _kunciCache(action, Uri.encodeComponent(v.trim().toLowerCase())),
        kolomKunci: 'id',
        onData: (hasil) {
          if (generasi == _generasiCari && _cari.text.trim() == v.trim()) {
            setStateIfMounted(() => _hasilCari =
                ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
          }
        },
      );
    } catch (e) {
      if (mounted && generasi == _generasiCari) {
        snackbarGalat(context, e, aktivitas: 'mencari obat');
      }
    } finally {
      if (generasi == _generasiCari) {
        setStateIfMounted(() => _mencari = false);
      }
    }
  }

  void _ubahMode(_ModeKasir mode) {
    setStateIfMounted(() {
      _mode = mode;
      _hasilCari = [];
    });
    _jalankanCari(_cari.text, ++_generasiCari);
  }

  /// Tambah item; item ber-batch membuka sheet pilih batch (FEFO prefill).
  Future<void> _tambahItem(Map<String, dynamic> item, {double qty = 1}) async {
    List<Map<String, dynamic>> batchTerpilih = [];
    if (item['racikan'] == true) {
      setStateIfMounted(() => _keranjang.add(_BarisKeranjang(
          item, qty, ((item['hargaJual'] as num?) ?? 0).toDouble(), const [])));
      return;
    }
    try {
      var batches = <Map<String, dynamic>>[];
      await MasterOffline.daftarCacheDulu(
        'apotik_item_batch',
        {'item_id': item['id']},
        _kunciCache('apotik_item_batch', '${item['id']}'),
        kolomKunci: 'kadaluarsa_id',
        onData: (hasil) => batches =
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>(),
      );
      if (batches.isNotEmpty) {
        if (!mounted) return;
        final pilihan = await showModalBottomSheet<List<Map<String, dynamic>>>(
          context: context,
          isScrollControlled: true,
          builder: (_) => _SheetPilihBatch(
              namaItem: '${item['nama']}', batches: batches, qtyDiminta: qty),
        );
        if (pilihan == null) return; // batal
        batchTerpilih = pilihan;
        qty = pilihan.fold<double>(0, (a, b) => a + (b['qty'] as double));
      }
    } catch (e) {
      if (mounted) {
        await tampilkanKesalahan(context, e,
            aktivitas: 'memuat batch dan kedaluwarsa obat');
      }
      return;
    }
    setStateIfMounted(() {
      _keranjang.add(_BarisKeranjang(item, qty,
          ((item['hargaJual'] as num?) ?? 0).toDouble(), batchTerpilih));
    });
  }

  Future<void> _bukaTebusResep() async {
    final resep = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SheetPilihResep(),
    );
    if (resep == null || !mounted) return;
    try {
      final detail = await ApiClient.instance
          .aksi('apotik_resep_detail', {'resep_id': resep['id']});
      final rows =
          ((detail['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      setStateIfMounted(() {
        _resepId = (resep['id'] as num).toInt();
        _resepKode = '${resep['kode']}';
      });
      for (final r in rows) {
        await _tambahItem({
          'id': r['racikan'] == true ? r['racikanId'] : r['itemId'],
          'racikanId': r['racikanId'],
          'racikan': r['racikan'] == true,
          'kode': r['kode'],
          'nama': r['nama'],
          'satuan': r['satuan'],
          'hargaJual': r['hargaJual'],
          'stok': r['stok'],
          'golonganObat': r['golonganObat'],
          'terkendali': r['terkendali'],
          'lasa': r['lasa'],
        }, qty: ((r['jumlah'] as num?) ?? 1).toDouble());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal muat resep: $e')));
      }
    }
  }

  Future<void> _bayar() async {
    if (_keranjang.isEmpty) return;
    if (_adaTerkendali) {
      if (_namaPembeli.text.trim().isEmpty ||
          (_resepId == null && _namaDokter.text.trim().isEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Obat terkendali: nama pembeli WAJIB, plus resep atau nama dokter. Transaksi ditahan.')));
        return;
      }
    }
    if (_caraBayarId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pilih metode pembayaran yang aktif.')));
      return;
    }
    setStateIfMounted(() => _memproses = true);
    // Kode idempoten dibuat SEKALI sebelum kirim -- retry memakai kode sama.
    final kode = 'APT${DateTime.now().millisecondsSinceEpoch}';
    try {
      final totalKeranjang =
          _keranjang.fold<double>(0, (a, b) => a + b.subtotal);
      final diterima = double.tryParse(_uangDiterima.text.trim());
      final adaKembalian = _caraBayarAktif?['adaKembalian'] == true;
      if (adaKembalian && diterima != null && diterima < totalKeranjang) {
        throw Exception('Uang diterima kurang dari total transaksi.');
      }
      final hasil = await ApiClient.instance
          .aksi(_adaRacikan ? 'apotik_bayar_racikan' : 'apotik_bayar', {
        'kode': kode,
        if (_resepId != null) 'resep_id': _resepId,
        if (_namaPembeli.text.trim().isNotEmpty ||
            _alamatPembeli.text.trim().isNotEmpty)
          'pembeli': {
            'nama': _namaPembeli.text.trim(),
            'alamat': _alamatPembeli.text.trim(),
          },
        if (_namaDokter.text.trim().isNotEmpty)
          'nama_dokter': _namaDokter.text.trim(),
        'cara_bayar_id': _caraBayarId,
        'pembayaran': [
          {
            'cara_bayar_id': _caraBayarId,
            'nominal': totalKeranjang,
            if (adaKembalian && diterima != null) 'tunai': diterima,
            if (adaKembalian && diterima != null)
              'kembalian': diterima - totalKeranjang,
          }
        ],
        'items': _keranjang
            .map((b) => {
                  if (b.racikan) 'racikan_id': b.item['id'],
                  if (!b.racikan) 'item_id': b.item['id'],
                  'qty': b.qty,
                  'harga_satuan': b.harga,
                  if (b.batch.isNotEmpty)
                    'batch': b.batch
                        .map((x) => {
                              'kadaluarsa_id': x['kadaluarsa_id'],
                              'qty': x['qty'],
                            })
                        .toList(),
                })
            .toList(),
      });
      if (!mounted) return;
      final total = ((hasil['total'] as num?) ?? 0).toDouble();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Transaksi Berhasil'),
          content: Text(
              'Kode: ${hasil['kode']}\nTotal: ${_rp.format(total)}\n\nStruk/cetak menyusul pada iterasi FASE A berikutnya.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Tutup')),
          ],
        ),
      );
      setStateIfMounted(() {
        _keranjang.clear();
        _resepId = null;
        _resepKode = '';
        _namaPembeli.clear();
        _alamatPembeli.clear();
        _namaDokter.clear();
        _uangDiterima.clear();
      });
    } catch (e) {
      if (mounted) {
        // Keranjang sengaja tidak dibersihkan. Pesan dua lapis menjelaskan
        // tindakan kepada kasir dan menyimpan endpoint/kode HTTP di Detail.
        await tampilkanKesalahan(context, e is ApiException ? e.info : e,
            aktivitas: 'pembayaran apotek');
      }
    } finally {
      setStateIfMounted(() => _memproses = false);
    }
  }

  Future<void> _prosesProduksi(Map<String, dynamic> item) async {
    final hasil = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _DialogProduksi(item: item),
    );
    if (hasil == null || !mounted) return;
    setStateIfMounted(() => _memproses = true);
    try {
      final kode = 'APT-PROD-${DateTime.now().millisecondsSinceEpoch}';
      final response = await ApiClient.instance.aksi('apotik_produksi_proses', {
        'kode': kode,
        'nomor_batch': hasil['nomor_batch'],
        'tanggal_kadaluarsa': hasil['tanggal_kadaluarsa'],
        'items': [
          {'item_id': item['id'], 'qty': hasil['qty']}
        ],
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Produksi ${response['kode'] ?? kode} berhasil.')));
      _jalankanCari(_cari.text, ++_generasiCari);
    } catch (e) {
      if (mounted) {
        await tampilkanKesalahan(context, e is ApiException ? e.info : e,
            aktivitas: 'produksi farmasi');
      }
    } finally {
      setStateIfMounted(() => _memproses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (AppProductProfile.aktif.kode == 'mabda') {
      return const _PelayananResepPoskestrenView();
    }
    final lebar = MediaQuery.sizeOf(context).width;
    final desktop = lebar >= 900;
    final panelCari = _panelCari(context);
    final panelKeranjang = _panelKeranjang(context);
    return AppShell(
      menuAktif: MenuEBisnis.kasirApotik,
      judul: 'Kasir Apotik',
      subjudul: 'Penjualan obat, tebus resep, FEFO, LASA, dan obat terkendali',
      scrollable: false,
      actionsAppBar: [PosHelp.button(context, 'apotik_kasir', compact: true)],
      aksiHeader: PosHelp.button(context, 'apotik_kasir'),
      body: desktop
          ? Row(children: [
              Expanded(flex: 3, child: panelCari),
              const VerticalDivider(width: 1),
              Expanded(flex: 2, child: panelKeranjang),
            ])
          : Column(children: [
              Expanded(child: panelCari),
              const Divider(height: 1),
              SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.45,
                  child: panelKeranjang),
            ]),
    );
  }

  Widget _panelCari(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                  label: const Text('OTC / Obat Bebas'),
                  selected: _mode == _ModeKasir.obatBebas,
                  onSelected: (_) => _ubahMode(_ModeKasir.obatBebas)),
              ChoiceChip(
                  label: const Text('Resep Dokter'),
                  selected: _mode == _ModeKasir.resepDokter,
                  onSelected: (_) => _ubahMode(_ModeKasir.resepDokter)),
              ChoiceChip(
                  label: const Text('Racikan'),
                  selected: _mode == _ModeKasir.racikan,
                  onSelected: (_) => _ubahMode(_ModeKasir.racikan)),
              ChoiceChip(
                  label: const Text('Produksi Farmasi'),
                  selected: _mode == _ModeKasir.produksi,
                  onSelected: (_) => _ubahMode(_ModeKasir.produksi)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: AppSearchField(
              controller: _cari,
              scanProduk: true,
              hintText: _mode == _ModeKasir.racikan
                  ? 'Cari formula racikan...'
                  : _mode == _ModeKasir.produksi
                      ? 'Cari formula produksi...'
                      : 'Cari obat: kode / barcode / nama...',
              debounce: Duration.zero,
              onChanged: _cariBerubah,
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _bukaTebusResep,
            icon: const Icon(Icons.description_outlined, size: 18),
            label: const Text('Tebus Resep'),
          ),
        ]),
        if (_resepId != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AppInfoBanner(
                icon: Icons.description_outlined,
                color: AppColors.info,
                text:
                    'Menebus resep $_resepKode -- baris resep sudah dimuat ke keranjang.'),
          ),
        const SizedBox(height: 8),
        Expanded(
          child: _mencari
              ? const Center(child: CircularProgressIndicator())
              : ListView.separated(
                  itemCount: _hasilCari.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final it = _hasilCari[i];
                    final lasa = it['lasa'] == true;
                    final terkendali = it['terkendali'] == true;
                    final stok = ((it['stok'] as num?) ?? 0).toDouble();
                    return ListTile(
                      dense: true,
                      // LASA tampil BERBEDA: badge + nama dgn penekanan huruf besar
                      // (tall-man lettering sederhana) supaya obat mirip tak tertukar.
                      title: Row(children: [
                        Expanded(
                          child: Text('${it['nama']}',
                              style: TextStyle(
                                  fontWeight:
                                      lasa ? FontWeight.w900 : FontWeight.w600,
                                  letterSpacing: lasa ? 1.2 : null,
                                  fontSize: 13.5)),
                        ),
                        if (lasa)
                          const StatusPill(
                              label: 'LASA', warna: Color(0xFFB8860B)),
                        if (terkendali) ...[
                          const SizedBox(width: 4),
                          StatusPill(
                              label: '${it['golonganObat']}',
                              warna: AppColors.danger),
                        ],
                      ]),
                      subtitle: Text(
                          '${it['kode']} • stok $stok ${it['satuan'] ?? ''} • ${_rp.format((it['hargaJual'] as num?) ?? 0)}',
                          style: const TextStyle(fontSize: 11.5)),
                      trailing: IconButton(
                          icon: Icon(
                              _mode == _ModeKasir.produksi
                                  ? Icons.science_outlined
                                  : Icons.add_shopping_cart,
                              size: 20),
                          onPressed: stok <= 0
                              ? null
                              : () => _mode == _ModeKasir.produksi
                                  ? _prosesProduksi(it)
                                  : _tambahItem(it)),
                    );
                  },
                ),
        ),
      ]),
    );
  }

  Widget _panelKeranjang(BuildContext context) {
    final total = _keranjang.fold<double>(0, (a, b) => a + b.subtotal);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Keranjang (${_keranjang.length})',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.separated(
            itemCount: _keranjang.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final b = _keranjang[i];
              return ListTile(
                dense: true,
                title: Text('${b.item['nama']}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13)),
                subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          AppVariant.isMabda
                              ? 'Jumlah: ${b.qty}'
                              : '${b.qty} x ${_rp.format(b.harga)} = ${_rp.format(b.subtotal)}',
                          style: const TextStyle(fontSize: 11.5)),
                      if (b.batch.isNotEmpty)
                        Wrap(
                            spacing: 4,
                            children: b.batch
                                .map((x) => Chip(
                                    visualDensity: VisualDensity.compact,
                                    labelStyle: const TextStyle(fontSize: 10),
                                    label: Text(
                                        'ED ${x['tanggal']} × ${x['qty']}')))
                                .toList()),
                      if (b.terkendali)
                        const Text('OBAT TERKENDALI -- register wajib',
                            style: TextStyle(
                                fontSize: 10.5,
                                color: Colors.red,
                                fontWeight: FontWeight.w700)),
                    ]),
                trailing: IconButton(
                    icon: const Icon(Icons.delete_outline,
                        size: 18, color: Colors.red),
                    onPressed: () =>
                        setStateIfMounted(() => _keranjang.removeAt(i))),
              );
            },
          ),
        ),
        if (_adaTerkendali ||
            _mode == _ModeKasir.resepDokter ||
            _resepId != null) ...[
          const Divider(),
          Text(
              _adaTerkendali
                  ? 'Register Obat Terkendali (WAJIB)'
                  : 'Identitas Resep Dokter',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
          const SizedBox(height: 6),
          TextField(
              controller: _namaPembeli,
              decoration: const InputDecoration(
                  labelText: 'Nama pembeli/pasien *',
                  border: OutlineInputBorder(),
                  isDense: true)),
          const SizedBox(height: 6),
          TextField(
              controller: _alamatPembeli,
              decoration: const InputDecoration(
                  labelText: 'Alamat pembeli',
                  border: OutlineInputBorder(),
                  isDense: true)),
          const SizedBox(height: 6),
          TextField(
              controller: _namaDokter,
              decoration: InputDecoration(
                  labelText: _resepId != null
                      ? 'Nama dokter (opsional, resep sudah dipilih)'
                      : 'Nama dokter penulis resep *',
                  border: const OutlineInputBorder(),
                  isDense: true)),
        ],
        const Divider(),
        if (!AppVariant.isMabda) ...[
          DropdownButtonFormField<int>(
            value: _caraBayarId,
            decoration: const InputDecoration(
                labelText: 'Metode pembayaran',
                border: OutlineInputBorder(),
                isDense: true),
            items: _caraBayar
                .map((c) => DropdownMenuItem<int>(
                      value: (c['id'] as num).toInt(),
                      child: Text('${c['nama']}'),
                    ))
                .toList(),
            onChanged: _memproses
                ? null
                : (v) => setStateIfMounted(() {
                      _caraBayarId = v;
                      _uangDiterima.clear();
                    }),
          ),
          if (_caraBayarAktif?['adaKembalian'] == true) ...[
            const SizedBox(height: 6),
            TextField(
              controller: _uangDiterima,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Uang diterima (opsional)',
                  border: OutlineInputBorder(),
                  isDense: true),
            ),
          ],
          const SizedBox(height: 8),
          Row(children: [
            const Expanded(
                child: Text('Total',
                    style: TextStyle(fontWeight: FontWeight.w700))),
            Text(_rp.format(total),
                style:
                    const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
          ]),
          const SizedBox(height: 8),
        ],
        AppInfoBanner(
          icon: Icons.cloud_done_outlined,
          color: AppColors.info,
          text: AppVariant.isMabda
              ? 'Penyerahan obat Poskestren langsung memotong stok batch obat '
                  '(FEFO) tanpa tagihan pembayaran kepada santri/pasien.'
              : 'Pencarian, metode pembayaran, dan batch yang pernah dimuat '
                  'tetap dapat dibaca saat offline. Pembayaran apotek baru final '
                  'setelah server memvalidasi stok, kedaluwarsa, resep, dan obat '
                  'terkendali. Jika koneksi terputus, keranjang tetap tersimpan di '
                  'layar dan dapat dilanjutkan setelah tersambung.',
        ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: _keranjang.isEmpty || _memproses ? null : _bayar,
          icon: _memproses
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(AppVariant.isMabda
                  ? Icons.medication_liquid_outlined
                  : Icons.payments_outlined),
          label: Text(AppVariant.isMabda
              ? 'Serahkan Obat & Potong Stok'
              : (_caraBayarAktif == null
                  ? 'Metode pembayaran belum tersedia'
                  : 'Bayar (${_caraBayarAktif!['nama']})')),
          style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14)),
        ),
      ]),
    );
  }
}

class _DialogProduksi extends StatefulWidget {
  final Map<String, dynamic> item;
  const _DialogProduksi({required this.item});

  @override
  State<_DialogProduksi> createState() => _DialogProduksiState();
}

class _DialogProduksiState extends State<_DialogProduksi> {
  final _qty = TextEditingController(text: '1');
  late final TextEditingController _batch;
  late final TextEditingController _kedaluwarsa;

  @override
  void initState() {
    super.initState();
    final sekarang = DateTime.now();
    _batch =
        TextEditingController(text: 'BATCH-${sekarang.millisecondsSinceEpoch}');
    _kedaluwarsa = TextEditingController(
        text: DateFormat('yyyy-MM-dd')
            .format(DateTime(sekarang.year + 1, sekarang.month, sekarang.day)));
  }

  @override
  void dispose() {
    _qty.dispose();
    _batch.dispose();
    _kedaluwarsa.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Produksi Farmasi'),
      content: SizedBox(
        width: 430,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(
              alignment: Alignment.centerLeft,
              child: Text('${widget.item['nama']}',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          const SizedBox(height: 12),
          TextField(
              controller: _qty,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Jumlah batch hasil',
                  border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(
              controller: _batch,
              decoration: const InputDecoration(
                  labelText: 'Nomor batch', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(
            controller: _kedaluwarsa,
            readOnly: true,
            decoration: const InputDecoration(
                labelText: 'Tanggal kedaluwarsa',
                border: OutlineInputBorder(),
                suffixIcon: Icon(Icons.calendar_month_outlined)),
            onTap: () async {
              final awal = DateTime.tryParse(_kedaluwarsa.text) ??
                  DateTime.now().add(const Duration(days: 365));
              final pilih = await showDatePicker(
                  context: context,
                  initialDate: awal,
                  firstDate: DateTime.now().add(const Duration(days: 1)),
                  lastDate: DateTime.now().add(const Duration(days: 3650)));
              if (pilih != null) {
                _kedaluwarsa.text = DateFormat('yyyy-MM-dd').format(pilih);
              }
            },
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal')),
        ElevatedButton(
          onPressed: () {
            final qty = double.tryParse(_qty.text.trim()) ?? 0;
            if (qty <= 0 || _batch.text.trim().isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Jumlah dan nomor batch wajib valid.')));
              return;
            }
            Navigator.pop(context, {
              'qty': qty,
              'nomor_batch': _batch.text.trim(),
              'tanggal_kadaluarsa': _kedaluwarsa.text,
            });
          },
          child: const Text('Proses Produksi'),
        ),
      ],
    );
  }
}

/// Sheet pilih batch -- FEFO: urutan dari server sudah terdekat-kedaluwarsa
/// dulu dan prefill otomatis mengikutinya; batch kedaluwarsa DINONAKTIFKAN
/// total (bukan sekadar diperingatkan) -- server tetap lapis penahan akhir.
class _SheetPilihBatch extends StatefulWidget {
  final String namaItem;
  final List<Map<String, dynamic>> batches;
  final double qtyDiminta;
  const _SheetPilihBatch(
      {required this.namaItem,
      required this.batches,
      required this.qtyDiminta});

  @override
  State<_SheetPilihBatch> createState() => _SheetPilihBatchState();
}

class _SheetPilihBatchState extends State<_SheetPilihBatch> {
  late final Map<int, TextEditingController> _qty;

  @override
  void initState() {
    super.initState();
    _qty = {};
    // Prefill FEFO: penuhi qty diminta dari batch paling dekat kedaluwarsa dulu.
    var sisaMinta = widget.qtyDiminta;
    for (var i = 0; i < widget.batches.length; i++) {
      final b = widget.batches[i];
      final sisa = ((b['sisa'] as num?) ?? 0).toDouble();
      final expired = b['kedaluwarsa'] == true;
      double ambil = 0;
      if (!expired && sisaMinta > 0 && sisa > 0) {
        ambil = sisaMinta < sisa ? sisaMinta : sisa;
        sisaMinta -= ambil;
      }
      _qty[i] = TextEditingController(
          text: ambil <= 0 ? '' : ambil.toStringAsFixed(0));
    }
  }

  @override
  void dispose() {
    for (final c in _qty.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      expand: false,
      builder: (context, sc) => ListView(
        controller: sc,
        padding: const EdgeInsets.all(16),
        children: [
          Text('Pilih Batch — ${widget.namaItem}',
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 4),
          Text(
              'Urutan FEFO (terdekat kedaluwarsa didahulukan). Batch kedaluwarsa terkunci.',
              style: TextStyle(
                  fontSize: 11.5, color: AppColors.textSecondaryOf(context))),
          const SizedBox(height: 10),
          ...List.generate(widget.batches.length, (i) {
            final b = widget.batches[i];
            final expired = b['kedaluwarsa'] == true;
            final sisa = ((b['sisa'] as num?) ?? 0).toDouble();
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: expired
                    ? AppColors.latarLembut(AppColors.danger)
                    : AppColors.cardBgOf(context),
                border: Border.all(
                    color: expired
                        ? AppColors.danger
                        : AppColors.borderOf(context)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ED: ${b['tanggalKadaluarsa']}',
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: expired ? AppColors.danger : null)),
                        Text('Sisa: $sisa',
                            style: const TextStyle(fontSize: 11.5)),
                        if (expired)
                          const Text('KEDALUWARSA — TIDAK BOLEH DIJUAL',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.red,
                                  fontWeight: FontWeight.w800)),
                      ]),
                ),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _qty[i],
                    enabled: !expired && sisa > 0,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Qty',
                        border: OutlineInputBorder(),
                        isDense: true),
                  ),
                ),
              ]),
            );
          }),
          const SizedBox(height: 10),
          ElevatedButton(
            onPressed: () {
              final pilihan = <Map<String, dynamic>>[];
              for (var i = 0; i < widget.batches.length; i++) {
                final b = widget.batches[i];
                if (b['kedaluwarsa'] == true) continue;
                final q = double.tryParse(_qty[i]!.text.trim()) ?? 0;
                if (q <= 0) continue;
                final sisa = ((b['sisa'] as num?) ?? 0).toDouble();
                if (q > sisa) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          'Qty batch ED ${b['tanggalKadaluarsa']} melebihi sisa ($sisa).')));
                  return;
                }
                pilihan.add({
                  'kadaluarsa_id': b['kadaluarsaId'],
                  'qty': q,
                  'tanggal': b['tanggalKadaluarsa'],
                });
              }
              if (pilihan.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Pilih minimal satu batch (qty > 0).')));
                return;
              }
              Navigator.pop(context, pilihan);
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white),
            child: const Text('Pakai Batch Ini'),
          ),
        ],
      ),
    );
  }
}

/// Sheet daftar resep menunggu tebus (`apotik_resep_list`, hanya_menunggu).
class _SheetPilihResep extends StatefulWidget {
  const _SheetPilihResep();

  @override
  State<_SheetPilihResep> createState() => _SheetPilihResepState();
}

class _SheetPilihResepState extends State<_SheetPilihResep> {
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  final _cari = TextEditingController();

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

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      // ONLINE-ONLY: ini ANTREAN BERJALAN, bukan data master. Resep yang sudah
      // dilayani apoteker lain harus hilang dari layar saat itu juga; salinan
      // cache akan menampilkan antrean basi dan dua kasir dapat melayani resep
      // yang sama. Daftar kosong saat sinyal mati lebih jujur daripada antrean
      // yang tidak lagi benar.
      final hasil = await ApiClient.instance.aksi('apotik_resep_list', {
        if (_cari.text.trim().isNotEmpty) 'keyword': _cari.text.trim(),
        'hanya_menunggu': true,
        'page_size': 30,
      });
      setStateIfMounted(() {
        _data = ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        _memuat = false;
      });
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.8,
      expand: false,
      builder: (context, sc) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const Expanded(
                child: Text('Resep Menunggu Tebus',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            IconButton(icon: const Icon(Icons.refresh), onPressed: _muat),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppSearchField(
            controller: _cari,
            hintText: 'Cari kode resep...',
            onChanged: (_) => _muat(),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _memuat
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!))
                  : _data.isEmpty
                      ? const Center(
                          child: Text('Tidak ada resep menunggu tebus.'))
                      : ListView.separated(
                          controller: sc,
                          itemCount: _data.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final r = _data[i];
                            return ListTile(
                              dense: true,
                              leading: const Icon(Icons.description_outlined),
                              title: Text('${r['kode']}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                  '${r['jumlahBaris']} baris'
                                  '${'${r['keterangan']}'.isEmpty ? '' : ' • ${r['keterangan']}'}',
                                  style: const TextStyle(fontSize: 11.5)),
                              onTap: () => Navigator.pop(context, r),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}

/// Layar **Pelayanan Resep** khusus Poskestren Al-Bahjah Bogor (`mabda`):
/// menampilkan antrean resep dari pemeriksaan dokter (7 hari terakhir),
/// memisahkan secara jelas pasien yang **Belum Dapat Obat (`Antrean Menunggu`)**
/// vs **Sudah Dilayani**, lengkap dengan daftar obat, satuan, dosis/aturan pakai,
/// serta tombol **Proses Resep** sekali klik yang memotong stok apotik tanpa
/// langkah pembayaran kasir.
class _PelayananResepPoskestrenView extends StatefulWidget {
  const _PelayananResepPoskestrenView();

  @override
  State<_PelayananResepPoskestrenView> createState() =>
      _PelayananResepPoskestrenViewState();
}

class _PelayananResepPoskestrenViewState
    extends State<_PelayananResepPoskestrenView>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  final TextEditingController _cariCtrl = TextEditingController();
  bool _memuat = true;
  String? _error;
  int _hariTerakhir = 7;
  List<Map<String, dynamic>> _semuaAntrean = [];
  final Set<int> _sedangProsesIds = {};

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _muat();
  }

  @override
  void dispose() {
    _tab.dispose();
    _cariCtrl.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      final res = await ApiClient.instance.aksi('apotik_antrean_farmasi_list', {
        'hari_terakhir': _hariTerakhir,
      });
      final raw = res['data'];
      final list = <Map<String, dynamic>>[];
      if (raw is List) {
        for (final e in raw) {
          if (e is Map) list.add(Map<String, dynamic>.from(e));
        }
      }
      setStateIfMounted(() {
        _semuaAntrean = list;
        _memuat = false;
      });
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        _error = '$e';
      });
    }
  }

  bool _apakahSelesai(Map<String, dynamic> a) =>
      '${a['status'] ?? ''}'.trim().toUpperCase() == 'SELESAI';

  Future<void> _prosesResep(Map<String, dynamic> a) async {
    final id = (a['id'] as num?)?.toInt();
    if (id == null || _sedangProsesIds.contains(id)) return;

    final obatList = ((a['obat'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final konfirmasi = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Serahkan Obat — ${a['namaPasien'] ?? '-'}'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'No. RM: ${a['nomorRekamMedis'] ?? '-'}  •  ${a['unitDivisi'] ?? a['loket'] ?? 'Poskestren'}',
                style:
                    const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 10),
              if (obatList.isEmpty)
                const Text('Tidak ada rincian item obat pada antrean ini.')
              else
                ...obatList.map((ob) {
                  final nm = '${ob['namaObat'] ?? ob['nama'] ?? '-'}';
                  final qRaw = ob['qty'] ?? 1;
                  final qTeks = (qRaw is num && qRaw == qRaw.roundToDouble())
                      ? '${qRaw.toInt()}'
                      : '$qRaw';
                  final sat = '${ob['satuan'] ?? 'TAB'}'.toUpperCase();
                  final aturan = '${ob['aturanPakai'] ?? ''}'.trim();
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.medication_outlined,
                            size: 18, color: Color(0xFF047857)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(nm,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              if (aturan.isNotEmpty)
                                Text('Aturan pakai: $aturan',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF0284C7))),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$qTeks $sat',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF166534),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 10),
              const Text(
                'Stok obat di Apotik Poskestren akan otomatis dikurangi dan status pasien ditandai Sudah Dapat Obat.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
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
              backgroundColor: const Color(0xFF059669),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Serahkan Obat & Selesaikan'),
          ),
        ],
      ),
    );
    if (konfirmasi != true || !mounted) return;

    // Optimistic UI: pindahkan kartu langsung ke "Sudah Dilayani" seketika (0 ms)
    final statusSebelumnya = '${a['status'] ?? 'MENUNGGU'}';
    setStateIfMounted(() {
      _sedangProsesIds.add(id);
      a['status'] = 'SELESAI';
    });

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_resep_serahkan_poskestren',
        kunci: 'apotik_resep_serahkan:$id',
        body: {
          'antrean_id': id,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF047857),
          content: Text(
              'Obat untuk ${a['namaPasien'] ?? 'pasien'} berhasil diserahkan.'),
        ),
      );
      unawaited(_muat());
    } catch (e) {
      // Rollback visual apabila ditolak server
      setStateIfMounted(() => a['status'] = statusSebelumnya);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memproses resep: $e')),
        );
      }
    } finally {
      setStateIfMounted(() => _sedangProsesIds.remove(id));
    }
  }

  Future<void> _hapusAtauBatalResep(
    Map<String, dynamic> a, {
    required bool sudahSelesai,
  }) async {
    final id = (a['id'] as num?)?.toInt();
    if (id == null || _sedangProsesIds.contains(id)) return;
    final namaPasien = '${a['namaPasien'] ?? 'pasien'}';

    final pilihan = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sudahSelesai
            ? 'Hapus / Batalkan Resep — $namaPasien'
            : 'Hapus Antrean Resep — $namaPasien?'),
        content: SizedBox(
          width: 460,
          child: Text(
            sudahSelesai
                ? 'Resep ini berstatus SUDAH DAPAT OBAT.\n\n'
                    '• Pilih "Kembalikan ke Antrean" bila ingin membatalkan penyerahan (stok obat dikembalikan & resep bisa diproses ulang).\n'
                    '• Pilih "Hapus Resep" bila ingin menghapus resep ini dari Pelayanan Resep (stok obat yang sempat terpotong otomatis dikembalikan, data rekam medis dokter tetap aman).'
                : 'Hapus antrean resep "$namaPasien" (${a['nomorRekamMedis'] ?? '-'}) dari daftar Pelayanan Resep?\n'
                    'Catatan pemeriksaan rekam medis dokter tetap aman.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          if (sudahSelesai)
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'BATAL_SERAHKAN'),
              icon: const Icon(Icons.undo, size: 17),
              label: const Text('Kembalikan ke Antrean'),
            ),
          FilledButton.icon(
            style:
                FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, 'HAPUS'),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Hapus Resep'),
          ),
        ],
      ),
    );
    if (pilihan == null || !mounted) return;

    final hanyaBatal = pilihan == 'BATAL_SERAHKAN';
    final snapshotLama = List<Map<String, dynamic>>.from(
        _semuaAntrean.map((e) => Map<String, dynamic>.from(e)));

    // Optimistic UI (0 ms)
    setStateIfMounted(() {
      _sedangProsesIds.add(id);
      if (hanyaBatal) {
        a['status'] = 'MENUNGGU';
      } else {
        _semuaAntrean.removeWhere((x) => (x['id'] as num?)?.toInt() == id);
      }
    });

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'apotik_resep_poskestren_hapus',
        kunci: 'apotik_resep_poskestren_hapus:$id:$pilihan',
        hapusLokal: !hanyaBatal,
        body: {
          'antrean_id': id,
          'mode': pilihan,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
              hanyaBatal ? const Color(0xFF0284C7) : const Color(0xFF047857),
          content: Text(hanyaBatal
              ? 'Penyerahan obat $namaPasien dibatalkan & stok dipulihkan.'
              : 'Resep $namaPasien berhasil dihapus${sudahSelesai ? ' & stok obat dikembalikan' : ''}.'),
        ),
      );
      unawaited(_muat());
    } catch (e) {
      setStateIfMounted(() => _semuaAntrean = snapshotLama);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menghapus/membatalkan resep: $e')),
        );
      }
    } finally {
      setStateIfMounted(() => _sedangProsesIds.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _cariCtrl.text.trim().toLowerCase();
    final tersaring = _semuaAntrean.where((a) {
      if (q.isEmpty) return true;
      return '${a['namaPasien'] ?? ''} ${a['nomorRekamMedis'] ?? ''} '
              '${a['unitDivisi'] ?? ''} ${a['dokterNama'] ?? ''} '
              '${a['diagnosa'] ?? ''} ${a['catatanPublik'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }).toList();

    final menunggu = tersaring.where((a) => !_apakahSelesai(a)).toList();
    final selesai = tersaring.where(_apakahSelesai).toList();

    return AppShell(
      menuAktif: MenuEBisnis.kasirApotik,
      judul: 'Pelayanan Resep',
      subjudul: 'Antrean resep pasien ($_hariTerakhir hari terakhir)',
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
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const IndikatorSinkronMaster(),
          DropdownButton<int>(
            value: _hariTerakhir,
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: 1, child: Text('Hari ini')),
              DropdownMenuItem(value: 7, child: Text('7 hari terakhir')),
              DropdownMenuItem(value: 30, child: Text('30 hari terakhir')),
            ],
            onChanged: (v) {
              if (v == null) return;
              setStateIfMounted(() => _hariTerakhir = v);
              _muat();
            },
          ),
          OutlinedButton.icon(
            onPressed: _muat,
            icon: const Icon(Icons.refresh, size: 17),
            label: const Text('Segarkan'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSearchField(
              controller: _cariCtrl,
              hintText:
                  'Cari nama pasien, No. RM, unit/ghurfah, dokter, atau diagnosa...',
              onChanged: (_) => setStateIfMounted(() {}),
            ),
            const SizedBox(height: 10),
            Material(
              color: AppColors.cardBgOf(context),
              borderRadius: BorderRadius.circular(10),
              child: Builder(
                builder: (ctx) {
                  final sempit = MediaQuery.sizeOf(ctx).width < 460;
                  return TabBar(
                    controller: _tab,
                    isScrollable: sempit,
                    tabAlignment: sempit ? TabAlignment.start : null,
                    labelColor: const Color(0xFF047857),
                    indicatorColor: const Color(0xFF047857),
                    tabs: [
                      Tab(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.schedule, size: 17),
                            const SizedBox(width: 6),
                            Text('Antrean Menunggu (${menunggu.length})'),
                          ],
                        ),
                      ),
                      Tab(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_circle_outline, size: 17),
                            const SizedBox(width: 6),
                            Text('Sudah Dilayani (${selesai.length})'),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 10),
                              FilledButton(
                                onPressed: _muat,
                                child: const Text('Coba Lagi'),
                              ),
                            ],
                          ),
                        )
                      : TabBarView(
                          controller: _tab,
                          children: [
                            _bangunDaftarKartuResep(menunggu, selesai: false),
                            _bangunDaftarKartuResep(selesai, selesai: true),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bangunDaftarKartuResep(
    List<Map<String, dynamic>> daftar, {
    required bool selesai,
  }) {
    if (daftar.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selesai
                  ? Icons.inventory_outlined
                  : Icons.medication_liquid_outlined,
              size: 48,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 10),
            Text(
              selesai
                  ? 'Belum ada resep yang selesai dilayani pada rentang ini.'
                  : 'Siap Melayani — tidak ada pasien yang menunggu obat saat ini.',
              style: const TextStyle(color: Colors.black54),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: daftar.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final a = daftar[i];
        final obatList = ((a['obat'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final unit = '${a['unitDivisi'] ?? ''}'.trim();
        final ghurfah = '${a['ghurfah'] ?? ''}'.trim();
        final dokter = '${a['dokterNama'] ?? ''}'.trim();
        final diagnosa = '${a['diagnosa'] ?? ''}'.trim();
        final catatanPublik = '${a['catatanPublik'] ?? ''}'.trim();
        final waktu = '${a['tanggalWaktuMasuk'] ?? a['waktuMasuk'] ?? ''}'.trim();
        final id = (a['id'] as num?)?.toInt();
        final sedang = id != null && _sedangProsesIds.contains(id);

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.cardBgOf(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selesai
                  ? Colors.grey.withValues(alpha: 0.25)
                  : const Color(0xFF10B981).withValues(alpha: 0.45),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${a['namaPasien'] ?? '-'}'.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            if ('${a['nomorRekamMedis'] ?? ''}'.trim().isNotEmpty)
                              Text(
                                'No. RM: ${a['nomorRekamMedis']}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF047857),
                                ),
                              ),
                            if (unit.isNotEmpty || ghurfah.isNotEmpty)
                              Text(
                                '🏢 ${[if (unit.isNotEmpty) unit, if (ghurfah.isNotEmpty) ghurfah].join(' • ')}',
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF475569)),
                              ),
                            if (dokter.isNotEmpty)
                              Text(
                                '👨‍⚕️ $dokter',
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF475569)),
                              )
                            else if (catatanPublik.isNotEmpty)
                              Text(
                                catatanPublik,
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF475569)),
                              ),
                          ],
                        ),
                        if (diagnosa.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Diagnosa: $diagnosa',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: selesai
                              ? const Color(0xFFDCFCE7)
                              : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          selesai ? 'SUDAH DAPAT OBAT' : 'BELUM DAPAT OBAT',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: selesai
                                ? const Color(0xFF166534)
                                : const Color(0xFFB45309),
                          ),
                        ),
                      ),
                      if (waktu.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          waktu,
                          style: const TextStyle(
                              fontSize: 11, color: Colors.black54),
                        ),
                      ],
                      const SizedBox(height: 4),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.red.shade700,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                        ),
                        onPressed: sedang
                            ? null
                            : () => _hapusAtauBatalResep(a,
                                sudahSelesai: selesai),
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: Text(
                          selesai ? 'Hapus / Batalkan' : 'Hapus',
                          style: const TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: obatList.isEmpty
                    ? const Text(
                        'Tidak ada daftar obat tercatat.',
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      )
                    : Column(
                        children: obatList.asMap().entries.map((entry) {
                          final ob = entry.value;
                          final nm = '${ob['namaObat'] ?? ob['nama'] ?? '-'}';
                          final qRaw = ob['qty'] ?? 1;
                          final qTeks =
                              (qRaw is num && qRaw == qRaw.roundToDouble())
                                  ? '${qRaw.toInt()}'
                                  : '$qRaw';
                          final sat =
                              '${ob['satuan'] ?? 'TAB'}'.trim().toUpperCase();
                          final aturan = '${ob['aturanPakai'] ?? ''}'.trim();
                          return Padding(
                            padding: EdgeInsets.only(
                                bottom:
                                    entry.key < obatList.length - 1 ? 8 : 0),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 5),
                                  child: Icon(Icons.circle,
                                      size: 7, color: Color(0xFF0284C7)),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        nm,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                      if (aturan.isNotEmpty)
                                        Text(
                                          'Aturan pakai: $aturan',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Color(0xFF2563EB),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFDCFCE7),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '$qTeks ${sat.isEmpty ? 'TAB' : sat}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF047857),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
              ),
              if (!selesai) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: sedang ? null : () => _prosesResep(a),
                  icon: sedang
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.medication_outlined, size: 18),
                  label: const Text(
                    'Proses Resep',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
