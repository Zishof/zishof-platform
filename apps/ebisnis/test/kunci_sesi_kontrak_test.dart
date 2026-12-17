import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Kontrak **kunci sesi** (Lapis 1 login luring).
///
/// Yang dijaga di sini adalah satu keputusan yang mahal bila diam-diam berbalik:
/// batas waktu lokal MENGUNCI layar, **tidak** menghapus token perangkat. Token
/// berlaku 30 hari di server; membuangnya karena aplikasi lama tidak dibuka
/// membuat kasir wajib login daring pada pagi hari -- persis saat server paling
/// mungkin belum hidup -- padahal seluruh jalur luring sudah siap.
///
/// Pola source-contract mengikuti `draft_jurnal_kontrak_test.dart`: gerbang awal
/// dan ApiClient singleton tidak injectable untuk widget test, jadi yang dikunci
/// adalah bentuk kodenya di titik-titik yang menentukan.
void main() {
  final berkasGerbang = <String>['lib/main.dart', 'lib/bootstrap.dart'];

  test('gerbang awal MENGUNCI saat kedaluwarsa lokal, bukan menghapus token',
      () {
    for (final nama in berkasGerbang) {
      final source = File(nama).readAsStringSync();
      final mulai = source.indexOf('sudahKedaluwarsa()');
      expect(mulai, greaterThan(-1), reason: '$nama: cek kedaluwarsa hilang');

      // Potongan keputusan: dari pemeriksaan kedaluwarsa sampai beberapa baris
      // sesudahnya -- di situlah dulu hapusToken() dipanggil.
      final potongan =
          source.substring(mulai, (mulai + 400).clamp(0, source.length));
      expect(potongan.contains('hapusToken'), isFalse,
          reason: '$nama: token TIDAK boleh dihapus karena batas waktu lokal; '
              'batas waktu lokal hanya mengunci layar (LayarKunciScreen)');
      expect(potongan, contains('_terkunci = true'),
          reason: '$nama: kedaluwarsa lokal harus menyalakan penanda terkunci');

      expect(source, contains('LayarKunciScreen'),
          reason: '$nama: layar kunci harus dirutekan saat sesi terkunci');
    }
  });

  test('token hanya dibuang saat server menolak (401) atau keluar akun', () {
    final source = File('lib/api_client.dart').readAsStringSync();
    expect(source, contains('resp.statusCode == 401'),
        reason: 'penolakan token oleh server harus membuang sesi perangkat');
    // hapusToken membuang SATU PAKET: token, catatan aktif, bukti luring, dan
    // tenant aktif.
    //
    // Dicocokkan pada 'hapusToken(' TANPA kurung tutup: mencocokkan tanda
    // tangan lengkap membuat uji ini patah setiap kali ada parameter baru,
    // padahal kontrak yang dijaga -- apa yang dibuang -- tidak berubah.
    final mulai = source.indexOf('Future<void> hapusToken(');
    expect(mulai, greaterThan(-1));
    final blok =
        source.substring(mulai, (mulai + 1600).clamp(0, source.length));
    expect(blok, contains("sp.remove('token')"));
    expect(blok, contains("sp.remove('user_id')"),
        reason: 'identitas cache local-first ikut dibuang bersama token');
    expect(blok, contains('hapusCatatanAktif'));
    expect(blok, contains('VerifikatorSandiLokal.instance.hapus'),
        reason: 'identitas yang dibuang tidak boleh menyisakan jalan luring');
    expect(blok, contains("sp.remove('tenant_id')"),
        reason: 'tenant aktif tidak boleh tersisa untuk pengguna berikutnya');
    expect(blok, contains('bersihkanTenant'),
        reason: 'jejak tenant di memori ikut dibuang, bukan hanya di prefs');

    // Basis data ditutup HANYA pada keluar akun yang disengaja -- jalur 401
    // memanggil hapusToken() lewat unawaited saat kueri lain bisa berjalan.
    expect(blok, contains('if (tutupBasisData)'),
        reason: 'penutupan basis data harus bersyarat, bukan selalu');
    final jalur401 = source.indexOf('unawaited(hapusToken(');
    expect(jalur401, greaterThan(-1));
    expect(source.substring(jalur401, jalur401 + 40),
        contains('unawaited(hapusToken())'),
        reason: 'jalur 401 TIDAK boleh menutup basis data: kueri lain bisa '
            'sedang berjalan, dan menutup di tengahnya menggagalkan operasi '
            'yang sah');
  });

  test('gerbang kembali ke login segera setelah sesi dibuang', () {
    final api = File('lib/api_client.dart').readAsStringSync();
    expect(api, contains('Stream<void> get sesiBerakhir'));
    expect(api, contains('_sesiBerakhirController.add(null)'));

    for (final nama in berkasGerbang) {
      final source = File(nama).readAsStringSync();
      expect(source, contains('ApiClient.instance.sesiBerakhir.listen'),
          reason: '$nama harus bereaksi terhadap penolakan sesi dari server');
      expect(source, contains('_sesiBerakhirSubscription?.cancel()'),
          reason: '$nama harus melepas listener saat gerbang dibuang');
    }
  });

  test('bukti sandi lokal HANYA disimpan sesudah server menerima login', () {
    final login = File('lib/screens/login_screen.dart').readAsStringSync();
    final iSimpanToken = login.indexOf('simpanToken(');
    final iSimpanBukti = login.indexOf('VerifikatorSandiLokal.instance');
    expect(iSimpanToken, greaterThan(-1));
    expect(iSimpanBukti, greaterThan(iSimpanToken),
        reason: 'bukti sandi disimpan SESUDAH token dari server diterima');
  });

  test('konteks pengguna dimuat sebelum layar pertama setelah login', () {
    final login = File('lib/screens/login_screen.dart').readAsStringSync();
    final iTenant = login.indexOf('simpanTenantId(');
    final iMuatAwal = login.indexOf('muatKonfigurasiSesiAwal(');
    final iKonfigurasi = login.indexOf("aksi('konfigurasi')");
    final iTerapkan = login.indexOf('Sesi.instance.terapkanKonfig(');
    final iNavigasi = login.indexOf('pushReplacement(');

    expect(iTenant, greaterThan(-1));
    if (iKonfigurasi > -1 && iTerapkan > -1) {
      expect(iKonfigurasi, greaterThan(iTenant),
          reason: 'konfigurasi dibaca setelah tenant aktif terikat');
      expect(iTerapkan, greaterThan(iKonfigurasi),
          reason: 'userId/toko/hak akses harus diterapkan ke Sesi');
      expect(iNavigasi, greaterThan(iTerapkan),
          reason: 'layar awal tidak boleh dibuka dengan konteks pengguna kosong');
    } else {
      expect(iMuatAwal, greaterThan(iTenant),
          reason: 'konfigurasi sesi awal dimuat setelah tenant aktif terikat');
      expect(iNavigasi, greaterThan(iMuatAwal),
          reason: 'layar awal tidak boleh dibuka sebelum konteks pengguna dimuat');
      final shell = File('lib/widgets/app_shell.dart').readAsStringSync();
      expect(shell, contains('Sesi.instance.terapkanKonfig('),
          reason: 'muatKonfigurasiSesiAwal wajib menerapkan konfigurasi ke Sesi');
    }
  });

  test('konteks pengguna dipulihkan saat token lama membuka aplikasi', () {
    final api = File('lib/api_client.dart').readAsStringSync();
    final iToken = api.indexOf("_token = sp.getString('token')");
    final iUsername =
        api.indexOf('VerifikatorSandiLokal.instance.usernameTersimpan()');
    final iTerapkan = api.indexOf('Sesi.instance.userId = username.trim()');

    expect(iToken, greaterThan(-1));
    expect(iUsername, greaterThan(iToken),
        reason: 'identitas terverifikasi harus dipulihkan bersama token');
    expect(iTerapkan, greaterThan(iUsername),
        reason: 'landing tidak boleh menerima userId kosong setelah restart');
  });

  test('layar kunci: penolakan server tidak boleh dialihkan ke jalur luring',
      () {
    final source =
        File('lib/screens/layar_kunci_screen.dart').readAsStringSync();

    // Coba server dulu.
    expect(source, contains("aksi('login'"));
    // Hanya kegagalan JARINGAN yang boleh jatuh ke pemeriksaan lokal.
    expect(source, contains('if (!e.offline)'));
    expect(source, contains('_bukaLuring()'));
    // Pemeriksaan lokal wajib lewat verifikator, bukan sekadar "lanjut saja".
    expect(source, contains('VerifikatorSandiLokal.instance.cocok'));
    expect(
        source, contains('VerifikatorSandiLokal.instance.bolehDipakaiLuring'),
        reason: 'bukti lokal kedaluwarsa tidak boleh membuka sesi selamanya');
    expect(source, contains('batas 30 hari'),
        reason:
            'pengguna harus diberi alasan saat verifikasi daring diwajibkan');
    // Tanpa bukti lokal, buka kunci luring harus DITOLAK.
    expect(source, contains('if (!_adaBuktiLokal)'));
  });
}
