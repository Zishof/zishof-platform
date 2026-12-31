import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _akarBackend() {
  const relatif = '../../../AIS/ais/src/main';
  if (Directory(relatif).existsSync()) return relatif;
  const standarWindows = r'C:\opt\AIS\ais\src\main';
  if (Directory(standarWindows).existsSync()) return standarWindows;
  // SVN AIS di server: /opt/ais (memuat src/ais/...)
  if (Directory('/opt/ais/src/ais/action/master/koperasi/helper').existsSync()) {
    return '/opt/ais';
  }
  throw StateError('Source server AIS tidak ditemukan untuk uji kontrak.');
}

String _bacaBackend(String nama) => File(
      '${_akarBackend()}/src/ais/action/master/koperasi/helper/$nama',
    ).readAsStringSync();

String _bacaPosApi({bool mirror = false}) => File(
      '${_akarBackend()}/${mirror ? 'java' : 'src'}/ais/action/servlet/PosApi.java',
    ).readAsStringSync();

String _rapat(String nilai) => nilai.replaceAll(RegExp(r'\s+'), '');

void main() {
  test('empat sheet sumber tersedia sebagai empat laporan Omzet', () {
    final katalog = _bacaBackend('LaporanKatalogData.java');

    expect(katalog, contains('new Kat("Omzet")'));
    expect(katalog, contains('"omzet_transaksi"'));
    expect(katalog, contains('"omzet_tunai_produk"'));
    expect(katalog, contains('"omzet_saldo_produk"'));
    expect(katalog, contains('"omzet_rekapan"'));
  });

  test('kolom laporan mengikuti Worksheet, TUNAI, SALDO, dan REKAPAN', () {
    final laporan = _bacaBackend('LaporanKantinUtil.java');

    for (final label in <String>[
      'No. Transaksi',
      'Tipe Pengguna',
      'Jenis Transaksi',
      'Nomor Pembayaran',
      'Tunggakan',
      'Autodebet',
      'Penerima Transfer',
      'Modal Rata-rata',
      'Harga Rata-rata',
      'Terjual',
      'Omzet',
      'Profit',
      'Tunai / Non-Saldo',
      'Total Omzet',
    ]) {
      expect(laporan, contains(label), reason: 'kolom $label harus tersedia');
    }
  });

  test('split payment lima slot dialokasikan dengan klasifikasi saldo master',
      () {
    final rincian = _bacaBackend('LaporanRincianTransaksiUtil.java');
    final laporan = _bacaBackend('LaporanKantinUtil.java');

    expect(rincian, contains('sqlSyaratMemotongDeposit'));
    expect(rincian, contains('daftarMetodePembayaranNota'));
    for (var slot = 2; slot <= 5; slot++) {
      expect(rincian, contains('nominal_bayar_$slot'));
    }
    expect(laporan, contains('rasioSaldo'));
    expect(laporan, contains('1.0-'));
    expect(laporan, contains('dialokasikan proporsional'));
  });

  test('baris Omzet clickable dan popup membawa dimensi transaksi/toko/metode',
      () {
    final layar =
        File('lib/screens/laporan_detail_screen.dart').readAsStringSync();
    final padat = _rapat(layar);
    final api = _bacaPosApi();
    final rincian = _bacaBackend('LaporanRincianTransaksiUtil.java');

    expect(padat, contains(_rapat("widget.idLaporan.startsWith('omzet_')")));
    expect(layar, contains("hasil['idTransaksi'] = nilai"));
    expect(layar, contains("hasil['kelompokPembayaran'] = 'SALDO'"));
    expect(layar, contains("hasil['kelompokPembayaran'] = 'NON_SALDO'"));
    expect(layar, contains('payloadFilter: _buatPayload()'));
    expect(api, contains('payload.get("id")'));
    expect(api, contains('hasil.put("idTransaksi"'));
    expect(rincian, contains('CAST(pak.id AS text)=?'));
    expect(
        rincian,
        contains(
            "COALESCE(pr.nama,'') ILIKE ? OR COALESCE(NULLIF(TRIM(a.nama),''),'') ILIKE ?"),
        reason:
            'popup produk harus cocok dengan nama master maupun label transaksi');
  });

  test('popup lintas toko supervisor tetap dibatasi tenant dan tidak ditolak', () {
    final api = _bacaPosApi();
    final mulai = api.indexOf('private void prosesLaporanRincianProduk');
    expect(mulai, greaterThan(-1), reason: 'method popup rincian harus ada');
    final selesai = api.indexOf('\n\tprivate ', mulai + 10);
    final blok = api.substring(mulai, selesai < 0 ? api.length : selesai);

    // Batas tenant lewat resolveTokoId + bolehCakupanSemuaToko (bukan bolehLihatSemuaToko),
    // dan pendaftar lingkup lewat pendaftarIdPengguna. Guard tokoId == null selalu
    // dipasangkan dengan izinkanSemuaToko, jadi bentuk 'if (tokoId == null) {' tunggal tidak ada.
    expect(blok, contains('bolehSupervisorAtauAdmin(tbmuser)'));
    expect(blok, contains('bolehCakupanSemuaToko(tbmuser)'));
    expect(blok, contains('pendaftarIdPengguna(tbmuser)'));
    expect(blok, contains('resolveTokoId(tbmuser, payload)'));
    expect(blok, isNot(contains('if (tokoId == null) {')));
  });

  test('setiap laporan memakai jalur ekspor XLSX dan PDF generik', () {
    final layar =
        File('lib/screens/laporan_detail_screen.dart').readAsStringSync();

    expect(
        layar, contains('final bytes = buildLaporanDetailXlsx(kolom, baris,'));
    expect(layar, contains(".aksi('laporan_pdf'"));
    expect(layar, contains('Printing.layoutPdf'));
  });

  test('dua mirror backend tetap identik', () {
    for (final nama in <String>[
      'LaporanKatalogData.java',
      'LaporanKantinUtil.java',
      'LaporanRincianTransaksiUtil.java',
    ]) {
      final utama = File(
        '${_akarBackend()}/src/ais/action/master/koperasi/helper/$nama',
      ).readAsStringSync();
      final mirror = File(
        '${_akarBackend()}/java/ais/action/master/koperasi/helper/$nama',
      ).readAsStringSync();
      expect(mirror, utama, reason: '$nama harus identik pada dua source tree');
    }
    final posUtama = _bacaPosApi();
    final posMirror = _bacaPosApi(mirror: true);
    expect(posMirror, posUtama,
        reason: 'PosApi.java harus identik pada dua source tree');
  });
}
