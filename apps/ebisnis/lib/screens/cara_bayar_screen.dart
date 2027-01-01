import 'package:flutter/material.dart';
import '../models.dart';
import '../services/master_offline.dart';
import '../widgets/indikator_baris_sinkron.dart';
import '../sesi.dart';
import '../widgets/app_shell.dart';
import '../widgets/app_components.dart';
import '../widgets/pemilih_akun.dart';
import '../widgets/indikator_sinkron_master.dart';
import '../widgets/kilau_perubahan.dart';
import '../widgets/proses_simpan_master.dart';
import '../widgets/riwayat_data_dialog.dart';
import '../theme/app_colors.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/aksi_baris_menu.dart';

/// Layar "Cara Pembayaran" (padanan `cara_bayar/index.jsp`) -- CRUD penuh
/// metode pembayaran koperasi, termasuk toggle "Memotong Deposit" dan
/// "Masukkan sebagai Piutang Customer". BEDA dari `CaraBayar` read-only
/// (dropdown picker checkout, lib/models.dart) -- layar admin ini baru
/// dibangun di sini krn sebelumnya Desktop/Android TIDAK punya CRUD-nya sama
/// sekali (hanya JSP), padahal grid Hak Akses Pedagang sudah lama menyediakan
/// kunci CRUD "pembayaran" tanpa ada layar yang memakainya.
class CaraBayarScreen extends StatefulWidget {
  const CaraBayarScreen({super.key});
  @override
  State<CaraBayarScreen> createState() => _CaraBayarScreenState();
}

class _CaraBayarScreenState extends State<CaraBayarScreen> with JejakGalat {
  static const _pageSize = 15;
  static const _cacheKey = 'master:cara_bayar_v2';
  bool _memuat = true;
  String? _error;
  List<Map<String, dynamic>> _daftar = [];
  List<Map<String, dynamic>> _kanalPembayaranList = [];
  List<Map<String, dynamic>> _tokoList = [];
  Map<int, String> _petaAkunLabel = {};
  int _halaman = 1;
  int _total = 0;
  String _kataKunci = '';
  // Diff dari emisi server daftarCacheDulu -- menggerakkan kilau baris +
  // banner "pembaruan dari server" (termasuk perubahan kasir lain).
  Set<String> _idBaru = {};
  Set<String> _idBerubah = {};
  int _jumlahHapus = 0;
  int _versiPerubahan = 0;

  @override
  void initState() {
    super.initState();
    _muatPetaAkun();
    _muatDaftar();
  }

  /// Memuat peta ID akun -> "kode - nama" sebagai jaring pengaman (fallback)
  /// pada kolom Akun tabel Cara Pembayaran jika baris dari cache lokal atau
  /// setelah penyimpanan optimistis hanya menyimpan `akunId` tanpa `akunLabel`.
  Future<void> _muatPetaAkun() async {
    try {
      final hasil = await MasterOffline.daftarDenganCache(
          'akun_list', {'limit': 5000}, 'master:akun_list');
      final data =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      final peta = <int, String>{};
      for (final a in data) {
        final id = (a['id'] as num?)?.toInt();
        if (id == null || id <= 0) continue;
        final kode = '${a['kode'] ?? ''}'.trim();
        final nama = '${a['nama'] ?? ''}'.trim();
        final label = [kode, nama].where((s) => s.isNotEmpty).join(' - ');
        if (label.isNotEmpty) peta[id] = label;
      }
      if (mounted && peta.isNotEmpty) {
        setStateIfMounted(() => _petaAkunLabel = peta);
      }
    } catch (_) {}
  }

  /// Menyelesaikan teks tampilan kolom "Akun" untuk satu metode pembayaran.
  String _resolusiLabelAkun(Map<String, dynamic> c) {
    final langsung = '${c['akunLabel'] ?? ''}'.trim();
    if (langsung.isNotEmpty) return langsung;
    final kode = '${c['akunKode'] ?? ''}'.trim();
    final nama = '${c['akunNama'] ?? ''}'.trim();
    if (kode.isNotEmpty || nama.isNotEmpty) {
      return [kode, nama].where((s) => s.isNotEmpty).join(' - ');
    }
    final akunId = (c['akunId'] as num?)?.toInt() ??
        (c['akun'] as num?)?.toInt() ??
        int.tryParse('${c['akunId'] ?? c['akun'] ?? ''}');
    if (akunId != null && akunId > 0) {
      final dariPeta = _petaAkunLabel[akunId];
      if (dariPeta != null && dariPeta.isNotEmpty) return dariPeta;
    }
    return '-';
  }

  Future<void> _muatDaftar() async {
    setStateIfMounted(() {
      _memuat = true;
      _error = null;
    });
    try {
      // Baca LOKAL DULU: snapshot cache langsung tampil, lalu hasil server
      // menyusul dgn diff baru/berubah/terhapus utk animasi (daftarCacheDulu).
      await MasterOffline.daftarCacheDulu(
          'cara_bayar_list_admin',
          {
            'keyword': _kataKunci.isEmpty ? null : _kataKunci,
            'page': _halaman,
            'page_size': _pageSize,
          },
          _cacheKey, onData: (hasil) {
        if (!mounted) return;
        final data =
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
        final dariServer = hasil['dariServer'] == true;
        final kanalList = ((hasil['kanalPembayaranList'] as List?) ?? []).cast<Map<String, dynamic>>();
        final tokoList = ((hasil['tokoList'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        data.sort((a, b) => (a['nama'] ?? '').toString().toLowerCase().compareTo((b['nama'] ?? '').toString().toLowerCase()));
        setStateIfMounted(() {
          _daftar = data;
          if (kanalList.isNotEmpty) _kanalPembayaranList = kanalList;
          if (tokoList.isNotEmpty) _tokoList = tokoList;
          _total = dariServer
              ? (hasil['total'] as num?)?.toInt() ?? data.length
              : data.length;
          _idBaru = dariServer
              ? Set<String>.from(hasil['idBaru'] as Set? ?? const <String>{})
              : {};
          _idBerubah = dariServer
              ? Set<String>.from(hasil['idBerubah'] as Set? ?? const <String>{})
              : {};
          _jumlahHapus = dariServer ? (hasil['jumlahHapus'] as int? ?? 0) : 0;
          if (dariServer &&
              (_idBaru.isNotEmpty ||
                  _idBerubah.isNotEmpty ||
                  _jumlahHapus > 0)) {
            _versiPerubahan++;
          }
          _memuat = false;
        });
      });
    } catch (e) {
      if (mounted) setStateIfMounted(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _cariUlang(String v) async {
    setStateIfMounted(() {
      _kataKunci = v;
      _halaman = 1;
    });
    await _muatDaftar();
  }

  Future<void> _pindahHalaman(int h) async {
    setStateIfMounted(() => _halaman = h);
    await _muatDaftar();
  }

  Future<void> _bukaForm({Map<String, dynamic>? cara}) async {
    final tersimpan = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FormCaraBayar(
        cara: cara,
        kanalPembayaranList: _kanalPembayaranList,
        tokoList: _tokoList,
      ),
    );
    if (tersimpan == true) await _muatDaftar();
  }

  Future<void> _hapus(Map<String, dynamic> cara) async {
    final konfirmasi = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Hapus Metode Pembayaran?'),
        content: Text(
            'Metode "${cara['nama']}" akan dihapus. Kalau sudah pernah dipakai transaksi, penghapusan akan ditolak -- nonaktifkan saja sebagai gantinya.'),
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
    if (konfirmasi != true || !mounted) return;
    try {
      // Alur "lokal dulu" ber-indikator animasi (prosesSimpanMaster):
      // antre -> coba kirim -> tutup dialog (offline pun langsung lanjut).
      await prosesSimpanMaster(
        context,
        aksi: 'cara_bayar_hapus',
        body: {'id': cara['id']},
        kunci: 'cara_bayar:${cara['id']}',
        cacheKey: _cacheKey,
        rowLokal: {'id': cara['id']},
        hapusLokal: true,
      );
      final idHapus = (cara['id'] as num?)?.toInt();
      if (idHapus != null) {
        Sesi.instance.caraBayar = Sesi.instance.caraBayar
            .where((x) => x.id != idHapus)
            .toList();
      }
      Sesi.instance.revisiCaraBayar.value++;
      await _muatDaftar();
    } catch (e) {
      if (mounted) {
        snackbarGalat(context, e);
      }
    }
  }

  void _bukaPelunasanPiutang() {
    bukaMenuEBisnis(context, MenuEBisnis.piutangPelanggan);
  }

  int get _totalHalaman => (_total / _pageSize).ceil().clamp(1, 999999);

  @override
  Widget build(BuildContext context) {
    return AppShell(
      menuAktif: MenuEBisnis.caraBayar,
      judul: 'Cara Pembayaran',
      subjudul: 'Kelola metode pembayaran koperasi/kantin',
      scrollable: false,
      actionsAppBar: [
        const IndikatorSinkronMaster(),
        IconButton(
          icon: const Icon(Icons.payments_outlined),
          tooltip: 'Pelunasan Piutang Pelanggan',
          onPressed: _bukaPelunasanPiutang,
        ),
        IconButton(icon: const Icon(Icons.refresh), onPressed: _muatDaftar)
      ],
      aksiHeader: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton.icon(
            onPressed: _bukaPelunasanPiutang,
            icon: const Icon(Icons.payments_outlined, size: 18),
            label: const Text('Pelunasan Piutang'),
          ),
          const SizedBox(width: 8),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _muatDaftar),
        ],
      ),
      body: _memuat
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 48, color: Colors.red),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        AppDetailGalatOpsional(detail: detailUntuk(_error)),
                        const SizedBox(height: 16),
                        ElevatedButton(
                            onPressed: _muatDaftar,
                            child: const Text('Coba Lagi')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _muatDaftar,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: AppSearchField(
                              hintText: 'Cari kode/nama metode...',
                              debounce: const Duration(milliseconds: 450),
                              onChanged: _cariUlang,
                            ),
                          ),
                          if (Sesi.instance.bolehKelola) ...[
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () => _bukaForm(),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Tambah Metode'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      BannerPerubahanServer(
                        key: ValueKey('perubahan:$_versiPerubahan'),
                        baru: _idBaru.length,
                        berubah: _idBerubah.length,
                        dihapus: _jumlahHapus,
                      ),
                      AppDataTable(
                        minWidth: 860,
                        emptyText: 'Belum ada metode pembayaran.',
                        columns: [
                          const AppTableColumn('Kode', flex: 1),
                          const AppTableColumn('Nama', flex: 2),
                          const AppTableColumn('Akun', flex: 2),
                          const AppTableColumn('Potong Saldo',
                              flex: 1, align: TextAlign.center),
                          const AppTableColumn('Piutang Customer',
                              flex: 1, align: TextAlign.center),
                          const AppTableColumn('Wajib PIC',
                              flex: 1, align: TextAlign.center),
                          const AppTableColumn('Kembalian',
                              flex: 1, align: TextAlign.center),
                          const AppTableColumn('Cakupan Toko',
                              flex: 2, align: TextAlign.center),
                          const AppTableColumn('Status',
                              flex: 1, align: TextAlign.center),
                          AppTableColumn('Aksi',
                              width: 64, align: TextAlign.center),
                        ],
                        rows: _daftar.map((c) {
                          final aktif = c['aktif'] == true;
                          final memotong = c['memotongDeposit'] == true;
                          final hutang = c['masukSebagaiHutang'] == true;
                          final kembalian = c['adaKembalian'] == true;
                          // Nilai EFEKTIF dari server: aturan yang benar-benar
                          // berlaku, bukan hanya yang disetel admin. Tanda bintang
                          // menandai yang masih ikut bawaan, supaya admin dapat
                          // membedakan "belum pernah disetel" dari "sengaja mati".
                          final wajibMember =
                              c['wajibPilihMemberEfektif'] == true;
                          final wajibDisetel = c['wajibPilihMember'] != null;
                          return AppTableRowData(
                            onTap: Sesi.instance.bolehKelola
                                ? () => _bukaForm(cara: c)
                                : null,
                            cells: [
                              AppTableCell(
                                flex: 1,
                                child: SelTeksDenganSinkron(
                                  kunci: kunciBarisMaster('cara_bayar', c),
                                  teks: '${c['kode'] ?? '-'}',
                                ),
                              ),
                              AppTableCell(
                                flex: 2,
                                child: KilauBaris(
                                  kunci: '${c['id'] ?? c['_kunci'] ?? ''}',
                                  idBaru: _idBaru,
                                  idBerubah: _idBerubah,
                                  child: Text('${c['nama'] ?? ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5)),
                                ),
                              ),
                              // Sel kolom "Akun" (Perbaikan Error 1: wajib sejajar
                              // dengan AppTableColumn('Akun', flex: 2) agar kode dan nama
                              // akun yang sudah dipetakan tampil pada kolom Akun).
                              AppTableCell.text(
                                _resolusiLabelAkun(c),
                                flex: 2,
                              ),
                              AppTableCell(
                                flex: 1,
                                align: TextAlign.center,
                                child: StatusPill(
                                  label: memotong ? 'Ya' : 'Tidak',
                                  warna: memotong
                                      ? AppColors.warning
                                      : AppColors.textSecondary,
                                ),
                              ),
                              AppTableCell(
                                flex: 1,
                                align: TextAlign.center,
                                child: StatusPill(
                                  label: hutang ? 'Ya' : 'Tidak',
                                  warna: hutang
                                      ? AppColors.danger
                                      : AppColors.textSecondary,
                                ),
                              ),
                              AppTableCell(
                                flex: 1,
                                align: TextAlign.center,
                                child: StatusPill(
                                  label: (wajibMember ? 'Ya' : 'Tidak') +
                                      (wajibDisetel ? '' : ' *'),
                                  warna: wajibMember
                                      ? AppColors.warning
                                      : AppColors.textSecondary,
                                ),
                              ),
                              AppTableCell(
                                flex: 1,
                                align: TextAlign.center,
                                child: StatusPill(
                                  label: kembalian ? 'Ya' : 'Tidak',
                                  warna: kembalian
                                      ? AppColors.success
                                      : AppColors.textSecondary,
                                ),
                              ),
                              AppTableCell(
                                flex: 2,
                                align: TextAlign.center,
                                child: Builder(builder: (_) {
                                  final semua = c['berlakuSemuaToko'] != false &&
                                      c['berlaku_semua_toko'] != false;
                                  final jmlBerlaku =
                                      '${c['daftarToko'] ?? c['daftar_toko'] ?? ''}'
                                          .split(',')
                                          .where((e) => e.trim().isNotEmpty)
                                          .length;
                                  final jmlKecuali =
                                      '${c['daftarTokoDikecualikan'] ?? c['daftar_toko_dikecualikan'] ?? ''}'
                                          .split(',')
                                          .where((e) => e.trim().isNotEmpty)
                                          .length;
                                  return Wrap(
                                    alignment: WrapAlignment.center,
                                    spacing: 4,
                                    runSpacing: 4,
                                    children: [
                                      StatusPill(
                                        label: semua
                                            ? 'Semua Toko'
                                            : '$jmlBerlaku Toko',
                                        warna: semua
                                            ? AppColors.primary
                                            : AppColors.info,
                                      ),
                                      if (jmlKecuali > 0)
                                        StatusPill(
                                          label: 'Kecuali $jmlKecuali Toko',
                                          warna: AppColors.danger,
                                        ),
                                    ],
                                  );
                                }),
                              ),
                              AppTableCell(
                                flex: 1,
                                align: TextAlign.center,
                                child: StatusPill(
                                  label: aktif ? 'Aktif' : 'Nonaktif',
                                  warna: aktif
                                      ? AppColors.success
                                      : AppColors.textSecondary,
                                ),
                              ),
                              AppTableCell(
                                width: 64,
                                align: TextAlign.center,
                                child: AksiBarisMenu(aksi: [
                                  AksiBaris(
                                    ikon: Icons.history,
                                    label: 'Riwayat data ini',
                                    onTap: c['id'] == null
                                        ? null
                                        : () => tampilkanRiwayatData(context,
                                            entitas: 'cara_bayar',
                                            id: c['id'],
                                            judul: '${c['nama'] ?? ''}'),
                                  ),
                                  AksiBaris(
                                    ikon: Icons.edit_outlined,
                                    label: 'Ubah',
                                    onTap: Sesi.instance.bolehKelola
                                        ? () => _bukaForm(cara: c)
                                        : null,
                                  ),
                                  AksiBaris(
                                    ikon: Icons.delete_outline,
                                    label: 'Hapus',
                                    merusak: true,
                                    onTap: Sesi.instance.bolehKelola
                                        ? () => _hapus(c)
                                        : null,
                                  ),
                                ]),
                              ),
                            ],
                          );
                        }).toList(),
                        pagination: AppTablePagination(
                          halaman: _halaman,
                          totalHalaman: _totalHalaman,
                          totalData: _total,
                          labelData: 'metode',
                          onSebelumnya: _halaman > 1
                              ? () => _pindahHalaman(_halaman - 1)
                              : null,
                          onBerikutnya: _halaman < _totalHalaman
                              ? () => _pindahHalaman(_halaman + 1)
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

class _FormCaraBayar extends StatefulWidget {
  final Map<String, dynamic>? cara;
  final List<Map<String, dynamic>> kanalPembayaranList;
  final List<Map<String, dynamic>> tokoList;
  const _FormCaraBayar({
    required this.cara,
    this.kanalPembayaranList = const [],
    this.tokoList = const [],
  });

  @override
  State<_FormCaraBayar> createState() => _FormCaraBayarState();
}

class _FormCaraBayarState extends State<_FormCaraBayar> with JejakGalat {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _kode;
  late final TextEditingController _nama;
  late final TextEditingController _keterangan;
  bool _manual = true;
  bool _online = false;
  bool _memotongDeposit = false;
  bool _masukSebagaiHutang = false;

  /// null = ikut aturan bawaan (hutang / potong saldo). Sengaja TIDAK disamakan
  /// dengan false: metode yang belum pernah disentuh admin harus tetap mengikuti
  /// sifatnya sendiri, bukan terkunci pada jawaban yang kebetulan berlaku hari ini.
  bool? _wajibPilihMember;

  bool get _metodeKasbon {
    final identitas = '${_kode.text} ${_nama.text}'
        .toLowerCase()
        .replaceAll(RegExp(r'[_-]+'), ' ');
    final identitasRingkas = identitas.replaceAll(RegExp(r'\s+'), '');
    return identitasRingkas.contains('kasbon');
  }

  void _tegakkanAturanKasbon() {
    if (_metodeKasbon &&
        (_wajibPilihMember != true ||
            !_masukSebagaiHutang ||
            _memotongDeposit)) {
      setStateIfMounted(() {
        _wajibPilihMember = true;
        _masukSebagaiHutang = true;
        _memotongDeposit = false;
      });
    }
  }

  /// Akun Kas/Bank metode ini -- menempel di master Cara Pembayaran, dipakai jurnal
  /// penjualan tunai, pembayaran hutang, dan penerimaan piutang.
  int? _akunId;
  int? _kanalPembayaranId;
  List<Map<String, dynamic>> _akun = [];
  bool _adaKembalian = false;
  bool _berlakuSemuaToko = true;
  Set<int> _tokoDipilih = {};
  Set<int> _tokoDikecualikan = {};
  List<Map<String, dynamic>> _tokoList = [];
  bool _aktif = true;
  bool _menyimpan = false;
  String? _pesanError;

  // Gap-closure "Ada Kembalian" -- selama admin belum menyentuh switch-nya sendiri di form Tambah,
  // ikuti field Nama secara live (ilike "tunai" -> Ya). Sekali disentuh manual (atau form Ubah
  // dibuka dgn data existing), berhenti auto-mengikuti -- pola sama dgn JSP/Electron.
  bool _kembalianDisentuhManual = false;

  @override
  void initState() {
    super.initState();
    final c = widget.cara;
    _kode = TextEditingController(text: '${c?['kode'] ?? ''}');
    _nama = TextEditingController(text: '${c?['nama'] ?? ''}');
    _keterangan = TextEditingController(text: '${c?['keterangan'] ?? ''}');
    _manual = c == null ? true : (c['manual'] != false);
    _online = c?['online'] == true;
    final rawPotong = c?['memotongDeposit'] == true;
    final rawHutang = _metodeKasbon || c?['masukSebagaiHutang'] == true;
    if (_metodeKasbon) {
      _masukSebagaiHutang = true;
      _memotongDeposit = false;
    } else if (rawPotong && rawHutang) {
      // Saling eksklusif: bila data lama kadung menyalakan keduanya, utamakan
      // Memotong Deposit dan matikan Piutang Customer agar saldo member terpotong.
      _memotongDeposit = true;
      _masukSebagaiHutang = false;
    } else {
      _memotongDeposit = rawPotong;
      _masukSebagaiHutang = rawHutang;
    }
    _wajibPilihMember = _metodeKasbon
        ? true
        : c == null || c['wajibPilihMember'] == null
            ? null
            : c['wajibPilihMember'] == true;
    _akunId = (c?['akunId'] as num?)?.toInt();
    _kanalPembayaranId = (c?['kanalPembayaranId'] as num?)?.toInt();
    _muatAkun();
    if (c == null) {
      _adaKembalian =
          false; // nama masih kosong -- mengikuti field Nama begitu diketik
    } else {
      _adaKembalian = c['adaKembalian'] ==
          true; // nilai final dari server (sudah di-COALESCE)
      _kembalianDisentuhManual = true;
    }
    _aktif = c == null ? true : (c['aktif'] != false);
    _berlakuSemuaToko = c == null
        ? true
        : (c['berlakuSemuaToko'] != false && c['berlaku_semua_toko'] != false);
    _tokoDipilih = '${c?['daftarToko'] ?? c?['daftar_toko'] ?? ''}'
        .split(',')
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .toSet();
    _tokoDikecualikan =
        '${c?['daftarTokoDikecualikan'] ?? c?['daftar_toko_dikecualikan'] ?? ''}'
            .split(',')
            .map((e) => int.tryParse(e.trim()))
            .whereType<int>()
            .toSet();
    _tokoList = List<Map<String, dynamic>>.from(widget.tokoList);
    if (_tokoList.isEmpty && Sesi.instance.daftarToko.isNotEmpty) {
      _tokoList = Sesi.instance.daftarToko
          .map((t) => Map<String, dynamic>.from(t))
          .toList();
    }
    _nama.addListener(() {
      _tegakkanAturanKasbon();
      if (!_kembalianDisentuhManual) {
        final ikutTunai = _nama.text.trim().toLowerCase().contains('tunai');
        if (ikutTunai != _adaKembalian) {
          setStateIfMounted(() => _adaKembalian = ikutTunai);
        }
      }
    });
    _kode.addListener(_tegakkanAturanKasbon);
  }

  @override
  void dispose() {
    _kode.dispose();
    _nama.dispose();
    _keterangan.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    if (!_formKey.currentState!.validate()) return;
    setStateIfMounted(() {
      _menyimpan = true;
      _pesanError = null;
    });
    try {
      // (daftar akun dimuat terpisah, lihat _muatAkun)
      String akunLabel = '';
      for (final a in _akun) {
        if ((a['id'] as num?)?.toInt() == _akunId) {
          final kd = '${a['kode'] ?? ''}'.trim();
          final nm = '${a['nama'] ?? ''}'.trim();
          akunLabel = [kd, nm].where((s) => s.isNotEmpty).join(' - ');
          break;
        }
      }
      final memotongDepositKirim = _metodeKasbon ? false : _memotongDeposit;
      final masukHutangEfektif = _metodeKasbon
          ? true
          : (memotongDepositKirim ? false : _masukSebagaiHutang);
      final wajibPilihMemberRaw = _metodeKasbon ? true : _wajibPilihMember;
      final eksternalNonDeposit = CaraBayar.adalahMetodeEksternalNonDeposit(
        '${_kode.text.trim()} ${_nama.text.trim()}',
        online: _online,
      );
      final memotongDepositEfektif = !masukHutangEfektif &&
          (memotongDepositKirim ||
              (!_online && !_manual && !eksternalNonDeposit));
      final wajibPilihMemberEfektif =
          (masukHutangEfektif || memotongDepositEfektif)
              ? true
              : (wajibPilihMemberRaw == true);
      final body = {
        if (widget.cara != null) 'id': widget.cara!['id'],
        'kode': _kode.text.trim(),
        'nama': _nama.text.trim(),
        'keterangan': _keterangan.text.trim(),
        'manual': _manual,
        'online': _online,
        'memotongDeposit': memotongDepositKirim,
        'masukSebagaiHutang': masukHutangEfektif,
        'wajibPilihMember': wajibPilihMemberRaw,
        'wajibPilihMemberEfektif': wajibPilihMemberEfektif,
        'akunId': _akunId ?? 0,
        'akunLabel': akunLabel,
        'kanalPembayaranId': _kanalPembayaranId ?? 0,
        'adaKembalian': _adaKembalian,
        'berlakuSemuaToko': _berlakuSemuaToko,
        'berlaku_semua_toko': _berlakuSemuaToko,
        'daftarToko': _berlakuSemuaToko ? '' : _tokoDipilih.join(','),
        'daftar_toko': _berlakuSemuaToko ? '' : _tokoDipilih.join(','),
        'daftarTokoDikecualikan': _tokoDikecualikan.join(','),
        'daftar_toko_dikecualikan': _tokoDikecualikan.join(','),
        'aktif': _aktif,
      };
      // Alur "lokal dulu" ber-indikator animasi (prosesSimpanMaster).
      final hasilSimpan = await prosesSimpanMaster(
        context,
        aksi: 'cara_bayar_simpan',
        body: body,
        kunci: widget.cara != null
            ? 'cara_bayar:${widget.cara!['id']}'
            : 'cara_bayar:baru:${DateTime.now().microsecondsSinceEpoch}',
        cacheKey: _CaraBayarScreenState._cacheKey,
        rowLokal: body,
      );
      // Segarkan Sesi.instance.caraBayar dan beri tahu tab Kasir/POS yang
      // sedang terbuka agar pengaturan metode pembayaran terbaru langsung
      // berlaku tanpa perlu klik "Muat Ulang" manual.
      final idMetode = (hasilSimpan['id'] as num?)?.toInt() ??
          (widget.cara?['id'] as num?)?.toInt();
      if (idMetode != null && idMetode > 0) {
        final listBaru = List<CaraBayar>.of(Sesi.instance.caraBayar);
        final idx = listBaru.indexWhere((x) => x.id == idMetode);
        final objekBaru = CaraBayar.fromJson({
          ...body,
          'id': idMetode,
        });
        final bolehDiTokoAktif =
            _aktif && objekBaru.berlakuUntukToko(Sesi.instance.idTokoTerpilih);
        if (!bolehDiTokoAktif) {
          if (idx >= 0) listBaru.removeAt(idx);
        } else {
          if (idx >= 0) {
            listBaru[idx] = objekBaru;
          } else {
            listBaru.add(objekBaru);
          }
        }
        Sesi.instance.caraBayar = listBaru;
      }
      Sesi.instance.revisiCaraBayar.value++;
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  Future<void> _muatAkun() async {
    try {
      final hasil = await MasterOffline.daftarDenganCache(
          'akun_list', {'limit': 2000}, 'master:akun_list');
      final data =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      setStateIfMounted(() => _akun = data);
    } catch (e) {
      // Daftar akun opsional; kegagalan memuat tidak boleh memblokir simpan cara bayar.
      setStateIfMounted(() => _akun = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ubah = widget.cara != null;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scrollController) => Form(
          key: _formKey,
          child: AppFormSheet(
            scrollController: scrollController,
            title: ubah ? 'Ubah Metode Pembayaran' : 'Tambah Metode Pembayaran',
            subtitle: 'Atur cara pembayaran koperasi/kantin.',
            icon: Icons.payments_outlined,
            errorText: _pesanError,
            errorDetail: detailUntuk(_pesanError),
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
            children: [
              AppFormSection(
                judul: 'Identitas',
                children: [
                  AppFormTextField(label: 'Kode', controller: _kode),
                  AppFormTextField(
                    label: 'Nama *',
                    controller: _nama,
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                  ),
                  AppFormTextField(
                      label: 'Keterangan',
                      controller: _keterangan,
                      maxLines: 2),
                ],
              ),
              AppFormSection(
                judul: 'Akuntansi',
                children: [
                  PemilihAkunField(
                    label: 'Akun Kas/Bank',
                    daftar: _akun,
                    nilai: _akunId,
                    helperText:
                        'Akun yang didebet/dikredit saat metode ini dipakai pada '
                        'jurnal. Kosongkan untuk memakai Akun Kas/Bank pada master Toko.',
                    onChanged: (v) => setStateIfMounted(() => _akunId = v),
                  ),
                ],
              ),
              AppFormSection(
                judul: 'Perilaku',
                children: [
                  AppFormSwitchTile(
                      title: 'Verifikasi Manual',
                      subtitle:
                          'Aktif = butuh verifikasi admin (mis. transfer bank).',
                      value: _manual,
                      onChanged: (v) => setStateIfMounted(() => _manual = v)),
                  AppFormSwitchTile(
                      title: 'Pembayaran Online',
                      subtitle: 'Aktifkan untuk pembayaran/top-up online seperti Online BMT.',
                      value: _online,
                      onChanged: (v) => setStateIfMounted(() => _online = v)),
                  if (_online && widget.kanalPembayaranList.isNotEmpty)
                    DropdownButtonFormField<int?>(
                      value: widget.kanalPembayaranList.any((k) => (k['id'] as num?)?.toInt() == _kanalPembayaranId) ? _kanalPembayaranId : null,
                      decoration: const InputDecoration(
                        labelText: 'Kanal Pembayaran Online (Online BMT / Gateway)',
                        helperText: 'Pilih kanal pembayaran BMT/gateway yang digunakan metode ini.',
                      ),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('- Pilih Kanal Pembayaran -')),
                        ...widget.kanalPembayaranList.map((k) => DropdownMenuItem<int?>(
                              value: (k['id'] as num?)?.toInt(),
                              child: Text('${k['nama'] ?? ''}', overflow: TextOverflow.ellipsis),
                            )),
                      ],
                      onChanged: (v) => setStateIfMounted(() => _kanalPembayaranId = v),
                    ),
                  AppFormSwitchTile(
                      title: 'Memotong Deposit',
                      subtitle: _metodeKasbon
                          ? 'Metode Kasbon otomatis dicatat sebagai piutang customer sehingga tidak memotong saldo deposit.'
                          : 'Transaksi dgn metode ini memotong saldo tabungan/voucher anggota (otomatis mematikan Piutang Customer).',
                      value: _memotongDeposit,
                      onChanged: _metodeKasbon
                          ? null
                          : (v) => setStateIfMounted(() {
                                _memotongDeposit = v;
                                if (v) _masukSebagaiHutang = false;
                              })),
                ],
              ),
              AppFormSection(
                judul: 'Piutang Customer',
                children: [
                  AppFormSwitchTile(
                    title: 'Masukkan sebagai Piutang Customer',
                    subtitle: _metodeKasbon
                        ? 'Semua Kasbon otomatis dicatat sebagai piutang customer dan dibatasi oleh "Maksimal Boleh Utang" pada Tipe Member.'
                        : 'Transaksi dgn metode ini dicatat sebagai HUTANG pelanggan (piutang toko), bukan potong saldo/lunas. Dibatasi oleh "Maksimal Boleh Utang" pada Tipe Member.',
                    value: _masukSebagaiHutang,
                    onChanged: _metodeKasbon
                        ? null
                        : (v) => setStateIfMounted(() {
                              _masukSebagaiHutang = v;
                              if (v) _memotongDeposit = false;
                            }),
                  ),
                ],
              ),
              AppFormSection(
                judul: 'Penanggung Jawab (PIC)',
                deskripsi: _metodeKasbon
                    ? 'Semua Kasbon wajib memilih member sebagai customer/PJ/PIC. '
                        'Nominalnya langsung masuk piutang customer dan dapat dilunasi '
                        'melalui menu penerimaan/pembayaran piutang.'
                    : 'Aktifkan bila transaksi harus mempunyai member/PIC agar dapat '
                        'ditelusuri. Metode hutang atau potong saldo otomatis mewajibkannya.',
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text('Ikut bawaan ('
                            '${(_masukSebagaiHutang || _memotongDeposit) ? 'wajib' : 'tidak wajib'})'),
                        selected: _wajibPilihMember == null,
                        onSelected: _metodeKasbon
                            ? null
                            : (_) => setStateIfMounted(
                                () => _wajibPilihMember = null),
                      ),
                      ChoiceChip(
                        label: const Text('Wajib pilih member/PIC'),
                        selected: _wajibPilihMember == true,
                        onSelected: (_) =>
                            setStateIfMounted(() => _wajibPilihMember = true),
                      ),
                      ChoiceChip(
                        label: const Text('Tidak wajib'),
                        selected: _wajibPilihMember == false,
                        onSelected: _metodeKasbon
                            ? null
                            : (_) => setStateIfMounted(
                                () => _wajibPilihMember = false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    (_metodeKasbon ||
                            (_wajibPilihMember ??
                                (_masukSebagaiHutang || _memotongDeposit)))
                        ? 'Berlaku sekarang: kasir WAJIB memilih member/PIC.'
                        : 'Berlaku sekarang: kasir boleh menyelesaikan tanpa member/PIC.',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              AppFormSection(
                judul: 'Kembalian',
                children: [
                  AppFormSwitchTile(
                    title: 'Ada Kembalian',
                    subtitle:
                        'Aktif = kasir boleh menerima uang lebih dari total lalu mengembalikan sisanya (spt Tunai). Nonaktif = pembayaran wajib pas, tanpa kembalian (spt QRIS/Transfer/Kasbon).',
                    value: _adaKembalian,
                    onChanged: (v) => setStateIfMounted(() {
                      _adaKembalian = v;
                      _kembalianDisentuhManual = true;
                    }),
                  ),
                ],
              ),
              AppFormSection(
                judul: 'Cakupan & Pengecualian Toko',
                deskripsi:
                    'Atur apakah metode pembayaran ini berlaku di semua toko, hanya toko tertentu, atau dikecualikan dari toko tertentu.',
                children: [
                  AppFormSwitchTile(
                    title: 'Berlaku untuk semua toko',
                    subtitle:
                        'Aktif = muncul di semua toko kecuali yang masuk daftar pengecualian di bawah.',
                    value: _berlakuSemuaToko,
                    onChanged: (v) =>
                        setStateIfMounted(() => _berlakuSemuaToko = v),
                  ),
                  if (!_berlakuSemuaToko) ...[
                    const Text(
                      'Pilih toko yang BOLEH memakai metode ini:',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    if (_tokoList.isEmpty)
                      const Text(
                        'Daftar toko aktif belum tersedia. Muat ulang saat online.',
                        style: TextStyle(fontSize: 12, color: Colors.orange),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: _tokoList.map((t) {
                          final id = (t['id'] as num?)?.toInt();
                          if (id == null) return const SizedBox.shrink();
                          return FilterChip(
                            label: Text('${t['nama'] ?? 'Toko $id'}',
                                style: const TextStyle(fontSize: 12)),
                            selected: _tokoDipilih.contains(id),
                            onSelected: (dipilih) => setStateIfMounted(() {
                              if (dipilih) {
                                _tokoDipilih.add(id);
                              } else {
                                _tokoDipilih.remove(id);
                              }
                            }),
                          );
                        }).toList(),
                      ),
                    const SizedBox(height: 8),
                  ],
                  const Text(
                    'Pengecualian — TIDAK berlaku di toko berikut:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.danger,
                    ),
                  ),
                  if (_tokoList.isEmpty)
                    const Text(
                      'Daftar toko aktif belum tersedia.',
                      style: TextStyle(fontSize: 12, color: Colors.orange),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: _tokoList.map((t) {
                        final id = (t['id'] as num?)?.toInt();
                        if (id == null) return const SizedBox.shrink();
                        return FilterChip(
                          label: Text('${t['nama'] ?? 'Toko $id'}',
                              style: const TextStyle(fontSize: 12)),
                          selectedColor:
                              AppColors.danger.withValues(alpha: 0.16),
                          selected: _tokoDikecualikan.contains(id),
                          onSelected: (dipilih) => setStateIfMounted(() {
                            if (dipilih) {
                              _tokoDikecualikan.add(id);
                            } else {
                              _tokoDikecualikan.remove(id);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                ],
              ),
              AppFormSection(
                judul: 'Status',
                children: [
                  AppFormSwitchTile(
                      title: 'Aktif',
                      value: _aktif,
                      onChanged: (v) => setStateIfMounted(() => _aktif = v)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
