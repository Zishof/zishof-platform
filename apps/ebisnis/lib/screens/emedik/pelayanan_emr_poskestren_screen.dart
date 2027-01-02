import 'dart:async';

import 'package:core_db/core_db.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api_client.dart';
import '../../app_variant.dart';
import '../../services/master_offline.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/indikator_sinkron_master.dart';
import '../../widgets/jejak_galat.dart';
import '../../widgets/proses_simpan_master.dart';
import '../../widgets/safe_state.dart';
import 'dialog_scan_finger_poskestren.dart';
import 'poskestren_pdf_helper.dart';

/// Katalog ICD-10 Kemenkes bawaan di klien sebagai cadangan instan 0 ms saat
/// perangkat sedang offline penuh (ketika online, pencarian mengambil langsung
/// 180+ diagnosa standar Kemenkes RI / SatuSehat dari `emedik_icd_cari`).
const _icdOfflineFallback = <Map<String, String>>[
  {'kode': 'A01.0', 'nama': 'Demam tifoid (Tipes)', 'kategori': 'Infeksi'},
  {'kode': 'A09.9', 'nama': 'Gastroenteritis & diare akut', 'kategori': 'Pencernaan'},
  {'kode': 'B86', 'nama': 'Skabies (Gudik / Gatal Kulit Pesantren)', 'kategori': 'Kulit'},
  {'kode': 'J00', 'nama': 'Nasofaringitis akut (Common Cold / Pilek)', 'kategori': 'Pernapasan'},
  {'kode': 'J02.9', 'nama': 'Faringitis akut (Radang Tenggorokan)', 'kategori': 'Pernapasan'},
  {'kode': 'J06.9', 'nama': 'ISPA bagian atas, tidak spesifik', 'kategori': 'Pernapasan'},
  {'kode': 'J45.9', 'nama': 'Asma bronkial', 'kategori': 'Pernapasan'},
  {'kode': 'K02.1', 'nama': 'Karies dentin (Sakit Gigi Berlubang)', 'kategori': 'Gigi & Mulut'},
  {'kode': 'K04.0', 'nama': 'Pulpitis (Radang Saraf Gigi)', 'kategori': 'Gigi & Mulut'},
  {'kode': 'K29.7', 'nama': 'Gastritis / Dispepsia (Maag)', 'kategori': 'Pencernaan'},
  {'kode': 'L02.9', 'nama': 'Abses kutan / Furunkel / Bisul', 'kategori': 'Kulit'},
  {'kode': 'L23.9', 'nama': 'Dermatitis kontak alergi', 'kategori': 'Kulit'},
  {'kode': 'H10.9', 'nama': 'Konjungtivitis (Mata Merah)', 'kategori': 'Mata'},
  {'kode': 'H60.9', 'nama': 'Otitis eksterna (Infeksi Telinga)', 'kategori': 'THT'},
  {'kode': 'R50.9', 'nama': 'Demam / Febris belum spesifik', 'kategori': 'Gejala Umum'},
  {'kode': 'R51', 'nama': 'Sefalgia / Nyeri kepala', 'kategori': 'Saraf'},
  {'kode': 'S93.4', 'nama': 'Keseleo dan strain pergelangan kaki (Sprain Ankle)', 'kategori': 'Cedera'},
  {'kode': 'T14.1', 'nama': 'Luka terbuka / Vulnus laseratum', 'kategori': 'Cedera'},
];

/// Layar **Pelayanan Medis, Rekam Medis (EMR SOAP), Diagnosa Kemenkes (ICD-10),
/// Resep Apotek & Surat Medis / Rujukan Poskestren**.
///
/// Mencakup seluruh alur klinis yang diminta Pak Asrofi Ridho:
/// 1. **Daftar Kunjungan Pasien & Pemeriksaan Baru (SOAP + TTV + ICD-10 Kemenkes + Resep Apotek)**.
/// 2. **Rekam Medis (EMR) Detail** — tampilan *Official Medical Record* hijau zamrud persis referensi
///    (`NOMOR REKAM MEDIS`, `Revisi No. RM`, `DOKTER PEMERIKSA`, `WAKTU PERIKSA`, `UNIT / DIVISI`,
///    `LOKASI CABANG: Poskestren Al-Bahjah Bogor`, `Catatan Medis`, `Diagnosa Penyakit ICD-10`,
///    `Rencana Rawat`, `Resep Obat Diberikan` terhubung ke Antrean Apotek, `Cetak Kartu Status`,
///    dan `Export Excel Kartu`).
/// 3. **Surat Medis & Rujukan** — tab `Semua Data`, `Surat Keterangan Sakit (SKS)`,
///    `Surat Izin Sakit (SUI)`, `Surat Rujukan Medis (SR)` + tombol `+ Terbitkan dari Rekam Medis`
///    dan cetak PDF persis format `.docx` Poskestren Al-Bahjah Bogor.
/// 4. **Perpulangan Santri (Sakit) & Pengingat Kontrol Pasien (H+3)**.
class PelayananEmrPoskestrenScreen extends StatefulWidget {
  final int tabAwal;
  final Map<String, dynamic>? pasienAwal;
  final bool modePendaftaranAwal;

  const PelayananEmrPoskestrenScreen({
    super.key,
    this.tabAwal = 0,
    this.pasienAwal,
    this.modePendaftaranAwal = false,
  });

  @override
  State<PelayananEmrPoskestrenScreen> createState() =>
      _PelayananEmrPoskestrenScreenState();
}

class _PelayananEmrPoskestrenScreenState
    extends State<PelayananEmrPoskestrenScreen>
    with SingleTickerProviderStateMixin, JejakGalat {
  late final TabController _tab;

  bool _memuat = true;
  String? _error;

  List<Map<String, dynamic>> _daftarKunjungan = [];
  List<Map<String, dynamic>> _daftarSurat = [];
  List<Map<String, dynamic>> _daftarPasien = [];
  List<Map<String, dynamic>> _katalogObat = [];

  Map<String, dynamic>? _kunjunganTerpilih;
  String _filterJenisSurat = 'SEMUA';
  final TextEditingController _cariKunjunganCtrl = TextEditingController();

  String _kunciCache(String nama) =>
      'master:emedik_$nama:${AppVariant.storageNamespace}:'
      'tenant-${Sesi.instance.tenantId ?? 0}';

  static const _opsiRencanaRawat = <String>[
    'Rawat Jalan',
    'Istirahat di Poskestren',
    'Istirahat di Rumah',
    'Rujuk Rumah Sakit',
  ];

  /// Menormalisasi nilai `rencanaRawat` (termasuk arsip lama seperti
  /// `RAWAT JALAN`, `OBSERVASI POSKESTREN`, `ISTIRAHAT GHURFAH`,
  /// `PERPULANGAN SAKIT`, `RUJUK RUMAH SAKIT`) ke 4 pilihan resmi Poskestren.
  static String _normalisasiRencanaRawat(Object? raw) {
    final s = '${raw ?? ''}'.trim();
    final up = s.toUpperCase();
    if (up.isEmpty || up == 'RAWAT JALAN' || up == 'RAWAT_JALAN') {
      return 'Rawat Jalan';
    }
    if (up.contains('POSKESTREN') ||
        up.contains('GHURFAH') ||
        up.contains('GURFAH') ||
        up.contains('OBSERVASI')) {
      return 'Istirahat di Poskestren';
    }
    if (up.contains('RUMAH SAKIT') || up.contains('RUJUK')) {
      return 'Rujuk Rumah Sakit';
    }
    if (up.contains('ISTIRAHAT DI RUMAH') ||
        up.contains('PERPULANGAN') ||
        up.contains('PULANG')) {
      return 'Istirahat di Rumah';
    }
    return _opsiRencanaRawat.contains(s) ? s : 'Rawat Jalan';
  }

  @override
  void initState() {
    super.initState();
    _tab = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.tabAwal.clamp(0, 3),
    );
    _tab.addListener(() {
      if (!_tab.indexIsChanging && mounted) setState(() {});
    });
    _muatSemua();
    if (widget.pasienAwal != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.modePendaftaranAwal) {
          _bukaDialogPendaftaranKunjungan(pasienPrefill: widget.pasienAwal);
        } else {
          _bukaDialogPemeriksaanBaru(pasienPrefill: widget.pasienAwal);
        }
      });
    }
  }

  @override
  void dispose() {
    _cariKunjunganCtrl.dispose();
    _tab.dispose();
    super.dispose();
  }

  Future<void> _muatSemua() async {
    setStateIfMounted(() {
      if (_daftarKunjungan.isEmpty) _memuat = true;
      _error = null;
    });
    try {
      await Future.wait([
        MasterOffline.daftarCacheDulu(
          'emedik_kunjungan_list',
          const {'page_size': 300},
          _kunciCache('kunjungan'),
          kolomKunci: 'id',
          responsLengkap: true,
          onData: (res) {
            final raw = res['data'];
            final list = <Map<String, dynamic>>[];
            if (raw is List) {
              for (final e in raw) {
                if (e is Map) list.add(Map<String, dynamic>.from(e));
              }
            }
            setStateIfMounted(() {
              _daftarKunjungan = list;
              _memuat = false;
              if (_kunjunganTerpilih == null && list.isNotEmpty) {
                _kunjunganTerpilih = list.first;
              } else if (_kunjunganTerpilih != null) {
                final idPilih = _kunjunganTerpilih!['id'];
                for (final k in list) {
                  if (k['id'] == idPilih) {
                    _kunjunganTerpilih = k;
                    break;
                  }
                }
              }
            });
          },
        ),
        MasterOffline.daftarCacheDulu(
          'emedik_surat_list',
          const {'page_size': 300},
          _kunciCache('surat'),
          kolomKunci: 'id',
          responsLengkap: true,
          onData: (res) {
            final raw = res['data'];
            final list = <Map<String, dynamic>>[];
            if (raw is List) {
              for (final e in raw) {
                if (e is Map) list.add(Map<String, dynamic>.from(e));
              }
            }
            setStateIfMounted(() => _daftarSurat = list);
          },
        ),
        MasterOffline.daftarCacheDulu(
          'emedik_pasien_list',
          const {'page_size': 5000},
          'master:emedik_pasien:${AppVariant.storageNamespace}:tenant-${Sesi.instance.tenantId ?? 0}',
          kolomKunci: 'id',
          responsLengkap: true,
          onData: (res) {
            final raw = res['data'];
            final list = <Map<String, dynamic>>[];
            if (raw is List) {
              for (final e in raw) {
                if (e is Map) list.add(Map<String, dynamic>.from(e));
              }
            }
            setStateIfMounted(() => _daftarPasien = list);
          },
        ),
      ]);

      try {
        final obatRes = await MasterOffline.objekDenganCache(
          'apotik_item_cari',
          const {'page_size': 200},
          _kunciCache('obat_apotik'),
        );
        final rawObat = obatRes['data'];
        if (rawObat is List) {
          setStateIfMounted(() {
            _katalogObat = rawObat
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          });
        }
      } catch (_) {}

      setStateIfMounted(() => _memuat = false);
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        if (_daftarKunjungan.isEmpty) _error = terapkanGalat(e);
      });
    }
  }

  Future<List<Map<String, dynamic>>> _cariDiagnosaKemenkes(String q) async {
    final bersih = q.trim();
    try {
      final res = await ApiClient.instance
          .aksi('emedik_icd_cari', {'keyword': bersih, 'limit': 25})
          .timeout(const Duration(seconds: 4));
      final data = res['data'];
      if (data is List && data.isNotEmpty) {
        return data
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}

    final low = bersih.toLowerCase();
    return _icdOfflineFallback
        .where((e) =>
            low.isEmpty ||
            '${e['kode']} ${e['nama']} ${e['kategori']}'
                .toLowerCase()
                .contains(low))
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  bool _pasienCocokKategoriFilter(Map<String, dynamic> p, String filterKat) {
    if (filterKat == 'ALL') return true;
    final kat = '${p['kategori'] ?? ''}'.trim().toUpperCase();
    if (filterKat == 'SANTRI') {
      return kat.contains('SANTRI') || kat == 'SMP' || kat == 'SMA';
    }
    if (filterKat == 'PEJUANG') {
      return kat.contains('PEJUANG') ||
          kat.contains('PEGAWAI') ||
          kat.contains('STAF') ||
          kat.contains('GURU');
    }
    if (filterKat == 'UMUM') {
      return kat == 'UMUM' ||
          (!kat.contains('SANTRI') &&
              !kat.contains('PEJUANG') &&
              !kat.contains('PEGAWAI') &&
              !kat.contains('STAF') &&
              !kat.contains('GURU'));
    }
    return true;
  }

  String _deteksiFilterKategoriAwal(Map<String, dynamic>? p) {
    if (p == null) return 'ALL';
    final kat = '${p['kategori'] ?? ''}'.trim().toUpperCase();
    if (kat.contains('PEJUANG') ||
        kat.contains('PEGAWAI') ||
        kat.contains('STAF') ||
        kat.contains('GURU')) {
      return 'PEJUANG';
    }
    if (kat == 'UMUM') return 'UMUM';
    return 'ALL';
  }

  String _statusKunjunganEfektif(Map<String, dynamic> k) {
    final st = '${k['statusKunjungan'] ?? ''}'.trim().toUpperCase();
    if (st == 'MENUNGGU' || st == 'DIPERIKSA' || st == 'SELESAI') return st;
    final dx =
        '${k['icdKode'] ?? ''}${k['diagnosaNama'] ?? ''}${k['diagnosaDisplay'] ?? ''}'
            .trim();
    return dx.isEmpty ? 'MENUNGGU' : 'SELESAI';
  }

  String _ringkasTtvKunjungan(Map<String, dynamic> k) {
    final parts = <String>[];
    final td = '${k['tekananDarah'] ?? ''}'.trim();
    final suhu = '${k['suhuTubuh'] ?? ''}'.trim();
    final nadi = '${k['nadi'] ?? ''}'.trim();
    final spo2 = '${k['spo2'] ?? ''}'.trim();
    final bb = '${k['beratBadan'] ?? ''}'.trim();
    if (td.isNotEmpty) parts.add('Tensi: $td');
    if (suhu.isNotEmpty) parts.add('Suhu: $suhu °C');
    if (nadi.isNotEmpty) parts.add('Nadi: $nadi x/mnt');
    if (spo2.isNotEmpty) parts.add('SpO2: $spo2%');
    if (bb.isNotEmpty) parts.add('BB: $bb kg');
    if (parts.isEmpty) {
      final pf = '${k['pemeriksaanFisik'] ?? k['pemeriksaanObjektif'] ?? ''}'
          .trim();
      if (pf.isNotEmpty) return pf;
    }
    return parts.join('  •  ');
  }

  Future<void> _segarkanKatalogObatBilaKosong() async {
    if (_katalogObat.isNotEmpty) return;
    try {
      final fresh = await ApiClient.instance
          .aksi('apotik_item_cari', const {'page_size': 500})
          .timeout(const Duration(seconds: 6));
      final raw = fresh['data'];
      if (raw is List && raw.isNotEmpty) {
        setStateIfMounted(() {
          _katalogObat = raw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (_) {}
  }

  Map<String, dynamic>? _cariProfilPasienLengkap({
    Object? pasienId,
    String? noRm,
  }) {
    final targetId = (pasienId is num)
        ? pasienId.toInt()
        : int.tryParse('${pasienId ?? ''}'.trim());
    final targetRm = (noRm ?? '').trim();
    for (final p in _daftarPasien) {
      final pid = (p['id'] as num?)?.toInt();
      final prm = '${p['noRm'] ?? ''}'.trim();
      if ((targetId != null && pid == targetId) ||
          (targetRm.isNotEmpty && prm == targetRm)) {
        return p;
      }
    }
    return null;
  }

  Future<void> _segarkanDaftarPasienBilaTerpotong() async {
    if (_daftarPasien.length <= 200) {
      try {
        final fresh = await ApiClient.instance
            .aksi('emedik_pasien_list', const {'page_size': 5000})
            .timeout(const Duration(seconds: 6));
        final raw = fresh['data'];
        if (raw is List && raw.length > _daftarPasien.length) {
          final baru = <Map<String, dynamic>>[];
          for (final e in raw) {
            if (e is Map) baru.add(Map<String, dynamic>.from(e));
          }
          setStateIfMounted(() => _daftarPasien = baru);
        }
      } catch (_) {}
    }
  }

  /// Tahap 1: **Pendaftaran Kunjungan & Tanda Vital (Triase / Petugas Jaga)**
  /// sebelum diperiksa dokter (mencatat No. RM, Keluhan Utama, Tensi, Suhu,
  /// Nadi, SpO2, BB, TB -> masuk ke **Antrean Hari Ini** berstatus `MENUNGGU`).
  Future<void> _bukaDialogPendaftaranKunjungan({
    Map<String, dynamic>? pasienPrefill,
    Map<String, dynamic>? kunjunganUbah,
  }) async {
    await _segarkanDaftarPasienBilaTerpotong();

    Map<String, dynamic>? pasienTerpilih = pasienPrefill;
    if (pasienTerpilih == null && kunjunganUbah != null) {
      final targetId = (kunjunganUbah['pasienId'] as num?)?.toInt() ??
          (kunjunganUbah['pasienLinkId'] as num?)?.toInt();
      for (final p in _daftarPasien) {
        if ((p['id'] as num?)?.toInt() == targetId ||
            '${p['noRm'] ?? ''}' == '${kunjunganUbah['noRm'] ?? ''}') {
          pasienTerpilih = p;
          break;
        }
      }
    }
    pasienTerpilih ??= _daftarPasien.isNotEmpty ? _daftarPasien.first : null;

    String filterKatPasien = _deteksiFilterKategoriAwal(pasienTerpilih);
    final cariPasienCtrl = TextEditingController();
    final keluhanCtrl = TextEditingController(
      text: '${kunjunganUbah?['anamnesa'] ?? kunjunganUbah?['anamnesaKeluhan'] ?? ''}',
    );
    final tensiCtrl = TextEditingController(
      text: '${kunjunganUbah?['tekananDarah'] ?? '120/80'}',
    );
    final suhuCtrl = TextEditingController(
      text: '${kunjunganUbah?['suhuTubuh'] ?? '36.8'}',
    );
    final nadiCtrl = TextEditingController(
      text: '${kunjunganUbah?['nadi'] ?? '82'}',
    );
    final spo2Ctrl = TextEditingController(
      text: '${kunjunganUbah?['spo2'] ?? '98'}',
    );
    final bbCtrl = TextEditingController(
      text: '${kunjunganUbah?['beratBadan'] ?? ''}',
    );
    final tbCtrl = TextEditingController(
      text: '${kunjunganUbah?['tinggiBadan'] ?? ''}',
    );
    final catatanTtvCtrl = TextEditingController(
      text: '${kunjunganUbah?['pemeriksaanFisik'] ?? ''}',
    );
    final lokasiCtrl = TextEditingController(
      text: '${kunjunganUbah?['lokasiCabang'] ?? 'Poskestren Al-Bahjah Bogor'}',
    );

    if (!mounted) return;
    final simpan = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final isMobileModal = MediaQuery.sizeOf(ctx).width < 620;
          return AlertDialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: isMobileModal ? 12 : 40,
            vertical: 16,
          ),
          title: Text(
            kunjunganUbah != null
                ? 'Ubah Pendaftaran & Tanda Vital (TTV) Pasien'
                : 'Pendaftaran Kunjungan & Cek Tanda Vital (Sebelum Pemeriksaan Dokter)',
          ),
          content: SizedBox(
            width: 720,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: const Color(0xFF0284C7).withValues(alpha: 0.35)),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.assignment_turned_in_outlined,
                                size: 18, color: Color(0xFF0369A1)),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: isMobileModal ? 260 : 480,
                              ),
                              child: const Text(
                                'Tahap 1 — Petugas Jaga mencatat Keluhan & Tanda Vital (Suhu, Nadi, SpO2, Tensi, BB). Setelah didaftarkan, Dokter tinggal klik "Periksa Pasien".',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF075985),
                                ),
                              ),
                            ),
                          ],
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            final pFp = await DialogScanFingerPoskestren
                                .tampilkan(ctx);
                            if (pFp == null) return;
                            setModal(() {
                              final ada = _daftarPasien.any(
                                  (e) => '${e['id']}' == '${pFp['id']}');
                              if (!ada) _daftarPasien.insert(0, pFp);
                              pasienTerpilih = pFp;
                              filterKatPasien = 'ALL';
                              cariPasienCtrl.clear();
                            });
                          },
                          icon: const Icon(Icons.fingerprint, size: 17),
                          label: const Text('Scan Finger'),
                        ),
                      ],
                    ),
                  ),
                  Builder(
                    builder: (_) {
                      final jmlSantri = _daftarPasien
                          .where((p) => _pasienCocokKategoriFilter(p, 'SANTRI'))
                          .length;
                      final jmlPejuang = _daftarPasien
                          .where(
                              (p) => _pasienCocokKategoriFilter(p, 'PEJUANG'))
                          .length;
                      final jmlUmum = _daftarPasien
                          .where((p) => _pasienCocokKategoriFilter(p, 'UMUM'))
                          .length;
                      final kataCari =
                          cariPasienCtrl.text.trim().toLowerCase();
                      final pasienTersaring = _daftarPasien.where((p) {
                        if (!_pasienCocokKategoriFilter(p, filterKatPasien)) {
                          return false;
                        }
                        if (kataCari.isEmpty) return true;
                        return '${p['noRm'] ?? ''} ${p['nama'] ?? ''} ${p['nis'] ?? ''} ${p['unitDivisi'] ?? ''} ${p['ghurfah'] ?? ''}'
                            .toLowerCase()
                            .contains(kataCari);
                      }).toList();
                      final idTerpilih =
                          (pasienTerpilih?['id'] as num?)?.toInt();
                      final adaTerpilih = idTerpilih != null &&
                          pasienTersaring.any(
                              (p) => (p['id'] as num?)?.toInt() == idTerpilih);
                      final daftarDropdown = <Map<String, dynamic>>[
                        if (!adaTerpilih && pasienTerpilih != null)
                          pasienTerpilih!,
                        ...pasienTersaring,
                      ];
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: Colors.grey.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text(
                                  'Kategori Pasien:',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700),
                                ),
                                for (final opsi in <Map<String, String>>[
                                  {
                                    'k': 'ALL',
                                    'l': 'Semua (${_daftarPasien.length})',
                                  },
                                  {'k': 'SANTRI', 'l': 'Santri ($jmlSantri)'},
                                  {
                                    'k': 'PEJUANG',
                                    'l': 'Pejuang ($jmlPejuang)',
                                  },
                                  if (jmlUmum > 0)
                                    {'k': 'UMUM', 'l': 'Umum ($jmlUmum)'},
                                ])
                                  ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      opsi['l']!,
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    selected: filterKatPasien == opsi['k'],
                                    onSelected: (_) {
                                      setModal(() {
                                        filterKatPasien = opsi['k']!;
                                        final kandidat = _daftarPasien
                                            .where((p) =>
                                                _pasienCocokKategoriFilter(
                                                    p, filterKatPasien))
                                            .toList();
                                        if (kandidat.isNotEmpty &&
                                            (pasienTerpilih == null ||
                                                !_pasienCocokKategoriFilter(
                                                    pasienTerpilih!,
                                                    filterKatPasien))) {
                                          pasienTerpilih = kandidat.first;
                                        }
                                      });
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: cariPasienCtrl,
                              onChanged: (val) {
                                setModal(() {
                                  final kw = val.trim().toLowerCase();
                                  if (kw.isNotEmpty) {
                                    final cocok = _daftarPasien.where((p) {
                                      if (!_pasienCocokKategoriFilter(
                                          p, filterKatPasien)) {
                                        return false;
                                      }
                                      return '${p['noRm'] ?? ''} ${p['nama'] ?? ''} ${p['nis'] ?? ''} ${p['unitDivisi'] ?? ''}'
                                          .toLowerCase()
                                          .contains(kw);
                                    }).toList();
                                    if (cocok.isNotEmpty) {
                                      pasienTerpilih = cocok.first;
                                    }
                                  }
                                });
                              },
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search, size: 19),
                                hintText:
                                    'Ketik nama Santri / Pejuang, No. RM, NIS/NIP, atau Unit...',
                                isDense: true,
                                filled: true,
                                fillColor: Colors.white,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<int>(
                              value: (pasienTerpilih?['id'] as num?)?.toInt(),
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText:
                                    'Pilih Pasien / No. Rekam Medis * — Menampilkan ${pasienTersaring.length} pasien',
                                filled: true,
                                fillColor: Colors.white,
                                border: const OutlineInputBorder(),
                              ),
                              items: daftarDropdown
                                  .map((p) => DropdownMenuItem<int>(
                                        value: (p['id'] as num?)?.toInt(),
                                        child: Text(
                                          '${p['noRm'] ?? '-'} — ${p['nama'] ?? '-'} (${p['unitDivisi'] ?? p['kategori'] ?? ''})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (id) {
                                for (final p in _daftarPasien) {
                                  if ((p['id'] as num?)?.toInt() == id) {
                                    setModal(() => pasienTerpilih = p);
                                    break;
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keluhanCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Keluhan Utama Pasien (Anamnesa Awal) *',
                      hintText:
                          'Contoh: Demam sejak kemarin malam, pusing, batuk berdahak...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Tanda-Tanda Vital (Vital Sign — Tensi, Suhu, Nadi, SpO2, BB, TB)',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: Color(0xFF065F46),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (isMobileModal) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tensiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tensi (mmHg)',
                              hintText: '120/80',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: suhuCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Suhu (°C) *',
                              hintText: '36.8',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: nadiCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Nadi (x/mnt) *',
                              hintText: '82',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: spo2Ctrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'SpO2 (%) *',
                              hintText: '98',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: bbCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Berat Badan (kg)',
                              hintText: '55.0',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: tbCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Tinggi Badan (cm)',
                              hintText: '165',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: lokasiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Lokasi Klinik / Poskestren',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tensiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tensi (mmHg)',
                              hintText: '120/80',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: suhuCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Suhu (°C) *',
                              hintText: '36.8',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: nadiCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Nadi (x/mnt) *',
                              hintText: '82',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: spo2Ctrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'SpO2 (%) *',
                              hintText: '98',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: bbCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Berat Badan (kg)',
                              hintText: '55.0',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: tbCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Tinggi Badan (cm)',
                              hintText: '165',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: lokasiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Lokasi Klinik / Poskestren',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: catatanTtvCtrl,
                    decoration: const InputDecoration(
                      labelText:
                          'Catatan Pemeriksaan Awal Petugas (Opsional)',
                      hintText:
                          'Mis. Pasien tampak lemas / riwayat alergi obat tertentu...',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              onPressed: () {
                if (pasienTerpilih == null) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content: Text('Pilih pasien terlebih dahulu.')),
                  );
                  return;
                }
                if (keluhanCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content: Text('Keluhan pasien wajib diisi.')),
                  );
                  return;
                }
                Navigator.pop(ctx, true);
              },
              icon: const Icon(Icons.how_to_reg_outlined),
              label: Text(
                kunjunganUbah != null
                    ? 'Simpan Perubahan TTV'
                    : 'Daftarkan ke Antrean Dokter',
              ),
            ),
          ],
        );
        },
      ),
    );

    if (simpan != true || !mounted || pasienTerpilih == null) return;

    final existingId = (kunjunganUbah?['id'] as num?)?.toInt();
    final idPakai = (existingId != null && existingId > 0)
        ? existingId
        : MasterOffline.idSementaraBaru();
    final waktuSekarang =
        DateFormat('dd MMM yyyy, HH:mm').format(DateTime.now());
    final ringkasanFisik = [
      if (tensiCtrl.text.trim().isNotEmpty)
        'TD: ${tensiCtrl.text.trim()} mmHg',
      if (suhuCtrl.text.trim().isNotEmpty) 'Suhu: ${suhuCtrl.text.trim()} C',
      if (nadiCtrl.text.trim().isNotEmpty)
        'Nadi: ${nadiCtrl.text.trim()} x/mnt',
      if (spo2Ctrl.text.trim().isNotEmpty) 'SpO2: ${spo2Ctrl.text.trim()}%',
      if (bbCtrl.text.trim().isNotEmpty) 'BB: ${bbCtrl.text.trim()} kg',
      if (tbCtrl.text.trim().isNotEmpty) 'TB: ${tbCtrl.text.trim()} cm',
      if (catatanTtvCtrl.text.trim().isNotEmpty) catatanTtvCtrl.text.trim(),
    ].join(', ');

    final antreanLokal = (kunjunganUbah?['nomorAntrean'] as num?)?.toInt() ??
        (_daftarKunjungan
                .where((e) => _statusKunjunganEfektif(e) != 'SELESAI')
                .length +
            1);

    final body = <String, dynamic>{
      if (existingId != null && existingId > 0) 'id': existingId,
      'pasien_id': pasienTerpilih!['id'],
      'mode_pendaftaran': true,
      'status_kunjungan':
          kunjunganUbah != null ? _statusKunjunganEfektif(kunjunganUbah) : 'MENUNGGU',
      'dokter_pemeriksa': '${kunjunganUbah?['dokterPemeriksa'] ?? ''}',
      'lokasi_cabang': lokasiCtrl.text.trim(),
      'anamnesa': keluhanCtrl.text.trim(),
      'pemeriksaan_fisik': ringkasanFisik,
      'tekananDarah': tensiCtrl.text.trim(),
      'suhuTubuh': suhuCtrl.text.trim(),
      'nadi': nadiCtrl.text.trim(),
      'spo2': spo2Ctrl.text.trim(),
      'beratBadan': bbCtrl.text.trim(),
      'tinggiBadan': tbCtrl.text.trim(),
    };

    final rowLokal = <String, dynamic>{
      if (kunjunganUbah != null) ...kunjunganUbah,
      'id': idPakai,
      'pasienId': pasienTerpilih!['id'],
      'noRm': pasienTerpilih!['noRm'],
      'namaPasien': pasienTerpilih!['nama'],
      'kategoriPasien': pasienTerpilih!['kategori'],
      'nis': pasienTerpilih!['nis'],
      'gender': pasienTerpilih!['gender'],
      'tanggalLahir': pasienTerpilih!['tanggalLahir'],
      'unitDivisi': pasienTerpilih!['unitDivisi'],
      'ghurfah': pasienTerpilih!['ghurfah'],
      'alamat': pasienTerpilih!['alamat'],
      'lokasiCabang': lokasiCtrl.text.trim(),
      'waktuPeriksa': kunjunganUbah?['waktuPeriksa'] ?? waktuSekarang,
      'anamnesa': keluhanCtrl.text.trim(),
      'anamnesaKeluhan': keluhanCtrl.text.trim(),
      'pemeriksaanFisik': ringkasanFisik,
      'tekananDarah': tensiCtrl.text.trim(),
      'suhuTubuh': suhuCtrl.text.trim(),
      'nadi': nadiCtrl.text.trim(),
      'spo2': spo2Ctrl.text.trim(),
      'beratBadan': bbCtrl.text.trim(),
      'tinggiBadan': tbCtrl.text.trim(),
      'statusKunjungan':
          kunjunganUbah != null ? _statusKunjunganEfektif(kunjunganUbah) : 'MENUNGGU',
      'nomorAntrean': antreanLokal,
    };

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_kunjungan_simpan',
        body: body,
        kunci: 'emedik_kunjungan:$idPakai',
        cacheKey: _kunciCache('kunjungan'),
        rowLokal: rowLokal,
        idLokal: idPakai,
        entitas: 'emedik_kunjungan',
      );
      setStateIfMounted(() => _tab.index = 0);
      await _muatSemua();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _bukaDialogPemeriksaanBaru({
    Map<String, dynamic>? pasienPrefill,
    Map<String, dynamic>? dariPendaftaran,
  }) async {
    await Future.wait([
      _segarkanDaftarPasienBilaTerpotong(),
      _segarkanKatalogObatBilaKosong(),
    ]);

    Map<String, dynamic>? pasienTerpilih = pasienPrefill;
    if (pasienTerpilih == null && dariPendaftaran != null) {
      final targetId = (dariPendaftaran['pasienId'] as num?)?.toInt() ??
          (dariPendaftaran['pasienLinkId'] as num?)?.toInt();
      for (final p in _daftarPasien) {
        if ((p['id'] as num?)?.toInt() == targetId ||
            '${p['noRm'] ?? ''}' == '${dariPendaftaran['noRm'] ?? ''}') {
          pasienTerpilih = p;
          break;
        }
      }
      pasienTerpilih ??= <String, dynamic>{
        'id': targetId,
        'noRm': dariPendaftaran['noRm'],
        'nama': dariPendaftaran['namaPasien'],
        'kategori': dariPendaftaran['kategoriPasien'],
        'nis': dariPendaftaran['nis'],
        'unitDivisi': dariPendaftaran['unitDivisi'],
        'ghurfah': dariPendaftaran['ghurfah'],
      };
    }
    pasienTerpilih ??= _daftarPasien.isNotEmpty ? _daftarPasien.first : null;
    String filterKatPasien = _deteksiFilterKategoriAwal(pasienTerpilih);
    final cariPasienCtrl = TextEditingController();
    final dokterAwal = '${dariPendaftaran?['dokterPemeriksa'] ?? ''}'.trim();
    final dokterCtrl = TextEditingController(
      text: dokterAwal.isNotEmpty ? dokterAwal : 'dr. Agus Arifin',
    );
    final lokasiCtrl = TextEditingController(
      text: '${dariPendaftaran?['lokasiCabang'] ?? 'Poskestren Al-Bahjah Bogor'}',
    );
    final anamnesaCtrl = TextEditingController(
      text:
          '${dariPendaftaran?['anamnesa'] ?? dariPendaftaran?['anamnesaKeluhan'] ?? ''}',
    );
    final tensiCtrl = TextEditingController(
      text: '${dariPendaftaran?['tekananDarah'] ?? '110/70'}',
    );
    final suhuCtrl = TextEditingController(
      text: '${dariPendaftaran?['suhuTubuh'] ?? '37.0'}',
    );
    final nadiCtrl = TextEditingController(
      text: '${dariPendaftaran?['nadi'] ?? '82'}',
    );
    final spo2Ctrl = TextEditingController(
      text: '${dariPendaftaran?['spo2'] ?? '98'}',
    );
    final bbCtrl = TextEditingController(
      text: '${dariPendaftaran?['beratBadan'] ?? ''}',
    );
    final fisikCtrl = TextEditingController(
      text: '${dariPendaftaran?['pemeriksaanFisik'] ?? ''}'.trim().isNotEmpty
          ? '${dariPendaftaran?['pemeriksaanFisik']}'
          : 'TD: 110/70 mmHg, Suhu: 37.0 C, Nadi: 82 x/mnt',
    );
    final icdCariCtrl = TextEditingController(
      text: '${dariPendaftaran?['diagnosaDisplay'] ?? ''}',
    );
    String icdKode = '${dariPendaftaran?['icdKode'] ?? ''}';
    String icdNama = '${dariPendaftaran?['diagnosaNama'] ?? ''}';
    List<Map<String, dynamic>> hasilIcd =
        await _cariDiagnosaKemenkes('');
    final terapiCtrl = TextEditingController(
      text: '${dariPendaftaran?['tindakanTerapi'] ?? ''}' ==
              'Tidak ada tindakan khusus'
          ? ''
          : '${dariPendaftaran?['tindakanTerapi'] ?? ''}',
    );
    String rencanaRawat =
        _normalisasiRencanaRawat(dariPendaftaran?['rencanaRawat']);
    bool perluPulang = dariPendaftaran?['perluPerpulangan'] == true;
    final hariIstirahatCtrl = TextEditingController(
      text: '${dariPendaftaran?['jumlahHariIstirahat'] ?? 3}',
    );

    final resepItems = <Map<String, dynamic>>[
      for (final r in ((dariPendaftaran?['resepList'] as List?) ?? const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
    Map<String, dynamic>? obatDipilih;
    String teksObatKetik = '';
    int autoResetEpoch = 0;
    final qtyObatCtrl = TextEditingController(text: '10');
    final aturanPakaiCtrl = TextEditingController(text: '3x1 sesudah makan');
    bool modeRacikanManual = false;
    final namaRacikanCtrl = TextEditingController();
    final satuanRacikanCtrl = TextEditingController(text: 'Bungkus');

    Map<String, dynamic>? resolusiObatDariKetikan(String ketikan) {
      final q = ketikan.trim().toLowerCase();
      if (q.isEmpty) return null;
      for (final o in _katalogObat) {
        final kd = '${o['kode'] ?? ''}'.trim().toLowerCase();
        final bc = '${o['barcode'] ?? ''}'.trim().toLowerCase();
        final nm = '${o['nama'] ?? ''}'.trim().toLowerCase();
        final labelPenuh =
            '${o['kode'] ?? o['barcode'] ?? ''} — ${o['nama'] ?? '-'} (Stok: ${o['stok'] ?? 0})'
                .toLowerCase();
        if (q == nm || q == kd || q == bc || q == labelPenuh) return o;
      }
      final awalan = _katalogObat.where((o) {
        final nm = '${o['nama'] ?? ''}'.trim().toLowerCase();
        final kd = '${o['kode'] ?? ''}'.trim().toLowerCase();
        return nm.startsWith(q) || kd == q;
      }).toList();
      if (awalan.isNotEmpty) return awalan.first;
      final mengandung = _katalogObat.where((o) {
        final gab = '${o['kode'] ?? ''} ${o['barcode'] ?? ''} ${o['nama'] ?? ''}'
            .toLowerCase();
        return gab.contains(q);
      }).toList();
      if (mengandung.isNotEmpty) return mengandung.first;
      return null;
    }

    bool tambahkanObatJadiKeResep(
      BuildContext dialogCtx,
      void Function(VoidCallback) setModalState, {
      bool izinkanKetikManual = false,
      bool tampilkanPeringatanKosong = true,
    }) {
      var kandidat = obatDipilih ?? resolusiObatDariKetikan(teksObatKetik);
      if (kandidat == null &&
          izinkanKetikManual &&
          teksObatKetik.trim().isNotEmpty) {
        kandidat = <String, dynamic>{
          'kode': 'OBAT',
          'nama': teksObatKetik.trim().toUpperCase(),
          'satuan': 'Tab',
        };
      }
      if (kandidat == null) {
        if (tampilkanPeringatanKosong) {
          ScaffoldMessenger.of(dialogCtx).showSnackBar(
            const SnackBar(
              content:
                  Text('Ketik dan pilih obat dari daftar terlebih dahulu.'),
            ),
          );
        }
        return false;
      }
      final namaObatBaru = '${kandidat['nama'] ?? ''}'.trim();
      if (namaObatBaru.isEmpty) return false;
      final alergiTeks =
          '${pasienTerpilih?['alergi'] ?? pasienTerpilih?['alergiCatatan'] ?? ''}'
              .trim()
              .toLowerCase();
      if (alergiTeks.isNotEmpty && alergiTeks != '-') {
        final tokenAlergi = alergiTeks
            .split(RegExp(r'[,;/\s]+'))
            .where((t) => t.trim().length >= 4)
            .toList();
        final obatLow = namaObatBaru.toLowerCase();
        final cocokAlergi =
            tokenAlergi.where((t) => obatLow.contains(t)).toList();
        if (cocokAlergi.isNotEmpty) {
          ScaffoldMessenger.of(dialogCtx).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFFDC2626),
              content: Text(
                'PERINGATAN KESELAMATAN PASIEN: Pasien tercatat alergi "${pasienTerpilih?['alergi'] ?? pasienTerpilih?['alergiCatatan']}". Periksa kembali pemberian $namaObatBaru!',
              ),
            ),
          );
        }
      }
      final qty = double.tryParse(qtyObatCtrl.text.trim()) ?? 1;
      final satRaw =
          '${kandidat['satuanKemasan'] ?? kandidat['satuan'] ?? 'Tab'}'.trim();
      setModalState(() {
        resepItems.add({
          if (kandidat!['id'] != null) 'item_medis_id': kandidat['id'],
          'kode': '${kandidat['barcode'] ?? kandidat['kode'] ?? ''}'
                  .trim()
                  .isEmpty
              ? '${kandidat['kode'] ?? 'OBAT'}'
              : '${kandidat['barcode'] ?? kandidat['kode'] ?? ''}',
          'namaObat': namaObatBaru,
          'satuan': satRaw.isEmpty ? 'Tab' : satRaw,
          'qty': qty,
          'aturanPakai': aturanPakaiCtrl.text.trim(),
        });
        obatDipilih = null;
        teksObatKetik = '';
        autoResetEpoch++;
      });
      return true;
    }

    if (!mounted) return;
    final simpan = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final isMobileModal = MediaQuery.sizeOf(ctx).width < 640;
          return AlertDialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: isMobileModal ? 12 : 40,
            vertical: 16,
          ),
          title: const Text(
            'Pemeriksaan Klinis & Rekam Medis Baru (EMR SOAP - Standar Kemenkes)',
          ),
          content: SizedBox(
            width: 760,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          final pFp = await DialogScanFingerPoskestren
                              .tampilkan(ctx);
                          if (pFp == null) return;
                          setModal(() {
                            final ada = _daftarPasien.any(
                                (e) => '${e['id']}' == '${pFp['id']}');
                            if (!ada) _daftarPasien.insert(0, pFp);
                            pasienTerpilih = pFp;
                            filterKatPasien = 'ALL';
                            cariPasienCtrl.clear();
                          });
                        },
                        icon: const Icon(Icons.fingerprint, size: 17),
                        label: const Text('Scan Finger Pasien'),
                      ),
                    ),
                  ),
                  Builder(
                    builder: (_) {
                      final jmlSantri = _daftarPasien
                          .where((p) => _pasienCocokKategoriFilter(p, 'SANTRI'))
                          .length;
                      final jmlPejuang = _daftarPasien
                          .where(
                              (p) => _pasienCocokKategoriFilter(p, 'PEJUANG'))
                          .length;
                      final jmlUmum = _daftarPasien
                          .where((p) => _pasienCocokKategoriFilter(p, 'UMUM'))
                          .length;
                      final kataCari =
                          cariPasienCtrl.text.trim().toLowerCase();
                      final pasienTersaring = _daftarPasien.where((p) {
                        if (!_pasienCocokKategoriFilter(p, filterKatPasien)) {
                          return false;
                        }
                        if (kataCari.isEmpty) return true;
                        final gabung =
                            '${p['noRm'] ?? ''} ${p['nama'] ?? ''} ${p['nis'] ?? ''} '
                                    '${p['nisNip'] ?? ''} ${p['unitDivisi'] ?? ''} '
                                    '${p['ghurfah'] ?? ''} ${p['kategori'] ?? ''}'
                                .toLowerCase();
                        return gabung.contains(kataCari);
                      }).toList();

                      final idTerpilih =
                          (pasienTerpilih?['id'] as num?)?.toInt();
                      final adaTerpilihDiFilter = idTerpilih != null &&
                          pasienTersaring.any(
                              (p) => (p['id'] as num?)?.toInt() == idTerpilih);
                      final daftarDropdown = <Map<String, dynamic>>[
                        if (!adaTerpilihDiFilter && pasienTerpilih != null)
                          pasienTerpilih!,
                        ...pasienTersaring,
                      ];

                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: Colors.grey.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text(
                                  'Kategori Pasien:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                for (final opsi in <Map<String, String>>[
                                  {
                                    'k': 'ALL',
                                    'l': 'Semua (${_daftarPasien.length})',
                                  },
                                  {
                                    'k': 'SANTRI',
                                    'l': 'Santri ($jmlSantri)',
                                  },
                                  {
                                    'k': 'PEJUANG',
                                    'l': 'Pejuang ($jmlPejuang)',
                                  },
                                  if (jmlUmum > 0)
                                    {
                                      'k': 'UMUM',
                                      'l': 'Umum ($jmlUmum)',
                                    },
                                ])
                                  ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      opsi['l']!,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    selected: filterKatPasien == opsi['k'],
                                    onSelected: (_) {
                                      setModal(() {
                                        filterKatPasien = opsi['k']!;
                                        final kandidat = _daftarPasien
                                            .where((p) =>
                                                _pasienCocokKategoriFilter(
                                                    p, filterKatPasien))
                                            .toList();
                                        if (kandidat.isNotEmpty &&
                                            (pasienTerpilih == null ||
                                                !_pasienCocokKategoriFilter(
                                                    pasienTerpilih!,
                                                    filterKatPasien))) {
                                          pasienTerpilih = kandidat.first;
                                        }
                                      });
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: cariPasienCtrl,
                              onChanged: (val) {
                                setModal(() {
                                  final kw = val.trim().toLowerCase();
                                  if (kw.isNotEmpty) {
                                    final cocok = _daftarPasien.where((p) {
                                      if (!_pasienCocokKategoriFilter(
                                          p, filterKatPasien)) {
                                        return false;
                                      }
                                      return '${p['noRm'] ?? ''} ${p['nama'] ?? ''} ${p['nis'] ?? ''} ${p['unitDivisi'] ?? ''}'
                                          .toLowerCase()
                                          .contains(kw);
                                    }).toList();
                                    if (cocok.isNotEmpty) {
                                      pasienTerpilih = cocok.first;
                                    }
                                  }
                                });
                              },
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search, size: 19),
                                hintText:
                                    'Ketik nama Santri / Pejuang, No. RM, NIS/NIP, atau Unit...',
                                isDense: true,
                                filled: true,
                                fillColor: Colors.white,
                                border: const OutlineInputBorder(),
                                suffixIcon: cariPasienCtrl.text.isEmpty
                                    ? null
                                    : IconButton(
                                        icon:
                                            const Icon(Icons.clear, size: 17),
                                        tooltip: 'Bersihkan pencarian',
                                        onPressed: () {
                                          setModal(() => cariPasienCtrl.clear());
                                        },
                                      ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<int>(
                              value: (pasienTerpilih?['id'] as num?)?.toInt(),
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText:
                                    'Pilih Pasien (Santri / Pejuang / Umum) * — Menampilkan ${pasienTersaring.length} pasien',
                                filled: true,
                                fillColor: Colors.white,
                                border: const OutlineInputBorder(),
                              ),
                              items: daftarDropdown
                                  .map((p) => DropdownMenuItem<int>(
                                        value: (p['id'] as num?)?.toInt(),
                                        child: Text(
                                          '${p['noRm'] ?? '-'} — ${p['nama'] ?? '-'} (${p['unitDivisi'] ?? p['kategori'] ?? ''})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (id) {
                                for (final p in _daftarPasien) {
                                  if ((p['id'] as num?)?.toInt() == id) {
                                    setModal(() => pasienTerpilih = p);
                                    break;
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if ('${pasienTerpilih?['alergi'] ?? pasienTerpilih?['alergiCatatan'] ?? ''}'
                          .trim()
                          .isNotEmpty &&
                      '${pasienTerpilih?['alergi'] ?? pasienTerpilih?['alergiCatatan'] ?? ''}'
                              .trim() !=
                          '-') ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFDC2626)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded,
                              color: Color(0xFFDC2626), size: 22),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'PERINGATAN ALERGI OBAT / MEDIS PASIEN: '
                              '${pasienTerpilih?['alergi'] ?? pasienTerpilih?['alergiCatatan']}'
                              '${'${pasienTerpilih?['golonganDarah'] ?? ''}'.trim().isNotEmpty ? '  |  Gol. Darah: ${pasienTerpilih?['golonganDarah']}' : ''}',
                              style: const TextStyle(
                                color: Color(0xFF991B1B),
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (isMobileModal) ...[
                    TextField(
                      controller: dokterCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Dokter / Tenaga Medis Pemeriksa *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: lokasiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Lokasi Cabang Layanan',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: dokterCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Dokter / Tenaga Medis Pemeriksa *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: lokasiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Lokasi Cabang Layanan',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: anamnesaCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'S — Anamnesa Keluhan Pasien *',
                      hintText: 'Contoh: Gigi sakit di sebelah kanan bawah / Demam 2 hari...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tpl in const <Map<String, String>>[
                        {
                          'label': 'ISPA / Batuk Pilek',
                          's': 'Batuk, pilek, dan nyeri tenggorokan sejak 2 hari',
                          'kode': 'J06.9',
                          'nama': 'ISPA bagian atas, tidak spesifik',
                          'p': 'Istirahat cukup, banyak minum air hangat & terapi simtomatik',
                        },
                        {
                          'label': 'Demam / Febris',
                          's': 'Demam naik turun disertai pusing dan pegal badan',
                          'kode': 'R50.9',
                          'nama': 'Demam / Febris belum spesifik',
                          'p': 'Kompres hangat, hidrasi cukup & antipiretik bila suhu > 37.8 C',
                        },
                        {
                          'label': 'Skabies / Gatal Kulit',
                          's': 'Gatal di sela jari & pergelangan terutama malam hari',
                          'kode': 'B86',
                          'nama': 'Skabies (Gudik / Gatal Kulit Pesantren)',
                          'p': 'Salep skabisida seluruh tubuh malam hari + rebus/jemur sprei & pakaian',
                        },
                        {
                          'label': 'Maag / Dispepsia',
                          's': 'Nyeri ulu hati, mual, dan perut terasa kembung',
                          'kode': 'K29.7',
                          'nama': 'Gastritis / Dispepsia (Maag)',
                          'p': 'Makan teratur porsi kecil, hindari pedas/asam & antasida sebelum makan',
                        },
                        {
                          'label': 'Diare Akut',
                          's': 'BAB cair > 3x sehari disertai mulas',
                          'kode': 'A09.9',
                          'nama': 'Gastroenteritis & diare akut',
                          'p': 'Rehidrasi oralit tiap BAB cair, zinc & diet lunak rendah serat',
                        },
                        {
                          'label': 'Sakit Gigi',
                          's': 'Gigi berlubang terasa nyeri berdenyut saat mengunyah',
                          'kode': 'K02.1',
                          'nama': 'Karies dentin (Sakit Gigi Berlubang)',
                          'p': 'Analgesik, kumur air garam hangat & edukasi kebersihan gigi',
                        },
                      ])
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.bolt,
                              size: 14, color: Color(0xFF047857)),
                          label: Text(
                            tpl['label']!,
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                          onPressed: () {
                            setModal(() {
                              if (anamnesaCtrl.text.trim().isEmpty) {
                                anamnesaCtrl.text = tpl['s']!;
                              }
                              icdKode = tpl['kode']!;
                              icdNama = tpl['nama']!;
                              icdCariCtrl.text = '$icdKode - $icdNama';
                              if (terapiCtrl.text.trim().isEmpty) {
                                terapiCtrl.text = tpl['p']!;
                              }
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (isMobileModal) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tensiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tensi (mmHg)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: suhuCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Suhu (°C)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: nadiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nadi (x/mnt)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: spo2Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'SpO2 (%)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: bbCtrl,
                            decoration: const InputDecoration(
                              labelText: 'BB (kg)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tensiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tensi (mmHg)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: suhuCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Suhu (°C)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: nadiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nadi (x/mnt)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: spo2Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'SpO2 (%)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: bbCtrl,
                            decoration: const InputDecoration(
                              labelText: 'BB (kg)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: fisikCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'O — Pemeriksaan Fisik & Catatan Objektif Dokter',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: const Color(0xFF16A34A).withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'A — Diagnosa Penyakit Otomatis (Standar Kemenkes RI / ICD-10)',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF166534),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: icdCariCtrl,
                          onChanged: (val) async {
                            final res = await _cariDiagnosaKemenkes(val);
                            setModal(() => hasilIcd = res);
                          },
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.manage_search),
                            hintText:
                                'Ketik keluhan atau kode ICD-10 (mis. karies, gigi, tipes, ispa, gudik, K02.1)...',
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            border: const OutlineInputBorder(),
                            suffixIcon: icdKode.isEmpty
                                ? null
                                : Chip(
                                    label: Text(
                                      '$icdKode - $icdNama',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700),
                                    ),
                                    backgroundColor: const Color(0xFFDCFCE7),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 130,
                          child: ListView.builder(
                            itemCount: hasilIcd.length,
                            itemBuilder: (_, idx) {
                              final item = hasilIcd[idx];
                              final kd = '${item['kode'] ?? ''}';
                              final nm = '${item['nama'] ?? ''}';
                              final dipilih = kd == icdKode;
                              return ListTile(
                                dense: true,
                                selected: dipilih,
                                selectedTileColor: const Color(0xFFDCFCE7),
                                leading: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF047857),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    kd,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  nm,
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600),
                                ),
                                trailing: dipilih
                                    ? const Icon(Icons.check_circle,
                                        color: Color(0xFF047857), size: 18)
                                    : null,
                                onTap: () {
                                  setModal(() {
                                    icdKode = kd;
                                    icdNama = nm;
                                    icdCariCtrl.text = '$kd - $nm';
                                  });
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (isMobileModal) ...[
                    TextField(
                      controller: terapiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'P — Tindakan / Terapi Medis',
                        hintText:
                            'Mis. Edukasi kebersihan gigi / Observasi cairan',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: _normalisasiRencanaRawat(rencanaRawat),
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Rencana Rawat',
                        border: OutlineInputBorder(),
                      ),
                      items: _opsiRencanaRawat
                          .map((opsi) => DropdownMenuItem<String>(
                                value: opsi,
                                child: Text(opsi),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setModal(() {
                            rencanaRawat = v;
                            if (v == 'Istirahat di Rumah') {
                              perluPulang = true;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 6),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: perluPulang,
                      title: const Text(
                        'Ajukan Izin Perpulangan Santri (Sakit) & Pengingat Kontrol H+3',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      onChanged: (v) =>
                          setModal(() => perluPulang = v ?? false),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: hariIstirahatCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Hari Istirahat',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: terapiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'P — Tindakan / Terapi Medis',
                              hintText: 'Mis. Edukasi kebersihan gigi / Observasi cairan',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: _normalisasiRencanaRawat(rencanaRawat),
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Rencana Rawat',
                              border: OutlineInputBorder(),
                            ),
                            items: _opsiRencanaRawat
                                .map((opsi) => DropdownMenuItem<String>(
                                      value: opsi,
                                      child: Text(opsi),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setModal(() {
                                  rencanaRawat = v;
                                  if (v == 'Istirahat di Rumah') {
                                    perluPulang = true;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: perluPulang,
                            title: const Text(
                              'Ajukan Izin Perpulangan Santri (Sakit) & Pengingat Kontrol H+3',
                              style: TextStyle(fontSize: 12.5),
                            ),
                            onChanged: (v) =>
                                setModal(() => perluPulang = v ?? false),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: hariIstirahatCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Hari Istirahat',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const Divider(height: 22),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      const Text(
                        'Resep Obat Diberikan (Otomatis Masuk ke Antrean Kasir & Resep Apotek)',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment<bool>(
                            value: false,
                            label: Text('Obat Jadi',
                                style: TextStyle(fontSize: 11.5)),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text('Obat Racikan',
                                style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                        selected: {modeRacikanManual},
                        onSelectionChanged: (s) =>
                            setModal(() => modeRacikanManual = s.first),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (modeRacikanManual)
                    isMobileModal
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: namaRacikanCtrl,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Nama / Komposisi Obat Racikan (Puyer / Kapsul / Salep)',
                                  hintText:
                                      'Contoh: Racikan Puyer Demam & Batuk (PCT 250mg + CTM 2mg)',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 84,
                                    child: TextField(
                                      controller: qtyObatCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Jml',
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: satuanRacikanCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Satuan',
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: aturanPakaiCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Aturan Pakai',
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.tonalIcon(
                                    onPressed: () {
                                      final nm = namaRacikanCtrl.text.trim();
                                      if (nm.isEmpty) return;
                                      final qty = double.tryParse(
                                              qtyObatCtrl.text.trim()) ??
                                          10;
                                      setModal(() {
                                        resepItems.add({
                                          'kode': 'RACIKAN',
                                          'namaObat': nm
                                                  .toUpperCase()
                                                  .startsWith('RACIK')
                                              ? nm
                                              : 'RACIKAN: $nm',
                                          'satuan': satuanRacikanCtrl.text
                                                  .trim()
                                                  .isEmpty
                                              ? 'Bungkus'
                                              : satuanRacikanCtrl.text.trim(),
                                          'qty': qty,
                                          'aturanPakai':
                                              aturanPakaiCtrl.text.trim(),
                                        });
                                        namaRacikanCtrl.clear();
                                      });
                                    },
                                    icon: const Icon(Icons.science_outlined,
                                        size: 17),
                                    label: const Text('Tambah'),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  controller: namaRacikanCtrl,
                                  decoration: const InputDecoration(
                                    labelText:
                                        'Nama / Komposisi Obat Racikan (Puyer / Kapsul / Salep)',
                                    hintText:
                                        'Contoh: Racikan Puyer Demam & Batuk (PCT 250mg + CTM 2mg)',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 74,
                                child: TextField(
                                  controller: qtyObatCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Jml',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 96,
                                child: TextField(
                                  controller: satuanRacikanCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Satuan',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: aturanPakaiCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Aturan Pakai',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  final nm = namaRacikanCtrl.text.trim();
                                  if (nm.isEmpty) return;
                                  final qty = double.tryParse(
                                          qtyObatCtrl.text.trim()) ??
                                      10;
                                  setModal(() {
                                    resepItems.add({
                                      'kode': 'RACIKAN',
                                      'namaObat':
                                          nm.toUpperCase().startsWith('RACIK')
                                              ? nm
                                              : 'RACIKAN: $nm',
                                      'satuan':
                                          satuanRacikanCtrl.text.trim().isEmpty
                                              ? 'Bungkus'
                                              : satuanRacikanCtrl.text.trim(),
                                      'qty': qty,
                                      'aturanPakai':
                                          aturanPakaiCtrl.text.trim(),
                                    });
                                    namaRacikanCtrl.clear();
                                  });
                                },
                                icon: const Icon(Icons.science_outlined,
                                    size: 17),
                                label: const Text('Tambah'),
                              ),
                            ],
                          )
                  else
                    isMobileModal
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _ObatAutocomplete(
                                key: ValueKey('obat-ac-$autoResetEpoch'),
                                katalog: _katalogObat,
                                initialId: null,
                                onPilih: (o) => setModal(() {
                                  obatDipilih = o;
                                  teksObatKetik = '${o['nama'] ?? ''}';
                                }),
                                onTeksBerubah: (teks) {
                                  teksObatKetik = teks;
                                  if (obatDipilih != null) {
                                    final nm = '${obatDipilih!['nama'] ?? ''}'
                                        .toLowerCase();
                                    if (!teks.toLowerCase().contains(nm)) {
                                      obatDipilih = null;
                                    }
                                  }
                                },
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 80,
                                    child: TextField(
                                      controller: qtyObatCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Qty',
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: aturanPakaiCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Aturan Pakai',
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.tonalIcon(
                                    onPressed: () => tambahkanObatJadiKeResep(
                                      ctx,
                                      setModal,
                                      izinkanKetikManual: true,
                                    ),
                                    icon: const Icon(Icons.add, size: 17),
                                    label: const Text('Tambah'),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 3,
                                child: _ObatAutocomplete(
                                  key: ValueKey('obat-ac-$autoResetEpoch'),
                                  katalog: _katalogObat,
                                  initialId: null,
                                  onPilih: (o) => setModal(() {
                                    obatDipilih = o;
                                    teksObatKetik = '${o['nama'] ?? ''}';
                                  }),
                                  onTeksBerubah: (teks) {
                                    teksObatKetik = teks;
                                    if (obatDipilih != null) {
                                      final nm = '${obatDipilih!['nama'] ?? ''}'
                                          .toLowerCase();
                                      if (!teks.toLowerCase().contains(nm)) {
                                        obatDipilih = null;
                                      }
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 90,
                                child: TextField(
                                  controller: qtyObatCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Qty',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: aturanPakaiCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Aturan Pakai',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonalIcon(
                                onPressed: () => tambahkanObatJadiKeResep(
                                  ctx,
                                  setModal,
                                  izinkanKetikManual: true,
                                ),
                                icon: const Icon(Icons.add, size: 17),
                                label: const Text('Tambah'),
                              ),
                            ],
                          ),
                  if (resepItems.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...resepItems.asMap().entries.map((entry) {
                      final r = entry.value;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.medication_outlined,
                            color: Color(0xFF047857)),
                        title: Text(
                          '${r['namaObat']} — ${r['qty']} ${r['satuan']}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                            'Barcode/Kode: ${r['kode']}  |  Aturan Pakai: ${r['aturanPakai']}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red),
                          onPressed: () =>
                              setModal(() => resepItems.removeAt(entry.key)),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              onPressed: () {
                if (pasienTerpilih == null) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content: Text('Pilih pasien terlebih dahulu.')),
                  );
                  return;
                }
                if (anamnesaCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content: Text('Anamnesa keluhan pasien wajib diisi.')),
                  );
                  return;
                }
                if (icdKode.isEmpty && icdCariCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                        content:
                            Text('Pilih diagnosa penyakit standar Kemenkes.')),
                  );
                  return;
                }
                // Auto-commit obat yang sedang diketik/dipilih di kotak resep
                // bila dokter/petugas langsung menekan "Simpan EMR" sebelum
                // sempat menekan tombol "+ Tambah" (kasus nyata video Bu Yanu).
                if (modeRacikanManual &&
                    namaRacikanCtrl.text.trim().isNotEmpty) {
                  final nm = namaRacikanCtrl.text.trim();
                  final qty = double.tryParse(qtyObatCtrl.text.trim()) ?? 10;
                  setModal(() {
                    resepItems.add({
                      'kode': 'RACIKAN',
                      'namaObat': nm.toUpperCase().startsWith('RACIK')
                          ? nm
                          : 'RACIKAN: $nm',
                      'satuan': satuanRacikanCtrl.text.trim().isEmpty
                          ? 'Bungkus'
                          : satuanRacikanCtrl.text.trim(),
                      'qty': qty,
                      'aturanPakai': aturanPakaiCtrl.text.trim(),
                    });
                    namaRacikanCtrl.clear();
                  });
                } else if (!modeRacikanManual &&
                    (obatDipilih != null || teksObatKetik.trim().isNotEmpty)) {
                  tambahkanObatJadiKeResep(
                    ctx,
                    setModal,
                    izinkanKetikManual: true,
                    tampilkanPeringatanKosong: false,
                  );
                }
                Navigator.pop(ctx, true);
              },
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Simpan EMR & Kirim Resep ke Apotek'),
            ),
          ],
        );
        },
      ),
    );

    if (simpan != true || !mounted || pasienTerpilih == null) return;

    final existingId = (dariPendaftaran?['id'] as num?)?.toInt();
    final idLokal = (existingId != null && existingId > 0)
        ? existingId
        : MasterOffline.idSementaraBaru();
    final waktuSekarang =
        DateFormat('dd MMM yyyy, HH:mm').format(DateTime.now());
    final diagKode = icdKode.isNotEmpty ? icdKode : 'R50.9';
    final diagNama = icdNama.isNotEmpty ? icdNama : icdCariCtrl.text.trim();

    final body = <String, dynamic>{
      if (existingId != null && existingId > 0) 'id': existingId,
      'pasien_id': pasienTerpilih!['id'],
      'status_kunjungan': 'SELESAI',
      'dokter_pemeriksa': dokterCtrl.text.trim(),
      'lokasi_cabang': lokasiCtrl.text.trim(),
      'anamnesa': anamnesaCtrl.text.trim(),
      'pemeriksaan_fisik': fisikCtrl.text.trim(),
      'tekananDarah': tensiCtrl.text.trim(),
      'suhuTubuh': suhuCtrl.text.trim(),
      'nadi': nadiCtrl.text.trim(),
      'spo2': spo2Ctrl.text.trim(),
      'beratBadan': bbCtrl.text.trim(),
      'icd_kode': diagKode,
      'icd_nama': diagNama,
      'tindakan_terapi': terapiCtrl.text.trim(),
      'rencana_rawat': rencanaRawat,
      'perlu_perpulangan': perluPulang,
      'lama_istirahat_hari': int.tryParse(hariIstirahatCtrl.text.trim()) ?? 3,
      'resep_items': resepItems,
    };

    final rowLokal = <String, dynamic>{
      if (dariPendaftaran != null) ...dariPendaftaran,
      'id': idLokal,
      'pasienId': pasienTerpilih!['id'],
      'noRm': pasienTerpilih!['noRm'],
      'namaPasien': pasienTerpilih!['nama'],
      'kategoriPasien': pasienTerpilih!['kategori'],
      'nis': pasienTerpilih!['nis'],
      'gender': pasienTerpilih!['gender'],
      'tanggalLahir': pasienTerpilih!['tanggalLahir'],
      'unitDivisi': pasienTerpilih!['unitDivisi'],
      'ghurfah': pasienTerpilih!['ghurfah'],
      'alamat': pasienTerpilih!['alamat'],
      'dokterPemeriksa': dokterCtrl.text.trim(),
      'lokasiCabang': lokasiCtrl.text.trim(),
      'waktuPeriksa': dariPendaftaran?['waktuPeriksa'] ?? waktuSekarang,
      'anamnesa': anamnesaCtrl.text.trim(),
      'pemeriksaanFisik': fisikCtrl.text.trim(),
      'tekananDarah': tensiCtrl.text.trim(),
      'suhuTubuh': suhuCtrl.text.trim(),
      'nadi': nadiCtrl.text.trim(),
      'spo2': spo2Ctrl.text.trim(),
      'beratBadan': bbCtrl.text.trim(),
      'icdKode': diagKode,
      'diagnosaNama': diagNama,
      'diagnosaDisplay': '$diagKode - $diagNama',
      'tindakanTerapi': terapiCtrl.text.trim().isEmpty
          ? 'Tidak ada tindakan khusus'
          : terapiCtrl.text.trim(),
      'rencanaRawat': rencanaRawat,
      'perluPerpulangan': perluPulang,
      'statusKunjungan': 'SELESAI',
      'statusAntreanApotek': resepItems.isEmpty
          ? 'Tanpa Resep Obat'
          : 'Menunggu Antrean Apotek (Belum Dilayani)',
      'resepList': resepItems,
    };

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_kunjungan_simpan',
        body: body,
        kunci: 'emedik_kunjungan:$idLokal',
        cacheKey: _kunciCache('kunjungan'),
        rowLokal: rowLokal,
        idLokal: idLokal,
        entitas: 'emedik_kunjungan',
      );
      setStateIfMounted(() {
        _kunjunganTerpilih = rowLokal;
        _tab.index = 1; // Langsung tampilkan Kartu Official Medical Record
      });
      await _muatSemua();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _bukaDialogTerbitkanSurat({
    Map<String, dynamic>? dariKunjungan,
    String jenisAwal = 'SKS',
  }) async {
    Map<String, dynamic>? kunjungan = dariKunjungan ??
        _kunjunganTerpilih ??
        (_daftarKunjungan.isNotEmpty ? _daftarKunjungan.first : null);
    if (kunjungan == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('Buat pemeriksaan Rekam Medis terlebih dahulu.')),
      );
      return;
    }

    String jenis = jenisAwal == 'SUI' ? 'SIS' : jenisAwal;
    String subJenisIzin = 'PERPULANGAN';
    final mulaiCtrl = TextEditingController(
      text: DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );
    final lamaCtrl = TextEditingController(text: '3');
    final tempatCtrl = TextEditingController(
      text: jenis == 'SIS' ? 'rumah' : 'poskestren',
    );
    final ketuaPondokCtrl = TextEditingController();
    final tujuanRsCtrl =
        TextEditingController(text: 'RS Medika Dramaga Bogor');
    final poliCtrl = TextEditingController(text: 'Poli Penyakit Dalam / IGD');
    final catatanCtrl = TextEditingController(
      text: '${kunjungan['anamnesa'] ?? ''}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(ctx).width < 600 ? 12 : 40,
            vertical: 16,
          ),
          title: const Text('Terbitkan Surat Medis / Rujukan dari Rekam Medis'),
          content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          final pFp = await DialogScanFingerPoskestren
                              .tampilkan(ctx);
                          if (pFp == null) return;
                          final targetRm = '${pFp['noRm'] ?? ''}'.trim();
                          for (final k in _daftarKunjungan) {
                            if ('${k['noRm'] ?? ''}'.trim() == targetRm) {
                              setModal(() {
                                kunjungan = k;
                                catatanCtrl.text = '${k['anamnesa'] ?? ''}';
                              });
                              break;
                            }
                          }
                        },
                        icon: const Icon(Icons.fingerprint, size: 17),
                        label: const Text('Scan Finger Pasien'),
                      ),
                    ),
                  ),
                  DropdownButtonFormField<int>(
                    value: (kunjungan?['id'] as num?)?.toInt(),
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Sumber Rekam Medis (EMR) Pasien *',
                      border: OutlineInputBorder(),
                    ),
                    items: _daftarKunjungan
                        .map((k) => DropdownMenuItem<int>(
                              value: (k['id'] as num?)?.toInt(),
                              child: Text(
                                '${k['noRm'] ?? ''} — ${k['namaPasien'] ?? ''} (${k['diagnosaDisplay'] ?? ''})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ))
                        .toList(),
                    onChanged: (id) {
                      for (final k in _daftarKunjungan) {
                        if ((k['id'] as num?)?.toInt() == id) {
                          setModal(() {
                            kunjungan = k;
                            catatanCtrl.text = '${k['anamnesa'] ?? ''}';
                          });
                          break;
                        }
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: jenis,
                    decoration: const InputDecoration(
                      labelText:
                          'Jenis Surat Medis (Nomor Reset Otomatis Tiap Bulan) *',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'SKS',
                        child: Text(
                            'Surat Keterangan Sakit (001/PKS-SKS/ROMAWI/TAHUN)'),
                      ),
                      DropdownMenuItem(
                        value: 'SIS',
                        child: Text(
                            'Surat Izin Sakit Kegiatan / Perpulangan (001/PKS-SIS/ROMAWI/TAHUN)'),
                      ),
                      DropdownMenuItem(
                        value: 'SR',
                        child: Text(
                            'Surat Rujukan Medis Rumah Sakit (001/PKS-SR/ROMAWI/TAHUN)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setModal(() {
                        jenis = v;
                        if (v == 'SIS') {
                          tempatCtrl.text = subJenisIzin == 'PERPULANGAN'
                              ? 'rumah'
                              : 'poskestren';
                        } else {
                          tempatCtrl.text = 'poskestren';
                        }
                      });
                    },
                  ),
                  if (jenis == 'SIS') ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: subJenisIzin,
                      decoration: const InputDecoration(
                        labelText: 'Peruntukan Surat Izin Sakit (PKS-SIS) *',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'KEGIATAN',
                          child: Text(
                              'Izin Santri Sakit Tidak Mengikuti Kegiatan Pondok/Sekolah'),
                        ),
                        DropdownMenuItem(
                          value: 'PERPULANGAN',
                          child: Text(
                              'Surat Izin Perpulangan Santri Sakit (Otomatis Izin Gerbang & TTD Ketua Pondok)'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setModal(() {
                          subJenisIzin = v;
                          tempatCtrl.text = v == 'PERPULANGAN'
                              ? 'rumah'
                              : 'poskestren';
                        });
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (jenis == 'SR') ...[
                    TextField(
                      controller: tujuanRsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Rumah Sakit / Fasilitas Tujuan Rujukan *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: poliCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Poli Spesialis / Bagian Tujuan *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: mulaiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Mulai Istirahat (YYYY-MM-DD)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: lamaCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Lama (Hari)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: tempatCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tempat Istirahat (poskestren / rumah)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('Poskestren',
                              style: TextStyle(fontSize: 12)),
                          selected: tempatCtrl.text.trim().toLowerCase() ==
                              'poskestren',
                          onSelected: (_) =>
                              setModal(() => tempatCtrl.text = 'poskestren'),
                        ),
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('Rumah',
                              style: TextStyle(fontSize: 12)),
                          selected:
                              tempatCtrl.text.trim().toLowerCase() == 'rumah',
                          onSelected: (_) =>
                              setModal(() => tempatCtrl.text = 'rumah'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: ketuaPondokCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'Nama Ketua Pondok (Opsional — untuk kolom TTD Ketua Pondok)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: catatanCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText:
                          'Catatan / Note Bawah Surat (Contoh: Ahad pagi sudah di Pondok)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Terbitkan & Lihat PDF'),
            ),
          ],
        ),
      ),
    );

    if (ok != true || !mounted || kunjungan == null) return;

    final lama = int.tryParse(lamaCtrl.text.trim()) ?? 3;
    DateTime tglMulai;
    try {
      tglMulai = DateTime.parse(mulaiCtrl.text.trim());
    } catch (_) {
      tglMulai = DateTime.now();
    }
    final tglSelesai =
        tglMulai.add(Duration(days: lama > 0 ? lama - 1 : 0));
    final selesaiIso = DateFormat('yyyy-MM-dd').format(tglSelesai);
    final idLokal = MasterOffline.idSementaraBaru();

    final body = <String, dynamic>{
      'kunjungan_id': kunjungan!['id'],
      'pasien_id': kunjungan!['pasienId'],
      'jenis_surat': jenis,
      'sub_jenis_izin': jenis == 'SIS' ? subJenisIzin : '',
      'ketua_pondok': ketuaPondokCtrl.text.trim(),
      'tanggal_mulai': mulaiCtrl.text.trim(),
      'tanggal_selesai': selesaiIso,
      'lama_hari': lama,
      'tempat_istirahat': tempatCtrl.text.trim(),
      'tujuan_rujukan': tujuanRsCtrl.text.trim(),
      'poli_tujuan': poliCtrl.text.trim(),
      'diagnosa': '${kunjungan!['diagnosaDisplay'] ?? ''}',
      'catatan': catatanCtrl.text.trim(),
    };

    const romawiBulan = [
      'I',
      'II',
      'III',
      'IV',
      'V',
      'VI',
      'VII',
      'VIII',
      'IX',
      'X',
      'XI',
      'XII'
    ];
    final kodeJenis =
        jenis == 'SR' ? 'PKS-SR' : (jenis == 'SIS' ? 'PKS-SIS' : 'PKS-SKS');
    final romawiNow = romawiBulan[(DateTime.now().month - 1).clamp(0, 11)];
    final profilPasien = _cariProfilPasienLengkap(
      pasienId: kunjungan!['pasienId'] ?? kunjungan!['pasienLinkId'],
      noRm: '${kunjungan!['noRm'] ?? ''}',
    );
    final pasienNested = kunjungan!['pasien'] is Map
        ? Map<String, dynamic>.from(kunjungan!['pasien'] as Map)
        : null;
    String pilihNonKosong(List<Object?> kandidat) {
      for (final v in kandidat) {
        final s = '${v ?? ''}'.trim();
        if (s.isNotEmpty && s != 'null' && s != '-') return s;
      }
      return '';
    }

    final tglLahirEfektif = pilihNonKosong([
      kunjungan!['tanggalLahir'],
      kunjungan!['tanggal_lahir'],
      pasienNested?['tanggalLahir'],
      profilPasien?['tanggalLahir'],
    ]);
    final nikEfektif = pilihNonKosong([
      kunjungan!['nik'],
      pasienNested?['nik'],
      profilPasien?['nik'],
    ]);
    final genderEfektif = pilihNonKosong([
      kunjungan!['gender'],
      kunjungan!['jenisKelamin'],
      pasienNested?['gender'],
      profilPasien?['gender'],
      'L',
    ]);
    final alamatEfektif = pilihNonKosong([
      kunjungan!['alamat'],
      pasienNested?['alamat'],
      profilPasien?['alamat'],
      kunjungan!['ghurfah'],
      profilPasien?['ghurfah'],
    ]);

    final rowLokal = <String, dynamic>{
      'id': idLokal,
      'nomorSurat': '001/$kodeJenis/$romawiNow/${DateTime.now().year}',
      'jenisSurat': jenis,
      'subJenisIzin': jenis == 'SIS' ? subJenisIzin : '',
      'ketuaPondok': ketuaPondokCtrl.text.trim(),
      'pasienId': kunjungan!['pasienId'],
      'noRm': kunjungan!['noRm'],
      'namaPasien': kunjungan!['namaPasien'],
      'kategoriPasien': kunjungan!['kategoriPasien'],
      'nis': kunjungan!['nis'],
      'nik': nikEfektif,
      'gender': genderEfektif,
      'tanggalLahir': tglLahirEfektif,
      'unitDivisi': kunjungan!['unitDivisi'],
      'ghurfah': kunjungan!['ghurfah'],
      'alamat': alamatEfektif,
      'tanggalSurat': DateFormat('yyyy-MM-dd').format(DateTime.now()),
      'tanggalMulai': mulaiCtrl.text.trim(),
      'tanggalSelesai': selesaiIso,
      'lamaHari': lama,
      'tempatIstirahat': tempatCtrl.text.trim(),
      'tujuanRujukan': tujuanRsCtrl.text.trim(),
      'poliTujuan': poliCtrl.text.trim(),
      'diagnosa': '${kunjungan!['diagnosaDisplay'] ?? ''}',
      'soapS': '${kunjungan!['anamnesa'] ?? ''}',
      'soapO': '${kunjungan!['pemeriksaanFisik'] ?? ''}',
      'soapA': '${kunjungan!['diagnosaDisplay'] ?? ''}',
      'soapP': '${kunjungan!['tindakanTerapi'] ?? ''}',
      'dokterPemeriksa': '${kunjungan!['dokterPemeriksa'] ?? 'dr. Agus Arifin'}',
      'catatan': catatanCtrl.text.trim(),
    };

    try {
      final res = await prosesSimpanMaster(
        context,
        aksi: 'emedik_surat_simpan',
        body: body,
        kunci: 'emedik_surat:$idLokal',
        cacheKey: _kunciCache('surat'),
        rowLokal: rowLokal,
        idLokal: idLokal,
        entitas: 'emedik_surat',
      );
      final dataServer = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : const <String, dynamic>{};
      final suratCetak = <String, dynamic>{
        ...rowLokal,
        ...dataServer,
        if (res['nomorSurat'] != null) 'nomorSurat': res['nomorSurat'],
        if ('${dataServer['tanggalLahir'] ?? ''}'.trim().isEmpty &&
            tglLahirEfektif.isNotEmpty)
          'tanggalLahir': tglLahirEfektif,
        if ('${dataServer['nik'] ?? ''}'.trim().isEmpty &&
            nikEfektif.isNotEmpty)
          'nik': nikEfektif,
      };
      setStateIfMounted(() => _tab.index = 2);
      await _muatSemua();
      if (!mounted) return;
      await PoskestrenPdfHelper.cetakSuratMedis(context, suratCetak);
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.pelayananEmrPoskestren,
      judul: 'Pelayanan Medis, Rekam Medis (EMR) & Surat Rujukan',
      subjudul:
          'Pemeriksaan SOAP, Diagnosa Otomatis Standar Kemenkes (ICD-10), Resep Apotek & Surat Resmi',
      scrollable: false,
      actionsAppBar: [
        const IndikatorSinkronMaster(),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Muat Ulang',
          onPressed: _muatSemua,
        ),
      ],
      aksiHeader: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const IndikatorSinkronMaster(),
          FilledButton.tonalIcon(
            onPressed: () async {
              final pasien =
                  await DialogScanFingerPoskestren.tampilkan(context);
              if (pasien == null || !mounted) return;
              await _bukaDialogPendaftaranKunjungan(pasienPrefill: pasien);
            },
            icon: const Icon(Icons.fingerprint, size: 18),
            label: const Text('Scan Finger Pasien'),
          ),
          OutlinedButton.icon(
            onPressed: () => _bukaDialogTerbitkanSurat(),
            icon: const Icon(Icons.description_outlined, size: 18),
            label: const Text('+ Terbitkan Surat / Rujukan'),
          ),
          FilledButton.tonalIcon(
            onPressed: () => _bukaDialogPendaftaranKunjungan(),
            icon: const Icon(Icons.how_to_reg_outlined, size: 18),
            label: const Text('+ Pendaftaran & Cek TTV'),
          ),
          FilledButton.icon(
            onPressed: () => _bukaDialogPemeriksaanBaru(),
            icon: const Icon(Icons.medical_services_outlined, size: 18),
            label: const Text('+ Pemeriksaan Dokter'),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = constraints.maxWidth < 680;
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TabBar(
                  controller: _tab,
                  isScrollable: true,
                  tabAlignment: isMobile ? TabAlignment.start : null,
                  labelColor: AppColors.primary,
                  tabs: [
                    Tab(text: 'Daftar Kunjungan (${_daftarKunjungan.length})'),
                    const Tab(text: 'Rekam Medis (EMR)'),
                    Tab(text: 'Surat Medis & Rujukan (${_daftarSurat.length})'),
                    const Tab(text: 'Perpulangan Santri & Pengingat (H+3)'),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: _memuat
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null && _daftarKunjungan.isEmpty
                          ? Center(child: Text(_error!))
                          : TabBarView(
                              controller: _tab,
                              children: [
                                _tabDaftarKunjungan(isMobile: isMobile),
                                _tabRekamMedisDetail(isMobile: isMobile),
                                _tabSuratMedisDanRujukan(isMobile: isMobile),
                                _tabPerpulanganDanPengingat(isMobile: isMobile),
                              ],
                            ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tabDaftarKunjungan({bool isMobile = false}) {
    final q = _cariKunjunganCtrl.text.trim().toLowerCase();
    final antreanAktif = _daftarKunjungan
        .where((k) => _statusKunjunganEfektif(k) != 'SELESAI')
        .toList();
    final rows = _daftarKunjungan.where((k) {
      if (q.isEmpty) return true;
      return '${k['noRm']} ${k['namaPasien']} ${k['diagnosaDisplay']} ${k['anamnesa']} ${k['dokterPemeriksa']} ${k['unitDivisi']}'
          .toLowerCase()
          .contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (antreanAktif.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: const Color(0xFFB91C1C).withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.access_time,
                            size: 18, color: Color(0xFF991B1B)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Antrean Hari Ini — Menunggu Dokter (${antreanAktif.length} Pasien)',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: Color(0xFF991B1B),
                            ),
                          ),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: () => _bukaDialogPendaftaranKunjungan(),
                      icon: const Icon(Icons.person_add_alt_1_outlined,
                          size: 16),
                      label: const Text('+ Daftarkan Pasien Berikutnya'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 138,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: antreanAktif.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (_, idx) {
                      final a = antreanAktif[idx];
                      final noUrut =
                          (a['nomorAntrean'] as num?)?.toInt() ?? (idx + 1);
                      final ttv = _ringkasTtvKunjungan(a);
                      return Container(
                        width: 285,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: const Color(0xFFF59E0B)
                                  .withValues(alpha: 0.5)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${a['namaPasien'] ?? '-'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                Text(
                                  '#$noUrut',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 14,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    _statusKunjunganEfektif(a),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFB45309),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${a['noRm'] ?? '-'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11, color: Colors.black54),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Keluhan: ${a['anamnesa'] ?? '-'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w600),
                            ),
                            if (ttv.isNotEmpty)
                              Text(
                                ttv,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 10.5, color: Colors.black54),
                              ),
                            const Spacer(),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: const Color(0xFF047857),
                                ),
                                onPressed: () => _bukaDialogPemeriksaanBaru(
                                  dariPendaftaran: a,
                                ),
                                icon: const Icon(
                                    Icons.medical_services_outlined,
                                    size: 15),
                                label: const Text('Periksa Pasien',
                                    style: TextStyle(fontSize: 11.5)),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _cariKunjunganCtrl,
          onChanged: (_) => setStateIfMounted(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText:
                'Cari kunjungan berdasarkan No. RM, Nama Pasien, Keluhan, Diagnosa ICD-10, atau Dokter...',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.medical_services_outlined,
                          size: 48, color: Colors.grey),
                      const SizedBox(height: 10),
                      const Text('Belum ada catatan kunjungan / pendaftaran pasien.'),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => _bukaDialogPendaftaranKunjungan(),
                            icon: const Icon(Icons.how_to_reg_outlined),
                            label: const Text('+ Pendaftaran & Cek TTV'),
                          ),
                          FilledButton.icon(
                            onPressed: () => _bukaDialogPemeriksaanBaru(),
                            icon: const Icon(Icons.medical_services_outlined),
                            label: const Text('+ Pemeriksaan Dokter Langsung'),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final k = rows[i];
                    final stKunj = _statusKunjunganEfektif(k);
                    final menungguDokter = stKunj != 'SELESAI';
                    final ttvRingkas = _ringkasTtvKunjungan(k);
                    final dxTampil =
                        '${k['diagnosaDisplay'] ?? k['diagnosaNama'] ?? ''}'
                            .trim();
                    final warnaBadgeKunj = menungguDokter
                        ? const Color(0xFF0284C7)
                        : const Color(0xFF047857);

                    final widgetInfoObat = Builder(
                      builder: (_) {
                        final daftar = k['resepList'] ?? k['resepItems'];
                        final stApotek =
                            '${k['statusApotek'] ?? ''}'.toUpperCase();
                        if (daftar is List && daftar.isNotEmpty) {
                          final ringkas = daftar
                              .whereType<Map>()
                              .map((rr) {
                                final n =
                                    '${rr['namaObat'] ?? rr['nama'] ?? ''}'
                                        .trim();
                                final qRaw = rr['qty'] ?? rr['jumlah'];
                                final qNum = (qRaw is num)
                                    ? (qRaw == qRaw.roundToDouble()
                                        ? qRaw.toInt().toString()
                                        : qRaw.toString())
                                    : '${qRaw ?? ''}'.trim();
                                final sat = '${rr['satuan'] ?? ''}'.trim();
                                final aturan =
                                    '${rr['aturanPakai'] ?? ''}'.trim();
                                if (n.isEmpty) return '';
                                final qtyTeks = [
                                  if (qNum.isNotEmpty) qNum,
                                  if (sat.isNotEmpty) sat,
                                ].join(' ');
                                return [
                                  n,
                                  if (qtyTeks.isNotEmpty) '($qtyTeks)',
                                  if (aturan.isNotEmpty) '• $aturan',
                                ].join(' ');
                              })
                              .where((x) => x.isNotEmpty)
                              .toList();
                          if (ringkas.isNotEmpty) {
                            final sudahDilayani =
                                stApotek == 'SUDAH_DILAYANI' ||
                                    stApotek == 'SUDAH_DIBERIKAN' ||
                                    stApotek == 'SELESAI';
                            return Padding(
                              padding: const EdgeInsets.only(top: 3, bottom: 2),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  const Icon(Icons.medication_outlined,
                                      size: 14, color: Color(0xFF047857)),
                                  Text(
                                    'Obat: ${ringkas.join('  |  ')}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF065F46),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: sudahDilayani
                                          ? const Color(0xFFDCFCE7)
                                          : const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      sudahDilayani
                                          ? 'Sudah Dilayani Apotek'
                                          : 'Menunggu di Apotek',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: sudahDilayani
                                            ? const Color(0xFF166534)
                                            : const Color(0xFFB45309),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }
                        }
                        return const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Text(
                            'Obat: Tanpa resep obat',
                            style:
                                TextStyle(fontSize: 11.5, color: Colors.black54),
                          ),
                        );
                      },
                    );

                    final rincianKunjungan = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${k['namaPasien'] ?? '-'}  •  ${k['unitDivisi'] ?? ''}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          menungguDokter
                              ? 'Keluhan: ${k['anamnesa'] ?? '-'}'
                              : 'Diagnosa: ${dxTampil.isEmpty ? '-' : dxTampil}',
                          style: TextStyle(
                            color: menungguDokter
                                ? const Color(0xFFB45309)
                                : const Color(0xFF047857),
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                        if (ttvRingkas.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Vital Sign: $ttvRingkas',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ],
                        widgetInfoObat,
                        Text(
                          'Dokter: ${'${k['dokterPemeriksa'] ?? ''}'.trim().isEmpty ? '(Menunggu Dokter)' : k['dokterPemeriksa']}  |  Waktu: ${k['waktuPeriksa'] ?? '-'}  |  ${_normalisasiRencanaRawat(k['rencanaRawat'])}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondaryOf(context),
                          ),
                        ),
                      ],
                    );

                    if (isMobile) {
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.cardBgOf(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: menungguDokter
                                  ? const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.5)
                                  : Colors.grey.withValues(alpha: 0.22)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: warnaBadgeKunj,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${k['noRm'] ?? '-'} • $stKunj',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                if (menungguDokter)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Ubah Keluhan & Tanda Vital (TTV)',
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 19, color: Color(0xFF0284C7)),
                                    onPressed: () =>
                                        _bukaDialogPendaftaranKunjungan(
                                      kunjunganUbah: k,
                                    ),
                                  ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Hapus Kunjungan',
                                  icon: const Icon(Icons.delete_outline,
                                      size: 19, color: Colors.red),
                                  onPressed: () => _konfirmasiHapusKunjungan(k),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            rincianKunjungan,
                            const SizedBox(height: 10),
                            if (menungguDokter)
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF047857),
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () => _bukaDialogPemeriksaanBaru(
                                  dariPendaftaran: k,
                                ),
                                icon: const Icon(
                                    Icons.medical_services_outlined,
                                    size: 16),
                                label: const Text('Periksa Pasien'),
                              )
                            else
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.tonalIcon(
                                      style: FilledButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () {
                                        setStateIfMounted(() {
                                          _kunjunganTerpilih = k;
                                          _tab.index = 1;
                                        });
                                      },
                                      icon: const Icon(
                                          Icons.folder_shared_outlined,
                                          size: 16),
                                      label: const Text('Buka EMR',
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () =>
                                          _bukaDialogTerbitkanSurat(
                                        dariKunjungan: k,
                                      ),
                                      icon: const Icon(
                                          Icons.description_outlined,
                                          size: 16),
                                      label: const Text('Surat',
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      );
                    }

                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.cardBgOf(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: menungguDokter
                                ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
                                : Colors.grey.withValues(alpha: 0.22)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: warnaBadgeKunj,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  '${k['noRm'] ?? '-'}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  stKunj,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: rincianKunjungan),
                          Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (menungguDokter) ...[
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF047857),
                                  ),
                                  onPressed: () => _bukaDialogPemeriksaanBaru(
                                    dariPendaftaran: k,
                                  ),
                                  icon: const Icon(
                                      Icons.medical_services_outlined,
                                      size: 17),
                                  label: const Text('Periksa Pasien'),
                                ),
                                IconButton(
                                  tooltip: 'Ubah Keluhan & Tanda Vital (TTV)',
                                  icon: const Icon(Icons.edit_outlined,
                                      color: Color(0xFF0284C7)),
                                  onPressed: () =>
                                      _bukaDialogPendaftaranKunjungan(
                                    kunjunganUbah: k,
                                  ),
                                ),
                              ] else ...[
                                FilledButton.tonalIcon(
                                  onPressed: () {
                                    setStateIfMounted(() {
                                      _kunjunganTerpilih = k;
                                      _tab.index = 1;
                                    });
                                  },
                                  icon: const Icon(Icons.folder_shared_outlined,
                                      size: 17),
                                  label: const Text('Buka EMR'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => _bukaDialogTerbitkanSurat(
                                    dariKunjungan: k,
                                  ),
                                  icon: const Icon(Icons.description_outlined,
                                      size: 17),
                                  label: const Text('Surat'),
                                ),
                              ],
                              IconButton(
                                tooltip: 'Hapus Kunjungan',
                                icon: const Icon(Icons.delete_outline,
                                    color: Colors.red),
                                onPressed: () => _konfirmasiHapusKunjungan(k),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// Tampilan **Official Medical Record (EMR)** hijau zamrud persis referensi Poskestren Al-Bahjah Bogor.
  Widget _tabRekamMedisDetail({bool isMobile = false}) {
    final k = _kunjunganTerpilih ??
        (_daftarKunjungan.isNotEmpty ? _daftarKunjungan.first : null);
    if (k == null) {
      return Center(
        child: FilledButton.icon(
          onPressed: () => _bukaDialogPemeriksaanBaru(),
          icon: const Icon(Icons.add),
          label: const Text('Buat Pemeriksaan Rekam Medis Baru'),
        ),
      );
    }

    final resepList = ((k['resepList'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final bannerNoRm = Container(
      width: isMobile ? double.infinity : 215,
      padding: EdgeInsets.all(isMobile ? 14 : 18),
      decoration: BoxDecoration(
        color: const Color(0xFF065F46),
        borderRadius: isMobile
            ? const BorderRadius.vertical(top: Radius.circular(13))
            : const BorderRadius.horizontal(left: Radius.circular(13)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'NOMOR REKAM MEDIS',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFA7F3D0),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF047857),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: Text(
              '${k['noRm'] ?? '-'}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () => _revisiRmDariEmr(k),
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: const Text('Revisi No. RM', style: TextStyle(fontSize: 12)),
          ),
          if (!isMobile) ...[
            const SizedBox(height: 16),
            const Icon(Icons.verified_user_outlined,
                color: Color(0xFFA7F3D0), size: 22),
            const SizedBox(height: 4),
            const Text(
              'OFFICIAL MEDICAL RECORD\nIdentitas utama rekam medis klinis pasien.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFD1FAE5),
                fontSize: 10,
              ),
            ),
          ],
        ],
      ),
    );

    final infoIdentitasPasien = Padding(
      padding: EdgeInsets.all(isMobile ? 14 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${k['namaPasien'] ?? '-'}',
            style: TextStyle(
              fontSize: isMobile ? 18 : 21,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chipBadge(
                '${k['kategoriPasien'] ?? 'SANTRI'}',
                const Color(0xFF047857),
              ),
              if ('${k['nis'] ?? ''}'.trim().isNotEmpty)
                _chipBadge(
                  'ID: ${k['nis']}',
                  Colors.blueGrey,
                ),
              if ('${k['nik'] ?? (k['pasien'] is Map ? k['pasien']['nik'] : null) ?? _cariProfilPasienLengkap(pasienId: k['pasienId'], noRm: '${k['noRm'] ?? ''}')?['nik'] ?? ''}'
                  .trim()
                  .isNotEmpty)
                _chipBadge(
                  'NIK: ${k['nik'] ?? (k['pasien'] is Map ? k['pasien']['nik'] : null) ?? _cariProfilPasienLengkap(pasienId: k['pasienId'], noRm: '${k['noRm'] ?? ''}')?['nik']}',
                  const Color(0xFF0369A1),
                ),
              if ('${k['tanggalLahir'] ?? (k['pasien'] is Map ? k['pasien']['tanggalLahir'] : null) ?? _cariProfilPasienLengkap(pasienId: k['pasienId'], noRm: '${k['noRm'] ?? ''}')?['tanggalLahir'] ?? ''}'
                  .trim()
                  .isNotEmpty)
                _chipBadge(
                  'Lahir: ${k['tanggalLahir'] ?? (k['pasien'] is Map ? k['pasien']['tanggalLahir'] : null) ?? _cariProfilPasienLengkap(pasienId: k['pasienId'], noRm: '${k['noRm'] ?? ''}')?['tanggalLahir']}',
                  const Color(0xFF6D28D9),
                ),
              if ('${k['ghurfah'] ?? ''}'.trim().isNotEmpty)
                _chipBadge(
                  '${k['ghurfah']}',
                  const Color(0xFF0284C7),
                ),
              if ('${(k['pasien'] is Map ? (k['pasien']['alergi'] ?? k['pasien']['alergiCatatan']) : k['alergi']) ?? ''}'
                      .trim()
                      .isNotEmpty &&
                  '${(k['pasien'] is Map ? (k['pasien']['alergi'] ?? k['pasien']['alergiCatatan']) : k['alergi']) ?? ''}'
                          .trim() !=
                      '-')
                _chipBadge(
                  'ALERGI: ${(k['pasien'] is Map ? (k['pasien']['alergi'] ?? k['pasien']['alergiCatatan']) : k['alergi'])}',
                  const Color(0xFFDC2626),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _kotakInfoEmr(
              'DOKTER PEMERIKSA',
              '${k['dokterPemeriksa'] ?? 'dr. Agus Arifin'}',
              Icons.person_outline),
          const SizedBox(height: 8),
          _kotakInfoEmr('WAKTU PERIKSA', '${k['waktuPeriksa'] ?? '-'}',
              Icons.access_time_outlined),
          const SizedBox(height: 8),
          _kotakInfoEmr(
              'UNIT / DIVISI',
              '${k['unitDivisi'] ?? 'Pondok Pesantren Al-Bahjah Bogor'}',
              Icons.account_balance_outlined),
          const SizedBox(height: 8),
          _kotakInfoEmr(
              'LOKASI CABANG',
              '${k['lokasiCabang'] ?? 'Poskestren Al-Bahjah Bogor'}',
              Icons.local_hospital_outlined),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      const Text('GENDER',
                          style:
                              TextStyle(fontSize: 10, color: Colors.black54)),
                      Text(
                        '${k['gender'] ?? 'L'}'.startsWith('P')
                            ? 'PEREMPUAN'
                            : 'LAKI-LAKI',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB45309)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Column(
                    children: [
                      Text('STATUS PASIEN',
                          style:
                              TextStyle(fontSize: 10, color: Colors.black54)),
                      Text(
                        'AKTIF',
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF047857)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        // Kartu Identitas Rekam Medis (Emerald Banner + White Info)
        Container(
          decoration: BoxDecoration(
            color: AppColors.cardBgOf(context),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: const Color(0xFF047857).withValues(alpha: 0.3)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: isMobile
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    bannerNoRm,
                    infoIdentitasPasien,
                  ],
                )
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      bannerNoRm,
                      Expanded(child: infoIdentitasPasien),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 14),
        // Panel Data Hasil Pemeriksaan Klinis
        Container(
          decoration: BoxDecoration(
            color: AppColors.cardBgOf(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: const Color(0xFF047857).withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: const BoxDecoration(
                  color: Color(0xFF047857),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(Icons.folder_open, color: Colors.white, size: 19),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Data Hasil Pemeriksaan Klinis',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => _revisiRmDariEmr(k),
                          icon: const Icon(Icons.edit_note, size: 16),
                          label: const Text('Revisi No. RM'),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFF59E0B),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () {
                            final riwayatPasien = _daftarKunjungan
                                .where((x) => x['noRm'] == k['noRm'])
                                .toList();
                            PoskestrenPdfHelper.cetakKartuStatusPasien(
                              context,
                              pasien: {
                                'noRm': k['noRm'],
                                'nama': k['namaPasien'],
                                'kategori': k['kategoriPasien'],
                                'nis': k['nis'],
                                'unitDivisi': k['unitDivisi'],
                                'ghurfah': k['ghurfah'],
                              },
                              riwayatKunjungan: riwayatPasien,
                            );
                          },
                          icon: const Icon(Icons.print_outlined, size: 16),
                          label: const Text('Cetak Kartu Status'),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () {
                            final riwayatPasien = _daftarKunjungan
                                .where((x) => x['noRm'] == k['noRm'])
                                .toList();
                            PoskestrenPdfHelper.eksporCsvExcel(
                              context,
                              namaFileDefault:
                                  'Kartu_EMR_${'${k['noRm']}'.replaceAll('/', '-')}.csv',
                              header: const [
                                'No. RM',
                                'Nama Pasien',
                                'Waktu Periksa',
                                'Dokter',
                                'Anamnesa (S)',
                                'Pemeriksaan Fisik (O)',
                                'Diagnosa Kemenkes (A)',
                                'Terapi (P)',
                                'Rencana Rawat',
                              ],
                              baris: riwayatPasien
                                  .map((r) => [
                                        '${r['noRm'] ?? ''}',
                                        '${r['namaPasien'] ?? ''}',
                                        '${r['waktuPeriksa'] ?? ''}',
                                        '${r['dokterPemeriksa'] ?? ''}',
                                        '${r['anamnesa'] ?? ''}',
                                        '${r['pemeriksaanFisik'] ?? ''}',
                                        '${r['diagnosaDisplay'] ?? ''}',
                                        '${r['tindakanTerapi'] ?? ''}',
                                        '${r['rencanaRawat'] ?? ''}',
                                      ])
                                  .toList(),
                            );
                          },
                          icon:
                              const Icon(Icons.table_chart_outlined, size: 16),
                          label: const Text('Export Excel Kartu'),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFDC2626),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => _konfirmasiHapusKunjungan(k),
                          icon: const Icon(Icons.delete_outline, size: 16),
                          label: const Text('Hapus Kunjungan'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '| Catatan Medis (Clinical Notes - SOAP)',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: Color(0xFF065F46),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _kotakCatatanKlinis(
                        'ANAMNESA KELUHAN (SUBJECTIVE)',
                        '${k['anamnesa'] ?? '-'}'),
                    const SizedBox(height: 8),
                    _kotakCatatanKlinis(
                        'PEMERIKSAAN FISIK & TTV (OBJECTIVE)',
                        '${k['pemeriksaanFisik'] ?? '-'}'),
                    const SizedBox(height: 8),
                    _kotakCatatanKlinis(
                      'DIAGNOSA PENYAKIT (STANDAR KEMENKES RI / ICD-10)',
                      '${k['diagnosaDisplay'] ?? k['diagnosaNama'] ?? '-'}',
                      warnaNilai: const Color(0xFF047857),
                      tebalNilai: true,
                    ),
                    const SizedBox(height: 8),
                    _kotakCatatanKlinis(
                        'TINDAKAN / TERAPI MEDIS (PLAN)',
                        '${k['tindakanTerapi'] ?? 'Tidak ada tindakan khusus'}'),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: Colors.grey.withValues(alpha: 0.18)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'RENCANA RAWAT',
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.black54),
                          ),
                          const SizedBox(height: 6),
                          _chipBadge(
                            _normalisasiRencanaRawat(k['rencanaRawat']),
                            const Color(0xFF047857),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        const Text(
                          '| Resep Obat Diberikan',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                            color: Color(0xFF065F46),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${k['statusAntreanApotek'] ?? (resepList.isEmpty ? 'Tanpa Resep' : 'Menunggu Antrean Apotek')}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFB45309),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (resepList.isEmpty)
                      const Text(
                        'Tidak ada resep obat pada kunjungan ini.',
                        style: TextStyle(color: Colors.black54),
                      )
                    else if (isMobile)
                      Column(
                        children: resepList.asMap().entries.map((e) {
                          final r = e.value;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.grey.withValues(alpha: 0.045),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: Colors.grey.withValues(alpha: 0.18)),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 11,
                                  backgroundColor: const Color(0xFF047857)
                                      .withValues(alpha: 0.14),
                                  child: Text(
                                    '${e.key + 1}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF047857),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${r['namaObat'] ?? '-'}',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Kode: ${r['kode'] ?? '-'}  •  Aturan: ${r['aturanPakai'] ?? '-'}',
                                        style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.black54),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFDCFCE7),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${r['qty'] ?? ''} ${r['satuan'] ?? ''}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF047857),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      )
                    else
                      Table(
                        border: TableBorder(
                          horizontalInside: BorderSide(
                              color: Colors.grey.withValues(alpha: 0.2)),
                        ),
                        columnWidths: const {
                          0: FixedColumnWidth(36),
                          1: FlexColumnWidth(1.4),
                          2: FlexColumnWidth(2.6),
                          3: FlexColumnWidth(1.0),
                          4: FlexColumnWidth(1.4),
                        },
                        children: [
                          const TableRow(
                            children: [
                              Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text('No',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text('Barcode / Kode',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text('Nama Obat',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text('Jumlah (Qty)',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text('Aturan Pakai',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                            ],
                          ),
                          ...resepList.asMap().entries.map((e) {
                            final r = e.value;
                            return TableRow(
                              children: [
                                Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text('${e.key + 1}')),
                                Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text('${r['kode'] ?? '-'}')),
                                Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(
                                      '${r['namaObat'] ?? '-'}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700),
                                    )),
                                Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(
                                        '${r['qty'] ?? ''} ${r['satuan'] ?? ''}')),
                                Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text('${r['aturanPakai'] ?? '-'}')),
                              ],
                            );
                          }),
                        ],
                      ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFD97706)),
                          onPressed: () => _bukaDialogTerbitkanSurat(
                            dariKunjungan: k,
                            jenisAwal: 'SKS',
                          ),
                          icon: const Icon(Icons.sick_outlined, size: 18),
                          label: Text(isMobile
                              ? 'Surat Keterangan Sakit (SKS)'
                              : 'Terbitkan Surat Keterangan Sakit'),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFDC2626)),
                          onPressed: () => _bukaDialogTerbitkanSurat(
                            dariKunjungan: k,
                            jenisAwal: 'SR',
                          ),
                          icon: const Icon(Icons.local_hospital_outlined,
                              size: 18),
                          label: Text(isMobile
                              ? 'Surat Rujukan (SOAP)'
                              : 'Terbitkan Surat Rujukan (SOAP)'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _bukaDialogTerbitkanSurat(
                            dariKunjungan: k,
                            jenisAwal: 'SIS',
                          ),
                          icon: const Icon(Icons.home_work_outlined, size: 18),
                          label: Text(isMobile
                              ? 'Surat Izin Sakit (PKS-SIS)'
                              : 'Surat Izin Sakit Kegiatan / Perpulangan (PKS-SIS)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _konfirmasiHapusKunjungan(Map<String, dynamic> k) async {
    final nama = '${k['namaPasien'] ?? '-'}';
    final noRm = '${k['noRm'] ?? '-'}';
    final diag = '${k['diagnosaDisplay'] ?? k['diagnosaNama'] ?? '-'}';
    final setuju = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Daftar Kunjungan?'),
        content: Text(
          'Yakin ingin menghapus data kunjungan pemeriksaan ini?\n\n'
          'Pasien: $nama ($noRm)\n'
          'Diagnosa: $diag',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Ya, Hapus'),
          ),
        ],
      ),
    );
    if (setuju != true || !mounted) return;

    final rawId = k['id'];
    final int? idInt =
        rawId is int ? rawId : int.tryParse('${rawId ?? ''}'.trim());
    final kodeKunjungan = '${k['kodeKunjungan'] ?? ''}'.trim();
    final kunciOutbox = 'emedik_kunjungan:${idInt ?? rawId ?? kodeKunjungan}';

    // Optimistic UI: langsung keluarkan dari daftar di layar agar respons instan 0 ms
    setStateIfMounted(() {
      _daftarKunjungan.removeWhere((item) => '${item['id']}' == '$rawId');
      if ('${_kunjunganTerpilih?['id']}' == '$rawId') {
        _kunjunganTerpilih =
            _daftarKunjungan.isNotEmpty ? _daftarKunjungan.first : null;
      }
    });

    try {
      // Bila kunjungan masih berupa draf lokal (id < 0) yang belum pernah sukses masuk ke server,
      // bersihkan juga antrean PENDING/GAGAL di outbox_master supaya badge awan merah ikut hilang bersih.
      if (idInt != null && idInt < 0) {
        final serverMapped = await CoreDb.instance.idSementaraCari(idInt);
        if (serverMapped == null) {
          final antreanLama = await CoreDb.instance.outboxMasterAktif(
            aksi: 'emedik_kunjungan_simpan',
            awalanKunci: 'emedik_kunjungan:$idInt',
          );
          for (final r in antreanLama) {
            final oid = (r['id'] as num?)?.toInt();
            if (oid != null) {
              await CoreDb.instance.outboxMasterHapus(oid);
            }
          }
          await MasterOffline.terapkanLokal(
            _kunciCache('kunjungan'),
            k,
            hapus: true,
            kunci: kunciOutbox,
          );
          await _muatSemua();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Daftar kunjungan berhasil dihapus.')),
          );
          return;
        }
      }
      if (!mounted) return;

      await prosesSimpanMaster(
        context,
        aksi: 'emedik_kunjungan_hapus',
        body: {
          if (idInt != null) 'id': idInt else if (rawId != null) 'id': rawId,
          if (kodeKunjungan.isNotEmpty) 'kode_kunjungan': kodeKunjungan,
        },
        kunci: kunciOutbox,
        cacheKey: _kunciCache('kunjungan'),
        rowLokal: k,
        hapusLokal: true,
      );
      await _muatSemua();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Daftar kunjungan berhasil dihapus.')),
      );
    } catch (e) {
      await _muatSemua();
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _revisiRmDariEmr(Map<String, dynamic> k) async {
    final pasienId = k['pasienId'];
    if (pasienId == null) return;
    final ctrl = TextEditingController(text: '${k['noRm'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revisi Nomor Rekam Medis (No. RM)'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'No. RM Baru (Format RM-YYYY-KK-xxxx)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan Revisi')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final baru = ctrl.text.trim();
    if (baru.isEmpty) return;
    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_pasien_revisi_rm',
        body: {'id': pasienId, 'no_rm_baru': baru},
        kunci: 'emedik_pasien_rm:$pasienId',
      );
      setStateIfMounted(() {
        _kunjunganTerpilih = {...k, 'noRm': baru};
      });
      await _muatSemua();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Widget _tabSuratMedisDanRujukan({bool isMobile = false}) {
    final cntSks =
        _daftarSurat.where((s) => s['jenisSurat'] == 'SKS').length;
    final cntSis = _daftarSurat
        .where((s) =>
            s['jenisSurat'] == 'SIS' || s['jenisSurat'] == 'SUI')
        .length;
    final cntSr = _daftarSurat.where((s) => s['jenisSurat'] == 'SR').length;

    final rows = _daftarSurat.where((s) {
      if (_filterJenisSurat == 'SEMUA') return true;
      final js = '${s['jenisSurat'] ?? ''}'.toUpperCase();
      if (_filterJenisSurat == 'SIS') return js == 'SIS' || js == 'SUI';
      return js == _filterJenisSurat;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text('Semua Data (${_daftarSurat.length})'),
                  selected: _filterJenisSurat == 'SEMUA',
                  onSelected: (_) =>
                      setStateIfMounted(() => _filterJenisSurat = 'SEMUA'),
                ),
                ChoiceChip(
                  label: Text('Surat Keterangan Sakit ($cntSks)'),
                  selected: _filterJenisSurat == 'SKS',
                  onSelected: (_) =>
                      setStateIfMounted(() => _filterJenisSurat = 'SKS'),
                ),
                ChoiceChip(
                  label: Text('Surat Izin Sakit ($cntSis)'),
                  selected: _filterJenisSurat == 'SIS',
                  onSelected: (_) =>
                      setStateIfMounted(() => _filterJenisSurat = 'SIS'),
                ),
                ChoiceChip(
                  label: Text('Surat Rujukan Medis ($cntSr)'),
                  selected: _filterJenisSurat == 'SR',
                  onSelected: (_) =>
                      setStateIfMounted(() => _filterJenisSurat = 'SR'),
                ),
              ],
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
              ),
              onPressed: () => _bukaDialogTerbitkanSurat(),
              icon: const Icon(Icons.add_circle_outline, size: 18),
              label: const Text('+ Terbitkan dari Rekam Medis'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: rows.isEmpty
              ? const Center(
                  child: Text('Belum ada surat medis / rujukan diterbitkan.'),
                )
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final s = rows[i];
                    final jenisRaw =
                        '${s['jenisSurat'] ?? 'SKS'}'.toUpperCase();
                    final jenis = jenisRaw == 'SUI' ? 'SIS' : jenisRaw;
                    final warna = jenis == 'SR'
                        ? const Color(0xFFDC2626)
                        : jenis == 'SIS'
                            ? const Color(0xFF0284C7)
                            : const Color(0xFFD97706);
                    final labelJenis = jenis == 'SR'
                        ? 'Surat Rujukan (PKS-SR)'
                        : jenis == 'SIS'
                            ? 'Surat Izin Sakit (PKS-SIS)'
                            : 'Surat Sakit (PKS-SKS)';

                    Future<void> hapusSuratIni() async {
                      try {
                        await prosesSimpanMaster(
                          context,
                          aksi: 'emedik_surat_hapus',
                          body: {'id': s['id']},
                          kunci: 'emedik_surat:${s['id']}',
                          cacheKey: _kunciCache('surat'),
                          rowLokal: s,
                          hapusLokal: true,
                        );
                        await _muatSemua();
                      } catch (e) {
                        if (!mounted) return;
                        snackbarGalat(context, e);
                      }
                    }

                    final infoSurat = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${s['namaPasien'] ?? '-'}  (${s['noRm'] ?? '-'})',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          jenis == 'SR'
                              ? 'Tujuan: ${s['tujuanRujukan'] ?? '-'}  |  Poli: ${s['poliTujuan'] ?? '-'}'
                              : 'Mulai: ${s['tanggalMulai'] ?? '-'} s/d ${s['tanggalSelesai'] ?? '-'} (${s['lamaHari'] ?? 0} Hari)',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          'Diagnosa: ${s['diagnosa'] ?? '-'}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF047857),
                          ),
                        ),
                      ],
                    );

                    if (isMobile) {
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.cardBgOf(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: Colors.grey.withValues(alpha: 0.22)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${s['nomorSurat'] ?? '-'}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF065F46),
                                  ),
                                ),
                                _chipBadge(labelJenis, warna),
                              ],
                            ),
                            const SizedBox(height: 6),
                            infoSurat,
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () =>
                                      PoskestrenPdfHelper.cetakSuratMedis(
                                          context, s),
                                  icon: const Icon(Icons.print_outlined,
                                      size: 16, color: Color(0xFF0284C7)),
                                  label: const Text('Cetak PDF'),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Hapus Surat',
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  onPressed: hapusSuratIni,
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }

                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.cardBgOf(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: Colors.grey.withValues(alpha: 0.22)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 175,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${s['nomorSurat'] ?? '-'}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF065F46),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _chipBadge(labelJenis, warna),
                              ],
                            ),
                          ),
                          Expanded(child: infoSurat),
                          IconButton(
                            tooltip: 'Cetak PDF Resmi',
                            icon: const Icon(Icons.print_outlined,
                                color: Color(0xFF0284C7)),
                            onPressed: () =>
                                PoskestrenPdfHelper.cetakSuratMedis(context, s),
                          ),
                          IconButton(
                            tooltip: 'Hapus Surat',
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.red),
                            onPressed: hapusSuratIni,
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _tabPerpulanganDanPengingat({bool isMobile = false}) {
    final perpulangan = _daftarKunjungan
        .where((k) =>
            k['perluPerpulangan'] == true ||
            _normalisasiRencanaRawat(k['rencanaRawat']) ==
                'Istirahat di Rumah' ||
            '${k['rencanaRawat'] ?? ''}'.toUpperCase().contains('PERPULANGAN'))
        .toList();
    final pengingat = _daftarKunjungan
        .where((k) => '${k['statusPengingat'] ?? 'BELUM'}' != 'SELESAI')
        .take(40)
        .toList();

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        AppSectionCard(
          judul:
              'Perpulangan Santri Sakit (Terintegrasi Izin Gerbang Kepondokan) — ${perpulangan.length} Santri',
          child: perpulangan.isEmpty
              ? const Text(
                  'Belum ada santri dengan status Perpulangan Sakit saat ini.')
              : Column(
                  children: perpulangan.map((k) {
                    final btnCetak = OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity:
                            isMobile ? VisualDensity.compact : null,
                      ),
                      onPressed: () => _bukaDialogTerbitkanSurat(
                        dariKunjungan: k,
                        jenisAwal: 'SIS',
                      ),
                      icon: const Icon(Icons.print_outlined, size: 16),
                      label: const Text('Cetak Surat Izin (PKS-SIS)'),
                    );
                    if (isMobile) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.home_outlined,
                                    color: Color(0xFFDC2626), size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${k['namaPasien'] ?? '-'} (${k['noRm'] ?? '-'})',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${k['unitDivisi'] ?? ''} • ${k['ghurfah'] ?? ''} • Diagnosa: ${k['diagnosaDisplay'] ?? ''}',
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.black54),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerRight,
                              child: btnCetak,
                            ),
                            const Divider(height: 12),
                          ],
                        ),
                      );
                    }
                    return ListTile(
                      leading: const Icon(Icons.home_outlined,
                          color: Color(0xFFDC2626)),
                      title: Text(
                        '${k['namaPasien'] ?? '-'} (${k['noRm'] ?? '-'})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${k['unitDivisi'] ?? ''} • ${k['ghurfah'] ?? ''} • Diagnosa: ${k['diagnosaDisplay'] ?? ''}',
                      ),
                      trailing: btnCetak,
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 14),
        AppSectionCard(
          judul:
              'Pengingat Kontrol Pasien (H+3 Pasca Periksa) — ${pengingat.length} Jadwal',
          child: pengingat.isEmpty
              ? const Text('Seluruh kontrol pasien H+3 sudah tertangani.')
              : Column(
                  children: pengingat.map((k) {
                    final btnKontrol = FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity:
                            isMobile ? VisualDensity.compact : null,
                      ),
                      onPressed: () async {
                        try {
                          await prosesSimpanMaster(
                            context,
                            aksi: 'emedik_pengingat_update',
                            body: {
                              'id': k['id'],
                              'status_pengingat': 'SELESAI',
                            },
                            kunci: 'emedik_pengingat:${k['id']}',
                          );
                          await _muatSemua();
                        } catch (e) {
                          if (!mounted) return;
                          snackbarGalat(context, e);
                        }
                      },
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Tandai Sudah Kontrol'),
                    );
                    if (isMobile) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                    Icons.notifications_active_outlined,
                                    color: Color(0xFFD97706),
                                    size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${k['namaPasien'] ?? '-'} — Kontrol H+3 (${k['tanggalKontrolH3'] ?? 'Terjadwal'})',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Diagnosa awal: ${k['diagnosaDisplay'] ?? '-'}  |  Waktu periksa: ${k['waktuPeriksa'] ?? '-'}',
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.black54),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerRight,
                              child: btnKontrol,
                            ),
                            const Divider(height: 12),
                          ],
                        ),
                      );
                    }
                    return ListTile(
                      leading: const Icon(
                          Icons.notifications_active_outlined,
                          color: Color(0xFFD97706)),
                      title: Text(
                        '${k['namaPasien'] ?? '-'} — Kontrol H+3 (${k['tanggalKontrolH3'] ?? 'Terjadwal'})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        'Diagnosa awal: ${k['diagnosaDisplay'] ?? '-'}  |  Waktu periksa: ${k['waktuPeriksa'] ?? '-'}',
                      ),
                      trailing: btnKontrol,
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  Widget _chipBadge(String teks, Color warna) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: warna.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: warna.withValues(alpha: 0.3)),
      ),
      child: Text(
        teks,
        style: TextStyle(
          color: warna,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _kotakInfoEmr(String label, String nilai, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.grey.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.withValues(alpha: 0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Icon(icon, size: 15, color: const Color(0xFF047857)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  nilai,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kotakCatatanKlinis(
    String label,
    String nilai, {
    Color? warnaNilai,
    bool tebalNilai = false,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            nilai.trim().isEmpty ? '-' : nilai,
            style: TextStyle(
              fontSize: 13.5,
              color: warnaNilai,
              fontWeight: tebalNilai ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _ObatAutocomplete extends StatefulWidget {
  final List<Map<String, dynamic>> katalog;
  final int? initialId;
  final ValueChanged<Map<String, dynamic>> onPilih;
  final ValueChanged<String>? onTeksBerubah;
  const _ObatAutocomplete({
    super.key,
    required this.katalog,
    this.initialId,
    required this.onPilih,
    this.onTeksBerubah,
  });

  @override
  State<_ObatAutocomplete> createState() => _ObatAutocompleteState();
}

class _ObatAutocompleteState extends State<_ObatAutocomplete> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ValueNotifier<bool> _tampil = ValueNotifier<bool>(false);
  Timer? _debounceServer;
  bool _sedangCariServer = false;
  List<Map<String, dynamic>> _saran = [];
  List<Map<String, dynamic>> _tambahanServer = [];

  String _label(Map<String, dynamic> o) =>
      '${o['kode'] ?? o['barcode'] ?? ''} — ${o['nama'] ?? '-'} (Stok: ${o['stok'] ?? 0})';

  List<Map<String, dynamic>> get _gabunganKatalog {
    if (_tambahanServer.isEmpty) return widget.katalog;
    final map = <String, Map<String, dynamic>>{};
    for (final o in widget.katalog) {
      map['${o['id'] ?? o['kode'] ?? o['nama']}'] = o;
    }
    for (final o in _tambahanServer) {
      map['${o['id'] ?? o['kode'] ?? o['nama']}'] = o;
    }
    return map.values.toList();
  }

  @override
  void initState() {
    super.initState();
    _saran = widget.katalog;
    for (final o in widget.katalog) {
      if ((o['id'] as num?)?.toInt() == widget.initialId) {
        _ctrl.text = _label(o);
        break;
      }
    }
    if (widget.katalog.isEmpty) {
      _cariDiServer('');
    }
  }

  @override
  void dispose() {
    _debounceServer?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    _tampil.dispose();
    super.dispose();
  }

  Future<void> _cariDiServer(String keyword) async {
    if (!mounted) return;
    setState(() => _sedangCariServer = true);
    try {
      final res = await ApiClient.instance.aksi(
        'apotik_item_cari',
        {
          if (keyword.trim().isNotEmpty) 'keyword': keyword.trim(),
          'page_size': 100,
        },
      ).timeout(const Duration(seconds: 5));
      final raw = res['data'];
      if (!mounted) return;
      if (raw is List && raw.isNotEmpty) {
        _tambahanServer = raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _terapkanFilterLokal(_ctrl.text);
      }
    } catch (_) {
      // Tetap aman saat offline penuh.
    } finally {
      if (mounted) setState(() => _sedangCariServer = false);
    }
  }

  void _terapkanFilterLokal(String q) {
    final k = q.trim().toLowerCase();
    final sumber = _gabunganKatalog;
    if (k.isEmpty) {
      _saran = sumber;
    } else {
      _saran = sumber
          .where((o) =>
              '${o['kode'] ?? ''} ${o['barcode'] ?? ''} ${o['nama'] ?? ''} ${o['kandungan'] ?? ''}'
                  .toLowerCase()
                  .contains(k))
          .toList();
    }
    _tampil.value = _saran.isNotEmpty;
    if (mounted) setState(() {});
  }

  void _filter(String q) {
    widget.onTeksBerubah?.call(q);
    _terapkanFilterLokal(q);
    if (_saran.isEmpty || _gabunganKatalog.isEmpty) {
      _debounceServer?.cancel();
      _debounceServer = Timer(
        const Duration(milliseconds: 220),
        () => _cariDiServer(q),
      );
    }
  }

  void _pilih(Map<String, dynamic> o) {
    _ctrl.text = _label(o);
    _tampil.value = false;
    widget.onTeksBerubah?.call('${o['nama'] ?? ''}');
    widget.onPilih(o);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _ctrl,
          focusNode: _focus,
          decoration: InputDecoration(
            labelText: 'Ketik Nama / Kode Obat Formularium Apotek',
            hintText: 'Contoh: paracetamol, ibuprofen, cetirizine...',
            isDense: true,
            border: const OutlineInputBorder(),
            suffixIcon: _sedangCariServer
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: 'Cari Obat di Formularium Apotek',
                    icon: const Icon(Icons.search, size: 18),
                    onPressed: () {
                      _focus.requestFocus();
                      _terapkanFilterLokal(_ctrl.text);
                      if (_saran.isEmpty) {
                        _cariDiServer(_ctrl.text);
                      } else {
                        _tampil.value = true;
                      }
                    },
                  ),
          ),
          onChanged: _filter,
          onTap: () {
            if (_gabunganKatalog.isEmpty) {
              _cariDiServer(_ctrl.text);
            } else {
              _terapkanFilterLokal(_ctrl.text);
              _tampil.value = _saran.isNotEmpty;
            }
          },
          onSubmitted: (_) {
            if (_saran.isNotEmpty) _pilih(_saran.first);
          },
        ),
        ValueListenableBuilder<bool>(
          valueListenable: _tampil,
          builder: (context, tampil, _) {
            if (!tampil || _saran.isEmpty) return const SizedBox.shrink();
            final terbatas = _saran.length > 8 ? 8 : _saran.length;
            return Container(
              margin: const EdgeInsets.only(top: 2),
              constraints: const BoxConstraints(maxHeight: 190),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                border: Border.all(color: const Color(0xFF047857)),
                borderRadius: BorderRadius.circular(6),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: terbatas,
                itemBuilder: (ctx, i) {
                  final o = _saran[i];
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.medication_outlined,
                        size: 17, color: Color(0xFF047857)),
                    title: Text(
                      _label(o),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    onTap: () => _pilih(o),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }
}
