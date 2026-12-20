import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:core_db/core_db.dart';
import '../../api_client.dart';
import '../../models.dart';
import '../../services/diff_daftar_lokal.dart';
import '../../services/master_offline.dart';
import '../../services/pencarian_nama_member_helper.dart';
import '../../services/sinkronisasi_tabel_service.dart';
import '../../services/simple_xlsx.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/kilau_perubahan.dart';
import '../../widgets/safe_state.dart';
import '../../widgets/jejak_galat.dart';
import '../../widgets/proses_simpan_master.dart';
import '../../widgets/aksi_baris_menu.dart';
import '../../services/simpan_berkas_helper.dart';

final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
final _formatTanggal = DateFormat('dd-MM-yyyy');

/// Normalisasi kunci Satuan Kerja / Tipe Member agar entri master yang bernama
/// sama (mis. beda huruf besar/kecil, spasi ganda, atau tanda hubung seperti
/// `"Yayasan Al Bahjah (Divisi)"` vs `"Yayasan Al-Bahjah (Divisi)"` maupun
/// dua baris `"AB KONVEKSI"`) digabung menjadi satu baris pilihan yang rapi.
@visibleForTesting
String normalisasiKunciFilterTemplateVoucher(String? mentah) {
  if (mentah == null) return '';
  return mentah
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[-_]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}

/// Representasi satu pilihan Satuan Kerja / Divisi / Tipe Member hasil
/// penggabungan entri duplikat untuk dialog Template Topup Voucher.
class OpsiChecklistTemplateVoucher {
  final String kunci;
  final String nama;
  final Set<int> ids;
  final Set<String> varianNamaLower;
  final int jumlahMember;

  const OpsiChecklistTemplateVoucher({
    required this.kunci,
    required this.nama,
    required this.ids,
    required this.varianNamaLower,
    required this.jumlahMember,
  });

  String get labelTampil =>
      jumlahMember > 0 ? '$nama ($jumlahMember member)' : nama;
}

/// Menggabungkan daftar mentah `satuan_kerja_list` atau `tipe_anggota_list`
/// berdasarkan [normalisasiKunciFilterTemplateVoucher] sehingga tidak ada nama
/// divisi/tipe yang muncul ganda di daftar ceklis.
@visibleForTesting
List<OpsiChecklistTemplateVoucher> gabungkanOpsiTemplateVoucher(
  List<Map<String, dynamic>> daftarMentah, {
  bool urutkanAbjad = true,
}) {
  final peta = <String, OpsiChecklistTemplateVoucher>{};
  for (final item in daftarMentah) {
    final namaRaw = '${item['nama'] ?? item['tipeNama'] ?? ''}'.trim();
    if (namaRaw.isEmpty || namaRaw == '-') continue;
    final kunci = normalisasiKunciFilterTemplateVoucher(namaRaw);
    if (kunci.isEmpty) continue;
    final id = (item['id'] as num?)?.toInt();
    final jml = (item['jumlahMember'] as num?)?.toInt() ?? 0;
    final lama = peta[kunci];
    if (lama == null) {
      peta[kunci] = OpsiChecklistTemplateVoucher(
        kunci: kunci,
        nama: namaRaw,
        ids: {if (id != null && id > 0) id},
        varianNamaLower: {namaRaw.toLowerCase()},
        jumlahMember: jml,
      );
    } else {
      final namaTerpilih =
          (lama.jumlahMember == 0 && jml > 0) ? namaRaw : lama.nama;
      peta[kunci] = OpsiChecklistTemplateVoucher(
        kunci: kunci,
        nama: namaTerpilih,
        ids: {
          ...lama.ids,
          if (id != null && id > 0) id,
        },
        varianNamaLower: {
          ...lama.varianNamaLower,
          namaRaw.toLowerCase(),
        },
        jumlahMember: lama.jumlahMember + jml,
      );
    }
  }
  final hasil = peta.values.toList();
  if (urutkanAbjad) {
    hasil.sort((a, b) => a.nama.toLowerCase().compareTo(b.nama.toLowerCase()));
  }
  return hasil;
}

/// Menyaring daftar member aktif berdasarkan multi-pilihan Satuan Kerja / Unit
/// dan multi-pilihan Kategori / Tipe Member.
///
/// - Bila [semuaSatuanKerja] `true` (atau [satuanKerjaTerpilih] kosong), semua
///   divisi/unit disertakan.
/// - Bila [semuaTipe] `true` (atau [tipeTerpilih] kosong), semua kategori/tipe
///   member disertakan.
@visibleForTesting
List<Map<String, dynamic>> saringAnggotaUntukTemplateVoucher({
  required List<Map<String, dynamic>> semuaAnggota,
  required bool semuaSatuanKerja,
  required List<OpsiChecklistTemplateVoucher> satuanKerjaTerpilih,
  required bool semuaTipe,
  required List<OpsiChecklistTemplateVoucher> tipeTerpilih,
  String filterKelamin = 'SEMUA',
}) {
  final pakaiFilterSk = !semuaSatuanKerja && satuanKerjaTerpilih.isNotEmpty;
  final pakaiFilterTipe = !semuaTipe && tipeTerpilih.isNotEmpty;

  final skIds = <int>{
    for (final g in satuanKerjaTerpilih) ...g.ids,
  };
  final skKeys = <String>{
    for (final g in satuanKerjaTerpilih) g.kunci,
  };
  final skNames = <String>[
    for (final g in satuanKerjaTerpilih) ...g.varianNamaLower,
  ];

  final tipeIds = <int>{
    for (final g in tipeTerpilih) ...g.ids,
  };
  final tipeKeys = <String>{
    for (final g in tipeTerpilih) g.kunci,
  };

  return semuaAnggota.where((m) {
    if (m['aktif'] == false) return false;
    if (filterKelamin == 'P' || filterKelamin == 'L') {
      final jk = '${m['jenisKelamin'] ?? ''}'.trim().toUpperCase();
      final info =
          '${m['unit'] ?? ''} ${m['cabangNama'] ?? ''} ${m['satuanKerjaNama'] ?? ''} ${m['tipeNama'] ?? ''}'
              .toLowerCase();
      final isP = jk == 'P' ||
          info.contains('banat') ||
          info.contains('perempuan') ||
          info.contains('putri') ||
          info.contains('akhwat');
      final isL = jk == 'L' ||
          info.contains('banin') ||
          info.contains('putra') ||
          info.contains('ikhwan');
      if (filterKelamin == 'P' && !isP) return false;
      if (filterKelamin == 'L' && !isL) return false;
    }
    if (pakaiFilterSk) {
      final mSkId = (m['satuanKerjaId'] as num?)?.toInt();
      final mSkNama = '${m['satuanKerjaNama'] ?? ''}'.trim().toLowerCase();
      final mUnit = '${m['unit'] ?? ''}'.trim().toLowerCase();
      final mSkKey = normalisasiKunciFilterTemplateVoucher(mSkNama);
      final mUnitKey = normalisasiKunciFilterTemplateVoucher(mUnit);

      final cocokId = mSkId != null && mSkId > 0 && skIds.contains(mSkId);
      final cocokKey = (mSkKey.isNotEmpty && skKeys.contains(mSkKey)) ||
          (mUnitKey.isNotEmpty && skKeys.contains(mUnitKey));
      final cocokSub = skNames.any((target) =>
          target.isNotEmpty &&
          ((mSkNama.isNotEmpty && mSkNama.contains(target)) ||
              (mUnit.isNotEmpty && mUnit.contains(target))));
      if (!cocokId && !cocokKey && !cocokSub) return false;
    }
    if (pakaiFilterTipe) {
      final idAnggotaTipe = (m['tipeAnggotaKoperasiId'] as num?)?.toInt();
      final namaTipeKey =
          normalisasiKunciFilterTemplateVoucher('${m['tipeNama'] ?? ''}');
      final cocokTipeId =
          idAnggotaTipe != null && tipeIds.contains(idAnggotaTipe);
      final cocokTipeNama =
          namaTipeKey.isNotEmpty && tipeKeys.contains(namaTipeKey);
      if (!cocokTipeId && !cocokTipeNama) return false;
    }
    return true;
  }).toList();
}

/// Tab "Topup" (padanan `_manajemen_topup.jsp`) -- riwayat pengisian saldo
/// member + entry baru. Gerbang tulis (tambah/ubah/hapus) memakai
/// `Sesi.instance.bolehEntryTopup` (padanan `Tbmrole.bolehEntryTopup`),
/// BEDA dari gerbang CRUD tab lain yg pakai `bolehKelola` -- melihat riwayat
/// tetap terbuka utk siapa saja yg bisa membuka layar Pelanggan (mode
/// "Hanya Baca" spt JSP saat `!canEdit`).
class AnggotaTabTopup extends StatefulWidget {
  const AnggotaTabTopup({super.key});

  @override
  State<AnggotaTabTopup> createState() => _AnggotaTabTopupState();
}

class _AnggotaTabTopupState extends State<AnggotaTabTopup> with JejakGalat {
  bool _memuat = true;
  String? _pesanError;
  List<Map<String, dynamic>> _daftar = [];
  int _halaman = 1;
  int _total = 0;
  String _kataKunci = '';
  bool _memprosesBerkas = false;
  static const _pageSize = 15;

  // State untuk Tab Tagihan Online (Invoice / VA)
  bool _tabTagihanOnline = false;
  bool _memuatTagihanOnline = false;
  String? _pesanErrorTagihanOnline;
  List<Map<String, dynamic>> _daftarTagihanOnline = [];
  int _halamanTagihanOnline = 1;
  int _totalTagihanOnline = 0;
  String _filterStatusTagihanOnline = 'SEMUA';

  @override
  void initState() {
    super.initState();
    _muatDaftar();
  }

  /// Diff emisi "lokal dulu" -- menggerakkan animasi kilau baris (termasuk
  /// topup yang baru dicatat operator lain).
  final DiffDaftarLokal _diff = DiffDaftarLokal();

  Future<void> _muatDaftar() async {
    setStateIfMounted(() {
      _memuat = true;
      _pesanError = null;
    });
    try {
      // Baca LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot cache tampil
      // seketika, hasil server menyusul + diff utk kilau baris. Baris deposit
      // sudah ber-kolom 'id' sehingga kolomKunci tidak perlu disetel.
      await MasterOffline.daftarCacheDulu(
          'deposit_list',
          {
            'keyword': _kataKunci.isEmpty ? null : _kataKunci,
            'page': _halaman,
            'page_size': _pageSize,
          },
          'master:deposit_topup:${Sesi.instance.idTokoTerpilih ?? 'semua'}', onData: (hasil) {
        if (!mounted) return;
        setStateIfMounted(() {
          _daftar = _diff.terapkan(hasil);
          _total = _diff.total ?? _daftar.length;
        });
      });
    } catch (e) {
      if (mounted) setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _muatDaftarTagihanOnline() async {
    setStateIfMounted(() {
      _memuatTagihanOnline = true;
      _pesanErrorTagihanOnline = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('tagihan_online_list', {
        'keyword': _kataKunci.isEmpty ? null : _kataKunci,
        'status': _filterStatusTagihanOnline,
        'page': _halamanTagihanOnline,
        'page_size': _pageSize,
      });
      if (!mounted) return;
      final rawList = (hasil['data'] as List?) ?? [];
      setStateIfMounted(() {
        _daftarTagihanOnline =
            rawList.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _totalTagihanOnline =
            (hasil['total_data'] as num?)?.toInt() ?? _daftarTagihanOnline.length;
      });
    } catch (e) {
      if (mounted) {
        setStateIfMounted(() => _pesanErrorTagihanOnline = terapkanGalat(e));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memuatTagihanOnline = false);
    }
  }

  Future<void> _cekStatusTagihanOnline(Map<String, dynamic> item) async {
    try {
      final hasil = await ApiClient.instance.aksi('tagihan_online_cek_status', {
        'id': item['id'],
        'no_invoice': item['no_invoice'],
      });
      final statusLabel = hasil['status_label'] ?? '-';
      final statusTagihan = hasil['status_tagihan'] ?? '';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Status Tagihan ${item['no_invoice']}: $statusLabel'),
        backgroundColor:
            statusTagihan == 'PAID' ? AppColors.success : AppColors.primary,
        duration: const Duration(seconds: 4),
      ));
      await _muatDaftarTagihanOnline();
      if (statusTagihan == 'PAID') {
        await _muatDaftar();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Gagal mengecek status: $e'),
        backgroundColor: Colors.red,
      ));
    }
  }

  Future<void> _cariUlang(String v) async {
    setStateIfMounted(() {
      _kataKunci = v;
      _halaman = 1;
      _halamanTagihanOnline = 1;
    });
    if (_tabTagihanOnline) {
      await _muatDaftarTagihanOnline();
    } else {
      await _muatDaftar();
    }
  }

  Future<void> _pindahHalaman(int h) async {
    setStateIfMounted(() => _halaman = h);
    await _muatDaftar();
  }

  Future<List<Map<String, dynamic>>> _ambilSemuaData() async {
    final semua = <Map<String, dynamic>>[];
    var page = 1;
    while (true) {
      final hasil = await ApiClient.instance.aksi('deposit_list', {
        'keyword': _kataKunci.isEmpty ? null : _kataKunci,
        'page': page,
        'page_size': 100,
      });
      final data =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      semua.addAll(data);
      final total = (hasil['total'] as num?)?.toInt() ?? semua.length;
      if (data.isEmpty || semua.length >= total) return semua;
      page++;
    }
  }

  void _info(String pesan) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pesan)));
  }

  Future<void> _downloadExcel() async {
    setStateIfMounted(() => _memprosesBerkas = true);
    try {
      final data = await _ambilSemuaData();
      final bytes = buildSimpleXlsx(
        sheetName: 'Topup',
        headers: const [
          'ID_MEMBER',
          'KODE_MEMBER',
          'KODE_PEGAWAI',
          'NIS',
          'NISN',
          'NIM',
          'NUPTK',
          'NIDN',
          'NAMA_MEMBER',
          'UNIT',
          'NOMINAL',
          'WAKTU',
          'TANGGAL_EXPIRED',
          'METODE_PEMBAYARAN',
          'KETERANGAN',
        ],
        rows: data
            .map((d) => <Object?>[
                  d['idMember'] ?? '',
                  d['kodeMember'] ?? '',
                  d['kodePegawai'] ?? '',
                  d['nis'] ?? '',
                  d['nisn'] ?? '',
                  d['nim'] ?? '',
                  d['nuptk'] ?? '',
                  d['nidn'] ?? '',
                  d['namaMember'] ?? '',
                  d['unitMember'] ?? d['unit'] ?? '',
                  (d['nominal'] as num?) ?? 0,
                  d['waktu'] ?? '',
                  d['tanggalExpired'] ?? '',
                  d['jenisPembayaranNama'] ?? '',
                  d['keterangan'] ?? '',
                ])
            .toList(),
      );
      final lokasi = await SimpanBerkasHelper.simpanBytes(
        dialogTitle: 'Simpan Riwayat Topup',
        fileName:
            'Topup_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx',
        allowedExtensions: const ['xlsx'],
        bytes: bytes,
      );
      if (lokasi != null) {
        await File(lokasi).writeAsBytes(bytes);
        _info('${data.length} data topup berhasil diekspor.');
      }
    } catch (e) {
      _info('Excel belum berhasil dibuat. Silakan coba lagi. Detail: $e');
    } finally {
      setStateIfMounted(() => _memprosesBerkas = false);
    }
  }

  Future<void> _downloadTemplateExcel() async {
    setStateIfMounted(() => _memprosesBerkas = true);
    try {
      final hasilFutures = await Future.wait([
        ApiClient.instance.aksi('satuan_kerja_list', {
          'tampilkan_nonaktif': false,
          'sertakan_unit_member': true,
        }),
        ApiClient.instance.aksi('tipe_anggota_list', {}),
      ]);
      final satuanKerjaRaw = ((hasilFutures[0]['data'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final tipeRaw = ((hasilFutures[1]['data'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();

      final opsiSatuanKerja =
          gabungkanOpsiTemplateVoucher(satuanKerjaRaw, urutkanAbjad: true);
      final opsiTipe =
          gabungkanOpsiTemplateVoucher(tipeRaw, urutkanAbjad: false);

      if (!mounted) return;
      final konfirmasi = await showDialog<_HasilPilihanTemplateVoucher>(
        context: context,
        builder: (_) => _DialogPilihTemplateVoucher(
          opsiSatuanKerja: opsiSatuanKerja,
          opsiTipe: opsiTipe,
        ),
      );
      if (konfirmasi == null) return;

      final semuaSk = konfirmasi.semuaSatuanKerja;
      final skPilihan = konfirmasi.satuanKerjaTerpilih;
      final semuaTipe = konfirmasi.semuaTipe;
      final tipePilihan = konfirmasi.tipeTerpilih;

      final semua = <Map<String, dynamic>>[];
      var halaman = 1;
      while (true) {
        final hasil = await ApiClient.instance.aksi('anggota_list', {
          'page': halaman,
          'page_size': 100,
        });
        final data = ((hasil['data'] as List?) ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        semua.addAll(data);
        final total = (hasil['total'] as num?)?.toInt() ?? semua.length;
        if (data.isEmpty || semua.length >= total) break;
        halaman++;
      }

      final anggota = saringAnggotaUntukTemplateVoucher(
        semuaAnggota: semua,
        semuaSatuanKerja: semuaSk,
        satuanKerjaTerpilih: skPilihan,
        semuaTipe: semuaTipe,
        tipeTerpilih: tipePilihan,
        filterKelamin: konfirmasi.filterKelamin,
      );

      final ringkasSk = semuaSk || skPilihan.isEmpty
          ? 'Semua Satuan Kerja'
          : (skPilihan.length == 1
              ? skPilihan.first.nama
              : '${skPilihan.length} Divisi/Unit');
      final ringkasTipe = semuaTipe || tipePilihan.isEmpty
          ? ''
          : (tipePilihan.length == 1
              ? tipePilihan.first.nama
              : '${tipePilihan.length} Tipe Member');

      if (anggota.isEmpty) {
        _info(
            'Tidak ada member aktif pada pilihan "$ringkasSk"${ringkasTipe.isNotEmpty ? ' (Kategori: $ringkasTipe)' : ''}.');
        return;
      }
      final bagianLabel = <String>[
        if (!semuaSk && skPilihan.isNotEmpty)
          (skPilihan.length == 1
              ? skPilihan.first.nama
              : '${skPilihan.length}_Divisi'),
        if (!semuaTipe && tipePilihan.isNotEmpty)
          (tipePilihan.length == 1
              ? tipePilihan.first.nama
              : '${tipePilihan.length}_Tipe'),
      ];
      final labelFilter =
          bagianLabel.isEmpty ? 'Semua_Unit' : bagianLabel.join('_');
      final bytes = buildSimpleXlsx(
        sheetName: 'Template Topup',
        headers: const [
          'ID_MEMBER',
          'KODE_MEMBER',
          'KODE_PEGAWAI',
          'NIS',
          'NISN',
          'NIM',
          'NUPTK',
          'NIDN',
          'NAMA_MEMBER',
          'TIPE_MEMBER',
          'SATUAN_KERJA',
          'UNIT',
          'NOMINAL',
          'WAKTU',
          'TANGGAL_EXPIRED',
          'METODE_PEMBAYARAN',
          'KETERANGAN',
        ],
        rows: anggota
            .map((m) => <Object?>[
                  m['id'] ?? '',
                  m['kode'] ?? m['kodeIdentitas'] ?? '',
                  m['kodePegawai'] ?? '',
                  m['nis'] ?? '',
                  m['nisn'] ?? '',
                  m['nim'] ?? '',
                  m['nuptk'] ?? '',
                  m['nidn'] ?? '',
                  m['nama'] ?? '',
                  m['tipeNama'] ?? '',
                  m['satuanKerjaNama'] ?? m['unit'] ?? '',
                  m['unit'] ?? m['satuanKerjaNama'] ?? '',
                  '',
                  '',
                  '',
                  '',
                  '',
                ])
            .toList(),
      );
      final lokasi = await SimpanBerkasHelper.simpanBytes(
        dialogTitle: 'Simpan Template Topup Voucher',
        fileName:
            'Template_Topup_${labelFilter.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx',
        allowedExtensions: const ['xlsx'],
        bytes: bytes,
      );
      if (lokasi != null) {
        await File(lokasi).writeAsBytes(bytes);
        _info(
            '${anggota.length} member ($labelFilter) berhasil dimasukkan ke template Excel.');
      }
    } catch (e) {
      _info(
          'Template Excel belum berhasil dibuat. Silakan coba lagi. Detail: $e');
    } finally {
      setStateIfMounted(() => _memprosesBerkas = false);
    }
  }

  Future<void> _uploadExcel() async {
    final dipilih = await FilePicker.platform.pickFiles(
      dialogTitle: 'Pilih Excel Topup',
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
      withData: true,
    );
    if (dipilih == null || dipilih.files.isEmpty) return;
    final file = dipilih.files.single;
    final bytes = file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (bytes == null) {
      _info('File tidak dapat dibaca. Pilih kembali file Excel.');
      return;
    }
    setStateIfMounted(() => _memprosesBerkas = true);
    var berhasil = 0;
    var gagal = 0;
    final rincian = <String>[];
    try {
      final tabel = readSimpleXlsx(Uint8List.fromList(bytes));
      if (tabel.length < 2) {
        throw const FormatException('Excel tidak memiliki baris data.');
      }
      final header = <String, int>{};
      for (var i = 0; i < tabel.first.length; i++) {
        header[tabel.first[i].trim().toUpperCase()] = i;
      }
      final kolomKode = header['KODE_MEMBER'];
      final kolomId = header['ID_MEMBER'];
      final kolomKodePegawai = header['KODE_PEGAWAI'];
      final kolomNis = header['NIS'];
      final kolomNisn = header['NISN'];
      final kolomNim = header['NIM'];
      final kolomNuptk = header['NUPTK'];
      final kolomNidn = header['NIDN'];
      final kolomNominal = header['NOMINAL'];
      String ambilIdentitas(List<String> row) {
        for (final idx in [
          kolomKode,
          kolomKodePegawai,
          kolomNis,
          kolomNisn,
          kolomNim,
          kolomNuptk,
          kolomNidn,
        ]) {
          if (idx != null && idx < row.length) {
            final v = row[idx].trim().replaceFirst(RegExp(r'\.0$'), '');
            if (v.isNotEmpty) return v;
          }
        }
        return '';
      }
      if ((kolomKode == null &&
              kolomId == null &&
              kolomKodePegawai == null &&
              kolomNis == null &&
              kolomNisn == null &&
              kolomNim == null &&
              kolomNuptk == null &&
              kolomNidn == null) ||
          kolomNominal == null) {
        throw const FormatException(
            'Kolom ID_MEMBER / KODE_MEMBER / KODE_PEGAWAI / NIS / NISN / NIM / NUPTK / NIDN, serta NOMINAL wajib tersedia.');
      }
      final jumlahCalon = tabel.skip(1).where((row) {
        final kode = ambilIdentitas(row);
        final id =
            kolomId != null && kolomId < row.length ? row[kolomId].trim() : '';
        return kode.isNotEmpty || id.isNotEmpty;
      }).length;
      if (!mounted) return;
      final lanjut = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Konfirmasi Upload Topup'),
          content: Text(
            'Ditemukan $jumlahCalon baris yang akan diperiksa. Setiap baris '
            'valid akan menambah saldo member dan tercatat sebagai transaksi '
            'baru. Pastikan file ini belum pernah diunggah agar saldo tidak '
            'bertambah dua kali.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Ya, Proses'),
            ),
          ],
        ),
      );
      if (lanjut != true) return;
      var checksum = 2166136261;
      for (final byte in bytes) {
        checksum = ((checksum ^ byte) * 16777619) & 0xffffffff;
      }
      final referensiUpload = checksum.toRadixString(16);
      String nilai(List<String> row, String nama) {
        final index = header[nama];
        return index == null || index >= row.length ? '' : row[index].trim();
      }

      for (var i = 1; i < tabel.length; i++) {
        final row = tabel[i];
        final kode = ambilIdentitas(row);
        final idMemberText = kolomId == null || kolomId >= row.length
            ? ''
            : row[kolomId].trim().replaceFirst(RegExp(r'\.0$'), '');
        int? idMember = int.tryParse(idMemberText);
        final nominalInput =
            kolomNominal >= row.length ? '' : row[kolomNominal].trim();
        final nominalText = nominalInput
            .replaceAll(RegExp(r'[^0-9,.-]'), '')
            .replaceAll(',', '.');
        final nominal = double.tryParse(nominalText) ?? 0;
        if (kode.isEmpty && idMember == null) continue;
        // Template berisi seluruh anggota pada tipe terpilih; baris tanpa
        // nominal sengaja dibiarkan kosong agar hanya member yang diisi yang
        // diproses saat upload.
        if (nominalInput.isEmpty) continue;
        if ((kode.isEmpty && idMember == null) || nominal <= 0) {
          gagal++;
          rincian.add('Baris ${i + 1}: kode kosong atau nominal tidak valid.');
          continue;
        }
        try {
          if (idMember == null) {
            final cari = await ApiClient.instance.aksi('anggota_list', {
              'keyword': kode,
              'page_size': 15,
            });
            final anggota = ((cari['data'] as List?) ?? [])
                .cast<Map<String, dynamic>>()
                .where((m) =>
                    '${m['kode'] ?? ''}'.trim() == kode ||
                    '${m['kodeIdentitas'] ?? ''}'.trim() == kode ||
                    '${m['kodePegawai'] ?? ''}'.trim() == kode ||
                    '${m['nis'] ?? ''}'.trim() == kode ||
                    '${m['nisn'] ?? ''}'.trim() == kode ||
                    '${m['nim'] ?? ''}'.trim() == kode ||
                    '${m['nuptk'] ?? ''}'.trim() == kode ||
                    '${m['nidn'] ?? ''}'.trim() == kode)
                .toList();
            if (anggota.isEmpty) {
              throw FormatException('identitas member "$kode" tidak ditemukan.');
            }
            idMember = (anggota.first['id'] as num).toInt();
          }
          await ApiClient.instance.aksi('topup_saldo', {
            'idempotency_key': 'TOPUP-XLSX-$referensiUpload-$i',
            'id_member': idMember,
            'nominal': nominal,
            'keterangan': nilai(row, 'KETERANGAN'),
            if (nilai(row, 'WAKTU').isNotEmpty) 'waktu': nilai(row, 'WAKTU'),
            if (nilai(row, 'TANGGAL_EXPIRED').isNotEmpty)
              'tanggal_expired': nilai(row, 'TANGGAL_EXPIRED'),
          });
          berhasil++;
        } catch (e) {
          gagal++;
          rincian.add('Baris ${i + 1}: $e');
        }
      }
      _info('Upload selesai: $berhasil berhasil, $gagal gagal.'
          '${rincian.isEmpty ? '' : ' ${rincian.take(3).join(' ')}'}');
      await _muatDaftar();
    } catch (e) {
      _info(
          'Excel belum dapat diproses. Gunakan hasil Download Excel sebagai template. Detail: $e');
    } finally {
      setStateIfMounted(() => _memprosesBerkas = false);
    }
  }

  Future<void> _cetakPdf() async {
    setStateIfMounted(() => _memprosesBerkas = true);
    try {
      final data = await _ambilSemuaData();
      if (data.isEmpty) {
        _info('Tidak ada data topup untuk dicetak.');
        return;
      }
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('Riwayat Topup Member',
                style:
                    pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            if (_kataKunci.isNotEmpty) pw.Text('Filter: $_kataKunci'),
            pw.Text(
                'Dicetak: ${DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now())}'),
            pw.SizedBox(height: 8),
          ],
        ),
        build: (_) => [
          pw.TableHelper.fromTextArray(
            headers: const [
              'Waktu',
              'Kode',
              'Member',
              'Unit',
              'Nominal',
              'Metode',
              'Keterangan'
            ],
            data: data
                .map((d) => [
                      '${d['waktu'] ?? ''}',
                      '${d['kodeMember'] ?? ''}',
                      '${d['namaMember'] ?? ''}',
                      '${d['unitMember'] ?? d['unit'] ?? '-'}',
                      _formatRupiah.format((d['nominal'] as num?) ?? 0),
                      '${d['jenisPembayaranNama'] ?? ''}',
                      '${d['keterangan'] ?? ''}',
                    ])
                .toList(),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerStyle:
                pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          )
        ],
      ));
      await Printing.layoutPdf(
          onLayout: (_) => doc.save(), name: 'Riwayat_Topup.pdf');
    } catch (e) {
      _info('PDF belum berhasil dibuat. Silakan coba lagi. Detail: $e');
    } finally {
      setStateIfMounted(() => _memprosesBerkas = false);
    }
  }

  Future<void> _bukaForm({Map<String, dynamic>? deposit}) async {
    final tersimpan = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FormTopup(deposit: deposit),
    );
    if (tersimpan == true) await _muatDaftar();
  }

  Future<void> _bukaTopupOnline() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _FormTopupOnline(),
    );
    // Arahkan kasir langsung ke tab Tagihan Online agar nomor invoice
    // yang baru dibuat langsung terlihat dan dapat dicek statusnya.
    if (mounted) {
      setStateIfMounted(() => _tabTagihanOnline = true);
      await _muatDaftarTagihanOnline();
      await _muatDaftar();
    }
  }

  Future<void> _hapus(Map<String, dynamic> d) async {
    final konfirmasi = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Hapus Entri Topup?'),
        content: Text(
            'Topup ${_formatRupiah.format((d['nominal'] as num?) ?? 0)} untuk "${d['namaMember']}" akan dihapus permanen dan MENGURANGI saldo member secara langsung.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Hapus')),
        ],
      ),
    );
    if (konfirmasi != true) return;
    if (!mounted) return;
    try {
      // Lokal dulu, baru dikirim (pola master).
      await prosesSimpanMaster(
        context,
        aksi: 'deposit_hapus',
        body: {'id': d['id']},
        kunci: 'deposit:${d['id']}',
      );
      await _muatDaftar();
    } catch (e) {
      if (mounted) {
        snackbarGalat(context, e);
      }
    }
  }

  int get _totalHalaman => (_total / _pageSize).ceil().clamp(1, 999999);
  int get _totalHalamanTagihanOnline =>
      (_totalTagihanOnline / _pageSize).ceil().clamp(1, 999999);

  Widget _bangunKontenTagihanOnline(bool bolehEdit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          final sempit = constraints.maxWidth < 850;
          final pencarian = AppSearchField(
            hintText: 'Cari no. invoice BMT atau nama member...',
            debounce: const Duration(milliseconds: 450),
            onChanged: _cariUlang,
          );
          final filterDanAksi = Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Filter Status Tagihan
              DropdownButton<String>(
                value: _filterStatusTagihanOnline,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'SEMUA', child: Text('Semua Status')),
                  DropdownMenuItem(
                      value: 'MENUNGGU', child: Text('Menunggu Pembayaran')),
                  DropdownMenuItem(value: 'LUNAS', child: Text('Lunas')),
                  DropdownMenuItem(
                      value: 'KADALUARSA', child: Text('Kadaluarsa')),
                ],
                onChanged: (val) {
                  if (val == null) return;
                  setStateIfMounted(() {
                    _filterStatusTagihanOnline = val;
                    _halamanTagihanOnline = 1;
                  });
                  _muatDaftarTagihanOnline();
                },
              ),
              OutlinedButton.icon(
                onPressed: _memuatTagihanOnline ? null : _muatDaftarTagihanOnline,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Refresh'),
              ),
              if (bolehEdit)
                ElevatedButton.icon(
                  onPressed: _bukaTopupOnline,
                  icon: const Icon(Icons.add_card_outlined, size: 18),
                  label: const Text('Buat Tagihan Online'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                  ),
                ),
            ],
          );
          if (sempit) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                pencarian,
                const SizedBox(height: 8),
                filterDanAksi,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: pencarian),
              const SizedBox(width: 8),
              Flexible(child: filterDanAksi),
            ],
          );
        }),
        if (_memuatTagihanOnline) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (_pesanErrorTagihanOnline != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.red.shade200),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _pesanErrorTagihanOnline!,
                    style: const TextStyle(color: Colors.red, fontSize: 12.5),
                  ),
                ),
                TextButton(
                  onPressed: _muatDaftarTagihanOnline,
                  child: const Text('Coba Lagi'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        AppDataTable(
          minWidth: 950,
          emptyText: 'Belum ada tagihan online (Invoice / VA) yang tercatat.',
          columns: const [
            AppTableColumn('No. Invoice / Tanggal', flex: 3),
            AppTableColumn('Member', flex: 3),
            AppTableColumn('Total Tagihan', flex: 2, align: TextAlign.right),
            AppTableColumn('Kanal / Bank', flex: 2),
            AppTableColumn('Status', flex: 2, align: TextAlign.center),
            AppTableColumn('Aksi', width: 140, align: TextAlign.center),
          ],
          rows: _daftarTagihanOnline.map((item) {
            final noInvoice = '${item['no_invoice'] ?? '-'}';
            final status = '${item['status'] ?? ''}';
            final statusLabel = '${item['status_label'] ?? status}';
            final waktuDibuat = '${item['waktu_dibuat'] ?? '-'}';
            final waktuKadaluarsa = '${item['waktu_kadaluarsa'] ?? '-'}';
            final waktuBayar = '${item['waktu_bayar'] ?? ''}';
            final total = (item['total'] as num?)?.toDouble() ?? 0.0;

            Color statusColor;
            Color statusBg;
            IconData statusIcon;
            if (status == 'PAID') {
              statusColor = AppColors.success;
              statusBg = AppColors.latarLembut(AppColors.success);
              statusIcon = Icons.check_circle_outline;
            } else if (status == 'EXPIRED') {
              statusColor = Colors.grey.shade700;
              statusBg = Colors.grey.shade200;
              statusIcon = Icons.cancel_outlined;
            } else {
              statusColor = Colors.orange.shade800;
              statusBg = Colors.orange.shade50;
              statusIcon = Icons.pending_actions_outlined;
            }

            return AppTableRowData(
              cells: [
                AppTableCell(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SelectableText(
                            noInvoice,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.copy, size: 14),
                            tooltip: 'Salin nomor invoice',
                            splashRadius: 16,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: noInvoice));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Nomor invoice $noInvoice disalin!'),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      Text(
                        'Dibuat: $waktuDibuat',
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                      ),
                      if (status != 'PAID' && waktuKadaluarsa != '-')
                        Text(
                          'Batas bayar: $waktuKadaluarsa',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.orange.shade800,
                          ),
                        ),
                      if (waktuBayar.isNotEmpty)
                        Text(
                          'Dibayar: $waktuBayar',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.success,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                AppTableCell(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${item['nama_member'] ?? '-'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if ('${item['kode_member'] ?? ''}'.isNotEmpty)
                        Text(
                          'ID: ${item['kode_member']}',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade600,
                          ),
                        ),
                    ],
                  ),
                ),
                AppTableCell.text(
                  _formatRupiah.format(total),
                  flex: 2,
                  align: TextAlign.right,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: status == 'PAID' ? AppColors.success : AppColors.primary,
                  ),
                ),
                AppTableCell(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${item['bank'] ?? 'Online BMT'}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if ('${item['channel'] ?? ''}'.isNotEmpty)
                        Text(
                          '${item['channel']}',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.grey.shade600,
                          ),
                        ),
                    ],
                  ),
                ),
                AppTableCell(
                  flex: 2,
                  align: TextAlign.center,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(statusIcon, size: 13, color: statusColor),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: statusColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                AppTableCell(
                  width: 140,
                  align: TextAlign.center,
                  child: OutlinedButton.icon(
                    onPressed: () => _cekStatusTagihanOnline(item),
                    icon: const Icon(Icons.sync, size: 14),
                    label: const Text('Cek Status', style: TextStyle(fontSize: 11)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ],
            );
          }).toList(),
          pagination: AppTablePagination(
            halaman: _halamanTagihanOnline,
            totalHalaman: _totalHalamanTagihanOnline,
            totalData: _totalTagihanOnline,
            labelData: 'tagihan online',
            onSebelumnya: _halamanTagihanOnline > 1
                ? () {
                    setStateIfMounted(
                        () => _halamanTagihanOnline = _halamanTagihanOnline - 1);
                    _muatDaftarTagihanOnline();
                  }
                : null,
            onBerikutnya: _halamanTagihanOnline < _totalHalamanTagihanOnline
                ? () {
                    setStateIfMounted(
                        () => _halamanTagihanOnline = _halamanTagihanOnline + 1);
                    _muatDaftarTagihanOnline();
                  }
                : null,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_memuat) return const Center(child: CircularProgressIndicator());
    if (_pesanError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 12),
              Text(_pesanError!, textAlign: TextAlign.center),
              AppDetailGalatOpsional(detail: detailUntuk(_pesanError)),
              const SizedBox(height: 16),
              ElevatedButton(
                  onPressed: _muatDaftar, child: const Text('Coba Lagi')),
            ],
          ),
        ),
      );
    }
    final bolehEdit = Sesi.instance.bolehEntryTopup;
    return RefreshIndicator(
      onRefresh: () async {
        if (_tabTagihanOnline) {
          await _muatDaftarTagihanOnline();
        } else {
          await _muatDaftar();
        }
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          // Sub-Tab Switcher: Riwayat Saldo Masuk vs Tagihan Online (Invoice / VA)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.account_balance_wallet_outlined, size: 18),
                    label: Text('Riwayat Saldo Masuk'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.receipt_long_outlined, size: 18),
                    label: Text('Tagihan Online (Invoice / VA)'),
                  ),
                ],
                selected: {_tabTagihanOnline},
                onSelectionChanged: (nilai) {
                  setStateIfMounted(() {
                    _tabTagihanOnline = nilai.first;
                    _halamanTagihanOnline = 1;
                  });
                  if (_tabTagihanOnline) {
                    _muatDaftarTagihanOnline();
                  } else {
                    _muatDaftar();
                  }
                },
              ),
            ),
          ),
          if (!bolehEdit)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.latarLembut(AppColors.warning),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline, size: 18, color: AppColors.warning),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Mode Hanya Baca -- Anda tidak memiliki hak akses "Boleh Entry Topup". Hubungi admin untuk mengaktifkannya.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          if (_tabTagihanOnline)
            _bangunKontenTagihanOnline(bolehEdit)
          else ...[
            LayoutBuilder(builder: (context, constraints) {
            final sempit = constraints.maxWidth < 850;
            final pencarian = AppSearchField(
              hintText: 'Cari nama member...',
              debounce: const Duration(milliseconds: 450),
              onChanged: _cariUlang,
            );
            final aksi = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _memprosesBerkas ? null : _downloadExcel,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Download Excel'),
                ),
                if (bolehEdit)
                  OutlinedButton.icon(
                    onPressed: _memprosesBerkas ? null : _downloadTemplateExcel,
                    icon: const Icon(Icons.table_view_outlined, size: 18),
                    label: const Text('Template Excel'),
                  ),
                if (bolehEdit)
                  OutlinedButton.icon(
                    onPressed: _memprosesBerkas ? null : _uploadExcel,
                    icon: const Icon(Icons.file_upload_outlined, size: 18),
                    label: const Text('Upload Excel'),
                  ),
                OutlinedButton.icon(
                  onPressed: _memprosesBerkas ? null : _cetakPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('Cetak PDF'),
                ),
                if (bolehEdit)
                  ElevatedButton.icon(
                    onPressed: _memprosesBerkas ? null : () => _bukaForm(),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Tambah Topup'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                    ),
                  ),
                if (bolehEdit)
                  OutlinedButton.icon(
                    onPressed: _memprosesBerkas ? null : _bukaTopupOnline,
                    icon: const Icon(Icons.account_balance_outlined, size: 18),
                    label: const Text('Topup Online'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: BorderSide(color: AppColors.primary),
                    ),
                  ),
              ],
            );
            if (sempit) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  pencarian,
                  const SizedBox(height: 8),
                  aksi,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: pencarian),
                const SizedBox(width: 8),
                Flexible(child: aksi),
              ],
            );
          }),
          if (_memprosesBerkas) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 12),
          AppDataTable(
            minWidth: 980,
            emptyText: 'Belum ada riwayat topup.',
            columns: [
              const AppTableColumn('Waktu', flex: 2),
              const AppTableColumn('Member', flex: 3),
              const AppTableColumn('Unit', flex: 2),
              const AppTableColumn('Nominal', flex: 2, align: TextAlign.right),
              const AppTableColumn('Metode / Ket.', flex: 3),
              AppTableColumn('Aksi',
                  width: bolehEdit ? 64 : 24, align: TextAlign.center),
            ],
            rows: _daftar.map((d) {
              final expired = d['tanggalExpired'] != null;
              final unitText = '${d['unitMember'] ?? d['unit'] ?? ''}'.trim();
              return AppTableRowData(
                cells: [
                  AppTableCell(
                    flex: 2,
                    child: KilauBaris(
                      kunci: '${d['id'] ?? d['_kunci'] ?? ''}',
                      idBaru: _diff.idBaru,
                      idBerubah: _diff.idBerubah,
                      child: Text('${d['waktu'] ?? '-'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5)),
                    ),
                  ),
                  AppTableCell(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${d['namaMember'] ?? '-'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w700)),
                        if (expired)
                          Text('Kadaluarsa: ${d['tanggalExpired']}',
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.warning)),
                      ],
                    ),
                  ),
                  AppTableCell.text(
                    unitText.isEmpty ? '-' : unitText,
                    flex: 2,
                    maxLines: 2,
                  ),
                  AppTableCell.text(
                    _formatRupiah.format((d['nominal'] as num?) ?? 0),
                    flex: 2,
                    align: TextAlign.right,
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.success),
                  ),
                  AppTableCell.text(
                    [
                      if ('${d['jenisPembayaranNama'] ?? ''}'.isNotEmpty)
                        d['jenisPembayaranNama'],
                      if ('${d['keterangan'] ?? ''}'.isNotEmpty)
                        d['keterangan'],
                    ].join(' · '),
                    flex: 3,
                    maxLines: 2,
                  ),
                  AppTableCell(
                    width: bolehEdit ? 64 : 24,
                    align: TextAlign.center,
                    child: AksiBarisMenu(aksi: [
                      AksiBaris(
                          ikon: Icons.edit_outlined,
                          label: 'Ubah topup',
                          onTap:
                              bolehEdit ? () => _bukaForm(deposit: d) : null),
                      AksiBaris(
                          ikon: Icons.delete_outline,
                          label: 'Hapus topup',
                          merusak: true,
                          onTap: bolehEdit ? () => _hapus(d) : null),
                    ]),
                  ),
                ],
              );
            }).toList(),
            pagination: AppTablePagination(
              halaman: _halaman,
              totalHalaman: _totalHalaman,
              totalData: _total,
              labelData: 'topup',
              onSebelumnya:
                  _halaman > 1 ? () => _pindahHalaman(_halaman - 1) : null,
              onBerikutnya: _halaman < _totalHalaman
                  ? () => _pindahHalaman(_halaman + 1)
                  : null,
            ),
          ),
          ],
        ],
      ),
    );
  }
}

class _FormTopup extends StatefulWidget {
  final Map<String, dynamic>? deposit;
  const _FormTopup({required this.deposit});

  @override
  State<_FormTopup> createState() => _FormTopupState();
}

class _FormTopupState extends State<_FormTopup> {
  final _formKey = GlobalKey<FormState>();
  // Dibuat sekali saat form dibuka dan dipakai ulang pada retry tombol Simpan.
  // Server menjadikannya exactly-once sehingga timeout tidak menggandakan saldo.
  late final String _idempotencyKey =
      'TOPUP-${DateTime.now().microsecondsSinceEpoch}';
  late final TextEditingController _nominal;
  late final TextEditingController _keterangan;
  late final TextEditingController _cariMember;
  int? _idMember;
  String? _namaMemberDipilih;
  List<Map<String, dynamic>> _hasilCariMember = [];
  bool _mencariMember = false;
  bool _menyinkronkanMemberBaru = false;
  String? _infoSinkronMember;
  DateTime _waktu = DateTime.now();
  DateTime? _tanggalExpired;
  bool _menyimpan = false;
  bool _mengaturTeksMember = false;
  String? _pesanError;
  String? _detailGalat;
  Timer? _debounceCariMember;

  @override
  void initState() {
    super.initState();
    final d = widget.deposit;
    _nominal = TextEditingController(text: '${d?['nominal'] ?? ''}');
    _keterangan = TextEditingController(text: '${d?['keterangan'] ?? ''}');
    _cariMember = TextEditingController()..addListener(_saatCariMemberBerubah);
    if (d != null) {
      _idMember = d['idMember'] as int?;
      _namaMemberDipilih = '${d['namaMember'] ?? ''}';
      if (d['waktu'] != null) {
        try {
          _waktu =
              DateTime.parse((d['waktu'] as String).replaceFirst(' ', 'T'));
        } catch (_) {}
      }
      if (d['tanggalExpired'] != null) {
        try {
          _tanggalExpired = DateTime.parse('${d['tanggalExpired']}');
        } catch (_) {}
      }
    }
  }

  @override
  void dispose() {
    _debounceCariMember?.cancel();
    _nominal.dispose();
    _keterangan.dispose();
    _cariMember.dispose();
    super.dispose();
  }

  void _saatCariMemberBerubah() {
    if (_mengaturTeksMember) return;
    if (_idMember != null) {
      setStateIfMounted(() {
        _idMember = null;
        _namaMemberDipilih = null;
      });
    }
    _debounceCariMember?.cancel();
    _debounceCariMember = Timer(const Duration(milliseconds: 350),
        () => _cariAnggota(_cariMember.text));
  }

  /// Mencari member ke server dengan dukungan otomatis varian ejaan transliterasi
  /// (misalnya mengetik `"fatimah"` otomatis mencoba `"fatima"` bila hasil awal
  /// belum memuat `"Fatimatuzzahra"`), serta fallback ke cache offline SQLite
  /// bila jaringan sedang terputus.
  Future<List<Map<String, dynamic>>> _ambilKandidatMember(String kata) async {
    final varian = PencarianNamaMemberHelper.bangunVarianKataKunci(kata);
    final gabungan = <Map<String, dynamic>>[];
    final seenIds = <int>{};
    var serverBerhasil = false;

    for (final v in varian) {
      try {
        final hasil = await ApiClient.instance
            .aksi('anggota_list', {'keyword': v, 'page_size': 15});
        serverBerhasil = true;
        final rawList = (hasil['data'] as List?) ?? const [];
        for (final item in rawList) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final id = (map['id'] as num?)?.toInt();
            if (id != null && seenIds.add(id)) {
              gabungan.add(map);
            }
          }
        }
        // Jika kata kunci utama sudah mengembalikan cukup banyak kandidat dan
        // tidak ada varian transliterasi khusus ta-marbuthah, hemat round-trip.
        if (gabungan.length >= 10 && v == varian.first && varian.length <= 1) {
          break;
        }
      } catch (_) {
        break;
      }
    }

    if (!serverBerhasil) {
      try {
        final lokal = await CoreDb.instance.cariAnggotaCache(kata.trim(), limit: 15);
        for (final row in lokal) {
          final ag = Anggota.fromCache(row);
          if (seenIds.add(ag.id)) {
            gabungan.add({
              'id': ag.id,
              'nama': ag.nama,
              'kode': ag.kode.isNotEmpty ? ag.kode : ag.kodeIdentitas,
              'unit': ag.unit,
            });
          }
        }
      } catch (_) {}
    }
    return gabungan;
  }

  Future<void> _cariAnggota(String kata) async {
    if (kata.trim().length < 2) {
      setStateIfMounted(() {
        _hasilCariMember = [];
        _infoSinkronMember = null;
      });
      return;
    }
    setStateIfMounted(() => _mencariMember = true);
    try {
      final data = await _ambilKandidatMember(kata);
      if (mounted) setStateIfMounted(() => _hasilCariMember = data);
    } catch (_) {
      // Pencarian gagal -- diamkan, user bisa coba lagi.
    } finally {
      if (mounted) setStateIfMounted(() => _mencariMember = false);
    }
  }

  /// Menjalankan sinkronisasi cepat data Pegawai, Guru, dan Siswa/Santri aktif
  /// langsung dari dialog Tambah Topup apabila member baru belum terdeteksi,
  /// lalu mengulangi pencarian kata kunci yang sedang diketik secara otomatis.
  Future<void> _sinkronkanMemberBaruDanCariUlang() async {
    if (_menyinkronkanMemberBaru) return;
    setStateIfMounted(() {
      _menyinkronkanMemberBaru = true;
      _pesanError = null;
      _infoSinkronMember = 'Menyinkronkan data pegawai, guru & santri terbaru...';
    });
    try {
      var totalBerhasil = 0;
      for (final aksiSinkron in const [
        'sinkron_pegawai',
        'sinkron_guru',
        'sinkron_siswa',
      ]) {
        try {
          final res = await ApiClient.instance.aksi(aksiSinkron, {
            if (aksiSinkron == 'sinkron_siswa') 'semua_tahun': true,
          });
          totalBerhasil += (res['berhasil'] as num?)?.toInt() ?? 0;
        } catch (_) {}
      }
      unawaited(SinkronisasiTabelService.instance.sinkronkanAnggota());
      final kata = _cariMember.text.trim();
      final hasilBaru = kata.length >= 2
          ? await _ambilKandidatMember(kata)
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setStateIfMounted(() {
        _hasilCariMember = hasilBaru;
        _infoSinkronMember = hasilBaru.isNotEmpty
            ? 'Sinkronisasi selesai ($totalBerhasil data aktif diperiksa). Silakan klik nama member di bawah.'
            : 'Sinkronisasi selesai ($totalBerhasil data aktif diperiksa), namun kata "$kata" belum ditemukan. Pastikan nama sudah terdaftar aktif di Pendataan Pegawai / Siswa.';
      });
    } catch (e) {
      if (!mounted) return;
      setStateIfMounted(() {
        _infoSinkronMember = null;
        _pesanError = GalatTampil.dari(e).pesan;
      });
    } finally {
      if (mounted) setStateIfMounted(() => _menyinkronkanMemberBaru = false);
    }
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
        tanggal.day, jam?.hour ?? 0, jam?.minute ?? 0));
  }

  Future<void> _pilihTanggalExpired() async {
    final hasil = await showDatePicker(
        context: context,
        initialDate: _tanggalExpired ?? DateTime.now(),
        firstDate: DateTime(2020),
        lastDate: DateTime(2100));
    if (hasil != null) setStateIfMounted(() => _tanggalExpired = hasil);
  }

  Future<void> _simpan() async {
    if (!_formKey.currentState!.validate()) return;
    if (widget.deposit == null && _idMember == null) {
      // Auto-resolve jika user mengetik nama/kode tanpa mengklik dropdown list
      final teksInput = _cariMember.text.trim();
      if (teksInput.isNotEmpty) {
        Map<String, dynamic>? memberCocok;
        if (_hasilCariMember.isNotEmpty) {
          for (final m in _hasilCariMember) {
            final nama = '${m['nama'] ?? ''}'.trim().toLowerCase();
            final kode = '${m['kode'] ?? ''}'.trim().toLowerCase();
            if (nama == teksInput.toLowerCase() || kode == teksInput.toLowerCase()) {
              memberCocok = m;
              break;
            }
          }
          if (memberCocok == null && _hasilCariMember.length == 1) {
            memberCocok = _hasilCariMember.first;
          }
        }
        if (memberCocok == null) {
          try {
            final data = await _ambilKandidatMember(teksInput);
            for (final m in data) {
              final nama = '${m['nama'] ?? ''}'.trim().toLowerCase();
              final kode = '${m['kode'] ?? ''}'.trim().toLowerCase();
              if (nama == teksInput.toLowerCase() || kode == teksInput.toLowerCase()) {
                memberCocok = m;
                break;
              }
            }
            if (memberCocok == null && data.length == 1) {
              memberCocok = data.first;
            }
          } catch (_) {}
        }
        if (memberCocok != null) {
          _idMember = memberCocok['id'] as int?;
          _namaMemberDipilih = '${memberCocok['nama']}';
          _hasilCariMember = [];
        }
      }
    }
    if (widget.deposit == null && _idMember == null) {
      setStateIfMounted(() => _pesanError = 'Member belum dipilih. Silakan ketik nama/kode lalu klik nama member yang muncul pada daftar pilihan.');
      return;
    }
    setStateIfMounted(() {
      _menyimpan = true;
      _pesanError = null;
      _detailGalat = null;
    });
    try {
      final ubah = widget.deposit != null;
      await ApiClient.instance.aksi(ubah ? 'deposit_ubah' : 'topup_saldo', {
        if (ubah) 'id': widget.deposit!['id'],
        if (!ubah) 'id_member': _idMember,
        if (!ubah) 'idempotency_key': _idempotencyKey,
        'nominal': double.tryParse(_nominal.text.trim()) ?? 0,
        'keterangan': _keterangan.text.trim(),
        'waktu': DateFormat('yyyy-MM-dd HH:mm:ss').format(_waktu),
        'tanggal_expired': _tanggalExpired == null
            ? ''
            : DateFormat('yyyy-MM-dd').format(_tanggalExpired!),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      // Server memisahkan kalimat untuk pengguna (`message` + `solusi`) dari
      // jejak teknis (`teknis`). Sebelumnya form ini hanya memakai
      // `e.toString()` sehingga `teknis` -- satu-satunya tempat alasan
      // penolakan muncul saat server menyamarkannya -- terbuang.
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
    final ubah = widget.deposit != null;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => Form(
          key: _formKey,
          child: AppFormSheet(
            scrollController: scrollController,
            title: ubah ? 'Ubah Entri Topup' : 'Tambah Topup',
            subtitle: ubah
                ? 'Member: ${_namaMemberDipilih ?? '-'}'
                : 'Isi saldo member secara manual.',
            icon: Icons.add_card_outlined,
            errorText: _pesanError,
            errorDetail: _detailGalat,
            // Urutan ini mengikuti struktur form lama; children sengaja tetap
            // sebelum actions agar diff layar Topup mudah diaudit.
            // ignore: sort_child_properties_last
            children: [
              AppFormSection(
                judul: 'Member',
                children: [
                  if (ubah)
                    AppReadonlyField(
                        label: 'Member', value: _namaMemberDipilih ?? '-')
                  else ...[
                    AppFormTextField(
                      label: 'Cari Member *',
                      controller: _cariMember,
                      hintText: 'Ketik nama/kode member...',
                      helperText: _idMember == null
                          ? 'Ketik nama lalu klik salah satu member pada daftar yang muncul di bawah.'
                          : null,
                    ),
                    if (_mencariMember || _menyinkronkanMemberBaru)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: LinearProgressIndicator(),
                      ),
                    if (_infoSinkronMember != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _infoSinkronMember!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _hasilCariMember.isNotEmpty
                                ? AppColors.success
                                : AppColors.textSecondaryOf(context),
                          ),
                        ),
                      ),
                    if (_idMember == null &&
                        !_mencariMember &&
                        !_menyinkronkanMemberBaru &&
                        _cariMember.text.trim().length >= 2 &&
                        _hasilCariMember.isEmpty)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.06),
                          border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.25)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Member "${_cariMember.text.trim()}" belum ditemukan di daftar member Toko.',
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Jika pegawai/guru/santri baru saja ditambahkan di Sistem Kepegawaian/Sekolah, klik tombol di bawah untuk menarik data member terbaru secara otomatis:',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondaryOf(context)),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: _sinkronkanMemberBaruDanCariUlang,
                              icon: const Icon(Icons.sync, size: 16),
                              label: const Text('Sinkronkan Member Baru Sekarang'),
                            ),
                          ],
                        ),
                      ),
                    if (_idMember != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Chip(
                          avatar: const Icon(Icons.check_circle,
                              size: 16, color: Colors.white),
                          backgroundColor: AppColors.success,
                          label: Text(_namaMemberDipilih ?? '',
                              style: const TextStyle(color: Colors.white)),
                        ),
                      ),
                    if (_hasilCariMember.isNotEmpty)
                      Container(
                        constraints: const BoxConstraints(maxHeight: 200),
                        decoration: BoxDecoration(
                          border:
                              Border.all(color: AppColors.borderOf(context)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _hasilCariMember.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final m = _hasilCariMember[i];
                            return ListTile(
                              dense: true,
                              title: Text('${m['nama']}'),
                              subtitle: Text('${m['kode'] ?? ''}'),
                              onTap: () => setStateIfMounted(() {
                                _idMember = m['id'] as int;
                                _namaMemberDipilih = '${m['nama']}';
                                _hasilCariMember = [];
                                _mengaturTeksMember = true;
                                _cariMember.text = '${m['nama']}';
                                _mengaturTeksMember = false;
                              }),
                            );
                          },
                        ),
                      ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              AppFormSection(
                judul: 'Detail Topup',
                children: [
                  AppFormTextField(
                    label: 'Nominal *',
                    controller: _nominal,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    validator: (v) {
                      final n = double.tryParse((v ?? '').trim());
                      if (n == null || n <= 0) return 'Nominal harus > 0';
                      return null;
                    },
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _pilihWaktu,
                          icon: const Icon(Icons.event, size: 16),
                          label: Text(
                            'Waktu: ${_formatTanggal.format(_waktu)} ${_waktu.hour.toString().padLeft(2, '0')}:${_waktu.minute.toString().padLeft(2, '0')}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _pilihTanggalExpired,
                          icon: const Icon(Icons.event_busy, size: 16),
                          label: Text(
                            _tanggalExpired == null
                                ? 'Tanggal Kadaluarsa (opsional)'
                                : 'Kadaluarsa: ${_formatTanggal.format(_tanggalExpired!)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                      if (_tanggalExpired != null)
                        IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () =>
                              setStateIfMounted(() => _tanggalExpired = null),
                        ),
                    ],
                  ),
                  AppFormTextField(
                    label: 'Keterangan',
                    controller: _keterangan,
                    maxLines: 2,
                  ),
                ],
              ),
            ],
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
                label: const Text('Simpan'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Form pembuatan tagihan topup melalui bank/gateway. Form ini tidak pernah
/// menulis saldo secara lokal maupun memanggil endpoint topup manual. Saldo
/// member hanya berubah melalui callback pembayaran resmi di server.
class _FormTopupOnline extends StatefulWidget {
  const _FormTopupOnline();

  @override
  State<_FormTopupOnline> createState() => _FormTopupOnlineState();
}

class _FormTopupOnlineState extends State<_FormTopupOnline> {
  final _formKey = GlobalKey<FormState>();
  final _cariMember = TextEditingController();
  final _nominal = TextEditingController();
  Timer? _debounceCariMember;
  int? _idMember;
  String? _namaMember;
  List<Map<String, dynamic>> _hasilCariMember = [];
  List<Map<String, dynamic>> _caraBayar = [];
  Map<String, dynamic>? _caraDipilih;
  Map<String, dynamic>? _hasilTopup;
  bool _mencariMember = false;
  bool _memuatCaraBayar = false;
  bool _membuatTagihan = false;
  bool _mengaturTeksMember = false;
  String? _pesanError;
  String? _detailGalat;

  @override
  void initState() {
    super.initState();
    _cariMember.addListener(_saatCariMemberBerubah);
  }

  @override
  void dispose() {
    _debounceCariMember?.cancel();
    _cariMember.dispose();
    _nominal.dispose();
    super.dispose();
  }

  void _saatCariMemberBerubah() {
    if (_mengaturTeksMember) return;
    _debounceCariMember?.cancel();
    _debounceCariMember = Timer(
      const Duration(milliseconds: 400),
      () => _cariAnggota(_cariMember.text),
    );
  }

  Future<void> _cariAnggota(String kata) async {
    if (kata.trim().length < 2) {
      setStateIfMounted(() => _hasilCariMember = []);
      return;
    }
    setStateIfMounted(() => _mencariMember = true);
    try {
      final varian = PencarianNamaMemberHelper.bangunVarianKataKunci(kata);
      final gabungan = <Map<String, dynamic>>[];
      final seenIds = <int>{};
      for (final v in varian) {
        final hasil = await ApiClient.instance.aksi('anggota_list', {
          'keyword': v,
          'page_size': 12,
        });
        for (final item in ((hasil['data'] as List?) ?? const [])) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final id = (map['id'] as num?)?.toInt();
            if (id != null && seenIds.add(id)) {
              gabungan.add(map);
            }
          }
        }
        if (gabungan.length >= 10 && v == varian.first && varian.length <= 1) {
          break;
        }
      }
      if (mounted) setStateIfMounted(() => _hasilCariMember = gabungan);
    } catch (_) {
      if (mounted) setStateIfMounted(() => _hasilCariMember = []);
    } finally {
      if (mounted) setStateIfMounted(() => _mencariMember = false);
    }
  }

  Future<void> _pilihMember(Map<String, dynamic> member) async {
    final id = (member['id'] as num?)?.toInt();
    if (id == null) return;
    _mengaturTeksMember = true;
    _cariMember.text = '${member['nama'] ?? member['kode'] ?? ''}';
    _mengaturTeksMember = false;
    setStateIfMounted(() {
      _idMember = id;
      _namaMember = '${member['nama'] ?? '-'}';
      _hasilCariMember = [];
      _caraBayar = [];
      _caraDipilih = null;
      _pesanError = null;
      _detailGalat = null;
      _memuatCaraBayar = true;
    });
    try {
      final hasil = await ApiClient.instance.aksi(
        'topup_online_cara_bayar',
        {'id_member': id},
      );
      final daftar = ((hasil['list'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setStateIfMounted(() {
        _caraBayar = daftar;
        _caraDipilih = daftar.length == 1 ? daftar.first : null;
        if (daftar.isEmpty) {
          _pesanError =
              '${hasil['description'] ?? 'Belum ada cara pembayaran online untuk member ini.'}';
        }
      });
    } catch (e) {
      final galat = GalatTampil.dari(e);
      if (mounted) {
        setStateIfMounted(() {
          _pesanError = e is ApiException && e.offline
              ? 'Topup Online memerlukan koneksi ke server dan konfirmasi bank/gateway. '
                  'Tagihan belum dibuat dan saldo member tidak berubah. Periksa koneksi lalu coba kembali.'
              : galat.pesan;
          _detailGalat = galat.detail;
        });
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memuatCaraBayar = false);
    }
  }

  double _nominalInput() {
    final angka = _nominal.text.replaceAll(RegExp(r'[^0-9]'), '');
    return double.tryParse(angka) ?? 0;
  }

  String _labelCaraBayar(Map<String, dynamic> cara) {
    final kanal =
        '${cara['nama_channel'] ?? cara['channel'] ?? cara['nama'] ?? '-'}';
    final metode = '${cara['nama'] ?? ''}'.trim();
    final biaya = (cara['biaya_admin'] as num?)?.toDouble() ?? 0;
    return [
      kanal,
      if (metode.isNotEmpty && metode != kanal) metode,
      if (biaya > 0) 'admin ${_formatRupiah.format(biaya)}',
    ].join(' · ');
  }

  Future<void> _konfirmasiDanBuatTagihan() async {
    if (!_formKey.currentState!.validate()) return;
    if (_idMember == null || _caraDipilih == null) {
      await _buatTagihan();
      return;
    }
    final nominal = _nominalInput();
    final admin = (_caraDipilih!['biaya_admin'] as num?)?.toDouble() ?? 0;
    final lanjut = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Konfirmasi Topup Online'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Member: ${_namaMember ?? '-'}'),
            const SizedBox(height: 10),
            Text('Nominal topup: ${_formatRupiah.format(nominal)}'),
            Text('Biaya admin: ${_formatRupiah.format(admin)}'),
            const Divider(),
            Text(
              'Total bayar: ${_formatRupiah.format(nominal + admin)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            const Text(
              'Saldo belum berubah saat tagihan dibuat. Saldo masuk setelah callback pembayaran resmi diterima server.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Buat Tagihan'),
          ),
        ],
      ),
    );
    if (lanjut == true) await _buatTagihan();
  }

  Future<void> _buatTagihan() async {
    if (!_formKey.currentState!.validate()) return;
    if (_idMember == null) {
      setStateIfMounted(() => _pesanError = 'Member wajib dipilih.');
      return;
    }
    if (_caraDipilih == null) {
      setStateIfMounted(
          () => _pesanError = 'Cara pembayaran online wajib dipilih.');
      return;
    }
    setStateIfMounted(() {
      _membuatTagihan = true;
      _pesanError = null;
      _detailGalat = null;
    });
    try {
      // ONLINE-ONLY: membuat tagihan topup memanggil gerbang pembayaran dan
      // mengembalikan kode bayar yang dipakai SAAT ITU JUGA. Diantre, kodenya
      // baru terbit belakangan -- pengguna sudah pergi dari layarnya.
      final hasil = await ApiClient.instance.aksi('topup_online_buat', {
        'id_member': _idMember,
        'cara_pembayaran_id': _caraDipilih!['id'],
        'channel': '${_caraDipilih!['channel'] ?? ''}',
        'gateway': '${_caraDipilih!['gateway'] ?? 'smartlink'}',
        'nominal': _nominalInput(),
      });
      if (mounted) {
        setStateIfMounted(() => _hasilTopup = Map<String, dynamic>.from(hasil));
      }
    } catch (e) {
      final galat = GalatTampil.dari(e);
      if (mounted) {
        setStateIfMounted(() {
          _pesanError = galat.pesan;
          _detailGalat = galat.detail;
        });
      }
    } finally {
      if (mounted) setStateIfMounted(() => _membuatTagihan = false);
    }
  }

  void _salin(String label, String nilai) {
    Clipboard.setData(ClipboardData(text: nilai));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label berhasil disalin.')),
    );
  }

  Future<void> _bukaLink(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      setStateIfMounted(
          () => _pesanError = 'Tautan pembayaran dari server tidak valid.');
      return;
    }
    final terbuka = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!terbuka && mounted) {
      setStateIfMounted(() => _pesanError =
          'Tautan pembayaran belum dapat dibuka pada perangkat ini.');
    }
  }

  void _buatLagi() {
    setStateIfMounted(() {
      _hasilTopup = null;
      _nominal.clear();
      _pesanError = null;
      _detailGalat = null;
    });
  }

  Widget _barisHasil(String label, String nilai, {bool dapatDisalin = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          Expanded(
            child: SelectableText(
              nilai.isEmpty ? '-' : nilai,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (dapatDisalin && nilai.isNotEmpty)
            IconButton(
              tooltip: 'Salin $label',
              onPressed: () => _salin(label, nilai),
              icon: const Icon(Icons.copy_outlined, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _isiHasil() {
    final hasil = _hasilTopup!;
    final topup = hasil['topup'] is Map
        ? Map<String, dynamic>.from(hasil['topup'] as Map)
        : const <String, dynamic>{};
    final nominal = (topup['nilai'] as num?)?.toDouble() ?? _nominalInput();
    final admin = (hasil['biayaAdministrasi'] as num?)?.toDouble() ?? 0;
    final total = (hasil['total'] as num?)?.toDouble() ?? nominal + admin;
    final va = '${hasil['va'] ?? ''}'.trim();
    final link = '${hasil['link'] ?? ''}'.trim();
    final vaBankLain = '${hasil['va_bank_lain'] ?? ''}'.trim();
    final batasWaktu = '${hasil['billExpired'] ?? ''}'.trim();
    final gateway = '${hasil['gateway'] ?? ''}'.trim().toLowerCase();
    final isOnlineBmt = gateway == 'online_bmt' ||
        va.toUpperCase().startsWith('BMT') ||
        '${hasil['channel'] ?? ''}'.toUpperCase() == 'ONLINE_BMT';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Kartu Ringkasan Hero Setara va.zul (Teal-to-Sky Gradient)
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF0F766E),
                      Color(0xFF0D9488),
                      Color(0xFF0284C7),
                    ],
                    stops: [0.0, 0.55, 1.0],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.3)),
                          ),
                          child: Text(
                            isOnlineBmt
                                ? 'MENUNGGU PEMBAYARAN • INVOICE BMT'
                                : 'MENUNGGU PEMBAYARAN',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        if (batasWaktu.isNotEmpty && batasWaktu != '-')
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(999),
                              border:
                                  Border.all(color: const Color(0xFFFDE68A)),
                            ),
                            child: Text(
                              'Batas: $batasWaktu',
                              style: const TextStyle(
                                color: Color(0xFF92400E),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Total yang Harus Dibayar (Sesuai Mobile Banking)',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _formatRupiah.format(total),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (total > 0) ...[
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: () =>
                                _salin('Nominal', '${total.round()}'),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFF0F766E),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 8),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 15),
                            label: const Text(
                              'Salin Nominal',
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  children: [
                    _barisHasil(
                        'Member', '${hasil['member'] ?? _namaMember ?? '-'}'),
                    _barisHasil('Nominal topup', _formatRupiah.format(nominal)),
                    if (admin > 0)
                      _barisHasil('Biaya layanan', _formatRupiah.format(admin)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (va.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDFA),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF5EEAD4), width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isOnlineBmt ? 'NOMOR INVOICE BMT' : 'NOMOR VIRTUAL ACCOUNT',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: Color(0xFF0F766E),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        va,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _salin(
                          isOnlineBmt ? 'Nomor Invoice BMT' : 'Nomor VA', va),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0F766E),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Salin Kode',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                if (vaBankLain.isNotEmpty && vaBankLain != va) ...[
                  const Divider(height: 18),
                  _barisHasil('VA Bank Lain', vaBankLain, dapatDisalin: true),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (isOnlineBmt && va.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.latarLembut(AppColors.primary),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              'Cara bayar: salin atau berikan Nomor Invoice BMT di atas kepada Member/Teller BMT untuk dibayar melalui aplikasi Mobile BMT Al-Bahjah, Teller BMT, atau Virtual Account BMT.\n\nCatatan: Status pembayaran tagihan ini dapat langsung dipantau melalui tab "Tagihan Online (Invoice / VA)" pada layar Topup.',
              style: TextStyle(fontSize: 12.5),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (link.isNotEmpty) ...[
          FilledButton.icon(
            onPressed: () => _bukaLink(link),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F766E),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('Buka Halaman Pembayaran Online',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 10),
        ],
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: AppColors.latarLembut(AppColors.warning),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.schedule_outlined,
                  color: AppColors.warning, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isOnlineBmt
                      ? 'Saldo member belum bertambah dan akan otomatis masuk begitu pembayaran melalui Mobile Banking BMT, Petugas/Agen BMT, atau Teller BMT dikonfirmasi.'
                      : 'Saldo member belum bertambah dan baru masuk otomatis setelah bank/gateway mengonfirmasi pembayaran berhasil.',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _isiForm() {
    return Column(
      children: [
        AppFormSection(
          judul: 'Member',
          children: [
            AppFormTextField(
              label: 'Cari Member *',
              controller: _cariMember,
              hintText: 'Ketik nama/kode member...',
            ),
            if (_mencariMember || _memuatCaraBayar)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              ),
            if (_idMember != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Chip(
                  avatar: const Icon(Icons.check_circle,
                      size: 16, color: Colors.white),
                  backgroundColor: AppColors.success,
                  label: Text(
                    _namaMember ?? '',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
            if (_hasilCariMember.isNotEmpty)
              Container(
                constraints: const BoxConstraints(maxHeight: 200),
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.borderOf(context)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _hasilCariMember.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final member = _hasilCariMember[i];
                    return ListTile(
                      dense: true,
                      title: Text('${member['nama'] ?? '-'}'),
                      subtitle: Text('${member['kode'] ?? ''}'),
                      onTap: () => _pilihMember(member),
                    );
                  },
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        AppFormSection(
          judul: 'Pembayaran',
          children: [
            AppFormTextField(
              label: 'Nominal Topup *',
              controller: _nominal,
              keyboardType: TextInputType.number,
              hintText: 'Contoh: 100000',
              validator: (_) =>
                  _nominalInput() < 10000 ? 'Nominal minimal Rp 10.000' : null,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: const [10000, 50000, 100000, 500000]
                  .map((nilai) => ActionChip(
                        label: Text(_formatRupiah.format(nilai)),
                        onPressed: () =>
                            setStateIfMounted(() => _nominal.text = '$nilai'),
                      ))
                  .toList(),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<Map<String, dynamic>>(
              value: _caraDipilih,
              isExpanded: true,
              decoration:
                  const InputDecoration(labelText: 'Cara Bayar / Kanal *'),
              items: _caraBayar
                  .map((cara) => DropdownMenuItem<Map<String, dynamic>>(
                        value: cara,
                        child: Text(
                          _labelCaraBayar(cara),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: _memuatCaraBayar
                  ? null
                  : (nilai) => setStateIfMounted(() => _caraDipilih = nilai),
              validator: (nilai) =>
                  nilai == null ? 'Cara pembayaran wajib dipilih' : null,
            ),
            const SizedBox(height: 8),
            const Text(
              'Biaya administrasi pada pilihan hanya informasi awal. Nilai final selalu dihitung ulang oleh server saat tagihan dibuat.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final selesai = _hasilTopup != null;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.88,
        maxChildSize: 0.96,
        expand: false,
        builder: (context, scrollController) => Form(
          key: _formKey,
          child: AppFormSheet(
            scrollController: scrollController,
            title: selesai ? 'Tagihan Topup Online' : 'Topup Online',
            subtitle: selesai
                ? 'Berikan VA atau tautan pembayaran kepada member.'
                : 'Buat tagihan bank/gateway untuk member terpilih.',
            icon: Icons.account_balance_outlined,
            errorText: _pesanError,
            errorDetail: _detailGalat,
            actions: selesai
                ? [
                    OutlinedButton.icon(
                      onPressed: _buatLagi,
                      icon: const Icon(Icons.add_card_outlined, size: 18),
                      label: const Text('Buat Topup Lain'),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('Selesai'),
                    ),
                  ]
                : [
                    OutlinedButton.icon(
                      onPressed: _membuatTagihan
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: 18),
                      label: const Text('Batal'),
                    ),
                    ElevatedButton.icon(
                      onPressed:
                          _membuatTagihan ? null : _konfirmasiDanBuatTagihan,
                      icon: _membuatTagihan
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.account_balance_outlined,
                              size: 18),
                      label: const Text('Buat Tagihan Online'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
            children: [selesai ? _isiHasil() : _isiForm()],
          ),
        ),
      ),
    );
  }
}

class _HasilPilihanTemplateVoucher {
  final bool semuaSatuanKerja;
  final List<OpsiChecklistTemplateVoucher> satuanKerjaTerpilih;
  final bool semuaTipe;
  final List<OpsiChecklistTemplateVoucher> tipeTerpilih;
  final String filterKelamin;

  const _HasilPilihanTemplateVoucher({
    required this.semuaSatuanKerja,
    required this.satuanKerjaTerpilih,
    required this.semuaTipe,
    required this.tipeTerpilih,
    this.filterKelamin = 'SEMUA',
  });
}

/// Dialog pemilih multi-select ber-kotak ceklis di sebelah kanan untuk
/// **Satuan Kerja / Divisi / Unit** serta **Kategori / Tipe Member** saat
/// mengunduh Template Excel Topup Voucher.
class _DialogPilihTemplateVoucher extends StatefulWidget {
  final List<OpsiChecklistTemplateVoucher> opsiSatuanKerja;
  final List<OpsiChecklistTemplateVoucher> opsiTipe;

  const _DialogPilihTemplateVoucher({
    required this.opsiSatuanKerja,
    required this.opsiTipe,
  });

  @override
  State<_DialogPilihTemplateVoucher> createState() =>
      _DialogPilihTemplateVoucherState();
}

class _DialogPilihTemplateVoucherState
    extends State<_DialogPilihTemplateVoucher> {
  final Set<String> _skTerpilih = <String>{};
  final Set<String> _tipeTerpilih = <String>{};
  bool _semuaSk = true;
  bool _semuaTipe = true;
  String _filterKelamin = 'SEMUA';

  String _ringkasanPilihan({
    required bool semua,
    required Set<String> kunciTerpilih,
    required List<OpsiChecklistTemplateVoucher> daftar,
    required String labelSemua,
  }) {
    if (semua || kunciTerpilih.isEmpty) return labelSemua;
    final cocok =
        daftar.where((e) => kunciTerpilih.contains(e.kunci)).toList();
    if (cocok.isEmpty) return labelSemua;
    if (cocok.length <= 2) {
      return cocok.map((e) => e.nama).join(', ');
    }
    return '${cocok.first.nama}, ${cocok[1].nama} (+${cocok.length - 2} lainnya)';
  }

  Future<void> _bukaPopupChecklist({
    required String judul,
    required String labelSemua,
    required String hintCari,
    required List<OpsiChecklistTemplateVoucher> daftar,
    required bool semuaAwal,
    required Set<String> terpilihAwal,
    required void Function(bool semuaBaru, Set<String> terpilihBaru) onSimpan,
  }) async {
    var semuaLokal = semuaAwal || terpilihAwal.isEmpty;
    final terpilihLokal = Set<String>.from(terpilihAwal);
    var kataCari = '';
    final scrollCtrl = ScrollController();
    try {
      final hasil = await showDialog<(bool, Set<String>)>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) {
            final q = kataCari.trim().toLowerCase();
            final tampil = q.isEmpty
                ? daftar
                : daftar
                    .where((e) =>
                        e.nama.toLowerCase().contains(q) ||
                        e.kunci.contains(q))
                    .toList();
            final jumlahAktif = semuaLokal ? 0 : terpilihLokal.length;
            return AlertDialog(
              titlePadding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      judul,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      semuaLokal || jumlahAktif == 0
                          ? 'Semua'
                          : '$jumlahAktif dipilih',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 460,
                height: 440,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: hintCari,
                        prefixIcon: const Icon(Icons.search, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onChanged: (v) => setModal(() => kataCari = v),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton.icon(
                          onPressed: () => setModal(() {
                            semuaLokal = false;
                            for (final item in tampil) {
                              terpilihLokal.add(item.kunci);
                            }
                            if (terpilihLokal.isEmpty) semuaLokal = true;
                          }),
                          icon: const Icon(Icons.done_all, size: 16),
                          label: Text(q.isEmpty
                              ? 'Ceklis Semua (${daftar.length})'
                              : 'Ceklis Hasil Cari (${tampil.length})'),
                        ),
                        TextButton.icon(
                          onPressed: () => setModal(() {
                            terpilihLokal.clear();
                            semuaLokal = true;
                          }),
                          icon: const Icon(Icons.clear_all, size: 16),
                          label: const Text('Reset ke Semua'),
                        ),
                      ],
                    ),
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Scrollbar(
                            controller: scrollCtrl,
                            thumbVisibility: true,
                            child: ListView(
                              controller: scrollCtrl,
                              children: [
                                if (q.isEmpty)
                                  Container(
                                    decoration: BoxDecoration(
                                      color: semuaLokal
                                          ? AppColors.primary
                                              .withValues(alpha: 0.08)
                                          : null,
                                      border: Border(
                                        bottom: BorderSide(
                                            color: Colors.grey.shade200),
                                      ),
                                    ),
                                    child: CheckboxListTile(
                                      dense: true,
                                      controlAffinity:
                                          ListTileControlAffinity.trailing,
                                      value: semuaLokal,
                                      title: Text(
                                        labelSemua,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                      onChanged: (val) => setModal(() {
                                        if (val == true) {
                                          semuaLokal = true;
                                          terpilihLokal.clear();
                                        } else if (terpilihLokal.isEmpty &&
                                            daftar.isNotEmpty) {
                                          semuaLokal = false;
                                          terpilihLokal.add(daftar.first.kunci);
                                        }
                                      }),
                                    ),
                                  ),
                                if (tampil.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.all(24),
                                    child: Center(
                                      child: Text(
                                        'Tidak ada pilihan yang cocok dengan pencarian.',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.textSecondary),
                                      ),
                                    ),
                                  )
                                else
                                  for (final item in tampil)
                                    Container(
                                      decoration: BoxDecoration(
                                        color: !semuaLokal &&
                                                terpilihLokal
                                                    .contains(item.kunci)
                                            ? AppColors.primary
                                                .withValues(alpha: 0.06)
                                            : null,
                                        border: Border(
                                          bottom: BorderSide(
                                              color: Colors.grey.shade100),
                                        ),
                                      ),
                                      child: CheckboxListTile(
                                        dense: true,
                                        controlAffinity:
                                            ListTileControlAffinity.trailing,
                                        value: !semuaLokal &&
                                            terpilihLokal.contains(item.kunci),
                                        title: Text(
                                          item.labelTampil,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: !semuaLokal &&
                                                    terpilihLokal
                                                        .contains(item.kunci)
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                        onChanged: (centang) => setModal(() {
                                          if (centang == true) {
                                            semuaLokal = false;
                                            terpilihLokal.add(item.kunci);
                                          } else {
                                            terpilihLokal.remove(item.kunci);
                                            if (terpilihLokal.isEmpty) {
                                              semuaLokal = true;
                                            }
                                          }
                                        }),
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Batal'),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(
                    ctx,
                    (semuaLokal || terpilihLokal.isEmpty, terpilihLokal),
                  ),
                  icon: const Icon(Icons.check, size: 18),
                  label: Text(
                    semuaLokal || terpilihLokal.isEmpty
                        ? 'Terapkan ($labelSemua)'
                        : 'Terapkan (${terpilihLokal.length} dipilih)',
                  ),
                ),
              ],
            );
          },
        ),
      );
      if (hasil != null && mounted) {
        onSimpan(hasil.$1, hasil.$2);
      }
    } finally {
      scrollCtrl.dispose();
    }
  }

  Widget _kotakPemilih({
    required String label,
    required String nilaiRingkas,
    required int jumlahTerpilih,
    required bool semua,
    required VoidCallback onTap,
    required List<OpsiChecklistTemplateVoucher> itemTerpilih,
    required void Function(String kunci) onHapusChip,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              border: const OutlineInputBorder(),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!semua && jumlahTerpilih > 0)
                    Container(
                      margin: const EdgeInsets.only(right: 4),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$jumlahTerpilih',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  const Icon(Icons.checklist_rtl_outlined, size: 20),
                  const SizedBox(width: 4),
                  const Icon(Icons.arrow_drop_down),
                  const SizedBox(width: 6),
                ],
              ),
            ),
            child: Text(
              nilaiRingkas,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight:
                    !semua && jumlahTerpilih > 0 ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
        if (!semua && itemTerpilih.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in itemTerpilih.take(6))
                InputChip(
                  label: Text(item.nama, style: const TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  onDeleted: () => onHapusChip(item.kunci),
                ),
              if (itemTerpilih.length > 6)
                ActionChip(
                  label: Text('+${itemTerpilih.length - 6} lainnya',
                      style: const TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  onPressed: onTap,
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final daftarSkTerpilih = widget.opsiSatuanKerja
        .where((e) => _skTerpilih.contains(e.kunci))
        .toList();
    final daftarTipeTerpilih = widget.opsiTipe
        .where((e) => _tipeTerpilih.contains(e.kunci))
        .toList();

    return AlertDialog(
      title: const Text('Template Topup Voucher'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Klik kolom di bawah untuk mencentang satu atau beberapa Divisi / Satuan Kerja serta Kategori / Tipe Member sekaligus (kotak ceklis di sebelah kanan).',
                style:
                    TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              _kotakPemilih(
                label: 'Satuan Kerja / Divisi / Unit *',
                nilaiRingkas: _ringkasanPilihan(
                  semua: _semuaSk,
                  kunciTerpilih: _skTerpilih,
                  daftar: widget.opsiSatuanKerja,
                  labelSemua: 'Semua Satuan Kerja / Unit',
                ),
                jumlahTerpilih: daftarSkTerpilih.length,
                semua: _semuaSk,
                itemTerpilih: daftarSkTerpilih,
                onHapusChip: (kunci) => setState(() {
                  _skTerpilih.remove(kunci);
                  if (_skTerpilih.isEmpty) _semuaSk = true;
                }),
                onTap: () => _bukaPopupChecklist(
                  judul: 'Pilih Satuan Kerja / Divisi / Unit',
                  labelSemua: 'Semua Satuan Kerja / Unit',
                  hintCari: 'Cari nama divisi / satuan kerja...',
                  daftar: widget.opsiSatuanKerja,
                  semuaAwal: _semuaSk,
                  terpilihAwal: _skTerpilih,
                  onSimpan: (semuaBaru, terpilihBaru) => setState(() {
                    _semuaSk = semuaBaru;
                    _skTerpilih
                      ..clear()
                      ..addAll(terpilihBaru);
                  }),
                ),
              ),
              const SizedBox(height: 16),
              _kotakPemilih(
                label: 'Filter Kategori / Tipe Member (Opsional)',
                nilaiRingkas: _ringkasanPilihan(
                  semua: _semuaTipe,
                  kunciTerpilih: _tipeTerpilih,
                  daftar: widget.opsiTipe,
                  labelSemua: 'Semua Tipe Member',
                ),
                jumlahTerpilih: daftarTipeTerpilih.length,
                semua: _semuaTipe,
                itemTerpilih: daftarTipeTerpilih,
                onHapusChip: (kunci) => setState(() {
                  _tipeTerpilih.remove(kunci);
                  if (_tipeTerpilih.isEmpty) _semuaTipe = true;
                }),
                onTap: () => _bukaPopupChecklist(
                  judul: 'Pilih Kategori / Tipe Member',
                  labelSemua: 'Semua Tipe Member',
                  hintCari: 'Cari kategori / tipe member...',
                  daftar: widget.opsiTipe,
                  semuaAwal: _semuaTipe,
                  terpilihAwal: _tipeTerpilih,
                  onSimpan: (semuaBaru, terpilihBaru) => setState(() {
                    _semuaTipe = semuaBaru;
                    _tipeTerpilih
                      ..clear()
                      ..addAll(terpilihBaru);
                  }),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: _filterKelamin,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Filter Banin / Banat (Opsional)',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'SEMUA',
                    child: Text('Semua (Banin & Banat)'),
                  ),
                  DropdownMenuItem(
                    value: 'P',
                    child: Text('Banat (Perempuan)'),
                  ),
                  DropdownMenuItem(
                    value: 'L',
                    child: Text('Banin (Laki-laki)'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _filterKelamin = v);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(
            context,
            _HasilPilihanTemplateVoucher(
              semuaSatuanKerja: _semuaSk || daftarSkTerpilih.isEmpty,
              satuanKerjaTerpilih: daftarSkTerpilih,
              semuaTipe: _semuaTipe || daftarTipeTerpilih.isEmpty,
              tipeTerpilih: daftarTipeTerpilih,
              filterKelamin: _filterKelamin,
            ),
          ),
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('Unduh Template'),
        ),
      ],
    );
  }
}
