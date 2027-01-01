import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../services/simpan_berkas_helper.dart';

/// Utilitas pencetakan PDF resmi & ekspor kartu/rekap **Poskestren Al-Bahjah Bogor / eMedik**:
/// 1. **SURAT KETERANGAN SAKIT (`SKS` — `001/PKS-SKS/<ROMAWI>/<TAHUN>`)** — 100% selaras
///    blanko cetak resmi `POSKESTREN AL-BAHJAH BOGOR` (`Jl. KH. Abdul Hamid Desa Sukamaju
///    Kec. Cibungbulang - Bogor`, `Yang bertanda tangan di bawah ini menerangkan bahwa :`,
///    `Nama, Tanggal Lahir, Jenis Kelamin, Divisi, Alamat, Diagnosa`, `Berhubungan dengan sakit
///    yang diderita perlu beristirahat di rumah / poskestren / ghurfah selama ... hari dari tanggal
///    ... sampai ...`, `Kepada yang berkepentingan diharap maklum.`, tanda tangan 2 atau 3 kolom
///    `Ketua Pondok`, `Petugas Poskestren`, `Yang memeriksa`, serta baris `Note:`).
/// 2. **SURAT IZIN SAKIT (`SIS` — `001/PKS-SIS/<ROMAWI>/<TAHUN>`)** — mendukung 2 sub-jenis resmi:
///    `Izin Santri Sakit Tidak Mengikuti Kegiatan` maupun `Surat Izin Perpulangan Santri Sakit`
///    (otomatis menampilkan 3 tanda tangan termasuk `Ketua Pondok`).
/// 3. **SURAT RUJUKAN (`SR` — `001/PKS-SR/<ROMAWI>/<TAHUN>`)** — 100% selaras blanko cetak resmi
///    (`SURAT RUJUKAN`, `Teman Sejawat Yth, [RS Tujuan]` di kanan atas, `Assalamu'alaikum wr.wb`,
///    `Saya yang bertanda tangan di bawah ini menerangkan bahwa : Nama, Tanggal Lahir, Jenis Kelamin,
///    Devisi`, `Memerlukan perawatan selanjutnya, dengan keadaan sebagai berikut : S / O / A / P`,
///    `Mohon bantuannya untuk perawatan selanjutnya.`, tanggal & `Yang memeriksa`).
/// 4. **KARTU STATUS REKAM MEDIS PASIEN (EMR)** & Ekspor CSV/Excel Kartu Status.
class PoskestrenPdfHelper {
  PoskestrenPdfHelper._();

  static String _teks(dynamic v, [String fallback = '-']) {
    final s = '${v ?? ''}'.trim();
    return s.isEmpty || s == 'null' ? fallback : s;
  }

  static String _formatTanggalIndo(String? iso) {
    final raw = (iso ?? '').trim();
    if (raw.isEmpty) {
      return DateFormat('dd MMMM yyyy', 'id_ID').format(DateTime.now());
    }
    try {
      final dt = DateTime.parse(raw.length >= 10 ? raw.substring(0, 10) : raw);
      return DateFormat('dd MMMM yyyy', 'id_ID').format(dt);
    } catch (_) {
      return raw;
    }
  }

  static String _formatTanggalLahirSurat(dynamic v) {
    final raw = '${v ?? ''}'.trim();
    if (raw.isEmpty || raw == 'null' || raw == '-') return '-';
    try {
      final dt = DateTime.parse(raw.length >= 10 ? raw.substring(0, 10) : raw);
      return DateFormat('dd MMMM yyyy', 'id_ID').format(dt);
    } catch (_) {
      return raw;
    }
  }

  static pw.Widget _kopPoskestren({String? lokasiCabang}) {
    final judulCabang = (lokasiCabang ?? '').trim().isEmpty
        ? 'POSKESTREN AL-BAHJAH BOGOR'
        : lokasiCabang!.trim().toUpperCase();
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Text(
          'YAYASAN AL-BAHJAH',
          style: pw.TextStyle(
            fontSize: 10.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.teal900,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          judulCabang,
          style: pw.TextStyle(
            fontSize: 15.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.green900,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          'Jl. KH. Abdul Hamid Desa Sukamaju Kec. Cibungbulang - Bogor',
          style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey800),
        ),
        pw.SizedBox(height: 6),
        pw.Container(height: 1.8, color: PdfColors.green900),
        pw.SizedBox(height: 1.5),
        pw.Container(height: 0.6, color: PdfColors.green800),
        pw.SizedBox(height: 14),
      ],
    );
  }

  static pw.Widget _barisIdentitas(String label, String nilai,
      {bool boldNilai = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2.5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 115,
            child: pw.Text(label, style: const pw.TextStyle(fontSize: 10.5)),
          ),
          pw.Text(':  ', style: const pw.TextStyle(fontSize: 10.5)),
          pw.Expanded(
            child: pw.Text(
              nilai,
              style: pw.TextStyle(
                fontSize: 10.5,
                fontWeight:
                    boldNilai ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Mencetak / menampilkan pratinjau PDF Surat Medis (`SKS`, `SR`, atau `SIS`/`SUI`)
  /// terlebih dahulu di layar sebelum dikirim ke printer, lengkap dengan tombol Simpan PDF & Cetak.
  static Future<void> cetakSuratMedis(
    BuildContext context,
    Map<String, dynamic> surat,
  ) async {
    final jenisRaw = '${surat['jenisSurat'] ?? surat['jenis_surat'] ?? 'SKS'}'
        .trim()
        .toUpperCase();
    final jenis = jenisRaw == 'SUI' ? 'SIS' : jenisRaw;
    final doc = pw.Document();

    if (jenis == 'SR') {
      doc.addPage(_bangunHalamanSuratRujukan(surat));
    } else {
      doc.addPage(
        _bangunHalamanSuratSakitAtauIzin(
          surat,
          isSuratIzin: jenis == 'SIS',
        ),
      );
    }

    final noSurat =
        _teks(surat['nomorSurat'] ?? surat['nomor_surat'], 'Surat_Medis')
            .replaceAll('/', '-');
    await tampilkanPratinjauAtauCetak(context, doc, '${jenis}_$noSurat.pdf');
  }

  static pw.Page _bangunHalamanSuratSakitAtauIzin(
    Map<String, dynamic> s, {
    required bool isSuratIzin,
  }) {
    final subJenis =
        '${s['subJenisIzin'] ?? s['sub_jenis_izin'] ?? ''}'.trim().toUpperCase();
    final tempatRaw =
        '${s['tempatIstirahat'] ?? s['tempat_istirahat'] ?? ''}'.trim();
    final isPerpulangan = subJenis == 'PERPULANGAN' ||
        tempatRaw.toLowerCase().contains('rumah') ||
        tempatRaw.toLowerCase().contains('pulang');

    final judul = !isSuratIzin
        ? 'SURAT KETERANGAN SAKIT'
        : (isPerpulangan
            ? 'SURAT IZIN SAKIT / PERPULANGAN SANTRI'
            : 'SURAT IZIN SAKIT KEGIATAN SANTRI');

    final defaultNomor =
        isSuratIzin ? '001/PKS-SIS/XII/2026' : '001/PKS-SKS/XII/2026';
    final nomor = _teks(s['nomorSurat'] ?? s['nomor_surat'], defaultNomor);
    final nama = _teks(s['namaPasien'] ?? s['nama_pasien'] ?? s['nama']);
    final noRm = _teks(s['noRm'] ?? s['no_rm']);
    final nik = _teks(s['nik'], '');
    final tglLahir = _formatTanggalLahirSurat(
        s['tanggalLahir'] ?? s['tanggal_lahir']);
    final genderRaw =
        _teks(s['gender'] ?? s['jenis_kelamin'], 'L').toUpperCase();
    final jk = genderRaw.startsWith('P') || genderRaw.contains('PEREMPUAN')
        ? 'Perempuan'
        : 'Laki-laki';
    final divisi = _teks(
      s['unitDivisi'] ?? s['devisi'] ?? s['unit_divisi'] ?? s['ghurfah'],
      'Pondok Pesantren Al-Bahjah Bogor',
    );
    final alamat = _teks(s['alamat'] ?? s['ghurfah'], '-');
    final diagnosa = _teks(s['diagnosa'] ?? s['diagnosaPenyakit']);
    final lamaHari = '${s['lamaHari'] ?? s['lama_hari'] ?? 1}';
    final mulai =
        _formatTanggalIndo('${s['tanggalMulai'] ?? s['tanggal_mulai'] ?? ''}');
    final selesai = _formatTanggalIndo(
        '${s['tanggalSelesai'] ?? s['tanggal_selesai'] ?? ''}');
    final tempatBersih = tempatRaw
        .replaceAll(
            RegExp(r'\s*/\s*ghurfah', caseSensitive: false), '')
        .replaceAll(
            RegExp(r'^ghurfah$', caseSensitive: false), 'poskestren')
        .trim();
    final tempatIstirahat = _teks(
      tempatBersih,
      isPerpulangan ? 'rumah' : 'poskestren',
    );
    final tanggalTerbit =
        _formatTanggalIndo('${s['tanggalSurat'] ?? s['tanggal_surat'] ?? ''}');
    final dokter = _teks(
      s['dokterPemeriksa'] ?? s['dokter_pemeriksa'],
      'dr. Agus Arifin',
    );
    final petugas = _teks(
      s['petugasPoskestren'] ?? s['dibuatOleh'] ?? s['dibuat_oleh'],
      'Petugas Poskestren',
    );
    final ketuaPondokRaw =
        '${s['ketuaPondok'] ?? s['ketua_pondok'] ?? ''}'.trim();
    final tampilTtdKetuaPondok =
        isPerpulangan || ketuaPondokRaw.isNotEmpty || s['ttdKetuaPondok'] == true;
    final labelKetuaPondok =
        ketuaPondokRaw.isEmpty ? '........................' : ketuaPondokRaw;
    final catatan = _teks(s['catatan'] ?? s['catatanTambahan'] ?? s['alasan'], '');

    return pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(44, 36, 44, 36),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _kopPoskestren(lokasiCabang: s['lokasiCabang']?.toString()),
          pw.Center(
            child: pw.Column(
              children: [
                pw.Text(
                  judul,
                  style: pw.TextStyle(
                    fontSize: 13.5,
                    fontWeight: pw.FontWeight.bold,
                    decoration: pw.TextDecoration.underline,
                  ),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Nomor : $nomor',
                  style: pw.TextStyle(
                    fontSize: 10.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            'Yang bertanda tangan di bawah ini menerangkan bahwa :',
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.SizedBox(height: 8),
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 12),
            child: pw.Column(
              children: [
                _barisIdentitas('No. Rekam Medis', noRm, boldNilai: true),
                _barisIdentitas('Nama', nama, boldNilai: true),
                if (nik.isNotEmpty && nik != '-')
                  _barisIdentitas('NIK', nik),
                _barisIdentitas('Tanggal Lahir', tglLahir),
                _barisIdentitas('Jenis Kelamin', jk),
                _barisIdentitas('Divisi', divisi),
                _barisIdentitas('Alamat', alamat),
                _barisIdentitas('Diagnosa', diagnosa, boldNilai: true),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            isSuratIzin && !isPerpulangan
                ? 'Berhubungan dengan sakit yang diderita perlu diberikan izin tidak mengikuti kegiatan pondok/sekolah '
                    'dan beristirahat di $tempatIstirahat selama $lamaHari hari dari tanggal $mulai sampai $selesai.'
                : 'Berhubungan dengan sakit yang diderita perlu beristirahat di $tempatIstirahat '
                    'selama $lamaHari hari dari tanggal $mulai sampai $selesai.',
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
            textAlign: pw.TextAlign.justify,
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            'Kepada yang berkepentingan diharap maklum.',
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.SizedBox(height: 28),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Bogor, $tanggalTerbit',
              style: const pw.TextStyle(fontSize: 10.5),
            ),
          ),
          pw.SizedBox(height: 12),
          if (tampilTtdKetuaPondok)
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.SizedBox(
                  width: 155,
                  child: pw.Column(
                    children: [
                      pw.Text('Ketua Pondok,',
                          style: const pw.TextStyle(fontSize: 10.5)),
                      pw.SizedBox(height: 54),
                      pw.Text(
                        '( $labelKetuaPondok )',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                            fontSize: 10, fontWeight: pw.FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(
                  width: 155,
                  child: pw.Column(
                    children: [
                      pw.Text('Petugas Poskestren,',
                          style: const pw.TextStyle(fontSize: 10.5)),
                      pw.SizedBox(height: 54),
                      pw.Text(
                        '( $petugas )',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                            fontSize: 10, fontWeight: pw.FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(
                  width: 155,
                  child: pw.Column(
                    children: [
                      pw.Text('Yang memeriksa,',
                          style: const pw.TextStyle(fontSize: 10.5)),
                      pw.SizedBox(height: 54),
                      pw.Text(
                        '( $dokter )',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                            fontSize: 10, fontWeight: pw.FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            )
          else
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.SizedBox(
                  width: 200,
                  child: pw.Column(
                    children: [
                      pw.Text('Petugas Poskestren,',
                          style: const pw.TextStyle(fontSize: 10.5)),
                      pw.SizedBox(height: 54),
                      pw.Text(
                        '( $petugas )',
                        style: pw.TextStyle(
                            fontSize: 10.5, fontWeight: pw.FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(
                  width: 200,
                  child: pw.Column(
                    children: [
                      pw.Text('Yang memeriksa,',
                          style: const pw.TextStyle(fontSize: 10.5)),
                      pw.SizedBox(height: 54),
                      pw.Text(
                        '( $dokter )',
                        style: pw.TextStyle(
                            fontSize: 10.5, fontWeight: pw.FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          if (catatan.isNotEmpty && catatan != '-') ...[
            pw.SizedBox(height: 22),
            pw.Text(
              'Note : $catatan',
              style: pw.TextStyle(
                fontSize: 10,
                fontStyle: pw.FontStyle.italic,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static pw.Page _bangunHalamanSuratRujukan(Map<String, dynamic> s) {
    final nomor =
        _teks(s['nomorSurat'] ?? s['nomor_surat'], '001/PKS-SR/XII/2026');
    final tujuanRs = _teks(
        s['tujuanRujukan'] ?? s['kepadaYth'] ?? s['tujuan_rujukan'],
        'RS Medika Dramaga');
    final poli = _teks(s['poliTujuan'] ?? s['poli_tujuan'], '');
    final nama = _teks(s['namaPasien'] ?? s['nama_pasien'] ?? s['nama']);
    final noRm = _teks(s['noRm'] ?? s['no_rm']);
    final nik = _teks(s['nik'], '');
    final tglLahir = _formatTanggalLahirSurat(
        s['tanggalLahir'] ?? s['tanggal_lahir']);
    final genderRaw =
        _teks(s['gender'] ?? s['jenis_kelamin'], 'L').toUpperCase();
    final jk = genderRaw.startsWith('P') || genderRaw.contains('PEREMPUAN')
        ? 'Perempuan'
        : 'Laki-laki';
    final divisi = _teks(
      s['unitDivisi'] ?? s['devisi'] ?? s['unit_divisi'] ?? s['ghurfah'],
      'Pondok Pesantren Al-Bahjah Bogor',
    );
    final soapS = _teks(s['soapS'] ?? s['anamnesa'] ?? s['alasan']);
    final soapO = _teks(s['soapO'] ?? s['pemeriksaanFisik']);
    final soapA = _teks(s['soapA'] ?? s['diagnosa']);
    final terapiRaw = _teks(s['soapP'] ?? s['terapiTindakan'] ?? s['catatan'], '');
    final soapP = [
      if (poli.isNotEmpty && poli != '-') 'Rujuk ke $poli',
      if (terapiRaw.isNotEmpty && terapiRaw != '-') terapiRaw,
    ].join(' — ');
    final tanggalTerbit =
        _formatTanggalIndo('${s['tanggalSurat'] ?? s['tanggal_surat'] ?? ''}');
    final dokter = _teks(
      s['dokterPemeriksa'] ?? s['dokter_pemeriksa'],
      'dr. Agus Arifin',
    );

    return pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(44, 36, 44, 36),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _kopPoskestren(lokasiCabang: s['lokasiCabang']?.toString()),
          pw.Center(
            child: pw.Column(
              children: [
                pw.Text(
                  'SURAT RUJUKAN',
                  style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                    decoration: pw.TextDecoration.underline,
                  ),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Nomor : $nomor',
                  style: pw.TextStyle(
                    fontSize: 10.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 220,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('Teman Sejawat Yth,',
                      style: const pw.TextStyle(fontSize: 10.5)),
                  pw.Text(
                    tujuanRs,
                    style: pw.TextStyle(
                        fontSize: 10.5, fontWeight: pw.FontWeight.bold),
                  ),
                  if (poli.isNotEmpty && poli != '-')
                    pw.Text('($poli)',
                        style: const pw.TextStyle(fontSize: 9.8)),
                ],
              ),
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            "Assalamu'alaikum wr.wb\nSaya yang bertanda tangan di bawah ini menerangkan bahwa :",
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
          ),
          pw.SizedBox(height: 8),
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 12),
            child: pw.Column(
              children: [
                _barisIdentitas('No. Rekam Medis', noRm, boldNilai: true),
                _barisIdentitas('Nama', nama, boldNilai: true),
                if (nik.isNotEmpty && nik != '-')
                  _barisIdentitas('NIK', nik),
                _barisIdentitas('Tanggal Lahir', tglLahir),
                _barisIdentitas('Jenis Kelamin', jk),
                _barisIdentitas('Devisi', divisi),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Memerlukan perawatan selanjutnya, dengan keadaan sebagai berikut :',
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.SizedBox(height: 6),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _barisIdentitas('S', soapS),
                _barisIdentitas('O', soapO),
                _barisIdentitas('A', soapA, boldNilai: true),
                _barisIdentitas('P', soapP.isEmpty ? '-' : soapP),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Mohon bantuannya untuk perawatan selanjutnya.',
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
          ),
          pw.SizedBox(height: 24),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 210,
              child: pw.Column(
                children: [
                  pw.Text('Bogor, $tanggalTerbit',
                      style: const pw.TextStyle(fontSize: 10.5)),
                  pw.SizedBox(height: 2),
                  pw.Text('Yang memeriksa',
                      style: const pw.TextStyle(fontSize: 10.5)),
                  pw.SizedBox(height: 54),
                  pw.Text(
                    '( $dokter )',
                    style: pw.TextStyle(
                        fontSize: 10.5, fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }


  /// Tampilkan pratinjau PDF terlebih dahulu di dalam dialog interaktif menggunakan
  /// [PdfPreview] bawaan `package:printing` (dilengkapi tombol **Simpan PDF** dan
  /// **Cetak ke Printer**), sehingga berkas tidak pernah langsung tercetak otomatis.
  static Future<void> tampilkanPratinjauAtauCetak(
    BuildContext context,
    pw.Document doc,
    String namaFile,
  ) async {
    final bytes = await doc.save();
    if (!context.mounted) {
      await Printing.layoutPdf(name: namaFile, onLayout: (_) async => bytes);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFF047857)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Pratinjau Dokumen — $namaFile',
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 720,
          height: 620,
          child: PdfPreview(
            pdfFileName: namaFile,
            canChangeOrientation: false,
            canChangePageFormat: false,
            canDebug: false,
            allowPrinting: true,
            allowSharing: true,
            build: (_) async => bytes,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              final simpanPath = await SimpanBerkasHelper.pilihLokasiSimpan(
                dialogTitle: 'Simpan Dokumen PDF',
                fileName: namaFile,
                allowedExtensions: const ['pdf'],
                bytesMobile: bytes,
              );
              if (simpanPath == null || simpanPath.isEmpty) return;
              if (!simpanPath.startsWith('content://')) {
                await File(simpanPath).writeAsBytes(bytes, flush: true);
              }
              if (ctx.mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text('PDF tersimpan: $simpanPath')),
                );
              }
            },
            icon: const Icon(Icons.download_outlined, size: 17),
            label: const Text('Simpan PDF'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Printing.layoutPdf(
                name: namaFile,
                onLayout: (_) async => bytes,
              );
            },
            icon: const Icon(Icons.print_outlined, size: 17),
            label: const Text('Cetak ke Printer'),
          ),
        ],
      ),
    );
  }

  /// Mencetak Kartu Status Rekam Medis (EMR) Pasien resmi dalam format PDF A4.
  static Future<void> cetakKartuStatusPasien(
    BuildContext context, {
    required Map<String, dynamic> pasien,
    List<Map<String, dynamic>> riwayatKunjungan = const [],
  }) async {
    final doc = pw.Document();
    final noRm = _teks(pasien['noRm'] ?? pasien['no_rm']);
    final nama = _teks(pasien['nama'] ?? pasien['namaPasien']);
    final kategori =
        _teks(pasien['kategori'] ?? pasien['kategoriMember'], 'SANTRI');
    final unit = _teks(pasien['unitDivisi'] ?? pasien['unitPendidikan']);
    final ghurfah = _teks(pasien['ghurfah'] ?? pasien['kamar']);
    final wali = _teks(pasien['namaWali']);
    final hpWali = _teks(pasien['hpWali'] ?? pasien['hp']);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
        build: (ctx) => [
          _kopPoskestren(),
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: PdfColors.green50,
              border: pw.Border.all(color: PdfColors.green800),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'KARTU STATUS REKAM MEDIS PASIEN (OFFICIAL EMR)',
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.green900,
                        ),
                      ),
                      pw.SizedBox(height: 6),
                      _barisIdentitas('Nomor Rekam Medis', noRm,
                          boldNilai: true),
                      _barisIdentitas('Nama Lengkap', nama, boldNilai: true),
                      _barisIdentitas(
                          'Kategori / ID / NIK',
                          [
                            kategori,
                            if ('${pasien['nis'] ?? ''}'.trim().isNotEmpty)
                              'ID: ${pasien['nis']}',
                            if ('${pasien['nik'] ?? ''}'.trim().isNotEmpty)
                              'NIK: ${pasien['nik']}',
                            if ('${pasien['tanggalLahir'] ?? ''}'
                                .trim()
                                .isNotEmpty)
                              'Lahir: ${_formatTanggalLahirSurat(pasien['tanggalLahir'])}',
                          ].join('  |  ')),
                      _barisIdentitas('Unit / Divisi', unit),
                      _barisIdentitas('Ghurfah / Kamar', ghurfah),
                      _barisIdentitas('Wali / Kontak', '$wali ($hpWali)'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Riwayat Pemeriksaan Klinis (SOAP & Diagnosa Standar Kemenkes ICD-10)',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          if (riwayatKunjungan.isEmpty)
            pw.Text('Belum ada riwayat kunjungan klinis tercatat.',
                style: const pw.TextStyle(fontSize: 10))
          else
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white),
              headerDecoration:
                  const pw.BoxDecoration(color: PdfColors.green800),
              cellStyle: const pw.TextStyle(fontSize: 8.5),
              headers: const [
                'Waktu',
                'Dokter',
                'Anamnesa (S)',
                'Diagnosa Kemenkes (A)',
                'Terapi / Resep (P)',
                'Rencana'
              ],
              data: riwayatKunjungan.map((k) {
                final resepList = (k['resepList'] as List?) ?? const [];
                final resepRingkas = resepList
                    .whereType<Map>()
                    .map((r) =>
                        '${r['namaObat'] ?? ''} (${r['qty'] ?? ''} ${r['aturanPakai'] ?? ''})')
                    .join('; ');
                final terapi = _teks(k['tindakanTerapi'] ?? k['soapP'], '');
                final gabungP = [
                  if (terapi.isNotEmpty && terapi != '-') terapi,
                  if (resepRingkas.isNotEmpty) 'Resep: $resepRingkas',
                ].join('\n');
                return [
                  _teks(k['waktuPeriksa'] ?? k['tanggalKunjungan']),
                  _teks(k['dokterPemeriksa']),
                  _teks(k['anamnesa'] ?? k['soapS']),
                  _teks(k['diagnosaDisplay'] ?? k['diagnosaNama']),
                  gabungP.isEmpty ? '-' : gabungP,
                  _teks((() { final raw = '${k['rencanaRawat'] ?? ''}'.trim(); final up = raw.toUpperCase(); if (up.isEmpty) return 'RAWAT JALAN'; if (up.contains('POSKESTREN') || up.contains('GHURFAH') || up.contains('GURFAH') || up.contains('OBSERVASI')) return 'Istirahat di Poskestren'; return raw; })(), 'RAWAT JALAN'),
                ];
              }).toList(),
            ),
        ],
      ),
    );

    await tampilkanPratinjauAtauCetak(
      context,
      doc,
      'Kartu_Status_${noRm.replaceAll('/', '-')}.pdf',
    );
  }

  /// Ekspor data Member/Kartu Status ke berkas `.csv` (kompatibel penuh Microsoft Excel UTF-8 BOM).
  static Future<void> eksporCsvExcel(
    BuildContext context, {
    required String namaFileDefault,
    required List<String> header,
    required List<List<String>> baris,
  }) async {
    final sb = StringBuffer('\uFEFF');
    String kutip(String s) => '"${s.replaceAll('"', '""')}"';
    sb.writeln(header.map(kutip).join(','));
    for (final r in baris) {
      sb.writeln(r.map(kutip).join(','));
    }

    final yaPratinjau = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Pratinjau CSV: $namaFileDefault'),
        content: SizedBox(
          width: 640,
          height: 420,
          child: SingleChildScrollView(
            child: SelectableText(
              sb.toString(),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (yaPratinjau != true) return;

    final lokasiSimpan = await SimpanBerkasHelper.pilihLokasiSimpan(
      dialogTitle: 'Simpan Ekspor Excel (CSV)',
      fileName: namaFileDefault.endsWith('.csv')
          ? namaFileDefault
          : '$namaFileDefault.csv',
      allowedExtensions: const ['csv'],
    );
    if (lokasiSimpan == null || lokasiSimpan.trim().isEmpty) return;
    final file = File(lokasiSimpan);
    await file.writeAsBytes(utf8.encode(sb.toString()), flush: true);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Berkas berhasil disimpan: ${file.path}')),
    );
  }
}
