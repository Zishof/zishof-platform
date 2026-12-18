import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:core_db/core_db.dart';
import 'package:core_hw/core_hw.dart';
import '../api_client.dart';
import '../models.dart';
import '../services/dynamic_report.dart';
import 'harga_grosir_editor.dart';
import 'produk_stok_tanggal.dart';
import '../services/kompresi_gambar.dart';
import '../services/master_offline.dart';
import '../services/simpan_gambar_local_first.dart';
import '../services/sinkron_stok_opname.dart';
import '../services/url_media.dart';
import '../services/uom_konversi.dart';
import '../widgets/indikator_baris_sinkron.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import '../widgets/app_components.dart';
import '../widgets/app_shell.dart';
import '../widgets/indikator_sinkron_master.dart';
import '../widgets/kilau_perubahan.dart';
import '../widgets/penanda_data_tersimpan.dart';
import '../widgets/proses_simpan_master.dart';
import '../widgets/progress_sinkron_awal.dart';
import '../widgets/riwayat_data_dialog.dart';
import 'impor_excel_produk_screen.dart';
import 'price_tag_screen.dart';
import 'foto_produk_camera_screen.dart';
import 'produk_mutasi_barang_tab.dart';
import 'produk_rekonsiliasi_ledger_tab.dart';
import 'produk_riwayat_perubahan_tab.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/aksi_baris_menu.dart';
import '../widgets/rincian_intip_dialog.dart';
import '../services/simpan_berkas_helper.dart';

final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
const _itemPerHalaman = 15;

/// Palet warna avatar placeholder (foto belum ada) -- deterministik dari
/// nama, sama persis dgn `_paletKartuProduk` di kasir_screen.dart, tapi
/// diduplikasi (BUKAN diimpor) krn keduanya berdiri sendiri dan skala
/// duplikasinya kecil (satu daftar warna, tak layak file baru sendiri).
const _paletKartuProduk = [
  Color(0xFF2563EB),
  Color(0xFF0D9488),
  Color(0xFFC0563D),
  Color(0xFF7C3AED),
  Color(0xFFEA580C),
  Color(0xFF0284C7)
];

/// Tampilkan stok tanpa desimal bila bulat -- stok per tanggal datang sbg
/// pecahan dari server, dan "12" jauh lebih mudah dibaca daripada "12.0".
String _teksStok(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

/// Mode pencocokan duplikat -- persis 5 mode yg didukung `produk_duplikat_cari`/
/// `produk_duplikat_hapus` server (field `jenis`, BUKAN `mode`).
const _labelJenisDuplikat = {
  'kode': 'Berdasarkan Kode',
  'barcode': 'Berdasarkan Barcode',
  'nama': 'Berdasarkan Nama',
  'kode_barcode': 'Kode + Barcode',
  'kode_barcode_nama': 'Kode + Barcode + Nama',
};

/// Layar Produk (padanan produk.html/produk-renderer.js Electron) -- list+
/// cari+filter kategori+paginasi 20/hal+dasbor KPI+tambah/ubah. Reuse aksi
/// server yg SAMA dgn Kasir (`katalog`) utk daftar (lihat catatan di
/// `Produk.baseKeCacheRow`) + `produk_statistik` utk kartu KPI +
/// `produk_simpan` utk simpan.
///
/// Offline-first utk daftar + CRUD master (pola sama dgn cara_bayar_screen):
/// daftar produk & kebijakan retur BACA LOKAL-DULU lewat
/// [MasterOffline.daftarCacheDulu] (snapshot cache tampil seketika, hasil
/// server menyusul dgn kilau baris + banner perubahan -- termasuk perubahan
/// kasir lain), daftar kategori lewat [MasterOffline.daftarDenganCache]
/// (snapshot terakhir tampil saat offline), simpan/hapus master lewat
/// [prosesSimpanMaster] (lokal dulu + dialog animasi kirim; offline diantre).
/// Aksi berkas/bulk (foto, ekspor/impor Excel, bersih duplikat, data sample)
/// tetap online-only -- tidak aman diantre offline.
///
/// Perkakas admin lanjutan yang sudah ada: resep/Bahan Baku & HPP otomatis
/// (lihat `_FormProdukState._bahanBaku`), impor/ekspor Excel, pembersihan
/// produk duplikat (5 mode, lihat `_labelJenisDuplikat`), cetak Price Tag/label.
/// Hak CRUD produk dari peladen (balasan `katalog`), dipakai bersama oleh layar
/// dan formulirnya -- keduanya kelas terpisah di berkas ini.
///
/// Peta kosong = belum dimuat, dan selama itu tombol TIDAK dipadamkan: peladen
/// tetap gerbang sebenarnya, dan memadamkan tombol hanya karena haknya belum
/// tiba justru mengunci pengguna yang sebenarnya berhak.
Map<String, bool> _hakProduk = {};

bool _bolehProduk(String aksi) =>
    _hakProduk.isEmpty || _hakProduk[aksi] != false;

class ProdukScreen extends StatefulWidget {
  /// Indeks sub-tab yang dibuka saat layar pertama kali tampil:
  /// 0 = Data Produk, 1 = Mutasi Barang, 2 = Mutasi Barang per Tanggal,
  /// 3 = Rekonsiliasi Stok, 4 = Kebijakan Retur, 5 = Riwayat Perubahan.
  final int tabAwal;

  const ProdukScreen({super.key, this.tabAwal = 0});

  @override
  State<ProdukScreen> createState() => _ProdukScreenState();
}

class _ProdukScreenState extends State<ProdukScreen> with JejakGalat {
  bool _memuat = true;
  String? _pesanError;
  List<Produk> _semuaProduk = [];
  List<Kategori> _kategori = [];
  List<KebijakanRetur> _kebijakanRetur = [];
  int _tabAktif = 0;
  int? _kategoriTerpilih;
  String _kataKunci = '';
  final _controllerCariProduk = TextEditingController();
  final _scrollKategoriCtrl = ScrollController();
  int _halaman = 0;
  int _totalProduk = 0;
  Map<String, dynamic>? _statistik;
  bool _statistikDariCache = false;
  bool _memulaiDataSample = false;
  bool _menyinkronProduk = false;
  // Diff dari emisi server daftarCacheDulu -- menggerakkan kilau baris +
  // banner "pembaruan dari server" (termasuk perubahan kasir lain).
  Set<String> _idBaru = {};
  Set<String> _idBerubah = {};
  int _jumlahHapus = 0;
  int _versiPerubahan = 0;
  int _generasiMuat = 0;

  /// Filter tampilan Jenis Item -- CLIENT-SIDE saja dari [_semuaProduk] yang
  /// sudah dimuat penuh (JUAL+BAHAN+EKSTRA, tanpa filter server `jenisItem`,
  /// lihat JavaDoc `prosesKatalog`) -- tidak perlu round-trip server baru.
  /// `'SEMUA'` = tanpa filter (default).
  String _filterJenisItem = 'SEMUA';

  /// Filter pencarian per Pemasok Utama. null = Semua Pemasok.
  String? _filterPemasok;
  List<String> _daftarSemuaPemasok = [];

  /// Tanggal acuan stok. null = stok berjalan (perilaku lama).
  DateTime? _tanggalStok;
  HasilStokTanggal? _stokTanggal;
  bool _memuatStokTanggal = false;
  String? _galatStokTanggal;
  int _generasiMuatStokTanggal = 0;
  DynamicReportModel? _modelLaporan;
  bool _menyiapkanLaporan = false;

  @override
  void initState() {
    super.initState();
    _tabAktif = widget.tabAwal.clamp(0, 5);
    MasterOffline.revisiBaris.addListener(_saatCacheBerubah);
    SinkronStokOpname.mulai();
    _muatSemua();
  }

  @override
  void dispose() {
    _generasiMuatStokTanggal++;
    MasterOffline.revisiBaris.removeListener(_saatCacheBerubah);
    _controllerCariProduk.dispose();
    _scrollKategoriCtrl.dispose();
    super.dispose();
  }

  void _saatCacheBerubah() {
    if (mounted) unawaited(_muatHalamanLokal());
  }

  Future<void> _muatHalamanLokal() async {
    final idToko = Sesi.instance.idTokoTerpilih;
    final baris = await CoreDb.instance.produkCacheMaster(
      keyword: _kataKunci.trim(),
      tokoId: idToko,
      kategoriId: _kategoriTerpilih,
      jenisItem: _filterJenisItem,
      pemasok: _filterPemasok,
      limit: _itemPerHalaman,
      offset: _halaman * _itemPerHalaman,
    );
    final total = await CoreDb.instance.jumlahProdukCacheMaster(
      keyword: _kataKunci.trim(),
      tokoId: idToko,
      kategoriId: _kategoriTerpilih,
      jenisItem: _filterJenisItem,
      pemasok: _filterPemasok,
    );
    if (!mounted) return;
    setStateIfMounted(() {
      _semuaProduk = baris
          .map(Produk.cacheRowKeJson)
          .map(Produk.fromJson)
          .toList(growable: false);
      _totalProduk = total;
    });
  }

  Future<void> _muatSemua() async {
    final generasi = ++_generasiMuat;
    final halaman = _halaman;
    final kataKunci = _kataKunci.trim();
    final kategoriId = _kategoriTerpilih;
    final jenisItem = _filterJenisItem;
    final pemasok = _filterPemasok;
    setStateIfMounted(() {
      _memuat = true;
      _pesanError = null;
    });
    var lokalTersedia = false;
    var idProdukDilindungi = <int>{};
    try {
      // Jangan mengurai `master:produk_list` di thread UI: setelah sinkron
      // penuh snapshot itu dapat berisi 50 ribu baris. SQLite mengerjakan
      // filter, hitung, dan pagination; layar hanya membentuk 15 model.
      // Dijalankan secara sekuensial (bukan Future.wait paralel) untuk
      // mencegah tabrakan SQLite statement di Windows FFI driver (code 21 MISUSE).
      final idTokoAktif = Sesi.instance.idTokoTerpilih;
      try {
        final barisLokal = await CoreDb.instance.produkCacheMaster(
          keyword: kataKunci,
          tokoId: idTokoAktif,
          kategoriId: kategoriId,
          jenisItem: jenisItem,
          pemasok: pemasok,
          limit: _itemPerHalaman,
          offset: halaman * _itemPerHalaman,
        );
        final totalLokal = await CoreDb.instance.jumlahProdukCacheMaster(
          keyword: kataKunci,
          tokoId: idTokoAktif,
          kategoriId: kategoriId,
          jenisItem: jenisItem,
          pemasok: pemasok,
        );
        final pendingOutbox = await CoreDb.instance.outboxMasterPending();
        final gagalOutbox = await CoreDb.instance.outboxMasterGagal(batas: 500);

        try {
          final daftarLokal =
              await CoreDb.instance.daftarPemasokCache(tokoId: idTokoAktif);
          if (daftarLokal.isNotEmpty) {
            final setP = <String>{..._daftarSemuaPemasok, ...daftarLokal};
            _daftarSemuaPemasok = setP.toList()
              ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          }
        } catch (_) {}

        if (!mounted || generasi != _generasiMuat) return;
        final produkLokal = barisLokal
            .map(Produk.cacheRowKeJson)
            .map(Produk.fromJson)
            .toList(growable: false);
        idProdukDilindungi = <int>{
          for (final baris in <Map<String, Object?>>[
            ...pendingOutbox,
            ...gagalOutbox,
          ])
            if ('${baris['kunci'] ?? ''}'.startsWith('produk:'))
              if (int.tryParse(
                      '${baris['kunci']}'.substring('produk:'.length)) !=
                  null)
                int.parse('${baris['kunci']}'.substring('produk:'.length)),
        };
        lokalTersedia = produkLokal.isNotEmpty || totalLokal > 0;
        if (lokalTersedia) {
          setStateIfMounted(() {
            _semuaProduk = produkLokal;
            _totalProduk = totalLokal;
            _memuat = false;
          });
        }
      } catch (eLokal) {
        if (kDebugMode) {
          debugPrint(
              'Pemuatan cache lokal produk dilewati karena galat: $eLokal');
        }
      }

      // Segarkan SATU halaman dari server. Kegagalan server tidak membuang
      // daftar lokal yang sudah tampil dan tidak mengunci seluruh halaman.
      final katalog = await ApiClient.instance.aksi('katalog', {
        'page': halaman + 1,
        'page_size': _itemPerHalaman,
        if (kataKunci.isNotEmpty) 'keyword': kataKunci,
        if (kategoriId != null) 'kategori_id': kategoriId,
        if (jenisItem != 'SEMUA') 'jenisItem': jenisItem,
        if (pemasok != null) 'pemasok_nama': pemasok,
        // LINGKUP TOKO wajib eksplisit untuk admin lintas toko.
        if (Sesi.instance.idTokoTerpilih != null)
          'toko_id': Sesi.instance.idTokoTerpilih,
        if (Sesi.instance.idTokoTerpilih == null) 'semuaToko': true,
      });
      if (!mounted || generasi != _generasiMuat) return;
      final hakBaru = katalog['hak'];
      if (hakBaru is Map) {
        _hakProduk = hakBaru.map((k, v) => MapEntry('$k', v == true));
      }
      final dataServer = ((katalog['produk'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => e['id'] is num)
          .toList(growable: false);
      // Respons server tidak boleh menimpa edit local-first yang masih
      // PENDING/GAGAL. Baris tersebut tetap memakai versi SQLite sampai
      // outbox membuktikan kiriman berhasil.
      await CoreDb.instance.upsertProdukCache(
        dataServer
            .where(
                (e) => !idProdukDilindungi.contains((e['id'] as num).toInt()))
            .map(Produk.baseKeCacheRow)
            .toList(),
        tokoId: idTokoAktif,
      );
      if (!mounted || generasi != _generasiMuat) return;
      final idLokal = {for (final p in _semuaProduk) p.id: p};
      final produkServer = dataServer.map(Produk.fromJson).map((p) {
        return idProdukDilindungi.contains(p.id) ? (idLokal[p.id] ?? p) : p;
      }).toList();
      final idBaru = <String>{};
      final idBerubah = <String>{};
      for (final p in produkServer) {
        final lama = idLokal[p.id];
        if (lama == null) {
          idBaru.add('${p.id}');
        } else if (lama.nama != p.nama ||
            lama.kode != p.kode ||
            lama.barcode != p.barcode ||
            lama.hargaJual != p.hargaJual ||
            lama.stok != p.stok ||
            lama.aktif != p.aktif) {
          idBerubah.add('${p.id}');
        }
      }
      setStateIfMounted(() {
        _semuaProduk = produkServer;
        _totalProduk = (katalog['total'] as num?)?.toInt() ??
            (produkServer.length >= _itemPerHalaman
                ? (halaman + 1) * _itemPerHalaman + 1
                : halaman * _itemPerHalaman + produkServer.length);
        _idBaru = idBaru;
        _idBerubah = idBerubah;
        _jumlahHapus = 0;
        if (idBaru.isNotEmpty || idBerubah.isNotEmpty) _versiPerubahan++;
      });

      final serverPemasok = ((katalog['daftarPemasok'] as List?) ?? const [])
          .map((e) => '$e'.trim())
          .where((s) => s.isNotEmpty);
      final setPemasok = <String>{
        ..._daftarSemuaPemasok,
        ...serverPemasok,
        for (final p in produkServer)
          if (p.pemasokNama.trim().isNotEmpty) p.pemasokNama.trim(),
      };
      _daftarSemuaPemasok = setPemasok.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

      final hasilKategori = await MasterOffline.daftarDenganCache(
          'jenis_produk_list',
          {
            'page': 1,
            'page_size': 500,
            'dedup_nama': true,
            if (idTokoAktif != null) 'toko_id': idTokoAktif,
          },
          'master:jenis_produk${idTokoAktif != null ? ':toko:$idTokoAktif' : ''}');
      if (!mounted || generasi != _generasiMuat) return;
      final kategoriMentah = ((hasilKategori['data'] as List?) ?? [])
          .map((e) => Kategori.fromJson(e as Map<String, dynamic>))
          .toList();
      final idKategoriProdukAktif = <int>{
        for (final p in produkServer)
          if (p.kategoriId != null) p.kategoriId!,
        if (_kategoriTerpilih != null) _kategoriTerpilih!,
      };
      final petaKategoriDedup = <String, Kategori>{};
      for (final kat in kategoriMentah) {
        final kunciNama = kat.nama.trim().toLowerCase();
        if (kunciNama.isEmpty) continue;
        final sudahAda = petaKategoriDedup[kunciNama];
        if (sudahAda == null) {
          petaKategoriDedup[kunciNama] = kat;
        } else if (!idKategoriProdukAktif.contains(sudahAda.id) &&
            idKategoriProdukAktif.contains(kat.id)) {
          petaKategoriDedup[kunciNama] = kat;
        }
      }
      final kategori = petaKategoriDedup.values.toList();
      // Kebijakan retur ikut baca-lokal-dulu (tanpa kilau/banner sendiri --
      // daftarnya kecil; animasi perubahan cukup di daftar produk di atas).
      await MasterOffline.daftarCacheDulu(
          'kebijakan_retur_list',
          {'termasuk_nonaktif': true},
          'master:kebijakan_retur', onData: (hasilKebijakan) {
        if (!mounted) return;
        final kebijakanRetur = ((hasilKebijakan['data'] as List?) ?? [])
            .whereType<Map<String, dynamic>>()
            // KebijakanRetur.fromJson mewajibkan id -- draf offline dilewati.
            .where((e) => e['id'] != null)
            .map(KebijakanRetur.fromJson)
            .toList();
        setStateIfMounted(() => _kebijakanRetur = kebijakanRetur);
      });

      Map<String, dynamic>? statistik;
      try {
        statistik = await MasterOffline.objekDenganCache(
          'produk_statistik',
          {
            if (idTokoAktif != null) 'toko_id': idTokoAktif,
          },
          'produk_statistik${idTokoAktif != null ? ':toko:$idTokoAktif' : ''}',
        );
      } catch (_) {
        // dasbor KPI gagal muat bukan blocker -- daftar produk tetap tampil normal.
      }

      setStateIfMounted(() {
        _kategori = kategori;
        _statistik = statistik;
        _statistikDariCache = statistik?['offline'] == true;
      });
    } catch (e) {
      if (!mounted || generasi != _generasiMuat) return;
      final pesan = terapkanGalat(e);
      setStateIfMounted(() {
        _pesanError = lokalTersedia
            ? 'Data lokal tetap dapat digunakan. Penyegaran dari server belum '
                'berhasil: $pesan Periksa koneksi atau Log Error, lalu tekan '
                'Muat Ulang; tidak perlu menutup aplikasi.'
            : pesan;
      });
    } finally {
      if (mounted && generasi == _generasiMuat) {
        setStateIfMounted(() => _memuat = false);
      }
    }
  }

  /// Unduh seluruh katalog sesuai lingkup toko aktif, lalu ganti cache SQLite
  /// secara atomik. Tidak ada cache parsial: bila satu halaman gagal, cache
  /// lama tetap utuh dan masih dapat dipakai kasir saat offline.
  Future<int> _sinkronSeluruhProduk(
      void Function(int tersinkron, int? total) lapor) async {
    // Dorong perubahan lokal lebih dahulu. Yang masih gagal/tertunda tetap
    // dilindungi oleh simpanDaftarLengkapDariServer, bukan ditimpa server.
    await MasterOffline.flush();

    const ukuranHalaman = 100; // batas maksimum prosesKatalog di backend.
    final idTokoSinkron = Sesi.instance.idTokoTerpilih;
    final perId = <int, Map<String, dynamic>>{};
    var halaman = 1;
    int? total;
    while (true) {
      final hasil = await ApiClient.instance.aksi('katalog', {
        'page': halaman,
        'page_size': ukuranHalaman,
        if (idTokoSinkron != null) 'toko_id': idTokoSinkron,
        if (idTokoSinkron == null) 'semuaToko': true,
      });
      final data = ((hasil['produk'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final totalMentah = hasil['total'];
      if (totalMentah is num) total ??= totalMentah.toInt();

      final sebelum = perId.length;
      for (final baris in data) {
        final id = (baris['id'] as num?)?.toInt();
        if (id == null) {
          throw StateError(
              'Server mengirim produk tanpa ID pada halaman $halaman.');
        }
        perId[id] = baris;
      }
      lapor(perId.length, total);

      final selesai = data.length < ukuranHalaman ||
          (total != null && perId.length >= total);
      if (selesai) break;
      if (perId.length == sebelum) {
        throw StateError(
            'Paging katalog tidak bergerak pada halaman $halaman; cache lama dipertahankan.');
      }
      halaman++;
      if (halaman > 1000) {
        throw StateError(
            'Sinkron katalog dihentikan karena jumlah halaman tidak wajar.');
      }
    }

    if (total != null && perId.length != total) {
      throw StateError(
          'Katalog belum lengkap (${perId.length}/$total); cache lama dipertahankan.');
    }
    final semua = perId.values.toList(growable: false);
    await CoreDb.instance.replaceProdukCache(
      semua.map(Produk.baseKeCacheRow).toList(growable: false),
      tokoId: idTokoSinkron,
    );
    await MasterOffline.simpanDaftarLengkapDariServer(
      'master:produk_list${idTokoSinkron != null ? ':toko:$idTokoSinkron' : ''}',
      semua,
    );
    return semua.length;
  }

  Future<void> _sinkronProdukKeLokal() async {
    if (_menyinkronProduk) return;
    setStateIfMounted(() => _menyinkronProduk = true);
    try {
      final jumlah = await jalankanDenganProgressSinkron<int>(
        context,
        judul: 'Sinkron produk server ke lokal',
        satuan: 'produk',
        tugas: _sinkronSeluruhProduk,
      );
      if (!mounted || jumlah == null) return;
      setStateIfMounted(() => _halaman = 0);
      await _muatSemua();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '$jumlah produk tersimpan lengkap di perangkat dan siap dipakai offline.')));
    } finally {
      if (mounted) setStateIfMounted(() => _menyinkronProduk = false);
    }
  }

  Future<void> _aksiRelasiMassal() async {
    final pilihan = <int>{};
    var hapusResep = false;
    var hapusCustom = false;
    final keputusan = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, ubah) => AlertDialog(
          title: const Text('Aksi Massal Resep & Custom Menu'),
          content: SizedBox(
            width: 620,
            height: 480,
            child: Column(children: [
              CheckboxListTile(
                value: pilihan.length == _produkHalamanIni.length &&
                    _produkHalamanIni.isNotEmpty,
                title: const Text('Pilih semua produk pada halaman ini'),
                onChanged: (v) => ubah(() {
                  pilihan.clear();
                  if (v == true) {
                    pilihan.addAll(_produkHalamanIni.map((e) => e.id));
                  }
                }),
              ),
              const Divider(),
              Expanded(
                child: ListView(
                  children: _produkHalamanIni
                      .map((p) => CheckboxListTile(
                            value: pilihan.contains(p.id),
                            title: Text(p.nama),
                            subtitle: Text(p.kode),
                            onChanged: (v) => ubah(() => v == true
                                ? pilihan.add(p.id)
                                : pilihan.remove(p.id)),
                          ))
                      .toList(),
                ),
              ),
              const Divider(),
              CheckboxListTile(
                value: hapusResep,
                title: const Text('Hapus resep dan ingredient terpilih'),
                onChanged: (v) => ubah(() => hapusResep = v == true),
              ),
              CheckboxListTile(
                value: hapusCustom,
                title: const Text('Hapus pilihan custom menu/ekstra'),
                onChanged: (v) => ubah(() => hapusCustom = v == true),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Batal')),
            FilledButton.icon(
              onPressed: pilihan.isEmpty || (!hapusResep && !hapusCustom)
                  ? null
                  : () => Navigator.pop(dialogContext, {
                        'produk_ids': pilihan.toList(),
                        'hapus_resep': hapusResep,
                        'hapus_custom_menu': hapusCustom,
                      }),
              icon: const Icon(Icons.playlist_remove),
              label: Text('Terapkan ke ${pilihan.length} produk'),
            ),
          ],
        ),
      ),
    );
    if (keputusan == null || !mounted) return;
    if (Sesi.instance.idTokoTerpilih != null) {
      keputusan['toko_id'] = Sesi.instance.idTokoTerpilih;
    }
    try {
      await prosesSimpanMaster(context,
          aksi: 'produk_relasi_massal',
          body: keputusan,
          kunci:
              'produk-relasi-massal:${DateTime.now().microsecondsSinceEpoch}',
          entitas: 'produk');
      await _muatSemua();
    } catch (e) {
      if (mounted) snackbarGalat(context, e);
    }
  }

  Future<void> _bukaDetailStatistik(String tipe, String judul) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _DialogDetailStatistikProduk(
        tipe: tipe,
        judul: judul,
        tokoId: Sesi.instance.idTokoTerpilih,
      ),
    );
  }

  Future<void> _mulaiDataSampleProduk() async {
    final setuju = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Masukkan 1.000 Supplier dan 50.000 Produk Demo?'),
        content: const Text(
            'Fitur ini hanya untuk toko demo/UAT. Proses berjalan di server secara background dan aman ditekan ulang karena kode supplier dan produk bersifat idempoten.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Mulai')),
        ],
      ),
    );
    if (setuju != true || !mounted) return;
    setStateIfMounted(() => _memulaiDataSample = true);
    try {
      final hasil = await ApiClient.instance.aksi('pos_demo_seed_products', {
        'toko_id': Sesi.instance.tokoId,
        'konfirmasi': 'SEED-DEMO-PRODUK-50000',
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${hasil['description'] ?? 'Job supplier dan produk demo dimulai.'}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal memulai data demo: $e')));
    } finally {
      if (mounted) setStateIfMounted(() => _memulaiDataSample = false);
    }
  }

  List<Produk> get _produkTersaring => _semuaProduk;

  List<Produk> get _produkHalamanIni {
    final semua = _produkTersaring;
    return semua;
  }

  int get _totalHalaman =>
      (_totalProduk / _itemPerHalaman).ceil().clamp(1, 999999);

  /// Ambil ulang stok pada tanggal acuan. Dipanggil saat tanggal berubah dan
  /// saat kata kunci berubah, supaya angka di layar selalu cocok dgn filter.
  Future<void> _muatStokTanggal() async {
    final generasi = ++_generasiMuatStokTanggal;
    if (_tanggalStok == null) {
      setStateIfMounted(() {
        _stokTanggal = null;
        _galatStokTanggal = null;
        _memuatStokTanggal = false;
      });
      return;
    }
    final tanggal = _tanggalStok;
    final kataKunci = _kataKunci;
    setStateIfMounted(() {
      _stokTanggal = null;
      _galatStokTanggal = null;
      _memuatStokTanggal = true;
    });
    try {
      final hasil =
          await StokPerTanggal.ambil(tanggal: tanggal, kataKunci: kataKunci);
      if (mounted && generasi == _generasiMuatStokTanggal) {
        setStateIfMounted(() {
          _stokTanggal = hasil;
          _galatStokTanggal = null;
        });
      }
    } catch (e) {
      if (mounted && generasi == _generasiMuatStokTanggal) {
        final pesan = e is ApiException && e.info.pesan.trim().isNotEmpty
            ? e.info.pesan
            : 'Data stok pada tanggal pilihan belum berhasil dimuat. Tanggal pilihan tetap tersimpan; silakan coba lagi.';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(pesan)));
        setStateIfMounted(() => _galatStokTanggal = pesan);
      }
    } finally {
      if (mounted && generasi == _generasiMuatStokTanggal) {
        setStateIfMounted(() => _memuatStokTanggal = false);
      }
    }
  }

  Future<void> _pilihTanggalStok() async {
    final kini = DateTime.now();
    final pilih = await showDatePicker(
      context: context,
      initialDate: _tanggalStok ?? kini,
      firstDate: DateTime(kini.year - 5),
      // Stok masa depan tidak bermakna: tidak ada mutasi setelah hari ini.
      lastDate: kini,
      helpText: 'Tampilkan stok pada tanggal',
    );
    if (pilih == null) return;
    setStateIfMounted(() {
      _tanggalStok = pilih;
      _stokTanggal = null;
      _galatStokTanggal = null;
    });
    await _muatStokTanggal();
  }

  /// Bahan laporan = baris `stok_per_tanggal` yang SUDAH tersaring server
  /// (kata kunci + tanggal), jadi yang diekspor persis yang tampil.
  Future<HasilStokTanggal?> _bahanLaporan() async {
    if (_stokTanggal != null) return _stokTanggal;
    // Pratinjau/ekspor setelah kegagalan tetap harus memakai tanggal yang
    // dipilih. Tanpa parameter tanggal, hasilnya diam-diam menjadi stok hari ini.
    final tanggal = _tanggalStok;
    final hasil =
        await StokPerTanggal.ambil(tanggal: tanggal, kataKunci: _kataKunci);
    if (mounted && tanggal == _tanggalStok) {
      setStateIfMounted(() {
        _stokTanggal = hasil;
        _galatStokTanggal = null;
      });
    }
    return hasil;
  }

  String get _subjudulLaporan {
    final k = _kataKunci.trim();
    final tgl = _tanggalStok == null
        ? 'Stok terkini'
        : 'Stok per ${DateFormat('dd/MM/yyyy').format(_tanggalStok!)}';
    var teks = k.isEmpty ? tgl : '$tgl  -  pencarian "$k"';
    // Laporan yang dicetak/diekspor ikut menyandang keterangannya: berkas
    // beredar lepas dari layar, dan pembacanya tidak punya cara lain untuk
    // tahu angkanya berasal dari salinan lama.
    final c = _stokTanggal;
    if (c != null && c.dariCache) {
      teks += c.disimpanPada == null
          ? '  -  dari salinan tersimpan (jaringan terputus)'
          : '  -  dari salinan tersimpan '
              '${DateFormat('dd/MM/yyyy HH:mm').format(c.disimpanPada!)}';
    }
    if (_tanggalStok != null) {
      teks +=
          '  -  nilai memakai harga beli produk saat ini; nilai lampau perkiraan';
    }
    return teks;
  }

  Future<void> _tampilkanRincianStokTanggalFilter(String filter) async {
    final hasil = _stokTanggal;
    if (hasil == null) return;
    final iStok = hasil.kolom.indexWhere((k) => k
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '')
        .startsWith('stok'));
    final barisTampil = hasil.baris
        .where((r) {
          if (iStok < 0 || iStok >= r.length) return true;
          final v = r[iStok];
          final s = v is num
              ? v.toDouble()
              : (double.tryParse('$v'.replaceAll(',', '.')) ?? 0);
          switch (filter) {
            case 'tersedia':
              return s > 0;
            case 'menipis':
              return s > 0 && s <= 5;
            case 'habis':
              return s == 0;
            case 'minus':
              return s < 0;
            default:
              return true;
          }
        })
        .map((r) => r.map<Object?>((c) => c).toList())
        .toList();

    await tampilkanRincianKlikDialog(
      context,
      judul: 'Rincian Stok per Tanggal (${filter.toUpperCase()})',
      subjudul: _subjudulLaporan,
      kolom: hasil.kolom,
      baris: barisTampil,
      ringkasanTeks:
          '${barisTampil.length} produk · Total Nilai: ${hasil.totalNilaiPersediaan == null ? 'Belum lengkap' : _formatRupiah.format(hasil.totalNilaiPersediaan!)}',
    );
  }

  /// Menampilkan jumlah produk dan total nilai untuk tanggal yang dipilih.
  /// Angka berasal dari baris laporan yang sama dengan rincian dan ekspor.
  Widget _ringkasanStokTanggal() {
    final hasil = _stokTanggal;
    final nilai = hasil?.totalNilaiPersediaan;
    final fmtAngka = NumberFormat.decimalPattern('id_ID');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Laporan Ringkasan Persediaan',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              _tanggalStok == null
                  ? ''
                  : DateFormat('dd MMMM yyyy', 'id_ID').format(_tanggalStok!),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_galatStokTanggal != null) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.cloud_off_outlined,
                        color: Theme.of(context).colorScheme.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_galatStokTanggal!,
                          style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onErrorContainer)),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Aksi laporan persediaan',
                      icon: const Icon(Icons.more_vert),
                      onSelected: (aksi) {
                        if (aksi == 'coba_lagi') {
                          unawaited(_muatStokTanggal());
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem<String>(
                          value: 'coba_lagi',
                          child: ListTile(
                            dense: true,
                            leading: Icon(Icons.refresh),
                            title: Text('Coba Lagi'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(spacing: 12, runSpacing: 8, children: [
              _KartuRingkasanStok(
                label: 'Jumlah Produk',
                nilai: _memuatStokTanggal
                    ? 'Memuat…'
                    : hasil == null
                        ? 'Belum tersedia'
                        : fmtAngka.format(hasil.jumlahProduk),
                ikon: Icons.inventory_2_outlined,
                onTap: hasil == null
                    ? null
                    : () => _tampilkanRincianStokTanggalFilter('semua'),
              ),
              _KartuRingkasanStok(
                label: 'Stok Tersedia (> 0)',
                nilai: _memuatStokTanggal
                    ? 'Memuat…'
                    : hasil == null
                        ? '-'
                        : fmtAngka.format(hasil.jumlahStokTersedia),
                ikon: Icons.check_circle_outline,
                onTap: hasil == null
                    ? null
                    : () => _tampilkanRincianStokTanggalFilter('tersedia'),
              ),
              _KartuRingkasanStok(
                label: 'Stok Menipis (1–5)',
                nilai: _memuatStokTanggal
                    ? 'Memuat…'
                    : hasil == null
                        ? '-'
                        : fmtAngka.format(hasil.jumlahStokMenipis),
                ikon: Icons.warning_amber_outlined,
                onTap: hasil == null
                    ? null
                    : () => _tampilkanRincianStokTanggalFilter('menipis'),
              ),
              _KartuRingkasanStok(
                label: 'Stok Habis (0)',
                nilai: _memuatStokTanggal
                    ? 'Memuat…'
                    : hasil == null
                        ? '-'
                        : fmtAngka.format(hasil.jumlahStokHabis),
                ikon: Icons.remove_shopping_cart_outlined,
                onTap: hasil == null
                    ? null
                    : () => _tampilkanRincianStokTanggalFilter('habis'),
              ),
              if ((hasil?.jumlahStokMinus ?? 0) > 0)
                _KartuRingkasanStok(
                  label: 'Stok Minus (< 0)',
                  nilai: fmtAngka.format(hasil!.jumlahStokMinus),
                  ikon: Icons.trending_down_outlined,
                  onTap: () => _tampilkanRincianStokTanggalFilter('minus'),
                ),
              _KartuRingkasanStok(
                label: 'Total Nilai Persediaan',
                nilai: _memuatStokTanggal
                    ? 'Memuat…'
                    : nilai == null
                        ? 'Belum lengkap'
                        : _formatRupiah.format(nilai),
                ikon: Icons.account_balance_wallet_outlined,
                onTap: hasil == null
                    ? null
                    : () => _tampilkanRincianStokTanggalFilter('semua'),
              ),
            ]),
            const SizedBox(height: 10),
            Text(
              'Nilai dihitung dari stok pada tanggal pilihan dan harga beli produk saat ini; nilai dapat menjadi perkiraan untuk tanggal lampau. Jika harga beli belum tersedia, total ditandai belum lengkap, bukan diganti dengan harga jual. Klik kartu di atas untuk melihat rincian dan unduh Excel atau cetak PDF.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _aturAtauPreviewLaporan({required bool preview}) async {
    setStateIfMounted(() => _menyiapkanLaporan = true);
    try {
      final bahan = await _bahanLaporan();
      if (bahan == null || !mounted) return;
      final data = bahan.keLaporan(
          judul: 'Laporan Stok Produk', subjudul: _subjudulLaporan);
      final model = await DynamicReportDesigner.show(context,
          data: data, initial: _modelLaporan, initialTab: preview ? 0 : 1);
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

  Future<void> _eksporLaporan(String format) async {
    setStateIfMounted(() => _menyiapkanLaporan = true);
    try {
      final bahan = await _bahanLaporan();
      if (bahan == null || !mounted) return;
      final data = bahan.keLaporan(
          judul: 'Laporan Stok Produk', subjudul: _subjudulLaporan);
      final model = _modelLaporan ?? DynamicReportModel.fromData(data);
      _modelLaporan = model;
      final slug = _tanggalStok == null
          ? 'stok-produk'
          : 'stok-produk-${DateFormat('yyyyMMdd').format(_tanggalStok!)}';
      if (format == 'pdf') {
        if (!mounted) return;
        await DynamicReportDesigner.exportPdf(
            data, model, '$slug.pdf', context: context);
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

  /// Bilah filter tanggal + ekspor laporan.
  Widget _bilahStokDanLaporan() {
    final sibuk = _menyiapkanLaporan || _memuatStokTanggal;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: sibuk ? null : _pilihTanggalStok,
          icon: const Icon(Icons.event_outlined, size: 18),
          label: Text(_tanggalStok == null
              ? 'Stok terkini'
              : 'Stok per ${DateFormat('dd/MM/yyyy').format(_tanggalStok!)}'),
        ),
        if (_tanggalStok != null)
          IconButton(
            tooltip: 'Kembali ke stok terkini',
            onPressed: sibuk
                ? null
                : () {
                    _generasiMuatStokTanggal++;
                    setStateIfMounted(() {
                      _tanggalStok = null;
                      _stokTanggal = null;
                      _galatStokTanggal = null;
                      _memuatStokTanggal = false;
                    });
                  },
            icon: const Icon(Icons.clear, size: 18),
          ),
        if (_memuatStokTanggal)
          const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2)),
        // Angka dari salinan tersimpan WAJIB ditandai: stok lama yang disangka
        // terkini lebih berbahaya daripada tidak ada angka sama sekali.
        if (_stokTanggal?.dariCache == true)
          Tooltip(
            message: _stokTanggal?.disimpanPada == null
                ? 'Angka dari salinan tersimpan (jaringan terputus).'
                : 'Salinan tersimpan '
                    '${DateFormat('dd/MM/yyyy HH:mm').format(_stokTanggal!.disimpanPada!)}.',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border:
                    Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.cloud_off_outlined,
                    size: 14, color: AppColors.warning),
                const SizedBox(width: 6),
                Text(
                  _stokTanggal?.disimpanPada == null
                      ? 'Salinan tersimpan'
                      : 'Salinan ${DateFormat('dd/MM HH:mm').format(_stokTanggal!.disimpanPada!)}',
                  style:
                      const TextStyle(fontSize: 12, color: AppColors.warning),
                ),
              ]),
            ),
          ),
        const SizedBox(width: 4),
        AksiToolbarMenu(
          tooltip: 'Aksi laporan persediaan',
          aksi: [
            AksiBaris(
              ikon: Icons.visibility_outlined,
              label: 'Preview',
              onTap:
                  sibuk ? null : () => _aturAtauPreviewLaporan(preview: true),
            ),
            AksiBaris(
              ikon: Icons.tune,
              label: 'Atur Model',
              onTap:
                  sibuk ? null : () => _aturAtauPreviewLaporan(preview: false),
            ),
            AksiBaris(
              ikon: Icons.picture_as_pdf_outlined,
              label: 'PDF',
              onTap: sibuk ? null : () => _eksporLaporan('pdf'),
            ),
            AksiBaris(
              ikon: Icons.table_view_outlined,
              label: 'Excel',
              onTap: sibuk ? null : () => _eksporLaporan('excel'),
            ),
            AksiBaris(
              ikon: Icons.description_outlined,
              label: 'Word',
              onTap: sibuk ? null : () => _eksporLaporan('word'),
            ),
          ],
        ),
      ],
    );
  }

  /// Widget pemilih filter Pemasok Utama di atas daftar produk.
  Widget _pemilihFilterPemasok() {
    final aktif = _filterPemasok != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: aktif
            ? AppColors.primary.withValues(alpha: 0.1)
            : Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: aktif ? AppColors.primary : AppColors.borderOf(context),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.local_shipping_outlined,
            size: 16,
            color:
                aktif ? AppColors.primary : AppColors.textSecondaryOf(context),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: _tampilkanDialogPilihPemasok,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _filterPemasok == null
                        ? 'Pemasok Utama: Semua'
                        : 'Pemasok Utama: $_filterPemasok',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: aktif ? FontWeight.w600 : FontWeight.normal,
                      color: aktif
                          ? AppColors.primary
                          : Theme.of(context).textTheme.bodyMedium?.color,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.arrow_drop_down,
                    size: 18,
                    color: aktif
                        ? AppColors.primary
                        : AppColors.textSecondaryOf(context),
                  ),
                ],
              ),
            ),
          ),
          if (aktif) ...[
            const SizedBox(width: 4),
            InkWell(
              onTap: () {
                setStateIfMounted(() {
                  _filterPemasok = null;
                  _halaman = 0;
                });
                _muatSemua();
              },
              borderRadius: BorderRadius.circular(12),
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(
                  Icons.cancel,
                  size: 16,
                  color: Colors.deepOrange,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _tampilkanDialogPilihPemasok() async {
    final setPemasok = <String>{
      ..._daftarSemuaPemasok,
      for (final p in _semuaProduk)
        if (p.pemasokNama.trim().isNotEmpty) p.pemasokNama.trim(),
    };
    try {
      final lokal = await CoreDb.instance
          .daftarPemasokCache(tokoId: Sesi.instance.idTokoTerpilih);
      setPemasok.addAll(lokal);
    } catch (_) {}
    final daftar = setPemasok.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    if (!mounted) return;

    final terpilih = await showDialog<String?>(
      context: context,
      builder: (ctx) => _DialogPilihPemasok(
        pemasokSaatIni: _filterPemasok,
        daftarPemasok: daftar,
      ),
    );

    if (terpilih != null) {
      final nilai = terpilih == '__SEMUA__' ? null : terpilih;
      if (nilai != _filterPemasok) {
        setStateIfMounted(() {
          _filterPemasok = nilai;
          _halaman = 0;
        });
        await _muatSemua();
      }
    }
  }

  void _geserBarKategori(double delta) {
    if (!_scrollKategoriCtrl.hasClients) return;
    final pos = _scrollKategoriCtrl.position;
    final target = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    _scrollKategoriCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _pemilihFilterKategori() {
    final aktif = _kategoriTerpilih != null;
    String namaTerpilih = 'Semua';
    if (aktif) {
      for (final k in _kategori) {
        if (k.id == _kategoriTerpilih) {
          namaTerpilih = k.nama;
          break;
        }
      }
    }
    final labelJumlah =
        !aktif && _kategori.isNotEmpty ? 'Semua (${_kategori.length})' : namaTerpilih;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: aktif
            ? AppColors.primary.withValues(alpha: 0.1)
            : Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: aktif ? AppColors.primary : AppColors.borderOf(context),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.category_outlined,
            size: 16,
            color:
                aktif ? AppColors.primary : AppColors.textSecondaryOf(context),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: _tampilkanDialogPilihKategori,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Kategori: $labelJumlah',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: aktif ? FontWeight.w600 : FontWeight.normal,
                      color: aktif
                          ? AppColors.primary
                          : Theme.of(context).textTheme.bodyMedium?.color,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.arrow_drop_down,
                    size: 18,
                    color: aktif
                        ? AppColors.primary
                        : AppColors.textSecondaryOf(context),
                  ),
                ],
              ),
            ),
          ),
          if (aktif) ...[
            const SizedBox(width: 4),
            InkWell(
              onTap: () {
                setStateIfMounted(() {
                  _kategoriTerpilih = null;
                  _halaman = 0;
                });
                _muatSemua();
              },
              borderRadius: BorderRadius.circular(12),
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(
                  Icons.cancel,
                  size: 16,
                  color: Colors.deepOrange,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _tampilkanDialogPilihKategori() async {
    final cariCtrl = TextEditingController();
    final dipilih = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) {
          final q = cariCtrl.text.trim().toLowerCase();
          final tersaring = q.isEmpty
              ? _kategori
              : _kategori
                  .where((k) => k.nama.toLowerCase().contains(q))
                  .toList();
          return AlertDialog(
            title: Text(
              'Pilih Kategori Produk (${_kategori.length})',
              style:
                  const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
            ),
            content: SizedBox(
              width: 420,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    controller: cariCtrl,
                    autofocus: true,
                    onChanged: (_) => setDialog(() {}),
                    decoration: InputDecoration(
                      hintText: 'Cari nama kategori...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: cariCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () {
                                cariCtrl.clear();
                                setDialog(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: tersaring.length + 1,
                      itemBuilder: (ctx, idx) {
                        if (idx == 0) {
                          final semuaAktif = _kategoriTerpilih == null;
                          return ListTile(
                            dense: true,
                            selected: semuaAktif,
                            leading: Icon(
                              semuaAktif
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: 18,
                            ),
                            title: const Text('Semua Kategori',
                                style: TextStyle(fontWeight: FontWeight.w600)),
                            onTap: () => Navigator.pop(ctx, -1),
                          );
                        }
                        final kat = tersaring[idx - 1];
                        final aktif = _kategoriTerpilih == kat.id;
                        return ListTile(
                          dense: true,
                          selected: aktif,
                          leading: Icon(
                            aktif
                                ? Icons.check_circle
                                : Icons.label_outline,
                            size: 18,
                          ),
                          title: Text(kat.nama),
                          onTap: () => Navigator.pop(ctx, kat.id),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Tutup'),
              ),
            ],
          );
        },
      ),
    );
    cariCtrl.dispose();
    if (dipilih != null && mounted) {
      final target = dipilih < 0 ? null : dipilih;
      if (target != _kategoriTerpilih) {
        setStateIfMounted(() {
          _kategoriTerpilih = target;
          _halaman = 0;
        });
        await _muatSemua();
      }
    }
  }

  Future<void> _bukaFormProduk({Produk? produk}) async {
    // Daftar relasi resep/ekstra bukan tabel utama, namun tetap dimuat secara
    // terukur (maks. 100 per jenis) agar paging katalog 15 baris tidak membuat
    // pilihan Bahan/Ekstra hanya berisi produk pada halaman yang sedang terlihat.
    final pilihanRelasi = <int, Produk>{for (final p in _semuaProduk) p.id: p};
    final idTokoForm = Sesi.instance.idTokoTerpilih;
    try {
      final barisJual = await CoreDb.instance.produkCacheMaster(
        tokoId: idTokoForm,
        jenisItem: 'JUAL',
        limit: 300,
      );
      for (final b in barisJual) {
        final p = Produk.fromJson(Produk.cacheRowKeJson(b));
        pilihanRelasi[p.id] = p;
      }
    } catch (_) {}
    for (final jenis in const ['BAHAN', 'EKSTRA', 'JUAL']) {
      try {
        final hasil = await ApiClient.instance.aksi('katalog', {
          'page': 1,
          'page_size': 100,
          'jenisItem': jenis,
          if (idTokoForm != null) 'toko_id': idTokoForm,
        });
        for (final raw in (hasil['produk'] as List?) ?? const []) {
          final p = Produk.fromJson(raw as Map<String, dynamic>);
          pilihanRelasi[p.id] = p;
        }
      } catch (_) {
        // Form tetap dapat dibuka memakai data halaman aktif bila jaringan
        // untuk data pilihan tambahan sedang terganggu.
      }
    }
    final pilihanUom = <Map<String, dynamic>>[];
    try {
      // Kunci cache TERPISAH dari keranjang: daftar ini sengaja memuat
      // satuan NONAKTIF supaya produk lama yang masih memakainya tetap
      // dapat disunting tanpa satuannya hilang diam-diam saat disimpan.
      final hasil = await MasterOffline.daftarDenganCache(
        'uom_list',
        {
          'keyword': '',
          'page': 1,
          'page_size': 500,
          'termasuk_nonaktif': true,
        },
        'master:uom:termasuk_nonaktif',
      );
      for (final raw in (hasil['data'] as List?) ?? const []) {
        pilihanUom.add(Map<String, dynamic>.from(raw as Map));
      }
    } catch (_) {
      // Form tetap dibuka. Validator UOM akan memberi petunjuk yang dapat
      // dilakukan user bila daftar master belum berhasil dimuat.
    }
    final setPemasok = <String>{
      ..._daftarSemuaPemasok,
      for (final p in _semuaProduk)
        if (p.pemasokNama.trim().isNotEmpty) p.pemasokNama.trim(),
    };
    try {
      final lokal = await CoreDb.instance
          .daftarPemasokCache(tokoId: Sesi.instance.idTokoTerpilih);
      setPemasok.addAll(lokal);
    } catch (_) {}
    final daftarPemasokTerurut = setPemasok.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    if (!mounted) return;
    final tersimpan = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FormProduk(
          produk: produk,
          kategori: _kategori,
          kebijakanRetur: _kebijakanRetur.where((e) => e.aktif).toList(),
          pilihanUom: pilihanUom,
          semuaProduk: pilihanRelasi.values.toList(),
          daftarPemasok: daftarPemasokTerurut),
    );
    if (tersimpan == true) {
      await _muatSemua();
    }
  }

  /// Dialog "Riwayat Data" per baris produk (AuditTrails/Envers, entitas
  /// 'produk') -- tombol ikon jam di tiap baris daftar.
  void _riwayatProduk(Produk p) =>
      tampilkanRiwayatData(context, entitas: 'produk', id: p.id, judul: p.nama);

  Future<void> _bukaFormKebijakan({KebijakanRetur? kebijakan}) async {
    final tersimpan = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FormKebijakanRetur(kebijakan: kebijakan),
    );
    if (tersimpan == true) await _muatSemua();
  }

  Future<void> _hapusKebijakan(KebijakanRetur k) async {
    final ya = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Hapus Kebijakan Retur?'),
        content: Text(
            'Kebijakan "${k.nama}" akan dihapus. Kebijakan yang masih dipakai produk tidak dapat dihapus.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Hapus')),
        ],
      ),
    );
    if (ya != true || !mounted) return;
    try {
      // Alur "lokal dulu" ber-indikator animasi (prosesSimpanMaster):
      // antre -> coba kirim -> tutup dialog (offline pun langsung lanjut).
      await prosesSimpanMaster(
        context,
        aksi: 'kebijakan_retur_hapus',
        body: {'id': k.id},
        kunci: 'kebijakan_retur:${k.id}',
        cacheKey: 'master:kebijakan_retur',
        rowLokal: {'id': k.id},
        hapusLokal: true,
      );
      await _muatSemua();
    } catch (e) {
      if (mounted) {
        snackbarGalat(context, e);
      }
    }
  }

  /// Isi "Nama Pemasok Utama" produk yang MASIH kosong dari penerimaan barang
  /// (kulakan) terakhir tiap produk. Dua langkah: pratinjau dulu supaya jumlah
  /// yang akan tersentuh terlihat sebelum apa pun disimpan.
  ///
  /// Satuan TIDAK ikut diisi -- tidak ada satu pun tabel yang mencatatnya di
  /// luar impor Excel, jadi tidak ada sumber untuk ditarik.
  Future<void> _isiPemasokDariKulakan() async {
    try {
      final pratinjau = await ApiClient.instance
          .aksi('produk_isi_pemasok_dari_kulakan', {'pratinjau': true});
      final kandidat = (pratinjau['kandidat'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      if (kandidat == 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Tidak ada produk yang bisa diisi: pemasoknya sudah terisi, '
                'atau belum pernah ada penerimaan barang.')));
        return;
      }
      final lanjut = await showDialog<bool>(
        context: context,
        builder: (dctx) => AlertDialog(
          title: const Text('Isi Pemasok dari Kulakan'),
          content: Text(
              '$kandidat produk yang pemasoknya masih kosong akan diisi dari '
              'penerimaan barang terakhir masing-masing.\n\n'
              'Produk yang pemasoknya sudah terisi tidak akan diubah.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dctx, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(dctx, true),
                child: const Text('Isi Sekarang')),
          ],
        ),
      );
      if (lanjut != true) return;
      final hasil = await ApiClient.instance
          // ONLINE-ONLY: pratinjau & komit adalah sepasang. Yang disetujui pengguna
          // adalah hasil hitungan server barusan; menunda komitnya membuat pasangan
          // itu bisa tidak cocok lagi.
          .aksi('produk_isi_pemasok_dari_kulakan', {'pratinjau': false});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${hasil['description'] ?? 'Selesai.'}')));
      await _muatSemua();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal mengisi pemasok: $e')));
    }
  }

  /// Bersihkan Duplikat -- preview (`produk_duplikat_cari`) lalu konfirmasi
  /// hapus (`produk_duplikat_hapus`), keduanya digerbang server-side ke
  /// admin/supervisor toko. `jenis` menentukan kunci pencocokan duplikat.
  Future<void> _bersihkanDuplikat(String jenis, String label) async {
    Map<String, dynamic> hasil;
    try {
      hasil = await ApiClient.instance
          .aksi('produk_duplikat_cari', {'jenis': jenis});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memeriksa duplikat: $e')));
      }
      return;
    }
    final grup = ((hasil['grup'] as List?) ?? []).cast<Map<String, dynamic>>();
    if (grup.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Tidak ada produk duplikat ($label).')));
      }
      return;
    }
    if (!mounted) return;
    final konfirmasi = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('${grup.length} Grup Duplikat ($label)'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    'Total ${hasil['totalProdukTerlibat'] ?? 0} produk terlibat. Produk dgn transaksi terbanyak (atau id terlama) akan dipertahankan, sisanya digabung & dihapus.'),
                const Divider(height: 20),
                ...grup.take(10).map((g) {
                  final items = ((g['items'] as List?) ?? [])
                      .cast<Map<String, dynamic>>();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Kunci: ${g['kunci']}',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12)),
                        ...items.map((it) => Text(
                            '  • ${it['nama']} (${it['kode']}) -- stok ${it['stok']}, transaksi ${it['jumlahTransaksi']}',
                            style: const TextStyle(fontSize: 11))),
                      ],
                    ),
                  );
                }),
                if (grup.length > 10)
                  Text('... dan ${grup.length - 10} grup lainnya.',
                      style: const TextStyle(
                          fontSize: 11, fontStyle: FontStyle.italic)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Gabung & Hapus')),
        ],
      ),
    );
    if (konfirmasi != true) return;
    try {
      final hasilHapus = await ApiClient.instance
          .aksi('produk_duplikat_hapus', {'jenis': jenis});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(hasilHapus['description']?.toString() ??
                'Duplikat berhasil dibersihkan.')));
      }
      await _muatSemua();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal membersihkan: $e')));
      }
    }
  }

  Future<void> _bukaImporExcel() async {
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ImporExcelProdukScreen()));
    await _muatSemua();
  }

  /// "Unduh Excel" (spec §Produk, khusus supervisor/admin -- gerbang SAMA
  /// dgn `produk_simpan` di server) -- format identik "Daftar Barang dan
  /// Jasa" (Accurate) yg bisa diedit lalu diunggah kembali lewat Impor Excel
  /// tanpa menata ulang kolom (lihat JavaDoc `produkEksporExcel` di server).
  Future<void> _eksporExcel() async {
    try {
      final hasil = await ApiClient.instance
          .aksi('produk_ekspor_excel', {'hanya_aktif': true});
      final b64 = hasil['fileBase64'] as String?;
      if (b64 == null || b64.isEmpty) {
        throw Exception('Server tidak mengembalikan berkas.');
      }
      final bytes = base64Decode(b64);
      final namaFile = (hasil['namaFile'] as String?) ?? 'Katalog.xlsx';
      final path = await SimpanBerkasHelper.simpanBytes(
          dialogTitle: 'Simpan Katalog Produk',
          fileName: namaFile,
          bytes: bytes,
          allowedExtensions: ['xlsx']);
      if (path == null) return;
      // Di Desktop, saveFile HANYA mengembalikan path pilihan (belum menulis apa
      // pun) -- mobile sudah menulis via `bytes`, tulis ulang di sini idempoten
      // (byte sama) supaya satu jalur kode bekerja di kedua platform.
      await File(path).writeAsBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Katalog disimpan: $path')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengekspor: $e')));
      }
    }
  }

  Widget _daftarKebijakanRetur() {
    return RefreshIndicator(
      onRefresh: _muatSemua,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
        children: [
          Text(
            'Tentukan aturan retur yang dapat dipilih pada setiap produk. Produk tanpa pilihan khusus otomatis memakai “Tanpa Kebijakan Retur”.',
            style: TextStyle(color: AppColors.textSecondaryOf(context)),
          ),
          const SizedBox(height: 16),
          AppDataTable(
            minWidth: 720,
            emptyText: 'Belum ada Kebijakan Retur.',
            columns: const [
              AppTableColumn('Nama', flex: 2),
              AppTableColumn('Keterangan', flex: 3),
              AppTableColumn('Status', width: 100, align: TextAlign.center),
              AppTableColumn('Aksi', width: 64, align: TextAlign.center),
            ],
            rows: _kebijakanRetur
                .map((k) => AppTableRowData(
                      onTap: Sesi.instance.bolehKelola
                          ? () => _bukaFormKebijakan(kebijakan: k)
                          : null,
                      cells: [
                        AppTableCell.text(k.nama, flex: 2),
                        AppTableCell.text(
                            k.keterangan.isEmpty ? '-' : k.keterangan,
                            flex: 3),
                        AppTableCell(
                            width: 110,
                            align: TextAlign.center,
                            child: StatusPill(
                              label: k.bawaan ? 'Bawaan' : 'Kustom',
                              warna: k.bawaan ? AppColors.primary : AppColors.info,
                            )),
                        AppTableCell(
                            width: 80,
                            align: TextAlign.center,
                            child: AksiBarisMenu(aksi: [
                              AksiBaris(
                                  ikon: Icons.edit_outlined,
                                  label: 'Ubah kebijakan',
                                  onTap: Sesi.instance.bolehKelola
                                      ? () => _bukaFormKebijakan(kebijakan: k)
                                      : null),
                              if (!k.bawaan)
                                AksiBaris(
                                    ikon: Icons.delete_outline,
                                    label: 'Hapus kebijakan',
                                    merusak: true,
                                    onTap: Sesi.instance.bolehKelola
                                        ? () => _hapusKebijakan(k)
                                        : null),
                            ])),
                      ],
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tombolAksi = <AksiBaris>[
      if (Sesi.instance.bolehDataSample)
        AksiBaris(
          ikon: Icons.science_outlined,
          label: _memulaiDataSample
              ? 'Memulai...'
              : 'Sample 1K Supplier + 600 Jenis + 50K Produk',
          onTap: _memulaiDataSample ? null : _mulaiDataSampleProduk,
        ),
      AksiBaris(
        ikon: Icons.sync_alt,
        label: _menyinkronProduk ? 'Menyinkron...' : 'Sinkron Produk',
        onTap: _menyinkronProduk ? null : _sinkronProdukKeLokal,
      ),
      AksiBaris(
        ikon: Icons.sell_outlined,
        label: 'Price Tag',
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PriceTagScreen())),
      ),
      AksiBaris(
        ikon: Icons.download_outlined,
        label: 'Ekspor',
        onTap: _eksporExcel,
      ),
      AksiBaris(
        ikon: Icons.upload_file_outlined,
        label: 'Impor',
        onTap: _bukaImporExcel,
      ),
      if (Sesi.instance.bolehKelola)
        ..._labelJenisDuplikat.entries.map((e) => AksiBaris(
              ikon: Icons.cleaning_services_outlined,
              label: 'Bersihkan: ${e.value}',
              merusak: true,
              onTap: () => _bersihkanDuplikat(e.key, e.value),
            )),
      if (Sesi.instance.bolehKelola)
        AksiBaris(
          ikon: Icons.local_shipping_outlined,
          label: 'Isi Pemasok',
          onTap: _isiPemasokDariKulakan,
        ),
      if (_tabAktif == 0 && _bolehProduk('update'))
        AksiBaris(
          ikon: Icons.playlist_remove,
          label: 'Aksi Massal',
          onTap: _produkHalamanIni.isEmpty ? null : _aksiRelasiMassal,
        ),
      if ((_tabAktif == 0 && _bolehProduk('create')) || _tabAktif == 4)
        AksiBaris(
          ikon: Icons.add,
          label: _tabAktif == 0 ? 'Tambah Produk' : 'Tambah Kebijakan',
          onTap: () =>
              _tabAktif == 0 ? _bukaFormProduk() : _bukaFormKebijakan(),
        ),
      AksiBaris(
        ikon: Icons.refresh,
        label: 'Muat Ulang',
        onTap: _muatSemua,
      ),
    ];
    return DefaultTabController(
        key: ValueKey<int>(_tabAktif),
        length: 6,
        initialIndex: _tabAktif,
        child: AppShell(
          menuAktif: MenuEBisnis.produk,
          judul: 'Manajemen Produk',
          subjudul: 'Kelola katalog produk toko Anda',
          aksiHeader: AksiToolbarMenu(
            aksi: tombolAksi,
            tooltip: 'Aksi manajemen produk',
          ),
          actionsAppBar: [
            const IndikatorSinkronMaster(),
            AksiToolbarMenu(
              aksi: tombolAksi,
              tooltip: 'Aksi manajemen produk',
              modeAppBarMobile: true,
            ),
          ],
          scrollable: false,
          floatingActionButton: null,
          body: Column(children: [
            Material(
              color: Theme.of(context).cardColor,
              child: TabBar(
                isScrollable: true,
                onTap: (i) => setStateIfMounted(() => _tabAktif = i),
                tabs: const [
                  Tab(
                      text: 'Data Produk',
                      icon: Icon(Icons.inventory_2_outlined)),
                  Tab(
                      text: 'Mutasi Barang',
                      icon: Icon(Icons.swap_horiz_outlined)),
                  Tab(
                      text: 'Mutasi Barang per Tanggal',
                      icon: Icon(Icons.date_range_outlined)),
                  Tab(
                      text: 'Rekonsiliasi Stok',
                      icon: Icon(Icons.fact_check_outlined)),
                  Tab(
                      text: 'Kebijakan Retur',
                      icon: Icon(Icons.assignment_return_outlined)),
                  Tab(
                      text: 'Riwayat Perubahan',
                      icon: Icon(Icons.manage_history_outlined)),
                ],
              ),
            ),
            Expanded(
                child: _tabAktif == 1
                    ? const ProdukMutasiBarangTab()
                    : _tabAktif == 2
                        ? const ProdukMutasiBarangTab(
                            key: ValueKey('mutasi_per_tanggal'),
                            modePerTanggalLengkap: true,
                          )
                        : _tabAktif == 3
                            ? const ProdukRekonsiliasiLedgerTab()
                            : _tabAktif == 5
                                ? const ProdukRiwayatPerubahanTab()
                                : _tabAktif == 4
                                    ? (_memuat
                                        ? const Center(
                                            child: CircularProgressIndicator())
                                        : _daftarKebijakanRetur())
                                    : (_memuat && _semuaProduk.isEmpty
                                        ? const Center(
                                            child: CircularProgressIndicator())
                                        : _pesanError != null &&
                                                _semuaProduk.isEmpty
                                            ? Center(
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.all(24),
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      const Icon(
                                                          Icons.error_outline,
                                                          size: 48,
                                                          color: Colors.red),
                                                      const SizedBox(
                                                          height: 12),
                                                      Text(_pesanError!,
                                                          textAlign:
                                                              TextAlign.center),
                                                      AppDetailGalatOpsional(
                                                          detail: detailUntuk(
                                                              _pesanError)),
                                                      const SizedBox(
                                                          height: 16),
                                                      ElevatedButton(
                                                          onPressed: _muatSemua,
                                                          child: const Text(
                                                              'Coba Lagi')),
                                                    ],
                                                  ),
                                                ),
                                              )
                                            : RefreshIndicator(
                                                onRefresh: _muatSemua,
                                                child: ListView(
                                                  padding:
                                                      const EdgeInsets.fromLTRB(
                                                          12, 12, 12, 90),
                                                  children: [
                                                    PenandaDataTersimpan(
                                                        tampil:
                                                            _statistikDariCache),
                                                    if (_pesanError !=
                                                        null) ...[
                                                      Card(
                                                        color: Theme.of(context)
                                                            .colorScheme
                                                            .errorContainer,
                                                        child: Padding(
                                                          padding:
                                                              const EdgeInsets
                                                                  .all(12),
                                                          child: Row(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            children: [
                                                              Icon(
                                                                Icons
                                                                    .cloud_off_outlined,
                                                                color: Theme.of(
                                                                        context)
                                                                    .colorScheme
                                                                    .onErrorContainer,
                                                              ),
                                                              const SizedBox(
                                                                  width: 10),
                                                              Expanded(
                                                                child: Text(
                                                                  _pesanError!,
                                                                  style:
                                                                      TextStyle(
                                                                    color: Theme.of(
                                                                            context)
                                                                        .colorScheme
                                                                        .onErrorContainer,
                                                                  ),
                                                                ),
                                                              ),
                                                              TextButton.icon(
                                                                onPressed: _memuat
                                                                    ? null
                                                                    : _muatSemua,
                                                                icon: const Icon(
                                                                    Icons
                                                                        .refresh_outlined),
                                                                label: const Text(
                                                                    'Coba Lagi'),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 8),
                                                    ],
                                                    if (_tanggalStok != null)
                                                      _ringkasanStokTanggal()
                                                    else if (_statistik != null)
                                                      _KartuStatistik(
                                                        statistik: _statistik!,
                                                        onTap:
                                                            _bukaDetailStatistik,
                                                      ),
                                                    const SizedBox(height: 12),
                                                    AppSearchField(
                                                      controller:
                                                          _controllerCariProduk,
                                                      scanProduk: true,
                                                      debounce: const Duration(
                                                          milliseconds: 350),
                                                      hintText:
                                                          'Cari produk (nama/kode/barcode)...',
                                                      onChanged: (v) {
                                                        setStateIfMounted(() {
                                                          _kataKunci = v;
                                                          _halaman = 0;
                                                        });
                                                        _muatSemua();
                                                        // Stok per tanggal ikut
                                                        // disaring kata kunci, jadi
                                                        // harus ditarik ulang.
                                                        _muatStokTanggal();
                                                      },
                                                    ),
                                                    const SizedBox(height: 10),
                                                    _bilahStokDanLaporan(),
                                                    const SizedBox(height: 10),
                                                    Align(
                                                      alignment:
                                                          Alignment.centerLeft,
                                                      child: SegmentedButton<
                                                          String>(
                                                        segments: const [
                                                          ButtonSegment(
                                                              value: 'SEMUA',
                                                              label: Text(
                                                                  'Semua')),
                                                          ButtonSegment(
                                                              value: 'JUAL',
                                                              label: Text(
                                                                  'Produk')),
                                                          ButtonSegment(
                                                              value: 'BAHAN',
                                                              label: Text(
                                                                  'Bahan')),
                                                          ButtonSegment(
                                                              value: 'EKSTRA',
                                                              label: Text(
                                                                  'Ekstra')),
                                                          ButtonSegment(
                                                              value: 'PAKET',
                                                              label: Text(
                                                                  'Produk Paket')),
                                                        ],
                                                        selected: {
                                                          _filterJenisItem
                                                        },
                                                        onSelectionChanged:
                                                            (s) {
                                                          setStateIfMounted(() {
                                                            _filterJenisItem =
                                                                s.first;
                                                            _halaman = 0;
                                                          });
                                                          _muatSemua();
                                                        },
                                                      ),
                                                    ),
                                                    const SizedBox(height: 10),
                                                    Wrap(
                                                      spacing: 8,
                                                      runSpacing: 8,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        _pemilihFilterPemasok(),
                                                        _pemilihFilterKategori(),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 10),
                                                    SizedBox(
                                                      height: 40,
                                                      child: Row(
                                                        children: [
                                                          if (_kategori.length >
                                                              4)
                                                            IconButton(
                                                              visualDensity:
                                                                  VisualDensity
                                                                      .compact,
                                                              padding:
                                                                  EdgeInsets
                                                                      .zero,
                                                              constraints:
                                                                  const BoxConstraints(
                                                                      minWidth:
                                                                          28,
                                                                      minHeight:
                                                                          32),
                                                              tooltip:
                                                                  'Geser kategori ke kiri',
                                                              icon: const Icon(
                                                                  Icons
                                                                      .chevron_left,
                                                                  size: 20),
                                                              onPressed: () =>
                                                                  _geserBarKategori(
                                                                      -320),
                                                            ),
                                                          Expanded(
                                                            child: Listener(
                                                              onPointerSignal:
                                                                  (event) {
                                                                if (event
                                                                        is PointerScrollEvent &&
                                                                    _scrollKategoriCtrl
                                                                        .hasClients) {
                                                                  final delta = event
                                                                              .scrollDelta
                                                                              .dx !=
                                                                          0
                                                                      ? event
                                                                          .scrollDelta
                                                                          .dx
                                                                      : event
                                                                          .scrollDelta
                                                                          .dy;
                                                                  final pos =
                                                                      _scrollKategoriCtrl
                                                                          .position;
                                                                  _scrollKategoriCtrl.jumpTo(
                                                                      (pos.pixels +
                                                                              delta)
                                                                          .clamp(
                                                                              0.0,
                                                                              pos.maxScrollExtent));
                                                                }
                                                              },
                                                              child: ListView(
                                                                controller:
                                                                    _scrollKategoriCtrl,
                                                                scrollDirection:
                                                                    Axis.horizontal,
                                                                children: [
                                                                  Padding(
                                                                    padding:
                                                                        const EdgeInsets
                                                                            .only(
                                                                            right:
                                                                                8),
                                                                    child:
                                                                        ChoiceChip(
                                                                      label: const Text(
                                                                          'Semua'),
                                                                      selected:
                                                                          _kategoriTerpilih ==
                                                                              null,
                                                                      onSelected:
                                                                          (_) {
                                                                        setStateIfMounted(
                                                                            () {
                                                                          _kategoriTerpilih =
                                                                              null;
                                                                          _halaman =
                                                                              0;
                                                                        });
                                                                        _muatSemua();
                                                                      },
                                                                    ),
                                                                  ),
                                                                  ..._kategori.map(
                                                                      (k) =>
                                                                          Padding(
                                                                            padding: const EdgeInsets.only(right: 8),
                                                                            child: ChoiceChip(
                                                                              label: Text(k.nama),
                                                                              selected: _kategoriTerpilih == k.id,
                                                                              onSelected: (_) {
                                                                                setStateIfMounted(() {
                                                                                  _kategoriTerpilih = k.id;
                                                                                  _halaman = 0;
                                                                                });
                                                                                _muatSemua();
                                                                              },
                                                                            ),
                                                                          )),
                                                                ],
                                                              ),
                                                            ),
                                                          ),
                                                          if (_kategori.length >
                                                              4)
                                                            IconButton(
                                                              visualDensity:
                                                                  VisualDensity
                                                                      .compact,
                                                              padding:
                                                                  EdgeInsets
                                                                      .zero,
                                                              constraints:
                                                                  const BoxConstraints(
                                                                      minWidth:
                                                                          28,
                                                                      minHeight:
                                                                          32),
                                                              tooltip:
                                                                  'Geser kategori ke kanan',
                                                              icon: const Icon(
                                                                  Icons
                                                                      .chevron_right,
                                                                  size: 20),
                                                              onPressed: () =>
                                                                  _geserBarKategori(
                                                                      320),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(height: 12),
                                                    BannerPerubahanServer(
                                                      key: ValueKey(
                                                          'perubahan:$_versiPerubahan'),
                                                      baru: _idBaru.length,
                                                      berubah:
                                                          _idBerubah.length,
                                                      dihapus: _jumlahHapus,
                                                    ),
                                                    if (_memuat) ...[
                                                      const LinearProgressIndicator(
                                                          minHeight: 2),
                                                      const SizedBox(
                                                          height: 10),
                                                    ],
                                                    if (_produkTersaring
                                                        .isEmpty)
                                                      const Padding(
                                                        padding: EdgeInsets
                                                            .symmetric(
                                                                vertical: 40),
                                                        child: Center(
                                                            child: Text(
                                                                'Belum ada produk.')),
                                                      )
                                                    else
                                                      LayoutBuilder(
                                                        builder: (context, constraints) => constraints
                                                                    .maxWidth >=
                                                                kAmbangLebarDesktop
                                                            ? _TabelProduk(
                                                                produkList:
                                                                    _produkHalamanIni,
                                                                stokPerKode:
                                                                    _stokTanggal
                                                                        ?.stokPerKode,
                                                                stokTanggalBelumTersedia:
                                                                    _tanggalStok != null &&
                                                                        _stokTanggal ==
                                                                            null,
                                                                idBaru: _idBaru,
                                                                idBerubah:
                                                                    _idBerubah,
                                                                onTap: (p) =>
                                                                    _bukaFormProduk(
                                                                        produk:
                                                                            p),
                                                                onRiwayat:
                                                                    _riwayatProduk)
                                                            : Column(
                                                                children: _produkHalamanIni
                                                                    .map((p) => _BarisProduk(
                                                                        produk: p,
                                                                        stokTanggal: _stokTanggal?.stokPerKode[p.kode],
                                                                        stokTanggalBelumTersedia: _tanggalStok != null && _stokTanggal == null,
                                                                        idBaru: _idBaru,
                                                                        idBerubah: _idBerubah,
                                                                        onTap: () => _bukaFormProduk(produk: p),
                                                                        onRiwayat: () => _riwayatProduk(p)))
                                                                    .toList()),
                                                      ),
                                                    if (_totalProduk >
                                                        _itemPerHalaman)
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                vertical: 12),
                                                        child: Row(
                                                          mainAxisAlignment:
                                                              MainAxisAlignment
                                                                  .center,
                                                          children: [
                                                            IconButton(
                                                              icon: const Icon(Icons
                                                                  .chevron_left),
                                                              onPressed:
                                                                  _halaman > 0
                                                                      ? () {
                                                                          setStateIfMounted(() =>
                                                                              _halaman--);
                                                                          _muatSemua();
                                                                        }
                                                                      : null,
                                                            ),
                                                            Text(
                                                                'Halaman ${_halaman + 1} / $_totalHalaman'),
                                                            IconButton(
                                                              icon: const Icon(Icons
                                                                  .chevron_right),
                                                              onPressed: _halaman <
                                                                      _totalHalaman -
                                                                          1
                                                                  ? () {
                                                                      setStateIfMounted(
                                                                          () =>
                                                                              _halaman++);
                                                                      _muatSemua();
                                                                    }
                                                                  : null,
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ))),
          ]),
        ));
  }
}

/// Kartu ringkasan kecil yang dapat membungkus ke baris berikutnya pada layar
/// sempit, sehingga nominal dan keterangannya tetap terbaca.
class _KartuRingkasanStok extends StatelessWidget {
  final String label;
  final String nilai;
  final IconData ikon;
  final VoidCallback? onTap;

  const _KartuRingkasanStok({
    required this.label,
    required this.nilai,
    required this.ikon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 240,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(ikon, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 3),
                      Text(nilai,
                          style: Theme.of(context).textTheme.titleMedium,
                          softWrap: true),
                    ],
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.open_in_new,
                      size: 15,
                      color: AppColors.primary.withValues(alpha: 0.7)),
              ],
            ),
          ),
        ),
      );
}

class _KartuStatistik extends StatelessWidget {
  final Map<String, dynamic> statistik;
  final void Function(String tipe, String judul) onTap;
  const _KartuStatistik({
    required this.statistik,
    required this.onTap,
  });

  static const double _tinggiKartu = 96;

  @override
  Widget build(BuildContext context) {
    final item = <(IconData, String, String, Color, String)>[
      (
        Icons.inventory_2_outlined,
        'Total',
        '${statistik['totalProduk'] ?? 0}',
        AppColors.primary,
        'total',
      ),
      (
        Icons.check_circle_outline,
        'Aktif',
        '${statistik['totalAktif'] ?? 0}',
        AppColors.success,
        'aktif',
      ),
      (
        Icons.pause_circle_outline,
        'Nonaktif',
        '${statistik['totalNonaktif'] ?? 0}',
        AppColors.textSecondaryOf(context),
        'nonaktif',
      ),
      (
        Icons.remove_shopping_cart_outlined,
        'Stok Habis',
        '${statistik['stokHabis'] ?? 0}',
        AppColors.danger,
        'stokHabis',
      ),
      (
        Icons.trending_down_outlined,
        'Stok Minus',
        '${statistik['stokMinus'] ?? 0}',
        const Color(0xFFB91C1C),
        'stokMinus',
      ),
      (
        Icons.warning_amber_outlined,
        'Stok Rendah',
        '${statistik['stokRendah'] ?? 0}',
        AppColors.warning,
        'stokRendah',
      ),
      (
        Icons.payments_outlined,
        'Nilai Stok',
        _formatRupiah.format((statistik['totalNilaiStok'] as num?) ?? 0),
        AppColors.teal,
        'nilaiStok',
      ),
    ];
    return SizedBox(
      height: _tinggiKartu,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: item.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final (icon, label, nilai, warna, tipe) = item[i];
          return SizedBox(
              width: 190,
              height: _tinggiKartu,
              child: AppKpiCard(
                icon: icon,
                warna: warna,
                nilai: nilai,
                label: label,
                tooltip: 'Lihat daftar produk $label',
                onTap: () => onTap(tipe, label),
              ));
        },
      ),
    );
  }
}

class _DialogDetailStatistikProduk extends StatefulWidget {
  final String tipe;
  final String judul;
  final int? tokoId;

  const _DialogDetailStatistikProduk({
    required this.tipe,
    required this.judul,
    required this.tokoId,
  });

  @override
  State<_DialogDetailStatistikProduk> createState() =>
      _DialogDetailStatistikProdukState();
}

class _DialogDetailStatistikProdukState
    extends State<_DialogDetailStatistikProduk> {
  bool _memuat = true;
  bool _mengekspor = false;
  String? _error;
  List<Map<String, dynamic>> _produk = const [];
  int _barisPerHalaman = 15;
  int _halaman = 0;

  int get _jumlahHalaman => _produk.isEmpty
      ? 1
      : ((_produk.length + _barisPerHalaman - 1) ~/ _barisPerHalaman);

  void _keHalaman(int halaman) {
    setState(() => _halaman = halaman.clamp(0, _jumlahHalaman - 1));
  }

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setState(() {
      _memuat = true;
      _error = null;
    });
    try {
      final hasil = await ApiClient.instance.aksi('produk_statistik_detail', {
        'tipe': widget.tipe,
        if (widget.tokoId != null) 'toko_id': widget.tokoId,
      });
      if (!mounted) return;
      setState(() {
        _produk = ((hasil['produk'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
        _halaman = 0;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _memuat = false);
    }
  }

  String _tanggal(dynamic value) {
    final teks = '${value ?? ''}'.trim();
    if (teks.isEmpty) return 'Belum pernah';
    final parsed = DateTime.tryParse(teks);
    return parsed == null
        ? teks
        : DateFormat('dd/MM/yyyy HH:mm').format(parsed.toLocal());
  }

  String _keterangan(Map<String, dynamic> row) {
    final keterangan = '${row['keterangan'] ?? ''}'.trim();
    final alasan = '${row['alasanStok'] ?? ''}'.trim();
    if (keterangan.isEmpty) return alasan.isEmpty ? '-' : alasan;
    if (alasan.isEmpty) return keterangan;
    return '$keterangan — $alasan';
  }

  DynamicReportData _dataLaporan() => DynamicReportData(
        title: 'Daftar Produk — ${widget.judul}',
        subtitle:
            '${_produk.length} produk · dibuat ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}',
        columns: const [
          DynamicReportColumn('kode', 'Kode'),
          DynamicReportColumn('barcode', 'Barcode'),
          DynamicReportColumn('nama', 'Nama'),
          DynamicReportColumn('hargaJual', 'Harga Jual', numeric: true),
          DynamicReportColumn('hargaBeli', 'Harga Beli', numeric: true),
          DynamicReportColumn('stok', 'Stok', numeric: true),
          DynamicReportColumn('stokMinimal', 'Stok Minimal', numeric: true),
          DynamicReportColumn('terakhirPengadaan', 'Terakhir Pengadaan'),
          DynamicReportColumn('keterangan', 'Keterangan'),
        ],
        rows: _produk
            .map((row) => <String, dynamic>{
                  'kode': '${row['kode'] ?? ''}',
                  'barcode': '${row['barcode'] ?? ''}',
                  'nama': '${row['nama'] ?? ''}',
                  'hargaJual': (row['hargaJual'] as num?) ?? 0,
                  'hargaBeli': (row['hargaBeli'] as num?) ?? 0,
                  'stok': (row['stok'] as num?) ?? 0,
                  'stokMinimal': (row['stokMinimal'] as num?) ?? 0,
                  'terakhirPengadaan': _tanggal(row['terakhirPengadaan']),
                  'keterangan': _keterangan(row),
                })
            .toList(),
      );

  Future<void> _ekspor(String format) async {
    if (_produk.isEmpty) return;
    setState(() => _mengekspor = true);
    try {
      final data = _dataLaporan();
      final model = DynamicReportModel.fromData(data)
        ..landscape = true
        ..fontSize = 7.5
        ..showTotals = false;
      final slug = widget.tipe.replaceAll(RegExp('[^A-Za-z0-9_-]'), '-');
      if (format == 'pdf') {
        if (!mounted) return;
        await DynamicReportDesigner.exportPdf(
            data, model, 'produk-$slug.pdf', context: context);
      } else {
        if (!mounted) return;
        await DynamicReportDesigner.exportExcel(
            context, data, model, 'produk-$slug.xlsx');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengekspor: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _mengekspor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ukuran = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: EdgeInsets.all(ukuran.width < 700 ? 8 : 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 1500,
          maxHeight: ukuran.height * 0.92,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.inventory_2_outlined),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Daftar Produk — ${widget.judul}',
                                style: Theme.of(context).textTheme.titleLarge),
                            Text('${_produk.length} barang',
                                style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ),
                      ),
                      AksiToolbarMenu(
                        tooltip: 'Aksi daftar produk',
                        aksi: [
                          AksiBaris(
                            ikon: Icons.picture_as_pdf_outlined,
                            label: 'Cetak PDF',
                            onTap: _mengekspor || _produk.isEmpty
                                ? null
                                : () => _ekspor('pdf'),
                          ),
                          AksiBaris(
                            ikon: Icons.table_view_outlined,
                            label: 'Download Excel',
                            onTap: _mengekspor || _produk.isEmpty
                                ? null
                                : () => _ekspor('excel'),
                          ),
                          AksiBaris(
                            ikon: Icons.close,
                            label: 'Tutup',
                            onTap: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_produk.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text('Halaman ${_halaman + 1} dari $_jumlahHalaman'),
                        const Spacer(),
                        Text('Baris per halaman: $_barisPerHalaman'),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: 'Halaman pertama',
                          onPressed: _halaman > 0 ? () => _keHalaman(0) : null,
                          icon: const Icon(Icons.first_page),
                        ),
                        IconButton(
                          tooltip: 'Halaman sebelumnya',
                          onPressed: _halaman > 0
                              ? () => _keHalaman(_halaman - 1)
                              : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                        IconButton(
                          tooltip: 'Halaman berikutnya',
                          onPressed: _halaman < _jumlahHalaman - 1
                              ? () => _keHalaman(_halaman + 1)
                              : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                        IconButton(
                          tooltip: 'Halaman terakhir',
                          onPressed: _halaman < _jumlahHalaman - 1
                              ? () => _keHalaman(_jumlahHalaman - 1)
                              : null,
                          icon: const Icon(Icons.last_page),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _memuat
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.error_outline,
                                    size: 44, color: AppColors.danger),
                                const SizedBox(height: 12),
                                Text(_error!, textAlign: TextAlign.center),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed: _muat,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Coba Lagi'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _produk.isEmpty
                          ? const Center(
                              child:
                                  Text('Tidak ada produk pada kelompok ini.'))
                          : SingleChildScrollView(
                              padding: const EdgeInsets.all(12),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: PaginatedDataTable(
                                  key: ValueKey(
                                      'produk-statistik-$_barisPerHalaman-$_halaman'),
                                  showFirstLastButtons: true,
                                  initialFirstRowIndex:
                                      _halaman * _barisPerHalaman,
                                  rowsPerPage: _barisPerHalaman,
                                  availableRowsPerPage: const [15],
                                  onRowsPerPageChanged: null,
                                  onPageChanged: (firstRowIndex) {
                                    final halaman =
                                        firstRowIndex ~/ _barisPerHalaman;
                                    if (halaman != _halaman) {
                                      setState(() => _halaman = halaman);
                                    }
                                  },
                                  columns: const [
                                    DataColumn(label: Text('Kode')),
                                    DataColumn(label: Text('Barcode')),
                                    DataColumn(label: Text('Nama')),
                                    DataColumn(
                                        label: Text('Harga Jual'),
                                        numeric: true),
                                    DataColumn(
                                        label: Text('Harga Beli'),
                                        numeric: true),
                                    DataColumn(
                                        label: Text('Stok'), numeric: true),
                                    DataColumn(
                                        label: Text('Stok Minimal'),
                                        numeric: true),
                                    DataColumn(
                                        label: Text('Terakhir Pengadaan')),
                                    DataColumn(label: Text('Keterangan')),
                                  ],
                                  source: _SumberDetailStatistikProduk(
                                    rows: _produk,
                                    tanggal: _tanggal,
                                    keterangan: _keterangan,
                                  ),
                                ),
                              ),
                            ),
            ),
            if (_mengekspor) const LinearProgressIndicator(minHeight: 2),
          ],
        ),
      ),
    );
  }
}

class _SumberDetailStatistikProduk extends DataTableSource {
  final List<Map<String, dynamic>> rows;
  final String Function(dynamic value) tanggal;
  final String Function(Map<String, dynamic> row) keterangan;

  _SumberDetailStatistikProduk({
    required this.rows,
    required this.tanggal,
    required this.keterangan,
  });

  @override
  DataRow? getRow(int index) {
    if (index < 0 || index >= rows.length) return null;
    final row = rows[index];
    final stok = (row['stok'] as num?)?.toDouble() ?? 0;
    return DataRow.byIndex(
      index: index,
      color: stok < 0
          ? WidgetStatePropertyAll(AppColors.danger.withValues(alpha: 0.06))
          : null,
      cells: [
        DataCell(SelectableText('${row['kode'] ?? ''}')),
        DataCell(SelectableText('${row['barcode'] ?? ''}')),
        DataCell(SizedBox(
            width: 220,
            child: Text('${row['nama'] ?? ''}',
                maxLines: 2, overflow: TextOverflow.ellipsis))),
        DataCell(Text(_formatRupiah.format((row['hargaJual'] as num?) ?? 0))),
        DataCell(Text(_formatRupiah.format((row['hargaBeli'] as num?) ?? 0))),
        DataCell(Text(_teksStok(stok),
            style: TextStyle(
                color: stok < 0 ? AppColors.danger : null,
                fontWeight: stok < 0 ? FontWeight.w700 : null))),
        DataCell(
            Text(_teksStok((row['stokMinimal'] as num?)?.toDouble() ?? 0))),
        DataCell(Text(tanggal(row['terakhirPengadaan']))),
        DataCell(SizedBox(
          width: 380,
          child: Text(keterangan(row),
              maxLines: 3, overflow: TextOverflow.ellipsis),
        )),
      ],
    );
  }

  @override
  int get rowCount => rows.length;

  @override
  bool get isRowCountApproximate => false;

  @override
  int get selectedRowCount => 0;
}

class _BarisProduk extends StatelessWidget {
  final Produk produk;
  final Set<String> idBaru;
  final Set<String> idBerubah;
  final VoidCallback onTap;
  final VoidCallback onRiwayat;
  final bool stokTanggalBelumTersedia;

  /// Stok pada tanggal acuan bila pengguna memilih tanggal lampau; null
  /// berarti pakai stok berjalan milik [produk].
  final double? stokTanggal;
  const _BarisProduk(
      {required this.produk,
      required this.idBaru,
      required this.idBerubah,
      required this.onTap,
      required this.onRiwayat,
      this.stokTanggalBelumTersedia = false,
      this.stokTanggal});

  @override
  Widget build(BuildContext context) {
    // Tanggal acuan dipilih -> tampilkan stok pada tanggal itu. Ambang
    // "habis"/"rendah" mengikuti angka yang SEDANG ditampilkan supaya penanda
    // warnanya tidak bertentangan dgn angkanya sendiri.
    final stokTampil = stokTanggal ?? produk.stok.toDouble();
    final habis = stokTampil <= 0;
    final rendah = !habis && stokTampil <= 5;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppSectionCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: AppColors.primary,
            child: Text(
                produk.nama.isNotEmpty ? produk.nama[0].toUpperCase() : '?',
                style: const TextStyle(color: Colors.white)),
          ),
          title: KilauBaris(
            kunci: '${produk.id}',
            idBaru: idBaru,
            idBerubah: idBerubah,
            child: Row(
              children: [
                Flexible(
                  child: Text(produk.nama,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                if (produk.jenisItem == 'PAKET') ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      'PAKET',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          subtitle: Text(
              '${produk.kode} · ${produk.kategoriNama.isEmpty ? "Tanpa Kategori" : produk.kategoriNama}'
              '${produk.satuanNama.isNotEmpty ? " · ${produk.satuanNama}" : ""}'
              '${produk.pemasokNama.isNotEmpty ? " · ${produk.pemasokNama}" : ""}'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(_formatRupiah.format(produk.hargaJual),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  StatusPill(
                      label: stokTanggalBelumTersedia
                          ? 'Belum dimuat'
                          : (habis ? 'Habis' : 'Stok ${_teksStok(stokTampil)}'),
                      warna: stokTanggalBelumTersedia
                          ? AppColors.textSecondaryOf(context)
                          : (habis
                              ? AppColors.danger
                              : (rendah
                                  ? AppColors.warning
                                  : AppColors.success))),
                ],
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Riwayat data ini (AuditTrails)',
                icon: const Icon(Icons.history, size: 18),
                onPressed: onRiwayat,
              ),
            ],
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

/// Tampilan tabel padat (Desktop, lebar >= [kAmbangLebarDesktop]) -- padanan
/// visual DataTable pada referensi (Produk|SKU/Barcode|Kategori|HPP|Harga
/// Jual|Stok|Status), TANPA kolom Brand/Outlet/Channel krn data itu tak ada
/// di model kita (single-outlet) -- lihat keputusan "visual style only" saat
/// diminta menyamakan tampilan dgn mockup multi-outlet.
class _TabelProduk extends StatelessWidget {
  final List<Produk> produkList;
  final Set<String> idBaru;
  final Set<String> idBerubah;
  final void Function(Produk) onTap;
  final void Function(Produk) onRiwayat;

  /// Stok pada tanggal acuan, dipetakan per kode produk. null = stok berjalan.
  final Map<String, double>? stokPerKode;
  final bool stokTanggalBelumTersedia;

  const _TabelProduk(
      {required this.produkList,
      required this.idBaru,
      required this.idBerubah,
      required this.onTap,
      required this.onRiwayat,
      this.stokTanggalBelumTersedia = false,
      this.stokPerKode});

  @override
  Widget build(BuildContext context) {
    final gayaHeaderTabel = _gayaHeaderTabel(context);
    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
                color: AppColors.pageBgOf(context),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12))),
            child: Row(
              children: [
                Expanded(
                    flex: 4, child: Text('PRODUK', style: gayaHeaderTabel)),
                Expanded(
                    flex: 2,
                    child: Text('SKU / BARCODE', style: gayaHeaderTabel)),
                Expanded(
                    flex: 2, child: Text('KATEGORI', style: gayaHeaderTabel)),
                Expanded(
                    flex: 1, child: Text('SATUAN', style: gayaHeaderTabel)),
                Expanded(
                    flex: 2, child: Text('SUPPLIER', style: gayaHeaderTabel)),
                Expanded(
                    flex: 2,
                    child: Text('HPP',
                        textAlign: TextAlign.right, style: gayaHeaderTabel)),
                Expanded(
                    flex: 2,
                    child: Text('HARGA JUAL',
                        textAlign: TextAlign.right, style: gayaHeaderTabel)),
                Expanded(
                    flex: 2,
                    child: Text('STOK',
                        textAlign: TextAlign.center, style: gayaHeaderTabel)),
                Expanded(
                    flex: 2,
                    child: Text('STATUS',
                        textAlign: TextAlign.center, style: gayaHeaderTabel)),
                // Kolom tombol "Riwayat Data" per baris (ikon jam).
                const SizedBox(width: 36),
              ],
            ),
          ),
          for (final p in produkList)
            _BarisTabelProduk(
                produk: p,
                stokTanggal: stokPerKode?[p.kode],
                stokTanggalBelumTersedia: stokTanggalBelumTersedia,
                idBaru: idBaru,
                idBerubah: idBerubah,
                onTap: () => onTap(p),
                onRiwayat: () => onRiwayat(p)),
        ],
      ),
    );
  }
}

TextStyle _gayaHeaderTabel(BuildContext context) => TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.bold,
    color: AppColors.textSecondaryOf(context),
    letterSpacing: 0.4);

class _BarisTabelProduk extends StatelessWidget {
  final Produk produk;
  final Set<String> idBaru;
  final Set<String> idBerubah;
  final VoidCallback onTap;
  final VoidCallback onRiwayat;

  /// Stok pada tanggal acuan bila pengguna memilih tanggal lampau; null
  /// berarti pakai stok berjalan milik [produk].
  final double? stokTanggal;
  final bool stokTanggalBelumTersedia;
  const _BarisTabelProduk(
      {required this.produk,
      required this.idBaru,
      required this.idBerubah,
      required this.onTap,
      required this.onRiwayat,
      this.stokTanggalBelumTersedia = false,
      this.stokTanggal});

  @override
  Widget build(BuildContext context) {
    // Tanggal acuan dipilih -> tampilkan stok pada tanggal itu. Ambang
    // "habis"/"rendah" mengikuti angka yang SEDANG ditampilkan supaya penanda
    // warnanya tidak bertentangan dgn angkanya sendiri.
    final stokTampil = stokTanggal ?? produk.stok.toDouble();
    final habis = stokTampil <= 0;
    final rendah = !habis && stokTampil <= 5;
    final warnaAvatar = _paletKartuProduk[produk.nama.isEmpty
        ? 0
        : produk.nama.codeUnitAt(0) % _paletKartuProduk.length];
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
            border:
                Border(top: BorderSide(color: AppColors.borderOf(context)))),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: KilauBaris(
                kunci: '${produk.id}',
                idBaru: idBaru,
                idBerubah: idBerubah,
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: AppColors.latarLembut(warnaAvatar),
                      child: Text(
                          produk.nama.isNotEmpty
                              ? produk.nama[0].toUpperCase()
                              : '?',
                          style: TextStyle(
                              color: warnaAvatar,
                              fontWeight: FontWeight.bold,
                              fontSize: 12)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(produk.nama,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                          if (produk.jenisItem == 'PAKET') ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color:
                                    AppColors.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.4)),
                              ),
                              child: Text(
                                'PAKET',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(produk.kode,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondaryOf(context),
                          fontFamily: 'monospace')),
                  if (produk.barcode.trim().isNotEmpty &&
                      produk.barcode.trim() != produk.kode.trim())
                    Text(produk.barcode.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondaryOf(context)
                                .withValues(alpha: 0.8),
                            fontFamily: 'monospace')),
                ],
              ),
            ),
            Expanded(
                flex: 2,
                child: Text(
                    produk.kategoriNama.isEmpty ? '-' : produk.kategoriNama,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5))),
            Expanded(
                flex: 1,
                child: Text(produk.satuanNama.isEmpty ? '-' : produk.satuanNama,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5))),
            Expanded(
                flex: 2,
                child: Text(
                    produk.pemasokNama.isEmpty ? '-' : produk.pemasokNama,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5))),
            Expanded(
                flex: 2,
                child: Text(_formatRupiah.format(produk.hargaBeli),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        color: AppColors.textSecondaryOf(context),
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5))),
            Expanded(
                flex: 2,
                child: Text(_formatRupiah.format(produk.hargaJual),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 12.5))),
            Expanded(
              flex: 2,
              child: Center(
                child: StatusPill(
                    label:
                        stokTanggalBelumTersedia ? '—' : _teksStok(stokTampil),
                    warna: stokTanggalBelumTersedia
                        ? AppColors.textSecondaryOf(context)
                        : (habis
                            ? AppColors.danger
                            : (rendah
                                ? AppColors.warning
                                : AppColors.success))),
              ),
            ),
            Expanded(
              flex: 2,
              child: Center(
                child: StatusPill(
                    label: produk.aktif ? 'Aktif' : 'Nonaktif',
                    warna: produk.aktif
                        ? AppColors.success
                        : AppColors.textSecondaryOf(context)),
              ),
            ),
            SizedBox(
              width: 36,
              child: IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                tooltip: 'Riwayat data ini (AuditTrails)',
                icon: const Icon(Icons.history, size: 18),
                onPressed: onRiwayat,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FormKebijakanRetur extends StatefulWidget {
  final KebijakanRetur? kebijakan;
  const _FormKebijakanRetur({this.kebijakan});
  @override
  State<_FormKebijakanRetur> createState() => _FormKebijakanReturState();
}

class _FormKebijakanReturState extends State<_FormKebijakanRetur>
    with JejakGalat {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nama;
  late final TextEditingController _keterangan;
  bool _aktif = true;
  bool _menyimpan = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nama = TextEditingController(text: widget.kebijakan?.nama ?? '');
    _keterangan =
        TextEditingController(text: widget.kebijakan?.keterangan ?? '');
    _aktif = widget.kebijakan?.aktif ?? true;
  }

  @override
  void dispose() {
    _nama.dispose();
    _keterangan.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _menyimpan = true;
      _error = null;
    });
    try {
      final ubah = widget.kebijakan != null;
      final body = {
        if (ubah) 'id': widget.kebijakan!.id,
        'nama': _nama.text.trim(),
        'keterangan': _keterangan.text.trim(),
        'aktif': _aktif,
      };
      await prosesSimpanMaster(
        context,
        aksi: 'kebijakan_retur_simpan',
        body: body,
        kunci: ubah
            ? 'kebijakan_retur:${widget.kebijakan!.id}'
            : 'kebijakan_retur:baru:${DateTime.now().microsecondsSinceEpoch}',
        // Optimistis HANYA utk edit -- baris create offline belum punya id,
        // sedangkan KebijakanRetur.fromJson mewajibkannya (baris tanpa id di
        // snapshot akan membuat parsing daftar gagal saat offline).
        cacheKey: ubah ? 'master:kebijakan_retur' : null,
        rowLokal: ubah ? body : null,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = terapkanGalat(e));
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: DraggableScrollableSheet(
          initialChildSize: .65,
          maxChildSize: .9,
          expand: false,
          builder: (context, controller) => Form(
            key: _formKey,
            child: AppFormSheet(
              scrollController: controller,
              title: widget.kebijakan == null
                  ? 'Tambah Kebijakan Retur'
                  : 'Ubah Kebijakan Retur',
              subtitle:
                  'Tuliskan nama dan penjelasan aturan retur yang mudah dipahami petugas.',
              icon: Icons.assignment_return_outlined,
              errorText: _error,
              errorDetail: detailUntuk(_error),
              actions: [
                OutlinedButton.icon(
                  onPressed: _menyimpan ? null : () => Navigator.pop(context),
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
                ),
              ],
              children: [
                AppFormSection(judul: 'Kebijakan', children: [
                  AppFormTextField(
                      label: 'Nama *',
                      controller: _nama,
                      enabled: widget.kebijakan?.bawaan != true,
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Nama wajib diisi'
                          : null),
                  AppFormTextField(
                      label: 'Keterangan',
                      controller: _keterangan,
                      maxLines: 5),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Aktif'),
                    subtitle: Text(widget.kebijakan?.bawaan == true
                        ? 'Kebijakan baku selalu aktif.'
                        : 'Kebijakan aktif dapat dipilih pada produk.'),
                    value: widget.kebijakan?.bawaan == true ? true : _aktif,
                    onChanged: widget.kebijakan?.bawaan == true
                        ? null
                        : (v) => setState(() => _aktif = v),
                  ),
                ]),
              ],
            ),
          ),
        ),
      );
}

/// Form Tambah/Ubah -- bottom sheet, dipakai utk kedua mode (produk == null berarti Tambah).
class _FormProduk extends StatefulWidget {
  final Produk? produk;
  final List<Kategori> kategori;
  final List<KebijakanRetur> kebijakanRetur;
  final List<Map<String, dynamic>> pilihanUom;
  final List<Produk> semuaProduk;
  final List<String> daftarPemasok;
  const _FormProduk(
      {required this.produk,
      required this.kategori,
      required this.kebijakanRetur,
      required this.pilihanUom,
      required this.semuaProduk,
      this.daftarPemasok = const []});

  @override
  State<_FormProduk> createState() => _FormProdukState();
}

/// Satu baris Bahan Baku (komponen resep) -- `produkId`/`nama` sekadar
/// identitas tampilan (server tak memakainya utk hitungan, lihat JavaDoc
/// [Produk.bahanBaku]), `qty`/`harga` adalah yg benar-benar dijumlahkan
/// server jadi hargaBeli produk induk.
/// Daftar 11 Kanal Penjualan (selain `TOKO` Standar) yang tampil pada pemilih
/// Kanal Penjualan di layar Kasir/POS.
const Map<String, String> kLabelKanalPenjualanProduk = <String, String>{
  'DINE_IN': 'Dine In',
  'TAKEAWAY': 'Take Away',
  'SATELIT': 'Satelit',
  'GOFOOD': 'GoFood',
  'GRABFOOD': 'GrabFood',
  'SHOPEEFOOD': 'ShopeeFood',
  'TIKTOK': 'TikTok',
  'QPON': 'QPON',
  'BAZAR_EVENT': 'Bazar Event',
  'BAZAR_MINGGUAN': 'Bazar Mingguan',
  'ONLINE_LAIN': 'Online Lain',
};

class _HargaKanalBaris {
  String kanal;
  final TextEditingController harga;

  _HargaKanalBaris({required this.kanal, String hargaAwal = ''})
      : harga = TextEditingController(text: hargaAwal);

  void dispose() => harga.dispose();
}

class _BahanBakuBaris {
  int? produkId;
  String nama;
  final TextEditingController qty;
  final TextEditingController harga;
  double hargaJual;
  _BahanBakuBaris(
      {this.produkId,
      required this.nama,
      String qtyAwal = '1',
      String hargaAwal = '0',
      this.hargaJual = 0})
      : qty = TextEditingController(text: qtyAwal),
        harga = TextEditingController(text: hargaAwal);
  void dispose() {
    qty.dispose();
    harga.dispose();
  }
}

class _KemasanBaris {
  final TextEditingController nama;
  final TextEditingController barcode;
  final TextEditingController qtyDasar;
  bool aktif;

  _KemasanBaris({
    String namaAwal = '',
    String barcodeAwal = '',
    String qtyDasarAwal = '1',
    this.aktif = true,
  })  : nama = TextEditingController(text: namaAwal),
        barcode = TextEditingController(text: barcodeAwal),
        qtyDasar = TextEditingController(text: qtyDasarAwal);

  void dispose() {
    nama.dispose();
    barcode.dispose();
    qtyDasar.dispose();
  }
}

/// Satu foto produk -- dua kondisi:
/// - Sudah tersimpan server: [id]+[url] terisi, [bytes] null (ditampilkan
///   lewat `Image.network`).
/// - Staged lokal (BELUM diunggah -- HANYA terjadi saat form ini "Tambah
///   Produk" baru, produk belum punya id server): [bytes] terisi (sudah
///   melalui kompresi), [id]/[url] null. Diunggah SETELAH `_simpan()` sukses
///   dapat id baru -- lihat `_FormProdukState._simpan`.
class _FotoBaris {
  int? id;
  String? url;
  Uint8List? bytes;
  String? namaFile;
  int? idAntreanLokal;
  final String kunciLokal;
  bool mengunggah = false;
  _FotoBaris({
    this.id,
    this.url,
    this.bytes,
    this.namaFile,
    this.idAntreanLokal,
    String? kunciLokal,
  }) : kunciLokal = kunciLokal ??
            'foto:${DateTime.now().microsecondsSinceEpoch}:${identityHashCode(bytes)}';
}

class _FormProdukState extends State<_FormProduk> with JejakGalat {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _kode;
  late final TextEditingController _nama;
  late final TextEditingController _barcode;
  late final TextEditingController _hargaBeli;
  late final TextEditingController _hargaJual;
  late final TextEditingController _stok;
  late final TextEditingController _keterangan;

  /// Pemasok utama tetap berupa nama. Satuan wajib menunjuk master UOM lewat
  /// ID; teks hanya label tampilan, bukan sumber identitas relasi.
  late final TextEditingController _pemasok;
  int? _satuanId;
  late String _satuanNamaAwal;
  int? _satuanPembelianId;
  late String _satuanPembelianNamaAwal;
  int? _kategoriId;
  int? _rakUtamaId;
  String _rakUtamaNama = 'RAK Utama';
  List<Map<String, dynamic>> _daftarRakPilihan = [];
  int? _kebijakanReturId;
  bool _izinkanJualMinusStok = false;
  // Grup harga terpusat: -1 = tidak diubah (payload TIDAK dikirim -- data produk
  // dari server belum membawa grup, jadi simpan biasa tidak boleh melepas grup
  // tanpa sengaja), 0 = lepaskan dari grup, >0 = id grup pilihan.
  int _grupProdukPilihan = -1;
  Future<Map<String, dynamic>>? _grupProdukFuture;
  bool _aktif = true;
  String _jenisItem = 'JUAL';
  String _rute = '';
  bool _perluQc = false;
  bool _hargaBeliManual = false;
  bool _packAktif = false;
  int? _satuanPackId;
  late final TextEditingController _hargaPack;
  bool _menyimpan = false;
  bool _ubahStokManual = false;

  /// Persetujuan sekali-pakai untuk gerbang harga modal >10x harga jual.
  ///
  /// Server menolak simpan dengan kode HARGA_MODAL_TINGGI dan menyuruh
  /// "simpan ulang dengan persetujuan harga modal tinggi". Sebelum ini tidak
  /// ada satu pun klien yang mengirim izin_harga_modal_tinggi, sehingga
  /// perintah itu mustahil dijalankan dan barisnya terparkir GAGAL di outbox.
  /// Direset ke false setiap kali form dibuka lagi: persetujuan berlaku untuk
  /// satu penyimpanan, bukan menjadi sifat menetap layar ini.
  bool _izinHargaModalTinggi = false;
  String? _pesanError;
  final List<_BahanBakuBaris> _bahanBaku = [];
  final List<_HargaKanalBaris> _hargaKanalBaris = [];
  final Set<String> _kanalAwalTersimpan = <String>{};
  bool _memuatHargaKanal = false;
  bool _hargaKanalDiubahUser = false;
  bool _sebarkanHargaKanalSemuaOutlet = false;
  final List<_KemasanBaris> _kemasan = [];

  /// Pilihan Produk Ekstra (add-on/modifier) -- cuma daftar id (beda dari
  /// [_bahanBaku] yang perlu qty/harga per baris), server cukup menyimpan
  /// APA ADANYA lewat `ekstra_pilihan` (lihat JavaDoc [Produk.ekstraPilihan]).
  final List<int> _ekstraPilihan = [];

  /// Foto produk (maks 10, lihat [KantinHelper.MAKS_FOTO_PRODUK] server) --
  /// utk produk YANG SUDAH ADA, dimuat dari server via [_muatFoto] &amp; tiap
  /// baris diunggah SEGERA saat dipilih (produk_id sudah ada). Utk produk
  /// BARU (`widget.produk == null`), baris ditahan di memori (`id == null`)
  /// sampai `produk_simpan` sukses dapat id baru -- lihat [_simpan].
  final List<_FotoBaris> _foto = [];
  bool _memuatFoto = false;
  late final int _idProdukEfektif;

  @override
  void initState() {
    super.initState();
    _idProdukEfektif = widget.produk?.id ?? MasterOffline.idSementaraBaru();
    if (widget.produk != null) _muatFoto();
    final p = widget.produk;
    _kode = TextEditingController(text: p?.kode ?? '');
    _nama = TextEditingController(text: p?.nama ?? '');
    _barcode = TextEditingController(text: p?.barcode ?? '');
    _hargaBeli = TextEditingController(
        text: p == null ? '0' : p.hargaBeli.toStringAsFixed(0));
    _hargaJual = TextEditingController(
        text: p == null ? '0' : p.hargaJual.toStringAsFixed(0));
    _stok = TextEditingController(text: p == null ? '0' : p.stok.toString());
    _keterangan = TextEditingController(text: p?.keterangan ?? '');
    _pemasok = TextEditingController(text: p?.pemasokNama ?? '');
    _satuanId = p?.satuanId;
    _satuanNamaAwal = p?.satuanNama ?? '';
    _satuanPembelianId = p?.satuanPembelianId ?? p?.satuanId;
    _satuanPembelianNamaAwal = p?.satuanPembelianNama.isNotEmpty == true
        ? p!.satuanPembelianNama
        : (p?.satuanNama ?? '');
    _kategoriId = p?.kategoriId;
    _rakUtamaId = p?.rakUtamaId;
    _rakUtamaNama = (p?.rakUtamaNama.trim().isNotEmpty == true)
        ? p!.rakUtamaNama.trim()
        : 'RAK Utama';
    if (p != null && p.daftarRak.isNotEmpty) {
      _daftarRakPilihan = p.daftarRak
          .map((r) => <String, dynamic>{
                'id': ((r['rakId'] ?? r['id']) as num?)?.toInt(),
                'kode': '${r['rakKode'] ?? r['kode'] ?? ''}',
                'nama': '${r['rakNama'] ?? r['nama'] ?? 'RAK Utama'}',
                'stok': (r['stokRak'] ?? r['stok'] ?? 0),
                'utama': r['utama'] == true,
              })
          .where((r) => (r['id'] as int?) != null && (r['id'] as int) > 0)
          .toList();
    }
    _muatDaftarRakProduk();
    _kebijakanReturId = p?.kebijakanReturId ??
        (widget.kebijakanRetur.where((e) => e.bawaan).isNotEmpty
            ? widget.kebijakanRetur.firstWhere((e) => e.bawaan).id
            : (widget.kebijakanRetur.isEmpty
                ? null
                : widget.kebijakanRetur.first.id));
    _izinkanJualMinusStok = p?.izinkanJualMinusStok ?? false;
    _grupProdukPilihan = -1;
    _aktif = p?.aktif ?? true;
    _jenisItem = p?.jenisItem ?? 'JUAL';
    _rute = p?.rute ?? '';
    _perluQc = p?.perluQc ?? false;
    _hargaBeliManual = p?.hargaBeliManual ?? false;
    _packAktif = p?.packAktif ?? false;
    _satuanPackId = p?.satuanPackId;
    _hargaPack = TextEditingController(
        text: p?.hargaPack == null ? '' : '${p!.hargaPack}');
    for (final b in p?.bahanBaku ?? const <Map<String, dynamic>>[]) {
      int? pid = ((b['produkId'] ?? b['produk_id'] ?? b['produk']) as num?)?.toInt();
      double hj = (b['hargaJual'] as num?)?.toDouble() ?? 0;
      double hb = (b['harga'] as num?)?.toDouble() ?? 0;
      final namaCari = ((b['nama'] as String?) ?? '').trim().toLowerCase();
      if (pid != null || namaCari.isNotEmpty) {
        for (final item in widget.semuaProduk) {
          final cocokId = pid != null && item.id == pid;
          final cocokNama =
              pid == null && namaCari.isNotEmpty && item.nama.trim().toLowerCase() == namaCari;
          if (cocokId || cocokNama) {
            pid ??= item.id;
            if (hj == 0) hj = item.hargaJual;
            if (hb <= 0 && item.hargaBeli > 0) hb = item.hargaBeli;
            break;
          }
        }
      }
      _bahanBaku.add(_BahanBakuBaris(
        produkId: pid,
        nama: (b['nama'] as String?) ?? '-',
        qtyAwal: '${b['qty'] ?? 1}',
        hargaAwal: _formatHargaResepAwal(hb),
        hargaJual: hj,
      ));
    }
    _ekstraPilihan.addAll(p?.ekstraPilihan ?? const <int>[]);
    for (final k in p?.kemasan ?? const <Map<String, dynamic>>[]) {
      _kemasan.add(_KemasanBaris(
        namaAwal: '${k['nama'] ?? ''}',
        barcodeAwal: '${k['barcode'] ?? ''}',
        qtyDasarAwal: '${k['qtyDasar'] ?? 1}',
        aktif: k['aktif'] != false,
      ));
    }
    if (p != null) {
      unawaited(_muatHargaKanalProdukAwal());
    }
  }

  @override
  void dispose() {
    _kode.dispose();
    _nama.dispose();
    _barcode.dispose();
    _hargaBeli.dispose();
    _hargaJual.dispose();
    _stok.dispose();
    _keterangan.dispose();
    _pemasok.dispose();
    _hargaPack.dispose();
    for (final b in _bahanBaku) {
      b.dispose();
    }
    for (final hk in _hargaKanalBaris) {
      hk.dispose();
    }
    for (final k in _kemasan) {
      k.dispose();
    }
    super.dispose();
  }

  static String _formatHargaResepAwal(double v) {
    if (v <= 0) return '0';
    if ((v - v.roundToDouble()).abs() < 1e-6) return '${v.round()}';
    return '${double.parse(v.toStringAsFixed(4))}';
  }

  double _angka(String s) {
    final bersih = s.trim().replaceAll(',', '.');
    final negatif = bersih.startsWith('-');
    final angkaSaja = bersih.replaceAll(RegExp('[^0-9.]'), '');
    final nilai = double.tryParse(angkaSaja) ?? 0;
    return negatif ? -nilai : nilai;
  }

  double get _totalHpp => _bahanBaku.fold(
      0, (s, b) => s + _angka(b.qty.text) * _angka(b.harga.text));

  double get _totalHargaJualEceranKomponen =>
      _bahanBaku.fold(0, (s, b) => s + _angka(b.qty.text) * b.hargaJual);

  String _namaUom(int? id) {
    if (id == null) return '';
    for (final uom in widget.pilihanUom) {
      if ((uom['id'] as num?)?.toInt() == id) {
        return '${uom['nama'] ?? ''}';
      }
    }
    return _satuanNamaAwal;
  }

  Map<String, dynamic>? _uom(int? id) {
    if (id == null) return null;
    for (final uom in widget.pilihanUom) {
      if ((uom['id'] as num?)?.toInt() == id) return uom;
    }
    return null;
  }

  String _ringkasanKonversiPembelian() {
    final dasar = _uom(_satuanId);
    final beli = _uom(_satuanPembelianId);
    if (dasar == null || beli == null) return '';
    final faktor = UomKonversi.konversi(jumlah: 1, dari: beli, ke: dasar);
    final angka = faktor == faktor.roundToDouble()
        ? faktor.toStringAsFixed(0)
        : faktor.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
    return '1 ${beli['nama']} = $angka ${dasar['nama']} stok. Contoh PO 10 ${beli['nama']} menambah ${_angkaFormat(10 * faktor)} ${dasar['nama']}.';
  }

  String _angkaFormat(double nilai) => nilai == nilai.roundToDouble()
      ? nilai.toStringAsFixed(0)
      : nilai.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '');

  /// Cache hasil merge dapat sementara membawa id referensi ganda, sedangkan
  /// DropdownButton Flutter mensyaratkan tepat satu item untuk nilai aktif.
  /// Deduplikasi dilakukan di batas UI dan nilai lama tetap disediakan sebagai
  /// fallback agar produk masih dapat diedit ketika referensinya belum masuk
  /// halaman cache yang sedang tersedia.
  Future<void> _muatDaftarRakProduk() async {
    try {
      final hasil = await ApiClient.instance.aksi('rak_list', {});
      final rows = ((hasil['data'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setStateIfMounted(() {
        final p = widget.produk;
        if (p != null && p.daftarRak.isNotEmpty) {
          final idRakProduk = <int, Map<String, dynamic>>{};
          for (final r in p.daftarRak) {
            final id = ((r['rakId'] ?? r['id']) as num?)?.toInt();
            if (id != null && id > 0) {
              idRakProduk[id] = {
                'id': id,
                'kode': '${r['rakKode'] ?? r['kode'] ?? ''}',
                'nama': '${r['rakNama'] ?? r['nama'] ?? 'RAK Utama'}',
                'stok': r['stokRak'] ?? r['stok'] ?? 0,
                'utama': r['utama'] == true,
              };
            }
          }
          if (idRakProduk.isNotEmpty) {
            _daftarRakPilihan = idRakProduk.values.toList();
            if (_rakUtamaId == null || !idRakProduk.containsKey(_rakUtamaId)) {
              _rakUtamaId = idRakProduk.keys.first;
              _rakUtamaNama =
                  '${idRakProduk[_rakUtamaId]?['nama'] ?? 'RAK Utama'}';
            }
            return;
          }
        }
        _daftarRakPilihan = rows
            .map((r) => <String, dynamic>{
                  'id': (r['id'] as num?)?.toInt(),
                  'kode': '${r['kode'] ?? ''}',
                  'nama': '${r['nama'] ?? 'RAK Utama'}',
                  'stok': r['totalStokRak'] ?? 0,
                })
            .where((r) => (r['id'] as int?) != null && (r['id'] as int) > 0)
            .toList();
        if (_rakUtamaId == null && _daftarRakPilihan.isNotEmpty) {
          final def = _daftarRakPilihan.firstWhere(
            (r) =>
                '${r['kode'] ?? ''}'.toUpperCase() == 'RAK-UTAMA' ||
                '${r['nama'] ?? ''}'.toLowerCase() == 'rak utama',
            orElse: () => _daftarRakPilihan.first,
          );
          _rakUtamaId = def['id'] as int?;
          _rakUtamaNama = '${def['nama'] ?? 'RAK Utama'}';
        }
      });
    } catch (_) {
      // Tetap gunakan daftar rak yang sudah ada di produk saat offline.
    }
  }

  String _namaRakUtama(int? id) {
    if (id != null) {
      for (final r in _daftarRakPilihan) {
        if ((r['id'] as num?)?.toInt() == id) {
          final nama = '${r['nama'] ?? ''}'.trim();
          if (nama.isNotEmpty) return nama;
        }
      }
    }
    return _rakUtamaNama.trim().isNotEmpty ? _rakUtamaNama.trim() : 'RAK Utama';
  }

  List<DropdownMenuItem<int?>> _itemRakUtama() {
    final unik = <int, Map<String, dynamic>>{};
    for (final r in _daftarRakPilihan) {
      final id = (r['id'] as num?)?.toInt();
      if (id != null && id > 0) {
        unik.putIfAbsent(id, () => r);
      }
    }
    final hasil = <DropdownMenuItem<int?>>[];
    if (unik.isEmpty && _rakUtamaId == null) {
      hasil.add(const DropdownMenuItem<int?>(
        value: null,
        child: Text('RAK Utama (Default Toko)'),
      ));
    }
    for (final r in unik.values) {
      final id = (r['id'] as num).toInt();
      final kode = '${r['kode'] ?? ''}'.trim();
      final nama = '${r['nama'] ?? 'RAK Utama'}'.trim();
      final stok = r['stok'];
      final labelStok = stok != null ? ' (Stok: $stok)' : '';
      final label = kode.isNotEmpty && kode.toUpperCase() != nama.toUpperCase()
          ? '$nama [$kode]$labelStok'
          : '$nama$labelStok';
      hasil.add(DropdownMenuItem<int?>(
        value: id,
        child: Text(label, overflow: TextOverflow.ellipsis),
      ));
    }
    final aktif = _rakUtamaId;
    if (aktif != null && !unik.containsKey(aktif)) {
      hasil.add(DropdownMenuItem<int?>(
        value: aktif,
        child: Text(_namaRakUtama(aktif), overflow: TextOverflow.ellipsis),
      ));
    }
    return hasil;
  }

  List<DropdownMenuItem<int?>> _itemKategori() {
    final unik = <int, Kategori>{};
    for (final kategori in widget.kategori) {
      unik.putIfAbsent(kategori.id, () => kategori);
    }
    final hasil = <DropdownMenuItem<int?>>[
      const DropdownMenuItem<int?>(
          value: null, child: Text('-- Tanpa Kategori --')),
      for (final kategori in unik.values)
        DropdownMenuItem<int?>(value: kategori.id, child: Text(kategori.nama)),
    ];
    final aktif = _kategoriId;
    if (aktif != null && !unik.containsKey(aktif)) {
      final nama = widget.produk?.kategoriNama.trim() ?? '';
      hasil.add(DropdownMenuItem<int?>(
          value: aktif,
          child: Text(nama.isEmpty
              ? 'Kategori #$aktif (belum tersinkron)'
              : '$nama (referensi belum tersinkron)')));
    }
    return hasil;
  }

  List<DropdownMenuItem<int?>> _itemKebijakanRetur() {
    final unik = <int, KebijakanRetur>{};
    for (final kebijakan in widget.kebijakanRetur) {
      unik.putIfAbsent(kebijakan.id, () => kebijakan);
    }
    final hasil = <DropdownMenuItem<int?>>[
      for (final kebijakan in unik.values)
        DropdownMenuItem<int?>(
            value: kebijakan.id, child: Text(kebijakan.nama)),
    ];
    final aktif = _kebijakanReturId;
    if (aktif != null && !unik.containsKey(aktif)) {
      hasil.add(DropdownMenuItem<int?>(
          value: aktif,
          child: Text('Kebijakan #$aktif (referensi belum tersinkron)')));
    }
    return hasil;
  }

  Widget _pemilihUom({bool pembelian = false}) {
    final idTerpilih = pembelian ? _satuanPembelianId : _satuanId;
    final namaAwal = pembelian ? _satuanPembelianNamaAwal : _satuanNamaAwal;
    final kategoriDasar = '${_uom(_satuanId)?['kategori'] ?? ''}';
    return Autocomplete<Map<String, dynamic>>(
      key: ValueKey('${pembelian ? 'purchase' : 'base'}:$idTerpilih'),
      initialValue: TextEditingValue(text: namaAwal),
      displayStringForOption: (uom) => '${uom['nama'] ?? ''}',
      optionsBuilder: (nilai) {
        final q = nilai.text.trim().toLowerCase();
        return widget.pilihanUom.where((uom) {
          final id = (uom['id'] as num?)?.toInt();
          final bolehDipilih = uom['aktif'] != false || id == idTerpilih;
          final kategoriSama = !pembelian ||
              kategoriDasar.isEmpty ||
              '${uom['kategori'] ?? 'UNIT'}'.toUpperCase() ==
                  kategoriDasar.toUpperCase();
          return bolehDipilih &&
              kategoriSama &&
              (q.isEmpty || '${uom['nama'] ?? ''}'.toLowerCase().contains(q));
        });
      },
      onSelected: (uom) => setStateIfMounted(() {
        final id = (uom['id'] as num?)?.toInt();
        if (pembelian) {
          _satuanPembelianId = id;
          _satuanPembelianNamaAwal = '${uom['nama'] ?? ''}';
        } else {
          _satuanId = id;
          _satuanNamaAwal = '${uom['nama'] ?? ''}';
          final beli = _uom(_satuanPembelianId);
          if (beli == null ||
              '${beli['kategori'] ?? 'UNIT'}'.toUpperCase() !=
                  '${uom['kategori'] ?? 'UNIT'}'.toUpperCase()) {
            _satuanPembelianId = id;
            _satuanPembelianNamaAwal = '${uom['nama'] ?? ''}';
          }
        }
      }),
      fieldViewBuilder: (context, controller, focusNode, onSubmit) {
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          decoration: AppFormStyle.fieldDecoration(
            context,
            labelText:
                pembelian ? 'Satuan Pembelian/PO *' : 'Satuan Stok/Dasar *',
            hintText: pembelian
                ? 'Cari UOM satu kategori, mis. Dus'
                : 'Cari UOM, mis. Botol',
            helperText: widget.pilihanUom.isEmpty
                ? 'Daftar UOM belum termuat. Tekan Sinkronkan/Muat Ulang, atau kelola di Master Data > Satuan/UOM.'
                : 'Pilih dari Master Data > Satuan/UOM; teks bebas tidak disimpan.',
          ),
          onChanged: (teks) {
            final namaDipilih =
                _namaUom(pembelian ? _satuanPembelianId : _satuanId);
            if (teks.trim().toLowerCase() != namaDipilih.trim().toLowerCase()) {
              if (pembelian) {
                _satuanPembelianId = null;
              } else {
                _satuanId = null;
              }
            }
          },
          validator: (_) {
            if ((pembelian ? _satuanPembelianId : _satuanId) == null) {
              return widget.pilihanUom.isEmpty
                  ? 'Daftar UOM belum tersedia; sinkronkan lalu buka form kembali'
                  : 'Pilih satuan dari hasil pencarian UOM';
            }
            return null;
          },
        );
      },
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, maxWidth: 360),
            child: ListView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (_, index) {
                final uom = options.elementAt(index);
                return ListTile(
                  dense: true,
                  leading: const Icon(Icons.straighten_outlined),
                  title: Text('${uom['nama'] ?? ''}'),
                  trailing: Text('${uom['kategori'] ?? 'UNIT'}'),
                  subtitle: uom['aktif'] == false
                      ? const Text('Nonaktif — ganti ke UOM aktif')
                      : null,
                  onTap: () => onSelected(uom),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _tambahKomponenPaket() async {
    final dipilih = await showDialog<Produk>(
      context: context,
      builder: (_) => _DialogPilihProduk(
        title: 'Pilih Komponen Paket',
        tampilkanHargaJual: true,
        daftar: widget.semuaProduk
            .where((p) =>
                p.id != widget.produk?.id && p.aktif && p.jenisItem != 'PAKET')
            .toList(),
      ),
    );
    if (dipilih == null) return;
    setStateIfMounted(() {
      _bahanBaku.add(_BahanBakuBaris(
        produkId: dipilih.id,
        nama: dipilih.nama,
        qtyAwal: '1',
        hargaAwal:
            (dipilih.hargaBeli > 0 ? dipilih.hargaBeli : dipilih.hargaJual)
                .toStringAsFixed(0),
        hargaJual: dipilih.hargaJual,
      ));
      if (_angka(_hargaJual.text) == 0) {
        _hargaJual.text = _totalHargaJualEceranKomponen.toStringAsFixed(0);
      }
    });
  }

  Future<void> _tambahBahanBaku() async {
    final dipilih = await showDialog<Produk>(
      context: context,
      // Komponen resep HARUS Bahan Baku (jenisItem == 'BAHAN') -- gap-closure
      // "Jenis Item", produk JUAL biasa tidak boleh dipakai sbg bahan resep.
      builder: (_) => _DialogPilihProduk(
          daftar: widget.semuaProduk
              .where((p) => p.id != widget.produk?.id && p.jenisItem == 'BAHAN')
              .toList()),
    );
    if (dipilih == null) return;
    setStateIfMounted(() => _bahanBaku.add(_BahanBakuBaris(
        produkId: dipilih.id,
        nama: dipilih.nama,
        hargaAwal: _formatHargaResepAwal(dipilih.hargaBeli))));
  }

  void _hapusBahanBaku(_BahanBakuBaris b) {
    setStateIfMounted(() => _bahanBaku.remove(b));
    b.dispose();
  }

  String _kunciCacheHargaKanalToko() =>
      'pos:harga_kanal_semua:${Sesi.instance.idTokoTerpilih ?? Sesi.instance.tokoId ?? 0}';

  Future<void> _muatHargaKanalProdukAwal() async {
    final p = widget.produk;
    if (p == null) return;
    setStateIfMounted(() => _memuatHargaKanal = true);
    try {
      final cacheKey = _kunciCacheHargaKanalToko();
      final lokal = await MasterOffline.ambilObjekTersimpan(cacheKey);
      if (lokal != null && !_hargaKanalDiubahUser) {
        _terapkanDataHargaKanalKeForm(p, lokal);
      }
      final segar = await MasterOffline.objekDenganCache(
        'harga_kanal_efektif',
        const <String, dynamic>{},
        cacheKey,
      );
      if (mounted && !_hargaKanalDiubahUser) {
        _terapkanDataHargaKanalKeForm(p, segar);
      }
    } catch (_) {
      // Tetap non-blocking bila perangkat sedang luring penuh.
    } finally {
      if (mounted) setStateIfMounted(() => _memuatHargaKanal = false);
    }
  }

  void _terapkanDataHargaKanalKeForm(Produk p, Map<String, dynamic> respons) {
    final kodeTarget = p.kode.trim().toUpperCase();
    final peta = <String, double>{};
    for (final raw in (respons['data'] as List?) ?? const []) {
      if (raw is! Map) continue;
      if (raw['aktif'] == false) continue;
      final idRow = (raw['produkId'] as num?)?.toInt();
      final kodeRow = '${raw['produkKode'] ?? ''}'.trim().toUpperCase();
      final cocok = (kodeTarget.isNotEmpty && kodeRow.isNotEmpty)
          ? (kodeRow == kodeTarget)
          : (idRow == p.id);
      if (!cocok) continue;
      final kanal = '${raw['kanal'] ?? ''}'.trim().toUpperCase();
      final harga = (raw['harga'] as num?)?.toDouble() ?? 0;
      if (kLabelKanalPenjualanProduk.containsKey(kanal) && harga > 0) {
        peta[kanal] = harga;
      }
    }
    setStateIfMounted(() {
      for (final lama in _hargaKanalBaris) {
        lama.dispose();
      }
      _hargaKanalBaris.clear();
      _kanalAwalTersimpan
        ..clear()
        ..addAll(peta.keys);
      for (final kodeKanal in kLabelKanalPenjualanProduk.keys) {
        final h = peta[kodeKanal];
        if (h != null && h > 0) {
          _hargaKanalBaris.add(_HargaKanalBaris(
            kanal: kodeKanal,
            hargaAwal: _formatHargaResepAwal(h),
          ));
        }
      }
    });
  }

  void _tambahHargaKanalBaris() {
    final terpakai = _hargaKanalBaris.map((e) => e.kanal).toSet();
    String? kandidat;
    for (final k in kLabelKanalPenjualanProduk.keys) {
      if (!terpakai.contains(k)) {
        kandidat = k;
        break;
      }
    }
    if (kandidat == null) return;
    final defaultHarga = _angka(_hargaJual.text);
    setStateIfMounted(() {
      _hargaKanalDiubahUser = true;
      _hargaKanalBaris.add(_HargaKanalBaris(
        kanal: kandidat!,
        hargaAwal: defaultHarga > 0 ? _formatHargaResepAwal(defaultHarga) : '',
      ));
    });
  }

  void _isiSemuaKanalPenjualan() {
    final terpakai = _hargaKanalBaris.map((e) => e.kanal).toSet();
    final defaultHarga = _angka(_hargaJual.text);
    final teksDefault =
        defaultHarga > 0 ? _formatHargaResepAwal(defaultHarga) : '';
    setStateIfMounted(() {
      _hargaKanalDiubahUser = true;
      for (final k in kLabelKanalPenjualanProduk.keys) {
        if (!terpakai.contains(k)) {
          _hargaKanalBaris
              .add(_HargaKanalBaris(kanal: k, hargaAwal: teksDefault));
        }
      }
    });
  }

  void _samakanHargaOjolDari(_HargaKanalBaris sumber) {
    final nilaiTeks = sumber.harga.text.trim();
    setStateIfMounted(() {
      _hargaKanalDiubahUser = true;
      for (final ojol in const ['GOFOOD', 'GRABFOOD', 'SHOPEEFOOD']) {
        final idx = _hargaKanalBaris.indexWhere((e) => e.kanal == ojol);
        if (idx >= 0) {
          _hargaKanalBaris[idx].harga.text = nilaiTeks;
        } else {
          _hargaKanalBaris
              .add(_HargaKanalBaris(kanal: ojol, hargaAwal: nilaiTeks));
        }
      }
    });
  }

  void _hapusHargaKanalBaris(_HargaKanalBaris baris) {
    setStateIfMounted(() {
      _hargaKanalDiubahUser = true;
      _hargaKanalBaris.remove(baris);
    });
    baris.dispose();
  }

  Future<void> _sinkronkanHargaKanalPascaSimpan({
    required int idProdukLokal,
    required String kodeProduk,
    required String namaProduk,
    required List<Map<String, dynamic>> daftarKanalAktif,
    required Map<String, dynamic> hasilSimpanProduk,
  }) async {
    if (!Sesi.instance.bolehUbahHarga) return;
    if (!_hargaKanalDiubahUser && _kanalAwalTersimpan.isEmpty) return;

    // 1. Perbarui cache lokal Kasir/POS secara instan (Optimistic UI 0 ms)
    final cacheKey = _kunciCacheHargaKanalToko();
    try {
      final lama = await MasterOffline.ambilObjekTersimpan(cacheKey);
      final kodeUpper = kodeProduk.trim().toUpperCase();
      final sisa = <Map<String, dynamic>>[];
      for (final raw in (lama?['data'] as List?) ?? const []) {
        if (raw is! Map) continue;
        final row = Map<String, dynamic>.from(raw);
        final idRow = (row['produkId'] as num?)?.toInt();
        final kdRow = '${row['produkKode'] ?? ''}'.trim().toUpperCase();
        final milikProdukIni = (kodeUpper.isNotEmpty && kdRow.isNotEmpty)
            ? (kdRow == kodeUpper)
            : (idRow == idProdukLokal);
        if (!milikProdukIni) sisa.add(row);
      }
      final tglHariIni = DateFormat('yyyy-MM-dd').format(DateTime.now());
      for (final item in daftarKanalAktif) {
        sisa.add(<String, dynamic>{
          'produkId': idProdukLokal,
          'produkKode': kodeProduk,
          'produkNama': namaProduk,
          'kanal': item['kanal'],
          'harga': item['harga'],
          'tanggalEfektif': tglHariIni,
          'aktif': true,
        });
      }
      await CoreDb.instance.simpanCacheReferensi(
        cacheKey,
        jsonEncode(<String, dynamic>{'status': '00', 'data': sisa}),
      );
      MasterOffline.revisiBaris.value++;
    } catch (_) {}

    // 2. Fallback sinkron langsung ke endpoint si_selling_price_channel_bulk_save
    //    bila server belum mereturn flag hargaKanalTersinkron (sebelum restart Tomcat malam).
    if (hasilSimpanProduk['offline'] == true ||
        hasilSimpanProduk['hargaKanalTersinkron'] == true ||
        daftarKanalAktif.isEmpty) {
      return;
    }
    try {
      int targetProdukId = idProdukLokal;
      if (kodeProduk.isNotEmpty) {
        try {
          final analisis = await ApiClient.instance.aksi('si_price_analysis', {
            'keyword': kodeProduk,
          });
          for (final r in (analisis['data'] as List?) ?? const []) {
            if (r is Map &&
                '${r['kode'] ?? ''}'.trim().toUpperCase() ==
                    kodeProduk.toUpperCase()) {
              final idAn = (r['produkId'] ?? r['id']) as num?;
              if (idAn != null) targetProdukId = idAn.toInt();
              break;
            }
          }
        } catch (_) {}
      }
      final tgl = DateFormat('yyyy-MM-dd').format(DateTime.now());
      await ApiClient.instance.aksi('si_selling_price_channel_bulk_save', {
        'tanggal_efektif': tgl,
        'keterangan': 'Ubah harga kanal dari form Master Produk',
        if (_sebarkanHargaKanalSemuaOutlet) 'semua_toko': true,
        'items': daftarKanalAktif
            .map((e) => <String, dynamic>{
                  'produk_id': targetProdukId,
                  'produk_kode': kodeProduk,
                  'kanal': e['kanal'],
                  'harga': e['harga'],
                  'tanggal_efektif': tgl,
                })
            .toList(),
      });
    } catch (_) {
      // Cache lokal & payload outbox produk_simpan sudah tersimpan aman.
    }
  }

  void _tambahKemasan() =>
      setStateIfMounted(() => _kemasan.add(_KemasanBaris()));

  void _hapusKemasan(_KemasanBaris k) {
    setStateIfMounted(() => _kemasan.remove(k));
    k.dispose();
  }

  /// Reuse [_DialogPilihProduk] (padanan persis [_tambahBahanBaku], hanya
  /// filternya `jenisItem == 'EKSTRA'` & yang sudah dipilih disembunyikan
  /// dari daftar supaya kasir tak bisa pilih dobel produk ekstra yg sama).
  Future<void> _tambahEkstra() async {
    final dipilih = await showDialog<Produk>(
      context: context,
      builder: (_) => _DialogPilihProduk(
          title: 'Pilih Ekstra',
          tampilkanHargaJual: true,
          daftar: widget.semuaProduk
              .where((p) =>
                  p.id != widget.produk?.id &&
                  p.jenisItem == 'EKSTRA' &&
                  !_ekstraPilihan.contains(p.id))
              .toList()),
    );
    if (dipilih == null) return;
    setStateIfMounted(() => _ekstraPilihan.add(dipilih.id));
  }

  void _hapusEkstra(int produkId) {
    setStateIfMounted(() => _ekstraPilihan.remove(produkId));
  }

  /// Nama tampilan produk ekstra yg sudah dipilih -- dicari dari
  /// [widget.semuaProduk] (katalog lengkap yang sudah dimuat layar Produk,
  /// sama seperti sumber data [_DialogPilihProduk]).
  String _namaProduk(int id) {
    for (final p in widget.semuaProduk) {
      if (p.id == id) return p.nama;
    }
    return '#$id';
  }

  Future<void> _muatFoto() async {
    if (widget.produk == null) return;
    setStateIfMounted(() => _memuatFoto = true);
    final fotoServer = <_FotoBaris>[];
    try {
      final hasil = await ApiClient.instance
          .aksi('produk_foto_list', {'produk_id': widget.produk!.id});
      final data = (hasil['data'] as List?) ?? const [];
      fotoServer.addAll(data.map((d) {
        final id = (d['id'] as num).toInt();
        final url = normalisasiUrlMedia(d['urlGambar'] as String?);
        return _FotoBaris(
          id: id,
          url: url.isEmpty ? urlFotoProdukDariId(id) : url,
        );
      }));
    } catch (e) {
      // Gagal muat foto bukan error fatal utk form ini -- form tetap bisa
      // dipakai dan preview antrean lokal tetap dipulihkan di bawah.
    } finally {
      final fotoLokal = await muatGambarLokalTertunda(
        aksi: 'produk_foto_upload',
        awalanKunci: 'produk_foto:${widget.produk!.id}:',
        termasukTersinkron: true,
      );
      final lokalPerId = <int, GambarLokalTertunda>{
        for (final foto in fotoLokal)
          if (foto.idServer != null) foto.idServer!: foto,
      };
      final terpakai = <int>{};
      for (final server in fotoServer) {
        final lokal = server.id == null ? null : lokalPerId[server.id!];
        if (lokal == null) continue;
        server
          ..bytes = lokal.bytes
          ..namaFile = lokal.namaFile
          ..idAntreanLokal = lokal.idAntrean;
        terpakai.add(lokal.idAntrean);
      }

      // Migrasi antrean versi lama yang belum menyimpan id hasil server.
      // Upload ditambahkan di akhir daftar, sehingga pasangan lama diambil
      // dari belakang. Antrean baru selalu memakai idServer eksak di atas.
      final lamaTanpaId = fotoLokal
          .where((e) =>
              e.status == 'SYNCED' &&
              e.idServer == null &&
              !terpakai.contains(e.idAntrean))
          .toList();
      final serverTanpaBytes =
          fotoServer.where((e) => e.bytes == null).toList(growable: false);
      var indeksServer = serverTanpaBytes.length - 1;
      for (var i = lamaTanpaId.length - 1;
          i >= 0 && indeksServer >= 0;
          i--, indeksServer--) {
        final lokal = lamaTanpaId[i];
        serverTanpaBytes[indeksServer]
          ..bytes = lokal.bytes
          ..namaFile = lokal.namaFile
          ..idAntreanLokal = lokal.idAntrean;
        terpakai.add(lokal.idAntrean);
      }
      if (mounted) {
        setStateIfMounted(() {
          _foto
            ..clear()
            ..addAll(fotoServer)
            ..addAll(fotoLokal
                .where((foto) => foto.status != 'SYNCED')
                .where((foto) => !terpakai.contains(foto.idAntrean))
                .map((foto) => _FotoBaris(
                      bytes: foto.bytes,
                      namaFile: foto.namaFile,
                      idAntreanLokal: foto.idAntrean,
                      kunciLokal: foto.kunci,
                    )));
          _memuatFoto = false;
        });
      }
    }
  }

  /// Ekstensi berkas yg diterima -- validasi klien "wajib gambar" (spesifikasi
  /// user), pengecekan SUNGGUHAN (bisa dibaca sbg gambar) tetap terjadi lewat
  /// [kompresGambar] yg melempar [FormatException] kalau `decodeImage` gagal.
  static const _ekstensiGambarValid = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
    'heic',
    'heif'
  };

  Future<void> _pilihFoto(ImageSource sumber) async {
    if (_foto.length >= 10) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Maksimal 10 foto per produk.')));
      }
      return;
    }
    XFile? berkas;
    if (sumber == ImageSource.camera) {
      if (!mounted) return;
      berkas = await FotoProdukCameraScreen.ambil(context);
    } else {
      berkas = await ImagePicker().pickImage(source: sumber, imageQuality: 100);
    }
    if (berkas == null) return;
    final namaFile = berkas.name;
    final ekstensi =
        namaFile.contains('.') ? namaFile.split('.').last.toLowerCase() : '';
    if (!_ekstensiGambarValid.contains(ekstensi)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Format berkas wajib berupa gambar.')));
      }
      return;
    }
    final bytesAsli = await berkas.readAsBytes();
    if (bytesAsli.length > 10 * 1024 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ukuran berkas maksimal 10 MB.')));
      }
      return;
    }

    final baris = _FotoBaris(bytes: bytesAsli, namaFile: namaFile)
      ..mengunggah = true;
    setStateIfMounted(() => _foto.add(baris));

    Uint8List bytesKompres;
    try {
      // compute() -> isolate terpisah spy decode+encode JPEG foto kamera
      // resolusi tinggi tak menjank UI (lihat JavaDoc kompresGambar).
      bytesKompres = await compute(kompresGambarKeBawah500Kb, bytesAsli);
    } catch (e) {
      setStateIfMounted(() => _foto.remove(baris));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memproses gambar: $e')));
      }
      return;
    }
    baris.bytes = bytesKompres;
    // kompresGambarKeBawah500Kb selalu menghasilkan JPEG. Nama/ekstensi yang
    // dikirim harus ikut JPEG; mempertahankan `.png`/`.heic` asli membuat
    // servlet media mengirim Content-Type yang tidak cocok dengan isi berkas
    // dan sebagian renderer menampilkan ikon gambar rusak.
    final namaDasar = namaFile.replaceFirst(RegExp(r'\.[^.]+$'), '');
    baris.namaFile = '${namaDasar.isEmpty ? 'foto' : namaDasar}.jpg';

    if (widget.produk == null) {
      // Produk baru: belum punya id server -- tahan di memori, diunggah
      // batch SETELAH _simpan() sukses (lihat _simpan).
      setStateIfMounted(() => baris.mengunggah = false);
      return;
    }
    await _unggahBaris(baris, widget.produk!.id);
  }

  Future<void> _unggahBaris(_FotoBaris baris, int produkId) async {
    setStateIfMounted(() => baris.mengunggah = true);
    try {
      final hasil = await simpanGambarLocalFirst(
        aksi: 'produk_foto_upload',
        kunci: 'produk_foto:$produkId:${baris.kunciLokal}',
        body: {
          'produk_id': produkId,
          'file_base64': base64Encode(baris.bytes!),
          'nama_file': baris.namaFile ?? 'foto.jpg',
        },
      );
      if (hasil.tertunda) {
        setStateIfMounted(() {
          baris.mengunggah = false;
          baris.idAntreanLokal = hasil.idAntrean;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
              'Foto tersimpan di perangkat. Server belum dapat menerima; '
              'pengiriman akan dicoba otomatis tanpa memilih foto ulang.',
            ),
          ));
        }
        return;
      }
      // Bytes preview tidak dibuang setelah server menerima foto. URL media
      // dapat belum tersedia sesaat atau servlet server belum diperbarui.
      final idServer = (hasil.respons['id'] as num?)?.toInt();
      setStateIfMounted(() {
        baris
          ..id = idServer
          ..url = idServer == null ? null : urlFotoProdukDariId(idServer)
          ..idAntreanLokal = hasil.idAntrean
          ..mengunggah = false;
      });
    } catch (e) {
      // Preview dipertahankan. Pengguna dapat melihat foto yang dipilih dan
      // memperbaiki penolakan bisnis tanpa harus memilih berkas dari awal.
      final lokal = await muatGambarLokalTertunda(
        aksi: 'produk_foto_upload',
        awalanKunci: 'produk_foto:$produkId:${baris.kunciLokal}',
      );
      setStateIfMounted(() {
        baris.mengunggah = false;
        if (lokal.isNotEmpty) baris.idAntreanLokal = lokal.last.idAntrean;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('Foto tersimpan lokal, tetapi server menolak datanya: $e. '
                    'Periksa Log Error lalu coba sinkronkan kembali.')));
      }
    }
  }

  Future<void> _hapusFoto(_FotoBaris baris) async {
    if (baris.id == null) {
      final antreanLokal = baris.idAntreanLokal;
      if (antreanLokal != null) {
        await hapusGambarLokalTertunda(antreanLokal);
      }
      // Staged/tertunda dan belum pernah sampai ke server.
      setStateIfMounted(() => _foto.remove(baris));
      return;
    }
    setStateIfMounted(() => baris.mengunggah = true);
    try {
      // Lokal dulu, baru dikirim -- sama seperti master lain.
      await prosesSimpanMaster(context,
          aksi: 'produk_foto_hapus',
          body: {'id': baris.id},
          kunci: 'produk_foto:${baris.id}');
      setStateIfMounted(() => _foto.remove(baris));
    } catch (e) {
      setStateIfMounted(() => baris.mengunggah = false);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal menghapus foto: $e')));
      }
    }
  }

  Future<void> _bukaPemilihSumberFoto() async {
    final sumber = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Pilih dari Galeri'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Ambil Foto (Kamera)'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (sumber != null) await _pilihFoto(sumber);
  }

  Future<void> _pindaiBarcodeProduk() async {
    final hasil = await BarcodeScannerScreen.pindai(
      context,
      judul: 'Scan Barcode / QR-Code Produk',
    );
    if (hasil == null || !mounted) return;
    setStateIfMounted(() {
      _barcode.text = hasil.trim();
      _barcode.selection = TextSelection.collapsed(
        offset: _barcode.text.length,
      );
    });
  }

  Future<void> _simpan() async {
    if (widget.produk != null && !widget.produk!.detailTersedia) {
      setStateIfMounted(() => _pesanError =
          'Detail produk pada salinan lama belum lengkap. Hubungkan perangkat, '
              'muat ulang daftar Produk, lalu buka kembali form agar harga beli '
              'dan resep yang tersimpan tidak tertimpa nilai kosong.');
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    setStateIfMounted(() {
      _menyimpan = true;
      _pesanError = null;
    });
    try {
      final ubah = widget.produk != null;
      final idProduk = _idProdukEfektif;
      final hargaKanalPayload = _hargaKanalBaris
          .where((b) => _angka(b.harga.text) > 0)
          .map((b) => <String, dynamic>{
                'kanal': b.kanal,
                'harga': _angka(b.harga.text),
              })
          .toList();
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'produk_simpan',
        body: {
          if (ubah) 'id': idProduk,
          'kode': _kode.text.trim(),
          'nama': _nama.text.trim(),
          'barcode': _barcode.text.trim(),
          'harga_beli':
              _bahanBaku.isNotEmpty ? _totalHpp : _angka(_hargaBeli.text),
          'harga_jual': _angka(_hargaJual.text),
          if (!ubah ||
              (_ubahStokManual && _angka(_stok.text) != widget.produk!.stok))
            'stok': _angka(_stok.text),
          if (ubah &&
              _ubahStokManual &&
              _angka(_stok.text) != widget.produk!.stok)
            'ubah_stok_manual': true,
          'keterangan': _keterangan.text.trim(),
          'pemasok_nama': _pemasok.text.trim(),
          'satuan_id': _satuanId,
          'satuan_pembelian_id': _satuanPembelianId,
          'kategori_id': _kategoriId,
          if (_rakUtamaId != null) 'rak_utama_id': _rakUtamaId,
          'kebijakan_retur_id': _kebijakanReturId,
          'izinkan_jual_minus_stok': _izinkanJualMinusStok,
          if (_grupProdukPilihan != -1)
            'grup_produk_id':
                _grupProdukPilihan == 0 ? null : _grupProdukPilihan,
          'aktif': _aktif,
          'jenis_item': _jenisItem,
          'rute': _rute.isEmpty ? null : _rute,
          'perlu_qc': _perluQc,
          'harga_beli_manual': _hargaBeliManual,
          if (_izinHargaModalTinggi) 'izin_harga_modal_tinggi': true,
          'pack_aktif': _packAktif,
          if (_packAktif) 'satuan_pack_id': _satuanPackId,
          if (_packAktif) 'harga_pack': _angka(_hargaPack.text),
          'bahan_baku': _bahanBaku
              .map((b) => {
                    'produk': b.produkId,
                    'produk_id': b.produkId,
                    'nama': b.nama,
                    'qty': _angka(b.qty.text),
                    'harga': _angka(b.harga.text)
                  })
              .toList(),
          if (_jenisItem != 'BAHAN' &&
              (_hargaKanalDiubahUser || _hargaKanalBaris.isNotEmpty))
            'harga_kanal': hargaKanalPayload,
          if (_sebarkanHargaKanalSemuaOutlet) 'harga_kanal_semua_toko': true,
          'ekstra_pilihan': _ekstraPilihan,
          'kemasan': _kemasan
              .map((k) => {
                    'nama': k.nama.text.trim(),
                    'barcode': k.barcode.text.trim(),
                    'qtyDasar': _angka(k.qtyDasar.text),
                    'aktif': k.aktif,
                  })
              .toList(),
        },
        kunci: 'produk:$idProduk',
        // Optimistis HANYA utk edit -- baris create offline belum punya id,
        // sedangkan Produk.fromJson mewajibkannya (baris tanpa id di snapshot
        // akan membuat parsing daftar gagal saat offline). rowLokal memakai
        // nama field camelCase respons `katalog` (bukan snake_case payload)
        // supaya perubahan langsung terlihat di snapshot daftar.
        cacheKey: 'master:produk_list',
        idLokal: ubah ? null : idProduk,
        entitas: 'produk',
        rowLokal: {
          'id': idProduk,
          'kode': _kode.text.trim(),
          'nama': _nama.text.trim(),
          'barcode': _barcode.text.trim(),
          'hargaBeli':
              _bahanBaku.isNotEmpty ? _totalHpp : _angka(_hargaBeli.text),
          'hargaJual': _angka(_hargaJual.text),
          'stok': (!ubah || _ubahStokManual)
              ? _angka(_stok.text)
              : widget.produk!.stok,
          'keterangan': _keterangan.text.trim(),
          'satuanId': _satuanId,
          'satuanNama': _namaUom(_satuanId),
          'satuanPembelianId': _satuanPembelianId,
          'satuanPembelianNama': _namaUom(_satuanPembelianId),
          'kategoriId': _kategoriId,
          'rakUtamaId': _rakUtamaId,
          'rakUtamaNama': _namaRakUtama(_rakUtamaId),
          'kebijakanReturId': _kebijakanReturId,
          'izinkanJualMinusStok': _izinkanJualMinusStok,
          'aktif': _aktif,
          'jenisItem': _jenisItem,
          'rute': _rute,
          'perluQc': _perluQc,
          'hargaBeliManual': _hargaBeliManual,
          'packAktif': _packAktif,
          'satuanPackId': _satuanPackId,
          'satuanPackNama': _namaUom(_satuanPackId),
          'hargaPack': _packAktif ? _angka(_hargaPack.text) : null,
          'kemasan': _kemasan
              .map((k) => {
                    'nama': k.nama.text.trim(),
                    'barcode': k.barcode.text.trim(),
                    'qtyDasar': _angka(k.qtyDasar.text),
                    'aktif': k.aktif,
                  })
              .toList(),
        },
      );
      // produk_cache adalah sumber pencarian Kasir, Kulakan, dan Stok Opname;
      // ia terpisah dari snapshot master:produk_list di atas. Setelah edit
      // terbukti tersimpan lokal (baik server sudah menerima maupun masih
      // PENDING), perbarui cache ini juga agar barcode/nama baru langsung bisa
      // dipakai tanpa menunggu server pulih. Create tetap menunggu id server
      // karena produk_cache memakai id sebagai primary key.
      final idProdukCache = (hasil['id'] as num?)?.toInt() ?? idProduk;
      await CoreDb.instance.upsertProdukCache(
        [
          Produk.baseKeCacheRow({
            'id': idProdukCache,
            if (Sesi.instance.idTokoTerpilih != null)
              'tokoIdProduk': Sesi.instance.idTokoTerpilih,
            'kode': _kode.text.trim(),
          'barcode': _barcode.text.trim(),
          'nama': _nama.text.trim(),
          'pemasokNama': _pemasok.text.trim(),
          'hargaBeli':
              _bahanBaku.isNotEmpty ? _totalHpp : _angka(_hargaBeli.text),
          'keterangan': _keterangan.text.trim(),
          'satuanId': _satuanId,
          'satuanNama': _namaUom(_satuanId),
          'satuanPembelianId': _satuanPembelianId,
          'satuanPembelianNama': _namaUom(_satuanPembelianId),
          'kebijakanReturId': _kebijakanReturId,
          'rute': _rute,
          'perluQc': _perluQc,
          'hargaBeliManual': _hargaBeliManual,
          'packAktif': _packAktif,
          'satuanPackId': _satuanPackId,
          'satuanPackNama': _namaUom(_satuanPackId),
          'hargaPack': _packAktif ? _angka(_hargaPack.text) : null,
          'bahanBaku': _bahanBaku
              .map((b) => {
                    'produk': b.produkId,
                    'produk_id': b.produkId,
                    'nama': b.nama,
                    'qty': _angka(b.qty.text),
                    'harga': _angka(b.harga.text)
                  })
              .toList(),
          'hargaJual': _angka(_hargaJual.text),
          'stok': (!ubah || _ubahStokManual)
              ? _angka(_stok.text)
              : widget.produk!.stok,
          'kategoriId': _kategoriId,
          'kategoriNama': widget.produk?.kategoriNama ?? '',
          'rakUtamaId': _rakUtamaId,
          'rakUtamaNama': _namaRakUtama(_rakUtamaId),
          'gambarUrl': widget.produk?.gambarUrl ?? '',
          'aktif': _aktif,
          'jenisItem': _jenisItem,
          'ekstraPilihan': _ekstraPilihan,
          'kemasan': _kemasan
              .map((k) => {
                    'nama': k.nama.text.trim(),
                    'barcode': k.barcode.text.trim(),
                    'qtyDasar': _angka(k.qtyDasar.text),
                    'aktif': k.aktif,
                  })
              .toList(),
          'fotoUrls': widget.produk?.fotoUrls ?? const <String>[],
          'izinkanJualMinusStok': _izinkanJualMinusStok,
        })
      ]);
      if (_jenisItem != 'BAHAN') {
        await _sinkronkanHargaKanalPascaSimpan(
          idProdukLokal: idProdukCache,
          kodeProduk: _kode.text.trim(),
          namaProduk: _nama.text.trim(),
          daftarKanalAktif: hargaKanalPayload,
          hasilSimpanProduk: hasil,
        );
      }
      // Produk baru: baris foto yg ditahan di memori (id==null, blm pernah
      // diunggah krn belum ada produk_id) diunggah SEKARANG pakai id baru
      // dari respons ini -- lihat JavaDoc _foto/_pilihFoto.
      if (widget.produk == null) {
        final produkIdBaru = (hasil['id'] as num?)?.toInt() ?? idProduk;
        for (final baris in _foto.where((b) => b.id == null).toList()) {
          await _unggahBaris(baris, produkIdBaru);
        }
      }
      // Server TIDAK menimpa stok produk dari form ini: angkanya dicatat
      // sebagai stok opname atomik supaya Hitung Ulang Stok (yang bersumber
      // dari ledger) tidak menghapusnya. Tanpa pesan ini form tertutup diam-
      // diam dan pengguna tidak pernah tahu satu dokumen stok opname baru saja
      // tercipta atas namanya -- auditor kelak menemukan opname yang "tidak
      // dibuat siapa pun". Hanya muncul bila server benar-benar membuat
      // opname (stok diminta berbeda dari ledger); saat offline field ini
      // belum ada karena opnamenya pun belum terjadi.
      final stokDisesuaikan = hasil['stokDisesuaikan'] == true;
      final idOpname = (hasil['stokOpnameId'] as num?)?.toInt();
      if (mounted) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).pop(true);
        if (stokDisesuaikan && messenger != null) {
          final nomor = idOpname == null ? '' : ' #$idOpname';
          messenger.showSnackBar(SnackBar(
            content: Text(ubah
                ? 'Tersimpan. Perubahan stok dicatat sebagai stok opname$nomor '
                    'agar riwayat persediaan tetap utuh.'
                : 'Tersimpan. Stok awal dicatat sebagai stok opname$nomor.'),
            duration: const Duration(seconds: 6),
          ));
        }
      }
    } catch (e) {
      // Gerbang harga modal punya jalan keluar yang sah (barang promo rugi,
      // klaim garansi) dan pesan servernya menyuruh memakainya. Tanpa blok
      // ini perintah itu mustahil dijalankan: tidak ada layar yang pernah
      // mengirim izin_harga_modal_tinggi. Dicocokkan lewat KODE, bukan teks.
      if (e is ApiException &&
          e.kode == 'HARGA_MODAL_TINGGI' &&
          !_izinHargaModalTinggi &&
          mounted) {
        final setuju = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Harga modal jauh di atas harga jual'),
            content: Text(e.pesan),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Periksa lagi'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Simpan dengan persetujuan'),
              ),
            ],
          ),
        );
        if (setuju == true && mounted) {
          _izinHargaModalTinggi = true;
          try {
            await _simpan();
          } finally {
            _izinHargaModalTinggi = false;
          }
          return;
        }
      }
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ubah = widget.produk != null;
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
            title: ubah ? 'Ubah Produk' : 'Tambah Produk',
            subtitle:
                'Atur identitas, harga, stok, dan resep bahan baku produk.',
            icon: ubah ? Icons.edit_note_outlined : Icons.add_box_outlined,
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
                // Produk baru butuh create; menyunting yang sudah ada butuh
                // update. Baris produk sendiri TETAP dapat diketuk walau tidak
                // berhak: formulirnya juga dipakai MELIHAT rincian, dan
                // mengunci ketukannya menutup pembacaan, bukan penyuntingan.
                onPressed: _menyimpan ||
                        !_bolehProduk(
                            widget.produk == null ? 'create' : 'update')
                    ? null
                    : _simpan,
                icon: _menyimpan
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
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
                judul: 'Identitas Produk',
                deskripsi:
                    'Kode dan nama produk digunakan di kasir, laporan, dan pencarian stok.',
                children: [
                  AppFormTextField(
                    label: 'Kode Produk *',
                    controller: _kode,
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                  ),
                  AppFormTextField(
                    label: 'Nama Produk *',
                    controller: _nama,
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                  ),
                  AppFormTextField(
                    label: 'Barcode (opsional)',
                    controller: _barcode,
                    helperText:
                        'Pindai barcode/QR-Code dengan kamera, scanner USB, atau ketik manual.',
                    suffixIcon: IconButton(
                      onPressed: _menyimpan ? null : _pindaiBarcodeProduk,
                      icon: const Icon(Icons.qr_code_scanner),
                      tooltip: 'Scan barcode / QR-Code dengan kamera',
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _InputAutocompletePemasok(
                          controller: _pemasok,
                          daftarPemasok: widget.daftarPemasok,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _pemilihUom(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    value: _rakUtamaId,
                    isExpanded: true,
                    decoration: AppFormStyle.fieldDecoration(
                      context,
                      labelText:
                          'RAK Utama (Default Pengurangan Stok Penjualan)',
                      helperText:
                          'Saat penjualan terjadi, stok rak yang dikurangi otomatis berasal dari RAK Utama ini.',
                    ),
                    items: _itemRakUtama(),
                    onChanged: (v) => setStateIfMounted(() {
                      _rakUtamaId = v;
                      _rakUtamaNama = _namaRakUtama(v);
                    }),
                  ),
                  const SizedBox(height: 12),
                  _pemilihUom(pembelian: true),
                  if (_ringkasanKonversiPembelian().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.info.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: AppColors.info.withValues(alpha: 0.25)),
                      ),
                      child: Text(
                        _ringkasanKonversiPembelian(),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                  DropdownButtonFormField<int?>(
                    value: _kategoriId,
                    decoration: AppFormStyle.fieldDecoration(
                      context,
                      labelText: 'Kategori',
                    ),
                    items: _itemKategori(),
                    onChanged: (v) => setStateIfMounted(() => _kategoriId = v),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    value: _kebijakanReturId,
                    decoration: AppFormStyle.fieldDecoration(
                      context,
                      labelText: 'Kebijakan Retur',
                    ),
                    items: _itemKebijakanRetur(),
                    onChanged: (v) =>
                        setStateIfMounted(() => _kebijakanReturId = v),
                    validator: (v) => v == null
                        ? 'Pilih kebijakan retur; nilai baku adalah Tanpa Kebijakan Retur'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Jenis Item',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondaryOf(context))),
                  ),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                          value: 'JUAL', label: Text('Produk (Dijual)')),
                      ButtonSegment(value: 'BAHAN', label: Text('Bahan Baku')),
                      ButtonSegment(value: 'EKSTRA', label: Text('Ekstra')),
                      ButtonSegment(
                          value: 'PAKET', label: Text('Produk Paket')),
                    ],
                    selected: {_jenisItem},
                    onSelectionChanged: (s) =>
                        setStateIfMounted(() => _jenisItem = s.first),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Rute Pemenuhan Ulang Stok',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondaryOf(context))),
                  ),
                  const SizedBox(height: 6),
                  // Fase C/E: dibaca server -- BELI/PRODUKSI oleh penjadwal
                  // ambang stok; MTO_* oleh konfirmasi Sales Order lapangan.
                  DropdownButtonFormField<String>(
                    value: _rute,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: '', child: Text('Beli (bawaan)')),
                      DropdownMenuItem(
                          value: 'PRODUKSI', child: Text('Produksi Sendiri')),
                      DropdownMenuItem(
                          value: 'MTO_BELI',
                          child: Text('MTO Beli (pesan dulu, beli saat SO)')),
                      DropdownMenuItem(
                          value: 'MTO_PRODUKSI',
                          child: Text('MTO Produksi (pesan dulu, WO saat SO)')),
                    ],
                    onChanged: (v) => setStateIfMounted(() => _rute = v ?? ''),
                  ),
                  const SizedBox(height: 6),
                  // PDF Pack 31-08: settingan Pack/Combo -- jual per pack di
                  // POS dengan harga TETAP per pack.
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title:
                        const Text('Dapat dijual berupa Pack (Combo) di POS'),
                    subtitle: const Text(
                        'Kasir mendapat pilihan satuan vs pack; harga pack tetap (mis. Rp 65.000/Dus, bukan isi x harga satuan). Stok tetap turun per satuan dasar.'),
                    value: _packAktif,
                    onChanged: (v) => setStateIfMounted(() => _packAktif = v),
                  ),
                  if (_packAktif) ...[
                    DropdownButtonFormField<int>(
                      value: _satuanPackId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'UOM Pack (sekategori satuan dasar) *'),
                      items: widget.pilihanUom
                          .where((u) {
                            final dasar = _uom(_satuanId);
                            final katDasar =
                                '${dasar?['kategori'] ?? 'UNIT'}'.toUpperCase();
                            return u['aktif'] != false &&
                                (u['id'] as num?)?.toInt() != _satuanId &&
                                '${u['kategori'] ?? 'UNIT'}'.toUpperCase() ==
                                    katDasar;
                          })
                          .map((u) => DropdownMenuItem(
                              value: (u['id'] as num?)?.toInt(),
                              child: Text('${u['nama']}')))
                          .toList(),
                      onChanged: (v) =>
                          setStateIfMounted(() => _satuanPackId = v),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _hargaPack,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Harga jual per pack *',
                        helperText:
                            'Harga TETAP per pack, mis. 65000 utk Dus isi 6 (bukan 6 x harga satuan).',
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  // PDF stok & uom 30-08: kebijakan harga beli per produk.
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Harga beli manual (tidak ikut faktur)'),
                    subtitle: const Text(
                        'Mati = harga beli otomatis mengikuti faktur kulakan/BAST tervalidasi, terkonversi ke satuan dasar (Rp 1.200.000/DUS isi 6 menjadi Rp 200.000/botol).'),
                    value: _hargaBeliManual,
                    onChanged: (v) =>
                        setStateIfMounted(() => _hargaBeliManual = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Perlu QC saat hasil produksi'),
                    subtitle: const Text(
                        'OUTPUT yang diposting otomatis membuat Quality Alert dan mengkarantina batch sampai didisposisi.'),
                    value: _perluQc,
                    onChanged: (v) => setStateIfMounted(() => _perluQc = v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppSectionCard(
                judul: 'Kemasan / Barcode Multi-unit',
                aksiJudul: TextButton.icon(
                  onPressed: _tambahKemasan,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Tambah Kemasan'),
                ),
                child: _kemasan.isEmpty
                    ? Text(
                        'Opsional. Contoh: Dus 24 dengan barcode dus dan isi 24 ${_namaUom(_satuanId).isEmpty ? 'unit stok' : _namaUom(_satuanId)}. Scan barcode tersebut di Kasir langsung menambah 24 unit; UOM akuntansi tidak berubah.',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondaryOf(context)),
                      )
                    : Column(
                        children: _kemasan
                            .map((k) => Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(children: [
                                    Expanded(
                                      flex: 3,
                                      child: TextFormField(
                                        controller: k.nama,
                                        decoration:
                                            AppFormStyle.fieldDecoration(
                                                context,
                                                labelText: 'Nama (mis. Dus 24)',
                                                isDense: true),
                                        validator: (v) =>
                                            v == null || v.trim().isEmpty
                                                ? 'Wajib'
                                                : null,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 4,
                                      child: TextFormField(
                                        controller: k.barcode,
                                        decoration:
                                            AppFormStyle.fieldDecoration(
                                                context,
                                                labelText: 'Barcode kemasan',
                                                isDense: true),
                                        validator: (v) =>
                                            v == null || v.trim().isEmpty
                                                ? 'Wajib'
                                                : null,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 2,
                                      child: TextFormField(
                                        controller: k.qtyDasar,
                                        keyboardType: TextInputType.number,
                                        decoration: AppFormStyle.fieldDecoration(
                                            context,
                                            labelText:
                                                'Isi ${_namaUom(_satuanId)}',
                                            isDense: true),
                                        validator: (v) {
                                          final n = _angka(v ?? '');
                                          return n <= 0 ||
                                                  n != n.roundToDouble()
                                              ? 'Bulat > 0'
                                              : null;
                                        },
                                      ),
                                    ),
                                    Switch(
                                      value: k.aktif,
                                      onChanged: (v) =>
                                          setStateIfMounted(() => k.aktif = v),
                                    ),
                                    IconButton(
                                      onPressed: () => _hapusKemasan(k),
                                      icon: const Icon(Icons.delete_outline),
                                      color: AppColors.danger,
                                      tooltip: 'Hapus kemasan',
                                    ),
                                  ]),
                                ))
                            .toList(),
                      ),
              ),
              const SizedBox(height: 12),
              // Fase A: aturan harga grosir per produk. Hanya untuk produk
              // TERSIMPAN (butuh id server) dan pemegang izin ubah harga --
              // aturan grosir adalah keputusan harga.
              if (widget.produk?.id != null &&
                  Sesi.instance.bolehUbahHarga) ...[
                HargaGrosirEditor(
                  produkId: widget.produk!.id,
                  satuanNama: _namaUom(_satuanId),
                ),
                const SizedBox(height: 12),
              ],
              AppFormSection(
                judul: 'Harga & Stok',
                children: [
                  // Kebijakan ubah harga per toko: bila akun ini tidak diberi akses,
                  // kolom harga dikunci dan alasannya ditampilkan -- bukan dibiarkan
                  // diketik lalu ditolak server setelah tombol Simpan ditekan.
                  if (!Sesi.instance.bolehUbahHarga)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.45)),
                      ),
                      child: Row(children: [
                        const Icon(Icons.lock_outline,
                            size: 18, color: Colors.orange),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(Sesi.instance.pesanTidakBolehUbahHarga,
                              style: const TextStyle(fontSize: 12)),
                        ),
                      ]),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Sesi.instance.bolehUbahHarga
                            ? AppFormTextField(
                                label: 'Harga Beli',
                                controller: _hargaBeli,
                                enabled: _bahanBaku.isEmpty,
                                keyboardType: TextInputType.number,
                                helperText: _bahanBaku.isNotEmpty
                                    ? (_jenisItem == 'PAKET'
                                        ? 'Otomatis dari Komponen Paket (${_formatRupiah.format(_totalHpp)})'
                                        : 'Otomatis dari Bahan Baku (${_formatRupiah.format(_totalHpp)})')
                                    : null,
                              )
                            : AppHargaTerkunci(
                                label: 'Harga Beli',
                                nilai: _formatRupiah
                                    .format(_angka(_hargaBeli.text)),
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Sesi.instance.bolehUbahHarga
                            ? AppFormTextField(
                                label: 'Harga Jual',
                                controller: _hargaJual,
                                keyboardType: TextInputType.number,
                              )
                            : AppHargaTerkunci(
                                label: 'Harga Jual',
                                nilai: _formatRupiah
                                    .format(_angka(_hargaJual.text)),
                              ),
                      ),
                    ],
                  ),
                  if (ubah)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        'Sesuaikan Stok Fisik Manual dari Form Ini',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        'Secara bawaan kolom Stok dikunci saat mengubah Harga/Kategori/Satuan agar tidak tercipta jurnal Penyesuaian Stok (Opname) tanpa sengaja. Aktifkan hanya bila ingin mengoreksi stok fisik produk ini.',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      value: _ubahStokManual,
                      onChanged: (v) => setStateIfMounted(() {
                        _ubahStokManual = v;
                        if (!v && widget.produk != null) {
                          _stok.text = widget.produk!.stok.toString();
                        }
                      }),
                    ),
                  AppFormTextField(
                    label: ubah
                        ? (_ubahStokManual
                            ? 'Stok Fisik Baru (Akan Dicatat sebagai Penyesuaian Stok)'
                            : 'Stok Saat Ini (Terkunci — Ubah lewat Stok Opname / Pengadaan)')
                        : 'Stok Awal',
                    controller: _stok,
                    enabled: !ubah || _ubahStokManual,
                    keyboardType: const TextInputType.numberWithOptions(
                        signed: true, decimal: true),
                  ),
                  AppFormTextField(
                    label: 'Keterangan',
                    controller: _keterangan,
                    maxLines: 2,
                  ),
                ],
              ),
              if (_jenisItem != 'BAHAN') ...[
                const SizedBox(height: 12),
                AppSectionCard(
                  judul: 'Harga Jual per Kanal Penjualan',
                  aksiJudul: Sesi.instance.bolehUbahHarga
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_hargaKanalBaris.length <
                                kLabelKanalPenjualanProduk.length)
                              TextButton.icon(
                                onPressed: _isiSemuaKanalPenjualan,
                                icon: const Icon(Icons.playlist_add, size: 16),
                                label: const Text('Semua Kanal'),
                              ),
                            if (_hargaKanalBaris.length <
                                kLabelKanalPenjualanProduk.length)
                              TextButton.icon(
                                onPressed: _tambahHargaKanalBaris,
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Tambah'),
                              ),
                          ],
                        )
                      : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_memuatHargaKanal && _hargaKanalBaris.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: LinearProgressIndicator(minHeight: 2),
                        ),
                      if (_hargaKanalBaris.isEmpty)
                        Text(
                          'Belum ada harga khusus kanal -- semua kanal reguler otomatis mengikuti Harga Jual Toko (Standar). Tambahkan kanal di sini untuk mengatur harga berbeda di Dine In, Take Away, Satelit, GoFood, GrabFood, ShopeeFood, TikTok, QPON, atau Bazar.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondaryOf(context),
                          ),
                        )
                      else
                        ..._hargaKanalBaris.map((hk) {
                          final terpakaiLain = _hargaKanalBaris
                              .where((x) => !identical(x, hk))
                              .map((x) => x.kanal)
                              .toSet();
                          final adalahOjol = hk.kanal == 'GOFOOD' ||
                              hk.kanal == 'GRABFOOD' ||
                              hk.kanal == 'SHOPEEFOOD';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: DropdownButtonFormField<String>(
                                    // ignore: deprecated_member_use
                                    value: hk.kanal,
                                    isExpanded: true,
                                    decoration: AppFormStyle.fieldDecoration(
                                      context,
                                      labelText: 'Kanal Penjualan',
                                      isDense: true,
                                    ),
                                    items: kLabelKanalPenjualanProduk.entries
                                        .where((e) =>
                                            e.key == hk.kanal ||
                                            !terpakaiLain.contains(e.key))
                                        .map((e) => DropdownMenuItem<String>(
                                              value: e.key,
                                              child: Text(
                                                e.value,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 13),
                                              ),
                                            ))
                                        .toList(),
                                    onChanged: Sesi.instance.bolehUbahHarga
                                        ? (v) {
                                            if (v == null) return;
                                            setStateIfMounted(() {
                                              _hargaKanalDiubahUser = true;
                                              hk.kanal = v;
                                            });
                                          }
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 3,
                                  child: TextField(
                                    controller: hk.harga,
                                    enabled: Sesi.instance.bolehUbahHarga,
                                    keyboardType: TextInputType.number,
                                    decoration: AppFormStyle.fieldDecoration(
                                      context,
                                      labelText: 'Harga Jual Kanal',
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setStateIfMounted(
                                        () => _hargaKanalDiubahUser = true),
                                  ),
                                ),
                                if (adalahOjol && Sesi.instance.bolehUbahHarga)
                                  IconButton(
                                    icon: const Icon(Icons.sync_alt, size: 18),
                                    tooltip:
                                        'Samakan harga ke GoFood, GrabFood & ShopeeFood',
                                    onPressed: () => _samakanHargaOjolDari(hk),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  tooltip: 'Hapus harga kanal ini',
                                  onPressed: Sesi.instance.bolehUbahHarga
                                      ? () => _hapusHargaKanalBaris(hk)
                                      : null,
                                ),
                              ],
                            ),
                          );
                        }),
                      if (_hargaKanalBaris.isNotEmpty &&
                          (Sesi.instance.isAdmin || Sesi.instance.multiToko))
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _sebarkanHargaKanalSemuaOutlet,
                          onChanged: Sesi.instance.bolehUbahHarga
                              ? (v) => setStateIfMounted(() =>
                                  _sebarkanHargaKanalSemuaOutlet = v ?? false)
                              : null,
                          title: const Text(
                            'Terapkan harga kanal produk ini ke seluruh outlet aktif',
                            style: TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      const Divider(),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _hargaJual,
                        builder: (context, val, _) => Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Harga Toko (Standar)',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                            Text(
                              _formatRupiah.format(_angka(val.text)),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              AppSectionCard(
                judul: _jenisItem == 'PAKET'
                    ? 'Komponen Paket & HPP Otomatis'
                    : 'Bahan Baku (Resep) & HPP Otomatis',
                aksiJudul: TextButton.icon(
                    onPressed: _jenisItem == 'PAKET'
                        ? _tambahKomponenPaket
                        : _tambahBahanBaku,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Tambah')),
                child: _bahanBaku.isEmpty
                    ? Text(
                        _jenisItem == 'PAKET'
                            ? 'Belum ada komponen -- Harga Beli diisi manual. Tambahkan produk aktif di sini sebagai komponen paket (HPP dihitung otomatis).'
                            : 'Belum ada resep -- Harga Beli diisi manual. Tambahkan komponen di sini kalau produk ini dirakit dari bahan lain (HPP dihitung otomatis).',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondaryOf(context)))
                    : Column(
                        children: [
                          ..._bahanBaku.map((b) => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                        flex: 3,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(b.nama,
                                                style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight:
                                                        FontWeight.w500)),
                                            if (_jenisItem == 'PAKET' &&
                                                b.hargaJual > 0)
                                              Text(
                                                'Eceran: ${_formatRupiah.format(b.hargaJual)}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      AppColors.textSecondaryOf(
                                                          context),
                                                ),
                                              ),
                                          ],
                                        )),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 2,
                                      child: TextField(
                                        controller: b.qty,
                                        keyboardType: TextInputType.number,
                                        decoration:
                                            AppFormStyle.fieldDecoration(
                                          context,
                                          labelText: 'Qty',
                                          isDense: true,
                                        ),
                                        onChanged: (_) =>
                                            setStateIfMounted(() {}),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 3,
                                      child: TextField(
                                        controller: b.harga,
                                        keyboardType: TextInputType.number,
                                        decoration:
                                            AppFormStyle.fieldDecoration(
                                          context,
                                          labelText: 'HPP Satuan',
                                          isDense: true,
                                        ),
                                        onChanged: (_) =>
                                            setStateIfMounted(() {}),
                                      ),
                                    ),
                                    IconButton(
                                        icon: const Icon(Icons.close, size: 18),
                                        onPressed: () => _hapusBahanBaku(b)),
                                  ],
                                ),
                              )),
                          const Divider(),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Total HPP (Modal)',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold)),
                              Text(_formatRupiah.format(_totalHpp),
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.primary)),
                            ],
                          ),
                          if (_jenisItem == 'PAKET' &&
                              _totalHargaJualEceranKomponen > 0) ...[
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Total Nilai Eceran Komponen',
                                    style: TextStyle(fontSize: 12)),
                                Text(
                                    _formatRupiah
                                        .format(_totalHargaJualEceranKomponen),
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                              ],
                            ),
                            if (_angka(_hargaJual.text) > 0 &&
                                _totalHargaJualEceranKomponen >
                                    _angka(_hargaJual.text)) ...[
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Hemat Promo Bundling',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.green,
                                          fontWeight: FontWeight.w600)),
                                  Text(
                                    _formatRupiah.format(
                                        _totalHargaJualEceranKomponen -
                                            _angka(_hargaJual.text)),
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.green,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 4),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () {
                                  setStateIfMounted(() {
                                    _hargaJual.text =
                                        _totalHargaJualEceranKomponen
                                            .toStringAsFixed(0);
                                  });
                                },
                                icon: const Icon(Icons.auto_fix_high, size: 14),
                                label: const Text(
                                    'Samakan Harga Jual dgn Total Eceran',
                                    style: TextStyle(fontSize: 11)),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: 12),
              AppSectionCard(
                judul: 'Pilih Ekstra (Add-on)',
                aksiJudul: TextButton.icon(
                    onPressed: _tambahEkstra,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Tambah')),
                child: _ekstraPilihan.isEmpty
                    ? Text(
                        'Belum ada ekstra -- tambahkan produk bertipe "Ekstra" di sini kalau produk ini boleh dijual bersama add-on pilihan (mis. topping/rasa tambahan). Pelanggan memilihnya lewat kotak "Pilih Ekstra" saat produk ini ditambahkan ke keranjang di Kasir.',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondaryOf(context)))
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _ekstraPilihan
                            .map((id) => Chip(
                                  label: Text(_namaProduk(id)),
                                  onDeleted: () => _hapusEkstra(id),
                                ))
                            .toList(),
                      ),
              ),
              const SizedBox(height: 12),
              AppSectionCard(
                judul: 'Foto Produk (maks 10)',
                aksiJudul: TextButton.icon(
                    onPressed: _foto.length >= 10 || _memuatFoto
                        ? null
                        : _bukaPemilihSumberFoto,
                    icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                    label: const Text('Tambah Foto')),
                child: _memuatFoto
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Center(
                            child: SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))),
                      )
                    : _foto.isEmpty
                        ? Text(
                            'Belum ada foto -- tambahkan hingga 10 foto (galeri atau kamera). Berkas otomatis dikompres di bawah 500 KB sebelum diunggah. Kalau lebih dari 1 foto, tampilan di Kasir akan berganti otomatis tiap 3 detik.',
                            style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondaryOf(context)))
                        : Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: _foto
                                .map((baris) => Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: SizedBox(
                                            width: 84,
                                            height: 84,
                                            child: baris.bytes != null
                                                ? Image.memory(baris.bytes!,
                                                    fit: BoxFit.cover)
                                                : Image.network(
                                                    baris.url ?? '',
                                                    fit: BoxFit.cover,
                                                    errorBuilder:
                                                        (_, __, ___) =>
                                                            Container(
                                                      color: AppColors.borderOf(
                                                          context),
                                                      child: const Icon(
                                                          Icons
                                                              .broken_image_outlined,
                                                          size: 20),
                                                    ),
                                                  ),
                                          ),
                                        ),
                                        if (baris.mengunggah)
                                          Positioned.fill(
                                            child: Container(
                                              decoration: BoxDecoration(
                                                color: Colors.black38,
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: const Center(
                                                child: SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color: Colors.white),
                                                ),
                                              ),
                                            ),
                                          )
                                        else
                                          Positioned(
                                            top: -6,
                                            right: -6,
                                            child: InkWell(
                                              onTap: () => _hapusFoto(baris),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.all(2),
                                                decoration: const BoxDecoration(
                                                  color: Colors.black87,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(Icons.close,
                                                    size: 14,
                                                    color: Colors.white),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ))
                                .toList(),
                          ),
              ),
              const SizedBox(height: 8),
              AppFormSection(
                judul: 'Pengaturan',
                children: [
                  if (Sesi.instance.bolehMenuVarianBaru('grup_produk'))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FutureBuilder<Map<String, dynamic>>(
                        future: _grupProdukFuture ??=
                            MasterOffline.daftarDenganCache(
                                'grup_produk_list', {}, 'master:grup_produk'),
                        builder: (c, snap) {
                          final data = ((snap.data?['data'] as List?) ?? [])
                              .map((e) => Map<String, dynamic>.from(e as Map))
                              .toList();
                          final grupUnik = <int, Map<String, dynamic>>{};
                          for (final grup in data) {
                            final id = (grup['id'] as num?)?.toInt();
                            if (id != null && id > 0) {
                              grupUnik.putIfAbsent(id, () => grup);
                            }
                          }
                          return DropdownButtonFormField<int>(
                            value: _grupProdukPilihan,
                            decoration: const InputDecoration(
                                labelText: 'Grup Produk (Harga Terpusat)',
                                helperText:
                                    'Bila dipilih, HPP/harga jual produk ini ditimpa setiap grup disimpan'),
                            items: [
                              const DropdownMenuItem<int>(
                                  value: -1, child: Text('(Tidak diubah)')),
                              const DropdownMenuItem<int>(
                                  value: 0,
                                  child: Text('Tanpa Grup (lepaskan)')),
                              ...grupUnik.values.map((g) =>
                                  DropdownMenuItem<int>(
                                      value: (g['id'] as num).toInt(),
                                      child: Text('${g['nama']}'))),
                            ],
                            onChanged: (v) => setStateIfMounted(
                                () => _grupProdukPilihan = v ?? -1),
                          );
                        },
                      ),
                    ),
                  AppFormSwitchTile(
                    title: 'Boleh dijual walau stok minus',
                    value: _izinkanJualMinusStok,
                    onChanged: (v) =>
                        setStateIfMounted(() => _izinkanJualMinusStok = v),
                  ),
                  AppFormSwitchTile(
                    title: 'Aktif (tampil di Kasir)',
                    value: _aktif,
                    onChanged: (v) => setStateIfMounted(() => _aktif = v),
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

/// Dialog pencarian produk sederhana -- dipakai [_FormProdukState._tambahBahanBaku]
/// (Bahan Baku) & [_FormProdukState._tambahEkstra] (Ekstra) utk memilih dari
/// daftar produk yg SUDAH dimuat layar Produk (tak perlu round-trip server
/// baru, katalog di memori sudah cukup) -- [title] membedakan judul dialog
/// antara kedua pemanggil, filter `daftar`-nya sendiri jadi tanggung jawab
/// pemanggil (lihat `jenisItem == 'BAHAN'` vs `jenisItem == 'EKSTRA'`).
class _DialogPilihProduk extends StatefulWidget {
  final List<Produk> daftar;
  final String title;

  /// `false` (default, Bahan Baku) = kolom harga menampilkan Harga Beli
  /// (dipakai HPP). `true` (Ekstra) = menampilkan Harga Jual (itulah harga
  /// yg dibebankan ke pelanggan saat add-on ini dipilih di Kasir).
  final bool tampilkanHargaJual;
  const _DialogPilihProduk(
      {required this.daftar,
      this.title = 'Pilih Bahan Baku',
      this.tampilkanHargaJual = false});

  @override
  State<_DialogPilihProduk> createState() => _DialogPilihProdukState();
}

class _DialogPilihProdukState extends State<_DialogPilihProduk> {
  String _kataKunci = '';

  @override
  Widget build(BuildContext context) {
    final tersaring = widget.daftar
        .where((p) =>
            _kataKunci.isEmpty ||
            p.nama.toLowerCase().contains(_kataKunci.toLowerCase()) ||
            p.kode.toLowerCase().contains(_kataKunci.toLowerCase()))
        .take(50)
        .toList();
    return AppDetailDialogShell(
      title: widget.title,
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'))
      ],
      children: [
        AppSearchField(
          labelText: 'Cari Produk',
          hintText: 'Cari produk...',
          scanProduk: true,
          gayaForm: true,
          autofocus: true,
          debounce: Duration.zero,
          onChanged: (v) => setStateIfMounted(() => _kataKunci = v),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 420,
          child: tersaring.isEmpty
              ? Center(
                  child: Text(
                    'Tidak ditemukan.',
                    style: TextStyle(color: AppColors.textSecondaryOf(context)),
                  ),
                )
              : AppDataTable(
                  minWidth: 620,
                  emptyText: 'Tidak ditemukan.',
                  columns: [
                    const AppTableColumn('Produk', flex: 3),
                    const AppTableColumn('Kode', flex: 2),
                    AppTableColumn(
                        widget.tampilkanHargaJual ? 'Harga Jual' : 'Harga Beli',
                        flex: 2,
                        align: TextAlign.right),
                  ],
                  rows: tersaring.map((p) {
                    return AppTableRowData(
                      cells: [
                        AppTableCell(
                          flex: 3,
                          child: SelTeksDenganSinkron(
                              kunci: 'produk:${p.id}', teks: p.nama),
                        ),
                        AppTableCell.text(p.kode, flex: 2),
                        AppTableCell.text(
                          _formatRupiah.format(widget.tampilkanHargaJual
                              ? p.hargaJual
                              : p.hargaBeli),
                          flex: 2,
                          align: TextAlign.right,
                        ),
                      ],
                      onTap: () => Navigator.of(context).pop(p),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }
}

/// Widget peraga teks dengan penyorotan (highlight) warna kuning muda pada
/// bagian teks yang cocok dengan inisial/kata kunci pencarian pemasok.
class _TeksSorotPemasok extends StatelessWidget {
  final String teks;
  final String kataKunci;
  final TextStyle? style;

  const _TeksSorotPemasok({
    required this.teks,
    required this.kataKunci,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final kata = kataKunci.trim().toLowerCase();
    if (kata.isEmpty || !teks.toLowerCase().contains(kata)) {
      return Text(teks, style: style);
    }

    final spans = <TextSpan>[];
    final defaultStyle = style ?? DefaultTextStyle.of(context).style;
    final hlStyle = defaultStyle.copyWith(
      backgroundColor: const Color(0xFFFFF176),
      color: Colors.black87,
      fontWeight: FontWeight.bold,
    );

    final lower = teks.toLowerCase();
    int start = 0;
    while (true) {
      final index = lower.indexOf(kata, start);
      if (index < 0) {
        spans.add(TextSpan(text: teks.substring(start), style: defaultStyle));
        break;
      }
      if (index > start) {
        spans.add(
            TextSpan(text: teks.substring(start, index), style: defaultStyle));
      }
      spans.add(TextSpan(
        text: teks.substring(index, index + kata.length),
        style: hlStyle,
      ));
      start = index + kata.length;
    }

    return RichText(text: TextSpan(children: spans));
  }
}

/// Dialog pemilihan pemasok utama untuk menyaring daftar produk (seperti Accurate).
/// Menyediakan kotak pencarian instan dan opsi "Semua Pemasok (Tanpa Filter)".
class _DialogPilihPemasok extends StatefulWidget {
  final String? pemasokSaatIni;
  final List<String> daftarPemasok;

  const _DialogPilihPemasok({
    this.pemasokSaatIni,
    required this.daftarPemasok,
  });

  @override
  State<_DialogPilihPemasok> createState() => _DialogPilihPemasokState();
}

class _DialogPilihPemasokState extends State<_DialogPilihPemasok> {
  final TextEditingController _cariCtrl = TextEditingController();
  String _kataKunci = '';

  @override
  void dispose() {
    _cariCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kata = _kataKunci.trim().toLowerCase();
    final tersaring = widget.daftarPemasok
        .where((p) => kata.isEmpty || p.toLowerCase().contains(kata))
        .toList();

    return AlertDialog(
      title: const Text('Pilih Pemasok Utama', style: TextStyle(fontSize: 16)),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 440,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _cariCtrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Ketik nama pemasok...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _kataKunci.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _cariCtrl.clear();
                          setState(() => _kataKunci = '');
                        },
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onChanged: (v) => setState(() => _kataKunci = v),
            ),
            const SizedBox(height: 8),
            ListTile(
              dense: true,
              leading: const Icon(Icons.all_inclusive, size: 20),
              title: const Text('Semua Pemasok (Tanpa Filter)'),
              trailing: widget.pemasokSaatIni == null
                  ? Icon(Icons.check, color: AppColors.primary, size: 20)
                  : null,
              onTap: () => Navigator.of(context).pop('__SEMUA__'),
            ),
            const Divider(height: 1),
            Expanded(
              child: tersaring.isEmpty
                  ? Center(
                      child: Text(
                        'Pemasok tidak ditemukan.',
                        style: TextStyle(
                          color: AppColors.textSecondaryOf(context),
                          fontSize: 13,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: tersaring.length,
                      itemBuilder: (ctx, idx) {
                        final nama = tersaring[idx];
                        final terpilih = widget.pemasokSaatIni == nama;
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.local_shipping_outlined,
                              size: 18),
                          title: _TeksSorotPemasok(
                            teks: nama,
                            kataKunci: _kataKunci,
                            style: TextStyle(
                              fontWeight: terpilih
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: terpilih ? AppColors.primary : null,
                            ),
                          ),
                          trailing: terpilih
                              ? Icon(Icons.check,
                                  color: AppColors.primary, size: 20)
                              : null,
                          onTap: () => Navigator.of(context).pop(nama),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
      ],
    );
  }
}

/// Field autocomplete untuk Pemasok Utama di form produk.
/// Memunculkan dropdown saran saat pengguna mengetik inisial nama pemasok
/// dengan penanda sorotan kuning pada bagian yang cocok. Pengguna tetap bebas
/// mengetik nama pemasok baru jika belum ada di database.
class _InputAutocompletePemasok extends StatefulWidget {
  final TextEditingController controller;
  final List<String> daftarPemasok;

  const _InputAutocompletePemasok({
    required this.controller,
    required this.daftarPemasok,
  });

  @override
  State<_InputAutocompletePemasok> createState() =>
      _InputAutocompletePemasokState();
}

class _InputAutocompletePemasokState extends State<_InputAutocompletePemasok> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      optionsBuilder: (TextEditingValue textEditingValue) {
        final query = textEditingValue.text.trim().toLowerCase();
        if (query.isEmpty) {
          return widget.daftarPemasok.take(15);
        }
        return widget.daftarPemasok
            .where((p) => p.toLowerCase().contains(query))
            .take(20);
      },
      onSelected: (String pilihan) {
        widget.controller.text = pilihan;
      },
      fieldViewBuilder:
          (context, textEditingController, focusNode, onFieldSubmitted) {
        return TextFormField(
          controller: textEditingController,
          focusNode: focusNode,
          decoration: AppFormStyle.fieldDecoration(
            context,
            labelText: 'Nama Pemasok Utama',
            hintText: 'mis. AB Grosir',
          ).copyWith(
            suffixIcon: const Icon(Icons.arrow_drop_down, size: 20),
          ),
          onFieldSubmitted: (val) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: AppColors.borderOf(context)),
            ),
            color: Theme.of(context).cardColor,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options.elementAt(index);
                  return InkWell(
                    onTap: () => onSelected(option),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          const Icon(Icons.local_shipping_outlined,
                              size: 16, color: Colors.grey),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _TeksSorotPemasok(
                              teks: option,
                              kataKunci: widget.controller.text,
                              style: TextStyle(
                                fontSize: 13,
                                color: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
