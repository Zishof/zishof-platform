import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'pengaturan_laci.dart';

/// Representasi perangkat Bluetooth yang sudah di-pairing di Tablet/HP Android.
///
/// Seluruh tampilan daftar dan dialog pemilih di bawah mengikuti aturan
/// pembatasan lebar frame (Responsive Width Containment) menggunakan [Expanded]
/// dan [Wrap] agar aman di layar HP sempit maupun Tablet lanskap.
class PerangkatBluetoothPrinter {
  final String nama;
  final String alamat;
  final bool isImaging;

  const PerangkatBluetoothPrinter({
    required this.nama,
    required this.alamat,
    this.isImaging = false,
  });

  String get labelTampil => '$nama ($alamat)';

  factory PerangkatBluetoothPrinter.fromMap(Map<dynamic, dynamic> m) {
    return PerangkatBluetoothPrinter(
      nama: '${m['name'] ?? 'Bluetooth Printer'}'.trim(),
      alamat: '${m['address'] ?? ''}'.trim(),
      isImaging: m['isImaging'] == true,
    );
  }
}

/// Layanan cetak thermal ESC/POS langsung via Bluetooth Classic SPP (RFCOMM)
/// pada perangkat Android (Tablet & HP Kasir) tanpa aplikasi pihak ketiga.
class BluetoothPrinterService {
  BluetoothPrinterService._();

  static const MethodChannel _channel =
      MethodChannel('id.zishof.ebisnis/bluetooth_printer');

  static const String sentinelCetakSistem = '__CETAK_SISTEM_PDF__';

  static bool get didukung => defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> mintaIzinBluetooth() async {
    if (!didukung) return false;
    final ok = await _channel.invokeMethod<bool>('ensurePermissions');
    return ok == true;
  }

  static Future<void> bukaPengaturanBluetoothOs() async {
    if (!didukung) return;
    await _channel.invokeMethod<bool>('openBluetoothSettings');
  }

  static Future<List<PerangkatBluetoothPrinter>>
      daftarPerangkatTerpasang() async {
    if (!didukung) return const [];
    final izin = await mintaIzinBluetooth();
    if (!izin) {
      throw Exception(
        'Izin Bluetooth belum diberikan. Izinkan akses Perangkat Terdekat (Bluetooth) pada pengaturan aplikasi.',
      );
    }
    final raw = await _channel.invokeMethod<List<dynamic>>('getPairedDevices');
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map(PerangkatBluetoothPrinter.fromMap)
        .where((d) => d.alamat.isNotEmpty)
        .toList();
  }

  static PerangkatBluetoothPrinter? cariPrinterOtomatis(
    List<PerangkatBluetoothPrinter> daftar,
  ) {
    if (daftar.isEmpty) return null;
    if (daftar.length == 1) return daftar.first;
    final imaging = daftar.where((d) => d.isImaging).toList();
    if (imaging.length == 1) return imaging.first;
    const kataKunci = [
      'printer',
      'pos',
      'rpp',
      'mpt',
      'eppos',
      'vsc',
      'xprinter',
      'iware',
      'panda',
      'thermal',
      'spp',
      'bt-',
      'innerprinter',
      'bluetooth printer',
    ];
    final cocokNama = daftar.where((d) {
      final low = d.nama.toLowerCase();
      return kataKunci.any(low.contains);
    }).toList();
    if (cocokNama.length == 1) return cocokNama.first;
    if (imaging.isNotEmpty) return imaging.first;
    return null;
  }

  static Future<void> cetakEscPosBluetooth({
    required String alamat,
    required Uint8List bytes,
    bool bukaLaci = false,
    bool pinAlternatif = false,
  }) async {
    if (!didukung) {
      throw Exception('Cetak Bluetooth langsung hanya tersedia di Android.');
    }
    final target = alamat.trim();
    if (target.isEmpty) {
      throw Exception('Printer Bluetooth belum dipilih.');
    }
    final izin = await mintaIzinBluetooth();
    if (!izin) {
      throw Exception('Izin koneksi Bluetooth ditolak.');
    }

    final payload = BytesBuilder(copy: false)..add(bytes);
    if (bukaLaci) {
      payload.add(
        pinAlternatif
            ? const [0x1B, 0x70, 0x01, 0x19, 0xFA]
            : const [0x1B, 0x70, 0x00, 0x19, 0xFA],
      );
    }

    await _channel.invokeMethod<bool>('printBytes', {
      'address': target,
      'bytes': payload.takeBytes(),
    });
  }

  static Uint8List buatBytesTesCetak({
    required String namaToko,
    required String namaPrinter,
    required String alamatPrinter,
    required double lebarKertasMm,
  }) {
    final cols = lebarKertasMm <= 58 ? 32 : 42;
    const codec = Latin1Codec(allowInvalid: true);
    final out = BytesBuilder(copy: false);
    void cmd(List<int> b) => out.add(b);
    void line(String s) {
      out.add(codec.encode(s));
      out.addByte(0x0A);
    }

    final waktu = DateFormat('dd-MM-yyyy HH:mm:ss').format(DateTime.now());
    cmd([0x1B, 0x40, 0x1B, 0x74, 0x00]);
    cmd([0x1B, 0x61, 0x01, 0x1B, 0x45, 0x01]);
    line(namaToko.trim().isEmpty ? 'TES PRINTER POS' : namaToko.trim());
    cmd([0x1B, 0x45, 0x00]);
    line('TES CETAK BLUETOOTH THERMAL');
    cmd([0x1B, 0x61, 0x00]);
    line('-' * cols);
    line('Printer : $namaPrinter');
    line('MAC     : $alamatPrinter');
    line('Kertas  : ${lebarKertasMm.toInt()} mm ($cols kolom)');
    line('Waktu   : $waktu');
    line('-' * cols);
    cmd([0x1B, 0x61, 0x01]);
    line('Koneksi Bluetooth siap digunakan!');
    cmd([0x1B, 0x61, 0x00]);
    cmd([0x1B, 0x64, 0x04]);
    cmd([0x1D, 0x56, 0x42, 0x00]);
    return out.takeBytes();
  }

  /// Menampilkan dialog pilih cepat printer Bluetooth saat kasir menekan Cetak
  /// Struk di Tablet sebelum printer dipilih di menu Konfigurasi.
  static Future<String?> pilihPrinterBluetoothCepat(
    BuildContext context,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (_) => const _DialogPilihPrinterBluetooth(),
    );
  }
}

/// Dialog responsif pemilih perangkat Bluetooth terpasang pada Tablet/HP.
/// Menggunakan [Wrap] untuk deretan tombol aksi dan [ListTile] fleksibel agar
/// bebas dari overflow horizontal di semua ukuran viewport.
class _DialogPilihPrinterBluetooth extends StatefulWidget {
  const _DialogPilihPrinterBluetooth();

  @override
  State<_DialogPilihPrinterBluetooth> createState() =>
      _DialogPilihPrinterBluetoothState();
}

class _DialogPilihPrinterBluetoothState
    extends State<_DialogPilihPrinterBluetooth> {
  bool _memuat = true;
  String? _galat;
  List<PerangkatBluetoothPrinter> _daftar = const [];

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setState(() {
      _memuat = true;
      _galat = null;
    });
    try {
      final hasil = await BluetoothPrinterService.daftarPerangkatTerpasang();
      if (!mounted) return;
      setState(() {
        _daftar = hasil;
        _memuat = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _galat = '$e'.replaceFirst('Exception: ', '');
        _memuat = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pilih Printer Bluetooth'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Pastikan printer thermal Bluetooth sudah menyala dan sudah di-pairing di pengaturan Bluetooth Tablet. Pilihan Anda akan disimpan otomatis untuk cetak berikutnya.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _memuat ? null : _muat,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Segarkan Daftar'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await BluetoothPrinterService.bukaPengaturanBluetoothOs();
                    },
                    icon: const Icon(Icons.bluetooth_searching, size: 16),
                    label: const Text('Pairing Bluetooth Tablet'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_memuat)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_galat != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _galat!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                )
              else if (_daftar.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Belum ada printer Bluetooth yang di-pairing di Tablet ini. Ketuk "Pairing Bluetooth Tablet", sambungkan printer (PIN umumnya 0000 atau 1234), lalu kembali dan ketuk "Segarkan Daftar".',
                  ),
                )
              else
                ..._daftar.map(
                  (d) => Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      leading: Icon(
                        d.isImaging ? Icons.print : Icons.bluetooth,
                      ),
                      title: Text(
                        d.nama,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        d.alamat,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await PengaturanLaci.instance.muat();
                        await PengaturanLaci.instance.simpan(
                          namaPrinter: PengaturanLaci.instance.namaPrinter,
                          pinAlternatif: PengaturanLaci.instance.pinAlternatif,
                          modePrinterMobile: 'bluetooth',
                          alamatBluetooth: d.alamat,
                          namaBluetooth: d.nama,
                        );
                        if (context.mounted) {
                          Navigator.of(context).pop(d.alamat);
                        }
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context)
              .pop(BluetoothPrinterService.sentinelCetakSistem),
          child: const Text('Cetak Sistem / Simpan PDF'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
      ],
    );
  }
}
