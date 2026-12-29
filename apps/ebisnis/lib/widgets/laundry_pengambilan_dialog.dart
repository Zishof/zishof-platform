import 'package:flutter/material.dart';

import '../api_client.dart';
import '../screens/struk_screen.dart';
import '../theme/app_colors.dart';

/// Dialog pencarian & proses **Pengambilan Laundry Santri** (cari berdasarkan
/// scan barcode struk, nomor nota, nama santri, nomor bordir/NIS, atau kamar/ghurfah).
///
/// Ketika petugas menekan **"Proses Sudah Diambil & Cetak Bukti"**, status nota
/// diubah menjadi `SUDAH_DIAMBIL` di server dan aplikasi langsung membuka
/// `StrukScreen` (mode Laundry tanpa harga) bertajuk **BUKTI PENGAMBILAN LAUNDRY**.
class LaundryPengambilanDialog extends StatefulWidget {
  const LaundryPengambilanDialog({super.key});

  static Future<void> tampilkan(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const LaundryPengambilanDialog(),
    );
  }

  @override
  State<LaundryPengambilanDialog> createState() =>
      _LaundryPengambilanDialogState();
}

class _LaundryPengambilanDialogState extends State<LaundryPengambilanDialog> {
  final _cariCtrl = TextEditingController();
  String _filterStatus = 'DITITIPKAN';
  String _filterGhurfah = '';
  bool _hanyaLewatSla = false;
  bool _modeScanLangsungAmbil = true;
  bool _memuat = true;
  int? _memprosesId;
  String? _galat;
  List<Map<String, dynamic>> _daftar = const [];
  Map<String, dynamic> _ringkasan = const {};

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _cariCtrl.dispose();
    super.dispose();
  }

  Future<void> _muat({bool dariSubmitScan = false}) async {
    setState(() {
      _memuat = true;
      _galat = null;
    });
    final kw = _cariCtrl.text.trim();
    try {
      final hasil = await Future.wait<Map<String, dynamic>>([
        ApiClient.instance.aksi('laundry_daftar_penitipan', {
          'keyword': kw.isNotEmpty ? kw : _filterGhurfah,
          'status': _filterStatus,
          'limit': 100,
        }),
        ApiClient.instance
            .aksi('laundry_ringkasan_operasional', const {})
            .catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      final res = hasil[0];
      final resRingkasan = hasil[1];
      var data = ((res['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (_filterGhurfah.isNotEmpty) {
        data = data
            .where((r) =>
                '${r['ghurfah'] ?? ''}'.trim().toLowerCase() ==
                _filterGhurfah.toLowerCase())
            .toList();
      }
      if (_hanyaLewatSla) {
        data = data.where((r) => r['terlambatSla'] == true).toList();
      }
      final ringkasanMap = resRingkasan['data'] is Map
          ? Map<String, dynamic>.from(resRingkasan['data'] as Map)
          : const <String, dynamic>{};
      setState(() {
        _daftar = data;
        if (ringkasanMap.isNotEmpty) {
          _ringkasan = ringkasanMap;
        }
        _memuat = false;
      });
      if (dariSubmitScan &&
          _modeScanLangsungAmbil &&
          kw.isNotEmpty &&
          data.length == 1) {
        final satu = data.first;
        final nomorNota = '${satu['nomorNota'] ?? ''}'.trim();
        final status = '${satu['status'] ?? 'DITITIPKAN'}'.toUpperCase();
        if (nomorNota.toLowerCase() == kw.toLowerCase() &&
            status != 'SUDAH_DIAMBIL' &&
            status != 'DIAMBIL') {
          _cariCtrl.clear();
          await _prosesAmbil(satu);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _galat = '$e';
        _memuat = false;
      });
    }
  }

  Future<void> _prosesAmbil(Map<String, dynamic> nota) async {
    final id = (nota['id'] as num?)?.toInt();
    if (id == null) return;
    setState(() => _memprosesId = id);
    try {
      final res = await ApiClient.instance.aksi('laundry_ambil_penitipan', {
        'id': id,
        'nomorNota': '${nota['nomorNota'] ?? ''}',
      });
      if (!mounted) return;
      final detail = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : nota;
      _bukaStrukLaundry(detail, buktiAmbil: true);
      await _muat();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memproses pengambilan: $e')),
      );
    } finally {
      if (mounted) setState(() => _memprosesId = null);
    }
  }

  void _bukaStrukLaundry(Map<String, dynamic> nota,
      {required bool buktiAmbil}) {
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
    final targetAmbil = '${nota['tanggalAmbilTarget'] ?? ''}'.trim();
    final ketAsli = '${nota['keterangan'] ?? ''}'.trim();
    final catatanGabung = [
      if (!buktiAmbil && targetAmbil.isNotEmpty) 'Est. Ambil: $targetAmbil',
      if (ketAsli.isNotEmpty) ketAsli,
    ].join(' | ');

    final rawPetugas = '${nota['petugas'] ?? ''}'.trim();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StrukScreen(
          kode: '${nota['nomorNota'] ?? ''}',
          waktu: waktu,
          item: items,
          total: 0,
          metode: 'LAUNDRY PONDOK',
          tersinkron: true,
          modeCetakUlang: true,
          bukaLaciSaatCetak: false,
          tanpaHarga: true,
          pelanggan: pelangganLabel,
          kodeBordir: kodeBordir,
          kasirTransaksi: rawPetugas.isEmpty ? null : rawPetugas,
          statusLabel: buktiAmbil ? 'SUDAH DIAMBIL' : 'DITITIPKAN',
          jenisDokumen: buktiAmbil
              ? 'BUKTI PENGAMBILAN LAUNDRY'
              : 'NOTA PENITIPAN LAUNDRY',
          catatanPesanan: catatanGabung.isEmpty ? null : catatanGabung,
        ),
      ),
    );
  }

  Widget _kpiChip({
    required IconData icon,
    required String label,
    required String nilai,
    required Color warna,
    bool aktif = false,
    VoidCallback? onTap,
  }) {
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: warna.withValues(alpha: aktif ? 0.2 : 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: warna.withValues(alpha: aktif ? 0.85 : 0.28),
          width: aktif ? 1.4 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: warna),
          const SizedBox(width: 6),
          Text(
            '$label: ',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          Text(
            nilai,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: warna,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return child;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final masukHariIni = (_ringkasan['notaMasukHariIni'] as num?)?.toInt() ?? 0;
    final potongHariIni =
        (_ringkasan['potongMasukHariIni'] as num?)?.toInt() ?? 0;
    final belumDiambil = (_ringkasan['notaBelumDiambil'] as num?)?.toInt() ?? 0;
    final lewatSla = (_ringkasan['notaTerlambatSla'] as num?)?.toInt() ?? 0;
    final diambilHariIni =
        (_ringkasan['notaDiambilHariIni'] as num?)?.toInt() ?? 0;
    final antreanGhurfah =
        ((_ringkasan['antreanPerGhurfah'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 700),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.local_laundry_service,
                      color: AppColors.primary, size: 24),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Pengambilan, Monitor SLA & Antrean Ghurfah Laundry',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Tooltip(
                    message:
                        'Bila aktif, scan barcode Nomor Nota yang tepat cocok akan langsung memproses pengambilan & cetak bukti.',
                    child: FilterChip(
                      selected: _modeScanLangsungAmbil,
                      onSelected: (v) =>
                          setState(() => _modeScanLangsungAmbil = v),
                      avatar: Icon(
                        Icons.bolt,
                        size: 16,
                        color: _modeScanLangsungAmbil
                            ? AppColors.success
                            : AppColors.textSecondaryOf(context),
                      ),
                      label: const Text(
                        '1-Scan Langsung Ambil',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (_ringkasan.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _kpiChip(
                      icon: Icons.today_outlined,
                      label: 'Masuk Hari Ini',
                      nilai: '$masukHariIni nota ($potongHariIni ptg)',
                      warna: AppColors.primary,
                    ),
                    _kpiChip(
                      icon: Icons.inventory_2_outlined,
                      label: 'Belum Diambil',
                      nilai: '$belumDiambil nota',
                      warna: AppColors.warning,
                      aktif: _filterStatus == 'DITITIPKAN' && !_hanyaLewatSla,
                      onTap: () {
                        setState(() {
                          _filterStatus = 'DITITIPKAN';
                          _hanyaLewatSla = false;
                        });
                        _muat();
                      },
                    ),
                    _kpiChip(
                      icon: Icons.warning_amber_rounded,
                      label: 'Lewat SLA',
                      nilai: '$lewatSla nota',
                      warna:
                          lewatSla > 0 ? AppColors.danger : AppColors.success,
                      aktif: _hanyaLewatSla,
                      onTap: () {
                        setState(() {
                          _hanyaLewatSla = !_hanyaLewatSla;
                          if (_hanyaLewatSla) _filterStatus = 'DITITIPKAN';
                        });
                        _muat();
                      },
                    ),
                    _kpiChip(
                      icon: Icons.task_alt,
                      label: 'Diambil Hari Ini',
                      nilai: '$diambilHariIni nota',
                      warna: AppColors.success,
                      aktif: _filterStatus == 'SUDAH_DIAMBIL',
                      onTap: () {
                        setState(() {
                          _filterStatus = 'SUDAH_DIAMBIL';
                          _hanyaLewatSla = false;
                        });
                        _muat();
                      },
                    ),
                  ],
                ),
              ],
              if (antreanGhurfah.isNotEmpty) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 32,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: const Text('Semua Ghurfah',
                              style: TextStyle(fontSize: 11.5)),
                          selected: _filterGhurfah.isEmpty,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) {
                            setState(() => _filterGhurfah = '');
                            _muat();
                          },
                        ),
                      ),
                      ...antreanGhurfah.map((g) {
                        final namaG = '${g['ghurfah'] ?? '-'}'.trim();
                        final jmlNota = (g['jumlahNota'] as num?)?.toInt() ?? 0;
                        final jmlSla =
                            (g['terlambatSla'] as num?)?.toInt() ?? 0;
                        final dipilih = _filterGhurfah.toLowerCase() ==
                            namaG.toLowerCase();
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(
                              '$namaG ($jmlNota${jmlSla > 0 ? ' · !$jmlSla' : ''})',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: jmlSla > 0
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            selected: dipilih,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              setState(() {
                                _filterGhurfah = dipilih ? '' : namaG;
                              });
                              _muat();
                            },
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cariCtrl,
                      autofocus: true,
                      onSubmitted: (_) => _muat(dariSubmitScan: true),
                      decoration: InputDecoration(
                        hintText:
                            'Scan barcode nota / ketik No. Nota, Kode Bordir, atau Nama Santri lalu Enter...',
                        prefixIcon: const Icon(Icons.qr_code_scanner, size: 20),
                        suffixIcon: _cariCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _cariCtrl.clear();
                                  _muat();
                                },
                              )
                            : null,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: _filterStatus,
                    items: const [
                      DropdownMenuItem(
                        value: 'DITITIPKAN',
                        child: Text('Belum Diambil (Semua Aktif)'),
                      ),
                      DropdownMenuItem(
                        value: 'ANTRIAN',
                        child: Text('1. Antrean'),
                      ),
                      DropdownMenuItem(
                        value: 'PROSES_CUCI',
                        child: Text('2. Proses Cuci'),
                      ),
                      DropdownMenuItem(
                        value: 'PROSES_SETRIKA',
                        child: Text('3. Proses Setrika'),
                      ),
                      DropdownMenuItem(
                        value: 'SIAP_DIAMBIL',
                        child: Text('4. Siap Diambil'),
                      ),
                      DropdownMenuItem(
                        value: 'SUDAH_DIAMBIL',
                        child: Text('5. Selesai (Sudah Diambil)'),
                      ),
                      DropdownMenuItem(
                        value: 'SEMUA',
                        child: Text('Semua Status'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _filterStatus = v);
                      _muat();
                    },
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _memuat ? null : _muat,
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Cari'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _memuat
                    ? const Center(child: CircularProgressIndicator())
                    : _galat != null
                        ? Center(
                            child: Text(_galat!,
                                style:
                                    const TextStyle(color: AppColors.danger)),
                          )
                        : _daftar.isEmpty
                            ? Center(
                                child: Text(
                                  'Tidak ada nota laundry ditemukan.',
                                  style: TextStyle(
                                      color:
                                          AppColors.textSecondaryOf(context)),
                                ),
                              )
                            : ListView.separated(
                                itemCount: _daftar.length,
                                separatorBuilder: (_, __) =>
                                    const Divider(height: 1),
                                itemBuilder: (context, idx) {
                                  final row = _daftar[idx];
                                  final id = (row['id'] as num?)?.toInt();
                                  final status =
                                      '${row['status'] ?? 'ANTRIAN'}'
                                          .toUpperCase();
                                  final sudahDiambil =
                                      status == 'SUDAH_DIAMBIL' ||
                                          status == 'DIAMBIL' ||
                                          status == 'SELESAI';
                                  final Color warnaBadge = sudahDiambil
                                      ? AppColors.success
                                      : status == 'SIAP_DIAMBIL' ||
                                              status == 'SIAP_AMBIL'
                                          ? const Color(0xFF10B981)
                                          : status == 'PROSES_SETRIKA'
                                              ? const Color(0xFF8B5CF6)
                                              : status == 'PROSES_CUCI'
                                                  ? const Color(0xFF0EA5E9)
                                                  : AppColors.warning;
                                  final String teksBadge = sudahDiambil
                                      ? 'SELESAI'
                                      : status == 'SIAP_DIAMBIL' ||
                                              status == 'SIAP_AMBIL'
                                          ? 'SIAP DIAMBIL'
                                          : status == 'PROSES_SETRIKA'
                                              ? 'PROSES SETRIKA'
                                              : status == 'PROSES_CUCI'
                                                  ? 'PROSES CUCI'
                                                  : 'ANTREAN';
                                  final terlambatSla =
                                      !sudahDiambil && row['terlambatSla'] == true;
                                  final hariTertahan =
                                      (row['hariTertahan'] as num?)?.toInt() ?? 0;
                                  final nomorBordir =
                                      '${row['nomorBordir'] ?? ''}'.trim();
                                  final items =
                                      ((row['items'] as List?) ?? const [])
                                          .whereType<Map>()
                                          .map((it) =>
                                              '${it['nama']} ${it['qty']}x')
                                          .join(', ');
                                  final ghurfah =
                                      '${row['ghurfah'] ?? ''}'.trim();
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10, horizontal: 6),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Wrap(
                                                spacing: 6,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    '${row['nomorNota'] ?? '-'}',
                                                    style: const TextStyle(
                                                      fontFamily: 'monospace',
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontSize: 13.5,
                                                    ),
                                                  ),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: warnaBadge
                                                          .withValues(
                                                              alpha: 0.14),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                    ),
                                                    child: Text(
                                                      teksBadge,
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: warnaBadge,
                                                      ),
                                                    ),
                                                  ),
                                                  if (terlambatSla)
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: AppColors.danger
                                                            .withValues(
                                                                alpha: 0.14),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(12),
                                                      ),
                                                      child: Text(
                                                        'LEWAT SLA (${hariTertahan}h)',
                                                        style: const TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color:
                                                              AppColors.danger,
                                                        ),
                                                      ),
                                                    ),
                                                  if (nomorBordir.isNotEmpty &&
                                                      nomorBordir != '-')
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 7,
                                                          vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: AppColors.primary
                                                            .withValues(
                                                                alpha: 0.1),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(8),
                                                      ),
                                                      child: Text(
                                                        'Bordir: $nomorBordir',
                                                        style: TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color:
                                                              AppColors.primary,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                '${row['namaPemilik'] ?? '-'}'
                                                '${ghurfah.isNotEmpty && ghurfah != '-' ? ' · Kamar: $ghurfah' : ''}'
                                                ' · Total: ${row['jumlahItem'] ?? 0} potong',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13,
                                                ),
                                              ),
                                              if (items.isNotEmpty)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          top: 2),
                                                  child: Text(
                                                    items,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: AppColors
                                                          .textSecondaryOf(
                                                              context),
                                                    ),
                                                  ),
                                                ),
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 2),
                                                child: Text(
                                                  'Masuk: ${row['waktuSimpan'] ?? row['tanggalSimpan'] ?? '-'}'
                                                  '${sudahDiambil && '${row['tanggalAmbilAktual'] ?? ''}'.isNotEmpty ? ' · Diambil: ${row['tanggalAmbilAktual']}' : ''}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: AppColors
                                                        .textSecondaryOf(
                                                            context),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Wrap(
                                          spacing: 6,
                                          children: [
                                            OutlinedButton.icon(
                                              onPressed: () =>
                                                  _bukaStrukLaundry(
                                                row,
                                                buktiAmbil: sudahDiambil,
                                              ),
                                              icon: const Icon(
                                                  Icons.print_outlined,
                                                  size: 16),
                                              label: const Text('Cetak Ulang'),
                                            ),
                                            if (!sudahDiambil)
                                              FilledButton.icon(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor:
                                                      AppColors.success,
                                                ),
                                                onPressed: _memprosesId == id
                                                    ? null
                                                    : () => _prosesAmbil(row),
                                                icon: _memprosesId == id
                                                    ? const SizedBox(
                                                        width: 15,
                                                        height: 15,
                                                        child:
                                                            CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color: Colors.white,
                                                        ),
                                                      )
                                                    : const Icon(
                                                        Icons
                                                            .check_circle_outline,
                                                        size: 16),
                                                label: const Text(
                                                    'Proses Diambil & Cetak'),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
