import 'dart:io';

import 'package:ebisnis/screens/struk_screen.dart';
import 'package:ebisnis/services/bluetooth_printer_service.dart';
import 'package:ebisnis/services/pengaturan_struk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await PengaturanStruk.instance.muat();
  });

  test(
      'bytesInitFontEscPos thermal mematikan Double-Width, mode Kanji 24x24, dan mengunci lebar 1x',
      () {
    final initNormal = PengaturanStruk.bytesInitFontEscPos(
      ukuranFont: 'normal',
      modeDotMatrixTanpaLogo: false,
    );
    // ESC @ (0x1B 0x40), DC4 (0x14), FS . (0x1C 0x2E batal Kanji 24x24),
    // ESC t 0 (0x1B 0x74 0x00), ESC SP 0 (0x1B 0x20 0x00)
    expect(initNormal.sublist(0, 5), [0x1B, 0x40, 0x14, 0x1C, 0x2E]);
    // Pastikan bit Double-Width (0x20) pada ESC ! maupun high-nibble GS ! adalah 0.
    expect(
      initNormal,
      containsAllInOrder([0x1B, 0x21, 0x00, 0x1B, 0x4D, 0x00, 0x1D, 0x21, 0x00]),
    );

    final initKecil = PengaturanStruk.bytesInitFontEscPos(
      ukuranFont: 'kecil',
      modeDotMatrixTanpaLogo: false,
    );
    // Mode kecil memilih Font B (ESC ! 0x01 & ESC M 0x01) dengan lebar 1x (GS ! 0x00).
    expect(
      initKecil,
      containsAllInOrder([0x1B, 0x21, 0x01, 0x1B, 0x4D, 0x01, 0x1D, 0x21, 0x00]),
    );

    final initDotMatrix = PengaturanStruk.bytesInitFontEscPos(
      ukuranFont: 'normal',
      modeDotMatrixTanpaLogo: true,
    );
    // Mode dot-matrix tidak mengirim FS . (0x1C 0x2E) maupun GS ! (0x1D 0x21).
    expect(initDotMatrix.contains(0x1C), isFalse);
    expect(initDotMatrix.contains(0x1D), isFalse);
  });

  test('hitungKolomEscPos dan persistensi simpanKertasDanFont sesuai ukuran',
      () async {
    expect(PengaturanStruk.instance.lebarKertasMm, 58);
    expect(PengaturanStruk.instance.ukuranFont, 'normal');
    expect(PengaturanStruk.instance.jumlahKolomEscPos(), 32);

    await PengaturanStruk.instance.simpanKertasDanFont(
      lebarMm: 58,
      ukuranFont: 'kecil',
    );
    expect(PengaturanStruk.instance.ukuranFont, 'kecil');
    expect(PengaturanStruk.instance.jumlahKolomEscPos(), 42);
    expect(PengaturanStruk.instance.skalaFontVisual, closeTo(0.84, 0.001));

    await PengaturanStruk.instance.simpanKertasDanFont(
      lebarMm: 80,
      ukuranFont: 'kecil',
    );
    expect(PengaturanStruk.instance.jumlahKolomEscPos(), 56);

    await PengaturanStruk.instance.simpanKertasDanFont(
      lebarMm: 80,
      ukuranFont: 'normal',
    );
    expect(PengaturanStruk.instance.jumlahKolomEscPos(), 42);
  });

  test('buatBytesTesCetak mengikuti ukuranFont kecil (42 kolom di 58mm)', () {
    final bytes = BluetoothPrinterService.buatBytesTesCetak(
      namaToko: 'TokoQu Mabda',
      namaPrinter: 'Thermal 58mm',
      alamatPrinter: 'USB',
      lebarKertasMm: 58,
      ukuranFont: 'kecil',
    );
    final ascii = String.fromCharCodes(bytes);
    expect(ascii, contains('-' * 42));
    expect(ascii, contains('58 mm (42 kolom)'));
    expect(ascii, contains('Font : KECIL'));
  });

  test(
      'cetak tiket dapur di struk_screen meneruskan kasirTransaksi agar tidak tampil Kasir tidak tercatat',
      () {
    final source = File('lib/screens/struk_screen.dart').readAsStringSync();
    final idx = source.indexOf('Future<void> _cetakTiketDapur(');
    expect(idx, greaterThan(0));
    final cuplikan = source.substring(idx, idx + 850);
    expect(cuplikan, contains('kasirTransaksi: _labelKasir()'));
    expect(
      labelKasirStruk(
        cetakUlang: true,
        kasirTransaksi: 'Fitri Erna widyawati',
        kasirAktif: 'Admin',
      ),
      'Fitri Erna widyawati',
    );
  });

  test(
      'Poskestren EMR, Member Pasien, Surat PDF & Transaksi Per Kasir memenuhi kontrak perbaikan Mabda',
      () {
    final emr = File('lib/screens/emedik/pelayanan_emr_poskestren_screen.dart')
        .readAsStringSync();
    final member =
        File('lib/screens/emedik/member_pasien_poskestren_screen.dart')
            .readAsStringSync();
    final pdf = File('lib/screens/emedik/poskestren_pdf_helper.dart')
        .readAsStringSync();
    final lapTrx =
        File('lib/screens/laporan_transaksi_screen.dart').readAsStringSync();

    // 1. Input obat EMR: auto-commit saat Simpan EMR + tidak disembunyikan bila katalog awal kosong
    expect(emr, isNot(contains('else if (_katalogObat.isNotEmpty)')));
    expect(emr, contains('tambahkanObatJadiKeResep('));
    expect(emr, contains('_cariProfilPasienLengkap('));

    // 2. Member Santri menampilkan NIK menggantikan badge Bordir
    expect(member, contains("'NIK: \${nik.isEmpty ? '-' : nik}'"));
    expect(member, isNot(contains("'Bordir: \$kodeBordir'")));

    // 3. Surat Sakit PDF memformat Tanggal Lahir & NIK
    expect(pdf, contains('_formatTanggalLahirSurat('));

    // 4. Transaksi Per Kasir menyediakan Rekapan Gabungan Semua Kasir per Metode Pembayaran
    expect(lapTrx, contains('_rekapMetodeGabunganSemuaKasir'));
    expect(
      lapTrx,
      contains('Rekapan Gabungan Semua Kasir'),
    );
  });
}
