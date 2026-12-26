import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Utilitas pencetakan PDF resmi & ekspor kartu/rekap **Poskestren Al-Bahjah Bogor / eMedik**:
/// 1. **SURAT KETERANGAN SAKIT (`SKS`)** — 100% selaras template `Surat Keterangan Sakit.docx`
///    (`Nomor : .../PKP/.../20...`, `POSKESTREN AL-BAHJAH BOGOR`, `Assalamu’alaikum wr.wb`,
///    `Nama, Tanggal Lahir, Jenis Kelamin, Devisi, Alamat, Diagnosa`, durasi istirahat di
///    `rumah/ poskestren/ gurfah`, tanda tangan `Petugas Poskestren` & `Yang memeriksa`).
/// 2. **SURAT RUJUKAN (`SR`)** — 100% selaras template `Surat Rujukan (1).docx`
///    (`SURAT RUJUKAN`, `Nomor : .../PKP-SR/.../20...`, `Teman Sejawat Yth,`,
///    `Nama, Tanggal Lahir, Jenis Kelamin, Devisi`, `S : / O : / A : / P :`,
///    `Mohon bantuannya untuk perawatan selanjutnya.`, tanda tangan `Yang memeriksa`).
/// 3. **SURAT IZIN SAKIT / PERPULANGAN SANTRI (`SUI`)**.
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
            fontSize: 11,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.teal900,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          judulCabang,
          style: pw.TextStyle(
            fontSize: 15,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.green900,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          'Layanan Kesehatan Pondok Pesantren, Santri, Pejuang & Masyarakat',
          style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700),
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

  /// Mencetak / menampilkan pratinjau PDF Surat Medis (`SKS`, `SR`, atau `SUI`).
  static Future<void> cetakSuratMedis(
    BuildContext context,
    Map<String, dynamic> surat,
  ) async {
    final jenis = '${surat['jenisSurat'] ?? surat['jenis_surat'] ?? 'SKS'}'
        .trim()
        .toUpperCase();
    final doc = pw.Document();

    if (jenis == 'SR') {
      doc.addPage(_bangunHalamanSuratRujukan(surat));
    } else {
      doc.addPage(_bangunHalamanSuratSakitAtauIzin(surat, isIzinPulang: jenis == 'SUI'));
    }

    final noSurat = _teks(surat['nomorSurat'] ?? surat['nomor_surat'], 'Surat_Medis')
        .replaceAll('/', '-');
    await Printing.layoutPdf(
      name: '${jenis}_$noSurat.pdf',
      onLayout: (_) async => doc.save(),
    );
  }

  static pw.Page _bangunHalamanSuratSakitAtauIzin(
    Map<String, dynamic> s, {
    required bool isIzinPulang,
  }) {
    final judul = isIzinPulang
        ? 'SURAT IZIN SAKIT / PERPULANGAN SANTRI'
        : 'SURAT KETERANGAN SAKIT';
    final nomor = _teks(s['nomorSurat'] ?? s['nomor_surat'], '001/PKP/XII/2026');
    final nama = _teks(s['namaPasien'] ?? s['nama_pasien'] ?? s['nama']);
    final noRm = _teks(s['noRm'] ?? s['no_rm']);
    final tglLahir = _teks(s['tanggalLahir'] ?? s['tanggal_lahir']);
    final genderRaw = _teks(s['gender'] ?? s['jenis_kelamin'], 'L').toUpperCase();
    final jk = genderRaw.startsWith('P') || genderRaw.contains('PEREMPUAN')
        ? 'Perempuan (Akhwat)'
        : 'Laki-laki (Ikhwan)';
    final divisi = _teks(
      s['unitDivisi'] ?? s['unit_divisi'] ?? s['ghurfah'],
      'Pondok Pesantren Al-Bahjah Bogor',
    );
    final alamat = _teks(s['alamat'] ?? s['ghurfah'], '-');
    final diagnosa = _teks(s['diagnosa'] ?? s['diagnosaPenyakit']);
    final lamaHari = '${s['lamaHari'] ?? s['lama_hari'] ?? 3}';
    final mulai = _formatTanggalIndo('${s['tanggalMulai'] ?? s['tanggal_mulai'] ?? ''}');
    final selesai =
        _formatTanggalIndo('${s['tanggalSelesai'] ?? s['tanggal_selesai'] ?? ''}');
    final tempatIstirahat = _teks(
      s['tempatIstirahat'] ?? s['tempat_istirahat'],
      isIzinPulang ? 'rumah (perpulangan santri sakit)' : 'poskestren / ghurfah',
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

    return pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(44, 38, 44, 38),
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
          pw.SizedBox(height: 18),
          pw.Text(
            'Assalamu’alaikum wr.wb',
            style: pw.TextStyle(
              fontSize: 10.5,
              fontStyle: pw.FontStyle.italic,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 8),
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
                _barisIdentitas('Tanggal Lahir', tglLahir),
                _barisIdentitas('Jenis Kelamin', jk),
                _barisIdentitas('Devisi / Unit', divisi),
                _barisIdentitas('Alamat / Ghurfah', alamat),
                _barisIdentitas('Diagnosa', diagnosa, boldNilai: true),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Berhubungan dengan sakit yang diderita perlu beristirahat di $tempatIstirahat '
            'selama $lamaHari hari, mulai dari tanggal $mulai s/d $selesai.',
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
            textAlign: pw.TextAlign.justify,
          ),
          if (_teks(s['catatan'] ?? s['alasan'], '').isNotEmpty &&
              _teks(s['catatan'] ?? s['alasan'], '-') != '-') ...[
            pw.SizedBox(height: 8),
            pw.Text(
              'Catatan Medis : ${_teks(s['catatan'] ?? s['alasan'])}',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
          pw.SizedBox(height: 10),
          pw.Text(
            'Demikian surat keterangan ini dibuat dengan sebenarnya agar dapat dipergunakan sebagaimana mestinya.',
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Wassalamu’alaikum wr.wb',
            style: pw.TextStyle(
              fontSize: 10.5,
              fontStyle: pw.FontStyle.italic,
              fontWeight: pw.FontWeight.bold,
            ),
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
        ],
      ),
    );
  }

  static pw.Page _bangunHalamanSuratRujukan(Map<String, dynamic> s) {
    final nomor =
        _teks(s['nomorSurat'] ?? s['nomor_surat'], '001/PKP-SR/XII/2026');
    final tujuanRs = _teks(
        s['tujuanRujukan'] ?? s['tujuan_rujukan'], 'Rumah Sakit Rujukan');
    final poli = _teks(s['poliTujuan'] ?? s['poli_tujuan'], 'Poli Spesialis / IGD');
    final nama = _teks(s['namaPasien'] ?? s['nama_pasien'] ?? s['nama']);
    final noRm = _teks(s['noRm'] ?? s['no_rm']);
    final tglLahir = _teks(s['tanggalLahir'] ?? s['tanggal_lahir']);
    final genderRaw = _teks(s['gender'] ?? s['jenis_kelamin'], 'L').toUpperCase();
    final jk = genderRaw.startsWith('P') || genderRaw.contains('PEREMPUAN')
        ? 'Perempuan (Akhwat)'
        : 'Laki-laki (Ikhwan)';
    final divisi = _teks(
      s['unitDivisi'] ?? s['unit_divisi'] ?? s['ghurfah'],
      'Pondok Pesantren Al-Bahjah Bogor',
    );
    final soapS = _teks(s['soapS'] ?? s['anamnesa'] ?? s['alasan']);
    final soapO = _teks(s['soapO'] ?? s['pemeriksaanFisik']);
    final soapA = _teks(s['soapA'] ?? s['diagnosa']);
    final soapP = _teks(s['soapP'] ?? s['terapiTindakan'] ?? s['catatan']);
    final tanggalTerbit =
        _formatTanggalIndo('${s['tanggalSurat'] ?? s['tanggal_surat'] ?? ''}');
    final dokter = _teks(
      s['dokterPemeriksa'] ?? s['dokter_pemeriksa'],
      'dr. Agus Arifin',
    );

    return pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(44, 38, 44, 38),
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
          pw.SizedBox(height: 16),
          pw.Text('Kepada Yth.', style: const pw.TextStyle(fontSize: 10.5)),
          pw.Text(
            'Teman Sejawat Dokter $poli',
            style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            'di $tujuanRs',
            style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Assalamu’alaikum wr.wb,\nTeman Sejawat Yth, mohon pemeriksaan dan penanganan lebih lanjut terhadap pasien :',
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
          ),
          pw.SizedBox(height: 8),
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 12),
            child: pw.Column(
              children: [
                _barisIdentitas('No. Rekam Medis', noRm, boldNilai: true),
                _barisIdentitas('Nama', nama, boldNilai: true),
                _barisIdentitas('Tanggal Lahir', tglLahir),
                _barisIdentitas('Jenis Kelamin', jk),
                _barisIdentitas('Devisi / Unit', divisi),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'Ringkasan Pemeriksaan Klinis (SOAP) :',
                  style: pw.TextStyle(
                      fontSize: 10.5, fontWeight: pw.FontWeight.bold),
                ),
                pw.SizedBox(height: 6),
                _barisIdentitas('S (Anamnesa)', soapS),
                _barisIdentitas('O (Pem. Fisik)', soapO),
                _barisIdentitas('A (Diagnosa ICD-10)', soapA, boldNilai: true),
                _barisIdentitas('P (Terapi Awal)', soapP),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Mohon bantuannya untuk perawatan selanjutnya. Atas perhatian dan kerja sama Teman Sejawat kami ucapkan terima kasih.',
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 3),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Wassalamu’alaikum wr.wb',
            style: pw.TextStyle(
                fontSize: 10.5,
                fontStyle: pw.FontStyle.italic,
                fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 26),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 210,
              child: pw.Column(
                children: [
                  pw.Text('Bogor, $tanggalTerbit',
                      style: const pw.TextStyle(fontSize: 10.5)),
                  pw.SizedBox(height: 2),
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
    final kategori = _teks(pasien['kategori'] ?? pasien['kategoriMember'], 'SANTRI');
    final nisNik = _teks(pasien['nis'] ?? pasien['nomorIdentitas'] ?? pasien['nik']);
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
                      _barisIdentitas('Nomor Rekam Medis', noRm, boldNilai: true),
                      _barisIdentitas('Nama Lengkap', nama, boldNilai: true),
                      _barisIdentitas('Kategori / NIS-NIK', '$kategori  |  $nisNik'),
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
              headerStyle:
                  pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.green800),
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
                  _teks(k['rencanaRawat'], 'RAWAT JALAN'),
                ];
              }).toList(),
            ),
        ],
      ),
    );

    await Printing.layoutPdf(
      name: 'Kartu_Status_${noRm.replaceAll('/', '-')}.pdf',
      onLayout: (_) async => doc.save(),
    );
  }

  /// Ekspor data Member/Kartu Status ke berkas `.csv` (kompatibel penuh Microsoft Excel UTF-8 BOM).
  static Future<void> eksporCsvExcel(
    BuildContext context, {
    required String namaFileDefault,
    required List<String> header,
    required List<List<String>> baris,
  }) async {
    final sb = StringBuffer('\uFEFF'); // UTF-8 BOM agar Excel langsung rapi per kolom
    String kutip(String s) => '"${s.replaceAll('"', '""')}"';
    sb.writeln(header.map(kutip).join(','));
    for (final r in baris) {
      sb.writeln(r.map(kutip).join(','));
    }

    final lokasiSimpan = await FilePicker.platform.saveFile(
      dialogTitle: 'Simpan Ekspor Excel (CSV)',
      fileName: namaFileDefault.endsWith('.csv')
          ? namaFileDefault
          : '$namaFileDefault.csv',
      type: FileType.custom,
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
