import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// PDF dan format spooler harus memakai ukuran kertas thermal yang sama.
Future<(pw.Document, PdfPageFormat)> buatPdfLaporanTutupKas(
  Map<String, dynamic> laporan, {
  required double lebarMm,
  bool shiftBerjalan = false,
}) async {
  final rupiah =
      NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
  num angka(String key) => laporan[key] is num ? laporan[key] as num : 0;
  String teks(String key) => laporan[key]?.toString() ?? '';
  final metode = ((laporan['metodePembayaran'] as List?) ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
  final mutasiKas = ((laporan['daftarMutasiKas'] as List?) ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
  final kasMasuk = angka('kasMasuk');
  final kasKeluar =
      laporan.containsKey('kasKeluar') ? angka('kasKeluar') : angka('biaya');
  final lebar = lebarMm * PdfPageFormat.mm;
  final dokumen = pw.Document();

  // Ruang margin aman untuk printer thermal 58mm & 80mm agar digit kanan tidak terpotong
  final marginKiriMm = lebarMm <= 58 ? 2.5 : 4.0;
  final marginKananMm = lebarMm <= 58 ? 5.5 : 7.0;
  final ukuranFont = lebarMm <= 58 ? 7.0 : 8.0;

  pw.Widget baris(String nama, String nilai, {bool tebal = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Text(
                nama,
                style: pw.TextStyle(
                  fontSize: ukuranFont,
                  fontWeight: tebal ? pw.FontWeight.bold : null,
                ),
              ),
            ),
            pw.SizedBox(width: 4),
            pw.SizedBox(
              height: ukuranFont + 2,
              width:
                  (lebar - (marginKiriMm + marginKananMm) * PdfPageFormat.mm) *
                      0.48,
              child: pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                  nilai,
                  textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(
                    fontSize: ukuranFont,
                    fontWeight: tebal ? pw.FontWeight.bold : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  final format = PdfPageFormat(
    lebar,
    // Roll thermal mengikuti tinggi isi, termasuk nama metode yang membungkus.
    double.infinity,
    marginLeft: marginKiriMm * PdfPageFormat.mm,
    marginRight: marginKananMm * PdfPageFormat.mm,
    marginTop: 3 * PdfPageFormat.mm,
    marginBottom: 3 * PdfPageFormat.mm,
  );
  dokumen.addPage(pw.Page(
    pageFormat: format,
    build: (_) =>
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      if (teks('namaToko').trim().isNotEmpty)
        pw.Center(
            child: pw.Text(teks('namaToko'),
                style: pw.TextStyle(
                    fontSize: ukuranFont + 1.5,
                    fontWeight: pw.FontWeight.bold))),
      pw.Center(
          child: pw.Text(
              shiftBerjalan ? 'LAPORAN SHIFT' : 'LAPORAN TUTUP KAS',
              style: pw.TextStyle(
                  fontSize: ukuranFont + 1.5, fontWeight: pw.FontWeight.bold))),
      pw.Divider(thickness: 0.5),
      pw.Text('Kasir : ${teks('namaKasir')}',
          style: pw.TextStyle(fontSize: ukuranFont)),
      pw.Text('Buka  : ${teks('waktuBuka').replaceFirst('T', ' ')}',
          style: pw.TextStyle(fontSize: ukuranFont)),
      pw.Text(
          '${shiftBerjalan ? 'Cetak' : 'Tutup'} : ${teks('waktuTutup').replaceFirst('T', ' ')}',
          style: pw.TextStyle(fontSize: ukuranFont)),
      pw.Divider(thickness: 0.5),
      baris('Produk Terjual', angka('produkTerjualQty').round().toString()),
      baris('Produk Refund', angka('produkRefundQty').round().toString()),
      pw.Divider(thickness: 0.5),
      baris('Modal Awal', rupiah.format(angka('modalAwal'))),
      baris('Penjualan Tunai', rupiah.format(angka('penjualanTunai'))),
      if (((laporan['rincianPerTanggal'] as List?)?.length ?? 0) > 1)
        ...((laporan['rincianPerTanggal'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .map((rt) => baris(
                  '  * Tunai ${rt['tanggal'] ?? '-'}',
                  rupiah.format(rt['penjualanTunai'] ?? 0),
                )),
      if (angka('returTunai') > 0)
        baris('Retur Tunai', rupiah.format(angka('returTunai'))),
      baris('Kas Masuk', rupiah.format(kasMasuk)),
      baris('Kas Keluar', rupiah.format(kasKeluar)),
      baris('Kas Seharusnya', rupiah.format(angka('kasSeharusnya')),
          tebal: true),
      if (!shiftBerjalan) ...[
        baris('Kas Fisik Tunai', rupiah.format(angka('jumlahKasTunai'))),
        baris('Selisih', rupiah.format(angka('selisih')), tebal: true),
      ],
      if (mutasiKas.isNotEmpty) ...[
        pw.Divider(thickness: 0.5),
        pw.Text('KAS KELUAR / KAS MASUK',
            style: pw.TextStyle(
                fontSize: ukuranFont, fontWeight: pw.FontWeight.bold)),
        ...mutasiKas.map((mk) => baris(
              '${(mk['jenis']?.toString().toUpperCase() == 'MASUK') ? '+' : '-'} ${mk['kategori'] ?? '-'}${(mk['keterangan']?.toString().trim().isNotEmpty ?? false) ? ' (${mk['keterangan']})' : ''}',
              rupiah.format(mk['nominal'] ?? 0),
            )),
      ],
      if (angka('returPenjualan') > 0) ...[
        pw.Divider(thickness: 0.5),
        baris('Retur Penjualan', rupiah.format(angka('returPenjualan'))),
      ],
      pw.Divider(thickness: 0.5),
      ...metode.expand((m) {
        final sub = ((m['rincianUnit'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e));
        return [
          baris('${m['nama'] ?? '-'} (${m['jumlahTransaksi'] ?? 0}x)',
              rupiah.format(m['total'] ?? 0)),
          ...sub.map((u) => baris(
              '  - ${u['nama'] ?? '-'} (${u['jumlahTransaksi'] ?? 0}x)',
              rupiah.format(u['total'] ?? 0))),
        ];
      }),
      if (metode.isNotEmpty) pw.Divider(thickness: 0.5),
      baris('Jml Transaksi', angka('jumlahTransaksi').toString(), tebal: true),
      baris('Total Penjualan', rupiah.format(angka('totalTransaksi')),
          tebal: true),
      if (laporan['kontrolAyam'] is Map &&
          (laporan['kontrolAyam'] as Map)['adaIsian'] == true) ...[
        pw.Divider(thickness: 0.5),
        pw.Text('GORENG AYAM & SISA WARMER',
            style: pw.TextStyle(
                fontSize: ukuranFont, fontWeight: pw.FontWeight.bold)),
        ...(() {
          final ka = Map<String, dynamic>.from(laporan['kontrolAyam'] as Map);
          final gBag = (ka['totalGorengBag'] as num?)?.toDouble() ?? 0;
          final gPcs = ((ka['totalGorengPcs'] as num?)?.toDouble() ?? 0).round();
          final gPot =
              ((ka['totalGorengPotong'] as num?)?.toDouble() ?? 0).round();
          final sPot =
              ((ka['totalSisaPotong'] as num?)?.toDouble() ?? 0).round();
          final sAb =
              ((ka['totalSisaPotongAb'] as num?)?.toDouble() ?? 0).round();
          final sAk =
              ((ka['totalSisaPotongAk'] as num?)?.toDouble() ?? 0).round();
          final wK =
              ((ka['terbuangKertasNasi'] as num?)?.toDouble() ?? 0).round();
          final wN = (ka['terbuangNasi'] as num?)?.toDouble() ?? 0;
          final wL = '${ka['terbuangLain'] ?? ''}'.trim();
          return <pw.Widget>[
            baris('Total Goreng',
                '${gBag == gBag.roundToDouble() ? gBag.toInt() : gBag} Bag+$gPcs Pcs ($gPot Pot)'),
            baris('Sisa Warmer', '$sPot Pot (AB:$sAb AK:$sAk)'),
            if (wK > 0 || wN > 0 || wL.isNotEmpty)
              baris('Terbuang',
                  'Krt:$wK Ns:$wN${wL.isNotEmpty ? ' ($wL)' : ''}'),
          ];
        })(),
      ],
    ]),
  ));
  await dokumen.save();
  return (dokumen, dokumen.document.pdfPageList.pages.single.pageFormat);
}
