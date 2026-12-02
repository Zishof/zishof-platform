import 'package:flutter/material.dart';
import '../../api_client.dart';
import '../../sesi.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_components.dart';
import '../../widgets/safe_state.dart';
import '../../widgets/jejak_galat.dart';
import '../../services/sinkronisasi_tabel_service.dart';

/// Tab "Sinkronisasi Sivitas" (padanan `sinkron_siswa_mahasiswa.jsp`)
/// -- bulk-buat/perbarui AnggotaKoperasi dari data master sivitas yg
/// sudah ada, difilter tahun angkatan/masuk (+ opsional fakultas/jurusan
/// atau yayasan/sekolah). Gerbang `Sesi.instance.bolehKelola` (admin/
/// supervisor) -- SUDAH SAMA PERSIS dgn `LokasiKantinUtil.bolehKelola` versi
/// JSP, tak perlu flag baru.
class AnggotaTabSinkronisasi extends StatefulWidget {
  const AnggotaTabSinkronisasi({super.key, this.onSinkronSelesai});

  final VoidCallback? onSinkronSelesai;

  @override
  State<AnggotaTabSinkronisasi> createState() => _AnggotaTabSinkronisasiState();
}

class _AnggotaTabSinkronisasiState extends State<AnggotaTabSinkronisasi>
    with JejakGalat {
  bool _modeMahasiswa = true;
  bool _memuatReferensi = true;
  bool _menjalankan = false;
  String? _pesanError;
  Map<String, dynamic>? _hasilTerakhir;

  List<Map<String, dynamic>> _koperasi = [];
  List<Map<String, dynamic>> _fakultas = [];
  List<Map<String, dynamic>> _jurusan = [];
  List<Map<String, dynamic>> _yayasan = [];
  List<Map<String, dynamic>> _sekolah = [];

  int? _koperasiId;
  int? _fakultasId;
  int? _jurusanId;
  int? _yayasanId;
  int? _sekolahId;

  /// Secara bawaan bernilai `true` agar satu klik **"Sinkronkan Semua"** atau
  /// **"Jalankan Sinkronisasi"** menyertakan **SELURUH tahun masuk / angkatan**
  /// lintas pondok pesantren, sekolah, dan perguruan tinggi (termasuk santri
  /// Tahfidz, Tafaqquh, SMA/SMP/SD yang masuk di tahun-tahun sebelumnya).
  bool _semuaTahun = true;

  final _tahunController =
      TextEditingController(text: '${DateTime.now().year}');

  // "Singkronkan Semua" -- satu tombol menjalankan kelima sumber sekaligus
  // (Siswa, Mahasiswa, Dosen, Guru, Pegawai), reuse Koperasi/Tahun yg sama
  // dgn form lanjutan di bawah. Dosen/Guru/Pegawai TIDAK butuh tahun (bukan
  // kohort per-angkatan) -- lihat JavaDoc `KantinHelper.sinkronDosen/Guru/
  // Pegawai` server: kandidat Pegawai SUDAH mengecualikan baris yg tertaut
  // ke Dosen ATAU Guru, jadi pegawai yg sebenarnya dosen/guru tidak pernah
  // dobel-hitung lewat jalur Pegawai umum.
  static const _sumberSemua = [
    ('sinkron_siswa', 'Siswa', true),
    ('sinkron_mahasiswa', 'Mahasiswa', true),
    ('sinkron_dosen', 'Dosen', false),
    ('sinkron_guru', 'Guru', false),
    ('sinkron_pegawai', 'Pegawai', false),
  ];
  bool _menjalankanSemua = false;
  String? _labelProgresSemua;
  String? _pesanErrorSemua;
  List<Map<String, dynamic>>? _hasilSemua;
  int? _jumlahCacheOffline;
  String? _galatCacheOffline;

  Future<void> _jalankanSemua() async {
    final int? tahun = _semuaTahun
        ? null
        : int.tryParse(_tahunController.text.trim());
    if (!_semuaTahun && tahun == null) {
      setStateIfMounted(() => _pesanErrorSemua =
          'Isi Tahun Angkatan/Masuk yang valid, atau aktifkan "Semua Tahun Masuk / Angkatan".');
      return;
    }
    setStateIfMounted(() {
      _menjalankanSemua = true;
      _pesanErrorSemua = null;
      _hasilSemua = null;
      _jumlahCacheOffline = null;
      _galatCacheOffline = null;
    });
    final hasilPerSumber = <Map<String, dynamic>>[];
    for (final s in _sumberSemua) {
      if (!mounted) return;
      setStateIfMounted(
          () => _labelProgresSemua = 'Menyingkronkan Data ${s.$2}...');
      try {
        final hasil = await ApiClient.instance.aksi(s.$1, {
          if (_koperasiId != null) 'koperasi_id': _koperasiId,
          if (s.$3 && _semuaTahun) 'semua_tahun': true,
          if (s.$3 && !_semuaTahun && tahun != null) 'tahun': tahun,
        });
        hasilPerSumber.add({
          'label': s.$2,
          'total': hasil['total'] ?? 0,
          'berhasil': hasil['berhasil'] ?? 0,
          'gagal': hasil['gagal'] ?? 0,
          'description': '${hasil['description'] ?? ''}'.trim(),
          'dilewatiDosenGuru': hasil['dilewatiDosenGuru'] ?? 0,
          'dilewatiTidakAktif': hasil['dilewatiTidakAktif'] ?? 0,
          'rincianUnit': hasil['rincianUnit'] is Map
              ? Map<String, dynamic>.from(hasil['rincianUnit'] as Map)
              : const <String, dynamic>{},
          // Id pegawai yang gagal (server membatasi 5). Log galat server
          // dikunci `idPegawai=<id>`, jadi daftar inilah yang membuat perintah
          // "buka Log Error untuk baris yang gagal" bisa dijalankan.
          'contohGagal': hasil['contohGagal'] ?? const [],
        });
      } catch (e) {
        hasilPerSumber.add({
          'label': s.$2,
          'total': 0,
          'berhasil': 0,
          'gagal': 0,
          'error': e.toString(),
        });
      }
    }
    int? jumlahCache;
    String? galatCache;
    try {
      jumlahCache = await SinkronisasiTabelService.instance.sinkronkanAnggota();
    } catch (e) {
      galatCache = terapkanGalat(e);
    }
    setStateIfMounted(() {
      _menjalankanSemua = false;
      _labelProgresSemua = null;
      _hasilSemua = hasilPerSumber;
      _jumlahCacheOffline = jumlahCache;
      _galatCacheOffline = galatCache;
    });
    if (jumlahCache != null) widget.onSinkronSelesai?.call();
  }

  @override
  void initState() {
    super.initState();
    _muatReferensiAwal();
  }

  @override
  void dispose() {
    _tahunController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _ambilReferensi(String tipe,
      {int? indukId}) async {
    final hasil = await ApiClient.instance.aksi('sinkron_referensi',
        {'tipe': tipe, if (indukId != null) 'induk_id': indukId});
    return ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
  }

  Future<void> _muatReferensiAwal() async {
    setStateIfMounted(() => _memuatReferensi = true);
    try {
      final hasil = await Future.wait([
        _ambilReferensi('koperasi'),
        _ambilReferensi('fakultas'),
        _ambilReferensi('yayasan'),
      ]);
      if (mounted) {
        setStateIfMounted(() {
          _koperasi = hasil[0];
          // Instalasi satu-institusi umumnya hanya memiliki satu koperasi.
          // Pilih otomatis agar tombol "Sinkronkan Semua" langsung siap dan
          // pengguna tidak mengira dropdown kosong/terlewat dipilih.
          if (_koperasi.isNotEmpty && _koperasiId == null) {
            _koperasiId = (_koperasi.first['id'] as num?)?.toInt();
          }
          _pesanErrorSemua = null;
          _fakultas = hasil[1];
          _yayasan = hasil[2];
        });
      }
    } catch (e) {
      if (mounted) setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuatReferensi = false);
    }
  }

  Future<void> _saatFakultasBerubah(int? id) async {
    setStateIfMounted(() {
      _fakultasId = id;
      _jurusanId = null;
      _jurusan = [];
    });
    if (id == null) return;
    try {
      final data = await _ambilReferensi('jurusan', indukId: id);
      if (mounted) setStateIfMounted(() => _jurusan = data);
    } catch (_) {}
  }

  Future<void> _saatYayasanBerubah(int? id) async {
    setStateIfMounted(() {
      _yayasanId = id;
      _sekolahId = null;
      _sekolah = [];
    });
    if (id == null) return;
    try {
      final data = await _ambilReferensi('sekolah', indukId: id);
      if (mounted) setStateIfMounted(() => _sekolah = data);
    } catch (_) {}
  }

  Future<void> _jalankan() async {
    final int? tahun = _semuaTahun
        ? null
        : int.tryParse(_tahunController.text.trim());
    if (!_semuaTahun && tahun == null) {
      setStateIfMounted(() => _pesanError =
          'Isi Tahun Angkatan/Masuk yang valid, atau aktifkan "Semua Tahun Masuk / Angkatan".');
      return;
    }
    setStateIfMounted(() {
      _menjalankan = true;
      _pesanError = null;
      _hasilTerakhir = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi(
        _modeMahasiswa ? 'sinkron_mahasiswa' : 'sinkron_siswa',
        {
          if (_koperasiId != null) 'koperasi_id': _koperasiId,
          if (_semuaTahun) 'semua_tahun': true,
          if (!_semuaTahun && tahun != null) 'tahun': tahun,
          if (_modeMahasiswa) 'fakultas_id': _fakultasId,
          if (_modeMahasiswa) 'jurusan_id': _jurusanId,
          if (!_modeMahasiswa) 'yayasan_id': _yayasanId,
          if (!_modeMahasiswa) 'sekolah_id': _sekolahId,
        },
      );
      try {
        await SinkronisasiTabelService.instance.sinkronkanAnggota();
        widget.onSinkronSelesai?.call();
      } catch (_) {}
      if (mounted) setStateIfMounted(() => _hasilTerakhir = hasil);
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menjalankan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Sesi.instance.bolehKelola && !Sesi.instance.bolehEntryTopup) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline,
                  size: 48, color: AppColors.textSecondaryOf(context)),
              const SizedBox(height: 12),
              const Text(
                  'Hanya admin/manager, supervisor toko, atau petugas berhak Topup yang dapat menjalankan sinkronisasi.',
                  textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    if (_memuatReferensi) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        AppSectionCard(
          judul: 'Sinkronkan Semua Data Sivitas',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Langkah 1: pilih Koperasi lalu buat/perbarui Anggota Koperasi dari 5 sumber: Siswa, Mahasiswa, Dosen, Guru, dan Pegawai. User ID bukan syarat. Pegawai harus aktif; pegawai yang tertaut sebagai dosen/guru diproses lewat jalur Dosen/Guru agar tidak duplikat. Pegawai maupun Guru tanpa NIP/kode tetap didukung secara otomatis menggunakan kode member unik.',
                style:
                    TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 8),
              Text(
                'Langkah 2: setelah berhasil, kembali ke tab Data Member Baru lalu tekan Unduh Offline agar member server masuk ke cache perangkat.',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary),
              ),
              const SizedBox(height: 16),
              if (_koperasi.isNotEmpty) ...[
                DropdownButtonFormField<int?>(
                  value: _koperasiId,
                  decoration: AppFormStyle.fieldDecoration(context,
                      labelText: 'Koperasi'),
                  items: _koperasi
                      .map((k) => DropdownMenuItem<int?>(
                          value: k['id'] as int, child: Text('${k['nama']}')))
                      .toList(),
                  onChanged: (v) => setStateIfMounted(() => _koperasiId = v),
                ),
                const SizedBox(height: 12),
              ],
              AppFormSwitchTile(
                title:
                    'Sinkronkan Semua Tahun Masuk / Angkatan (Direkomendasikan)',
                subtitle:
                    'Menyertakan seluruh santri/siswa aktif lintas pondok pesantren & sekolah serta seluruh angkatan mahasiswa tanpa terkunci 1 tahun saja.',
                value: _semuaTahun,
                onChanged: (v) => setStateIfMounted(() => _semuaTahun = v),
              ),
              if (!_semuaTahun) ...[
                const SizedBox(height: 12),
                AppFormTextField(
                  label: 'Tahun Angkatan/Masuk (khusus Siswa & Mahasiswa)',
                  controller: _tahunController,
                  keyboardType: TextInputType.number,
                ),
              ],
              const SizedBox(height: 16),
              if (_pesanErrorSemua != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.08),
                    border: Border.all(
                        color: AppColors.danger.withValues(alpha: 0.35)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: AppColors.danger),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(_pesanErrorSemua!,
                            style: const TextStyle(color: AppColors.danger)),
                      ),
                      if (_koperasi.isEmpty)
                        TextButton.icon(
                          onPressed: _muatReferensiAwal,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Muat Ulang Referensi'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _menjalankanSemua ? null : _jalankanSemua,
                  icon: _menjalankanSemua
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.sync_alt),
                  label: Text(_menjalankanSemua
                      ? (_labelProgresSemua ?? 'Menjalankan...')
                      : 'Sinkronkan Semua'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              if (_hasilSemua != null) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: AppKpiCard(
                        icon: Icons.groups_outlined,
                        warna: AppColors.primary,
                        nilai:
                            '${_hasilSemua!.fold<int>(0, (a, b) => a + (b['total'] as int))}',
                        label: 'Total Kandidat',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppKpiCard(
                        icon: Icons.check_circle_outline,
                        warna: AppColors.success,
                        nilai:
                            '${_hasilSemua!.fold<int>(0, (a, b) => a + (b['berhasil'] as int))}',
                        label: 'Berhasil',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppKpiCard(
                        icon: Icons.error_outline,
                        warna: AppColors.danger,
                        nilai:
                            '${_hasilSemua!.fold<int>(0, (a, b) => a + (b['gagal'] as int))}',
                        label: 'Gagal',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: (_galatCacheOffline == null
                            ? AppColors.success
                            : AppColors.danger)
                        .withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _galatCacheOffline == null
                        ? '${_jumlahCacheOffline ?? 0} member server sudah diunduh ke cache offline perangkat.'
                        : 'Member server selesai diproses, tetapi cache lokal belum dapat diperbarui: $_galatCacheOffline',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: _galatCacheOffline == null
                          ? AppColors.success
                          : AppColors.danger,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ..._hasilSemua!.map((r) {
                  final error = r['error'] as String?;
                  final description = '${r['description'] ?? ''}'.trim();
                  final dilewatiDosenGuru =
                      (r['dilewatiDosenGuru'] as num?)?.toInt() ?? 0;
                  final dilewatiTidakAktif =
                      (r['dilewatiTidakAktif'] as num?)?.toInt() ?? 0;
                  final jumlahGagal = (r['gagal'] as num?)?.toInt() ?? 0;
                  final idGagal = ((r['contohGagal'] as List?) ?? const [])
                      .map((e) => e is Map ? e['pegawaiId'] : null)
                      .where((id) => id != null)
                      .map((id) => '$id')
                      .toList();
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.pageBgOf(context),
                      border: Border.all(color: AppColors.borderOf(context)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                            flex: 2,
                            child: Text('${r['label']}',
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600)),
                          ),
                          if (error != null)
                            Expanded(
                              flex: 4,
                              child: Text('Gagal: $error',
                                  style: const TextStyle(
                                      fontSize: 11.5, color: AppColors.danger)),
                            )
                          else ...[
                            Expanded(
                              child: Text('Total ${r['total']}',
                                  style: const TextStyle(fontSize: 12)),
                            ),
                            Expanded(
                              child: Text('Berhasil ${r['berhasil']}',
                                  style: const TextStyle(
                                      fontSize: 12, color: AppColors.success)),
                            ),
                            Expanded(
                              child: Text('Gagal ${r['gagal']}',
                                  style: const TextStyle(
                                      fontSize: 12, color: AppColors.danger)),
                            ),
                          ],
                        ]),
                        if (error == null && description.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(description,
                              style: const TextStyle(fontSize: 11.5)),
                        ],
                        if (error == null &&
                            r['rincianUnit'] is Map &&
                            (r['rincianUnit'] as Map).isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: (r['rincianUnit'] as Map)
                                .entries
                                .map((e) => Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary
                                            .withValues(alpha: 0.08),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '${e.key}: ${e.value}',
                                        style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.primary),
                                      ),
                                    ))
                                .toList(),
                          ),
                        ],
                        if (error == null &&
                            (dilewatiDosenGuru > 0 ||
                                dilewatiTidakAktif > 0)) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Tidak masuk jalur Pegawai umum: '
                            '$dilewatiDosenGuru diproses lewat Dosen/Guru; '
                            '$dilewatiTidakAktif berstatus nonaktif.',
                            style: const TextStyle(
                                fontSize: 11, color: AppColors.textSecondary),
                          ),
                        ],
                        if (error == null && idGagal.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          SelectableText(
                            'Id pegawai yang gagal: ${idGagal.join(', ')}'
                            '${jumlahGagal > idGagal.length ? ' (${idGagal.length} pertama dari $jumlahGagal)' : ''}'
                            ' -- cocokkan dengan idPegawai di Log Error.',
                            style: const TextStyle(
                                fontSize: 11, color: AppColors.danger),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Sinkronisasi Lanjutan (per sumber, dengan filter)',
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondaryOf(context)),
          ),
        ),
        const SizedBox(height: 8),
        AppSectionCard(
          judul: 'Sinkronisasi Siswa/Mahasiswa ke Anggota Koperasi',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Buat/perbarui data member secara massal dari data master Mahasiswa/Siswa yang sudah ada. Anggota yang sudah ada akan disegarkan (nama/kontak) -- aman dijalankan berulang.',
                style:
                    TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                      value: true,
                      label: Text('Mahasiswa'),
                      icon: Icon(Icons.school_outlined)),
                  ButtonSegment(
                      value: false,
                      label: Text('Siswa'),
                      icon: Icon(Icons.backpack_outlined)),
                ],
                selected: {_modeMahasiswa},
                onSelectionChanged: (v) =>
                    setStateIfMounted(() => _modeMahasiswa = v.first),
              ),
              const SizedBox(height: 16),
              if (_koperasi.isNotEmpty) ...[
                DropdownButtonFormField<int?>(
                  value: _koperasiId,
                  decoration: AppFormStyle.fieldDecoration(context,
                      labelText: 'Koperasi'),
                  items: _koperasi
                      .map((k) => DropdownMenuItem<int?>(
                          value: k['id'] as int, child: Text('${k['nama']}')))
                      .toList(),
                  onChanged: (v) => setStateIfMounted(() => _koperasiId = v),
                ),
                const SizedBox(height: 12),
              ],
              AppFormSwitchTile(
                title: 'Semua Tahun Masuk / Angkatan',
                value: _semuaTahun,
                onChanged: (v) => setStateIfMounted(() => _semuaTahun = v),
              ),
              const SizedBox(height: 12),
              if (!_semuaTahun) ...[
                AppFormTextField(
                  label: _modeMahasiswa ? 'Tahun Angkatan *' : 'Tahun Masuk *',
                  controller: _tahunController,
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),
              ],
              if (_modeMahasiswa) ...[
                DropdownButtonFormField<int?>(
                  value: _fakultasId,
                  decoration: AppFormStyle.fieldDecoration(context,
                      labelText: 'Fakultas (opsional, filter kandidat)'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('-- Semua Fakultas --')),
                    ..._fakultas.map((f) => DropdownMenuItem<int?>(
                        value: f['id'] as int, child: Text('${f['nama']}'))),
                  ],
                  onChanged: _saatFakultasBerubah,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  value: _jurusanId,
                  decoration: AppFormStyle.fieldDecoration(context,
                      labelText: 'Jurusan (opsional)'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('-- Semua Jurusan --')),
                    ..._jurusan.map((j) => DropdownMenuItem<int?>(
                        value: j['id'] as int, child: Text('${j['nama']}'))),
                  ],
                  onChanged: (v) => setStateIfMounted(() => _jurusanId = v),
                ),
              ] else ...[
                DropdownButtonFormField<int?>(
                  value: _yayasanId,
                  decoration: AppFormStyle.fieldDecoration(context,
                      labelText: 'Yayasan (opsional, filter kandidat)'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('-- Semua Yayasan --')),
                    ..._yayasan.map((y) => DropdownMenuItem<int?>(
                        value: y['id'] as int, child: Text('${y['nama']}'))),
                  ],
                  onChanged: _saatYayasanBerubah,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  value: _sekolahId,
                  decoration: AppFormStyle.fieldDecoration(context,
                      labelText: 'Sekolah (opsional)'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('-- Semua Sekolah --')),
                    ..._sekolah.map((s) => DropdownMenuItem<int?>(
                        value: s['id'] as int, child: Text('${s['nama']}'))),
                  ],
                  onChanged: (v) => setStateIfMounted(() => _sekolahId = v),
                ),
              ],
              const SizedBox(height: 16),
              if (_pesanError != null) ...[
                Text(_pesanError!,
                    style: const TextStyle(color: AppColors.danger)),
                AppDetailGalatOpsional(detail: detailUntuk(_pesanError)),
                const SizedBox(height: 8),
              ],
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _menjalankan ? null : _jalankan,
                  icon: _menjalankan
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.sync),
                  label: Text(_menjalankan
                      ? 'Menjalankan...'
                      : 'Jalankan Sinkronisasi'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_hasilTerakhir != null) ...[
          const SizedBox(height: 12),
          AppSectionCard(
            judul: 'Hasil Sinkronisasi Terakhir',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: AppKpiCard(
                        icon: Icons.groups_outlined,
                        warna: AppColors.primary,
                        nilai: '${_hasilTerakhir!['total'] ?? 0}',
                        label: 'Total Kandidat',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppKpiCard(
                        icon: Icons.check_circle_outline,
                        warna: AppColors.success,
                        nilai: '${_hasilTerakhir!['berhasil'] ?? 0}',
                        label: 'Berhasil',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppKpiCard(
                        icon: Icons.error_outline,
                        warna: AppColors.danger,
                        nilai: '${_hasilTerakhir!['gagal'] ?? 0}',
                        label: 'Gagal',
                      ),
                    ),
                  ],
                ),
                if (_hasilTerakhir!['rincianUnit'] is Map &&
                    (_hasilTerakhir!['rincianUnit'] as Map).isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: (_hasilTerakhir!['rincianUnit'] as Map)
                        .entries
                        .map((e) => Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppColors.primary.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${e.key}: ${e.value}',
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary),
                              ),
                            ))
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
