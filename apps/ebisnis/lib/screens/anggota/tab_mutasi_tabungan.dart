import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../api_client.dart';
import '../../services/diff_daftar_lokal.dart';
import '../../services/master_offline.dart';
import '../../services/simple_xlsx.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/kilau_perubahan.dart';
import '../../widgets/safe_state.dart';
import '../../widgets/jejak_galat.dart';
import '../../widgets/aksi_baris_menu.dart';
import '../../services/simpan_berkas_helper.dart';

final _formatRpMutasiTabungan =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
final _formatTglMutasiTabungan = DateFormat('dd MMM yyyy HH:mm', 'id_ID');

/// Ringkasan Mutasi Voucher yang dipakai BERSAMA oleh kartu di layar dan berkas
/// Word. Satu sumber angka: kalau suatu saat rumusnya berubah, keduanya berubah
/// bersama dan tidak pernah bercerita berbeda tentang uang yang sama.
class RingkasanMutasiVoucher {
  const RingkasanMutasiVoucher({
    required this.totalMasuk,
    required this.totalKeluar,
    required this.saldoAwal,
    required this.saldoAkhir,
  });

  final double totalMasuk;
  final double totalKeluar;
  final double saldoAwal;
  final double saldoAkhir;
}

/// [baris] = mutasi (masuk/keluar), [rekap] = rekap per anggota
/// (saldoAwal/saldoAkhir) -- rumus persis kartu di layar.
RingkasanMutasiVoucher ringkasMutasiVoucher(
    List<Map<String, dynamic>> baris, List<Map<String, dynamic>> rekap) {
  double jumlah(List<Map<String, dynamic>> xs, String kunci) =>
      xs.fold<double>(0, (s, r) => s + ((r[kunci] as num?)?.toDouble() ?? 0));
  return RingkasanMutasiVoucher(
    totalMasuk: jumlah(baris, 'masuk'),
    totalKeluar: jumlah(baris, 'keluar'),
    saldoAwal: jumlah(rekap, 'saldoAwal'),
    saldoAkhir: jumlah(rekap, 'saldoAkhir'),
  );
}

String _escHtmlMutasi(Object? nilai) => '${nilai ?? ''}'
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _rpAtauStrip(Object? nilai) {
  final n = (nilai as num?)?.toDouble() ?? 0;
  return n == 0 ? '-' : _formatRpMutasiTabungan.format(n);
}

int? idDepositDariBarisMutasi(Map<String, dynamic> r) {
  final idLangsung = (r['idDeposit'] ?? r['depositId'] ?? r['id_topup']);
  if (idLangsung is num) return idLangsung.toInt();
  final teksIdLangsung = '$idLangsung';
  final idDariKolom = int.tryParse(teksIdLangsung);
  if (idDariKolom != null && idDariKolom > 0) return idDariKolom;

  final barisId = '${r['barisId'] ?? ''}'.trim().toUpperCase();
  final match = RegExp(r'^D(\d+)$').firstMatch(barisId);
  return match == null ? null : int.tryParse(match.group(1)!);
}

bool mutasiAdalahTopupTabungan(Map<String, dynamic> r) {
  final jenis = '${r['jenisMutasi'] ?? ''}'.toLowerCase();
  return idDepositDariBarisMutasi(r) != null &&
      jenis.contains('topup') &&
      !jenis.contains('online');
}

/// Dokumen Word Mutasi Voucher, dirakit sebagai HTML (dibuka Word apa adanya,
/// tabelnya tetap dapat disunting). Permintaan An Nahl 17-09-2026: "download
/// Word untuk rincian mutasi & sisa saldonya". Isinya: ringkasan (dari
/// [ringkasMutasiVoucher], sama dengan kartu di layar), rekap per anggota, lalu
/// rincian mutasi dengan sisa saldo per baris.
///
/// Fungsi murni: tanpa BuildContext dan tanpa I/O, supaya perilakunya diuji.
/// Semua teks dari data di-escape -- keterangan dan nama berasal dari input
/// pengguna.
String dokumenWordMutasiVoucher({
  required List<Map<String, dynamic>> baris,
  required List<Map<String, dynamic>> rekap,
  required DateTime dari,
  required DateTime sampai,
  String? namaAnggota,
}) {
  final rp = _formatRpMutasiTabungan;
  final ringkas = ringkasMutasiVoucher(baris, rekap);
  final tgl = DateFormat('dd/MM/yyyy');
  final b = StringBuffer()
    ..write('<html><head><meta charset="utf-8"><title>Mutasi Voucher</title>')
    ..write('<style>body{font-family:Arial,sans-serif;font-size:10pt;}'
        'table{border-collapse:collapse;width:100%;margin-bottom:12pt;}'
        'th,td{border:1px solid #999;padding:3pt 5pt;}'
        'th{background:#eeeeee;text-align:left;}'
        'td.angka{text-align:right;}</style></head><body>')
    ..write('<h2>Mutasi Voucher (Buku Besar)</h2>')
    ..write('<p>Periode ${tgl.format(dari)} s/d ${tgl.format(sampai)}')
    ..write(
        namaAnggota == null ? '' : ' &middot; ${_escHtmlMutasi(namaAnggota)}')
    ..write('</p>')
    ..write('<table><tr><th>Total Masuk</th><th>Total Keluar</th>'
        '<th>Saldo Awal</th><th>Sisa Saldo</th></tr><tr>')
    ..write('<td class="angka">${rp.format(ringkas.totalMasuk)}</td>')
    ..write('<td class="angka">${rp.format(ringkas.totalKeluar)}</td>')
    ..write('<td class="angka">${rp.format(ringkas.saldoAwal)}</td>')
    ..write('<td class="angka"><b>${rp.format(ringkas.saldoAkhir)}</b></td>')
    ..write('</tr></table>')
    ..write('<h3>Rekap per Anggota</h3>')
    ..write('<table><tr><th>Anggota</th><th>Saldo Awal</th><th>Masuk</th>'
        '<th>Keluar</th><th>Sisa Saldo</th></tr>');
  for (final r in rekap) {
    b
      ..write('<tr><td>${_escHtmlMutasi(r['namaAnggota'])}</td>')
      ..write('<td class="angka">${rp.format(r['saldoAwal'] ?? 0)}</td>')
      ..write('<td class="angka">${rp.format(r['masuk'] ?? 0)}</td>')
      ..write('<td class="angka">${rp.format(r['keluar'] ?? 0)}</td>')
      ..write('<td class="angka">${rp.format(r['saldoAkhir'] ?? 0)}</td></tr>');
  }
  b
    ..write('</table>')
    ..write('<h3>Rincian Mutasi &amp; Sisa Saldo</h3>')
    ..write('<table><tr><th>Nama</th><th>Tanggal</th><th>Jenis</th>'
        '<th>Keterangan</th><th>Masuk</th><th>Keluar</th><th>Sisa Saldo</th></tr>');
  for (final r in baris) {
    final waktu = DateTime.tryParse('${r['waktu']}');
    b
      ..write('<tr><td>${_escHtmlMutasi(r['namaAnggota'])}</td>')
      ..write(
          '<td>${waktu == null ? _escHtmlMutasi(r['waktu']) : _formatTglMutasiTabungan.format(waktu)}</td>')
      ..write('<td>${_escHtmlMutasi(r['jenisMutasi'])}</td>')
      ..write('<td>${_escHtmlMutasi(r['keterangan'])}</td>')
      ..write('<td class="angka">${_rpAtauStrip(r['masuk'])}</td>')
      ..write('<td class="angka">${_rpAtauStrip(r['keluar'])}</td>')
      ..write(
          '<td class="angka">${rp.format(r['saldoPerPenabung'] ?? 0)}</td></tr>');
  }
  b.write('</table></body></html>');
  return b.toString();
}

/// Tab "Mutasi Voucher" (padanan `_mutasi_tabungan.jsp`) -- buku besar
/// UNION topup+belanja+cashback dgn saldo berjalan, dihitung server (aksi
/// `mutasi_tabungan_list`, versi Java dari query raw-SQL client-side JSP,
/// krn Flutter tidak punya jalur SQL langsung -- lihat JavaDoc
/// KantinHelper.mutasiTabunganList). Flat-list (server cap 3000 baris),
/// paginasi CLIENT spt JSP. Download (XLSX)/Upload (bulk topup via
/// `topup_saldo`)/Cetak PDF (client-side, `pdf`+`printing`, TANPA aksi
/// server baru).
class AnggotaTabMutasiTabungan extends StatefulWidget {
  const AnggotaTabMutasiTabungan({super.key});

  @override
  State<AnggotaTabMutasiTabungan> createState() =>
      _AnggotaTabMutasiTabunganState();
}

class _AnggotaTabMutasiTabunganState extends State<AnggotaTabMutasiTabungan>
    with JejakGalat {
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _data = [];
  int _halaman = 1;
  static const _pageSize = 15;
  late DateTime _dari;
  late DateTime _sampai;
  int? _idAnggotaFilter;
  String? _namaAnggotaFilter;
  bool _mengunggah = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    // Default 3 bulan terakhir agar riwayat mutasi voucher/tabungan langsung terlihat tanpa perlu ganti tanggal manual
    _dari = DateTime(now.year, now.month - 2, 1);
    _sampai = now;
    _muat();
  }

  /// Diff emisi "lokal dulu" -- menggerakkan animasi kilau baris (termasuk
  /// topup/belanja yang baru dicatat kasir lain).
  final DiffDaftarLokal _diff = DiffDaftarLokal();

  /// Kunci satu baris utk [KilauBaris]. Daftar mutasi tabungan TIDAK punya
  /// kolom 'id'; identitasnya `barisId` (mis. 'D12' topup, 'P34' belanja,
  /// 'C56' cashback). MasterOffline menyusun kunci diff-nya sebagai
  /// `<kolomKunci>=<nilai>` (lihat MasterOffline._kunciDiff) sehingga format
  /// di sini WAJIB sama, kalau tidak kilau tidak pernah cocok.
  String _kunciKilau(Map<String, dynamic> r) => 'barisId=${r['barisId'] ?? ''}';

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      // Baca LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot cache tampil
      // seketika, hasil server menyusul + diff utk kilau baris. Cache dipisah
      // per rentang tanggal DAN filter anggota, sebab kolom saldo berjalan
      // tiap baris hanya sahih untuk kombinasi filter itu.
      await MasterOffline.daftarCacheDulu(
          'mutasi_tabungan_list',
          {
            'dari': DateFormat('yyyy-MM-dd').format(_dari),
            'sampai': DateFormat('yyyy-MM-dd').format(_sampai),
            if (_idAnggotaFilter != null) 'id_anggota': _idAnggotaFilter,
          },
          'master:mutasi_tabungan:${Sesi.instance.idTokoTerpilih ?? 'semua'}:${DateFormat('yyyyMMdd').format(_dari)}-${DateFormat('yyyyMMdd').format(_sampai)}:${_idAnggotaFilter ?? 'semua'}',
          kolomKunci: 'barisId', onData: (hasil) {
        if (!mounted) return;
        setStateIfMounted(() {
          _data = _diff.terapkan(hasil);
          _halaman = 1;
        });
      });
    } catch (e) {
      if (mounted) setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pilihRentangTanggal() async {
    final hasil = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _dari, end: _sampai),
    );
    if (hasil == null) return;
    setStateIfMounted(() {
      _dari = hasil.start;
      _sampai = hasil.end;
    });
    _muat();
  }

  Future<void> _pilihAnggotaFilter() async {
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const PilihAnggotaSheet(),
    );
    if (dipilih == null) return;
    setStateIfMounted(() {
      _idAnggotaFilter = dipilih['id'] as int;
      _namaAnggotaFilter = '${dipilih['nama']}';
    });
    _muat();
  }

  void _hapusFilterAnggota() {
    setStateIfMounted(() {
      _idAnggotaFilter = null;
      _namaAnggotaFilter = null;
    });
    _muat();
  }

  void _info(String pesan) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pesan)));
  }

  DateTime _waktuMutasi(Map<String, dynamic> r) {
    final teks = '${r['waktu'] ?? ''}'.replaceFirst(' ', 'T');
    return DateTime.tryParse(teks) ?? DateTime.now();
  }

  Future<bool> _periodeSudahTutupBuku(Map<String, dynamic> r) async {
    final waktu = _waktuMutasi(r);
    final tanggal = DateFormat('yyyy-MM-dd').format(waktu);
    try {
      final hasil = await ApiClient.instance.aksi('tutup_buku_draft', {
        'mulai': tanggal,
        'sampai': tanggal,
      });
      final alasan = '${hasil['alasan'] ?? hasil['message'] ?? ''}';
      final status =
          '${hasil['statusTutupBuku'] ?? hasil['status_tutup_buku'] ?? ''}'
              .toLowerCase();
      final terkunci = hasil['sudahDitutup'] == true ||
          hasil['sudah_ditutup'] == true ||
          hasil['periodeTerkunci'] == true ||
          hasil['periode_terkunci'] == true ||
          status.contains('tutup') ||
          alasan.toLowerCase().contains('sudah ditutup');
      if (terkunci) {
        _info(alasan.isEmpty
            ? 'Periode transaksi sudah tutup buku. Topup tidak dapat diubah atau dihapus.'
            : alasan);
      }
      return terkunci;
    } catch (_) {
      // Pemeriksaan tutup buku bersifat defensif di sisi klien. Server tetap
      // menjadi pengaman utama pada deposit_ubah/deposit_hapus.
      return false;
    }
  }

  Map<String, dynamic>? _depositDariMutasi(Map<String, dynamic> r) {
    final id = idDepositDariBarisMutasi(r);
    if (id == null) return null;
    return {
      'id': id,
      'idMember': r['idAnggota'],
      'namaMember': r['namaAnggota'],
      'nominal': r['masuk'],
      'waktu': r['waktu'],
      'keterangan': r['keterangan'],
    };
  }

  Future<void> _bukaFormKoreksiTopup(Map<String, dynamic> r) async {
    if (!mutasiAdalahTopupTabungan(r)) return;
    if (await _periodeSudahTutupBuku(r)) return;
    if (!mounted) return;
    final deposit = _depositDariMutasi(r);
    if (deposit == null) return;
    final tersimpan = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FormKoreksiTopupMutasi(deposit: deposit),
    );
    if (tersimpan == true) await _muat();
  }

  Future<void> _hapusTopup(Map<String, dynamic> r) async {
    if (!mutasiAdalahTopupTabungan(r)) return;
    if (await _periodeSudahTutupBuku(r)) return;
    if (!mounted) return;
    final id = idDepositDariBarisMutasi(r);
    if (id == null) return;
    final alasan = TextEditingController();
    final konfirmasi = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus Topup Tabungan?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Topup ${_formatRpMutasiTabungan.format((r['masuk'] as num?) ?? 0)} untuk "${r['namaAnggota'] ?? '-'}" akan dihapus. Saldo akhir akan dihitung ulang oleh server.',
            ),
            const SizedBox(height: 10),
            const Text(
              'Tindakan ini tidak dapat dipulihkan dari aplikasi. Jika server memakai arsip/nonaktif, riwayat audit tetap mengikuti aturan backend.',
              style: TextStyle(fontSize: 12, color: AppColors.danger),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: alasan,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Alasan penghapusan *',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal')),
          FilledButton(
            onPressed: () {
              if (alasan.text.trim().length < 5) return;
              Navigator.of(dialogContext).pop(true);
            },
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (konfirmasi != true) return;
    try {
      // ONLINE-ONLY: koreksi saldo/topup harus divalidasi server saat itu juga
      // supaya periode tutup buku dan saldo akhir tidak sukses palsu di lokal.
      await ApiClient.instance.aksi('deposit_hapus', {
        'id': id,
        'alasan': alasan.text.trim(),
        'keterangan': alasan.text.trim(),
      });
      _info('Topup dihapus. Saldo akhir dimuat ulang dari server.');
      await _muat();
    } catch (e) {
      if (mounted) snackbarGalat(context, e);
    } finally {
      alasan.dispose();
    }
  }

  int get _totalHalaman => (_data.length / _pageSize).ceil().clamp(1, 999999);
  List<Map<String, dynamic>> get _dataHalaman {
    final awal = (_halaman - 1) * _pageSize;
    final akhir = (awal + _pageSize).clamp(0, _data.length);
    return awal >= _data.length ? [] : _data.sublist(awal, akhir);
  }

  List<Map<String, dynamic>> get _rekapPerAnggota {
    final rekap = <String, Map<String, dynamic>>{};
    for (final r in _data) {
      final kunci = '${r['idAnggota'] ?? r['namaAnggota']}';
      final item = rekap.putIfAbsent(
          kunci,
          () => {
                'namaAnggota': r['namaAnggota'],
                'saldoAwal': (r['saldoAwal'] as num?)?.toDouble() ?? 0,
                'masuk': 0.0,
                'keluar': 0.0,
              });
      item['masuk'] =
          (item['masuk'] as double) + ((r['masuk'] as num?)?.toDouble() ?? 0);
      item['keluar'] =
          (item['keluar'] as double) + ((r['keluar'] as num?)?.toDouble() ?? 0);
    }
    return rekap.values.map((r) {
      r['saldoAkhir'] = (r['saldoAwal'] as double) +
          (r['masuk'] as double) -
          (r['keluar'] as double);
      return r;
    }).toList();
  }

  Future<void> _unduhExcel() async {
    if (_data.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak ada data untuk diunduh.')));
      return;
    }
    final bytes = buildSimpleXlsx(
      sheetName: 'Mutasi Voucher',
      headers: const [
        'NAMA_ANGGOTA',
        'TANGGAL',
        'JENIS_MUTASI',
        'KETERANGAN',
        'MASUK_DEBIT',
        'KELUAR_KREDIT',
        'SALDO_PER_PENABUNG',
        'SALDO_TOTAL',
      ],
      rows: _data
          .map((r) => <Object?>[
                r['namaAnggota'] ?? '',
                r['waktu'] ?? '',
                r['jenisMutasi'] ?? '',
                r['keterangan'] ?? '',
                (r['masuk'] as num?) ?? 0,
                (r['keluar'] as num?) ?? 0,
                (r['saldoPerPenabung'] as num?) ?? 0,
                (r['saldoTotal'] as num?) ?? 0,
              ])
          .toList(),
    );
    final nama =
        'Mutasi_Tabungan_${DateFormat('yyyyMMdd').format(_dari)}_${DateFormat('yyyyMMdd').format(_sampai)}.xlsx';
    final path = await SimpanBerkasHelper.simpanBytes(
      dialogTitle: 'Simpan Mutasi Voucher (Excel)',
      fileName: nama,
      bytes: bytes,
      allowedExtensions: const ['xlsx'],
    );
    if (path != null) await File(path).writeAsBytes(bytes);
  }

  /// Unduh Word -- lihat [dokumenWordMutasiVoucher]. Jalur simpannya sama
  /// dengan Download Excel (FilePicker.saveFile), yang sudah berjalan di Desktop
  /// dan Android. BOM UTF-8 di depan supaya Word tidak salah menebak encoding
  /// nama berhuruf non-ASCII.
  Future<void> _unduhWord() async {
    if (_data.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak ada data untuk diunduh.')));
      return;
    }
    final html = dokumenWordMutasiVoucher(
      baris: _data,
      rekap: _rekapPerAnggota,
      dari: _dari,
      sampai: _sampai,
      namaAnggota: _namaAnggotaFilter,
    );
    final bytes =
        Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...utf8.encode(html)]);
    final nama =
        'Mutasi_Voucher_${DateFormat('yyyyMMdd').format(_dari)}_${DateFormat('yyyyMMdd').format(_sampai)}.doc';
    final path = await SimpanBerkasHelper.simpanBytes(
      dialogTitle: 'Simpan Mutasi Voucher (Word)',
      fileName: nama,
      bytes: bytes,
      allowedExtensions: const ['doc'],
    );
    if (path != null) await File(path).writeAsBytes(bytes);
  }

  Future<void> _cetakPdf() async {
    if (_data.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak ada data untuk dicetak.')));
      return;
    }
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: const PdfPageFormat(842, 595.2, marginAll: 24),
        header: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Mutasi Voucher (Buku Besar)',
                  style: pw.TextStyle(
                      fontSize: 16, fontWeight: pw.FontWeight.bold)),
              pw.Text(
                  '${DateFormat('dd/MM/yyyy').format(_dari)} s/d ${DateFormat('dd/MM/yyyy').format(_sampai)}'),
              pw.SizedBox(height: 8),
            ]),
        build: (_) => [
          pw.TableHelper.fromTextArray(
            headers: const [
              'Nama',
              'Tanggal',
              'Jenis',
              'Keterangan',
              'Masuk',
              'Keluar',
              'Saldo'
            ],
            data: _data
                .map((r) => [
                      '${r['namaAnggota'] ?? ''}',
                      '${r['waktu'] ?? ''}',
                      '${r['jenisMutasi'] ?? ''}',
                      '${r['keterangan'] ?? ''}',
                      _formatRpMutasiTabungan.format(r['masuk'] ?? 0),
                      _formatRpMutasiTabungan.format(r['keluar'] ?? 0),
                      _formatRpMutasiTabungan
                          .format(r['saldoPerPenabung'] ?? 0),
                    ])
                .toList(),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerStyle:
                pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(
        onLayout: (_) async => doc.save(), name: 'Mutasi_Tabungan.pdf');
  }

  Future<void> _unggahCsv() async {
    final hasil = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv'],
      withData: true,
    );
    if (hasil == null || hasil.files.isEmpty) return;
    final bytes = hasil.files.single.bytes;
    if (bytes == null) return;
    final baris = const LineSplitter().convert(utf8.decode(bytes));
    if (baris.length < 2) return;
    var checksum = 2166136261;
    for (final byte in bytes) {
      checksum = ((checksum ^ byte) * 16777619) & 0xffffffff;
    }
    final referensiUpload = checksum.toRadixString(16);

    setStateIfMounted(() => _mengunggah = true);
    int berhasil = 0, gagal = 0;
    final pesanGagal = <String>[];
    for (var i = 1; i < baris.length; i++) {
      final kolom =
          baris[i].split(',').map((k) => k.replaceAll('"', '').trim()).toList();
      if (kolom.length < 2 || kolom[0].isEmpty) continue;
      final kodeAnggota = kolom[0];
      final nominal = double.tryParse(kolom[1]) ?? 0;
      if (nominal <= 0) {
        gagal++;
        continue;
      }
      try {
        final cari = await ApiClient.instance
            .aksi('anggota_list', {'keyword': kodeAnggota, 'page_size': 5});
        final list =
            ((cari['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        final match = list.where((m) => '${m['kode']}' == kodeAnggota).toList();
        if (match.isEmpty) {
          gagal++;
          pesanGagal
              .add('Baris ${i + 1}: kode "$kodeAnggota" tidak ditemukan.');
          continue;
        }
        await ApiClient.instance.aksi('topup_saldo', {
          'idempotency_key': 'TOPUP-CSV-$referensiUpload-$i',
          'id_member': match.first['id'],
          'nominal': nominal,
          'keterangan': kolom.length > 3 ? kolom[3] : '',
          if (kolom.length > 2 && kolom[2].isNotEmpty) 'waktu': kolom[2],
        });
        berhasil++;
      } catch (e) {
        gagal++;
        pesanGagal.add('Baris ${i + 1}: $e');
      }
    }
    setStateIfMounted(() => _mengunggah = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Upload selesai: $berhasil berhasil, $gagal gagal.'
              '${pesanGagal.isNotEmpty ? ' ${pesanGagal.take(3).join(' ')}' : ''}')));
    }
    await _muat();
  }

  @override
  Widget build(BuildContext context) {
    if (_memuat) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
            AppDetailGalatOpsional(detail: detailUntuk(_error)),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: _muat, child: const Text('Coba Lagi')),
          ]),
        ),
      );
    }
    // Satu sumber angka dengan berkas Word -- lihat ringkasMutasiVoucher.
    final ringkas = ringkasMutasiVoucher(_data, _rekapPerAnggota);
    final totalMasuk = ringkas.totalMasuk;
    final totalKeluar = ringkas.totalKeluar;
    final totalSaldoAwal = ringkas.saldoAwal;
    final totalSaldoAkhir = ringkas.saldoAkhir;
    final bolehEditTopup = Sesi.instance.bolehEntryTopup;

    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _pilihRentangTanggal,
                icon: const Icon(Icons.date_range, size: 18),
                label: Text(
                    '${DateFormat('dd/MM/yy').format(_dari)} - ${DateFormat('dd/MM/yy').format(_sampai)}'),
              ),
              OutlinedButton.icon(
                onPressed: _pilihAnggotaFilter,
                icon: const Icon(Icons.person_search, size: 18),
                label: Text(_namaAnggotaFilter ?? 'Semua Anggota'),
              ),
              if (_idAnggotaFilter != null)
                IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: _hapusFilterAnggota),
              ElevatedButton.icon(
                onPressed: _unduhExcel,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('Download Excel'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.success,
                    foregroundColor: Colors.white),
              ),
              ElevatedButton.icon(
                onPressed: _unduhWord,
                icon: const Icon(Icons.description_outlined, size: 18),
                label: const Text('Word'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white),
              ),
              if (Sesi.instance.bolehEntryTopup)
                ElevatedButton.icon(
                  onPressed: _mengunggah ? null : _unggahCsv,
                  icon: _mengunggah
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('Upload'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.warning,
                      foregroundColor: Colors.white),
                ),
              ElevatedButton.icon(
                onPressed: _cetakPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('Cetak PDF'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: _KartuTotal(
                    label: 'Total Masuk',
                    nilai: _formatRpMutasiTabungan.format(totalMasuk),
                    warna: AppColors.success)),
            const SizedBox(width: 8),
            Expanded(
                child: _KartuTotal(
                    label: 'Total Keluar',
                    nilai: _formatRpMutasiTabungan.format(totalKeluar),
                    warna: AppColors.danger)),
          ]),
          const SizedBox(height: 8),
          Builder(builder: (context) {
            final saldoTotalBukuBesar = _data.isNotEmpty
                ? ((_data.last['saldoTotal'] as num?)?.toDouble() ?? totalSaldoAkhir)
                : totalSaldoAkhir;
            final double selisihCakupan = saldoTotalBukuBesar - totalSaldoAkhir;
            final bool adaSelisihCakupan = selisihCakupan.abs() > 0.5;

            return Column(
              children: [
                Row(children: [
                  Expanded(
                      child: _KartuTotal(
                          label: 'Saldo Awal Rekap',
                          nilai: _formatRpMutasiTabungan.format(totalSaldoAwal),
                          warna: AppColors.info)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: _KartuTotal(
                          label: 'Saldo Akhir Rekap',
                          nilai: _formatRpMutasiTabungan.format(totalSaldoAkhir),
                          warna: AppColors.primary)),
                ]),
                if (adaSelisihCakupan)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline, size: 18, color: Colors.blue.shade700),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Saldo berjalan sesuai cakupan filter: ${_formatRpMutasiTabungan.format(saldoTotalBukuBesar)}. '
                            'Selisih ${_formatRpMutasiTabungan.format(selisihCakupan)} antara saldo berjalan dan rekap periode dapat dipengaruhi cakupan saldo awal anggota dan batas data mutasi yang ditampilkan. Periksa rincian sebelum menyimpulkan penyebab.',
                            style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }),
          const SizedBox(height: 12),
          const Text('Rekap per Anggota',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          AppDataTable(
            minWidth: 760,
            emptyText: 'Tidak ada rekap pada rentang ini.',
            columns: const [
              AppTableColumn('Anggota', flex: 2),
              AppTableColumn('Saldo Awal', flex: 1, align: TextAlign.right),
              AppTableColumn('Masuk', flex: 1, align: TextAlign.right),
              AppTableColumn('Keluar', flex: 1, align: TextAlign.right),
              AppTableColumn('Saldo Akhir', flex: 1, align: TextAlign.right),
            ],
            rows: _rekapPerAnggota
                .map((r) => AppTableRowData(cells: [
                      AppTableCell.text('${r['namaAnggota'] ?? '-'}', flex: 2),
                      AppTableCell.text(
                          _formatRpMutasiTabungan.format(r['saldoAwal']),
                          flex: 1,
                          align: TextAlign.right),
                      AppTableCell.text(
                          _formatRpMutasiTabungan.format(r['masuk']),
                          flex: 1,
                          align: TextAlign.right),
                      AppTableCell.text(
                          _formatRpMutasiTabungan.format(r['keluar']),
                          flex: 1,
                          align: TextAlign.right),
                      AppTableCell.text(
                          _formatRpMutasiTabungan.format(r['saldoAkhir']),
                          flex: 1,
                          align: TextAlign.right),
                    ]))
                .toList(),
          ),
          const SizedBox(height: 16),
          const Text('Rincian Mutasi & Sisa Saldo yang Bisa Dipakai',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          AppDataTable(
            minWidth: bolehEditTopup ? 980 : 900,
            emptyText: 'Tidak ada mutasi pada rentang ini.',
            columns: [
              const AppTableColumn('Nama', flex: 2),
              const AppTableColumn('Tanggal', flex: 2),
              const AppTableColumn('Jenis', flex: 2),
              const AppTableColumn('Masuk', flex: 1, align: TextAlign.right),
              const AppTableColumn('Keluar', flex: 1, align: TextAlign.right),
              const AppTableColumn('Sisa Saldo',
                  flex: 1, align: TextAlign.right),
              if (bolehEditTopup)
                const AppTableColumn('Aksi',
                    width: 64, align: TextAlign.center),
            ],
            rows: _dataHalaman.map((r) {
              final waktu = DateTime.tryParse('${r['waktu']}');
              final bolehKoreksiBaris = mutasiAdalahTopupTabungan(r);
              return AppTableRowData(cells: [
                AppTableCell(
                  flex: 2,
                  child: KilauBaris(
                    kunci: _kunciKilau(r),
                    idBaru: _diff.idBaru,
                    idBerubah: _diff.idBerubah,
                    child: Text('${r['namaAnggota'] ?? '-'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5)),
                  ),
                ),
                AppTableCell.text(
                    waktu == null
                        ? '${r['waktu']}'
                        : _formatTglMutasiTabungan.format(waktu),
                    flex: 2),
                AppTableCell.text('${r['jenisMutasi'] ?? ''}', flex: 2),
                AppTableCell.text(
                    ((r['masuk'] as num?) ?? 0) > 0
                        ? _formatRpMutasiTabungan.format(r['masuk'])
                        : '-',
                    flex: 1,
                    align: TextAlign.right),
                AppTableCell.text(
                    ((r['keluar'] as num?) ?? 0) > 0
                        ? _formatRpMutasiTabungan.format(r['keluar'])
                        : '-',
                    flex: 1,
                    align: TextAlign.right),
                AppTableCell.text(
                    _formatRpMutasiTabungan.format(r['saldoPerPenabung'] ?? 0),
                    flex: 1,
                    align: TextAlign.right),
                if (bolehEditTopup)
                  AppTableCell(
                    width: 64,
                    align: TextAlign.center,
                    child: AksiBarisMenu(aksi: [
                      AksiBaris(
                        ikon: Icons.edit_outlined,
                        label: 'Ubah topup',
                        onTap: bolehKoreksiBaris
                            ? () => _bukaFormKoreksiTopup(r)
                            : null,
                      ),
                      AksiBaris(
                        ikon: Icons.delete_outline,
                        label: 'Hapus topup',
                        merusak: true,
                        onTap: bolehKoreksiBaris ? () => _hapusTopup(r) : null,
                      ),
                    ]),
                  ),
              ]);
            }).toList(),
            pagination: AppTablePagination(
              halaman: _halaman,
              totalHalaman: _totalHalaman,
              totalData: _data.length,
              labelData: 'mutasi',
              onSebelumnya: _halaman > 1
                  ? () => setStateIfMounted(() => _halaman--)
                  : null,
              onBerikutnya: _halaman < _totalHalaman
                  ? () => setStateIfMounted(() => _halaman++)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _KartuTotal extends StatelessWidget {
  final String label;
  final String nilai;
  final Color warna;
  const _KartuTotal(
      {required this.label, required this.nilai, required this.warna});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warna.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: warna.withValues(alpha: 0.3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: TextStyle(
                fontSize: 11, color: warna, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(nilai,
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.bold, color: warna)),
      ]),
    );
  }
}

class _FormKoreksiTopupMutasi extends StatefulWidget {
  final Map<String, dynamic> deposit;

  const _FormKoreksiTopupMutasi({required this.deposit});

  @override
  State<_FormKoreksiTopupMutasi> createState() =>
      _FormKoreksiTopupMutasiState();
}

class _FormKoreksiTopupMutasiState extends State<_FormKoreksiTopupMutasi> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nominal;
  late final TextEditingController _keterangan;
  bool _menyimpan = false;
  DateTime _waktu = DateTime.now();
  String? _pesanError;
  String? _detailGalat;

  @override
  void initState() {
    super.initState();
    final d = widget.deposit;
    _nominal = TextEditingController(text: '${d['nominal'] ?? ''}');
    _keterangan = TextEditingController(text: '${d['keterangan'] ?? ''}');
    final teksWaktu = '${d['waktu'] ?? ''}'.replaceFirst(' ', 'T');
    _waktu = DateTime.tryParse(teksWaktu) ?? DateTime.now();
  }

  @override
  void dispose() {
    _nominal.dispose();
    _keterangan.dispose();
    super.dispose();
  }

  double _nominalInput() {
    final bersih =
        _nominal.text.replaceAll(RegExp(r'[^0-9,.-]'), '').replaceAll(',', '.');
    return double.tryParse(bersih) ?? 0;
  }

  Future<void> _pilihWaktu() async {
    final tanggal = await showDatePicker(
        context: context,
        initialDate: _waktu,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100));
    if (tanggal == null || !mounted) return;
    final jam = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(_waktu));
    setStateIfMounted(() => _waktu = DateTime(tanggal.year, tanggal.month,
        tanggal.day, jam?.hour ?? _waktu.hour, jam?.minute ?? _waktu.minute));
  }

  Future<bool> _periodeSudahTutupBuku() async {
    final tanggal = DateFormat('yyyy-MM-dd').format(_waktu);
    try {
      final hasil = await ApiClient.instance.aksi('tutup_buku_draft', {
        'mulai': tanggal,
        'sampai': tanggal,
      });
      final alasan = '${hasil['alasan'] ?? hasil['message'] ?? ''}';
      final status =
          '${hasil['statusTutupBuku'] ?? hasil['status_tutup_buku'] ?? ''}'
              .toLowerCase();
      final terkunci = hasil['sudahDitutup'] == true ||
          hasil['sudah_ditutup'] == true ||
          hasil['periodeTerkunci'] == true ||
          hasil['periode_terkunci'] == true ||
          status.contains('tutup') ||
          alasan.toLowerCase().contains('sudah ditutup');
      if (terkunci) {
        setStateIfMounted(() {
          _pesanError = alasan.isEmpty
              ? 'Periode transaksi sudah tutup buku. Topup tidak dapat diubah.'
              : alasan;
          _detailGalat = null;
        });
      }
      return terkunci;
    } catch (_) {
      return false;
    }
  }

  Future<void> _simpan() async {
    if (!_formKey.currentState!.validate()) return;
    if (await _periodeSudahTutupBuku()) return;
    setStateIfMounted(() {
      _menyimpan = true;
      _pesanError = null;
      _detailGalat = null;
    });
    try {
      // ONLINE-ONLY: koreksi topup mengubah saldo akhir dan harus ditolak
      // langsung bila server mengunci periode akuntansi.
      await ApiClient.instance.aksi('deposit_ubah', {
        'id': widget.deposit['id'],
        'nominal': _nominalInput(),
        'keterangan': _keterangan.text.trim(),
        'alasan': _keterangan.text.trim(),
        'waktu': DateFormat('yyyy-MM-dd HH:mm:ss').format(_waktu),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      final galat = GalatTampil.dari(e);
      setStateIfMounted(() {
        _pesanError = galat.pesan;
        _detailGalat = galat.detail;
      });
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) => Form(
          key: _formKey,
          child: AppFormSheet(
            scrollController: scrollController,
            title: 'Ubah Topup Tabungan',
            subtitle:
                'Saldo akhir akan dihitung ulang setelah perubahan diterima server.',
            icon: Icons.edit_outlined,
            errorText: _pesanError,
            errorDetail: _detailGalat,
            actions: [
              OutlinedButton.icon(
                onPressed:
                    _menyimpan ? null : () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.close, size: 18),
                label: const Text('Batal'),
              ),
              ElevatedButton.icon(
                onPressed: _menyimpan ? null : _simpan,
                icon: _menyimpan
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_outlined, size: 18),
                label: const Text('Simpan Perubahan'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white),
              ),
            ],
            children: [
              AppFormSection(
                judul: 'Member',
                children: [
                  AppReadonlyField(
                      label: 'Member',
                      value: '${widget.deposit['namaMember'] ?? '-'}'),
                ],
              ),
              const SizedBox(height: 12),
              AppFormSection(
                judul: 'Koreksi Topup',
                children: [
                  AppFormTextField(
                    label: 'Nominal topup *',
                    controller: _nominal,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    validator: (_) =>
                        _nominalInput() <= 0 ? 'Nominal harus > 0' : null,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _menyimpan ? null : _pilihWaktu,
                          icon: const Icon(Icons.event, size: 16),
                          label: Text(
                            'Waktu: ${_formatTglMutasiTabungan.format(_waktu)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  AppFormTextField(
                    label: 'Keterangan / alasan perubahan *',
                    controller: _keterangan,
                    maxLines: 3,
                    validator: (v) => (v ?? '').trim().length < 5
                        ? 'Alasan minimal 5 karakter'
                        : null,
                  ),
                  const Text(
                    'Koreksi hanya tersedia untuk Topup Tabungan. Jika periode sudah tutup buku, server akan menolak perubahan.',
                    style:
                        TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sheet pencarian anggota (dipakai filter ledger DAN form Bayar Hutang) --
/// debounce 400ms, mirip pola `_cariAnggota` di `tab_topup.dart`.
class PilihAnggotaSheet extends StatefulWidget {
  const PilihAnggotaSheet({super.key});

  @override
  State<PilihAnggotaSheet> createState() => PilihAnggotaSheetState();
}

class PilihAnggotaSheetState extends State<PilihAnggotaSheet> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _hasil = [];
  bool _mencari = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _cari(String kata) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      if (kata.trim().length < 2) {
        setStateIfMounted(() => _hasil = []);
        return;
      }
      setStateIfMounted(() => _mencari = true);
      try {
        final res = await ApiClient.instance
            .aksi('anggota_list', {'keyword': kata.trim(), 'page_size': 20});
        final data =
            ((res['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        if (mounted) setStateIfMounted(() => _hasil = data);
      } finally {
        if (mounted) setStateIfMounted(() => _mencari = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            const Text('Pilih Anggota',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              onChanged: _cari,
              decoration: const InputDecoration(
                hintText: 'Ketik kode/nama anggota...',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            if (_mencari) const LinearProgressIndicator(),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: _hasil.length,
                itemBuilder: (context, i) {
                  final m = _hasil[i];
                  return ListTile(
                    title: Text('${m['nama'] ?? ''}'),
                    subtitle: Text('${m['kode'] ?? ''}'),
                    onTap: () => Navigator.of(context).pop(m),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
