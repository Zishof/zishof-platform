import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pengaturan struk lokal per perangkat.
///
/// Logo disalin ke folder data aplikasi supaya tetap tersedia walau file asli
/// dari flashdisk/folder unduhan dipindahkan. Jika kosong, struk memakai logo
/// default aplikasi sesuai build variant.
class PengaturanStruk {
  PengaturanStruk._();
  static final PengaturanStruk instance = PengaturanStruk._();

  static const _kunciLogoPath = 'struk_logo_path';
  static const _kunciLogoMode = 'struk_logo_mode';
  static const _kunciLogoSkala = 'struk_logo_skala';
  static const _kunciLebarKertasMm = 'struk_lebar_kertas_mm';
  static const _kunciUkuranFont = 'struk_ukuran_font';
  static const _kunciPriceTagLogoPath = 'price_tag_logo_path';
  static const _kunciPriceTagMarginKotakMm = 'price_tag_margin_kotak_mm';
  static const List<double> opsiLebarKertasMm = [58, 72, 76, 80];
  static const List<String> opsiUkuranFont = ['kecil', 'normal', 'besar'];

  String? _logoPath;
  String? _priceTagLogoPath;
  String _logoMode = 'persegi';
  double _logoSkala = 1;
  double _lebarKertasMm = 58;
  String _ukuranFont = 'normal';
  double _priceTagMarginKotakMm = 2;

  String? get logoPath {
    final path = _logoPath?.trim();
    if (path == null || path.isEmpty) return null;
    return File(path).existsSync() ? path : null;
  }

  String? get priceTagLogoPath {
    final path = _priceTagLogoPath?.trim();
    if (path == null || path.isEmpty) return null;
    return File(path).existsSync() ? path : null;
  }

  String get logoMode => _logoMode;
  bool get logoLandscape => _logoMode == 'landscape';
  double get logoSkala => _logoSkala;
  double get lebarKertasMm => _lebarKertasMm;
  String get ukuranFont => _ukuranFont;
  double get priceTagMarginKotakMm => _priceTagMarginKotakMm;
  double get lebarKontenMm => (_lebarKertasMm - 6).clamp(46, 90).toDouble();
  double get lebarPreviewPx =>
      (_lebarKertasMm * 5.2).clamp(300, 460).toDouble();

  /// Skala proporsional untuk dokumen PDF dan pratinjau struk di layar.
  double get skalaFontVisual => skalaFontUntuk(_ukuranFont);

  static double skalaFontUntuk(String? ukuran) {
    switch (_normalisasiUkuranFont(ukuran)) {
      case 'kecil':
        return 0.84;
      case 'besar':
        return 1.15;
      default:
        return 1.0;
    }
  }

  /// Jumlah karakter per baris ESC/POS sesuai lebar kertas & ukuran font.
  ///
  /// - `normal` (Font A 12x24 lebar 1x, standar seperti KantinQu):
  ///   58 mm = 32 kolom, 72/76/80 mm = 42 kolom.
  /// - `kecil` (Font B 9x17 ramping lebar 1x):
  ///   58 mm = 42 kolom, 72/76/80 mm = 56 kolom.
  /// - `besar` (Font A tinggi 2x lebar 1x):
  ///   tetap 32 / 42 kolom agar kolom harga kanan tidak patah baris.
  int jumlahKolomEscPos({double? lebarMm, String? ukuran}) =>
      hitungKolomEscPos(
        lebarKertasMm: lebarMm ?? _lebarKertasMm,
        ukuranFont: ukuran ?? _ukuranFont,
      );

  static int hitungKolomEscPos({
    required double lebarKertasMm,
    String? ukuranFont,
  }) {
    final font = _normalisasiUkuranFont(ukuranFont);
    if (font == 'kecil') {
      return lebarKertasMm <= 58 ? 42 : 56;
    }
    return lebarKertasMm <= 58 ? 32 : 42;
  }

  /// Rangkaian byte inisialisasi ESC/POS yang secara eksplisit me-reset mode
  /// Double-Width, mode Kanji/multi-byte 24x24, dan spasi ekstra yang sering
  /// tersimpan di NVRAM printer thermal 58mm (penyebab huruf struk tercetak
  /// 2x terlalu besar / patah 16 karakter per baris walaupun sudah `ESC @`).
  static List<int> bytesInitFontEscPos({
    String? ukuranFont,
    bool modeDotMatrixTanpaLogo = false,
  }) {
    final font = _normalisasiUkuranFont(ukuranFont);
    if (modeDotMatrixTanpaLogo) {
      // Printer dot-matrix (ESC/P / LX-310 / TM-U220): hindari GS ! dan FS .
      // yang tidak dikenal sebagian firmware pita; cukup ESC @, DC4 (batal
      // double-width), CP437, spasi 0, dan pemilihan pitch Font A / Condensed.
      return <int>[
        0x1B, 0x40, // ESC @ : init printer
        0x14, // DC4 : batalkan one-line double-width
        0x1B, 0x57, 0x00, // ESC W 0 : batalkan continuous double-width
        0x1B, 0x74, 0x00, // ESC t 0 : code page CP437
        0x1B, 0x20, 0x00, // ESC SP 0 : spasi antar-karakter 0 dot
        ...bytesPilihModeFontEscPos(
          ukuranFont: font,
          bold: false,
          modeDotMatrixTanpaLogo: true,
        ),
      ];
    }
    return <int>[
      0x1B, 0x40, // ESC @ : init printer
      0x14, // DC4 : batalkan line double-width
      0x1C, 0x2E, // FS . : keluar dari Chinese/Kanji multi-byte 24x24 mode!
      0x1B, 0x74, 0x00, // ESC t 0 : code page CP437
      0x1B, 0x20, 0x00, // ESC SP 0 : reset spasi kanan karakter ke 0 dot
      ...bytesPilihModeFontEscPos(
        ukuranFont: font,
        bold: false,
        modeDotMatrixTanpaLogo: false,
      ),
    ];
  }

  /// Byte pengunci mode font & ketebalan (`ESC !`, `ESC M`, `GS !`, `ESC E`)
  /// agar setiap perpindahan bold/normal tidak pernah kembali ke Double-Width
  /// bawaan NVRAM printer.
  static List<int> bytesPilihModeFontEscPos({
    String? ukuranFont,
    bool bold = false,
    bool modeDotMatrixTanpaLogo = false,
  }) {
    final font = _normalisasiUkuranFont(ukuranFont);
    final isKecil = font == 'kecil';
    final isBesar = font == 'besar';
    // Bit ESC ! (0x1B 0x21 n):
    // bit 0 (0x01) = Font B (9x17 kecil), 0 = Font A (12x24 normal)
    // bit 3 (0x08) = Emphasized (bold)
    // bit 4 (0x10) = Double-height (dipakai untuk mode 'besar' tanpa memperlebar)
    // bit 5 (0x20) = Double-width -> SELALU 0 agar tidak pernah melebar 16 kolom!
    final escBang = (isKecil ? 0x01 : 0x00) |
        (bold ? 0x08 : 0x00) |
        (isBesar ? 0x10 : 0x00);
    if (modeDotMatrixTanpaLogo) {
      return <int>[
        0x1B, 0x21, escBang,
        0x1B, 0x4D, isKecil ? 0x01 : 0x00,
        0x1B, 0x45, bold ? 0x01 : 0x00,
      ];
    }
    // GS ! (0x1D 0x21 n): high nibble = width-1 (selalu 0 = 1x width),
    // low nibble = height-1 (0x01 = 2x height saat 'besar', 0x00 = 1x normal).
    final gsBang = isBesar ? 0x01 : 0x00;
    return <int>[
      0x1B, 0x21, escBang,
      0x1B, 0x4D, isKecil ? 0x01 : 0x00,
      0x1D, 0x21, gsBang,
      0x1B, 0x45, bold ? 0x01 : 0x00,
    ];
  }

  static String labelUkuranFont(String nilai) {
    switch (_normalisasiUkuranFont(nilai)) {
      case 'kecil':
        return 'Kecil / Ramping (Font B — 42 kolom di kertas 58mm)';
      case 'besar':
        return 'Besar (Tinggi 2x — 32 kolom di kertas 58mm)';
      default:
        return 'Normal / Standar seperti KantinQu (Font A — 32 kolom di 58mm)';
    }
  }

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    _logoPath = sp.getString(_kunciLogoPath);
    _priceTagLogoPath = sp.getString(_kunciPriceTagLogoPath);
    _logoMode =
        sp.getString(_kunciLogoMode) == 'landscape' ? 'landscape' : 'persegi';
    _logoSkala = (sp.getDouble(_kunciLogoSkala) ?? 1).clamp(0.8, 1.8);
    _lebarKertasMm = _normalisasiLebarKertas(
      sp.getDouble(_kunciLebarKertasMm) ?? 58,
    );
    _ukuranFont = _normalisasiUkuranFont(sp.getString(_kunciUkuranFont));
    _priceTagMarginKotakMm = _normalisasiMarginPriceTag(
      sp.getDouble(_kunciPriceTagMarginKotakMm) ?? 2,
    );
  }

  Future<String?> pilihDanSimpanLogo() async {
    final path = await _pilihDanSimpanLogoLokal(
      subfolder: 'struk',
      namaFile: 'logo_struk',
    );
    if (path == null) return null;
    _logoPath = path;
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunciLogoPath, path);
    return path;
  }

  Future<void> hapusLogo() async {
    final path = _logoPath;
    _logoPath = null;
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kunciLogoPath);
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  Future<String?> pilihDanSimpanLogoPriceTag() async {
    final path = await _pilihDanSimpanLogoLokal(
      subfolder: 'price_tag',
      namaFile: 'logo_price_tag',
    );
    if (path == null) return null;
    _priceTagLogoPath = path;
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunciPriceTagLogoPath, path);
    return path;
  }

  Future<void> hapusLogoPriceTag() async {
    final path = _priceTagLogoPath;
    _priceTagLogoPath = null;
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kunciPriceTagLogoPath);
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  Future<String?> _pilihDanSimpanLogoLokal({
    required String subfolder,
    required String namaFile,
  }) async {
    final hasil = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg'],
      withData: false,
    );
    final pathAsal = hasil?.files.single.path;
    if (pathAsal == null || pathAsal.trim().isEmpty) return null;

    final sumber = File(pathAsal);
    if (!await sumber.exists()) return null;

    final dir = await getApplicationSupportDirectory();
    final targetDir = Directory(p.join(dir.path, subfolder));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final ext = p.extension(pathAsal).toLowerCase();
    final targetPath = p.join(targetDir.path, '$namaFile$ext');
    final target = await sumber.copy(targetPath);
    return target.path;
  }

  Future<void> simpanTampilanLogo({
    required String mode,
    required double skala,
  }) async {
    _logoMode = mode == 'landscape' ? 'landscape' : 'persegi';
    _logoSkala = skala.clamp(0.8, 1.8);
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunciLogoMode, _logoMode);
    await sp.setDouble(_kunciLogoSkala, _logoSkala);
  }

  Future<void> simpanLebarKertas(double lebarMm) async {
    _lebarKertasMm = _normalisasiLebarKertas(lebarMm);
    final sp = await SharedPreferences.getInstance();
    await sp.setDouble(_kunciLebarKertasMm, _lebarKertasMm);
  }

  Future<void> simpanUkuranFont(String ukuran) async {
    _ukuranFont = _normalisasiUkuranFont(ukuran);
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunciUkuranFont, _ukuranFont);
  }

  Future<void> simpanKertasDanFont({
    required double lebarMm,
    required String ukuranFont,
  }) async {
    _lebarKertasMm = _normalisasiLebarKertas(lebarMm);
    _ukuranFont = _normalisasiUkuranFont(ukuranFont);
    final sp = await SharedPreferences.getInstance();
    await sp.setDouble(_kunciLebarKertasMm, _lebarKertasMm);
    await sp.setString(_kunciUkuranFont, _ukuranFont);
  }

  Future<void> simpanMarginKotakPriceTag(double marginMm) async {
    _priceTagMarginKotakMm = _normalisasiMarginPriceTag(marginMm);
    final sp = await SharedPreferences.getInstance();
    await sp.setDouble(_kunciPriceTagMarginKotakMm, _priceTagMarginKotakMm);
  }

  static double _normalisasiLebarKertas(double lebarMm) {
    return opsiLebarKertasMm.contains(lebarMm) ? lebarMm : 58;
  }

  static String _normalisasiUkuranFont(String? ukuran) {
    final bersih = (ukuran ?? '').trim().toLowerCase();
    return opsiUkuranFont.contains(bersih) ? bersih : 'normal';
  }

  static double _normalisasiMarginPriceTag(double marginMm) {
    return marginMm.clamp(0, 8).toDouble();
  }
}
