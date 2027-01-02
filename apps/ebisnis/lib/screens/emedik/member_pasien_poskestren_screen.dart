import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_variant.dart';
import '../../services/master_offline.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/indikator_sinkron_master.dart';
import '../../widgets/jejak_galat.dart';
import '../../widgets/proses_simpan_master.dart';
import '../../widgets/safe_state.dart';
import 'dialog_scan_finger_poskestren.dart';
import 'pelayanan_emr_poskestren_screen.dart';
import 'poskestren_pdf_helper.dart';

/// Layar **Manajemen Member & Pendaftaran Pasien Poskestren (`emedik_pendaftaran`)**.
///
/// Fitur utama:
/// 1. **Standardisasi Nomor Rekam Medis (No. RM) 4 Klasifikasi**:
///    - `RM-YYYY-01-xxxx` : Santri Jenjang SMP / SMPIQu
///    - `RM-YYYY-02-xxxx` : Santri Jenjang SMA / SMAIQu
///    - `RM-YYYY-03-xxxx` : Pejuang (Asatidz, Guru & Staf)
///    - `RM-YYYY-04-xxxx` : Pasien Umum / Warga Luar
/// 2. **3 Tab Kategori Member**:
///    - `Data Santri (SMP/SMA)`
///    - `Data Pejuang (Staf)`
///    - `Member Umum`
/// 3. **Bebas Konflik NIS / No. RM Duplikat**:
///    - Sinkron otomatis dari `sekolah.siswa` (+ Ghurfah Kepondokan) & `public.pegawai`.
///    - Pendaftaran baru melakukan *smart upsert* sehingga tidak pernah gagal dengan
///      `"The NIS field must contain a unique value"` atau `"No. RM sudah digunakan"`.
/// 4. **Revisi No. RM Atomik**, **Cetak Kartu Status PDF**, **Export Excel/CSV**,
///    serta tombol 1-klik **Periksa / Buka EMR**.
/// 5. **100% Local-First**: pembacaan via `MasterOffline.daftarCacheDulu` dan mutasi via
///    `prosesSimpanMaster` + `IndikatorSinkronMaster`.
class MemberPasienPoskestrenScreen extends StatefulWidget {
  final int tabAwal;
  const MemberPasienPoskestrenScreen({super.key, this.tabAwal = 0});

  @override
  State<MemberPasienPoskestrenScreen> createState() =>
      _MemberPasienPoskestrenScreenState();
}

class _MemberPasienPoskestrenScreenState
    extends State<MemberPasienPoskestrenScreen>
    with SingleTickerProviderStateMixin, JejakGalat {
  late final TabController _tab;
  final TextEditingController _cariCtrl = TextEditingController();
  Timer? _debounce;

  bool _memuat = true;
  bool _dariCache = false;
  bool _infoStandarRmTerbukaMobile = false;
  String? _error;
  List<Map<String, dynamic>> _semuaPasien = [];

  static const _kategoriTab = <String>['SANTRI', 'PEJUANG', 'UMUM'];

  String get _cacheKey =>
      'master:emedik_pasien:${AppVariant.storageNamespace}:'
      'tenant-${Sesi.instance.tenantId ?? 0}';

  @override
  void initState() {
    super.initState();
    _tab = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.tabAwal.clamp(0, 2),
    );
    _tab.addListener(() {
      if (!_tab.indexIsChanging && mounted) setState(() {});
    });
    _muat();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cariCtrl.dispose();
    _tab.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      if (_semuaPasien.isEmpty) _memuat = true;
      _error = null;
    });
    try {
      await MasterOffline.daftarCacheDulu(
        'emedik_pasien_list',
        const {'page_size': 5000},
        _cacheKey,
        kolomKunci: 'id',
        responsLengkap: true,
        onData: (hasil) {
          final raw = hasil['data'];
          final list = <Map<String, dynamic>>[];
          if (raw is List) {
            for (final e in raw) {
              if (e is Map) list.add(Map<String, dynamic>.from(e));
            }
          }
          setStateIfMounted(() {
            _semuaPasien = list;
            _dariCache = hasil['dariServer'] != true;
            _memuat = false;
          });
        },
      );
    } catch (e) {
      setStateIfMounted(() {
        _memuat = false;
        if (_semuaPasien.isEmpty) _error = terapkanGalat(e);
      });
    }
  }

  List<Map<String, dynamic>> _daftarTersaring(String kategori) {
    final q = _cariCtrl.text.trim().toLowerCase();
    return _semuaPasien.where((p) {
      final kat = '${p['kategori'] ?? 'SANTRI'}'.trim().toUpperCase();
      final cocokKat = kategori == 'SANTRI'
          ? (kat.contains('SANTRI') || kat == 'SMP' || kat == 'SMA')
          : kategori == 'PEJUANG'
              ? (kat.contains('PEJUANG') ||
                  kat.contains('PEGAWAI') ||
                  kat.contains('STAF') ||
                  kat.contains('GURU'))
              : (kat == 'UMUM' ||
                  (!kat.contains('SANTRI') && !kat.contains('PEJUANG')));
      if (!cocokKat) return false;
      if (q.isEmpty) return true;
      final gabungan = [
        p['noRm'],
        p['nama'],
        p['nis'],
        p['nik'],
        p['kodeBordir'],
        p['unitDivisi'],
        p['ghurfah'],
        p['namaWali'],
        p['hpWali'],
      ].map((e) => '${e ?? ''}'.toLowerCase()).join(' ');
      return gabungan.contains(q);
    }).toList();
  }

  Future<void> _scanFingerDanPeriksa() async {
    final pasien = await DialogScanFingerPoskestren.tampilkan(context);
    if (pasien == null || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PelayananEmrPoskestrenScreen(pasienAwal: pasien),
      ),
    );
  }

  Future<void> _sinkronMasterSantriPejuang() async {
    try {
      final res = await prosesSimpanMaster(
        context,
        aksi: 'emedik_pasien_sinkron_master',
        body: const {},
        kunci: 'emedik_sinkron_master',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${res['message'] ?? 'Sinkronisasi data Santri, Ghurfah & Pejuang berhasil.'}',
          ),
        ),
      );
      await _muat();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _bukaDialogTambahAtauUbah({Map<String, dynamic>? pasien}) async {
    final modeUbah = pasien != null;
    final katAwal = modeUbah
        ? '${pasien['kategori'] ?? 'SANTRI'}'.toUpperCase()
        : _kategoriTab[_tab.index];

    String kategori = katAwal.contains('PEJUANG')
        ? 'PEJUANG'
        : (katAwal.contains('UMUM') ? 'UMUM' : 'SANTRI');
    String jenjang = '${pasien?['jenjang'] ?? 'SMP'}'.toUpperCase().contains('SMA')
        ? 'SMA'
        : 'SMP';
    String gender = '${pasien?['gender'] ?? 'L'}'.toUpperCase().startsWith('P')
        ? 'P'
        : 'L';

    final noRmCtrl = TextEditingController(text: '${pasien?['noRm'] ?? ''}');
    final nisCtrl = TextEditingController(text: '${pasien?['nis'] ?? ''}');
    final nikCtrl = TextEditingController(text: '${pasien?['nik'] ?? ''}');
    final namaCtrl = TextEditingController(text: '${pasien?['nama'] ?? ''}');
    final tglLahirCtrl = TextEditingController(
      text: '${pasien?['tanggalLahir'] ?? '2012-01-01'}',
    );
    final unitCtrl = TextEditingController(
      text: '${pasien?['unitDivisi'] ?? (kategori == 'SANTRI' ? 'SMPIQu Al-Bahjah Bogor' : kategori == 'PEJUANG' ? 'Poskestren / Pondok Formal' : 'Warga Umum')}',
    );
    final ghurfahCtrl = TextEditingController(
      text: '${pasien?['ghurfah'] ?? ''}',
    );
    final waliCtrl = TextEditingController(
      text: '${pasien?['namaWali'] ?? ''}',
    );
    final hpWaliCtrl = TextEditingController(
      text: '${pasien?['hpWali'] ?? ''}',
    );
    final alamatCtrl = TextEditingController(
      text: '${pasien?['alamat'] ?? ''}',
    );
    final alergiCtrl = TextEditingController(
      text: '${pasien?['alergi'] ?? ''}',
    );

    final simpan = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final isMobileModal = MediaQuery.sizeOf(ctx).width < 600;
          final fieldKategori = DropdownButtonFormField<String>(
            value: kategori,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Kategori Member *',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(
                value: 'SANTRI',
                child: Text('Santri (SMP / SMA)'),
              ),
              DropdownMenuItem(
                value: 'PEJUANG',
                child: Text('Pejuang (Asatidz, Guru & Staf)'),
              ),
              DropdownMenuItem(
                value: 'UMUM',
                child: Text('Pasien Umum / Warga Luar'),
              ),
            ],
            onChanged: (v) {
              if (v == null) return;
              setModal(() {
                kategori = v;
                if (!modeUbah) {
                  if (v == 'SANTRI') {
                    unitCtrl.text = jenjang == 'SMA'
                        ? 'SMAIQu Al-Bahjah Bogor'
                        : 'SMPIQu Al-Bahjah Bogor';
                  } else if (v == 'PEJUANG') {
                    unitCtrl.text = 'Pejuang Al-Bahjah Bogor';
                  } else {
                    unitCtrl.text = 'Pasien Umum / Warga Luar';
                  }
                }
              });
            },
          );
          final fieldJenjang = DropdownButtonFormField<String>(
            value: jenjang,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Jenjang (Kode RM)',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'SMP', child: Text('SMP (01)')),
              DropdownMenuItem(value: 'SMA', child: Text('SMA (02)')),
            ],
            onChanged: (v) {
              if (v == null) return;
              setModal(() {
                jenjang = v;
                unitCtrl.text = v == 'SMA'
                    ? 'SMAIQu Al-Bahjah Bogor'
                    : 'SMPIQu Al-Bahjah Bogor';
              });
            },
          );
          final fieldNis = TextField(
            controller: nisCtrl,
            decoration: InputDecoration(
              labelText: kategori == 'SANTRI'
                  ? 'Nomor Induk Santri (NIS)'
                  : kategori == 'PEJUANG'
                      ? 'NIP / Kode Pejuang'
                      : 'Kode Member (Opsional)',
              helperText:
                  'Bila sudah terdaftar akan otomatis disinkronkan tanpa error duplikat',
              helperMaxLines: 2,
              border: const OutlineInputBorder(),
            ),
          );
          final fieldNoRm = TextField(
            controller: noRmCtrl,
            decoration: const InputDecoration(
              labelText: 'Nomor Rekam Medis (No. RM)',
              hintText: 'Kosongkan = Otomatis Standar RM-YYYY-KK-xxxx',
              border: OutlineInputBorder(),
            ),
          );
          final fieldNama = TextField(
            controller: namaCtrl,
            decoration: const InputDecoration(
              labelText: 'Nama Lengkap Pasien *',
              border: OutlineInputBorder(),
            ),
          );
          final fieldNik = TextField(
            controller: nikCtrl,
            decoration: const InputDecoration(
              labelText: 'NIK KTP / KK',
              border: OutlineInputBorder(),
            ),
          );
          final fieldGender = DropdownButtonFormField<String>(
            value: gender,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Jenis Kelamin *',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(
                value: 'L',
                child: Text('Laki-laki (Ikhwan)'),
              ),
              DropdownMenuItem(
                value: 'P',
                child: Text('Perempuan (Akhwat)'),
              ),
            ],
            onChanged: (v) {
              if (v != null) setModal(() => gender = v);
            },
          );
          final fieldTglLahir = TextField(
            controller: tglLahirCtrl,
            decoration: const InputDecoration(
              labelText: 'Tanggal Lahir (YYYY-MM-DD)',
              hintText: '2012-05-29',
              border: OutlineInputBorder(),
            ),
          );
          final fieldUnit = TextField(
            controller: unitCtrl,
            decoration: const InputDecoration(
              labelText: 'Unit Pendidikan / Divisi *',
              border: OutlineInputBorder(),
            ),
          );
          final fieldGhurfah = TextField(
            controller: ghurfahCtrl,
            decoration: const InputDecoration(
              labelText: 'Kamar / Ghurfah',
              hintText: 'Mis. Ghurfah Sunan Ampel',
              border: OutlineInputBorder(),
            ),
          );
          final fieldWali = TextField(
            controller: waliCtrl,
            decoration: const InputDecoration(
              labelText: 'Nama Lengkap Wali / Penanggung Jawab',
              border: OutlineInputBorder(),
            ),
          );
          final fieldHpWali = TextField(
            controller: hpWaliCtrl,
            decoration: const InputDecoration(
              labelText: 'No. HP / WA Wali / Pasien',
              border: OutlineInputBorder(),
            ),
          );

          Widget pasanganResponsif(Widget kiri, Widget kanan,
              {int flexKiri = 1, int flexKanan = 1}) {
            if (isMobileModal) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  kiri,
                  const SizedBox(height: 10),
                  kanan,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: flexKiri, child: kiri),
                const SizedBox(width: 12),
                Expanded(flex: flexKanan, child: kanan),
              ],
            );
          }

          return AlertDialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: isMobileModal ? 12 : 40,
              vertical: 16,
            ),
            title: Text(
              modeUbah
                  ? 'Ubah Data Pasien Poskestren'
                  : 'Pendaftaran Member / Pasien Baru',
            ),
            content: SizedBox(
              width: 640,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (kategori == 'SANTRI')
                      isMobileModal
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                fieldKategori,
                                const SizedBox(height: 10),
                                fieldJenjang,
                              ],
                            )
                          : Row(
                              children: [
                                Expanded(child: fieldKategori),
                                const SizedBox(width: 12),
                                SizedBox(width: 170, child: fieldJenjang),
                              ],
                            )
                    else
                      fieldKategori,
                    const SizedBox(height: 12),
                    pasanganResponsif(fieldNis, fieldNoRm),
                    const SizedBox(height: 12),
                    pasanganResponsif(fieldNama, fieldNik,
                        flexKiri: 2, flexKanan: 1),
                    const SizedBox(height: 12),
                    pasanganResponsif(fieldGender, fieldTglLahir),
                    const SizedBox(height: 12),
                    pasanganResponsif(fieldUnit, fieldGhurfah),
                    const SizedBox(height: 12),
                    pasanganResponsif(fieldWali, fieldHpWali),
                    const SizedBox(height: 12),
                    TextField(
                      controller: alamatCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Alamat Lengkap / Asal',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: alergiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Riwayat Alergi Obat / Makanan (Bila Ada)',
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
                  if (namaCtrl.text.trim().isEmpty) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(
                          content: Text('Nama lengkap pasien wajib diisi.')),
                    );
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                icon: const Icon(Icons.save_outlined),
                label: const Text('Simpan Pasien'),
              ),
            ],
          );
        },
      ),
    );

    if (simpan != true || !mounted) return;

    final idPasien =
        (pasien?['id'] as num?)?.toInt() ?? MasterOffline.idSementaraBaru();
    final body = <String, dynamic>{
      if (pasien?['id'] != null) 'id': pasien!['id'],
      'kategori': kategori,
      'jenjang': jenjang,
      'no_rm': noRmCtrl.text.trim(),
      'nis': nisCtrl.text.trim(),
      'nik': nikCtrl.text.trim(),
      'nama': namaCtrl.text.trim(),
      'gender': gender,
      'tanggal_lahir': tglLahirCtrl.text.trim(),
      'unit_divisi': unitCtrl.text.trim(),
      'ghurfah': ghurfahCtrl.text.trim(),
      'nama_wali': waliCtrl.text.trim(),
      'hp_wali': hpWaliCtrl.text.trim(),
      'alamat': alamatCtrl.text.trim(),
      'alergi': alergiCtrl.text.trim(),
    };
    final rowLokal = <String, dynamic>{
      ...?pasien,
      'id': idPasien,
      'kategori': kategori,
      'jenjang': jenjang,
      'noRm': noRmCtrl.text.trim().isEmpty
          ? 'RM-${DateTime.now().year}-${kategori == 'SANTRI' ? (jenjang == 'SMA' ? '02' : '01') : (kategori == 'PEJUANG' ? '03' : '04')}-AUTO'
          : noRmCtrl.text.trim(),
      'nis': nisCtrl.text.trim(),
      'nik': nikCtrl.text.trim(),
      'nama': namaCtrl.text.trim(),
      'gender': gender,
      'tanggalLahir': tglLahirCtrl.text.trim(),
      'unitDivisi': unitCtrl.text.trim(),
      'ghurfah': ghurfahCtrl.text.trim(),
      'namaWali': waliCtrl.text.trim(),
      'hpWali': hpWaliCtrl.text.trim(),
      'alamat': alamatCtrl.text.trim(),
      'alergi': alergiCtrl.text.trim(),
      'aktif': true,
    };

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_pasien_simpan',
        body: body,
        kunci: 'emedik_pasien:$idPasien',
        cacheKey: _cacheKey,
        rowLokal: rowLokal,
        idLokal: idPasien < 0 ? idPasien : null,
        entitas: 'emedik_pasien',
      );
      await _muat();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _bukaDialogRevisiNoRm(Map<String, dynamic> pasien) async {
    final noRmLama = '${pasien['noRm'] ?? ''}'.trim();
    final ctrl = TextEditingController(text: noRmLama);
    final alasanCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(ctx).width < 600 ? 12 : 40,
          vertical: 16,
        ),
        title: const Text('Revisi Nomor Rekam Medis (No. RM)'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pasien: ${pasien['nama'] ?? '-'}\nNo. RM Saat Ini: $noRmLama',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Format Standar Poskestren:\n'
                  '• RM-YYYY-01-xxxx : Santri SMP / SMPIQu\n'
                  '• RM-YYYY-02-xxxx : Santri SMA / SMAIQu\n'
                  '• RM-YYYY-03-xxxx : Pejuang (Asatidz/Guru/Staf)\n'
                  '• RM-YYYY-04-xxxx : Pasien Umum / Warga Luar',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  decoration: const InputDecoration(
                    labelText: 'Nomor Rekam Medis Baru *',
                    hintText: 'Mis. RM-2026-01-0042',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: alasanCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Penyesuaian (Opsional)',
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
              child: const Text('Batal')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.edit_note),
            label: const Text('Simpan Revisi No. RM'),
          ),
        ],
      ),
    );

    if (ok != true || !mounted) return;
    final baru = ctrl.text.trim();
    if (baru.isEmpty || baru == noRmLama) return;

    try {
      await prosesSimpanMaster(
        context,
        aksi: 'emedik_pasien_revisi_rm',
        body: {
          'id': pasien['id'],
          'no_rm_baru': baru,
          'alasan': alasanCtrl.text.trim(),
        },
        kunci: 'emedik_pasien_rm:${pasien['id']}',
        cacheKey: _cacheKey,
        rowLokal: {...pasien, 'noRm': baru},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'No. RM berhasil direvisi menjadi $baru dan diselaraskan ke seluruh riwayat medis.')),
      );
      await _muat();
    } catch (e) {
      if (!mounted) return;
      snackbarGalat(context, e);
    }
  }

  Future<void> _eksporDaftarAktif() async {
    final kat = _kategoriTab[_tab.index];
    final rows = _daftarTersaring(kat);
    await PoskestrenPdfHelper.eksporCsvExcel(
      context,
      namaFileDefault: 'Data_Pasien_Poskestren_$kat.csv',
      header: const [
        'No. RM',
        'Kategori',
        'NIS / NIP',
        'NIK (KTP / KK)',
        'Nama Lengkap',
        'Gender',
        'Tanggal Lahir',
        'Unit / Divisi',
        'Ghurfah / Kamar',
        'Nama Wali',
        'No. HP Wali',
      ],
      baris: rows
          .map((p) => [
                '${p['noRm'] ?? ''}',
                '${p['kategori'] ?? ''}',
                '${p['nis'] ?? ''}',
                '${p['nik'] ?? ''}',
                '${p['nama'] ?? ''}',
                '${p['gender'] ?? ''}',
                '${p['tanggalLahir'] ?? ''}',
                '${p['unitDivisi'] ?? ''}',
                '${p['ghurfah'] ?? ''}',
                '${p['namaWali'] ?? ''}',
                '${p['hpWali'] ?? ''}',
              ])
          .toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final santriCount = _daftarTersaring('SANTRI').length;
    final pejuangCount = _daftarTersaring('PEJUANG').length;
    final umumCount = _daftarTersaring('UMUM').length;

    return AppShell(
      menuAktif: MenuEBisnis.pendaftaranPoskestren,
      judul: 'Manajemen Member & Pasien Poskestren',
      subjudul:
          'Standardisasi Nomor Rekam Medis (No. RM) Santri SMP/SMA, Pejuang & Pasien Umum',
      scrollable: false,
      actionsAppBar: [
        const IndikatorSinkronMaster(),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Muat Ulang',
          onPressed: _muat,
        ),
      ],
      aksiHeader: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const IndikatorSinkronMaster(),
          FilledButton.tonalIcon(
            onPressed: _scanFingerDanPeriksa,
            icon: const Icon(Icons.fingerprint, size: 18),
            label: const Text('Berobat via Fingerprint'),
          ),
          OutlinedButton.icon(
            onPressed: _sinkronMasterSantriPejuang,
            icon: const Icon(Icons.sync_outlined, size: 18),
            label: const Text('Sinkron Santri & Pejuang'),
          ),
          OutlinedButton.icon(
            onPressed: _eksporDaftarAktif,
            icon: const Icon(Icons.table_view_outlined, size: 18),
            label: const Text('Export Excel'),
          ),
          FilledButton.icon(
            onPressed: () => _bukaDialogTambahAtauUbah(),
            icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
            label: const Text('+ Tambah Member / Pasien'),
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
                if (isMobile) const SizedBox(height: 4),
                _kartuStandarNoRm(context, isMobile: isMobile),
                const SizedBox(height: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _cariCtrl,
                            onChanged: (_) {
                              _debounce?.cancel();
                              _debounce = Timer(
                                const Duration(milliseconds: 180),
                                () => setStateIfMounted(() {}),
                              );
                            },
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search),
                              hintText: isMobile
                                  ? 'Cari No. RM, Nama, NIS, NIK, Ghurfah...'
                                  : 'Cari No. RM, Nama Santri/Pejuang, NIS, NIK Santri (16 digit), Tanggal Lahir, Ghurfah, atau Wali...',
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              suffixIcon: _cariCtrl.text.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: const Icon(Icons.clear),
                                      onPressed: () {
                                        _cariCtrl.clear();
                                        setStateIfMounted(() {});
                                      },
                                    ),
                            ),
                          ),
                        ),
                        if (_dariCache && !isMobile) ...[
                          const SizedBox(width: 10),
                          Chip(
                            avatar: const Icon(Icons.offline_pin_outlined,
                                size: 16),
                            label: const Text('Data Lokal Tersimpan'),
                            backgroundColor:
                                AppColors.latarLembut(AppColors.warning),
                          ),
                        ],
                      ],
                    ),
                    if (_dariCache && isMobile) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Chip(
                          visualDensity: VisualDensity.compact,
                          avatar:
                              const Icon(Icons.offline_pin_outlined, size: 15),
                          label: const Text('Data Lokal Tersimpan',
                              style: TextStyle(fontSize: 11.5)),
                          backgroundColor:
                              AppColors.latarLembut(AppColors.warning),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                TabBar(
                  controller: _tab,
                  isScrollable: isMobile,
                  tabAlignment: isMobile ? TabAlignment.start : null,
                  labelColor: AppColors.primary,
                  tabs: [
                    Tab(text: 'Data Santri (SMP/SMA) ($santriCount)'),
                    Tab(text: 'Data Pejuang / Staf ($pejuangCount)'),
                    Tab(text: 'Member Umum ($umumCount)'),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: _memuat
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null && _semuaPasien.isEmpty
                          ? Center(child: Text(_error!))
                          : TabBarView(
                              controller: _tab,
                              children: [
                                _bangunDaftar('SANTRI', isMobile: isMobile),
                                _bangunDaftar('PEJUANG', isMobile: isMobile),
                                _bangunDaftar('UMUM', isMobile: isMobile),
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

  Widget _kartuStandarNoRm(BuildContext context, {bool isMobile = false}) {
    Widget badgeRm(String pola, String ket, Color warna) {
      return Container(
        padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 8 : 10, vertical: isMobile ? 6 : 7),
        decoration: BoxDecoration(
          color: AppColors.cardBgOf(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: warna.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: warna,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                pola,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                ket,
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    final daftarBadge = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        badgeRm('RM-YYYY-01-xxxx', 'Santri SMP / SMPIQu',
            const Color(0xFF047857)),
        badgeRm('RM-YYYY-02-xxxx', 'Santri SMA / SMAIQu',
            const Color(0xFF0284C7)),
        badgeRm('RM-YYYY-03-xxxx', 'Pejuang (Asatidz, Guru & Staf)',
            const Color(0xFF7C3AED)),
        badgeRm('RM-YYYY-04-xxxx', 'Pasien Umum / Warga Luar',
            const Color(0xFFEA580C)),
      ],
    );

    if (isMobile) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(10),
          border:
              Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setStateIfMounted(
              () => _infoStandarRmTerbukaMobile = !_infoStandarRmTerbukaMobile),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.info_outline,
                        size: 16, color: Color(0xFFB45309)),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'Standar No. RM (01 SMP • 02 SMA • 03 Pejuang • 04 Umum)',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                    Icon(
                      _infoStandarRmTerbukaMobile
                          ? Icons.expand_less
                          : Icons.expand_more,
                      size: 18,
                      color: const Color(0xFFB45309),
                    ),
                  ],
                ),
                if (_infoStandarRmTerbukaMobile) ...[
                  const SizedBox(height: 8),
                  daftarBadge,
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.info_outline, size: 17, color: Color(0xFFB45309)),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Informasi Standarisasi Penomoran No. Rekam Medis (EMR) Poskestren Al-Bahjah:',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          daftarBadge,
        ],
      ),
    );
  }

  Widget _bangunDaftar(String kategori, {bool isMobile = false}) {
    final rows = _daftarTersaring(kategori);
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.assignment_ind_outlined,
                  size: 46, color: Colors.grey),
              const SizedBox(height: 10),
              Text(
                'Belum ada data pasien pada kategori $kategori.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _sinkronMasterSantriPejuang,
                icon: const Icon(Icons.sync),
                label: const Text('Sinkronkan Otomatis dari Data Santri & Pejuang'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: rows.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final p = rows[i];
        final noRm = '${p['noRm'] ?? '-'}';
        final nama = '${p['nama'] ?? '-'}';
        final nis = '${p['nis'] ?? ''}'.trim();
        final nik = '${p['nik'] ?? ''}'.trim();
        final tglLahir = '${p['tanggalLahir'] ?? ''}'.trim();
        final unit = '${p['unitDivisi'] ?? '-'}';
        final ghurfah = '${p['ghurfah'] ?? ''}'.trim();
        final wali = '${p['namaWali'] ?? ''}'.trim();
        final hpWali = '${p['hpWali'] ?? ''}'.trim();
        final warnaKat = kategori == 'SANTRI'
            ? const Color(0xFF047857)
            : kategori == 'PEJUANG'
                ? const Color(0xFF7C3AED)
                : const Color(0xFFEA580C);

        final popupAksi = PopupMenuButton<String>(
          tooltip: 'Aksi Pasien',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          onSelected: (aksi) {
            if (aksi == 'ubah') {
              _bukaDialogTambahAtauUbah(pasien: p);
            } else if (aksi == 'revisi_rm') {
              _bukaDialogRevisiNoRm(p);
            } else if (aksi == 'cetak_kartu') {
              PoskestrenPdfHelper.cetakKartuStatusPasien(
                context,
                pasien: p,
              );
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'revisi_rm',
              child: ListTile(
                dense: true,
                leading: Icon(Icons.pin_outlined),
                title: Text('Revisi No. RM'),
              ),
            ),
            PopupMenuItem(
              value: 'cetak_kartu',
              child: ListTile(
                dense: true,
                leading: Icon(Icons.picture_as_pdf_outlined),
                title: Text('Cetak Kartu Status (PDF)'),
              ),
            ),
            PopupMenuItem(
              value: 'ubah',
              child: ListTile(
                dense: true,
                leading: Icon(Icons.edit_outlined),
                title: Text('Ubah Data Pasien'),
              ),
            ),
          ],
        );

        final lencanaIdentitas = Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!isMobile)
              Text(
                nama,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            if (nis.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  'ID: $nis',
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: (nik.isNotEmpty ? const Color(0xFF0284C7) : Colors.grey)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(5),
              ),
              child: SelectableText(
                'NIK: ${nik.isEmpty ? '-' : nik}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color:
                      nik.isNotEmpty ? const Color(0xFF0369A1) : Colors.black54,
                ),
              ),
            ),
            if (tglLahir.isNotEmpty && tglLahir != '-')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF7C3AED).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  'Tgl Lahir: $tglLahir',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF6D28D9),
                  ),
                ),
              ),
          ],
        );

        final infoUnitGhurfah = Text(
          [
            unit,
            if (ghurfah.isNotEmpty) 'Ghurfah: $ghurfah',
            if (wali.isNotEmpty || hpWali.isNotEmpty)
              'Wali: $wali ${hpWali.isNotEmpty ? "($hpWali)" : ""}',
          ].join('  •  '),
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondaryOf(context),
          ),
        );

        if (isMobile) {
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.cardBgOf(context),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.withValues(alpha: 0.22)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: warnaKat.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                              color: warnaKat.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                noRm,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  color: warnaKat,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: warnaKat,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                kategori,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    popupAksi,
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  nama,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 5),
                lencanaIdentitas,
                const SizedBox(height: 5),
                infoUnitGhurfah,
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PelayananEmrPoskestrenScreen(
                              pasienAwal: p,
                              modePendaftaranAwal: true,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.how_to_reg_outlined, size: 15),
                      label: const Text('Daftarkan TTV',
                          style: TextStyle(fontSize: 11.5)),
                    ),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PelayananEmrPoskestrenScreen(
                              pasienAwal: p,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.medical_information_outlined,
                          size: 15),
                      label: const Text('Periksa / EMR',
                          style: TextStyle(fontSize: 11.5)),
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
            border: Border.all(color: Colors.grey.withValues(alpha: 0.22)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: warnaKat.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: warnaKat.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      noRm,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: warnaKat,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      kategori,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: warnaKat,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    lencanaIdentitas,
                    const SizedBox(height: 3),
                    infoUnitGhurfah,
                  ],
                ),
              ),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PelayananEmrPoskestrenScreen(
                            pasienAwal: p,
                            modePendaftaranAwal: true,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.how_to_reg_outlined, size: 17),
                    label: const Text('Daftarkan TTV'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PelayananEmrPoskestrenScreen(
                            pasienAwal: p,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.medical_information_outlined,
                        size: 17),
                    label: const Text('Periksa / EMR'),
                  ),
                  popupAksi,
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
