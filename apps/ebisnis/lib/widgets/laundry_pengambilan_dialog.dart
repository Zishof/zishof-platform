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
  bool _memuat = true;
  int? _memprosesId;
  String? _galat;
  List<Map<String, dynamic>> _daftar = const [];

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

  Future<void> _muat() async {
    setState(() {
      _memuat = true;
      _galat = null;
    });
    try {
      final res = await ApiClient.instance.aksi('laundry_daftar_penitipan', {
        'keyword': _cariCtrl.text.trim(),
        'status': _filterStatus,
        'limit': 80,
      });
      if (!mounted) return;
      final data = ((res['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _daftar = data;
        _memuat = false;
      });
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
          statusLabel: buktiAmbil ? 'SUDAH DIAMBIL' : 'DITITIPKAN',
          jenisDokumen: buktiAmbil
              ? 'BUKTI PENGAMBILAN LAUNDRY'
              : 'NOTA PENITIPAN LAUNDRY',
          catatanPesanan: catatanGabung.isEmpty ? null : catatanGabung,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 640),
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
                      'Pengambilan & Riwayat Penitipan Laundry',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cariCtrl,
                      autofocus: true,
                      onSubmitted: (_) => _muat(),
                      decoration: InputDecoration(
                        hintText:
                            'Scan barcode nota / ketik No. Nota atau Nama Santri lalu Enter...',
                        prefixIcon: const Icon(Icons.qr_code_scanner, size: 20),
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
                        child: Text('Belum Diambil'),
                      ),
                      DropdownMenuItem(
                        value: 'SUDAH_DIAMBIL',
                        child: Text('Sudah Diambil'),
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
                                      '${row['status'] ?? 'DITITIPKAN'}'
                                          .toUpperCase();
                                  final sudahDiambil =
                                      status == 'SUDAH_DIAMBIL' ||
                                          status == 'DIAMBIL';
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
                                              Row(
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
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: (sudahDiambil
                                                              ? AppColors
                                                                  .success
                                                              : AppColors
                                                                  .warning)
                                                          .withValues(
                                                              alpha: 0.14),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                    ),
                                                    child: Text(
                                                      sudahDiambil
                                                          ? 'SUDAH DIAMBIL'
                                                          : 'BELUM DIAMBIL',
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: sudahDiambil
                                                            ? AppColors.success
                                                            : AppColors.warning,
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
