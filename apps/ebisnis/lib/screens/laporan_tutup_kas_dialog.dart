import 'package:core_hw/core_hw.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/bluetooth_printer_service.dart';
import '../services/laporan_tutup_kas_pdf.dart';
import '../services/pengaturan_laci.dart';
import '../services/pengaturan_struk.dart';
import '../services/print_util.dart';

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
                      _baris(
                        '${(mk['jenis']?.toString().toUpperCase() == 'MASUK') ? '+' : '-'} ${mk['kategori'] ?? '-'}${(mk['keterangan']?.toString().trim().isNotEmpty ?? false) ? ' (${mk['keterangan']})' : ''}',
                        _rupiahLaporanKas.format(mk['nominal'] ?? 0),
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
