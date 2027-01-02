import 'dart:convert';

import 'package:core_hw/core_hw.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api_client.dart';
import '../services/bluetooth_printer_service.dart';
import '../services/laporan_tutup_kas_pdf.dart';
import '../services/pengaturan_laci.dart';
import '../services/pengaturan_struk.dart';
import '../services/print_util.dart';
import '../services/simpan_gambar_local_first.dart';
import '../theme/app_colors.dart';

final _rupiahLaporanKas =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

/// Dialog ringkasan laporan shift kasir, mendukung pratinjau dan cetak thermal
/// (58mm/80mm Bluetooth ESC/POS maupun PDF Spooler Windows/Android) baik untuk
/// **Laporan Shift Berjalan (X-Report)** maupun **Laporan Tutup Kas (Z-Report)**.
class LaporanTutupKasDialog extends StatelessWidget {
  const LaporanTutupKasDialog({
    super.key,
    required this.laporan,
    this.shiftBerjalan = false,
  });

  final Map<String, dynamic> laporan;
  final bool shiftBerjalan;

  num _angka(String kunci) => laporan[kunci] is num ? laporan[kunci] as num : 0;
  String _teks(String kunci) => laporan[kunci]?.toString() ?? '';
  List<Map<String, dynamic>> get _metode =>
      ((laporan['metodePembayaran'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
  List<Map<String, dynamic>> get _mutasiKas =>
      ((laporan['daftarMutasiKas'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

  Future<void> _lihatBukti(
      BuildContext context, Map<String, dynamic> mk) async {
    final ku = '${mk['kodeUnik'] ?? ''}'.trim();
    final idMutasi = (mk['id'] as num?)?.toInt() ?? 0;
    final lampId = (mk['buktiLampiranId'] as num?)?.toInt() ?? 0;
    Uint8List? bytes;
    if (ku.isNotEmpty) {
      try {
        final lokal = await muatGambarLokalTertunda(
          aksi: 'sesi_kas_mutasi_bukti_upload',
          awalanKunci: 'sesi_kas_bukti:$ku',
          termasukTersinkron: true,
        );
        if (lokal.isNotEmpty) bytes = lokal.last.bytes;
      } catch (_) {}
    }
    if (bytes == null) {
      try {
        final res = await ApiClient.instance.aksi(
          'sesi_kas_mutasi_bukti_unduh',
          <String, dynamic>{
            if (idMutasi > 0) 'id_mutasi': idMutasi,
            if (lampId > 0) 'lampiran_id': lampId,
            if (ku.isNotEmpty) 'kode_unik': ku,
          },
        );
        final b64 = '${res['fileBase64'] ?? ''}'.trim();
        if (b64.isNotEmpty) bytes = base64Decode(b64);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Gagal memuat foto bukti struk: $e')));
        }
        return;
      }
    }
    if (bytes == null || !context.mounted) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Foto bukti struk belum tersedia di server.')));
      }
      return;
    }
    final bTampil = bytes;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Bukti Struk: ${mk['kategori'] ?? '-'} (${_rupiahLaporanKas.format(mk['nominal'] ?? 0)})',
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
          child: InteractiveViewer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(bTampil, fit: BoxFit.contain),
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
  }

  Widget _baris(String nama, Object nilai, {bool tebal = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(
              child: Text(nama,
                  style:
                      TextStyle(fontWeight: tebal ? FontWeight.bold : null))),
          const SizedBox(width: 8),
          Flexible(
            child: Text(nilai.toString(),
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: tebal ? FontWeight.bold : null)),
          ),
        ]),
      );

  Future<void> _cetak(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await PengaturanStruk.instance.muat();
      await PengaturanLaci.instance.muat();
      final labelDokumen =
          shiftBerjalan ? 'Laporan shift berjalan' : 'Laporan tutup kas';
      final bytesEsc = BluetoothPrinterService.buatBytesLaporanTutupKas(
        laporan,
        lebarKertasMm: PengaturanStruk.instance.lebarKertasMm,
        shiftBerjalan: shiftBerjalan,
      );
      if (defaultTargetPlatform == TargetPlatform.windows) {
        // Paritas penuh TokoQu Windows Desktop <-> KantinQu Android Tablet:
        // kirim RAW ESC/POS ke printer kasir yang dipilih agar format struk
        // Tutup Kas & Shift ringkas 1:1 dan angka kanan tidak pernah terpotong
        // oleh margin PDF driver Windows pada roll thermal 58mm.
        try {
          final printerAktif = await printerKasirAktifTerdeteksi(
            namaPrinter: PengaturanLaci.instance.namaPrinter,
          );
          if (printerAktif) {
            await cetakRawKasir(
              bytesEsc,
              namaPrinter: PengaturanLaci.instance.namaPrinter,
              namaDokumen:
                  shiftBerjalan ? 'Laporan Shift' : 'Laporan Tutup Kas',
            );
            return;
          }
        } catch (_) {
          // Jatuh ke jalur PDF bila spooler RAW tidak tersedia (mis. Print to PDF).
        }
      } else {
        if (!context.mounted) return;
        final tercetak = await BluetoothPrinterService.cobaCetakThermalMobile(
          bytes: bytesEsc,
          konteks: context,
          labelDokumen: labelDokumen,
        );
        if (tercetak) return;
      }
      final (dokumen, format) = await buatPdfLaporanTutupKas(
        laporan,
        lebarMm: PengaturanStruk.instance.lebarKertasMm,
        shiftBerjalan: shiftBerjalan,
      );
      await cetakLangsungKePrinterDefault(
        dokumen: dokumen,
        nama: shiftBerjalan ? 'Laporan Shift' : 'Laporan Tutup Kas',
        format: format,
      );
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Laporan belum dapat dicetak: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final kasMasuk = _angka('kasMasuk');
    final kasKeluar =
        laporan.containsKey('kasKeluar') ? _angka('kasKeluar') : _angka('biaya');
    final judulStruk = shiftBerjalan ? 'LAPORAN SHIFT' : 'LAPORAN TUTUP KAS';
    return AlertDialog(
      title: Text(shiftBerjalan ? 'Laporan Shift Saat Ini' : 'Laporan Tutup Kas'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_teks('namaToko').trim().isNotEmpty)
                    Center(
                        child: Text(_teks('namaToko'),
                            style:
                                const TextStyle(fontWeight: FontWeight.bold))),
                  Center(
                      child: Text(judulStruk,
                          style:
                              const TextStyle(fontWeight: FontWeight.bold))),
                  const Divider(),
                  Text('Kasir : ${_teks('namaKasir')}'),
                  Text(
                      'Buka  : ${_teks('waktuBuka').replaceFirst('T', ' ')}'),
                  Text(
                      '${shiftBerjalan ? 'Cetak ' : 'Tutup '}: ${_teks('waktuTutup').replaceFirst('T', ' ')}'),
                  const Divider(),
                  _baris('Produk Terjual',
                      _angka('produkTerjualQty').round().toString()),
                  _baris('Produk Refund',
                      _angka('produkRefundQty').round().toString()),
                  const Divider(),
                  _baris('Modal Awal',
                      _rupiahLaporanKas.format(_angka('modalAwal'))),
                  _baris('Penjualan Tunai',
                      _rupiahLaporanKas.format(_angka('penjualanTunai'))),
                  if (((laporan['rincianPerTanggal'] as List?)?.length ?? 0) >
                      1)
                    for (final rt
                        in ((laporan['rincianPerTanggal'] as List?) ?? const [])
                            .whereType<Map>()
                            .map((e) => Map<String, dynamic>.from(e)))
                      _baris(
                        '  * Tunai ${rt['tanggal'] ?? '-'}',
                        _rupiahLaporanKas.format(rt['penjualanTunai'] ?? 0),
                      ),
                  if (_angka('returTunai') > 0)
                    _baris('Retur Tunai',
                        _rupiahLaporanKas.format(_angka('returTunai'))),
                  _baris('Kas Masuk', _rupiahLaporanKas.format(kasMasuk)),
                  _baris('Kas Keluar', _rupiahLaporanKas.format(kasKeluar)),
                  _baris('Kas Seharusnya',
                      _rupiahLaporanKas.format(_angka('kasSeharusnya')),
                      tebal: true),
                  if (!shiftBerjalan) ...[
                    _baris('Kas Fisik Tunai',
                        _rupiahLaporanKas.format(_angka('jumlahKasTunai'))),
                    _baris(
                        'Selisih', _rupiahLaporanKas.format(_angka('selisih')),
                        tebal: true),
                  ],
                  if (_mutasiKas.isNotEmpty) ...[
                    const Divider(),
                    const Text('KAS KELUAR / KAS MASUK',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    for (final mk in _mutasiKas)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${(mk['jenis']?.toString().toUpperCase() == 'MASUK') ? '+' : '-'} ${mk['kategori'] ?? '-'}${(mk['keterangan']?.toString().trim().isNotEmpty ?? false) ? ' (${mk['keterangan']})' : ''}',
                              ),
                            ),
                            if (mk['adaBukti'] == true ||
                                ((mk['buktiLampiranId'] as num?)?.toInt() ??
                                        0) >
                                    0)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: InkWell(
                                  onTap: () => _lihatBukti(context, mk),
                                  child: Text(
                                    '[Foto]',
                                    style: TextStyle(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.bold,
                                      decoration: TextDecoration.underline,
                                    ),
                                  ),
                                ),
                              ),
                            Text(_rupiahLaporanKas.format(mk['nominal'] ?? 0),
                                textAlign: TextAlign.right),
                          ],
                        ),
                      ),
                  ],
                  if (_angka('returPenjualan') > 0) ...[
                    const Divider(),
                    _baris('Retur Penjualan',
                        _rupiahLaporanKas.format(_angka('returPenjualan'))),
                  ],
                  const Divider(),
                  for (final m in _metode) ...[
                    _baris(
                      '${m['nama'] ?? '-'} (${m['jumlahTransaksi'] ?? 0}x)',
                      _rupiahLaporanKas.format(m['total'] ?? 0),
                    ),
                    for (final u
                        in ((m['rincianUnit'] as List?) ?? const [])
                            .whereType<Map>()
                            .map((e) => Map<String, dynamic>.from(e)))
                      _baris(
                        '  - ${u['nama'] ?? '-'} (${u['jumlahTransaksi'] ?? 0}x)',
                        _rupiahLaporanKas.format(u['total'] ?? 0),
                      ),
                  ],
                  if (_metode.isNotEmpty) const Divider(),
                  _baris('Jml Transaksi', _angka('jumlahTransaksi'),
                      tebal: true),
                  _baris('Total Penjualan',
                      _rupiahLaporanKas.format(_angka('totalTransaksi')),
                      tebal: true),
                  if (laporan['kontrolAyam'] is Map &&
                      (laporan['kontrolAyam'] as Map)['adaIsian'] == true) ...[
                    const Divider(),
                    const Text('GORENG AYAM & SISA WARMER',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Builder(builder: (context) {
                      final ka =
                          Map<String, dynamic>.from(laporan['kontrolAyam'] as Map);
                      final gBag =
                          (ka['totalGorengBag'] as num?)?.toDouble() ?? 0;
                      final gPcs =
                          (ka['totalGorengPcs'] as num?)?.toDouble() ?? 0;
                      final gPot =
                          ((ka['totalGorengPotong'] as num?)?.toDouble() ?? 0)
                              .round();
                      final sPot =
                          ((ka['totalSisaPotong'] as num?)?.toDouble() ?? 0)
                              .round();
                      final wKertas =
                          ((ka['terbuangKertasNasi'] as num?)?.toDouble() ?? 0)
                              .round();
                      final wNasi =
                          (ka['terbuangNasi'] as num?)?.toDouble() ?? 0;
                      final wLain = '${ka['terbuangLain'] ?? ''}'.trim();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _baris('Total Goreng',
                              '${gBag == gBag.roundToDouble() ? gBag.toInt() : gBag} Bag + ${gPcs.round()} Pcs ($gPot Pot)'),
                          _baris('Sisa Warmer',
                              '$sPot Pot (AB:${((ka['totalSisaPotongAb'] as num?)?.toDouble() ?? 0).round()} AK:${((ka['totalSisaPotongAk'] as num?)?.toDouble() ?? 0).round()})'),
                          if (wKertas > 0 || wNasi > 0 || wLain.isNotEmpty)
                            _baris('Barang Terbuang',
                                'Kertas:$wKertas, Nasi:$wNasi${wLain.isNotEmpty ? ' ($wLain)' : ''}'),
                        ],
                      );
                    }),
                  ],
                ]),
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
            onPressed: () => _cetak(context),
            icon: const Icon(Icons.print),
            label: const Text('Cetak Laporan')),
        FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Selesai')),
      ],
    );
  }
}
