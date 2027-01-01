import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:barcode/barcode.dart' as bc;
import 'package:core_db/core_db.dart';
import 'package:core_hw/core_hw.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../app_variant.dart';
import '../services/master_offline.dart';
import '../services/pengaturan_laci.dart';
import '../services/pengaturan_struk.dart';
import '../services/bluetooth_printer_service.dart';
import '../services/face_onnx/pasang_provider_wajah.dart' show kunciNavigatorUtama;
import '../services/print_util.dart';
import '../services/transaksi_outbox_service.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import '../widgets/app_shell.dart';
import 'kasir_screen.dart';

/// Menentukan nama yang dicetak sebagai kasir tanpa mencampur identitas
/// transaksi lama dengan akun yang kebetulan sedang membuka aplikasi.
///
/// Pada cetak ulang, nama transaksi asal adalah rujukan. Jika catatan lama
/// memang tidak menyimpan nama kasir, tampilkan keterangan yang jujur dan
/// jangan menggantinya dengan nama pengguna saat ini. Untuk struk transaksi
/// baru, nama akun aktif tetap dipakai seperti sebelumnya.
String labelKasirStruk({
  required bool cetakUlang,
  required String? kasirTransaksi,
  required String? kasirAktif,
}) {
  final sumber = kasirTransaksi?.trim() ?? '';
  if (cetakUlang) {
    return sumber.isEmpty ? 'Kasir tidak tercatat' : sumber;
  }
  final aktif = kasirAktif?.trim() ?? '';
  return aktif.isEmpty ? '-' : aktif;
}

final _formatAngka = NumberFormat.decimalPattern('id_ID');

/// Struk transaksi -- preview layar dan PDF cetak memakai struktur yang sama:
/// logo/toko di atas, informasi transaksi, daftar item, grand total, metode
/// pembayaran, lalu footer ucapan.
class StrukScreen extends StatelessWidget {
  final String kode;
  final String waktu;
  final List<Map<String, dynamic>> item;
  final double total;
  final String metode;
  final List<Map<String, dynamic>> pembayaran;
  final double pajak;
  final double diskonFaktur;
  final bool tersinkron;
  final String? statusLabel;
  final String? pelanggan;
  final String? kodeBordir;
  final double? uangDiterima;
  final double? kembalian;
  final double? saldo;
  final bool modeCetakUlang;
  final String? nomorAntrian;
  final String? catatanPesanan;
  final String? jenisKonsumsi;
  final bool bukaLaciSaatCetak;
  final String? kasirTransaksi;

  /// Total diskon OTORITATIF dari server, bila sudah diterima.
  ///
  /// Server selalu menghitung ulang promo saat menyimpan dan menimpa diskon
  /// kiriman kasir, sedangkan struk dicetak dari keranjang lokal sesaat setelah
  /// commit SQLite -- keduanya bisa berbeda (mis. `diskon_evaluasi` gagal karena
  /// jaringan). Bila terisi, angka inilah yang dipakai pada baris Diskon dan
  /// GRAND TOTAL, sehingga struk yang tercetak SELALU sama dengan yang tercatat.
  final double? totalDiskonOverride;

  /// Penjelasan singkat bila angka struk baru saja dikoreksi oleh server.
  /// Ditampilkan di layar (bukan di kertas) agar kasir sadar ada perubahan.
  final String? catatanKoreksi;

  /// Penanda internal: true berarti instance ini SUDAH melewati pengambilan
  /// angka server, jadi tidak perlu dibungkus [_KoreksiAngkaServer] lagi.
  final bool koreksiSudahDiterapkan;

  /// True selama menunggu angka otoritatif server (tombol cetak ditahan).
  final bool menungguAngkaServer;

  /// Judul dokumen yang dicetak tepat di bawah identitas toko, mis.
  /// "FAKTUR RETUR PENJUALAN". Kosong = struk penjualan biasa (perilaku lama),
  /// sehingga struk kasir tidak berubah sama sekali.
  final String? jenisDokumen;

  /// Bila true (atau ketika `Sesi.instance.modeLaundryTanpaHarga` aktif), struk
  /// menyembunyikan seluruh nominal harga, subtotal, grand total, dan metode
  /// pembayaran -- hanya mencetak nama pakaian beserta jumlah potong (`1x`, `2x`)
  /// serta total keseluruhan pakaian (kebutuhan Laundry Pondok Pesantren).
  final bool tanpaHarga;

  bool get _sembunyikanHarga => tanpaHarga || Sesi.instance.modeLaundryTanpaHarga;

  const StrukScreen({
    super.key,
    required this.kode,
    required this.waktu,
    required this.item,
    required this.total,
    required this.metode,
    this.pembayaran = const [],
    this.pajak = 0,
    this.diskonFaktur = 0,
    this.tersinkron = true,
    this.statusLabel,
    this.pelanggan,
    this.kodeBordir,
    this.uangDiterima,
    this.kembalian,
    this.saldo,
    this.modeCetakUlang = false,
    this.nomorAntrian,
    this.catatanPesanan,
    this.jenisKonsumsi,
    this.bukaLaciSaatCetak = true,
    this.kasirTransaksi,
    this.totalDiskonOverride,
    this.catatanKoreksi,
    this.koreksiSudahDiterapkan = false,
    this.menungguAngkaServer = false,
    this.jenisDokumen,
    this.tanpaHarga = false,
  });

  /// Mengembalikan label ramah pengguna untuk kode mode/jenis transaksi
  /// (`JAJAN_HARIAN`, `DELIVERY`, `KEBUTUHAN`, `PRE_ORDER`, `MANAGER_MEAL`, `CREW_MEAL`)
  /// agar struk cetak, PDF, dan pratinjau menampilkan nama mode yang benar.
  static String labelModeTransaksi(String? kode) {
    switch ((kode ?? '').trim().toUpperCase()) {
      case 'JAJAN_HARIAN':
        return 'Jajan Harian (Maks. 20.000)';
      case 'DELIVERY':
        return 'Delivery (Maks. 100.000)';
      case 'KEBUTUHAN':
        return 'Kebutuhan (Maks. 250.000)';
      case 'PRE_ORDER':
        return 'Pre-Order';
      case 'MANAGER_MEAL':
        return 'Manager Meal';
      case 'CREW_MEAL':
        return 'Crew Meal';
      default:
        return (kode ?? '').trim();
    }
  }

  double get _subtotalItem => item.fold<double>(
        0,
        (sum, i) => sum + _subtotalBaris(i),
      );

  double get _subtotal => _subtotalItem;

  List<Map<String, dynamic>> get _pembayaranEfektif =>
      _normalisasiDaftarPembayaran(pembayaran);

  /// Menentukan apakah transaksi struk ini adalah pembayaran **Tunai tunggal**
  /// (uang fisik laci kasir yang mendukung kembalian).
  ///
  /// Pada pembayaran **Non-Tunai** (QRIS BSI, QRIS BMT, Transfer, Voucher,
  /// Deposit, Kasbon) maupun pembayaran Split, tidak ada penyerahan uang tunai
  /// berlebih yang memiliki uang kembalian. Apabila metode pembayaran bukan Tunai:
  /// - Bila baris `Dibayar` ditampilkan, nilainya adalah `total` (pas sesuai
  ///   tagihan non-tunai), dan baris `Kembali` tidak perlu ditampilkan (atau
  ///   hanya ditampilkan pada transaksi Tunai) sehingga struk fisik saat
  ///   checkout dan struk salinan di Riwayat Penjualan 100% identik dan bebas
  ///   dari angka sisa input kasir maupun angka `0,-` yang membingungkan.
  bool get _apakahMetodeTunaiTunggal {
    final daftar = _pembayaranEfektif;
    if (daftar.length > 1) return false;
    final labelMetode = (daftar.length == 1
            ? '${daftar.first['nama'] ?? ''}'
            : metode)
        .trim()
        .toLowerCase();
    if (labelMetode.isEmpty) return false;
    return (labelMetode.contains('tunai') || labelMetode.contains('cash')) &&
        !labelMetode.contains('non');
  }

  /// Nilai `Dibayar` efektif untuk ditampilkan pada struk fisik, PDF, dan
  /// pratinjau layar.
  ///
  /// - Untuk metode **Tunai tunggal**: memakai `uangDiterima` bila positif,
  ///   atau fallback ke `total` bila `uangDiterima` bernilai `0` / `null`.
  /// - Untuk metode **Non-Tunai tunggal** (mis. QRIS BSI, Transfer, Voucher):
  ///   `null` (cukup tampilkan `Grand Total` dan `Metode`, karena pembayaran
  ///   non-tunai selalu pas sebesar `Grand Total` dan tidak mengenal uang
  ///   tunai diterima maupun kembalian).
  /// - Untuk metode **Split**: `null` (rincian per metode sudah dicetak di
  ///   bawah `Metode: Split (N)`).
  double? get _uangDiterimaTampil {
    if (!_apakahMetodeTunaiTunggal) return null;
    final diterima = uangDiterima;
    if (diterima == null || diterima <= 0) {
      return total > 0 ? total : null;
    }
    return diterima;
  }

  /// Nilai `Kembali` efektif untuk ditampilkan pada struk fisik, PDF, dan
  /// pratinjau layar (hanya berlaku untuk pembayaran **Tunai tunggal**).
  double? get _kembalianTampil {
    if (!_apakahMetodeTunaiTunggal) return null;
    final diterima = _uangDiterimaTampil;
    if (diterima == null) return null;
    if (kembalian != null && kembalian! >= 0 && (diterima - total - kembalian!).abs() < 1) {
      return kembalian;
    }
    final selisih = diterima - total;
    return selisih > 0 ? selisih : 0.0;
  }

  static List<Map<String, dynamic>> pembayaranDariSumber(
    Map<String, dynamic> detail, [
    Map<String, dynamic>? row,
  ]) {
    const keys = [
      'pembayaran',
      'payments',
      'payment',
      'detailPembayaran',
      'rincianPembayaran',
      'metodePembayaranList',
      'splitPembayaran',
      'multiPembayaran',
      'splitPayment',
      'paymentList',
      'paymentDetails',
      'detailPayment',
      'daftarPembayaran',
      'caraBayarList',
      'transaksiPembayaran',
      'dataPembayaran',
    ];
    for (final sumber in [detail, if (row != null) row]) {
      for (final key in keys) {
        final value = sumber[key];
        final hasil = _normalisasiDaftarPembayaran(value);
        if (hasil.isNotEmpty) return hasil;
        if (value is Map) {
          for (final nestedKey in const ['data', 'items', 'list', 'rows']) {
            final nested = value[nestedKey];
            final nestedHasil = _normalisasiDaftarPembayaran(nested);
            if (nestedHasil.isNotEmpty) return nestedHasil;
          }
        }
      }
    }
    final dariTambahan = _pembayaranTambahanDariSumber(detail, row);
    if (dariTambahan.isNotEmpty) return dariTambahan;
    return const [];
  }

  static List<Map<String, dynamic>> _pembayaranTambahanDariSumber(
    Map<String, dynamic> detail, [
    Map<String, dynamic>? row,
  ]) {
    for (final sumber in [detail, if (row != null) row]) {
      for (final key in const [
        'caraBayarTambahan',
        'cara_bayar_tambahan',
        'pembayaranTambahan',
        'additionalPayments',
      ]) {
        final value = sumber[key];
        final tambahan = _normalisasiDaftarPembayaran(value);
        if (tambahan.isEmpty) continue;
        final total = _angkaDariKeys(sumber, const [
          'total',
          'totalBiaya',
          'grandTotal',
          'totalBayar',
          'totalPenjualan',
          'nilai',
        ]);
        final nominalTambahan = tambahan.fold<double>(0, (sum, pembayaran) {
          final nominal = pembayaran['nominal'];
          return sum + (nominal is num ? nominal.toDouble() : 0);
        });
        final nominalUtama = _angkaDariKeys(sumber, const [
              'caraBayarNominal',
              'nominalCaraBayar',
              'caraBayarUtamaNominal',
              'nominalPembayaranUtama',
            ]) ??
            (total == null ? null : (total - nominalTambahan).clamp(0, total));
        return [
          {
            'nama': _namaUtamaPembayaran(detail, row),
            'nominal': nominalUtama,
          },
          ...tambahan,
        ];
      }
    }
    return const [];
  }

  static String _namaUtamaPembayaran(
    Map<String, dynamic> detail, [
    Map<String, dynamic>? row,
  ]) {
    for (final sumber in [detail, if (row != null) row]) {
      for (final key in const [
        'metode',
        'metodePembayaran',
        'caraBayarNama',
        'namaCaraBayar',
        'jenisPembayaran',
      ]) {
        final value = sumber[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      final dariMap = _namaPembayaran(sumber);
      if (dariMap.isNotEmpty) return dariMap;
    }
    return 'Metode Utama';
  }

  static double? _angkaDariKeys(
      Map<String, dynamic> map, Iterable<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is num) return value.toDouble();
      if (value is String) {
        final parsed =
            double.tryParse(value.replaceAll(RegExp('[^0-9.-]'), ''));
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  /// Saldo nol sah; respons lama tanpa saldo tidak boleh diubah menjadi nol.
  static double? saldoDariSumber(Map<String, dynamic> sumber) {
    final nilai = _angkaDariKeys(sumber, const ['saldo', 'sisaSaldo']);
    return nilai != null && nilai.isFinite ? nilai : null;
  }

  static String labelPembayaran(
    Map<String, dynamic> detail, [
    Map<String, dynamic>? row,
  ]) {
    final daftar = pembayaranDariSumber(detail, row);
    if (daftar.length > 1) {
      final nama = daftar
          .map((p) => '${p['nama'] ?? ''}'.trim())
          .where((nama) => nama.isNotEmpty)
          .join(' + ');
      return nama.isEmpty ? 'Split (${daftar.length})' : 'Split: $nama';
    }
    if (daftar.length == 1) {
      final nama = '${daftar.first['nama'] ?? ''}'.trim();
      if (nama.isNotEmpty) return nama;
    }
    for (final sumber in [detail, if (row != null) row]) {
      for (final key in const [
        'metode',
        'metodePembayaran',
        'caraBayarNama',
        'namaCaraBayar',
        'jenisPembayaran',
        'cara_bayar',
      ]) {
        final value = sumber[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
        if (value is Map) {
          final nama = _namaPembayaran(Map<String, dynamic>.from(value));
          if (nama.isNotEmpty) return nama;
        }
      }
    }
    return '-';
  }

  static List<Map<String, dynamic>> _normalisasiDaftarPembayaran(dynamic raw) {
    final sumber = raw is List
        ? raw
        : raw is Map
            ? [raw]
            : const [];
    final hasil = <Map<String, dynamic>>[];
    for (final item in sumber) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final nama = _namaPembayaran(map);
      if (nama.isEmpty) continue;
      hasil.add({'nama': nama, 'nominal': _nominalPembayaran(map)});
    }
    return hasil;
  }

  static String _namaPembayaran(Map<String, dynamic> map) {
    const directKeys = [
      'nama',
      'namaCaraBayar',
      'caraBayarNama',
      'metode',
      'metodePembayaran',
      'namaMetode',
      'label',
      'jenisPembayaran',
    ];
    for (final key in directKeys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    const nestedKeys = [
      'caraBayar',
      'cara_bayar',
      'paymentMethod',
      'metodeDetail',
    ];
    for (final key in nestedKeys) {
      final value = map[key];
      if (value is Map) {
        final nama = _namaPembayaran(Map<String, dynamic>.from(value));
        if (nama.isNotEmpty) return nama;
      }
    }
    for (final key in const ['caraBayar', 'caraBayarId', 'idCaraBayar']) {
      final nama = _namaCaraBayarDariId(map[key]);
      if (nama.isNotEmpty) return nama;
    }
    return '';
  }

  static String _namaCaraBayarDariId(dynamic value) {
    final id = value is num ? value.toInt() : int.tryParse('$value');
    if (id == null) return '';
    for (final caraBayar in Sesi.instance.caraBayar) {
      if (caraBayar.id == id) return caraBayar.nama;
    }
    return '';
  }

  static double? _nominalPembayaran(Map<String, dynamic> map) {
    const keys = [
      'nominal',
      'nominalBayar',
      'jumlah',
      'jumlahBayar',
      'amount',
      'nilai',
      'total',
      'bayar',
      'dibayar',
    ];
    for (final key in keys) {
      final value = map[key];
      if (value is num) return value.toDouble();
      if (value is String) {
        final parsed =
            double.tryParse(value.replaceAll(RegExp('[^0-9.-]'), ''));
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  int get _jumlahItem => item.fold<int>(
        0,
        (sum, i) => sum + (_qty(i)).round(),
      );

  double _harga(Map<String, dynamic> i) => (i['harga'] as num).toDouble();

  double _qty(Map<String, dynamic> i) => (i['qty'] as num).toDouble();

  double _subtotalBaris(Map<String, dynamic> i) => _harga(i) * _qty(i);

  double _diskonBaris(Map<String, dynamic> i) =>
      (i['diskon'] as num?)?.toDouble() ?? 0;

  double _cashbackBaris(Map<String, dynamic> i) =>
      (i['cashback'] as num?)?.toDouble() ?? 0;

  double get _totalDiskonItem =>
      item.fold<double>(0, (sum, i) => sum + _diskonBaris(i));

  /// Diskon yang DICETAK: angka server bila sudah diterima, selain itu
  /// jumlah diskon per baris hasil evaluasi keranjang (perilaku lama).
  double get _totalDiskonCetak => totalDiskonOverride ?? _totalDiskonItem;

  double get _totalCashbackItem =>
      item.fold<double>(0, (sum, i) => sum + _cashbackBaris(i));

  String _formatUang(num nilai) => '${_formatAngka.format(nilai)},-';

  String _formatQty(num nilai) {
    final d = nilai.toDouble();
    return d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2);
  }

  String _labelKasir() {
    return labelKasirStruk(
      cetakUlang: modeCetakUlang,
      kasirTransaksi: kasirTransaksi,
      kasirAktif: Sesi.instance.labelKasirAktif,
    );
  }

  String _labelPelanggan() {
    final nama = pelanggan?.trim() ?? '';
    return nama.isEmpty ? 'Umum' : nama;
  }

  Future<void> _pastikanProfilToko() async {
    await PengaturanStruk.instance.muat();
    // Alamat kosong / nomor telepon kosong -> profil diambil ulang. Satu syarat
    // saja tidak cukup: toko yang HANYA punya alamat (tanpa telp) dulu tetap
    // memanggil server setiap kali cetak, sebaliknya toko yang hanya punya
    // telp tidak pernah melengkapi alamat.
    final butuhAlamat = Sesi.instance.tokoAlamat.trim().isEmpty;
    final butuhTelp = Sesi.instance.tokoTelp.trim().isEmpty;
    if (!butuhAlamat && !butuhTelp) {
      return;
    }
    try {
      // Toko ikut dikirim: akun admin tidak terikat ke satu toko, jadi server
      // tidak bisa menyimpulkannya sendiri. Kalau memang belum ada toko yang
      // dipilih, struk cukup dicetak tanpa kop -- bukan alasan menggagalkan
      // pencetakan yang sedang ditunggu pelanggan di depan kasir.
      final idToko = Sesi.instance.idTokoTerpilih;
      if (idToko == null) return;
      final hasil = await MasterOffline.objekDenganCache('toko_profil_ambil',
          {'toko_id': idToko}, 'toko_profil_ambil:$idToko');
      final data = (hasil['data'] as Map<String, dynamic>?) ?? {};
      final nama = '${data['nama'] ?? ''}'.trim();
      final alamat = '${data['alamat'] ?? ''}'.trim();
      final kota = '${data['kota'] ?? ''}'.trim();
      final kodePos = '${data['kodePos'] ?? ''}'.trim();
      final telp = '${data['telp'] ?? ''}'.trim();
      final picHp = '${data['picHp'] ?? ''}'.trim();
      final pesan = '${data['pesanTerimaKasih'] ?? ''}'.trim();
      if (nama.isNotEmpty) Sesi.instance.tokoNama = nama;
      Sesi.instance.tokoAlamat = [
        if (alamat.isNotEmpty) alamat,
        if (kota.isNotEmpty) kota,
        if (kodePos.isNotEmpty) kodePos,
      ].join(', ');
      Sesi.instance.tokoTelp = telp.isEmpty ? picHp : telp;
      if (pesan.isNotEmpty) Sesi.instance.pesanTerimaKasih = pesan;
    } catch (_) {
      // Struk tetap tampil dengan data sesi yang sudah ada jika profil gagal dimuat.
    }
  }

  Future<pw.ImageProvider?> _logoPdf() async {
    await PengaturanStruk.instance.muat();
    // Mode teks-saja (printer dot-matrix): toko mematikan "Cetak Logo & Barcode".
    if (!Sesi.instance.cetakLogoStruk) return null;
    final path = PengaturanStruk.instance.logoPath;
    if (path != null) {
      try {
        return pw.MemoryImage(await File(path).readAsBytes());
      } catch (_) {
        // Fallback ke logo aplikasi kalau file lokal tidak bisa dibaca.
      }
    }
    try {
      final data = await rootBundle.load(AppVariant.logoAsset);
      return pw.MemoryImage(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// Logo raster ESC/POS (GS v 0). Mengembalikan null bila toko memakai mode
  /// teks-saja: printer dot-matrix tidak memahami perintah gambar dan akan
  /// mencetaknya sebagai deretan karakter acak di atas struk.
  Future<Uint8List?> _logoEscPos() async {
    if (!Sesi.instance.cetakLogoStruk) return null;
    Uint8List source;
    final path = PengaturanStruk.instance.logoPath;
    try {
      if (path != null) {
        source = await File(path).readAsBytes();
      } else {
        final data = await rootBundle.load(AppVariant.logoAsset);
        source = data.buffer.asUint8List();
      }
    } catch (_) {
      return null;
    }

    ui.Codec? codec;
    ui.Image? image;
    try {
      final paperWidth = PengaturanStruk.instance.lebarKertasMm;
      final baseWidth = PengaturanStruk.instance.logoLandscape ? 280 : 190;
      final scale = PengaturanStruk.instance.logoSkala.clamp(0.8, 1.8);
      final maxWidth = paperWidth <= 58 ? 320 : 512;
      final targetWidth =
          (baseWidth * scale).round().clamp(80, maxWidth).toInt();
      codec = await ui.instantiateImageCodec(source,
          targetWidth: targetWidth, allowUpscaling: false);
      final frame = await codec.getNextFrame();
      image = frame.image;
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rgba == null) return null;
      final width = image.width;
      final height = image.height;
      final bytesPerRow = (width + 7) ~/ 8;
      final raster = Uint8List(bytesPerRow * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final offset = (y * width + x) * 4;
          final r = rgba.getUint8(offset);
          final g = rgba.getUint8(offset + 1);
          final b = rgba.getUint8(offset + 2);
          final a = rgba.getUint8(offset + 3);
          final luminance = (r * 30 + g * 59 + b * 11) ~/ 100;
          if (a > 64 && luminance < 178) {
            raster[y * bytesPerRow + (x ~/ 8)] |= 0x80 >> (x & 7);
          }
        }
      }
      return Uint8List.fromList([
        0x1D,
        0x76,
        0x30,
        0x00,
        bytesPerRow & 0xFF,
        (bytesPerRow >> 8) & 0xFF,
        height & 0xFF,
        (height >> 8) & 0xFF,
        ...raster,
      ]);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  Uint8List _strukEscPos(Uint8List? logo) {
    final ukuranFont = PengaturanStruk.instance.ukuranFont;
    final columns = PengaturanStruk.instance.jumlahKolomEscPos();
    final modeDotMatrix = !Sesi.instance.cetakLogoStruk;
    final out = BytesBuilder(copy: false);
    const codec = Latin1Codec(allowInvalid: true);

    String clean(String value) => value
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('’', "'")
        .trim();

    List<String> wrap(String value, [int? width]) {
      final max = width ?? columns;
      final words = clean(value).split(' ');
      final lines = <String>[];
      var line = '';
      for (final original in words) {
        var word = original;
        while (word.length > max) {
          if (line.isNotEmpty) {
            lines.add(line);
            line = '';
          }
          lines.add(word.substring(0, max));
          word = word.substring(max);
        }
        if (word.isEmpty) continue;
        if (line.isEmpty) {
          line = word;
        } else if (line.length + 1 + word.length <= max) {
          line = '$line $word';
        } else {
          lines.add(line);
          line = word;
        }
      }
      if (line.isNotEmpty) lines.add(line);
      return lines.isEmpty ? [''] : lines;
    }

    void command(List<int> bytes) => out.add(bytes);
    void text(String value) {
      out.add(codec.encode(value));
      out.addByte(0x0A);
    }

    void setFontStyle({bool bold = false}) {
      command(PengaturanStruk.bytesPilihModeFontEscPos(
        ukuranFont: ukuranFont,
        bold: bold,
        modeDotMatrixTanpaLogo: modeDotMatrix,
      ));
    }

    void centered(String value, {bool bold = false}) {
      command([0x1B, 0x61, 0x01]);
      setFontStyle(bold: bold);
      for (final line in wrap(value)) {
        text(line);
      }
      setFontStyle(bold: false);
      command([0x1B, 0x61, 0x00]);
    }

    void pair(String label, String value, {bool bold = false}) {
      final left = clean(label);
      final right = clean(value);
      setFontStyle(bold: bold);
      final sisa = columns - left.length;
      if (sisa >= right.length + 1) {
        // Nilai angka selalu dipisah minimal SATU spasi dari label; bila muat,
        // rata kanan rapi. Tanpa spasi terjamin, `Rp 55.000` pernah tercetak
        // menempel ke label (terbaca seperti "Rp55.000" / spasi berantakan) --
        // keluhan Kurnia 19-12-2026 "angkanya tidak ada titik namun spasi".
        final pembatas = sisa - right.length;
        text(left + (' ' * pembatas) + right);
      } else {
        // Nilai lebih lebar dari sisa baris: cetak di baris BERIKUTNYA, rata
        // kanan, agar pemisah ribuan tidak pernah terpotong di tengah baris.
        text(left);
        for (final line in wrap(right, columns)) {
          text(line.padLeft(columns));
        }
      }
      setFontStyle(bold: false);
    }

    void info(String label, String value) {
      setFontStyle(bold: false);
      final prefix = '${clean(label).padRight(9)}: ';
      final valueWidth = columns - prefix.length;
      final lines = wrap(value, valueWidth);
      for (var i = 0; i < lines.length; i++) {
        text((i == 0 ? prefix : ' ' * prefix.length) + lines[i]);
      }
    }

    command(PengaturanStruk.bytesInitFontEscPos(
      ukuranFont: ukuranFont,
      modeDotMatrixTanpaLogo: modeDotMatrix,
    ));
    if (logo != null && logo.isNotEmpty) {
      command([0x1B, 0x61, 0x01]);
      command(logo);
      text('');
      // Re-assert mode font setelah perintah raster GS v 0 agar sebagian
      // firmware printer thermal tidak mereset pitch kembali ke NVRAM default.
      setFontStyle(bold: false);
    }
    centered(
        Sesi.instance.tokoNama.isEmpty ? 'Nama Toko' : Sesi.instance.tokoNama,
        bold: true);
    if (Sesi.instance.tokoAlamat.trim().isNotEmpty) {
      centered(Sesi.instance.tokoAlamat);
    }
    if (Sesi.instance.tokoTelp.trim().isNotEmpty) {
      centered(Sesi.instance.tokoTelp);
    }
    if (jenisDokumen != null && jenisDokumen!.trim().isNotEmpty) {
      text('');
      centered(jenisDokumen!.trim().toUpperCase(), bold: true);
    }
    text('-' * columns);
    info('No', kode);
    if (nomorAntrian != null && nomorAntrian!.trim().isNotEmpty) {
      centered('ANTRIAN ${nomorAntrian!.trim()}', bold: true);
    }
    info('Tanggal', waktu);
    info('Kasir', _labelKasir());
    info('Pelanggan', _labelPelanggan());
    if (kodeBordir != null &&
        kodeBordir!.trim().isNotEmpty &&
        kodeBordir!.trim() != '-') {
      info('Kode Bordir', kodeBordir!.trim());
    }
    if (statusLabel != null && statusLabel!.trim().isNotEmpty) {
      info('Status', statusLabel!);
    }
    if (jenisKonsumsi != null &&
        jenisKonsumsi!.trim().isNotEmpty &&
        jenisKonsumsi != 'NORMAL') {
      info('Mode', labelModeTransaksi(jenisKonsumsi));
    }
    if (catatanPesanan != null && catatanPesanan!.trim().isNotEmpty) {
      info('Catatan', catatanPesanan!.trim());
    }
    text('-' * columns);

    for (final row in item) {
      if (_sembunyikanHarga) {
        pair('${row['nama'] ?? ''}', '${_formatQty(_qty(row))}x', bold: true);
      } else {
        setFontStyle(bold: true);
        for (final line in wrap('${row['nama'] ?? ''}')) {
          text(line);
        }
        setFontStyle(bold: false);
        pair('${_formatQty(_qty(row))}x @${_formatAngka.format(_harga(row))}',
            _formatUang(_subtotalBaris(row)));
        if (_diskonBaris(row) > 0) {
          pair('  Diskon', '-${_formatUang(_diskonBaris(row))}');
        }
        if (_cashbackBaris(row) > 0) {
          pair('  Cashback', '+${_formatUang(_cashbackBaris(row))}');
        }
      }
    }
    text('-' * columns);
    if (_sembunyikanHarga) {
      pair('TOTAL PAKAIAN', '$_jumlahItem potong', bold: true);
    } else {
      text('$_jumlahItem item');
      pair('Subtotal', _formatUang(_subtotal));
      if (_totalDiskonCetak > 0) {
        pair('Diskon', '-${_formatUang(_totalDiskonCetak)}');
      }
      if (diskonFaktur > 0) {
        pair('Potongan Faktur', '-${_formatUang(diskonFaktur)}');
      }
      if (pajak > 0) pair('Pajak', _formatUang(pajak));
      pair('GRAND TOTAL', _formatUang(total), bold: true);
      if (_totalCashbackItem > 0) {
        pair('Cashback', '+${_formatUang(_totalCashbackItem)}');
      }
      if (_uangDiterimaTampil != null) {
        pair('Dibayar', _formatUang(_uangDiterimaTampil!));
      }
      if (_kembalianTampil != null) {
        pair('Kembali', _formatUang(_kembalianTampil!));
      }
      final payments = _pembayaranEfektif;
      if (payments.isEmpty) {
        pair('Metode', metode);
      } else if (payments.length == 1) {
        pair('Metode', '${payments.first['nama']}');
      } else {
        pair('Metode', 'Split (${payments.length})');
        for (final payment in payments) {
          final nominal = payment['nominal'];
          pair('  ${payment['nama']}',
              nominal is num ? _formatUang(nominal) : '-');
        }
      }
      if (saldo != null) pair('Saldo', _formatUang(saldo!));
    }
    text('-' * columns);
    centered(Sesi.instance.pesanTerimaKasih.isEmpty
        ? 'Terima kasih'
        : Sesi.instance.pesanTerimaKasih);
    if (!tersinkron) {
      centered('Transaksi tersimpan offline dan akan disinkronkan otomatis.');
    }

    final barcode = clean(kode);
    final barcodeBytes = codec.encode('{B$barcode');
    if (barcode.isNotEmpty && !Sesi.instance.cetakLogoStruk) {
      // Mode teks-saja: dot-matrix tidak mengenal GS k (barcode) sehingga
      // tercetak "BI{B...". Ganti dengan nomor nota bercetak tebal (ESC E).
      centered(barcode, bold: true);
    } else if (barcode.isNotEmpty && barcodeBytes.length <= 255) {
      command([0x1B, 0x61, 0x01, 0x1D, 0x48, 0x02, 0x1D, 0x68, 0x38]);
      command([0x1D, 0x6B, 0x49, barcodeBytes.length]);
      command(barcodeBytes);
      text('');
      command([0x1B, 0x61, 0x00]);
    }

    // Feed dan CUT WAJIB paling akhir. RAW spooler menerima satu job utuh,
    // sehingga tidak ada batas halaman A4 yang dapat memotong daftar item.
    command([0x1B, 0x64, 0x05]);
    command([0x1D, 0x56, 0x42, 0x00]);
    return out.takeBytes();
  }

  double _tinggiStrukPdfMm() {
    final lebarKertasMm = PengaturanStruk.instance.lebarKertasMm;
    final skalaFont = PengaturanStruk.instance.skalaFontVisual;
    final baseChars = lebarKertasMm <= 58
        ? 22
        : lebarKertasMm <= 72
            ? 27
            : 32;
    final charsPerLine = (baseChars / skalaFont).round().clamp(16, 48);
    final logoSkala = PengaturanStruk.instance.logoSkala.clamp(0.8, 1.8);

    int jumlahBaris(String nilai) {
      final panjang = nilai.trim().length;
      if (panjang == 0) return 1;
      final hasil = (panjang / charsPerLine).ceil();
      return hasil < 1 ? 1 : hasil;
    }

    // Tinggi roll harus finite. Sebagian driver thermal Windows memotong PDF
    // dengan tinggi tak hingga, jadi tinggi dihitung longgar dari isi struk.
    var tinggi = (118.0 * skalaFont) + (logoSkala - 1) * 12;

    tinggi += (jumlahBaris(Sesi.instance.tokoNama) - 1) * 4.5;
    tinggi += (jumlahBaris(Sesi.instance.tokoAlamat) - 1) * 4.2;
    tinggi += (jumlahBaris(Sesi.instance.pesanTerimaKasih) - 1) * 4.2;

    if (Sesi.instance.tokoTelp.trim().isNotEmpty) tinggi += 4;
    if (statusLabel != null && statusLabel!.trim().isNotEmpty) tinggi += 5;
    // Judul dokumen (mis. FAKTUR RETUR PENJUALAN) menambah satu baris + jarak.
    if (jenisDokumen != null && jenisDokumen!.trim().isNotEmpty) tinggi += 7;

    for (final baris in item) {
      final nama = '${baris['nama'] ?? ''}'.trim();
      final lines = jumlahBaris(nama);
      tinggi += 8.5 + (lines - 1) * 4.2;
      if (_diskonBaris(baris) > 0) tinggi += 4.2;
      if (_cashbackBaris(baris) > 0) tinggi += 4.2;
    }

    final daftarPembayaran = _pembayaranEfektif;
    final jumlahBarisPembayaran = daftarPembayaran.isEmpty
        ? 1
        : daftarPembayaran.length == 1
            ? 1
            : daftarPembayaran.length + 1;
    tinggi += jumlahBarisPembayaran * 4.8;

    if (_uangDiterimaTampil != null) tinggi += 4.8;
    if (_kembalianTampil != null) tinggi += 4.8;
    if (saldo != null) tinggi += 4.8;
    if (!tersinkron) tinggi += 8;
    if (kode.trim().isNotEmpty) tinggi += 19;

    // Tidak ada batas maksimum transaksi. Untuk struk panjang nilai ini hanya
    // menentukan kapan MultiPage dipakai; isi sesungguhnya akan terus
    // dipaginasi sampai seluruh baris selesai.
    return tinggi < 130 ? 130 : tinggi;
  }

  Future<pw.Document> _buatDokumenStrukPdf() async {
    final logo = await _logoPdf();
    final lebarKertasMm = PengaturanStruk.instance.lebarKertasMm;
    final skalaFont = PengaturanStruk.instance.skalaFontVisual;
    final tinggiIsiMm = _tinggiStrukPdfMm();
    final doc = pw.Document(
      theme: pw.ThemeData(
        defaultTextStyle: pw.TextStyle(fontSize: 9 * skalaFont),
      ),
    );

    // POS80 Windows menyediakan roll 72 x 3276 mm. Jangan pernah memaksa struk
    // panjang menjadi halaman 297 mm/A4: driver thermal menganggap tiap page
    // selesai sebagai akhir job dan dapat melakukan CUT sebelum total/footer.
    // Seluruh isi dikirim sebagai SATU page roll dinamis sampai batas aman
    // driver. CUT (milik driver) dengan demikian baru terjadi setelah footer.
    const tinggiMaksimumDriverMm = 3270.0;
    final tinggiHalamanMm = tinggiIsiMm + 14;
    if (tinggiHalamanMm <= tinggiMaksimumDriverMm) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(
            lebarKertasMm * PdfPageFormat.mm,
            tinggiHalamanMm * PdfPageFormat.mm,
            marginLeft: 3 * PdfPageFormat.mm,
            marginRight: 3 * PdfPageFormat.mm,
            marginTop: 5 * PdfPageFormat.mm,
            marginBottom: 5 * PdfPageFormat.mm,
          ),
          build: (_) => _strukPdf(logo),
        ),
      );
    } else {
      // Transaksi ekstrem yang melampaui kemampuan fisik form driver harus
      // dilanjutkan ke page roll berikutnya. Tingginya tetap 3270 mm (bukan A4)
      // sehingga batas ini tidak mungkin terpicu pada transaksi normal.
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat(
            lebarKertasMm * PdfPageFormat.mm,
            tinggiMaksimumDriverMm * PdfPageFormat.mm,
            marginLeft: 3 * PdfPageFormat.mm,
            marginRight: 3 * PdfPageFormat.mm,
            marginTop: 5 * PdfPageFormat.mm,
            marginBottom: 5 * PdfPageFormat.mm,
          ),
          maxPages: (tinggiIsiMm / 3250).ceil() + 3,
          build: (_) => [_strukPdf(logo)],
        ),
      );
    }
    return doc;
  }

  Future<void> _cetakStrukPdfViaDialogOs() async {
    final doc = await _buatDokumenStrukPdf();
    await cetakPdfDenganDialogOs(dokumen: doc, nama: 'struk-$kode.pdf');
  }

  Future<void> _cetakStrukPdfKePrinterDefault() async {
    final doc = await _buatDokumenStrukPdf();
    await cetakLangsungKePrinterDefault(dokumen: doc, nama: 'struk-$kode.pdf');
  }

  /// [konteks] hanya dipakai untuk memberi tahu kasir bila LACI gagal dibuka;
  /// pencetakan struknya sendiri tidak bergantung padanya.
  Future<void> _cetakStruk([BuildContext? konteks]) async {
    await _pastikanProfilToko();
    if (defaultTargetPlatform == TargetPlatform.windows) {
      await PengaturanStruk.instance.muat();
      await PengaturanLaci.instance.muat();
      final logo = await _logoEscPos();
      final bytes = _strukEscPos(logo);
      try {
        final printerAktif = await printerKasirAktifTerdeteksi(
          namaPrinter: PengaturanLaci.instance.namaPrinter,
        );
        if (!printerAktif) {
          throw Exception('Tidak ada printer struk aktif yang terdeteksi.');
        }
        await cetakRawKasir(
          bytes,
          namaPrinter: PengaturanLaci.instance.namaPrinter,
          namaDokumen: 'Struk $kode',
        );
      } catch (e) {
        if (konteks != null && konteks.mounted) {
          ScaffoldMessenger.of(konteks).showSnackBar(SnackBar(
            content: Text(
              'Printer struk tidak aktif/tersedia. Membuka ekspor PDF: $e',
            ),
          ));
        }
        await _cetakStrukPdfViaDialogOs();
        return;
      }
      // KE-FIX (laporan kasir 21-08-2026: "cetak struk tidak membuka laci,
      // biasanya otomatis"). Aliran ESC/POS struk TIDAK pernah memuat pulsa
      // buka laci, sehingga laci hanya terbuka lewat tombol Buka Laci yang
      // memanggil bukaLaciKasir sendiri. Pulsa itu dikirim di sini, SETELAH
      // struknya masuk antrean cetak, ke printer yang sama dengan struknya --
      // laci memang menumpang port RJ11 printer tersebut.
      //
      // Cetak Struk dari semua asal layar tetap mengirim pulsa laci setelah
      // struk sukses masuk antrean printer. Tiket Dapur mematikan flag ini
      // karena bukan dokumen kas dan tidak boleh membuka laci.
      if (bukaLaciSaatCetak) {
        try {
          await bukaLaciKasir(
            pinAlternatif: PengaturanLaci.instance.pinAlternatif,
            namaPrinter: PengaturanLaci.instance.namaPrinter,
          );
        } catch (e) {
          // Struknya sudah tercetak; kegagalan laci tidak boleh membatalkan
          // apa pun. Cukup beri tahu supaya kasir tahu harus membuka manual.
          if (konteks != null && konteks.mounted) {
            ScaffoldMessenger.of(konteks).showSnackBar(SnackBar(
              content: Text('Struk tercetak, tetapi laci gagal dibuka: $e'),
            ));
          }
        }
      }
      return;
    }
    await PengaturanStruk.instance.muat();
    final logo = await _logoEscPos();
    final bytes = _strukEscPos(logo);
    final ctxEfektif = (konteks != null && konteks.mounted)
        ? konteks
        : kunciNavigatorUtama.currentContext;
    final selesaiThermal = await BluetoothPrinterService.cobaCetakThermalMobile(
      bytes: bytes,
      // ignore: use_build_context_synchronously
      konteks: ctxEfektif,
      izinkanBukaLaci: bukaLaciSaatCetak,
      labelDokumen: jenisDokumen == 'TIKET DAPUR' ? 'Tiket dapur' : 'Struk',
    );
    if (selesaiThermal) return;
    await _cetakStrukPdfKePrinterDefault();
  }

  /// Dipakai halaman lain untuk mencetak ulang tanpa membuka preview, dengan
  /// layout yang sama persis seperti tombol Cetak Struk di layar ini.
  Future<void> cetakLangsung([BuildContext? konteks]) => _cetakStruk(konteks);

  /// Mencetak salinan operasional untuk dapur pada printer struk yang sama.
  /// Mode cetak ulang mencegah laci kas terbuka untuk dokumen dapur, sambil
  /// meneruskan nama kasir aktif/transaksi agar tidak tertulis "Kasir tidak tercatat".
  Future<void> _cetakTiketDapur(BuildContext context) => StrukScreen(
        kode: kode,
        waktu: waktu,
        item: item,
        total: total,
        metode: metode,
        pembayaran: pembayaran,
        pajak: pajak,
        diskonFaktur: diskonFaktur,
        tersinkron: tersinkron,
        statusLabel: statusLabel,
        pelanggan: pelanggan,
        kodeBordir: kodeBordir,
        uangDiterima: uangDiterima,
        kembalian: kembalian,
        saldo: saldo,
        nomorAntrian: nomorAntrian,
        catatanPesanan: catatanPesanan,
        jenisKonsumsi: jenisKonsumsi,
        kasirTransaksi: _labelKasir(),
        tanpaHarga: tanpaHarga,
        bukaLaciSaatCetak: false,
        modeCetakUlang: true,
        jenisDokumen: 'TIKET DAPUR',
      )._cetakStruk(context);

  pw.Widget _strukPdf(pw.ImageProvider? logo) {
    final sf = PengaturanStruk.instance.skalaFontVisual;
    // Column harus menjadi widget langsung milik MultiPage agar dapat dipecah
    // antarhalaman. Default style dipasang pada Document di _cetakStruk;
    // membungkus Column dengan DefaultTextStyle akan membuatnya tidak bisa
    // melakukan spanning dan struk panjang kembali terpotong.
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (Sesi.instance.cetakLogoStruk) ...[
          pw.Center(child: _logoPdfWidget(logo)),
          pw.SizedBox(height: 8),
        ],
        pw.Text(
          Sesi.instance.tokoNama.isEmpty ? 'Nama Toko' : Sesi.instance.tokoNama,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
              fontSize: 12 * sf, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 2),
        if (Sesi.instance.tokoAlamat.trim().isNotEmpty)
          pw.Text(
            Sesi.instance.tokoAlamat,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 8 * sf),
          ),
        if (Sesi.instance.tokoTelp.isNotEmpty)
          pw.Text(
            Sesi.instance.tokoTelp,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 8 * sf),
          ),
        if (jenisDokumen != null && jenisDokumen!.trim().isNotEmpty) ...[
          pw.SizedBox(height: 4),
          pw.Text(
            jenisDokumen!.trim().toUpperCase(),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
                fontSize: 10 * sf, fontWeight: pw.FontWeight.bold),
          ),
        ],
        _garisPdf(),
        _infoPdf('No', kode),
        if (nomorAntrian != null && nomorAntrian!.trim().isNotEmpty)
          pw.Text('ANTRIAN ${nomorAntrian!.trim()}',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                  fontSize: 15 * sf, fontWeight: pw.FontWeight.bold)),
        _infoPdf('Tanggal', waktu),
        _infoPdf('Kasir', _labelKasir()),
        _infoPdf('Pelanggan', _labelPelanggan()),
        if (kodeBordir != null &&
            kodeBordir!.trim().isNotEmpty &&
            kodeBordir!.trim() != '-')
          _infoPdf('Kode Bordir', kodeBordir!.trim()),
        if (statusLabel != null && statusLabel!.trim().isNotEmpty)
          _infoPdf('Status', statusLabel!.trim()),
        if (jenisKonsumsi != null &&
            jenisKonsumsi!.trim().isNotEmpty &&
            jenisKonsumsi != 'NORMAL')
          _infoPdf('Mode', labelModeTransaksi(jenisKonsumsi)),
        if (catatanPesanan != null && catatanPesanan!.trim().isNotEmpty)
          _infoPdf('Catatan', catatanPesanan!.trim()),
        _garisPdf(),
        ...item.map(_itemPdf),
        _garisPdf(),
        if (_sembunyikanHarga)
          _totalPdf('Total Pakaian', '$_jumlahItem potong', besar: true)
        else ...[
          pw.Text('$_jumlahItem item',
              style: pw.TextStyle(fontSize: 9 * sf)),
          pw.SizedBox(height: 4),
          _totalPdf('Subtotal', _formatUang(_subtotal)),
          if (_totalDiskonCetak > 0)
            _totalPdf('Diskon', '-${_formatUang(_totalDiskonCetak)}'),
          if (diskonFaktur > 0)
            _totalPdf('Potongan Faktur', '-${_formatUang(diskonFaktur)}'),
          if (pajak > 0) _totalPdf('Pajak', _formatUang(pajak)),
          _totalPdf(
            'Grand Total',
            _formatUang(total),
            besar: true,
          ),
          if (_totalCashbackItem > 0)
            _totalPdf('Cashback', '+${_formatUang(_totalCashbackItem)}'),
          if (_uangDiterimaTampil != null)
            _totalPdf('Dibayar', _formatUang(_uangDiterimaTampil!)),
          if (_kembalianTampil != null)
            _totalPdf('Kembali', _formatUang(_kembalianTampil!)),
          ..._pembayaranPdf(),
          if (saldo != null) _totalPdf('Saldo', _formatUang(saldo!)),
        ],
        _garisPdf(),
        pw.SizedBox(height: 4),
        pw.Text(
          Sesi.instance.pesanTerimaKasih.isEmpty
              ? 'Ucapan Terima kasih yang sudah ada'
              : Sesi.instance.pesanTerimaKasih,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 8 * sf),
        ),
        if (!tersinkron) ...[
          pw.SizedBox(height: 4),
          pw.Text(
            'Transaksi tersimpan offline dan akan disinkronkan otomatis.',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 8 * sf),
          ),
        ],
        pw.SizedBox(height: 8),
        _barcodePdf(),
      ],
    );
  }

  List<pw.Widget> _pembayaranPdf() {
    final daftar = _pembayaranEfektif;
    if (daftar.isEmpty) return [_totalPdf('Metode', metode)];
    if (daftar.length == 1) {
      return [_totalPdf('Metode', '${daftar.first['nama']}')];
    }
    return [
      _totalPdf('Metode', 'Split (${daftar.length})'),
      ...daftar.map((p) {
        final nominal = p['nominal'];
        return _totalPdf(
          '  ${p['nama']}',
          nominal is num ? _formatUang(nominal) : '-',
        );
      }),
    ];
  }

  pw.Widget _barcodePdf() {
    final data = kode.trim();
    if (data.isEmpty) return pw.SizedBox();
    if (!Sesi.instance.cetakLogoStruk) {
      // Mode teks-saja: driver dot-matrix mencetak grafis barcode jadi buram.
      return pw.Center(
        child: pw.Text(data,
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
      );
    }
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.BarcodeWidget(
            barcode: bc.Barcode.code128(),
            data: data,
            drawText: false,
            width: 150,
            height: 34,
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          data,
          textAlign: pw.TextAlign.center,
          style: const pw.TextStyle(fontSize: 7),
        ),
      ],
    );
  }

  pw.Widget _logoPdfWidget(pw.ImageProvider? logo) {
    final landscape = PengaturanStruk.instance.logoLandscape;
    final skala = PengaturanStruk.instance.logoSkala.clamp(0.8, 1.8);
    final lebar = (landscape ? 112.0 : 52.0) * skala;
    final tinggi = (landscape ? 52.0 : 52.0) * skala;
    if (logo != null) {
      return pw.Container(
        width: lebar,
        height: tinggi,
        child: pw.Image(logo, fit: pw.BoxFit.contain),
      );
    }
    return pw.Container(
      width: lebar,
      height: tinggi,
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#4A78D0'),
        borderRadius: pw.BorderRadius.circular(26),
        border: pw.Border.all(width: 0.6),
      ),
      child: pw.Text(
        'LOGO',
        style: pw.TextStyle(
          color: PdfColors.white,
          fontSize: 8,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    );
  }

  pw.Widget _garisPdf() => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 8),
        child: pw.Container(
          height: 0.5,
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(width: 0.5, color: PdfColors.grey700),
            ),
          ),
        ),
      );

  pw.Widget _infoPdf(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(width: 46, child: pw.Text(label)),
          pw.Text(':'),
          pw.SizedBox(width: 4),
          pw.Expanded(child: pw.Text(value.isEmpty ? '-' : value)),
        ],
      ),
    );
  }

  pw.Widget _itemPdf(Map<String, dynamic> i) {
    final qty = _qty(i);
    if (_sembunyikanHarga) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 4),
        child: pw.Row(
          children: [
            pw.Expanded(
              child: pw.Text('${i['nama']}',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            ),
            pw.SizedBox(width: 8),
            pw.Text('${_formatQty(qty)}x',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );
    }
    final harga = _harga(i);
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 5),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text('${i['nama']}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 1),
          pw.Row(
            children: [
              pw.Text('${_formatQty(qty)}x'),
              pw.SizedBox(width: 8),
              pw.Text('@${_formatAngka.format(harga)}'),
              pw.Spacer(),
              pw.Text(_formatUang(_subtotalBaris(i))),
            ],
          ),
          if (_diskonBaris(i) > 0)
            pw.Text('Diskon -${_formatUang(_diskonBaris(i))}',
                style: pw.TextStyle(
                    fontSize: 8 * PengaturanStruk.instance.skalaFontVisual)),
          if (_cashbackBaris(i) > 0)
            pw.Text('Cashback +${_formatUang(_cashbackBaris(i))}',
                style: pw.TextStyle(
                    fontSize: 8 * PengaturanStruk.instance.skalaFontVisual)),
        ],
      ),
    );
  }

  pw.Widget _totalPdf(String label, String value, {bool besar = false}) {
    final sf = PengaturanStruk.instance.skalaFontVisual;
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        children: [
          pw.Expanded(
            child: pw.Text(
              '$label :',
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                fontSize: (besar ? 13 : 9) * sf,
                fontWeight: besar ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
          ),
          pw.SizedBox(width: 12),
          pw.SizedBox(
            width: 68,
            child: pw.Text(
              value,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                fontSize: (besar ? 13 : 9) * sf,
                fontWeight: besar ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Salinan dengan sebagian nilai diganti (dipakai [_KoreksiAngkaServer]).
  StrukScreen salin({
    String? kode,
    double? total,
    double? totalDiskonOverride,
    double? uangDiterima,
    double? kembalian,
    double? saldo,
    String? catatanKoreksi,
    bool? koreksiSudahDiterapkan,
    bool? menungguAngkaServer,
    bool? tersinkron,
  }) {
    return StrukScreen(
      key: key,
      kode: kode ?? this.kode,
      waktu: waktu,
      item: item,
      total: total ?? this.total,
      metode: metode,
      pembayaran: pembayaran,
      pajak: pajak,
      diskonFaktur: diskonFaktur,
      tersinkron: tersinkron ?? this.tersinkron,
      statusLabel: statusLabel,
      pelanggan: pelanggan,
      kodeBordir: kodeBordir,
      uangDiterima: uangDiterima ?? this.uangDiterima,
      kembalian: kembalian ?? this.kembalian,
      saldo: saldo ?? this.saldo,
      modeCetakUlang: modeCetakUlang,
      jenisDokumen: jenisDokumen,
      nomorAntrian: nomorAntrian,
      catatanPesanan: catatanPesanan,
      jenisKonsumsi: jenisKonsumsi,
      bukaLaciSaatCetak: bukaLaciSaatCetak,
      kasirTransaksi: kasirTransaksi,
      totalDiskonOverride: totalDiskonOverride ?? this.totalDiskonOverride,
      catatanKoreksi: catatanKoreksi ?? this.catatanKoreksi,
      koreksiSudahDiterapkan:
          koreksiSudahDiterapkan ?? this.koreksiSudahDiterapkan,
      menungguAngkaServer: menungguAngkaServer ?? this.menungguAngkaServer,
      tanpaHarga: tanpaHarga,
    );
  }

  @visibleForTesting
  static ({double? uangDiterima, double? kembalian})
      pembayaranTunaiSetelahKoreksiServer({
    required double totalSebelum,
    required double totalServer,
    double? uangDiterima,
    double? kembalian,
  }) {
    if (uangDiterima == null || (totalServer - totalSebelum).abs() < 1) {
      return (uangDiterima: uangDiterima, kembalian: kembalian);
    }

    final uangMengikutiTotalLama = (uangDiterima - totalSebelum).abs() < 1;
    final tanpaKembalian = kembalian == null || kembalian.abs() < 1;
    if (uangMengikutiTotalLama && tanpaKembalian) {
      return (
        uangDiterima: totalServer,
        kembalian: kembalian == null ? null : 0
      );
    }

    if (kembalian == null) {
      return (uangDiterima: uangDiterima, kembalian: null);
    }

    return (
      uangDiterima: uangDiterima,
      kembalian:
          (uangDiterima - totalServer).clamp(0, double.infinity).toDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Struk cetak-ulang membaca data yang SUDAH tersimpan, jadi tidak perlu
    // (dan tidak boleh) menunggu balasan server transaksi baru.
    if (!koreksiSudahDiterapkan && !modeCetakUlang) {
      return _KoreksiAngkaServer(asli: this);
    }
    return _StatusSinkronisasiLive(
      kode: kode,
      tersinkronAwal: tersinkron,
      builder: (context, statusSinkron, pesanError) => Scaffold(
        appBar: AppBar(
          title: Text(modeCetakUlang
              ? 'Preview Cetak Struk'
              : statusSinkron == 'SYNCED'
                  ? 'Transaksi Berhasil'
                  : statusSinkron == 'GAGAL'
                      ? 'Transaksi Perlu Ditinjau'
                      : 'Transaksi Tersimpan Pending'),
          automaticallyImplyLeading: modeCetakUlang,
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: FutureBuilder<void>(
              future: _pastikanProfilToko(),
              builder: (context, _) {
                final lebarPreview = PengaturanStruk.instance.lebarPreviewPx;
                return ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: lebarPreview),
                  child: Column(
                    children: [
                      _StatusTransaksi(
                        status: statusSinkron,
                        pesanError: pesanError,
                      ),
                      const SizedBox(height: 14),
                      _TombolStruk(
                        onCetak: () => _cetakStruk(context),
                        onCetakDapur: () => _cetakTiketDapur(context),
                        menungguAngkaServer: menungguAngkaServer,
                        tampilkanTransaksiBaru: !modeCetakUlang,
                        tampilkanBukaLaci: !modeCetakUlang,
                        onTransaksiBaru: () {
                          aktifkanTabKasirEBisnis(context);
                          final nav = Navigator.of(context);
                          if (nav.canPop()) {
                            nav.popUntil((route) => route.isFirst);
                            return;
                          }
                          nav.pushReplacement(
                            MaterialPageRoute(
                                builder: (_) => const KasirScreen()),
                          );
                        },
                        // Alur pembayaran dari Pesanan membuka Kasir sebagai
                        // route sementara, lalu menggantinya dengan layar struk.
                        // Pop dari sini mengembalikan kasir ke daftar Pesanan.
                        //
                        // maybePop() DIAM TANPA PESAN bila tidak ada route di
                        // bawahnya -- tombolnya terlihat aktif tapi tidak
                        // melakukan apa pun (laporan kasir 21-08-2026). Karena
                        // itu selalu disediakan tujuan cadangan: kembali ke
                        // Kasir, sama spt tombol Transaksi Baru.
                        onKembali: () => _kembaliDariStruk(context),
                      ),
                      const SizedBox(height: 16),
                      if (catatanKoreksi != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.orange),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.info_outline,
                                  color: Colors.orange, size: 20),
                              const SizedBox(width: 8),
                              Expanded(child: Text(catatanKoreksi!)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      _StrukPreview(
                        kode: kode,
                        waktu: waktu,
                        item: item,
                        total: total,
                        pajak: pajak,
                        metode: metode,
                        pembayaran: _pembayaranEfektif,
                        tersinkron: statusSinkron == 'SYNCED',
                        subtotal: _subtotal,
                        totalDiskon: _totalDiskonCetak,
                        diskonFaktur: diskonFaktur,
                        totalCashback: _totalCashbackItem,
                        jumlahItem: _jumlahItem,
                        kasir: _labelKasir(),
                        pelanggan: _labelPelanggan(),
                        kodeBordir: kodeBordir,
                        uangDiterima: _uangDiterimaTampil,
                        kembalian: _kembalianTampil,
                        saldo: saldo,
                        statusLabel: statusLabel,
                        jenisDokumen: jenisDokumen,
                        nomorAntrian: nomorAntrian,
                        catatanPesanan: catatanPesanan,
                        jenisKonsumsi: jenisKonsumsi,
                        tanpaHarga: _sembunyikanHarga,
                        formatUang: _formatUang,
                        formatAngka: (v) => _formatAngka.format(v),
                        formatQty: _formatQty,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Mengambil angka OTORITATIF milik server sebelum struk sempat dicetak.
///
/// Latar belakang: checkout POS bersifat local-first -- struk dibuka segera
/// setelah transaksi tersimpan di SQLite, TANPA menunggu balasan server. Server
/// sendiri selalu menghitung ulang promo saat menyimpan dan tidak menganggap
/// nilai kiriman kasir sebagai kebenaran, sehingga total tercatat bisa berbeda
/// dari total yang tampil di keranjang (mis. `diskon_evaluasi` gagal karena
/// jaringan, lalu server menerapkan diskon yang tidak sempat terlihat kasir).
/// Sebelum ini selisih tersebut hilang diam-diam: struk kertas menyebut satu
/// angka, laporan menyebut angka lain, dan laci kas tidak pernah cocok.
///
/// Widget ini menunggu SEBENTAR ([_batasTunggu]) sampai outbox menyimpan
/// balasan server, lalu merender ulang struk memakai angka itu. Bila balasannya
/// belum datang (offline), struk tetap tampil apa adanya seperti dulu -- menjual
/// saat jaringan mati tidak boleh terhambat.
class _KoreksiAngkaServer extends StatefulWidget {
  final StrukScreen asli;

  const _KoreksiAngkaServer({required this.asli});

  @override
  State<_KoreksiAngkaServer> createState() => _KoreksiAngkaServerState();
}

class _KoreksiAngkaServerState extends State<_KoreksiAngkaServer> {
  /// Selama ini struk tetap tampil normal; hanya tombol cetak yang menahan.
  static const _batasTunggu = Duration(seconds: 8);

  Timer? _timer;
  bool _memeriksa = false;
  bool _selesai = false;
  DateTime? _mulai;
  double? _totalServer;
  double? _totalDiskonServer;
  double? _saldoServer;
  String? _kodeRekonsiliasiServer;

  @override
  void initState() {
    super.initState();
    if (widget.asli.tersinkron) {
      // Sudah tersinkron sejak awal (mis. dibuka dari riwayat): tidak ada yang
      // perlu ditunggu.
      _selesai = true;
      return;
    }
    _mulai = DateTime.now();
    _periksa();
    _timer =
        Timer.periodic(const Duration(milliseconds: 500), (_) => _periksa());
  }

  Future<void> _periksa() async {
    if (_memeriksa || !mounted || _selesai) return;
    _memeriksa = true;
    try {
      final row =
          await CoreDb.instance.transaksiLokalDenganKode(widget.asli.kode);
      final mentah = '${row?['hasil_server_json'] ?? ''}'.trim();
      if (mentah.isNotEmpty) {
        final peta = jsonDecode(mentah);
        if (peta is Map) {
          final t = (peta['total'] as num?)?.toDouble();
          final d = (peta['totalDiskon'] as num?)?.toDouble();
          final kodeBaru = '${peta['kodeNotaDirekonsiliasi'] ?? ''}'.trim();
          // Saat pengakuan server tiba, sekalian sampaikan peringatannya. Kasir
          // masih berdiri di depan layar struk -- ini kesempatan terakhir
          // menyampaikannya kepada orang yang benar-benar bisa menindaklanjuti.
          //
          // Outbox sudah meratakannya jadi daftar kalimat, jadi di sini tinggal
          // digabung; bentuk lama (satu string) tetap diterima demi baris outbox
          // yang tersimpan sebelum pembaruan ini.
          final peringatan = peta['peringatanTransaksi'];
          final catatan = peringatan is List
              ? peringatan
                  .map((e) => '$e'.trim())
                  .where((e) => e.isNotEmpty)
                  .join(' ')
              : '${peta['peringatanStok'] ?? ''}'.trim();
          if (mounted) {
            setState(() {
              _totalServer = t;
              _totalDiskonServer = d;
              if (kodeBaru.isNotEmpty) {
                _kodeRekonsiliasiServer = kodeBaru;
              }
              _saldoServer =
                  StrukScreen.saldoDariSumber(Map<String, dynamic>.from(peta));
              _selesai = true;
            });
            if (catatan.isNotEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(catatan),
                backgroundColor: Colors.orange.shade800,
                duration: const Duration(seconds: 10),
              ));
            }
          }
          _hentikan();
          return;
        }
      }
      final mulai = _mulai;
      if (mulai != null && DateTime.now().difference(mulai) >= _batasTunggu) {
        // Kemungkinan besar offline. Lanjutkan dengan angka lokal; outbox tetap
        // mengirim di background dan laporan nanti memakai angka server.
        if (mounted) setState(() => _selesai = true);
        _hentikan();
      }
    } catch (_) {
      // Kegagalan membaca baris lokal tidak boleh menghalangi struk tampil.
      if (mounted) setState(() => _selesai = true);
      _hentikan();
    } finally {
      _memeriksa = false;
    }
  }

  void _hentikan() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _hentikan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asli = widget.asli;
    final totalServer = _totalServer;
    if (totalServer == null) {
      return asli.salin(
        kode: _kodeRekonsiliasiServer ?? asli.kode,
        koreksiSudahDiterapkan: true,
        menungguAngkaServer: !_selesai,
        saldo: _saldoServer,
      );
    }
    // Lonjakan anomali: bila total server melonjak naik melebihi belanjaan asli kasir
    // (> Rp500 di atas total asli), ini indikasi kuat balasan server salah sasaran
    // akibat bentrok nomor nota dengan transaksi orang lain di masa lalu.
    // Total fisik belanjaan pelanggan tidak boleh digelembungkan.
    final lonjakanAnomali = totalServer > (asli.total + 500);
    final totalEfektif = lonjakanAnomali ? asli.total : totalServer;
    final totalDiskonEfektif = lonjakanAnomali ? null : _totalDiskonServer;

    // Pembanding 1 rupiah: beda di bawah itu hanya pembulatan, bukan selisih
    // yang perlu diberitahukan ke kasir.
    final berbeda = (totalEfektif - asli.total).abs() >= 1;
    // Angka server sudah diterima; itu berarti transaksinya SUDAH tersimpan di
    // server. Struk yang dicetak sejak titik ini tidak boleh lagi berkata
    // "tersimpan offline dan akan disinkronkan otomatis" -- pembeli menerima
    // kertas yang menyebut keadaan yang sudah tidak berlaku.
    final pembayaranTunai = StrukScreen.pembayaranTunaiSetelahKoreksiServer(
      totalSebelum: asli.total,
      totalServer: totalEfektif,
      uangDiterima: asli.uangDiterima,
      kembalian: asli.kembalian,
    );
    return asli.salin(
      kode: _kodeRekonsiliasiServer ?? asli.kode,
      koreksiSudahDiterapkan: true,
      tersinkron: true,
      total: totalEfektif,
      totalDiskonOverride: totalDiskonEfektif,
      uangDiterima: pembayaranTunai.uangDiterima,
      kembalian: pembayaranTunai.kembalian,
      saldo: _saldoServer,
      catatanKoreksi: lonjakanAnomali
          ? 'Nomor nota disesuaikan server; total struk dipertahankan ${_rupiah(asli.total)} sesuai belanjaan fisik.'
          : (berbeda
              ? 'Total disesuaikan server dari ${_rupiah(asli.total)} menjadi'
                  ' ${_rupiah(totalEfektif)}'
                  '${(_totalDiskonServer ?? 0) > 0 ? ' karena diskon ${_rupiah(_totalDiskonServer!)} baru diterapkan' : ''}.'
                  ' Pastikan pembayaran pelanggan mengikuti angka ini.'
              : null),
    );
  }

  static String _rupiah(double v) =>
      'Rp ${NumberFormat('#,##0', 'id_ID').format(v)}';
}

typedef _StatusSinkronBuilder = Widget Function(
    BuildContext context, String status, String? pesanError);

/// Memantau baris outbox transaksi yang sedang ditampilkan. Poll ringan hanya
/// hidup selama layar struk terbuka dan berhenti segera setelah server memberi
/// pengakuan. Dengan demikian kasir melihat perubahan status tanpa muat ulang,
/// sedangkan proses pengiriman tetap dimiliki service background 10-menitan.
class _StatusSinkronisasiLive extends StatefulWidget {
  final String kode;
  final bool tersinkronAwal;
  final _StatusSinkronBuilder builder;

  const _StatusSinkronisasiLive({
    required this.kode,
    required this.tersinkronAwal,
    required this.builder,
  });

  @override
  State<_StatusSinkronisasiLive> createState() =>
      _StatusSinkronisasiLiveState();
}

class _StatusSinkronisasiLiveState extends State<_StatusSinkronisasiLive> {
  Timer? _timer;
  late String _status;
  String? _pesanError;
  bool _memeriksa = false;

  @override
  void initState() {
    super.initState();
    _status = widget.tersinkronAwal ? 'SYNCED' : 'PENDING';
    if (_status != 'SYNCED') {
      TransaksiOutboxService.instance.kirimDiBackground();
      _periksa();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _periksa());
    }
  }

  Future<void> _periksa() async {
    if (_memeriksa || !mounted) return;
    _memeriksa = true;
    try {
      final row = await CoreDb.instance.transaksiLokalDenganKode(widget.kode);
      if (!mounted || row == null) return;
      final statusBaru = '${row['status'] ?? 'PENDING'}'.toUpperCase();
      final errorBaru = '${row['pesan_error'] ?? ''}'.trim();
      if (statusBaru != _status || errorBaru != (_pesanError ?? '')) {
        setState(() {
          _status = statusBaru;
          _pesanError = errorBaru.isEmpty ? null : errorBaru;
        });
      }
      if (statusBaru == 'SYNCED') {
        _timer?.cancel();
        _timer = null;
      }
    } finally {
      _memeriksa = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _status, _pesanError);
}

class _StatusTransaksi extends StatelessWidget {
  final String status;
  final String? pesanError;

  const _StatusTransaksi({required this.status, this.pesanError});

  @override
  Widget build(BuildContext context) {
    final tersinkron = status == 'SYNCED';
    final gagal = status == 'GAGAL';
    final warna = tersinkron
        ? AppColors.success
        : gagal
            ? AppColors.danger
            : AppColors.warning;
    final judul = tersinkron
        ? 'Tersimpan di Server & Cadangan Lokal Aktif'
        : gagal
            ? 'Perlu Ditinjau Sebelum Dikirim Ulang'
            : 'Tersimpan Lokal · Menunggu Sinkronisasi';
    final keterangan = tersinkron
        ? 'Server telah mengakui transaksi. POS kasir lain di toko yang sama akan mengambil salinan lokal secara otomatis.'
        : gagal
            ? (pesanError == null
                ? 'Transaksi tetap aman di lokal, tetapi server menolak pengiriman.'
                : 'Transaksi tetap aman di lokal. $pesanError')
            : 'Pengiriman berjalan otomatis saat online. Jika belum berhasil, sistem mencoba kembali sesuai jadwal.';
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 550),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: animation, child: child),
      ),
      child: Container(
        key: ValueKey(status),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.latarLembut(warna),
          border: Border.all(color: warna.withValues(alpha: 0.24)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
                tersinkron
                    ? Icons.cloud_done_rounded
                    : gagal
                        ? Icons.error_outline_rounded
                        : Icons.cloud_sync_rounded,
                color: warna),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(judul,
                      style: TextStyle(
                        color: warna,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      )),
                  const SizedBox(height: 2),
                  Text(keterangan,
                      style: TextStyle(
                        color: warna.withValues(alpha: 0.88),
                        fontSize: 11,
                      )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StrukPreview extends StatelessWidget {
  final String kode;
  final String waktu;
  final List<Map<String, dynamic>> item;
  final double total;
  final double pajak;
  final String metode;
  final List<Map<String, dynamic>> pembayaran;
  final bool tersinkron;
  final double subtotal;
  final double totalDiskon;
  final double diskonFaktur;
  final double totalCashback;
  final int jumlahItem;
  final String kasir;
  final String pelanggan;
  final String? kodeBordir;
  final double? uangDiterima;
  final double? kembalian;
  final double? saldo;
  final String? statusLabel;
  final String? jenisDokumen;
  final String? nomorAntrian;
  final String? catatanPesanan;
  final String? jenisKonsumsi;
  final bool tanpaHarga;
  final String Function(num nilai) formatUang;
  final String Function(num nilai) formatAngka;
  final String Function(num nilai) formatQty;

  const _StrukPreview({
    required this.kode,
    required this.waktu,
    required this.item,
    required this.total,
    required this.pajak,
    required this.metode,
    required this.pembayaran,
    required this.tersinkron,
    required this.subtotal,
    required this.totalDiskon,
    required this.diskonFaktur,
    required this.totalCashback,
    required this.jumlahItem,
    required this.kasir,
    required this.pelanggan,
    this.kodeBordir,
    required this.uangDiterima,
    required this.kembalian,
    required this.saldo,
    required this.statusLabel,
    this.jenisDokumen,
    this.nomorAntrian,
    this.catatanPesanan,
    this.jenisKonsumsi,
    this.tanpaHarga = false,
    required this.formatUang,
    required this.formatAngka,
    required this.formatQty,
  });

  List<Widget> _pembayaranPreview() {
    if (pembayaran.isEmpty) {
      return [_TotalStruk(label: 'Metode', value: metode)];
    }
    if (pembayaran.length == 1) {
      return [
        _TotalStruk(label: 'Metode', value: '${pembayaran.first['nama']}')
      ];
    }
    return [
      _TotalStruk(label: 'Metode', value: 'Split (${pembayaran.length})'),
      ...pembayaran.map((p) {
        final nominal = p['nominal'];
        return _TotalStruk(
          label: '  ${p['nama']}',
          value: nominal is num ? formatUang(nominal) : '-',
        );
      }),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final sf = PengaturanStruk.instance.skalaFontVisual;
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(sf),
      ),
      child: Card(
        elevation: 5,
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 20, 14, 20),
          child: DefaultTextStyle(
            style: const TextStyle(
              color: Color(0xFF1F2937),
              fontSize: 13,
              height: 1.15,
            ),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (Sesi.instance.cetakLogoStruk) ...const [
                _LogoToko(),
                SizedBox(height: 12),
              ],
              Text(
                Sesi.instance.tokoNama.isEmpty
                    ? 'Nama Toko'
                    : Sesi.instance.tokoNama,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Colors.black,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                Sesi.instance.tokoAlamat.isEmpty
                    ? 'Alamat toko'
                    : Sesi.instance.tokoAlamat,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11),
              ),
              if (Sesi.instance.tokoTelp.isNotEmpty)
                Text(
                  Sesi.instance.tokoTelp,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                ),
              if (jenisDokumen != null && jenisDokumen!.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    jenisDokumen!.trim().toUpperCase(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                ),
              const _GarisStruk(),
              _InfoStruk(label: 'No', value: kode),
              if (nomorAntrian != null && nomorAntrian!.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    'ANTRIAN ${nomorAntrian!.trim()}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.black,
                    ),
                  ),
                ),
              _InfoStruk(label: 'Tanggal', value: waktu),
              _InfoStruk(label: 'Kasir', value: kasir),
              _InfoStruk(label: 'Pelanggan', value: pelanggan),
              if (kodeBordir != null &&
                  kodeBordir!.trim().isNotEmpty &&
                  kodeBordir!.trim() != '-')
                _InfoStruk(label: 'Kode Bordir', value: kodeBordir!.trim()),
              if (statusLabel != null && statusLabel!.trim().isNotEmpty)
                _InfoStruk(label: 'Status', value: statusLabel!.trim()),
              if (jenisKonsumsi != null &&
                  jenisKonsumsi!.trim().isNotEmpty &&
                  jenisKonsumsi != 'NORMAL')
                _InfoStruk(
                  label: 'Mode',
                  value: StrukScreen.labelModeTransaksi(jenisKonsumsi),
                ),
              if (catatanPesanan != null && catatanPesanan!.trim().isNotEmpty)
                _InfoStruk(label: 'Catatan', value: catatanPesanan!.trim()),
              const _GarisStruk(),
              if (tanpaHarga)
                ...item.map(
                  (i) => Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${i['nama']}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${formatQty((i['qty'] as num))}x',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ...item.map(
                  (i) => _ItemStruk(
                    nama: '${i['nama']}',
                    qty: formatQty((i['qty'] as num)),
                    harga: '@${formatAngka(i['harga'] as num)}',
                    subtotal: formatUang(
                      (i['harga'] as num) * (i['qty'] as num),
                    ),
                    diskon: (i['diskon'] as num?)?.toDouble() ?? 0,
                    cashback: (i['cashback'] as num?)?.toDouble() ?? 0,
                    formatUang: formatUang,
                  ),
                ),
              const _GarisStruk(),
              if (tanpaHarga)
                _TotalStruk(
                  label: 'Total Pakaian',
                  value: '$jumlahItem potong',
                  emphasized: true,
                )
              else ...[
                Text('$jumlahItem item'),
                const SizedBox(height: 8),
                _TotalStruk(label: 'Subtotal', value: formatUang(subtotal)),
                if (totalDiskon > 0)
                  _TotalStruk(
                      label: 'Diskon', value: '-${formatUang(totalDiskon)}'),
                if (diskonFaktur > 0)
                  _TotalStruk(
                      label: 'Potongan Faktur',
                      value: '-${formatUang(diskonFaktur)}'),
                if (pajak > 0)
                  _TotalStruk(label: 'Pajak', value: formatUang(pajak)),
                _TotalStruk(
                  label: 'Grand Total',
                  value: formatUang(total),
                  emphasized: true,
                ),
                if (totalCashback > 0)
                  _TotalStruk(
                      label: 'Cashback',
                      value: '+${formatUang(totalCashback)}'),
                if (uangDiterima != null)
                  _TotalStruk(
                      label: 'Dibayar', value: formatUang(uangDiterima!)),
                if (kembalian != null)
                  _TotalStruk(label: 'Kembali', value: formatUang(kembalian!)),
                ..._pembayaranPreview(),
                if (saldo != null)
                  _TotalStruk(label: 'Saldo', value: formatUang(saldo!)),
              ],
              const _GarisStruk(),
              Text(
                Sesi.instance.pesanTerimaKasih.isEmpty
                    ? 'Ucapan Terima kasih yang sudah ada'
                    : Sesi.instance.pesanTerimaKasih,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
              if (!tersinkron) ...[
                const SizedBox(height: 6),
                const Text(
                  'Transaksi tersimpan offline dan akan disinkronkan otomatis.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: AppColors.warning),
                ),
              ],
              const SizedBox(height: 12),
              if (Sesi.instance.cetakLogoStruk)
                _BarcodeStruk(data: kode)
              else
                Text(kode,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _LogoToko extends StatelessWidget {
  const _LogoToko();

  @override
  Widget build(BuildContext context) {
    final path = PengaturanStruk.instance.logoPath;
    final landscape = PengaturanStruk.instance.logoLandscape;
    final skala = PengaturanStruk.instance.logoSkala.clamp(0.8, 1.8);
    final lebar = (landscape ? 170.0 : 78.0) * skala;
    final tinggi = (landscape ? 78.0 : 78.0) * skala;
    if (path != null) {
      return Center(
        child: SizedBox(
          width: lebar,
          height: tinggi,
          child: Image.file(File(path), fit: BoxFit.contain),
        ),
      );
    }
    if (AppVariant.logoAsset.isNotEmpty) {
      return Center(
        child: SizedBox(
          width: lebar,
          height: tinggi,
          child: Image.asset(AppVariant.logoAsset, fit: BoxFit.contain),
        ),
      );
    }
    return Center(
      child: Container(
        width: 70,
        height: 70,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFF4A78D0),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF1E3A5F), width: 1.2),
        ),
        child: const Text(
          'LOGO',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 11,
          ),
        ),
      ),
    );
  }
}

class _BarcodeStruk extends StatelessWidget {
  final String data;

  const _BarcodeStruk({required this.data});

  @override
  Widget build(BuildContext context) {
    final nilai = data.trim();
    if (nilai.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        SizedBox(
          width: 220,
          height: 46,
          child: CustomPaint(
            painter: _BarcodePainter(nilai),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          nilai,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 10,
            color: Colors.black,
            letterSpacing: 0,
          ),
        ),
      ],
    );
  }
}

class _BarcodePainter extends CustomPainter {
  final String data;

  const _BarcodePainter(this.data);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;
    try {
      final barcode = bc.Barcode.code128();
      final elements = barcode.make(
        data,
        width: size.width,
        height: size.height,
        drawText: false,
      );
      for (final element in elements) {
        if (element is bc.BarcodeBar && element.black) {
          canvas.drawRect(
            Rect.fromLTWH(
              element.left,
              element.top,
              element.width,
              element.height,
            ),
            paint,
          );
        }
      }
    } catch (_) {
      final textPainter = TextPainter(
        text: const TextSpan(
          text: 'BARCODE',
          style: TextStyle(color: Colors.black, fontSize: 12),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: size.width);
      textPainter.paint(
        canvas,
        Offset(
          (size.width - textPainter.width) / 2,
          (size.height - textPainter.height) / 2,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarcodePainter oldDelegate) {
    return oldDelegate.data != data;
  }
}

class _GarisStruk extends StatelessWidget {
  const _GarisStruk();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 12),
      child: Divider(
        height: 1,
        thickness: 1,
        color: Colors.black54,
      ),
    );
  }
}

class _InfoStruk extends StatelessWidget {
  final String label;
  final String value;

  const _InfoStruk({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 68, child: Text(label, softWrap: false)),
          const Text(':'),
          const SizedBox(width: 6),
          Expanded(child: Text(value.isEmpty ? '-' : value)),
        ],
      ),
    );
  }
}

class _ItemStruk extends StatelessWidget {
  final String nama;
  final String qty;
  final String harga;
  final String subtotal;
  final double diskon;
  final double cashback;
  final String Function(num nilai) formatUang;

  const _ItemStruk({
    required this.nama,
    required this.qty,
    required this.harga,
    required this.subtotal,
    required this.diskon,
    required this.cashback,
    required this.formatUang,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            nama,
            style: const TextStyle(fontWeight: FontWeight.w700),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Text('${qty}x'),
              const SizedBox(width: 10),
              Text(harga),
              const Spacer(),
              Text(
                subtotal,
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
            ],
          ),
          if (diskon > 0)
            Text('Diskon -${formatUang(diskon)}',
                style: const TextStyle(fontSize: 11)),
          if (cashback > 0)
            Text('Cashback +${formatUang(cashback)}',
                style: const TextStyle(fontSize: 11, color: AppColors.success)),
        ],
      ),
    );
  }
}

class _TotalStruk extends StatelessWidget {
  final String label;
  final String value;
  final bool emphasized;

  const _TotalStruk({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: emphasized ? FontWeight.w900 : FontWeight.w500,
      fontSize: emphasized ? 20 : 13,
      color: Colors.black,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$label :',
              textAlign: TextAlign.right,
              style: style,
            ),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 105,
            child: Text(value, textAlign: TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }
}

/// Tujuan tombol "Kembali ke Halaman Sebelumnya" pada layar struk.
///
/// Mengembalikan ke halaman sebelumnya bila ada; bila layar struk adalah satu-
/// satunya route (mis. dibuka lewat pushReplacement dari route pertama), pindah
/// ke Kasir supaya tombol tidak pernah menjadi jalan buntu.
void _kembaliDariStruk(BuildContext context) {
  final nav = Navigator.of(context);
  if (nav.canPop()) {
    nav.pop();
    return;
  }
  aktifkanTabKasirEBisnis(context);
  nav.pushReplacement(MaterialPageRoute(builder: (_) => const KasirScreen()));
}

class _TombolStruk extends StatelessWidget {
  final VoidCallback onCetak;
  final VoidCallback onCetakDapur;
  final VoidCallback onTransaksiBaru;
  final VoidCallback? onKembali;
  final bool tampilkanTransaksiBaru;
  final bool tampilkanBukaLaci;

  /// True selama angka otoritatif server belum tiba. Tombol cetak ditahan
  /// sebentar supaya kasir tidak mencetak angka yang sedetik kemudian direvisi
  /// server -- itulah yang membuat struk kertas dan laporan pernah berselisih.
  final bool menungguAngkaServer;

  const _TombolStruk({
    required this.onCetak,
    required this.onCetakDapur,
    this.menungguAngkaServer = false,
    required this.onTransaksiBaru,
    this.onKembali,
    this.tampilkanTransaksiBaru = true,
    this.tampilkanBukaLaci = true,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: menungguAngkaServer ? null : onCetak,
                icon: menungguAngkaServer
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.print_outlined, size: 18),
                label: Text(menungguAngkaServer
                    ? 'Menyamakan dengan server...'
                    : 'Cetak Struk'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            if (tampilkanBukaLaci &&
                defaultTargetPlatform == TargetPlatform.windows) ...[
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await PengaturanLaci.instance.muat();
                      await bukaLaciKasir(
                        pinAlternatif: PengaturanLaci.instance.pinAlternatif,
                        namaPrinter: PengaturanLaci.instance.namaPrinter,
                      );
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Gagal membuka laci: $e')),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.point_of_sale, size: 18),
                  label: const Text('Buka Laci'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: menungguAngkaServer ? null : onCetakDapur,
          icon: const Icon(Icons.restaurant_outlined, size: 18),
          label: const Text('Cetak Tiket Dapur'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
        const SizedBox(height: 10),
        if (tampilkanTransaksiBaru) ...[
          ElevatedButton(
            onPressed: onTransaksiBaru,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A5F),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: const Text('Transaksi Baru'),
          ),
          const SizedBox(height: 8),
        ],
        if (onKembali != null || !tampilkanTransaksiBaru)
          OutlinedButton.icon(
            onPressed: onKembali ?? () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_outlined, size: 18),
            label: const Text('Kembali ke Halaman Sebelumnya'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
      ],
    );
  }
}
