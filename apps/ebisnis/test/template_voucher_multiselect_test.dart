import 'package:ebisnis/screens/anggota/tab_topup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Template Topup Voucher multi-select Satuan Kerja & Tipe Member', () {
    test('menggabungkan Satuan Kerja & Tipe Member duplikat (spasi/tanda hubung)', () {
      final sk = gabungkanOpsiTemplateVoucher([
        {'id': 20000129, 'nama': 'AB KONVEKSI', 'jumlahMember': 0},
        {'id': 20000174, 'nama': 'AB KONVEKSI', 'jumlahMember': 1},
        {'id': 5, 'nama': 'Al Bahjah', 'jumlahMember': 15},
        {'id': 2000000001, 'nama': 'Al Bahjah', 'jumlahMember': 0},
        {'id': 30, 'nama': 'AB CATERING', 'jumlahMember': 39},
      ]);

      expect(sk.length, 3);
      final konveksi = sk.firstWhere((e) => e.kunci == 'ab konveksi');
      expect(konveksi.ids, {20000129, 20000174});
      expect(konveksi.jumlahMember, 1);
      expect(konveksi.labelTampil, 'AB KONVEKSI (1 member)');

      final tipe = gabungkanOpsiTemplateVoucher([
        {'id': 8, 'nama': 'Yayasan Al Bahjah (Divisi)', 'jumlahMember': 0},
        {'id': 13, 'nama': 'Yayasan Al-Bahjah (Divisi)', 'jumlahMember': 21},
      ], urutkanAbjad: false);
      expect(tipe.length, 1);
      expect(tipe.single.ids, {8, 13});
      expect(tipe.single.jumlahMember, 21);
    });

    test('menyaring anggota aktif untuk beberapa Divisi & beberapa Tipe Member sekaligus', () {
      final skOpsi = gabungkanOpsiTemplateVoucher([
        {'id': 10, 'nama': 'AB CATERING', 'jumlahMember': 39},
        {'id': 11, 'nama': 'AB LAUNDRY', 'jumlahMember': 34},
        {'id': 12, 'nama': 'AB GROSIR', 'jumlahMember': 6},
      ]);
      final tipeOpsi = gabungkanOpsiTemplateVoucher([
        {'id': 4, 'nama': 'Pegawai', 'jumlahMember': 1654},
        {'id': 6, 'nama': 'Guru', 'jumlahMember': 30},
        {'id': 5, 'nama': 'Siswa', 'jumlahMember': 3533},
      ], urutkanAbjad: false);

      final anggota = <Map<String, dynamic>>[
        {
          'id': 1,
          'nama': 'Ahmad',
          'aktif': true,
          'satuanKerjaId': 10,
          'satuanKerjaNama': 'AB CATERING',
          'tipeAnggotaKoperasiId': 4,
          'tipeNama': 'Pegawai',
        },
        {
          'id': 2,
          'nama': 'Budi',
          'aktif': true,
          'satuanKerjaId': 11,
          'satuanKerjaNama': 'AB LAUNDRY',
          'tipeAnggotaKoperasiId': 6,
          'tipeNama': 'Guru',
        },
        {
          'id': 3,
          'nama': 'Candra (Grosir)',
          'aktif': true,
          'satuanKerjaId': 12,
          'satuanKerjaNama': 'AB GROSIR',
          'tipeAnggotaKoperasiId': 4,
          'tipeNama': 'Pegawai',
        },
        {
          'id': 4,
          'nama': 'Dani (Siswa di Catering)',
          'aktif': true,
          'satuanKerjaId': 10,
          'satuanKerjaNama': 'AB CATERING',
          'tipeAnggotaKoperasiId': 5,
          'tipeNama': 'Siswa',
        },
        {
          'id': 5,
          'nama': 'Eko (Nonaktif)',
          'aktif': false,
          'satuanKerjaId': 10,
          'satuanKerjaNama': 'AB CATERING',
          'tipeAnggotaKoperasiId': 4,
          'tipeNama': 'Pegawai',
        },
      ];

      // Pilih 2 Divisi (AB CATERING + AB LAUNDRY) DAN 2 Tipe (Pegawai + Guru)
      final hasil = saringAnggotaUntukTemplateVoucher(
        semuaAnggota: anggota,
        semuaSatuanKerja: false,
        satuanKerjaTerpilih: skOpsi
            .where((e) => e.nama == 'AB CATERING' || e.nama == 'AB LAUNDRY')
            .toList(),
        semuaTipe: false,
        tipeTerpilih:
            tipeOpsi.where((e) => e.nama == 'Pegawai' || e.nama == 'Guru').toList(),
      );

      expect(hasil.map((e) => e['id']).toList(), [1, 2]);
    });
  });
}
