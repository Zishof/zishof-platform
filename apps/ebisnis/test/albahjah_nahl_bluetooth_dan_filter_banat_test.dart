import 'dart:io';

import 'package:ebisnis/product_profile.dart';
import 'package:ebisnis/screens/anggota/tab_saldo_voucher.dart';
import 'package:ebisnis/screens/anggota/tab_topup.dart';
import 'package:ebisnis/services/bluetooth_printer_service.dart';
import 'package:ebisnis/sesi.dart';
import 'package:ebisnis/widgets/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    Sesi.instance.reset();
    AppProductProfile.aktif = AppProductProfile.dariDartDefine();
  });

  test('filter Saldo Voucher menyaring khusus Pejuang Cirebon 1 Banat (Perempuan)', () {
    final rekap = rekapSaldoVoucherDariMutasi([
      {
        'idAnggota': 1,
        'namaAnggota': '20190901126 - Sulaiman',
        'tipeNama': 'Pejuang / Pegawai',
        'kategoriVoucher': 'PEJUANG',
        'unitAnggota': 'TRANSPORTASI',
        'cabangNama': 'CABANG CIREBON 1',
        'jenisKelamin': 'L',
        'saldoAwalResmi': 0,
        'saldoAkhirResmi': 184800,
        'masuk': 500800,
        'keluar': 316000,
      },
      {
        'idAnggota': 2,
        'namaAnggota': '20210902008 - Ustadzah Aisyah',
        'tipeNama': 'Pejuang / Pegawai',
        'kategoriVoucher': 'PEJUANG',
        'unitAnggota': 'TAHFIDZ',
        'cabangNama': 'CABANG CIREBON 1',
        'jenisKelamin': 'P',
        'saldoAwalResmi': 0,
        'saldoAkhirResmi': 150000,
        'masuk': 250000,
        'keluar': 100000,
      },
      {
        'idAnggota': 3,
        'namaAnggota': '20220903011 - Ustadzah Fatimah',
        'tipeNama': 'Pejuang / Pegawai',
        'kategoriVoucher': 'PEJUANG',
        'unitAnggota': 'DINIYAH',
        'cabangNama': 'CABANG PANCALANG',
        'jenisKelamin': 'P',
        'saldoAwalResmi': 0,
        'saldoAkhirResmi': 95000,
        'masuk': 95000,
        'keluar': 0,
      },
    ]);

    final hasil = rekap
        .where((r) =>
            r['kategoriVoucher'] == 'PEJUANG' &&
            cocokFilterCabangDanKelaminVoucher(
              r,
              filterCabangUnit: 'PRESET:CIREBON1',
              filterKelamin: 'P',
            ))
        .toList();

    expect(hasil, hasLength(1));
    expect(hasil.single['idAnggota'], 2);
    expect(hasil.single['saldoAkhir'], 150000);
  });

  test('template Topup Voucher mendukung penyaring Banat (Perempuan)', () {
    final anggota = <Map<String, dynamic>>[
      {
        'id': 10,
        'nama': 'Gunawan',
        'aktif': true,
        'unit': 'CABANG CIREBON 1',
        'jenisKelamin': 'L',
      },
      {
        'id': 11,
        'nama': 'Khadijah',
        'aktif': true,
        'unit': 'CABANG CIREBON 1',
        'jenisKelamin': 'P',
      },
    ];
    final hasil = saringAnggotaUntukTemplateVoucher(
      semuaAnggota: anggota,
      semuaSatuanKerja: true,
      satuanKerjaTerpilih: const [],
      semuaTipe: true,
      tipeTerpilih: const [],
      filterKelamin: 'P',
    );
    expect(hasil.map((e) => e['id']).toList(), [11]);
  });

  test('generator byte ESC/POS Bluetooth menghasilkan header init dan perintah cut', () {
    final tesBytes = BluetoothPrinterService.buatBytesTesCetak(
      namaToko: 'TOKOQU SD BANIN',
      namaPrinter: 'RPP02N',
      alamatPrinter: 'AA:BB:CC:DD:EE:FF',
      lebarKertasMm: 58,
    );
    expect(tesBytes.sublist(0, 2), [0x1B, 0x40]);
    expect(tesBytes.sublist(tesBytes.length - 4), [0x1D, 0x56, 0x42, 0x00]);
  });

  test('sidebar Admin pada varian POS murni (albahjah & nahl) tidak membocorkan menu Apotik/MitraInap/IS', () {
    Sesi.instance.terapkanKonfig({'isAdmin': true});
    for (final profil in const [
      AppProductProfile.alBahjah(),
      AppProductProfile.nahl(),
    ]) {
      AppProductProfile.aktif = profil;
      expect(bolehTampilMenu(MenuEBisnis.berandaApotik), isFalse);
      expect(bolehTampilMenu(MenuEBisnis.berandaMitraInap), isFalse);
      expect(bolehTampilMenu(MenuEBisnis.berandaInventorySales), isFalse);
      expect(bolehTampilMenu(MenuEBisnis.kasir), isTrue);
      expect(bolehTampilMenu(MenuEBisnis.anggota), isTrue);
    }
  });

  test('MainActivity.kt menyediakan channel Bluetooth tanpa ketergantungan androidx.core', () {
    final kt = File('android/app/src/main/kotlin/id/zishof/ebisnis/MainActivity.kt')
        .readAsStringSync();
    expect(kt, contains('id.zishof.ebisnis/bluetooth_printer'));
    expect(kt, contains('00001101-0000-1000-8000-00805F9B34FB'));
    expect(kt, isNot(contains('import androidx.core.')));
  });
}
