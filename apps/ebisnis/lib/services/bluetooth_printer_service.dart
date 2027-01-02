import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'pengaturan_laci.dart';
import 'pengaturan_struk.dart';
import 'print_util.dart';

/// Representasi perangkat Bluetooth yang sudah di-pairing di Tablet/HP Android.
///
/// Menerapkan pembatasan lebar frame (Responsive Width Containment) memakai
/// [Wrap] dan [ListTile] dengan `overflow: TextOverflow.ellipsis` agar bebas
/// overflow horizontal di layar ponsel sempit maupun tablet lanskap.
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
/// pada perangkat Android (Tablet & HP Kasir) tanpa aplikasi perantara.
class BluetoothPrinterService {
  BluetoothPrinterService._();

  static const MethodChannel _channel =
      MethodChannel('id.zishof.ebisnis/bluetooth_printer');

  static const String sentinelCetakSistem = '__CETAK_SISTEM_PDF__';

  static final NumberFormat _fmtAngka = NumberFormat.decimalPattern('id_ID');
  static final NumberFormat _fmtRp =
      NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

  static bool get didukung => defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> mintaIzinBluetooth() async {
    if (!didukung) return false;
    final ok = await _channel.invokeMethod<bool>('ensurePermissions');
    return ok == true;
  }

  /// Menerjemahkan [PlatformException] dari kanal native menjadi kalimat yang
  /// bisa ditindaklanjuti kasir (tanpa membocorkan kode teknis mentah).
  static String pesanRamah(Object e) {
    if (e is PlatformException) {
      final pesan = (e.message ?? '').trim();
      if (pesan.isNotEmpty) return pesan;
      switch (e.code) {
        case 'BT_PERMISSION_DENIED':
          return 'Izin Bluetooth belum diberikan. Izinkan "Perangkat di sekitar" pada Pengaturan Android -> Aplikasi -> DKB -> Izin.';
        case 'BT_DISABLED':
          return 'Bluetooth di tablet sedang mati. Nyalakan Bluetooth lalu coba lagi.';
        case 'BT_NOT_PAIRED':
          return 'Printer belum terpasang (pair). Ketuk "Pasang Printer" lalu coba lagi (PIN biasanya 0000 / 1234).';
        case 'BT_UNAVAILABLE':
          return 'Perangkat ini tidak mendukung Bluetooth.';
        default:
          return 'Gagal menghubungi printer Bluetooth (${e.code}).';
      }
    }
    return '$e'.replaceFirst('Exception: ', '');
  }

  /// Apakah printer [alamat] sudah terpasang (paired/bond) di tablet ini.
  static Future<bool> apakahTerpasang(String alamat) async {
    if (!didukung) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('isBonded', {'address': alamat.trim()});
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Memasang (pair/bond) printer dari dalam aplikasi tanpa keluar ke
  /// Pengaturan Bluetooth tablet.
  static Future<bool> pasangPerangkat(String alamat) async {
    if (!didukung) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('pairDevice', {'address': alamat.trim()});
      return ok == true;
    } on PlatformException catch (e) {
      throw Exception(pesanRamah(e));
    }
  }

  /// Uji sambung ke printer TANPA mengirim data cetak (memastikan printer
  /// benar-benar bisa dihubungi sebelum kasir melayani pelanggan).
  static Future<bool> ujiKoneksi(String alamat) async {
    if (!didukung) {
      throw Exception('Uji koneksi Bluetooth hanya tersedia di Android.');
    }
    final izin = await mintaIzinBluetooth();
    if (!izin) {
      throw Exception(
        'Izin Bluetooth belum diberikan. Izinkan akses Perangkat Terdekat (Bluetooth) pada pengaturan aplikasi.',
      );
    }
    try {
      final ok = await _channel
          .invokeMethod<bool>('testConnection', {'address': alamat.trim()});
      return ok == true;
    } on PlatformException catch (e) {
      throw Exception(pesanRamah(e));
    }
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

    try {
      await _channel.invokeMethod<bool>('printBytes', {
        'address': target,
        'bytes': payload.takeBytes(),
      });
    } on PlatformException catch (e) {
      throw Exception(pesanRamah(e));
    }
  }

  /// Helper terpadu untuk mencetak aliran ESC/POS pada Android Tablet/HP
  /// (Bluetooth langsung atau TCP IP:9100). Mengembalikan `true` bila cetak
  /// thermal sudah ditangani (atau sengaja dibatalkan pengguna), dan `false`
  /// bila pemanggil harus melanjutkan ke dialog cetak PDF sistem Android.
  static Future<bool> cobaCetakThermalMobile({
    required Uint8List bytes,
    BuildContext? konteks,
    bool izinkanBukaLaci = false,
    String labelDokumen = 'Struk',
  }) async {
    await PengaturanLaci.instance.muat();
    await PengaturanStruk.instance.muat();

    if (didukung && PengaturanLaci.instance.pakaiBluetoothLangsung) {
      var mac = PengaturanLaci.instance.alamatBluetooth.trim();
      if (mac.isEmpty) {
        try {
          final daftar = await daftarPerangkatTerpasang();
          final auto = cariPrinterOtomatis(daftar);
          if (auto != null) {
            mac = auto.alamat;
            await PengaturanLaci.instance.simpan(
              namaPrinter: PengaturanLaci.instance.namaPrinter,
              pinAlternatif: PengaturanLaci.instance.pinAlternatif,
              modePrinterMobile: 'bluetooth',
              alamatBluetooth: auto.alamat,
              namaBluetooth: auto.nama,
            );
          }
        } catch (_) {}
      }
      if (mac.isEmpty && konteks != null && konteks.mounted) {
        final pilihan = await pilihPrinterBluetoothCepat(konteks);
        if (pilihan == null) return true;
        if (pilihan == sentinelCetakSistem) return false;
        mac = pilihan;
      }
      if (mac.isNotEmpty) {
        try {
          await cetakEscPosBluetooth(
            alamat: mac,
            bytes: bytes,
            bukaLaci: izinkanBukaLaci && PengaturanLaci.instance.bukaLaciMobile,
            pinAlternatif: PengaturanLaci.instance.pinAlternatif,
          );
          if (konteks != null && konteks.mounted) {
            final labelBt = PengaturanLaci.instance.namaBluetooth.isNotEmpty
                ? PengaturanLaci.instance.namaBluetooth
                : mac;
            ScaffoldMessenger.of(konteks).showSnackBar(
              SnackBar(
                content:
                    Text('$labelDokumen berhasil dikirim ke Bluetooth $labelBt.'),
              ),
            );
          }
          return true;
        } catch (e) {
          if (konteks != null && konteks.mounted) {
            final ganti = await pilihPrinterBluetoothCepat(konteks);
            if (ganti == sentinelCetakSistem) return false;
            if (ganti != null && ganti.isNotEmpty) {
              try {
                await cetakEscPosBluetooth(
                  alamat: ganti,
                  bytes: bytes,
                  bukaLaci:
                      izinkanBukaLaci && PengaturanLaci.instance.bukaLaciMobile,
                  pinAlternatif: PengaturanLaci.instance.pinAlternatif,
                );
                if (konteks.mounted) {
                  ScaffoldMessenger.of(konteks).showSnackBar(
                    SnackBar(
                      content: Text(
                        '$labelDokumen berhasil dikirim ke Bluetooth ${PengaturanLaci.instance.namaBluetooth.isEmpty ? ganti : PengaturanLaci.instance.namaBluetooth}.',
                      ),
                    ),
                  );
                }
              } catch (e2) {
                if (konteks.mounted) {
                  ScaffoldMessenger.of(konteks).showSnackBar(
                    SnackBar(
                        content: Text('Gagal mencetak via Bluetooth: ${pesanRamah(e2)}')),
                  );
                }
              }
              return true;
            }
            if (konteks.mounted) {
              ScaffoldMessenger.of(konteks).showSnackBar(
                SnackBar(
                      content:
                          Text('Gagal mencetak via Bluetooth: ${pesanRamah(e)}')),
              );
            }
            return true;
          }
        }
      }
    }

    if (PengaturanLaci.instance.pakaiTcpLangsung) {
      try {
        await cetakEscPosViaTcp(
          host: PengaturanLaci.instance.ipPrinterMobile,
          port: PengaturanLaci.instance.portPrinterMobile,
          bytes: bytes,
          bukaLaci: izinkanBukaLaci && PengaturanLaci.instance.bukaLaciMobile,
          pinAlternatif: PengaturanLaci.instance.pinAlternatif,
        );
        if (konteks != null && konteks.mounted) {
          ScaffoldMessenger.of(konteks).showSnackBar(
            SnackBar(
              content:
                  Text('$labelDokumen berhasil dikirim ke printer jaringan.'),
            ),
          );
        }
        return true;
      } catch (e) {
        if (konteks != null && konteks.mounted) {
          ScaffoldMessenger.of(konteks).showSnackBar(
            SnackBar(
              content: Text('Printer IP gagal dihubungi ($e), membuka PDF...'),
            ),
          );
        }
        return false;
      }
    }

    return false;
  }

  static String _bersihAscii(String v) => v
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('’', "'")
      .trim();

  static Uint8List buatBytesTesCetak({
    required String namaToko,
    required String namaPrinter,
    required String alamatPrinter,
    required double lebarKertasMm,
    String? ukuranFont,
    bool modeDotMatrixTanpaLogo = false,
  }) {
    final fontEfektif = ukuranFont ?? PengaturanStruk.instance.ukuranFont;
    final cols = PengaturanStruk.hitungKolomEscPos(
      lebarKertasMm: lebarKertasMm,
      ukuranFont: fontEfektif,
    );
    const codec = Latin1Codec(allowInvalid: true);
    final out = BytesBuilder(copy: false);
    void cmd(List<int> b) => out.add(b);
    void setFont({bool bold = false}) =>
        cmd(PengaturanStruk.bytesPilihModeFontEscPos(
          ukuranFont: fontEfektif,
          bold: bold,
          modeDotMatrixTanpaLogo: modeDotMatrixTanpaLogo,
        ));
    void line(String s) {
      out.add(codec.encode(_bersihAscii(s)));
      out.addByte(0x0A);
    }

    final waktu = DateFormat('dd-MM-yyyy HH:mm:ss').format(DateTime.now());
    cmd(PengaturanStruk.bytesInitFontEscPos(
      ukuranFont: fontEfektif,
      modeDotMatrixTanpaLogo: modeDotMatrixTanpaLogo,
    ));
    cmd([0x1B, 0x61, 0x01]);
    setFont(bold: true);
    line(namaToko.trim().isEmpty ? 'TES PRINTER POS' : namaToko.trim());
    setFont(bold: false);
    line('TES CETAK PRINTER STRUK');
    cmd([0x1B, 0x61, 0x00]);
    line('-' * cols);
    line('Printer : $namaPrinter');
    if (alamatPrinter.trim().isNotEmpty) {
      line('Alamat  : $alamatPrinter');
    }
    line('Kertas  : ${lebarKertasMm.toInt()} mm ($cols kolom)');
    line('Font    : ${fontEfektif.toUpperCase()}');
    line('Waktu   : $waktu');
    line('-' * cols);
    cmd([0x1B, 0x61, 0x01]);
    line('Ukuran font struk siap digunakan!');
    cmd([0x1B, 0x61, 0x00]);
    cmd([0x1B, 0x64, 0x04]);
    cmd([0x1D, 0x56, 0x42, 0x00]);
    return out.takeBytes();
  }

  /// Menghasilkan byte ESC/POS untuk Laporan Shift Berjalan / Laporan Tutup Kas pada Tablet Bluetooth / Desktop.
  static Uint8List buatBytesLaporanTutupKas(
    Map<String, dynamic> laporan, {
    required double lebarKertasMm,
    bool shiftBerjalan = false,
    String? ukuranFont,
  }) {
    final fontEfektif = ukuranFont ?? PengaturanStruk.instance.ukuranFont;
    final cols = PengaturanStruk.hitungKolomEscPos(
      lebarKertasMm: lebarKertasMm,
      ukuranFont: fontEfektif,
    );
    const codec = Latin1Codec(allowInvalid: true);
    final out = BytesBuilder(copy: false);
    void cmd(List<int> b) => out.add(b);
    void setFont({bool bold = false}) =>
        cmd(PengaturanStruk.bytesPilihModeFontEscPos(
          ukuranFont: fontEfektif,
          bold: bold,
        ));
    void line(String s) {
      out.add(codec.encode(s));
      out.addByte(0x0A);
    }

    num angka(String k) => laporan[k] is num ? laporan[k] as num : 0;
    String teks(String k) => _bersihAscii('${laporan[k] ?? ''}');
    void pair(String kiri, String kanan, {bool bold = false}) {
      final l = _bersihAscii(kiri);
      final r = _bersihAscii(kanan);
      setFont(bold: bold);
      if (l.length + r.length + 1 <= cols) {
        line(l + (' ' * (cols - l.length - r.length)) + r);
      } else {
        line(l.length > cols ? l.substring(0, cols) : l);
        line(r.padLeft(cols));
      }
      setFont(bold: false);
    }

    final judul = shiftBerjalan ? 'LAPORAN SHIFT' : 'LAPORAN TUTUP KAS';
    final kasMasuk = angka('kasMasuk');
    final kasKeluar =
        laporan.containsKey('kasKeluar') ? angka('kasKeluar') : angka('biaya');

    cmd(PengaturanStruk.bytesInitFontEscPos(ukuranFont: fontEfektif));
    cmd([0x1B, 0x61, 0x01]);
    setFont(bold: true);
    line(teks('namaToko').isEmpty ? judul : teks('namaToko'));
    line(judul);
    setFont(bold: false);
    cmd([0x1B, 0x61, 0x00]);
    line('-' * cols);
    line('Kasir : ${teks('namaKasir')}');
    line('Buka  : ${teks('waktuBuka').replaceFirst('T', ' ')}');
    line(
        '${shiftBerjalan ? 'Cetak' : 'Tutup'} : ${teks('waktuTutup').replaceFirst('T', ' ')}');
    line('-' * cols);
    pair('Produk Terjual', '${angka('produkTerjualQty').round()}');
    pair('Produk Refund', '${angka('produkRefundQty').round()}');
    line('-' * cols);
    pair('Modal Awal', _fmtRp.format(angka('modalAwal')));
    pair('Penjualan Tunai', _fmtRp.format(angka('penjualanTunai')));
    final rincianTgl = ((laporan['rincianPerTanggal'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (rincianTgl.length > 1) {
      for (final rt in rincianTgl) {
        pair('  * Tunai ${_bersihAscii('${rt['tanggal'] ?? '-'}')}',
            _fmtRp.format(rt['penjualanTunai'] ?? 0));
      }
    }
    if (angka('returTunai') > 0) {
      pair('Retur Tunai', _fmtRp.format(angka('returTunai')));
    }
    pair('Kas Masuk', _fmtRp.format(kasMasuk));
    pair('Kas Keluar', _fmtRp.format(kasKeluar));
    pair('Kas Seharusnya', _fmtRp.format(angka('kasSeharusnya')), bold: true);
    if (!shiftBerjalan) {
      pair('Kas Fisik Tunai', _fmtRp.format(angka('jumlahKasTunai')));
      pair('Selisih', _fmtRp.format(angka('selisih')), bold: true);
    }
    final mutasi = ((laporan['daftarMutasiKas'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (mutasi.isNotEmpty) {
      line('-' * cols);
      line('KAS KELUAR / KAS MASUK');
      for (final mk in mutasi) {
        final masuk = mk['jenis']?.toString().toUpperCase() == 'MASUK';
        final kat = _bersihAscii('${mk['kategori'] ?? '-'}');
        final ket = _bersihAscii('${mk['keterangan'] ?? ''}');
        pair('${masuk ? '+' : '-'} $kat${ket.isEmpty ? '' : ' ($ket)'}',
            _fmtRp.format(mk['nominal'] ?? 0));
      }
    }
    if (angka('returPenjualan') > 0) {
      line('-' * cols);
      pair('Retur Penjualan', _fmtRp.format(angka('returPenjualan')));
    }
    line('-' * cols);
    final metode = ((laporan['metodePembayaran'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    for (final m in metode) {
      final nm = _bersihAscii('${m['nama'] ?? '-'}');
      pair('$nm (${m['jumlahTransaksi'] ?? 0}x)', _fmtRp.format(m['total'] ?? 0));
      final rincianUnit = ((m['rincianUnit'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      for (final u in rincianUnit) {
        final unm = _bersihAscii('${u['nama'] ?? '-'}');
        pair('  - $unm (${u['jumlahTransaksi'] ?? 0}x)',
            _fmtRp.format(u['total'] ?? 0));
      }
    }
    if (metode.isNotEmpty) line('-' * cols);
    pair('Jml Transaksi', '${angka('jumlahTransaksi')}', bold: true);
    pair('Total Penjualan', _fmtRp.format(angka('totalTransaksi')), bold: true);
    if (laporan['kontrolAyam'] is Map &&
        (laporan['kontrolAyam'] as Map)['adaIsian'] == true) {
      final ka = Map<String, dynamic>.from(laporan['kontrolAyam'] as Map);
      final gBag = (ka['totalGorengBag'] as num?)?.toDouble() ?? 0;
      final gPcs = ((ka['totalGorengPcs'] as num?)?.toDouble() ?? 0).round();
      final gPot = ((ka['totalGorengPotong'] as num?)?.toDouble() ?? 0).round();
      final sPot = ((ka['totalSisaPotong'] as num?)?.toDouble() ?? 0).round();
      final sAb =
          ((ka['totalSisaPotongAb'] as num?)?.toDouble() ?? 0).round();
      final sAk =
          ((ka['totalSisaPotongAk'] as num?)?.toDouble() ?? 0).round();
      final wK =
          ((ka['terbuangKertasNasi'] as num?)?.toDouble() ?? 0).round();
      final wN = (ka['terbuangNasi'] as num?)?.toDouble() ?? 0;
      final wL = _bersihAscii('${ka['terbuangLain'] ?? ''}').trim();
      line('-' * cols);
      setFont(bold: true);
      line('GORENG AYAM & SISA WARMER');
      setFont(bold: false);
      pair('Total Goreng',
          '${gBag == gBag.roundToDouble() ? gBag.toInt() : gBag}Bg+${gPcs}Pc (${gPot}Pt)');
      pair('Sisa Warmer', '${sPot}Pt (AB:$sAb AK:$sAk)');
      if (wK > 0 || wN > 0 || wL.isNotEmpty) {
        pair('Terbuang', 'Kr:$wK Ns:$wN${wL.isNotEmpty ? ' $wL' : ''}');
      }
    }
    cmd([0x1B, 0x64, 0x04]);
    cmd([0x1D, 0x56, 0x42, 0x00]);
    return out.takeBytes();
  }

  /// Menghasilkan byte ESC/POS untuk Rekap Penjualan Item Harian pada Tablet Bluetooth.
  static Uint8List buatBytesRekapPenjualanItem(
    Map<String, dynamic> dataLaporan, {
    required double lebarKertasMm,
    String? ukuranFont,
  }) {
    final fontEfektif = ukuranFont ?? PengaturanStruk.instance.ukuranFont;
    final cols = PengaturanStruk.hitungKolomEscPos(
      lebarKertasMm: lebarKertasMm,
      ukuranFont: fontEfektif,
    );
    const codec = Latin1Codec(allowInvalid: true);
    final out = BytesBuilder(copy: false);
    void cmd(List<int> b) => out.add(b);
    void setFont({bool bold = false}) =>
        cmd(PengaturanStruk.bytesPilihModeFontEscPos(
          ukuranFont: fontEfektif,
          bold: bold,
        ));
    void line(String s) {
      out.add(codec.encode(s));
      out.addByte(0x0A);
    }

    void pair(String kiri, String kanan, {bool bold = false}) {
      final l = _bersihAscii(kiri);
      final r = _bersihAscii(kanan);
      setFont(bold: bold);
      if (l.length + r.length + 1 <= cols) {
        line(l + (' ' * (cols - l.length - r.length)) + r);
      } else {
        line(l.length > cols ? l.substring(0, cols) : l);
        line(r.padLeft(cols));
      }
      setFont(bold: false);
    }

    final namaToko = _bersihAscii('${dataLaporan['tokoNama'] ?? 'TOKOQU'}');
    final tanggal = _bersihAscii('${dataLaporan['tanggal'] ?? ''}');
    final kasir = _bersihAscii('${dataLaporan['kasirNama'] ?? 'Semua Kasir'}');
    final ringkasan =
        (dataLaporan['ringkasan'] as Map?)?.cast<String, dynamic>() ?? {};
    final totalItem = (ringkasan['totalItem'] as num?)?.toInt() ?? 0;
    final totalQty = (ringkasan['totalQty'] as num?)?.toDouble() ?? 0;
    final totalOmzet = (ringkasan['totalPenjualan'] as num?)?.toDouble() ?? 0;
    final items = ((dataLaporan['data'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    cmd(PengaturanStruk.bytesInitFontEscPos(ukuranFont: fontEfektif));
    cmd([0x1B, 0x61, 0x01]);
    setFont(bold: true);
    line(namaToko.isEmpty ? 'TOKOQU' : namaToko.toUpperCase());
    line('REKAP PENJUALAN ITEM HARIAN');
    setFont(bold: false);
    cmd([0x1B, 0x61, 0x00]);
    line('-' * cols);
    line('Tanggal : $tanggal');
    line('Kasir   : $kasir');
    line('-' * cols);
    for (var i = 0; i < items.length; i++) {
      final nm = _bersihAscii('${items[i]['nama'] ?? 'Produk'}');
      final qty = (items[i]['qty'] as num?)?.toDouble() ?? 0;
      final sat = _bersihAscii('${items[i]['satuan'] ?? 'Pcs'}');
      final hrg = (items[i]['hargaRata'] as num?)?.toDouble() ?? 0;
      final tot = (items[i]['total'] as num?)?.toDouble() ?? 0;
      setFont(bold: true);
      final judul = '${i + 1}. $nm';
      line(judul.length > cols ? judul.substring(0, cols) : judul);
      setFont(bold: false);
      pair('  ${_fmtAngka.format(qty)} $sat x ${_fmtAngka.format(hrg)}',
          _fmtRp.format(tot));
    }
    line('-' * cols);
    pair('Total Produk', '$totalItem jenis');
    pair('Total Qty', '${_fmtAngka.format(totalQty)} item', bold: true);
    pair('Total Omzet', _fmtRp.format(totalOmzet), bold: true);
    cmd([0x1B, 0x64, 0x04]);
    cmd([0x1D, 0x56, 0x42, 0x00]);
    return out.takeBytes();
  }

  static Future<String?> pilihPrinterBluetoothCepat(
    BuildContext context,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (_) => const _DialogPilihPrinterBluetooth(),
    );
  }
}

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
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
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
