import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api_client.dart';
import '../../sesi.dart';
import '../../services/dynamic_report.dart';
import '../../services/master_offline.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/app_error_info.dart';
import '../../widgets/safe_state.dart';

double _angkaSaldoVoucher(dynamic nilai) => (nilai as num?)?.toDouble() ?? 0;

/// Menentukan kelompok voucher anggota (`SANTRI`, `PEJUANG`, atau `LAINNYA`)
/// berdasarkan field `kategoriVoucher`, `tipeNama`, `unit`, maupun format
/// kode anggota.
///
/// Mendukung data server baru yang menyertakan `kategoriVoucher` dan `tipeNama`
/// sekaligus fallback cerdas pada cache/server lama agar filter **Santri / Siswa**
/// dan **Pejuang / Pegawai** tetap akurat di seluruh mode.
/// Menentukan kode jenis kelamin anggota (`'P'` untuk Banat/Perempuan, `'L'`
/// untuk Banin/Laki-laki, atau `''` bila belum tercatat) dari field server
/// `jenisKelamin` maupun fallback nama unit/cabang/tipe.
String klasifikasiKelaminVoucher(Map<String, dynamic> baris) {
  final jk = '${baris['jenisKelamin'] ?? ''}'.trim().toUpperCase();
  if (jk == 'P' ||
      jk.startsWith('PEREMPUAN') ||
      jk.contains('BANAT') ||
      jk.contains('PUTRI')) {
    return 'P';
  }
  if (jk == 'L' ||
      jk.startsWith('LAKI') ||
      jk.contains('BANIN') ||
      jk.contains('PUTRA')) {
    return 'L';
  }
  final gabung =
      '${baris['unitAnggota'] ?? baris['unit'] ?? ''} ${baris['cabangNama'] ?? ''} ${baris['tipeNama'] ?? ''} ${baris['jenisNama'] ?? ''}'
          .toLowerCase();
  if (gabung.contains('banat') ||
      gabung.contains('putri') ||
      gabung.contains('perempuan') ||
      gabung.contains('akhwat')) {
    return 'P';
  }
  if (gabung.contains('banin') ||
      gabung.contains('putra') ||
      gabung.contains('ikhwan')) {
    return 'L';
  }
  return '';
}

/// Menyaring rekap saldo voucher berdasarkan pilihan Cabang/Unit dan Banin/Banat.
@visibleForTesting
bool cocokFilterCabangDanKelaminVoucher(
  Map<String, dynamic> r, {
  required String filterCabangUnit,
  required String filterKelamin,
}) {
  final jk = klasifikasiKelaminVoucher(r);
  if (filterKelamin == 'P' && jk != 'P') return false;
  if (filterKelamin == 'L' && jk != 'L') return false;
  if (filterCabangUnit != 'SEMUA') {
    final u = '${r['unit'] ?? r['unitAnggota'] ?? ''}'.trim().toLowerCase();
    final c = '${r['cabangNama'] ?? ''}'.trim().toLowerCase();
    if (filterCabangUnit == 'PRESET:CIREBON1') {
      final cocokCrb1 = u.contains('cirebon 1') ||
          c.contains('cirebon 1') ||
          u.contains('cirebon1') ||
          c.contains('cirebon1');
      if (!cocokCrb1) return false;
    } else {
      final target = filterCabangUnit.toLowerCase();
      if (u != target && c != target) return false;
    }
  }
  return true;
}

String klasifikasiKategoriVoucher(Map<String, dynamic> baris) {
  final katRaw = '${baris['kategoriVoucher'] ?? ''}'.trim().toUpperCase();
  if (katRaw == 'SANTRI' || katRaw == 'PEJUANG') return katRaw;

  final tipe = '${baris['tipeNama'] ?? ''}'.trim().toLowerCase();
  if (tipe.contains('siswa') ||
      tipe.contains('santri') ||
      tipe.contains('mahasiswa')) {
    return 'SANTRI';
  }
  if (tipe.contains('pegawai') ||
      tipe.contains('pejuang') ||
      tipe.contains('guru') ||
      tipe.contains('dosen') ||
      tipe.contains('karyawan')) {
    return 'PEJUANG';
  }

  final unit = '${baris['unitAnggota'] ?? baris['unit'] ?? ''}'.trim().toLowerCase();
  if (unit.contains('smp') ||
      unit.contains('sma') ||
      unit.contains('smk') ||
      unit.contains('sd') ||
      unit.contains('mts') ||
      unit.contains('ma ') ||
      unit.contains('santri') ||
      unit.contains('kelas')) {
    return 'SANTRI';
  }
  if (unit.contains('divisi') ||
      unit.contains('pejuang') ||
      unit.contains('pegawai') ||
      unit.contains('guru') ||
      unit.contains('yayasan')) {
    return 'PEJUANG';
  }
  return katRaw.isNotEmpty ? katRaw : 'LAINNYA';
}

/// Mengubah baris mutasi menjadi satu saldo per anggota.
///
/// Server baru menyertakan [saldoAwalResmi] dan [saldoAkhirResmi] yang memakai
/// formula saldo kasir (termasuk voucher kedaluwarsa dan pembayaran split),
/// serta [tipeNama] dan [kategoriVoucher] untuk pemisahan saldo Santri/Siswa
/// dan Pejuang/Pegawai.
/// Fallback ke field lama dipertahankan agar aplikasi tetap kompatibel ketika
/// backend belum diperbarui.
@visibleForTesting
List<Map<String, dynamic>> rekapSaldoVoucherDariMutasi(
    List<Map<String, dynamic>> mutasi) {
  final peta = <String, Map<String, dynamic>>{};
  for (final m in mutasi) {
    final kunci = '${m['idAnggota'] ?? m['namaAnggota'] ?? '-'}';
    final saldoAwalResmi = m['saldoAwalResmi'];
    final saldoAkhirResmi = m['saldoAkhirResmi'];
    final entri = peta.putIfAbsent(
        kunci,
        () => <String, dynamic>{
              'idAnggota': m['idAnggota'],
              'namaAnggota': '${m['namaAnggota'] ?? '-'}',
              'unit': '${m['unitAnggota'] ?? m['unit'] ?? ''}',
              'cabangNama': '${m['cabangNama'] ?? ''}',
              'jenisKelamin': klasifikasiKelaminVoucher(m),
              'tipeNama': '${m['tipeNama'] ?? ''}',
              'jenisNama': '${m['jenisNama'] ?? ''}',
              'kategoriVoucher': klasifikasiKategoriVoucher(m),
              'saldoAwal': saldoAwalResmi is num
                  ? saldoAwalResmi.toDouble()
                  : _angkaSaldoVoucher(m['saldoAwal']),
              'masuk': 0.0,
              'keluar': 0.0,
              'saldoAkhir': 0.0,
              'jumlahTransaksi': 0,
            });
    if ('${entri['unit'] ?? ''}'.trim().isEmpty &&
        '${m['unitAnggota'] ?? m['unit'] ?? ''}'.trim().isNotEmpty) {
      entri['unit'] = '${m['unitAnggota'] ?? m['unit'] ?? ''}';
    }
    if ('${entri['tipeNama'] ?? ''}'.trim().isEmpty &&
        '${m['tipeNama'] ?? ''}'.trim().isNotEmpty) {
      entri['tipeNama'] = '${m['tipeNama']}'.trim();
    }
    if ('${entri['jenisNama'] ?? ''}'.trim().isEmpty &&
        '${m['jenisNama'] ?? ''}'.trim().isNotEmpty) {
      entri['jenisNama'] = '${m['jenisNama']}'.trim();
    }
    if ('${entri['cabangNama'] ?? ''}'.trim().isEmpty &&
        '${m['cabangNama'] ?? ''}'.trim().isNotEmpty) {
      entri['cabangNama'] = '${m['cabangNama']}'.trim();
    }
    if ('${entri['jenisKelamin'] ?? ''}'.trim().isEmpty) {
      final jkBaru = klasifikasiKelaminVoucher(m);
      if (jkBaru.isNotEmpty) entri['jenisKelamin'] = jkBaru;
    }
    if ('${entri['kategoriVoucher'] ?? 'LAINNYA'}' == 'LAINNYA') {
      final katBaru = klasifikasiKategoriVoucher(m);
      if (katBaru != 'LAINNYA') entri['kategoriVoucher'] = katBaru;
    }
    entri['masuk'] =
        (entri['masuk'] as double) + _angkaSaldoVoucher(m['masuk']);
    entri['keluar'] =
        (entri['keluar'] as double) + _angkaSaldoVoucher(m['keluar']);
    entri['saldoAkhir'] = saldoAkhirResmi is num
        ? saldoAkhirResmi.toDouble()
        : _angkaSaldoVoucher(m['saldoPerPenabung']);
    entri['jumlahTransaksi'] = (entri['jumlahTransaksi'] as int) + 1;
  }

  // Bila saldo resmi berbeda dari mutasi mentah, selisihnya adalah perubahan
  // non-transaksi (umumnya voucher/cashback kedaluwarsa). Masukkan sebagai
  // koreksi masuk/keluar supaya Saldo Awal + Masuk - Keluar = Saldo Akhir.
  for (final entri in peta.values) {
    final seharusnya = (entri['saldoAwal'] as double) +
        (entri['masuk'] as double) -
        (entri['keluar'] as double);
    final penyesuaian = (entri['saldoAkhir'] as double) - seharusnya;
    if (penyesuaian > 0.005) {
      entri['masuk'] = (entri['masuk'] as double) + penyesuaian;
    } else if (penyesuaian < -0.005) {
      entri['keluar'] = (entri['keluar'] as double) - penyesuaian;
    }
  }
  return peta.values.toList();
}

/// Tab "Saldo Voucher" -- daftar SALDO AKHIR voucher/tabungan tiap anggota
/// (pegawai) pada rentang tanggal terpilih. Mengklik satu anggota membuka
/// riwayat transaksi voucher miliknya.
///
/// Sengaja TIDAK menambah aksi server baru: memakai `mutasi_tabungan_list`
/// yang sudah mengembalikan rekap per anggota sekaligus baris mutasinya,
/// sehingga saldo di halaman ini dijamin identik dengan tab Mutasi Voucher --
/// satu sumber angka, bukan dua rumus yang bisa berbeda.
///
/// Unduhan memakai DynamicReportDesigner yang sama dengan Laporan Transaksi
/// (Preview, Atur Model, PDF, Excel, Word) sehingga kolom dan judulnya dapat
/// dikustomisasi pengguna.
class AnggotaTabSaldoVoucher extends StatefulWidget {
  const AnggotaTabSaldoVoucher({super.key});

  @override
  State<AnggotaTabSaldoVoucher> createState() => _AnggotaTabSaldoVoucherState();
}

class _AnggotaTabSaldoVoucherState extends State<AnggotaTabSaldoVoucher> {
  static final _fmtRp =
      NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
  static final _fmtTgl = DateFormat('yyyy-MM-dd');
  static final _fmtTglTampil = DateFormat('dd/MM/yy');

  late DateTime _dari;
  late DateTime _sampai;
  bool _memuat = true;
  bool _menyegarkanLatar = false;
  String? _galat;
  String _cari = '';
  /// Filter kategori/tipe member pada daftar Saldo Voucher:
  /// `'SEMUA'`, `'SANTRI'` (Santri / Siswa), `'PEJUANG'` (Pejuang / Pegawai),
  /// `'LAINNYA'`, atau `'TIPE:<nama>'` untuk salah satu Tipe Member spesifik.
  String _filterKategori = 'SEMUA';
  String _filterCabangUnit = 'SEMUA';
  String _filterKelamin = 'SEMUA';
  bool _menyiapkanLaporan = false;
  bool _dataOffline = false;
  DateTime? _terakhirDiperbarui;
  DynamicReportModel? _modelLaporan;

  List<Map<String, dynamic>> _mutasi = [];

  @override
  void initState() {
    super.initState();
    final kini = DateTime.now();
    // Default 3 bulan terakhir (awal semester) agar mutasi voucher pejuang/santri tampil lengkap
    _dari = DateTime(kini.year, kini.month - 2, 1);
    _sampai = DateTime(kini.year, kini.month, kini.day);
    _muat();
  }

  /// Memuat daftar Saldo Voucher dengan pola Optimistic UI (Stale-While-Revalidate):
  /// - Bila layar sudah menampilkan data sebelumnya (mis. saat ganti tanggal atau
  ///   klik segarkan), tabel tetap tampil tanpa diganti layar loading penuh; cukup
  ///   menampilkan bilah progres tipis non-blocking di atas tabel.
  /// - Saldo tetap meminta data otoritatif terbaru dari server agar keputusan
  ///   finansial akurat, sementara gangguan tulis cache lokal tidak membatalkan
  ///   tampilan data server.
  Future<void> _muat() async {
    final sudahAdaData = _mutasi.isNotEmpty;
    setStateIfMounted(() {
      if (!sudahAdaData) {
        _memuat = true;
      } else {
        _menyegarkanLatar = true;
      }
      _galat = null;
    });
    try {
      final res = await MasterOffline.daftarDenganCache(
        'mutasi_tabungan_list',
        {'dari': _fmtTgl.format(_dari), 'sampai': _fmtTgl.format(_sampai)},
        'master:saldo_voucher:${Sesi.instance.idTokoTerpilih ?? 'semua'}:'
            '${_fmtTgl.format(_dari)}-${_fmtTgl.format(_sampai)}',
      );
      if (!mounted) return;
      final sukses = res['status'] == '00' || res['status'] == 'success';
      if (!sukses) {
        setStateIfMounted(() {
          _galat = '${res['description'] ?? 'Gagal memuat saldo voucher.'}';
          _memuat = false;
          _menyegarkanLatar = false;
        });
        return;
      }
      setStateIfMounted(() {
        _mutasi = ((res['data'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _dataOffline = res['offline'] == true;
        if (!_dataOffline) _terakhirDiperbarui = DateTime.now();
        _memuat = false;
        _menyegarkanLatar = false;
      });
    } catch (e) {
      setStateIfMounted(() {
        _galat = '$e';
        _memuat = false;
        _menyegarkanLatar = false;
      });
    }
  }

  /// Seluruh rekap anggota sebelum disaring filter kategori dan kata kunci pencarian.
  List<Map<String, dynamic>> get _semuaSaldoPerAnggota =>
      rekapSaldoVoucherDariMutasi(_mutasi);

  /// Daftar nama Tipe Member unik yang muncul di data saat ini (di luar kosong/'-').
  List<String> get _daftarTipeUnik {
    final s = <String>{};
    for (final r in _semuaSaldoPerAnggota) {
      final t = '${r['tipeNama'] ?? ''}'.trim();
      if (t.isNotEmpty && t != '-') s.add(t);
    }
    final list = s.toList()..sort();
    return list;
  }

  bool _cocokFilterKategori(Map<String, dynamic> r, String filter) {
    if (filter == 'SEMUA') return true;
    final kat = '${r['kategoriVoucher'] ?? ''}'.trim().toUpperCase();
    if (filter == 'SANTRI') return kat == 'SANTRI';
    if (filter == 'PEJUANG') return kat == 'PEJUANG';
    if (filter == 'LAINNYA') return kat != 'SANTRI' && kat != 'PEJUANG';
    if (filter.startsWith('TIPE:')) {
      final targetTipe = filter.substring(5).trim().toLowerCase();
      return '${r['tipeNama'] ?? ''}'.trim().toLowerCase() == targetTipe;
    }
    return true;
  }

  String _labelFilterAktif(String filter) {
    switch (filter) {
      case 'SANTRI':
        return 'Santri / Siswa';
      case 'PEJUANG':
        return 'Pejuang / Pegawai';
      case 'LAINNYA':
        return 'Lainnya';
      case 'SEMUA':
        return 'Semua Member';
      default:
        if (filter.startsWith('TIPE:')) {
          return 'Tipe: ${filter.substring(5)}';
        }
        return 'Semua Member';
    }
  }

  String _labelTipeTampil(Map<String, dynamic> r) {
    final tipe = '${r['tipeNama'] ?? ''}'.trim();
    final kat = '${r['kategoriVoucher'] ?? ''}'.trim().toUpperCase();
    if (kat == 'SANTRI') {
      return tipe.isNotEmpty && tipe.toLowerCase() != 'siswa'
          ? 'Santri ($tipe)'
          : 'Santri / Siswa';
    }
    if (kat == 'PEJUANG') {
      return tipe.isNotEmpty && tipe.toLowerCase() != 'pegawai'
          ? 'Pejuang ($tipe)'
          : 'Pejuang / Pegawai';
    }
    return tipe.isNotEmpty ? tipe : 'Umum';
  }

  /// Rekap per anggota: masuk/keluar dijumlahkan, saldo akhir diambil dari
  /// snapshot resmi server agar sama dengan saldo yang dipakai kasir.
  List<String> get _daftarCabangUnitUnik {
    final s = <String>{};
    for (final r in _semuaSaldoPerAnggota) {
      final u = '${r['unit'] ?? ''}'.trim();
      final c = '${r['cabangNama'] ?? ''}'.trim();
      if (u.isNotEmpty && u != '-') s.add(u);
      if (c.isNotEmpty && c != '-') s.add(c);
    }
    final list = s.toList()..sort();
    return list;
  }

  List<Map<String, dynamic>> get _semuaSesuaiCabangKelamin =>
      _semuaSaldoPerAnggota
          .where((r) => cocokFilterCabangDanKelaminVoucher(
                r,
                filterCabangUnit: _filterCabangUnit,
                filterKelamin: _filterKelamin,
              ))
          .toList();

  List<Map<String, dynamic>> get _saldoPerAnggota {
    final daftar = _semuaSesuaiCabangKelamin
        .where((r) => _cocokFilterKategori(r, _filterKategori))
        .toList();
    final kunciCari = _cari.trim().toLowerCase();
    final hasil = kunciCari.isEmpty
        ? daftar
        : daftar
            .where((r) =>
                '${r['namaAnggota']}'.toLowerCase().contains(kunciCari) ||
                '${r['unit'] ?? ''}'.toLowerCase().contains(kunciCari) ||
                '${r['tipeNama'] ?? ''}'.toLowerCase().contains(kunciCari) ||
                _labelTipeTampil(r).toLowerCase().contains(kunciCari))
            .toList();
    hasil.sort((a, b) =>
        (b['saldoAkhir'] as double).compareTo(a['saldoAkhir'] as double));
    return hasil;
  }

  DynamicReportData _dataLaporan() => DynamicReportData(
        title: _filterKategori == 'SEMUA'
            ? 'Saldo Voucher Anggota'
            : 'Saldo Voucher Anggota — ${_labelFilterAktif(_filterKategori)}',
        subtitle:
            'Periode ${_fmtTglTampil.format(_dari)} s.d. ${_fmtTglTampil.format(_sampai)}'
            '${_filterKategori == 'SEMUA' ? '' : ' • Kategori: ${_labelFilterAktif(_filterKategori)}'}',
        columns: const [
          DynamicReportColumn('namaAnggota', 'Anggota'),
          DynamicReportColumn('tipeTampil', 'Tipe / Kategori'),
          DynamicReportColumn('unit', 'Unit'),
          DynamicReportColumn('saldoAwal', 'Saldo Awal', numeric: true),
          DynamicReportColumn('masuk', 'Masuk', numeric: true),
          DynamicReportColumn('keluar', 'Keluar', numeric: true),
          DynamicReportColumn('saldoAkhir', 'Saldo Akhir', numeric: true),
          DynamicReportColumn('jumlahTransaksi', 'Jml Transaksi',
              numeric: true),
        ],
        rows: _saldoPerAnggota
            .map((r) => <String, dynamic>{
                  ...r,
                  'tipeTampil': _labelTipeTampil(r),
                })
            .toList(),
      );

  Future<void> _aturAtauPreview({required bool preview}) async {
    setStateIfMounted(() => _menyiapkanLaporan = true);
    try {
      final model = await DynamicReportDesigner.show(context,
          data: _dataLaporan(),
          initial: _modelLaporan,
          initialTab: preview ? 0 : 1);
      if (model != null) setStateIfMounted(() => _modelLaporan = model);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal menyiapkan laporan: $e')));
      }
    } finally {
      setStateIfMounted(() => _menyiapkanLaporan = false);
    }
  }

  Future<void> _ekspor(String format) async {
    setStateIfMounted(() => _menyiapkanLaporan = true);
    try {
      final data = _dataLaporan();
      final model = _modelLaporan ?? DynamicReportModel.fromData(data);
      _modelLaporan = model;
      const slug = 'saldo-voucher-anggota';
      if (format == 'pdf') {
        await DynamicReportDesigner.exportPdf(data, model, '$slug.pdf');
      } else if (format == 'excel') {
        if (!mounted) return;
        await DynamicReportDesigner.exportExcel(
            context, data, model, '$slug.xlsx');
      } else {
        if (!mounted) return;
        await DynamicReportDesigner.exportWord(
            context, data, model, '$slug.doc');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengekspor: $e')));
      }
    } finally {
      setStateIfMounted(() => _menyiapkanLaporan = false);
    }
  }

  Future<void> _pilihRentang() async {
    final hasil = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _dari, end: _sampai),
    );
    if (hasil == null || !mounted) return;
    setStateIfMounted(() {
      _dari = hasil.start;
      _sampai = hasil.end;
    });
    await _muat();
  }

  /// Riwayat transaksi voucher SATU anggota. Mengambil mutasi lengkap anggota
  /// dari server dengan rentang waktu yang dapat disesuaikan di dalam dialog.
  void _bukaRiwayat(Map<String, dynamic> anggota) {
    showDialog<void>(
      context: context,
      builder: (c) => _DialogRiwayatAnggota(
        idAnggota: anggota['idAnggota'],
        namaAnggota: '${anggota['namaAnggota'] ?? '-'}',
        saldoAkhirDefault: (anggota['saldoAkhir'] as num?)?.toDouble() ?? 0,
        rentangAwalDari: _dari,
        rentangAwalSampai: _sampai,
      ),
    );
  }

  /// Buka dialog penyesuaian saldo. [baris] boleh diisi bila dipanggil dari satu baris
  /// anggota, sehingga membernya langsung terpilih.
  Future<void> _bukaPenyesuaian([Map<String, dynamic>? baris]) async {
    final berubah = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogPenyesuaianSaldo(
        idAnggota: baris == null ? null : baris['idAnggota'],
        namaAnggota: baris == null ? null : '${baris['namaAnggota'] ?? ''}',
        daftarAnggota: _saldoPerAnggota,
      ),
    );
    if (berubah == true) await _muat();
  }

  Widget _chipFilterKategori({
    required String kode,
    required String label,
    required int jumlah,
    required double totalSaldo,
    required IconData icon,
    required Color warna,
  }) {
    final aktif = _filterKategori == kode;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setStateIfMounted(() => _filterKategori = kode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: aktif ? warna.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: aktif ? warna : Colors.grey.withValues(alpha: 0.35),
            width: aktif ? 1.6 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: aktif ? warna : Colors.grey.shade700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$label ($jumlah)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: aktif ? FontWeight.w800 : FontWeight.w600,
                    color: aktif ? warna : null,
                  ),
                ),
                Text(
                  _fmtRp.format(totalSaldo),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: aktif ? warna : AppColors.primary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final semua = _semuaSesuaiCabangKelamin;
    final daftar = _saldoPerAnggota;
    final totalSaldo =
        daftar.fold<double>(0, (s, r) => s + (r['saldoAkhir'] as double));

    final daftarSantri =
        semua.where((r) => _cocokFilterKategori(r, 'SANTRI')).toList();
    final daftarPejuang =
        semua.where((r) => _cocokFilterKategori(r, 'PEJUANG')).toList();
    final daftarLainnya =
        semua.where((r) => _cocokFilterKategori(r, 'LAINNYA')).toList();

    final totalSemua =
        semua.fold<double>(0, (s, r) => s + (r['saldoAkhir'] as double));
    final totalSantri =
        daftarSantri.fold<double>(0, (s, r) => s + (r['saldoAkhir'] as double));
    final totalPejuang = daftarPejuang.fold<double>(
        0, (s, r) => s + (r['saldoAkhir'] as double));
    final totalLainnya = daftarLainnya.fold<double>(
        0, (s, r) => s + (r['saldoAkhir'] as double));

    final tipeUnik = _daftarTipeUnik;

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
              onPressed: _memuat ? null : _pilihRentang,
              icon: const Icon(Icons.date_range, size: 18),
              label: Text(
                  '${_fmtTglTampil.format(_dari)} - ${_fmtTglTampil.format(_sampai)}')),
          SizedBox(
            width: 220,
            child: AppSearchField(
              hintText: 'Cari anggota / unit',
              debounce: Duration.zero,
              onChanged: (v) => setStateIfMounted(() => _cari = v),
            ),
          ),
          SizedBox(
            width: 205,
            child: DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _filterKategori.startsWith('TIPE:') &&
                      !tipeUnik.contains(_filterKategori.substring(5))
                  ? 'SEMUA'
                  : _filterKategori,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Filter Santri / Pejuang',
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                border: OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: 'SEMUA',
                  child: Text('Semua Member (${semua.length})',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'SANTRI',
                  child: Text('Santri / Siswa (${daftarSantri.length})',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'PEJUANG',
                  child: Text('Pejuang / Pegawai (${daftarPejuang.length})',
                      overflow: TextOverflow.ellipsis),
                ),
                if (daftarLainnya.isNotEmpty)
                  DropdownMenuItem(
                    value: 'LAINNYA',
                    child: Text('Lainnya (${daftarLainnya.length})',
                        overflow: TextOverflow.ellipsis),
                  ),
                for (final t in tipeUnik)
                  if (t.toLowerCase() != 'siswa' &&
                      t.toLowerCase() != 'pegawai')
                    DropdownMenuItem(
                      value: 'TIPE:$t',
                      child: Text('Tipe: $t', overflow: TextOverflow.ellipsis),
                    ),
              ],
              onChanged: _memuat
                  ? null
                  : (v) {
                      if (v != null) {
                        setStateIfMounted(() => _filterKategori = v);
                      }
                    },
            ),
          ),
          SizedBox(
            width: 195,
            child: DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _filterCabangUnit != 'SEMUA' &&
                      _filterCabangUnit != 'PRESET:CIREBON1' &&
                      !_daftarCabangUnitUnik.contains(_filterCabangUnit)
                  ? 'SEMUA'
                  : _filterCabangUnit,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Cabang / Unit',
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(
                  value: 'SEMUA',
                  child: Text('Semua Cabang / Unit',
                      overflow: TextOverflow.ellipsis),
                ),
                const DropdownMenuItem(
                  value: 'PRESET:CIREBON1',
                  child: Text('Cirebon 1', overflow: TextOverflow.ellipsis),
                ),
                for (final cu in _daftarCabangUnitUnik)
                  DropdownMenuItem(
                    value: cu,
                    child: Text(cu, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _memuat
                  ? null
                  : (v) {
                      if (v != null) {
                        setStateIfMounted(() => _filterCabangUnit = v);
                      }
                    },
            ),
          ),
          SizedBox(
            width: 175,
            child: DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _filterKelamin,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Banin / Banat',
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'SEMUA',
                  child: Text('Banin & Banat', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'P',
                  child: Text('Banat (Perempuan)',
                      overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'L',
                  child:
                      Text('Banin (Laki-laki)', overflow: TextOverflow.ellipsis),
                ),
              ],
              onChanged: _memuat
                  ? null
                  : (v) {
                      if (v != null) {
                        setStateIfMounted(() => _filterKelamin = v);
                      }
                    },
            ),
          ),
          ActionChip(
            avatar: Icon(
              Icons.filter_alt_outlined,
              size: 16,
              color: (_filterKategori == 'PEJUANG' &&
                      _filterCabangUnit == 'PRESET:CIREBON1' &&
                      _filterKelamin == 'P')
                  ? Colors.white
                  : AppColors.primary,
            ),
            backgroundColor: (_filterKategori == 'PEJUANG' &&
                    _filterCabangUnit == 'PRESET:CIREBON1' &&
                    _filterKelamin == 'P')
                ? AppColors.primary
                : null,
            label: Text(
              'Pejuang Banat Cirebon 1',
              style: TextStyle(
                fontSize: 12,
                color: (_filterKategori == 'PEJUANG' &&
                        _filterCabangUnit == 'PRESET:CIREBON1' &&
                        _filterKelamin == 'P')
                    ? Colors.white
                    : null,
              ),
            ),
            onPressed: () => setStateIfMounted(() {
              final aktifPreset = _filterKategori == 'PEJUANG' &&
                  _filterCabangUnit == 'PRESET:CIREBON1' &&
                  _filterKelamin == 'P';
              if (aktifPreset) {
                _filterKategori = 'SEMUA';
                _filterCabangUnit = 'SEMUA';
                _filterKelamin = 'SEMUA';
              } else {
                _filterKategori = 'PEJUANG';
                _filterCabangUnit = 'PRESET:CIREBON1';
                _filterKelamin = 'P';
              }
            }),
          ),
          OutlinedButton.icon(
              onPressed: _menyiapkanLaporan
                  ? null
                  : () => _aturAtauPreview(preview: true),
              icon: const Icon(Icons.preview_outlined, size: 18),
              label: const Text('Preview')),
          OutlinedButton.icon(
              onPressed: _menyiapkanLaporan
                  ? null
                  : () => _aturAtauPreview(preview: false),
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Atur Model')),
          OutlinedButton.icon(
              onPressed: _menyiapkanLaporan ? null : () => _ekspor('pdf'),
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('PDF')),
          OutlinedButton.icon(
              onPressed: _menyiapkanLaporan ? null : () => _ekspor('excel'),
              icon: const Icon(Icons.table_view_outlined, size: 18),
              label: const Text('Excel')),
          OutlinedButton.icon(
              onPressed: _menyiapkanLaporan ? null : () => _ekspor('word'),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('Word')),
          // Penyesuaian Saldo = "stok opname" untuk saldo voucher. Hanya tampil bagi
          // pengguna yang boleh menambah & mengubah topup/deposit; server menegakkan
          // gerbang yang sama (Tbmrole.bolehEntryTopup), jadi ini murni penyaring tampilan.
          if (Sesi.instance.bolehEntryTopup)
            FilledButton.icon(
                onPressed: _memuat ? null : () => _bukaPenyesuaian(),
                icon: const Icon(Icons.rule, size: 18),
                label: const Text('Penyesuaian Saldo')),
          IconButton(
              onPressed: _memuat ? null : _muat,
              tooltip: 'Muat ulang',
              icon: const Icon(Icons.refresh)),
        ]),
      ),
      if (!_memuat && _galat == null && semua.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chipFilterKategori(
                  kode: 'SEMUA',
                  label: 'Semua Member',
                  jumlah: semua.length,
                  totalSaldo: totalSemua,
                  icon: Icons.groups_outlined,
                  warna: AppColors.primary,
                ),
                _chipFilterKategori(
                  kode: 'SANTRI',
                  label: 'Saldo Santri / Siswa',
                  jumlah: daftarSantri.length,
                  totalSaldo: totalSantri,
                  icon: Icons.school_outlined,
                  warna: Colors.teal.shade700,
                ),
                _chipFilterKategori(
                  kode: 'PEJUANG',
                  label: 'Saldo Pejuang / Pegawai',
                  jumlah: daftarPejuang.length,
                  totalSaldo: totalPejuang,
                  icon: Icons.badge_outlined,
                  warna: Colors.indigo.shade700,
                ),
                if (daftarLainnya.isNotEmpty)
                  _chipFilterKategori(
                    kode: 'LAINNYA',
                    label: 'Lainnya',
                    jumlah: daftarLainnya.length,
                    totalSaldo: totalLainnya,
                    icon: Icons.person_outline,
                    warna: Colors.brown.shade700,
                  ),
              ],
            ),
          ),
        ),
      if (!_memuat && _galat == null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                  _filterKategori == 'SEMUA'
                      ? '${daftar.length} anggota'
                      : '${daftar.length} anggota (${_labelFilterAktif(_filterKategori)})',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                _dataOffline
                    ? 'Data offline - menampilkan cache terakhir'
                    : 'Data server diperbarui ${DateFormat('HH:mm:ss').format(_terakhirDiperbarui ?? DateTime.now())}',
                style: TextStyle(
                    fontSize: 12,
                    color: _dataOffline
                        ? Colors.orange.shade800
                        : Colors.green.shade700,
                    fontWeight: FontWeight.w600),
              ),
              Text(
                  _filterKategori == 'SEMUA'
                      ? 'Total saldo akhir: ${_fmtRp.format(totalSaldo)}'
                      : 'Total saldo ${_labelFilterAktif(_filterKategori)}: ${_fmtRp.format(totalSaldo)}',
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: AppColors.primary)),
            ],
          ),
        ),
      if (!_memuat && _galat == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 14, color: Colors.grey.shade600),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Klik kartu "Saldo Santri / Siswa" atau "Saldo Pejuang / Pegawai" di atas untuk menyaring daftar & mengunduh laporan khusus kategori tersebut. Saldo akhir mengikuti hitungan resmi server (mencakup anggota yang memiliki mutasi pada rentang tanggal terpilih, bukan otomatis saldo seluruh anggota tanpa mutasi).',
                  style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade600,
                      fontStyle: FontStyle.italic),
                ),
              ),
            ],
          ),
        ),
      if (_menyegarkanLatar)
        const LinearProgressIndicator(minHeight: 2.5),
      Expanded(
        child: _memuat && _mutasi.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _galat != null
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppErrorPanel(
                              info: AppErrorInfo.dari(_galat!,
                                  aktivitas: 'memuat saldo voucher'),
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                                onPressed: _muat,
                                child: const Text('Coba lagi')),
                          ],
                        ),
                      ),
                    ),
                  )
                : daftar.isEmpty
                    ? const Center(
                        child: Text(
                            'Belum ada saldo voucher pada filter & rentang tanggal ini.'))
                    : AppDataTable(
                        minWidth: 960,
                        emptyText: 'Tidak ada data pada rentang ini.',
                        columns: const [
                          AppTableColumn('Anggota', flex: 4),
                          AppTableColumn('Kategori / Tipe', flex: 2),
                          AppTableColumn('Unit', flex: 2),
                          AppTableColumn('Saldo Awal',
                              flex: 2, align: TextAlign.right),
                          AppTableColumn('Masuk',
                              flex: 2, align: TextAlign.right),
                          AppTableColumn('Keluar',
                              flex: 2, align: TextAlign.right),
                          AppTableColumn('Saldo Akhir',
                              flex: 2, align: TextAlign.right),
                          AppTableColumn('Aksi', width: 70),
                        ],
                        rows: daftar
                            .map((r) => AppTableRowData(
                                  onTap: () => _bukaRiwayat(r),
                                  cells: [
                                    AppTableCell.text('${r['namaAnggota']}',
                                        flex: 4),
                                    AppTableCell.text(_labelTipeTampil(r),
                                        flex: 2),
                                    AppTableCell.text(
                                        '${r['unit'] ?? ''}'.trim().isEmpty
                                            ? '-'
                                            : '${r['unit']}',
                                        flex: 2),
                                    AppTableCell.text(
                                        _fmtRp.format(r['saldoAwal'] ?? 0),
                                        flex: 2,
                                        align: TextAlign.right),
                                    AppTableCell.text(
                                        _fmtRp.format(r['masuk'] ?? 0),
                                        flex: 2,
                                        align: TextAlign.right),
                                    AppTableCell.text(
                                        _fmtRp.format(r['keluar'] ?? 0),
                                        flex: 2,
                                        align: TextAlign.right),
                                    AppTableCell.text(
                                        _fmtRp.format(r['saldoAkhir'] ?? 0),
                                        flex: 2,
                                        align: TextAlign.right,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800)),
                                    AppTableCell(
                                      width: 70,
                                      align: TextAlign.center,
                                      child: IconButton(
                                          tooltip: 'Lihat riwayat transaksi',
                                          icon: const Icon(
                                              Icons.receipt_long_outlined,
                                              size: 18),
                                          onPressed: () => _bukaRiwayat(r)),
                                    ),
                                  ],
                                ))
                            .toList(),
                      ),
      ),
    ]);
  }
}

class _DialogRiwayatAnggota extends StatefulWidget {
  const _DialogRiwayatAnggota({
    required this.idAnggota,
    required this.namaAnggota,
    required this.saldoAkhirDefault,
    required this.rentangAwalDari,
    required this.rentangAwalSampai,
  });

  final Object? idAnggota;
  final String namaAnggota;
  final double saldoAkhirDefault;
  final DateTime rentangAwalDari;
  final DateTime rentangAwalSampai;

  @override
  State<_DialogRiwayatAnggota> createState() => _DialogRiwayatAnggotaState();
}

class _DialogRiwayatAnggotaState extends State<_DialogRiwayatAnggota> {
  static final _fmtRp =
      NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
  static final _fmtTgl = DateFormat('yyyy-MM-dd');
  static final _fmtTglTampil = DateFormat('dd/MM/yyyy');

  late DateTime _dari;
  late DateTime _sampai;
  bool _memuat = true;
  bool _menyegarkanLatar = false;
  String? _galat;
  List<Map<String, dynamic>> _daftar = [];

  @override
  void initState() {
    super.initState();
    _dari = widget.rentangAwalDari;
    _sampai = widget.rentangAwalSampai;
    _muat();
  }

  Future<void> _muat() async {
    final id = widget.idAnggota;
    if (id == null) {
      setStateIfMounted(() {
        _memuat = false;
      });
      return;
    }
    final sudahAdaData = _daftar.isNotEmpty;
    setStateIfMounted(() {
      if (!sudahAdaData) {
        _memuat = true;
      } else {
        _menyegarkanLatar = true;
      }
      _galat = null;
    });
    try {
      final res = await ApiClient.instance.aksi('mutasi_tabungan_list', {
        'id_anggota': id,
        'dari': _fmtTgl.format(_dari),
        'sampai': _fmtTgl.format(_sampai),
      });
      final sukses = res['status'] == '00' || res['status'] == 'success';
      if (!mounted) return;
      if (sukses && res['data'] is List) {
        setStateIfMounted(() {
          _daftar = (res['data'] as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList()
            ..sort((a, b) => '${a['waktu']}'.compareTo('${b['waktu']}'));
          _memuat = false;
          _menyegarkanLatar = false;
        });
      } else {
        setStateIfMounted(() {
          _galat = '${res['description'] ?? 'Gagal memuat riwayat.'}';
          _memuat = false;
          _menyegarkanLatar = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setStateIfMounted(() {
        _galat = '$e';
        _memuat = false;
        _menyegarkanLatar = false;
      });
    }
  }

  Future<void> _pilihRentang() async {
    final hasil = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _dari, end: _sampai),
    );
    if (hasil == null || !mounted) return;
    setStateIfMounted(() {
      _dari = hasil.start;
      _sampai = hasil.end;
    });
    await _muat();
  }

  @override
  Widget build(BuildContext context) {
    final totalMasuk =
        _daftar.fold<double>(0, (s, r) => s + _angkaSaldoVoucher(r['masuk']));
    final totalKeluar =
        _daftar.fold<double>(0, (s, r) => s + _angkaSaldoVoucher(r['keluar']));
    final saldoAkhirTampil = _daftar.isNotEmpty
        ? _angkaSaldoVoucher(_daftar.last['saldoPerPenabung'])
        : widget.saldoAkhirDefault;

    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text('Riwayat Voucher: ${widget.namaAnggota}')),
          OutlinedButton.icon(
            onPressed: _memuat ? null : _pilihRentang,
            icon: const Icon(Icons.date_range, size: 16),
            label: Text(
                '${_fmtTglTampil.format(_dari)} - ${_fmtTglTampil.format(_sampai)}'),
          ),
        ],
      ),
      content: SizedBox(
        width: 800,
        height: 480,
        child: Column(
          children: [
            if (_menyegarkanLatar)
              const LinearProgressIndicator(minHeight: 2.5),
            Expanded(
              child: _memuat && _daftar.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _galat != null
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppErrorPanel(
                              info: AppErrorInfo.dari(_galat!,
                                  aktivitas: 'memuat riwayat voucher'),
                            ),
                            const SizedBox(height: 8),
                            FilledButton(
                                onPressed: _muat,
                                child: const Text('Coba Lagi')),
                          ],
                        ),
                      ),
                    ),
                  )
                : _daftar.isEmpty
                    ? Center(
                        child: Text(
                            'Belum ada transaksi pada rentang ${_fmtTglTampil.format(_dari)} s/d ${_fmtTglTampil.format(_sampai)}.'))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                    'Total Masuk: ${_fmtRp.format(totalMasuk)}',
                                    style: const TextStyle(
                                        color: Colors.green,
                                        fontWeight: FontWeight.w600)),
                                Text(
                                    'Total Keluar: ${_fmtRp.format(totalKeluar)}',
                                    style: const TextStyle(
                                        color: Colors.red,
                                        fontWeight: FontWeight.w600)),
                                Text(
                                    'Saldo Akhir: ${_fmtRp.format(saldoAkhirTampil)}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              child: AppPagedDataTable(
                                columnSpacing: 16,
                                columns: const [
                                  DataColumn(label: Text('Waktu')),
                                  DataColumn(label: Text('Jenis')),
                                  DataColumn(label: Text('Keterangan')),
                                  DataColumn(
                                      label: Text('Masuk'), numeric: true),
                                  DataColumn(
                                      label: Text('Keluar'), numeric: true),
                                  DataColumn(
                                      label: Text('Saldo'), numeric: true),
                                ],
                                rows: [
                                  for (final m in _daftar)
                                    DataRow(cells: [
                                      DataCell(Text('${m['waktu'] ?? '-'}')),
                                      DataCell(
                                          Text('${m['jenisMutasi'] ?? '-'}')),
                                      DataCell(SizedBox(
                                          width: 240,
                                          child: Text(
                                              '${m['keterangan'] ?? '-'}',
                                              maxLines: 2,
                                              overflow:
                                                  TextOverflow.ellipsis))),
                                      DataCell(Text(_fmtRp.format(
                                          _angkaSaldoVoucher(m['masuk'])))),
                                      DataCell(Text(_fmtRp.format(
                                          _angkaSaldoVoucher(m['keluar'])))),
                                      DataCell(Text(_fmtRp.format(
                                          _angkaSaldoVoucher(
                                              m['saldoPerPenabung'])))),
                                    ]),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tutup')),
      ],
    );
  }
}

/// Dialog **Penyesuaian Saldo** — opname saldo voucher/deposit member.
///
/// Alurnya sengaja dibuat sama dengan Stok Opname barang: pilih objeknya, sistem menampilkan
/// nilai menurut catatan, petugas mengisi nilai yang seharusnya, selisih dihitung otomatis dan
/// wajib diberi alasan. Bedanya hanya cara koreksi diterapkan — saldo member dihitung dari
/// mutasi, jadi server membuat satu baris deposit senilai selisihnya (positif menambah, negatif
/// mengurangi) supaya riwayat mutasi tetap utuh.
///
/// Saldo sistem SELALU dibaca ulang dari server saat member dipilih dan diperiksa lagi saat
/// menyimpan, sehingga angka di layar yang sudah basi tidak akan ikut terpakai.
class _DialogPenyesuaianSaldo extends StatefulWidget {
  const _DialogPenyesuaianSaldo({
    this.idAnggota,
    this.namaAnggota,
    required this.daftarAnggota,
  });

  final Object? idAnggota;
  final String? namaAnggota;
  final List<Map<String, dynamic>> daftarAnggota;

  @override
  State<_DialogPenyesuaianSaldo> createState() =>
      _DialogPenyesuaianSaldoState();
}

class _DialogPenyesuaianSaldoState extends State<_DialogPenyesuaianSaldo> {
  static final _fmtRp =
      NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

  final _saldoFisik = TextEditingController();
  final _keterangan = TextEditingController();
  final _cariAnggota = TextEditingController();
  final _cariRiwayat = TextEditingController();

  Object? _idAnggota;
  String _namaAnggota = '';
  double? _saldoSistem;
  bool _memuatSaldo = false;
  bool _menyimpan = false;
  bool _mengeksporRiwayat = false;
  String? _pesan;
  List<Map<String, dynamic>> _riwayat = [];

  @override
  void initState() {
    super.initState();
    _idAnggota = widget.idAnggota;
    _namaAnggota = widget.namaAnggota ?? '';
    if (_idAnggota != null) _cekSaldo();
    _muatRiwayat();
  }

  @override
  void dispose() {
    _saldoFisik.dispose();
    _keterangan.dispose();
    _cariAnggota.dispose();
    _cariRiwayat.dispose();
    super.dispose();
  }

  Future<void> _muatRiwayat() async {
    try {
      final hasil = await ApiClient.instance.aksi('penyesuaian_saldo_list', {
        'limit': 500,
        'cari': _cariRiwayat.text.trim(),
      });
      if (!mounted) return;
      setStateIfMounted(() => _riwayat =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (_) {
      // Riwayat hanya pelengkap; kegagalannya tidak boleh menghalangi penyesuaian.
    }
  }

  DynamicReportData _dataLaporanRiwayat() => DynamicReportData(
        title: 'Riwayat Penyesuaian & Cutoff Saldo Voucher',
        subtitle: _cariRiwayat.text.trim().isEmpty
            ? 'Menampilkan ${_riwayat.length} baris riwayat penyesuaian/cutoff terbaru'
            : 'Filter: "${_cariRiwayat.text.trim()}" (${_riwayat.length} baris)',
        columns: const [
          DynamicReportColumn('waktu', 'Waktu'),
          DynamicReportColumn('kodeMember', 'Kode Anggota'),
          DynamicReportColumn('namaMember', 'Nama Anggota'),
          DynamicReportColumn('saldoSistem', 'Saldo Sebelum (Sistem)',
              numeric: true),
          DynamicReportColumn('saldoFisik', 'Saldo Seharusnya (Sesudah)',
              numeric: true),
          DynamicReportColumn('selisih', 'Selisih', numeric: true),
          DynamicReportColumn('keterangan', 'Alasan / Keterangan'),
          DynamicReportColumn('oleh', 'Oleh'),
        ],
        rows: _riwayat,
      );

  Future<void> _eksporRiwayat(String format) async {
    if (_riwayat.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Belum ada riwayat penyesuaian untuk diekspor.')));
      return;
    }
    setStateIfMounted(() => _mengeksporRiwayat = true);
    try {
      final data = _dataLaporanRiwayat();
      final model = DynamicReportModel.fromData(data);
      const slug = 'riwayat-penyesuaian-cutoff-saldo-voucher';
      if (format == 'pdf') {
        await DynamicReportDesigner.exportPdf(data, model, '$slug.pdf');
      } else {
        await DynamicReportDesigner.exportExcel(
            context, data, model, '$slug.xlsx');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mengekspor riwayat: $e')));
      }
    } finally {
      setStateIfMounted(() => _mengeksporRiwayat = false);
    }
  }

  Future<void> _cekSaldo() async {
    if (_idAnggota == null) return;
    setStateIfMounted(() {
      _memuatSaldo = true;
      _pesan = null;
    });
    try {
      final hasil = await ApiClient.instance
          .aksi('penyesuaian_saldo_cek', {'id_member': '$_idAnggota'});
      if (!mounted) return;
      setStateIfMounted(() {
        _saldoSistem = ((hasil['saldoSistem'] as num?) ?? 0).toDouble();
        final nama = '${hasil['namaMember'] ?? ''}';
        if (nama.isNotEmpty) _namaAnggota = nama;
        _memuatSaldo = false;
      });
    } catch (e) {
      setStateIfMounted(() {
        _pesan = 'Gagal membaca saldo: $e';
        _memuatSaldo = false;
      });
    }
  }

  double get _fisik =>
      double.tryParse(
          _saldoFisik.text.replaceAll('.', '').replaceAll(',', '.')) ??
      0;
  double get _selisih => _saldoSistem == null ? 0 : _fisik - _saldoSistem!;
  bool get _siap =>
      _idAnggota != null &&
      _saldoSistem != null &&
      _saldoFisik.text.trim().isNotEmpty &&
      _selisih.abs() >= 0.005 &&
      _keterangan.text.trim().isNotEmpty;

  Future<void> _simpan() async {
    setStateIfMounted(() {
      _menyimpan = true;
      _pesan = null;
    });
    try {
      // LOKAL DULU. Saat offline hasilnya {'status':'success','offline':true},
      // jadi pemeriksaan status di bawah TIDAK boleh lagi menuntut '00' -- kalau
      // dituntut, penyesuaian yang sah akan dilaporkan "ditolak server".
      final hasil = await MasterOffline.simpanAtauAntre(
        'penyesuaian_saldo_simpan',
        {
          'id_member': '$_idAnggota',
          'saldo_fisik': '$_fisik',
          'keterangan': _keterangan.text.trim(),
        },
        kunci: 'penyesuaian_saldo:$_idAnggota',
      );
      if (!mounted) return;
      final offline = hasil['offline'] == true;
      final st = '${hasil['status']}';
      if (!offline && st != '00' && st != 'success') {
        setStateIfMounted(() => _pesan =
            '${hasil['description'] ?? 'Penyesuaian ditolak server.'}');
        return;
      }
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(offline
              ? 'Penyesuaian tersimpan di perangkat, akan dikirim otomatis.'
              : '${hasil['description'] ?? 'Saldo disesuaikan.'}')));
    } catch (e) {
      setStateIfMounted(() => _pesan = 'Gagal menyimpan: $e');
    } finally {
      setStateIfMounted(() => _menyimpan = false);
    }
  }

  /// Menjalankan cutoff / pengenolan seluruh sisa saldo positif member sekaligus di akhir periode
  /// menggunakan rumus saldo resmi server (`DepositHelper.hitungDeposit`).
  Future<void> _cutoffMassal() async {
    final alasanCtrl = TextEditingController(
      text: _keterangan.text.trim().isNotEmpty
          ? _keterangan.text.trim()
          : 'Cutoff akumulasi voucher periode ${DateFormat('dd MMMM yyyy', 'id_ID').format(DateTime.now())}',
    );
    final alasan = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cutoff / Nolkan Sisa Saldo Semua Member'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Fitur ini akan memeriksa seluruh member dan hanya mengenolkan (cutoff ke Rp 0) '
                'member yang masih memiliki sisa saldo positif berdasarkan perhitungan resmi '
                '(Topup dikurangi Belanja Voucher). Member yang saldonya sudah Rp 0 tidak akan '
                'dipotong lagi sehingga bebas dari risiko saldo minus.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: alasanCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Alasan Cutoff *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () {
              if (alasanCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, alasanCtrl.text.trim());
            },
            child: const Text('Periksa & Lanjutkan'),
          ),
        ],
      ),
    );
    alasanCtrl.dispose();
    if (alasan == null || alasan.isEmpty || !mounted) return;

    setStateIfMounted(() {
      _menyimpan = true;
      _pesan = null;
    });
    try {
      final pratinjau = await ApiClient.instance.aksi(
        'penyesuaian_saldo_cutoff_massal',
        {'pratinjau': true, 'keterangan': alasan},
      );
      if (!mounted) return;
      final jmlPositif =
          ((pratinjau['jumlahMemberPositif'] as num?) ?? 0).toInt();
      final totalSisa =
          ((pratinjau['totalSisaPositif'] as num?) ?? 0).toDouble();
      if (jmlPositif <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Seluruh member sudah memiliki saldo Rp 0, tidak ada sisa saldo positif yang perlu di-cutoff.')));
        return;
      }
      final konfirmasi = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Konfirmasi Cutoff Saldo Massal'),
          content: Text(
            'Ditemukan $jmlPositif member dengan sisa saldo positif total ${_fmtRp.format(totalSisa)}.\n\n'
            'Lanjutkan mengenolkan (cutoff ke Rp 0) seluruh sisa saldo tersebut dengan alasan:\n"$alasan"?',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Ya, Cutoff ke Rp 0')),
          ],
        ),
      );
      if (konfirmasi != true || !mounted) return;

      final hasil = await ApiClient.instance.aksi(
        'penyesuaian_saldo_cutoff_massal',
        {'pratinjau': false, 'keterangan': alasan},
      );
      if (!mounted) return;
      final st = '${hasil['status']}';
      if (st != '00' && st != 'success') {
        setStateIfMounted(() => _pesan =
            '${hasil['description'] ?? 'Cutoff saldo massal gagal disimpan.'}');
        return;
      }
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${hasil['description'] ?? 'Cutoff saldo massal selesai.'}')));
    } catch (e) {
      setStateIfMounted(() => _pesan = 'Gagal menjalankan cutoff massal: $e');
    } finally {
      setStateIfMounted(() => _menyimpan = false);
    }
  }

  /// Memulihkan saldo member yang buku besar mutasinya bernilai minus (< 0) kembali ke Rp 0.
  Future<void> _pulihkanSaldoMinus() async {
    setStateIfMounted(() {
      _menyimpan = true;
      _pesan = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi(
        'penyesuaian_saldo_rekonsiliasi_minus',
        {'keterangan': 'Rekonsiliasi pemulihan saldo minus ke Rp 0'},
      );
      if (!mounted) return;
      final st = '${hasil['status']}';
      if (st != '00' && st != 'success') {
        setStateIfMounted(() => _pesan =
            '${hasil['description'] ?? 'Gagal memproses rekonsiliasi saldo minus.'}');
        return;
      }
      await _muatRiwayat();
      if (_idAnggota != null) await _cekSaldo();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${hasil['description'] ?? 'Rekonsiliasi selesai.'}')));
    } catch (e) {
      setStateIfMounted(() => _pesan = 'Gagal memulihkan saldo minus: $e');
    } finally {
      setStateIfMounted(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kunci = _cariAnggota.text.trim().toLowerCase();
    final pilihan = kunci.isEmpty
        ? widget.daftarAnggota.take(30).toList()
        : widget.daftarAnggota
            .where((r) => '${r['namaAnggota']}'.toLowerCase().contains(kunci))
            .take(30)
            .toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(
                  child: Text('Penyesuaian Saldo (Opname Saldo Voucher)',
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w700))),
              IconButton(
                  onPressed: _menyimpan
                      ? null
                      : () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 4),
            const Text(
                'Isi saldo yang SEHARUSNYA menurut hasil pemeriksaan. Sistem akan membuat satu '
                'mutasi senilai selisihnya, bukan menimpa saldo, sehingga riwayat mutasi tetap utuh.'),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                flex: 4,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppSearchField(
                        controller: _cariAnggota,
                        hintText: 'Cari anggota',
                        debounce: Duration.zero,
                        onChanged: (_) => setStateIfMounted(() {}),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 210,
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: ListView.builder(
                            itemCount: pilihan.length,
                            itemBuilder: (_, i) {
                              final r = pilihan[i];
                              final terpilih =
                                  '${r['idAnggota']}' == '$_idAnggota';
                              return ListTile(
                                dense: true,
                                selected: terpilih,
                                title: Text('${r['namaAnggota'] ?? ''}',
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    'Saldo tampil: ${_fmtRp.format(r['saldoAkhir'] ?? 0)}',
                                    style: const TextStyle(fontSize: 11)),
                                onTap: () {
                                  setStateIfMounted(() {
                                    _idAnggota = r['idAnggota'];
                                    _namaAnggota = '${r['namaAnggota'] ?? ''}';
                                    _saldoSistem = null;
                                    _saldoFisik.clear();
                                  });
                                  _cekSaldo();
                                },
                              );
                            },
                          ),
                        ),
                      ),
                    ]),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 5,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppInfoBanner(
                        icon: Icons.person_outline,
                        color: AppColors.primary,
                        text: _idAnggota == null
                            ? 'Pilih anggota di sebelah kiri.'
                            : 'Anggota: $_namaAnggota',
                      ),
                      const SizedBox(height: 10),
                      Row(children: [
                        const Expanded(child: Text('Saldo menurut sistem')),
                        _memuatSaldo
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Text(
                                _saldoSistem == null
                                    ? '-'
                                    : _fmtRp.format(_saldoSistem),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                      ]),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _saldoFisik,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(
                            labelText: 'Saldo seharusnya *',
                            isDense: true,
                            border: OutlineInputBorder()),
                        onChanged: (_) => setStateIfMounted(() {}),
                      ),
                      const SizedBox(height: 10),
                      Row(children: [
                        const Expanded(child: Text('Selisih')),
                        Text(
                          _saldoSistem == null ? '-' : _fmtRp.format(_selisih),
                          style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: _selisih < 0
                                  ? AppColors.danger
                                  : AppColors.success),
                        ),
                      ]),
                      if (_saldoSistem != null && _selisih.abs() >= 0.005)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                              _selisih > 0
                                  ? 'Saldo anggota akan DITAMBAH sebesar selisih ini.'
                                  : 'Saldo anggota akan DIKURANGI sebesar selisih ini.',
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _keterangan,
                        maxLines: 2,
                        decoration: const InputDecoration(
                            labelText: 'Alasan penyesuaian *',
                            hintText: 'mis. koreksi topup ganda 19 Agustus',
                            isDense: true,
                            border: OutlineInputBorder()),
                        onChanged: (_) => setStateIfMounted(() {}),
                      ),
                      if (_pesan != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(_pesan!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                        ),
                    ]),
              ),
            ]),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Riwayat penyesuaian & cutoff (${_riwayat.length} data)',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                SizedBox(
                  width: 210,
                  child: AppSearchField(
                    controller: _cariRiwayat,
                    hintText: 'Cari nama / cutoff...',
                    debounce: const Duration(milliseconds: 250),
                    onChanged: (_) => _muatRiwayat(),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed:
                      _mengeksporRiwayat ? null : () => _eksporRiwayat('excel'),
                  icon: const Icon(Icons.table_view_outlined, size: 16),
                  label: const Text('Excel'),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed:
                      _mengeksporRiwayat ? null : () => _eksporRiwayat('pdf'),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                  label: const Text('PDF'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _riwayat.isEmpty
                  ? const Center(child: Text('Belum ada penyesuaian saldo.'))
                  : ListView.separated(
                      itemCount: _riwayat.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final r = _riwayat[i];
                        final selisih =
                            ((r['selisih'] as num?) ?? 0).toDouble();
                        final kode = '${r['kodeMember'] ?? ''}'.trim();
                        final labelMember = kode.isNotEmpty
                            ? '$kode - ${r['namaMember'] ?? '-'}'
                            : '${r['namaMember'] ?? '-'}';
                        return ListTile(
                          dense: true,
                          title: Text(
                              '$labelMember — Saldo Sebelum: ${_fmtRp.format(r['saldoSistem'] ?? 0)} → ${_fmtRp.format(r['saldoFisik'] ?? 0)} (${_fmtRp.format(selisih)})',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: selisih < 0
                                      ? AppColors.danger
                                      : AppColors.success)),
                          subtitle: Text(
                              '${r['waktu'] ?? ''} • ${r['keterangan'] ?? ''} • Oleh: ${r['oleh'] ?? '-'}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11)),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              OutlinedButton.icon(
                onPressed: _menyimpan ? null : _cutoffMassal,
                icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                label: const Text('Cutoff Sisa Semua Member'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _menyimpan ? null : _pulihkanSaldoMinus,
                icon: const Icon(Icons.healing_outlined, size: 16),
                label: const Text('Pulihkan Saldo Minus'),
              ),
              const Spacer(),
              TextButton(
                  onPressed: _menyimpan
                      ? null
                      : () => Navigator.of(context).pop(false),
                  child: const Text('Tutup')),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _siap && !_menyimpan ? _simpan : null,
                icon: _menyimpan
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_outlined, size: 18),
                label: const Text('Simpan Penyesuaian'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
