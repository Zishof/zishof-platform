import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_hw/core_hw.dart';
import 'package:core_db/core_db.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pergerakan_stok_tab.dart';
import '../api_client.dart';
import '../app_variant.dart';
import '../services/hpp_opname.dart';
import '../services/diff_daftar_lokal.dart';
import '../services/master_offline.dart';
import '../services/sinkron_stok_opname.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';
import '../widgets/app_components.dart';
import '../widgets/app_shell.dart';
import '../widgets/aksi_baris_menu.dart';
import '../widgets/kilau_perubahan.dart';
import '../widgets/penanda_data_tersimpan.dart';
import '../widgets/pencarian_produk_banbox.dart';
import '../services/pencarian_produk_lokal.dart';
import '../widgets/proses_simpan_master.dart';
import '../widgets/safe_state.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/rincian_intip_dialog.dart';
import 'tab_so_grand.dart';
import 'tab_riwayat_so_grand.dart';
import 'proses_stok_opname_dialog.dart';
import 'tab_pkm_screen.dart';
import '../services/simpan_berkas_helper.dart';

final _formatAngka = NumberFormat.decimalPattern('id_ID');
final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

/// Layar Stok Opname (padanan stokopname.html/stokopname-renderer.js Electron)
/// -- sub-tab: Kartu Mutasi Stok (dasbor), SO Harian (barang terjual pada
/// tanggal pilihan), Input Opname (satu produk per
/// simpan), SO by Scan (antrean batch -- scan banyak produk berturut-turut,
/// baru disimpan SEMUA sekaligus lewat tombol "Simpan Semua", padanan mode
/// cepat versi Electron utk opname banyak barang tanpa menunggu round-trip
/// server tiap satu scan). Beda dari Electron: kamera di sini NATIVE
/// (mobile_scanner/MLKit lewat core_hw.BarcodeScannerScreen), bukan
/// Html5Qrcode berbasis web -- pengalaman scan harusnya lebih responsif.
class StokOpnameScreen extends StatefulWidget {
  final int tabAwal;
  const StokOpnameScreen({super.key, this.tabAwal = 0});

  @override
  State<StokOpnameScreen> createState() => _StokOpnameScreenState();
}

class _StokOpnameScreenState extends State<StokOpnameScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  List<Map<String, dynamic>> _daftarRakToko = [];
  int? _rakTerpilihId;
  String _rakTerpilihNama = '';

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 9, vsync: this, initialIndex: widget.tabAwal.clamp(0, 8));
    _tab.addListener(_saatTabBerubah);
    _muatDaftarRakToko();
  }

  Future<void> _muatDaftarRakToko() async {
    try {
      final payload = <String, dynamic>{};
      if (Sesi.instance.idTokoTerpilih != null) {
        payload['toko_id'] = Sesi.instance.idTokoTerpilih;
      }
      final res = await ApiClient.instance.aksi('rak_list', payload);
      final list = ((res['data'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setStateIfMounted(() {
        _daftarRakToko = list;
        /*
         * Catatan Arsitektur Filter Rak Stok Opname:
         * Biarkan _rakTerpilihId tetap null ("Semua Rak / Default RAK Utama") saat awal halaman dibuka
         * agar tab SO Grand dan tab lainnya menampilkan seluruh rak toko (bukan mengunci tampilan
         * hanya pada RAK Utama). Saat petugas menginput stok opname tanpa memilih rak spesifik,
         * server otomatis mencatat ke RAK Utama produk masing-masing.
         */
      });
    } catch (_) {}
  }

  void _saatTabBerubah() {
    if (!_tab.indexIsChanging && mounted) setStateIfMounted(() {});
  }

  @override
  void dispose() {
    _tab.removeListener(_saatTabBerubah);
    _tab.dispose();
    super.dispose();
  }

  /// "Unduh Excel" (gap-closure, padanan tombol yg sudah ada di JSP
  /// `kantin/stok/index.jsp` -- lihat JavaDoc server `KantinHelper.soEksporExcel`).
  /// BEDA dari riwayat hari ini yg tampil di tab Input Opname -- ini SELURUH
  /// riwayat toko, bukan cuma hari ini, supaya unduhan berguna sbg arsip.
  /// "Template Excel" -- mengunduh template Excel siap isi untuk Stok Opname.
  /// Berisi daftar produk aktif toko dengan stok sistem saat ini, sementara
  /// kolom stok fisik dan keterangan dikosongkan agar petugas lapangan dapat
  /// mengisinya secara offline lalu mengunggahnya via tombol "Unggah Excel".
  Future<void> _unduhTemplateExcel() async {
    try {
      final payload = <String, dynamic>{};
      final tokoId = Sesi.instance.idTokoTerpilih;
      if (tokoId != null && tokoId > 0) {
        payload['toko_id'] = tokoId;
      }
      final hasil = await ApiClient.instance.aksi('so_template_excel', payload);
      final b64 = hasil['fileBase64'] as String?;
      if (b64 == null || b64.isEmpty) {
        throw Exception('Server tidak mengembalikan berkas template.');
      }
      final bytes = base64Decode(b64);
      final namaFile = (hasil['namaFile'] as String?) ?? 'TemplateStokOpname.xlsx';
      final path = await SimpanBerkasHelper.simpanBytes(
          dialogTitle: 'Simpan Template Stok Opname Excel',
          fileName: namaFile,
          bytes: bytes,
          allowedExtensions: ['xlsx']);
      if (path == null) return;
      await File(path).writeAsBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Template Stok Opname disimpan: $path')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mengunduh template: $e')));
      }
    }
  }

  Future<void> _eksporExcel() async {
    try {
      final payload = <String, dynamic>{};
      final tokoId = Sesi.instance.idTokoTerpilih;
      if (tokoId != null && tokoId > 0) {
        payload['toko_id'] = tokoId;
      }
      final hasil = await ApiClient.instance.aksi('so_ekspor_excel', payload);
      final b64 = hasil['fileBase64'] as String?;
      if (b64 == null || b64.isEmpty) {
        throw Exception('Server tidak mengembalikan berkas.');
      }
      final bytes = base64Decode(b64);
      final namaFile = (hasil['namaFile'] as String?) ?? 'StokOpname.xlsx';
      final path = await SimpanBerkasHelper.simpanBytes(
          dialogTitle: 'Simpan Stok Opname Excel',
          fileName: namaFile,
          bytes: bytes,
          allowedExtensions: ['xlsx']);
      if (path == null) return;
      // Desktop: saveFile hanya mengembalikan path (belum menulis) -- mobile
      // sudah menulis via `bytes`, tulis ulang di sini idempoten (byte sama)
      // supaya satu jalur kode bekerja di kedua platform (pola sama produk_screen.dart).
      await File(path).writeAsBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Stok Opname disimpan: $path')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengekspor: $e')));
      }
    }
  }

  /// "Unggah Excel" adalah impor massal online-only: setiap baris dicatat
  /// server sebagai hasil opname baru. Proses ini tidak boleh dimasukkan ke
  /// antrean offline karena hasil impor parsial dapat membuat pengiriman ulang
  /// menggandakan baris yang sudah tersimpan.
  ///
  /// Server tidak memperbarui catatan opname lama. Karena itu, saat hanya
  /// sebagian baris diterima, pengguna harus memeriksa riwayat dahulu dan
  /// mengirim ulang hanya baris yang belum tersimpan.
  Future<void> _unggahExcel() async {
    try {
      final hasilPilih = await FilePicker.platform.pickFiles(
          type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
      if (hasilPilih == null ||
          hasilPilih.files.isEmpty ||
          hasilPilih.files.first.bytes == null) {
        return;
      }
      final bytes = hasilPilih.files.first.bytes!;
      final payload = <String, dynamic>{
        'file_base64': base64Encode(bytes),
        'mode_draft': true,
      };
      final tokoId = Sesi.instance.idTokoTerpilih;
      if (tokoId != null && tokoId > 0) {
        payload['toko_id'] = tokoId;
      }
      final hasil = await ApiClient.instance.aksi('so_impor_excel', payload);
      final disimpan = (hasil['disimpan'] as num?)?.toInt() ?? 0;
      final dilewati = (hasil['dilewati'] as num?)?.toInt() ?? 0;
      final masalahRaw = hasil['masalah'];
      final masalahList = masalahRaw is List
          ? masalahRaw
              .whereType<Map>()
              .map((baris) => Map<String, dynamic>.from(baris))
              .toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      if (dilewati > 0) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Row(
              children: [
                const Expanded(child: Text('Hasil Unggah Stok Opname')),
                AksiBarisMenu(
                  tooltip: 'Aksi hasil unggah',
                  aksi: [
                    AksiBaris(
                      ikon: Icons.close,
                      label: 'Tutup',
                      onTap: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tersimpan: $disimpan baris\nDilewati: $dilewati baris',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    if (masalahList.isNotEmpty) ...[
                      const Text('Rincian baris yang dilewati:',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      ...masalahList.take(20).map((m) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '\u2022 Baris ${m['baris'] ?? '-'}: [${m['produk'] ?? '-'}] \u2014 ${m['alasan'] ?? 'Belum dapat diproses'}',
                              style: const TextStyle(fontSize: 13),
                            ),
                          )),
                      if (masalahList.length > 20)
                        Text(
                          '... dan ${masalahList.length - 20} baris lainnya.',
                          style: const TextStyle(
                              fontSize: 12, fontStyle: FontStyle.italic),
                        ),
                    ] else ...[
                      const Text(
                        'Rincian penyebab belum tersedia. Pastikan kolom Stok Fisik sudah diisi untuk setiap barang dan berkas berasal dari toko yang sedang dipilih.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Text(
                      'Sebelum mencoba lagi, periksa Riwayat Opname. Jika ada baris yang sudah tersimpan, unggah hanya baris yang belum tersimpan agar catatan tidak berulang.',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Tersimpan $disimpan baris ke Draft Opname${dilewati > 0 ? ', dilewati $dilewati baris' : ''}. Lanjutkan ke Cetak Selisih & Adjustment.')));
      }
      if (mounted && hasil['dokumen'] is Map) {
        final dokId = ((hasil['dokumen'] as Map)['id'] as num?)?.toInt();
        if (dokId != null && dokId > 0) {
          await ProsesStokOpnameDialog.buka(context, dokumenId: dokId);
        }
      }
      setStateIfMounted(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengunggah: $e')));
      }
    }
  }

  /// "Cetak PDF" (gap-closure) -- riwayat HARI INI (sama cakupan dgn kartu
  /// "Progres Opname Hari Ini"/tab Input Opname), dibangun client-side lewat
  /// paket `pdf`/`printing` (pola sama `tab_mutasi_tabungan.dart`).
  Future<void> _cetakPdf() async {
    try {
      final hasil = await ApiClient.instance.aksi('so_riwayat', {'limit': 200});
      final data =
          ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>();
      if (data.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Tidak ada data untuk dicetak.')));
        }
        return;
      }
      final doc = pw.Document();
      doc.addPage(
        pw.MultiPage(
          pageFormat: const PdfPageFormat(842, 595.2, marginAll: 24),
          header: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Riwayat Stok Opname Hari Ini',
                    style: pw.TextStyle(
                        fontSize: 16, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 8),
              ]),
          build: (_) => [
            pw.TableHelper.fromTextArray(
              headers: const [
                'Waktu Opname',
                'Produk',
                'Stok Sistem',
                'Stok Fisik',
                'Selisih',
                'Keterangan'
              ],
              data: data.map((r) {
                final selisih = (r['selisih'] as num?)?.toDouble() ?? 0;
                final kode = (r['kode'] as String?)?.isNotEmpty == true
                    ? ' [${r['kode']}]'
                    : '';
                return [
                  '${r['waktu'] ?? ''}',
                  '${r['nama'] ?? ''}$kode',
                  '${r['stokSistem'] ?? 0}',
                  '${r['stokFisik'] ?? 0}',
                  '${selisih >= 0 ? '+' : ''}$selisih',
                  '${r['keterangan'] ?? ''}',
                ];
              }).toList(),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerStyle:
                  pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            ),
          ],
        ),
      );
      await Printing.layoutPdf(
          onLayout: (_) async => doc.save(), name: 'Stok_Opname.pdf');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mencetak: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bolehKelola = Sesi.instance.bolehKelola;
    final bolehUnggah =
        bolehKelola || Sesi.instance.bolehAksiPos('stokopname', 'create');
    final aksiHeader = [
      AksiBaris(
          ikon: Icons.file_download_outlined,
          label: 'Template Excel',
          onTap: _unduhTemplateExcel),
      AksiBaris(
          ikon: Icons.download_outlined,
          label: 'Unduh Excel',
          onTap: _eksporExcel),
      if (bolehUnggah)
        AksiBaris(
            ikon: Icons.upload_file_outlined,
            label: 'Unggah Excel',
            onTap: _unggahExcel),
      AksiBaris(
          ikon: Icons.fact_check_outlined,
          label: 'Proses SO, BA & Adjustment',
          onTap: () => DaftarDokumenOpnameSheet.buka(context)),
      AksiBaris(
          ikon: Icons.picture_as_pdf_outlined,
          label: 'Cetak PDF',
          onTap: _cetakPdf),
    ];
    return AppShell(
      menuAktif: MenuEBisnis.stokOpname,
      judul: 'Stok Opname',
      subjudul: 'Kartu mutasi stok & input hasil hitung fisik',
      aksiHeader: aksiHeader.isEmpty
          ? null
          : AksiToolbarMenu(aksi: aksiHeader, tooltip: 'Aksi stok opname'),
      actionsAppBar: aksiHeader.isEmpty
          ? null
          : [
              AksiToolbarMenu(
                  aksi: aksiHeader,
                  tooltip: 'Aksi stok opname',
                  modeAppBarMobile: true)
            ],
      scrollable: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            controller: _tab,
            labelColor: AppColors.primary,
            unselectedLabelColor: AppColors.textSecondaryOf(context),
            indicatorColor: AppColors.primary,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'Kartu Mutasi Stok'),
              Tab(text: 'Pergerakan Stok'),
              Tab(text: 'Monitor Keluar/Masuk'),
              Tab(text: 'SO Harian'),
              Tab(text: 'SO Grand'),
              Tab(text: 'Riwayat Entry SO Grand'),
              Tab(text: 'PKM & Saran PO'),
              Tab(text: 'Input Opname'),
              Tab(text: 'SO by Scan'),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.latarLembut(AppColors.primary),
              border: Border(
                bottom: BorderSide(color: AppColors.borderOf(context)),
              ),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shelves, size: 18, color: AppColors.primary),
                    const SizedBox(width: 6),
                    const Text(
                      'Rak Stok Opname Aktif:',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                SizedBox(
                  width: 280,
                  child: DropdownButtonFormField<int?>(
                    value: _rakTerpilihId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Semua Rak / Default RAK Utama'),
                      ),
                      const DropdownMenuItem<int?>(
                        value: -1,
                        child: Text('Rak Belum Ditentukan'),
                      ),
                      ..._daftarRakToko.map((r) {
                        final id = (r['id'] as num?)?.toInt();
                        final nama = '${r['nama'] ?? 'Rak'}';
                        final kode = '${r['kode'] ?? ''}';
                        return DropdownMenuItem<int?>(
                          value: id,
                          child: Text(
                            kode.isNotEmpty &&
                                    kode.toUpperCase() != nama.toUpperCase()
                                ? '$nama [$kode]'
                                : nama,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }),
                    ],
                    onChanged: (val) {
                      setStateIfMounted(() {
                        _rakTerpilihId = val;
                        if (val == -1) {
                          _rakTerpilihNama = 'Rak Belum Ditentukan';
                        } else if (val != null) {
                          final m = _daftarRakToko.firstWhere(
                            (r) => (r['id'] as num?)?.toInt() == val,
                            orElse: () => const {},
                          );
                          _rakTerpilihNama = '${m['nama'] ?? 'RAK Utama'}';
                        } else {
                          _rakTerpilihNama = '';
                        }
                      });
                    },
                  ),
                ),
                Text(
                  'Semua entry SO (Input Opname, SO by Scan, SO Grand) dicatat per Rak & disinkronkan ke stok total produk.',
                  style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondaryOf(context)),
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(controller: _tab, children: [
              const _TabMutasiStok(),
              const TabPergerakanStok(),
              const _TabMonitorBarang(),
              _TabSoHarian(onBukaSoGrand: () => _tab.animateTo(4)),
              TabSoGrand(
                filterRakId: _rakTerpilihId,
                filterRakNama: _rakTerpilihNama,
                onDaftarRakDiperbarui: (daftarRak) {
                  if (!mounted || daftarRak.isEmpty) return;
                  if (_daftarRakToko.length < daftarRak.length) {
                    setStateIfMounted(() {
                      _daftarRakToko = daftarRak;
                    });
                  }
                },
                onFilterRakBerubah: (rakId) {
                  if (!mounted || _rakTerpilihId == rakId) return;
                  setStateIfMounted(() {
                    _rakTerpilihId = rakId;
                    if (rakId == -1) {
                      _rakTerpilihNama = 'Rak Belum Ditentukan';
                    } else if (rakId != null) {
                      final m = _daftarRakToko.firstWhere(
                        (r) => (r['id'] as num?)?.toInt() == rakId,
                        orElse: () => const {},
                      );
                      _rakTerpilihNama = '${m['nama'] ?? 'RAK Utama'}';
                    } else {
                      _rakTerpilihNama = '';
                    }
                  });
                },
              ),
              TabRiwayatSoGrand(
                onPilihRakUntukEntry: (rakId, rakNama) {
                  setStateIfMounted(() {
                    _rakTerpilihId = rakId;
                    _rakTerpilihNama = rakNama;
                  });
                  _tab.animateTo(4);
                },
              ),
              const TabPkmKuantitasMaksimum(),
              _TabInputOpname(
                rakAktifId: _rakTerpilihId,
                rakAktifNama: _rakTerpilihNama,
                daftarRak: _daftarRakToko,
              ),
              _TabSoByScan(
                aktif: _tab.index == 8,
                rakAktifId: _rakTerpilihId,
                rakAktifNama: _rakTerpilihNama,
                daftarRak: _daftarRakToko,
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _TabMutasiStok extends StatefulWidget {
  const _TabMutasiStok();

  @override
  State<_TabMutasiStok> createState() => _TabMutasiStokState();
}

class _TabMutasiStokState extends State<_TabMutasiStok> with JejakGalat {
  bool _memuat = true;
  String? _pesanError;
  Map<String, dynamic>? _dasbor;
  Map<String, dynamic>? _ringkasanHariIni;
  bool _dasborDariCache = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _pesanError = null;
    });
    try {
      final tokoKey = '${Sesi.instance.idTokoTerpilih ?? "semua"}';
      final results = await Future.wait([
        MasterOffline.objekDenganCache(
            'stok_dashboard', {'periode': 'month'}, 'stok_dashboard:$tokoKey:month'),
        MasterOffline.objekDenganCache(
            'so_ringkasan', const {}, 'so_ringkasan:$tokoKey'),
      ]);
      setStateIfMounted(() {
        _dasbor = results[0];
        _ringkasanHariIni = results[1];
        _dasborDariCache =
            results[0]['offline'] == true || results[1]['offline'] == true;
      });
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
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
              Text(_pesanError!, textAlign: TextAlign.center),
              AppDetailGalatOpsional(detail: detailUntuk(_pesanError)),
              const SizedBox(height: 16),
              AksiBarisMenu(aksi: [
                AksiBaris(
                    ikon: Icons.refresh, label: 'Coba Lagi', onTap: _muat),
              ]),
            ],
          ),
        ),
      );
    }
    final d = _dasbor!;
    final r = _ringkasanHariIni!;
    final top5 = (d['top5Keluar'] as List?) ?? [];
    final maksTop5 = top5.isEmpty
        ? 1.0
        : top5
            .map((e) => (e['qty'] as num).toDouble())
            .reduce((a, b) => a > b ? a : b);

    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // Nilai stok dari salinan tersimpan wajib dinyatakan terang-terangan.
          PenandaDataTersimpan(tampil: _dasborDariCache),
          SizedBox(
            height: 96,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                SizedBox(
                  width: 190,
                  child: AppKpiCard(
                    icon: Icons.call_received,
                    warna: const Color(0xFF2E7D32),
                    nilai: _formatAngka.format(d['barangMasuk'] ?? 0),
                    label: 'Barang Masuk',
                    tooltip: 'Klik untuk melihat ringkasan mutasi stok',
                    onTap: () => tampilkanRincianKlikDialog(
                      context,
                      judul: 'Ringkasan Mutasi Stok Bulan Ini',
                      subjudul: 'Rekapitulasi keluar/masuk stok dan progres opname',
                      kolom: const ['Indikator', 'Nilai'],
                      baris: [
                        ['Barang Masuk', _formatAngka.format(d['barangMasuk'] ?? 0)],
                        ['Barang Keluar', _formatAngka.format(d['barangKeluar'] ?? 0)],
                        ['Total Stok Sistem', _formatAngka.format(d['totalStok'] ?? 0)],
                        ['Stok Kritis (<10)', '${d['stokKritis'] ?? 0}'],
                        ['Produk Diopname Hari Ini', '${r['jumlahProduk'] ?? 0} produk'],
                        ['Selisih Bersih Hari Ini', _formatAngka.format(r['selisihBersih'] ?? 0)],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 190,
                  child: AppKpiCard(
                    icon: Icons.call_made,
                    warna: const Color(0xFFC0563D),
                    nilai: _formatAngka.format(d['barangKeluar'] ?? 0),
                    label: 'Barang Keluar',
                    tooltip: 'Klik untuk melihat Top 5 Barang Keluar + Excel & PDF',
                    onTap: () => tampilkanRincianKlikDialog(
                      context,
                      judul: 'Rincian Barang Keluar Terbanyak',
                      subjudul: 'Total Barang Keluar: ${_formatAngka.format(d['barangKeluar'] ?? 0)}',
                      kolom: const ['No', 'Nama Produk', 'Qty Keluar'],
                      baris: top5
                          .asMap()
                          .entries
                          .map((e) => <Object?>[
                                e.key + 1,
                                (e.value as Map)['nama'] ?? '-',
                                _formatAngka.format((e.value as Map)['qty'] ?? 0),
                              ])
                          .toList(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 190,
                  child: AppKpiCard(
                    icon: Icons.inventory_2_outlined,
                    warna: const Color(0xFF1E3A5F),
                    nilai: _formatAngka.format(d['totalStok'] ?? 0),
                    label: 'Total Stok',
                    tooltip: 'Klik untuk melihat ringkasan stok',
                    onTap: () => tampilkanRincianKlikDialog(
                      context,
                      judul: 'Ringkasan Total Stok Toko',
                      subjudul: 'Total Stok: ${_formatAngka.format(d['totalStok'] ?? 0)}',
                      kolom: const ['Indikator', 'Nilai'],
                      baris: [
                        ['Total Stok', _formatAngka.format(d['totalStok'] ?? 0)],
                        ['Barang Masuk', _formatAngka.format(d['barangMasuk'] ?? 0)],
                        ['Barang Keluar', _formatAngka.format(d['barangKeluar'] ?? 0)],
                        ['Stok Kritis (<10)', '${d['stokKritis'] ?? 0}'],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 190,
                  child: AppKpiCard(
                    icon: Icons.warning_amber_rounded,
                    warna: Colors.red,
                    nilai: '${d['stokKritis'] ?? 0}',
                    label: 'Stok Kritis (<10)',
                    tooltip: 'Klik untuk melihat informasi stok kritis',
                    onTap: () => tampilkanRincianKlikDialog(
                      context,
                      judul: 'Ringkasan Stok Kritis (< 10)',
                      subjudul: 'Terdapat ${d['stokKritis'] ?? 0} produk dengan stok kritis (< 10)',
                      kolom: const ['Indikator', 'Jumlah', 'Tindak Lanjut'],
                      baris: [
                        [
                          'Produk Stok Kritis (< 10)',
                          '${d['stokKritis'] ?? 0} Produk',
                          'Buka tab PKM & Saran PO untuk membuat rekomendasi pemesanan ulang',
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Progres Opname Hari Ini',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 8),
                  Text(
                      '${r['jumlahProduk'] ?? 0} produk dicatat (${r['jumlahCatatan'] ?? 0} kali)'),
                  Text(
                      'Selisih bersih: ${_formatAngka.format(r['selisihBersih'] ?? 0)} unit'),
                  Text(
                      'Lebih: +${_formatAngka.format(r['totalLebih'] ?? 0)} · Kurang: -${_formatAngka.format(r['totalKurang'] ?? 0)}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (top5.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Top 5 Barang Keluar',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 10),
                    ...top5.map((e) {
                      final qty = (e['qty'] as num).toDouble();
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${e['nama']} (${_formatAngka.format(qty)})',
                                style: const TextStyle(fontSize: 12)),
                            const SizedBox(height: 2),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: qty / maksTop5,
                                minHeight: 8,
                                backgroundColor: AppColors.borderOf(context),
                                color: const Color(0xFF1E3A5F),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Monitor Keluar/Masuk Barang" (gap-closure, permintaan user 2026-08-12) -- buku besar mutasi
/// stok yang menyatukan SEMUA sumber (Pengadaan, Stok Opname, Penjualan, Pemakaian Bahan Baku,
/// Retur Penjualan/Pembelian, Mutasi Antar Outlet) jadi satu daftar kronologis, lewat aksi server
/// baru `stok_mutasi_ledger` (lihat JavaDoc `KantinHelper.stokMutasiLedger`). BEDA dari tab "Kartu
/// Mutasi Stok" (agregat KPI saja) -- ini baris-per-baris, kasir/admin bisa lihat KENAPA stok satu
/// produk berubah tanpa buka 5+ layar berbeda.
class _TabMonitorBarang extends StatefulWidget {
  const _TabMonitorBarang();

  @override
  State<_TabMonitorBarang> createState() => _TabMonitorBarangState();
}

class _TabMonitorBarangState extends State<_TabMonitorBarang> with JejakGalat {
  bool _memuat = true;
  bool _memuatLagi = false;
  String? _pesanError;
  List<Map<String, dynamic>> _data = [];
  bool _adaLagi = false;
  int _hari = 30;
  DateTimeRange? _rentangTanggal;
  final _cariController = TextEditingController();
  String _kataKunci = '';
  String _tanggalTeks(DateTime tanggal) =>
      DateFormat('yyyy-MM-dd').format(tanggal);

  Map<String, dynamic> get _filterTanggal => _rentangTanggal == null
      ? {'hari': _hari}
      : {
          'tanggalMulai': _tanggalTeks(_rentangTanggal!.start),
          'tanggalSampai': _tanggalTeks(_rentangTanggal!.end),
        };
  // Diff emisi baca lokal-dulu (daftarCacheDulu) -- menggerakkan kilau baris
  // + banner "pembaruan dari server" (mutasi dari kasir/gudang lain).
  final DiffDaftarLokal _diff = DiffDaftarLokal();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _cariController.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _pesanError = null;
    });
    final tokoId = Sesi.instance.idTokoTerpilih;
    if (tokoId == null) {
      setStateIfMounted(() {
        _memuat = false;
        _data = [];
        _adaLagi = false;
        _pesanError = 'Pilih satu toko terlebih dahulu pada bagian kiri atas. '
            'Monitor keluar/masuk barang tidak dapat digabungkan untuk pilihan '
            'Semua Toko karena setiap mutasi wajib mempunyai toko yang jelas. '
            'Setelah toko dipilih, buka ulang tab ini atau tekan Muat Ulang.';
      });
      return;
    }
    try {
      // BACA LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot cache tampil
      // seketika, hasil server menyusul + diff utk kilau baris. Cache dipisah
      // per TOKO dan PERIODE supaya outlet maupun rentang 7/30/90/365 hari
      // tidak saling menimpa.
      // "Muat Lebih Banyak" (offset >0) TETAP online -- hanya halaman pertama
      // yang punya snapshot lokal.
      await MasterOffline.daftarCacheDulu(
          'stok_mutasi_ledger',
          {'toko_id': tokoId, ..._filterTanggal, 'limit': 100, 'offset': 0},
          'master:stok_mutasi_ledger:$tokoId:${_rentangTanggal == null ? _hari : '${_tanggalTeks(_rentangTanggal!.start)}:${_tanggalTeks(_rentangTanggal!.end)}'}',
          onData: (hasil) {
        if (!mounted) return;
        setStateIfMounted(() {
          _data = _diff.terapkan(hasil);
          // 'adaLagi' hanya dikirim server -- emisi lokal tidak boleh
          // mematikan tombol "Muat Lebih Banyak" secara keliru.
          if (_diff.dariServer) _adaLagi = hasil['adaLagi'] == true;
          _memuat = false;
        });
      });
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _muatLebihBanyak() async {
    final tokoId = Sesi.instance.idTokoTerpilih;
    if (tokoId == null) {
      setStateIfMounted(() {
        _pesanError = 'Pilih satu toko terlebih dahulu pada bagian kiri atas, '
            'kemudian coba kembali.';
      });
      return;
    }
    setStateIfMounted(() => _memuatLagi = true);
    try {
      final hasil = await ApiClient.instance.aksi('stok_mutasi_ledger', {
        'toko_id': tokoId,
        ..._filterTanggal,
        'limit': 100,
        'offset': _data.length
      });
      setStateIfMounted(() {
        _data.addAll(
            ((hasil['data'] as List?) ?? []).cast<Map<String, dynamic>>());
        _adaLagi = hasil['adaLagi'] == true;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memuat lebih banyak: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memuatLagi = false);
    }
  }

  Future<void> _pilihRentangTanggal() async {
    final sekarang = DateTime.now();
    final awal = _rentangTanggal ??
        DateTimeRange(
          start: sekarang.subtract(Duration(days: _hari - 1)),
          end: sekarang,
        );
    final pilihan = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(sekarang.year + 1),
      initialDateRange: awal,
      helpText: 'Pilih rentang mutasi (maksimal 365 hari)',
      saveText: 'Terapkan',
    );
    if (pilihan == null) return;
    if (pilihan.end.difference(pilihan.start).inDays > 364) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Rentang tanggal maksimal 365 hari.'),
        ));
      }
      return;
    }
    setStateIfMounted(() => _rentangTanggal = pilihan);
    await _muat();
  }

  List<Map<String, dynamic>> get _tersaring {
    final k = _kataKunci.trim().toLowerCase();
    if (k.isEmpty) return _data;
    return _data.where((r) {
      return '${r['produkNama'] ?? ''}'.toLowerCase().contains(k) ||
          '${r['produkKode'] ?? ''}'.toLowerCase().contains(k) ||
          '${r['jenis'] ?? ''}'.toLowerCase().contains(k) ||
          '${r['keterangan'] ?? ''}'.toLowerCase().contains(k);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Row(
            children: [
              Expanded(
                child: AppSearchField(
                  controller: _cariController,
                  hintText: 'Cari produk/jenis/keterangan...',
                  scanProduk: true,
                  onChanged: (v) => setStateIfMounted(() => _kataKunci = v),
                ),
              ),
              const SizedBox(width: 10),
              DropdownButton<int>(
                value: _rentangTanggal == null ? _hari : null,
                hint: const Text('Rentang tanggal'),
                items: const [
                  DropdownMenuItem(value: 7, child: Text('7 hari')),
                  DropdownMenuItem(value: 30, child: Text('30 hari')),
                  DropdownMenuItem(value: 90, child: Text('90 hari')),
                  DropdownMenuItem(value: 365, child: Text('1 tahun')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setStateIfMounted(() {
                    _hari = v;
                    _rentangTanggal = null;
                  });
                  _muat();
                },
              ),
              AksiBarisMenu(aksi: [
                AksiBaris(
                  ikon: Icons.date_range,
                  label: 'Pilih rentang tanggal mutasi',
                  onTap: _pilihRentangTanggal,
                ),
              ]),
            ],
          ),
          if (_rentangTanggal != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Rentang: ${DateFormat('dd MMM yyyy', 'id_ID').format(_rentangTanggal!.start)} – ${DateFormat('dd MMM yyyy', 'id_ID').format(_rentangTanggal!.end)}',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondaryOf(context)),
              ),
            ),
          const SizedBox(height: 12),
          if (_memuat)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_pesanError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                children: [
                  Text(_pesanError!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  AksiBarisMenu(aksi: [
                    AksiBaris(
                        ikon: Icons.refresh, label: 'Coba Lagi', onTap: _muat),
                  ]),
                ],
              ),
            )
          else ...[
            BannerPerubahanServer(
              key: ValueKey('perubahan:${_diff.versi}'),
              baru: _diff.idBaru.length,
              berubah: _diff.idBerubah.length,
              dihapus: _diff.jumlahHapus,
            ),
            AppDataTable(
              minWidth: 1480,
              emptyText: 'Tidak ada mutasi stok dalam periode ini.',
              columns: const [
                AppTableColumn('Waktu', flex: 2),
                AppTableColumn('Jenis', flex: 2),
                AppTableColumn('Produk', flex: 3),
                AppTableColumn('Qty', flex: 1, align: TextAlign.right),
                AppTableColumn('Harga Jual', flex: 2, align: TextAlign.right),
                AppTableColumn('Total Jual', flex: 2, align: TextAlign.right),
                AppTableColumn('Harga Beli', flex: 2, align: TextAlign.right),
                AppTableColumn('Total Beli', flex: 2, align: TextAlign.right),
                AppTableColumn('Keterangan', flex: 3),
              ],
              rows: _tersaring.map((r) {
                final qty = (r['qty'] as num?)?.toDouble() ?? 0;
                final masuk = qty >= 0;
                return AppTableRowData(cells: [
                  AppTableCell(
                    flex: 2,
                    child: KilauBaris(
                      kunci: '${r['id'] ?? r['_kunci'] ?? ''}',
                      idBaru: _diff.idBaru,
                      idBerubah: _diff.idBerubah,
                      child: Text('${r['waktu'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5)),
                    ),
                  ),
                  AppTableCell(
                    flex: 2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                          color: AppColors.latarLembut(
                              masuk ? AppColors.success : AppColors.danger),
                          borderRadius: BorderRadius.circular(999)),
                      child: Text('${r['jenis'] ?? ''}',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: masuk
                                  ? AppColors.success
                                  : AppColors.danger)),
                    ),
                  ),
                  AppTableCell.text(
                      '${r['produkNama'] ?? ''}${(r['produkKode'] ?? '').toString().isEmpty ? '' : ' (${r['produkKode']})'}',
                      flex: 3),
                  AppTableCell(
                    flex: 1,
                    align: TextAlign.right,
                    child: Text(
                        '${masuk ? '+' : ''}${_formatAngka.format(qty)}',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color:
                                masuk ? AppColors.success : AppColors.danger)),
                  ),
                  AppTableCell.text(
                    _formatRupiah.format(r['hargaJual'] ?? 0),
                    flex: 2,
                    align: TextAlign.right,
                  ),
                  AppTableCell.text(
                    _formatRupiah.format(r['totalHargaJual'] ?? 0),
                    flex: 2,
                    align: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  AppTableCell.text(
                    _formatRupiah.format(r['hargaBeli'] ?? 0),
                    flex: 2,
                    align: TextAlign.right,
                  ),
                  AppTableCell.text(
                    _formatRupiah.format(r['totalHargaBeli'] ?? 0),
                    flex: 2,
                    align: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  AppTableCell.text(
                      '${r['keterangan'] ?? ''}'.isEmpty
                          ? '-'
                          : '${r['keterangan']}',
                      flex: 3),
                ]);
              }).toList(),
            ),
            if (_adaLagi) ...[
              const SizedBox(height: 12),
              Center(
                child: AksiBarisMenu(aksi: [
                  AksiBaris(
                      ikon: Icons.expand_more,
                      label: 'Muat Lebih Banyak',
                      onTap: _memuatLagi ? null : _muatLebihBanyak),
                ]),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Daftar kerja hitung harian berdasarkan barang yang benar-benar terjual.
/// Checklist disimpan lokal per toko+tanggal agar petugas tidak kehilangan
/// progres ketika berpindah tab. Angka stok tetap merupakan snapshot server;
/// koreksi stok dilakukan melalui Input Opname/SO by Scan supaya audit utuh.
class _TabSoHarian extends StatefulWidget {
  final VoidCallback? onBukaSoGrand;
  const _TabSoHarian({this.onBukaSoGrand});

  @override
  State<_TabSoHarian> createState() => _TabSoHarianState();
}

class _TabSoHarianState extends State<_TabSoHarian> with JejakGalat {
  DateTime _tanggal = DateTime.now();
  bool _memuat = true;
  bool _mengunduh = false;
  bool _mengunggah = false;
  bool _menyimpanPartial = false;
  String? _pesanError;
  String _dibuatPada = '';
  bool _dariCache = false;
  List<Map<String, dynamic>> _data = [];
  Set<int> _selesai = <int>{};
  final Map<int, TextEditingController> _inputFisikPerProduk = {};
  final Set<int> _sedangSimpanBaris = <int>{};

  @override
  void dispose() {
    for (final c in _inputFisikPerProduk.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFisik(int produkId) =>
      _inputFisikPerProduk.putIfAbsent(produkId, () => TextEditingController());

  Future<void> _pilihTambahBarangPartial() async {
    final q = TextEditingController();
    List<Map<String, dynamic>> hasil = [];
    bool mencari = false;
    final dipilih = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (dctx) {
        final terpilih = <int, Map<String, dynamic>>{};
        return StatefulBuilder(builder: (c, setLocal) {
          Future<void> cari() async {
            setLocal(() => mencari = true);
            try {
              final r = await MasterOffline.daftarDenganCache(
                'produk_list',
                {'keyword': q.text.trim(), 'page': 1, 'page_size': 60},
                'master:produk:so_partial:${q.text.trim()}',
              );
              final rawList = (r['data'] as List?) ?? (r['produk'] as List?) ?? [];
              hasil = rawList
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
            } catch (_) {
              hasil = [];
            } finally {
              setLocal(() => mencari = false);
            }
          }

          if (hasil.isEmpty && !mencari && q.text.isEmpty) {
            unawaited(cari());
          }
          return AlertDialog(
            title: const Text('Pilih Barang untuk SO Harian (Partial)'),
            content: SizedBox(
              width: 640,
              height: 460,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppSearchField(
                    controller: q,
                    hintText: 'Cari kode / barcode / nama barang...',
                    scanProduk: true,
                    autofocus: true,
                    onChanged: (_) => cari(),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Centang barang yang ingin dihitung stok fisiknya secara parsial hari ini (${terpilih.length} dipilih).',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: mencari
                        ? const Center(child: CircularProgressIndicator())
                        : hasil.isEmpty
                            ? const Center(
                                child: Text('Tidak ada barang yang cocok.'))
                            : ListView.builder(
                                itemCount: hasil.length,
                                itemBuilder: (_, i) {
                                  final item = hasil[i];
                                  final id = (item['id'] as num?)?.toInt() ?? 0;
                                  final cek = terpilih.containsKey(id);
                                  return CheckboxListTile(
                                    dense: true,
                                    value: cek,
                                    title: Text('${item['nama'] ?? '-'}'),
                                    subtitle: Text(
                                      '${item['kode'] ?? '-'} · Stok Sistem: ${item['stok'] ?? 0} ${item['satuan'] ?? item['satuanNama'] ?? 'PCS'} · Rak: ${item['rakUtamaNama'] ?? item['rakNama'] ?? 'Rak Utama'}',
                                    ),
                                    onChanged: (v) {
                                      setLocal(() {
                                        if (v == true && id > 0) {
                                          terpilih[id] = item;
                                        } else {
                                          terpilih.remove(id);
                                        }
                                      });
                                    },
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dctx),
                child: const Text('Batal'),
              ),
              FilledButton.icon(
                onPressed: terpilih.isEmpty
                    ? null
                    : () => Navigator.pop(dctx, terpilih.values.toList()),
                icon: const Icon(Icons.playlist_add_check, size: 18),
                label: Text('Tambahkan (${terpilih.length})'),
              ),
            ],
          );
        });
      },
    );
    q.dispose();
    if (dipilih == null || dipilih.isEmpty || !mounted) return;
    setStateIfMounted(() {
      final sudahAda = _data
          .map((r) => (r['produkId'] as num?)?.toInt() ?? 0)
          .where((id) => id > 0)
          .toSet();
      for (final p in dipilih) {
        final pid = (p['id'] as num?)?.toInt() ?? 0;
        if (pid <= 0 || sudahAda.contains(pid)) continue;
        sudahAda.add(pid);
        _data.insert(0, <String, dynamic>{
          'produkId': pid,
          'kode': p['kode'] ?? '',
          'barcode': p['barcode'] ?? '',
          'nama': p['nama'] ?? '',
          'satuan': p['satuan'] ?? p['satuanNama'] ?? 'PCS',
          'rakNama': p['rakUtamaNama'] ?? p['rakNama'] ?? 'Rak Utama',
          'qtyTerjual': 0,
          'qtyRetur': 0,
          'qtyTerjualBersih': 0,
          'stokSistem': p['stok'] ?? 0,
          'manualPartial': true,
        });
      }
    });
  }

  Future<void> _simpanOpnameBaris(Map<String, dynamic> r) async {
    final produkId = (r['produkId'] as num?)?.toInt() ?? 0;
    if (produkId <= 0) return;
    final teks = _controllerFisik(produkId).text.trim().replaceAll(',', '.');
    final fisik = double.tryParse(teks);
    if (fisik == null || fisik < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Masukkan angka Stok Fisik yang valid (>= 0).')),
      );
      return;
    }
    setStateIfMounted(() => _sedangSimpanBaris.add(produkId));
    try {
      await ApiClient.instance.aksi('so_simpan', {
        'produk_id': produkId,
        'stok_fisik': fisik,
        'keterangan': 'SO Harian (Partial) $_tanggalTeks',
      });
      if (!mounted) return;
      await _ubahChecklist(produkId, true);
      if (!mounted) return;
      setStateIfMounted(() {
        r['stokSistem'] = fisik;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Stok fisik ${r['nama'] ?? ''} berhasil disimpan ($fisik).')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menyimpan SO: ${terapkanGalat(e)}')),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _sedangSimpanBaris.remove(produkId));
    }
  }

  Future<void> _simpanSemuaPartialYangTerisi() async {
    final target = _data.where((r) {
      final pid = (r['produkId'] as num?)?.toInt() ?? 0;
      if (pid <= 0) return false;
      final teks = _inputFisikPerProduk[pid]?.text.trim() ?? '';
      return teks.isNotEmpty &&
          double.tryParse(teks.replaceAll(',', '.')) != null;
    }).toList();
    if (target.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Isi kolom Input Stok Fisik pada minimal satu barang terlebih dahulu.')),
      );
      return;
    }
    setStateIfMounted(() => _menyimpanPartial = true);
    int berhasil = 0;
    try {
      for (final r in target) {
        final pid = (r['produkId'] as num).toInt();
        final fisik = double.parse(
            _inputFisikPerProduk[pid]!.text.trim().replaceAll(',', '.'));
        await ApiClient.instance.aksi('so_simpan', {
          'produk_id': pid,
          'stok_fisik': fisik,
          'keterangan': 'SO Harian (Partial) $_tanggalTeks',
        });
        r['stokSistem'] = fisik;
        _selesai.add(pid);
        berhasil++;
      }
      await _simpanChecklist();
      if (mounted) {
        setStateIfMounted(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content:
                  Text('$berhasil barang SO Harian (Partial) berhasil disimpan.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  '$berhasil tersimpan, kendala: ${terapkanGalat(e)}')),
        );
      }
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpanPartial = false);
    }
  }

  String get _tanggalTeks => DateFormat('yyyy-MM-dd').format(_tanggal);
  String get _kunciChecklist =>
      'so_harian_cek_${Sesi.instance.idTokoTerpilih ?? 0}_$_tanggalTeks';

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muatChecklist() async {
    final prefs = await SharedPreferences.getInstance();
    final nilai = prefs.getStringList(_kunciChecklist) ?? const <String>[];
    _selesai = nilai.map(int.tryParse).whereType<int>().toSet();
  }

  Future<void> _simpanChecklist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _kunciChecklist, _selesai.map((e) => '$e').toList());
  }

  Future<void> _muat() async {
    setStateIfMounted(() {
      _memuat = true;
      _pesanError = null;
    });
    try {
      await _muatChecklist();
      final tokoId = Sesi.instance.idTokoTerpilih ?? 0;
      final hasil = await MasterOffline.objekDenganCache(
        'so_harian',
        {'tanggal': _tanggalTeks},
        'so_harian:$tokoId:$_tanggalTeks',
      );
      final raw = (hasil['data'] as List?) ?? const [];
      final data = raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setStateIfMounted(() {
        _data = data;
        _dibuatPada = '${hasil['dibuatPada'] ?? ''}';
        _dariCache = hasil['offline'] == true;
      });
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _memuat = false);
    }
  }

  Future<void> _pilihTanggal() async {
    final tanggal = await showDatePicker(
      context: context,
      initialDate: _tanggal,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      helpText: 'Pilih tanggal SO Harian',
    );
    if (tanggal == null || tanggal == _tanggal) return;
    setStateIfMounted(() => _tanggal = tanggal);
    await _muat();
  }

  Future<void> _ubahChecklist(int produkId, bool nilai) async {
    setStateIfMounted(() {
      if (nilai) {
        _selesai.add(produkId);
      } else {
        _selesai.remove(produkId);
      }
    });
    await _simpanChecklist();
  }

  Future<void> _unduhExcel() async {
    setStateIfMounted(() => _mengunduh = true);
    try {
      final hasil = await ApiClient.instance
          .aksi('so_harian_download_excel', {'tanggal': _tanggalTeks});
      final b64 = hasil['fileBase64'] as String?;
      if (b64 == null || b64.isEmpty) {
        throw Exception('Server tidak mengembalikan berkas SO Harian.');
      }
      final bytes = base64Decode(b64);
      final nama = '${hasil['namaFile'] ?? 'SO-Harian-$_tanggalTeks.xlsx'}';
      final path = await SimpanBerkasHelper.simpanBytes(
        dialogTitle: 'Simpan Form SO Harian',
        fileName: nama,
        bytes: bytes,
        allowedExtensions: ['xlsx'],
      );
      if (path == null) return;
      await File(path).writeAsBytes(bytes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Form SO Harian disimpan: $path')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mengunduh SO Harian: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _mengunduh = false);
    }
  }

  Future<void> _unggahExcel() async {
    final hasilPilih = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
      withData: true,
    );
    if (hasilPilih == null || hasilPilih.files.isEmpty) return;
    final bytes = hasilPilih.files.first.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('File Excel tidak dapat dibaca dari perangkat.')));
      }
      return;
    }

    setStateIfMounted(() => _mengunggah = true);
    try {
      final payload = <String, dynamic>{
        'tanggal': _tanggalTeks,
        'file_base64': base64Encode(bytes),
      };
      final preview = await ApiClient.instance
          .aksi('so_harian_upload_excel_preview', payload);
      final siap = (preview['siap'] as num?)?.toInt() ?? 0;
      final dilewati = (preview['dilewati'] as num?)?.toInt() ?? 0;
      final gagal = (preview['gagal'] as num?)?.toInt() ?? 0;
      final masalah = ((preview['masalah'] as List?) ?? const <dynamic>[])
          .map((e) => '$e')
          .toList();
      final baris = ((preview['data'] as List?) ?? const <dynamic>[])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      final setuju = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Pratinjau Unggah SO Harian'),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Tanggal: $_tanggalTeks'),
                  Text(
                      '$siap baris siap disimpan · $dilewati belum diisi/dilewati · $gagal bermasalah'),
                  const SizedBox(height: 12),
                  if (masalah.isNotEmpty) ...[
                    const Text('Perlu diperbaiki:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    ...masalah.take(10).map((e) => Text('• $e')),
                    const SizedBox(height: 12),
                  ],
                  if (baris.isNotEmpty) ...[
                    const Text('Perubahan stok yang akan disimpan:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    ...baris.take(12).map((r) =>
                        Text('• ${r['kode'] ?? '-'} · ${r['nama'] ?? '-'}: '
                            '${r['stokSistem'] ?? 0} → ${r['stokFisik'] ?? 0} '
                            '(selisih ${r['selisih'] ?? 0})')),
                    if (baris.length > 12)
                      Text('…dan ${baris.length - 12} baris lainnya.'),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                      'Penyimpanan bersifat satu batch: bila satu baris gagal, seluruh perubahan dibatalkan.'),
                ],
              ),
            ),
          ),
          actions: [
            AksiBarisMenu(aksi: [
              AksiBaris(
                  ikon: Icons.close,
                  label: 'Batal',
                  onTap: () => Navigator.pop(dialogContext, false)),
              AksiBaris(
                  ikon: Icons.upload_file_outlined,
                  label: 'Simpan $siap Baris',
                  onTap: gagal == 0 && siap > 0
                      ? () => Navigator.pop(dialogContext, true)
                      : null),
            ]),
          ],
        ),
      );
      if (setuju != true) return;

      final hasil =
          await ApiClient.instance.aksi('so_harian_upload_excel', payload);
      final disimpan = (hasil['disimpan'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '$disimpan hasil hitung tersimpan. Stok server sudah dihitung ulang; perangkat lain akan mengikuti saat sinkronisasi.'),
      ));
      await _muat();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal mengunggah SO Harian: $e')));
      }
    } finally {
      if (mounted) setStateIfMounted(() => _mengunggah = false);
    }
  }

  Future<void> _cetakPdf() async {
    if (_data.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Tidak ada produk terjual pada tanggal tersebut.')));
      return;
    }
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: const PdfPageFormat(842, 595.2, marginAll: 22),
      header: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('Form Stok Opname Harian',
              style:
                  pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          pw.Text('Tanggal: $_tanggalTeks · Snapshot: $_dibuatPada',
              style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(height: 8),
        ],
      ),
      build: (_) => [
        pw.TableHelper.fromTextArray(
          headers: const [
            'Cek',
            'Kode/Barcode',
            'Produk',
            'Sat.',
            'Terjual',
            'Retur',
            'Bersih',
            'Sisa Stok Saat Ini',
            'Stok Fisik',
            'Selisih',
            'Petugas'
          ],
          data: _data
              .map((r) => [
                    '[ ]',
                    '${r['kode'] ?? ''}${('${r['barcode'] ?? ''}').isEmpty ? '' : '\n${r['barcode']}'}',
                    '${r['nama'] ?? ''}',
                    '${r['satuan'] ?? ''}',
                    '${r['qtyTerjual'] ?? 0}',
                    '${r['qtyRetur'] ?? 0}',
                    '${r['qtyTerjualBersih'] ?? 0}',
                    '${r['stokSistem'] ?? 0}',
                    '',
                    '',
                    '',
                  ])
              .toList(),
          cellStyle: const pw.TextStyle(fontSize: 7),
          headerStyle:
              pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
        ),
      ],
    ));
    await Printing.layoutPdf(
        onLayout: (_) async => doc.save(), name: 'SO-Harian-$_tanggalTeks.pdf');
  }

  @override
  Widget build(BuildContext context) {
    final jumlahSelesai = _data
        .where((r) => _selesai.contains((r['produkId'] as num?)?.toInt()))
        .length;
    final totalBersih = _data.fold<double>(
        0,
        (nilai, r) =>
            nilai + ((r['qtyTerjualBersih'] as num?)?.toDouble() ?? 0));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        PenandaDataTersimpan(tampil: _dariCache),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _memuat ? null : _pilihTambahBarangPartial,
                  icon: const Icon(Icons.add_box_outlined, size: 17),
                  label: const Text('Pilih Barang (SO Partial)'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _memuat || _menyimpanPartial
                      ? null
                      : _simpanSemuaPartialYangTerisi,
                  icon: _menyimpanPartial
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_outlined, size: 17),
                  label: const Text('Simpan Semua Stok Fisik Terisi'),
                ),
                if (widget.onBukaSoGrand != null)
                  OutlinedButton.icon(
                    onPressed: widget.onBukaSoGrand,
                    icon: const Icon(Icons.fact_check_outlined, size: 17),
                    label: const Text('Beralih ke Metode SO Grand (100% Barang)'),
                  ),
              ],
            ),
            AksiToolbarMenu(tooltip: 'Aksi SO Harian', aksi: [
              if (widget.onBukaSoGrand != null)
                AksiBaris(
                    ikon: Icons.fact_check_outlined,
                    label: 'Buka Metode SO Grand (Audit Total)',
                    onTap: widget.onBukaSoGrand),
              AksiBaris(
                  ikon: Icons.calendar_today_outlined,
                  label:
                      'Pilih tanggal · ${DateFormat('dd MMM yyyy', 'id_ID').format(_tanggal)}',
                  onTap: _pilihTanggal),
              AksiBaris(
                  ikon: Icons.refresh,
                  label: 'Muat Ulang',
                  onTap: _memuat ? null : _muat),
              AksiBaris(
                  ikon: Icons.download_outlined,
                  label: 'Unduh Excel',
                  onTap: _mengunduh ? null : _unduhExcel),
              AksiBaris(
                  ikon: Icons.upload_file_outlined,
                  label: 'Unggah Excel',
                  onTap: _mengunggah ? null : _unggahExcel),
              AksiBaris(
                  ikon: Icons.picture_as_pdf_outlined,
                  label: 'Cetak PDF',
                  onTap: _data.isEmpty ? null : _cetakPdf),
            ]),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.latarLembut(AppColors.info),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            'Sebelum mulai, tekan Sinkronkan dan pastikan seluruh transaksi pending sudah terkirim; transaksi yang masih pending belum masuk laporan server. '
            'Daftar ini hanya memuat produk yang terjual pada tanggal pilihan (SO Harian / Partial). Untuk menghitung 100% barang toko gunakan tombol Metode SO Grand di atas. '
            'Terjual adalah penjualan bruto; Retur adalah barang yang kembali ke stok pada tanggal tersebut; Bersih adalah Terjual dikurangi Retur. '
            'Sisa Stok Saat Ini adalah snapshot saat daftar dimuat (${_dibuatPada.isEmpty ? '-' : _dibuatPada}), termasuk ketika tanggal yang dipilih adalah tanggal lampau. '
            'Checklist tersimpan di perangkat ini. Jika ditemukan selisih, catat koreksi melalui Input Opname atau SO by Scan agar audit stok tetap lengkap.',
            style: const TextStyle(fontSize: 12),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(
            width: 190,
            height: 96,
            child: AppKpiCard(
              icon: Icons.inventory_2_outlined,
              warna: AppColors.info,
              nilai: '${_data.length}',
              label: 'Produk Terjual',
              tooltip: 'Klik untuk melihat rincian produk terjual + Excel & PDF',
              onTap: () => tampilkanRincianKlikDialog(
                context,
                judul: 'Rincian Produk Terjual (SO Harian $_tanggalTeks)',
                subjudul: 'Total ${_data.length} produk terjual pada $_tanggalTeks',
                kolom: const [
                  'Kode',
                  'Barcode',
                  'Produk',
                  'Satuan',
                  'Terjual',
                  'Retur',
                  'Bersih',
                  'Sisa Stok Saat Ini',
                ],
                baris: _data
                    .map((r) => <Object?>[
                          r['kode'] ?? '-',
                          r['barcode'] ?? '-',
                          r['nama'] ?? '-',
                          r['satuan'] ?? '-',
                          _formatAngka.format(r['qtyTerjual'] ?? 0),
                          _formatAngka.format(r['qtyRetur'] ?? 0),
                          _formatAngka.format(r['qtyTerjualBersih'] ?? 0),
                          _formatAngka.format(r['stokSistem'] ?? 0),
                        ])
                    .toList(),
              ),
            ),
          ),
          SizedBox(
            width: 190,
            height: 96,
            child: AppKpiCard(
              icon: Icons.shopping_cart_outlined,
              warna: AppColors.success,
              nilai: _formatAngka.format(totalBersih),
              label: 'Qty Bersih',
              tooltip: 'Klik untuk melihat rincian Qty Bersih + Excel & PDF',
              onTap: () => tampilkanRincianKlikDialog(
                context,
                judul: 'Rincian Qty Terjual Bersih ($_tanggalTeks)',
                subjudul: 'Total Qty Bersih: ${_formatAngka.format(totalBersih)}',
                kolom: const [
                  'Kode',
                  'Produk',
                  'Terjual',
                  'Retur',
                  'Qty Bersih',
                  'Sisa Stok',
                ],
                baris: _data
                    .map((r) => <Object?>[
                          r['kode'] ?? '-',
                          r['nama'] ?? '-',
                          _formatAngka.format(r['qtyTerjual'] ?? 0),
                          _formatAngka.format(r['qtyRetur'] ?? 0),
                          _formatAngka.format(r['qtyTerjualBersih'] ?? 0),
                          _formatAngka.format(r['stokSistem'] ?? 0),
                        ])
                    .toList(),
              ),
            ),
          ),
          SizedBox(
            width: 190,
            height: 96,
            child: AppKpiCard(
              icon: Icons.task_alt,
              warna: AppColors.warning,
              nilai: '$jumlahSelesai/${_data.length}',
              label: 'Sudah Dicek',
              tooltip: 'Klik untuk melihat status pengecekan SO Harian + Excel & PDF',
              onTap: () => tampilkanRincianKlikDialog(
                context,
                judul: 'Status Pengecekan SO Harian ($_tanggalTeks)',
                subjudul: '$jumlahSelesai dari ${_data.length} produk sudah dicek',
                kolom: const [
                  'Kode',
                  'Produk',
                  'Qty Bersih',
                  'Sisa Stok Saat Ini',
                  'Status Cek',
                ],
                baris: _data
                    .map((r) => <Object?>[
                          r['kode'] ?? '-',
                          r['nama'] ?? '-',
                          _formatAngka.format(r['qtyTerjualBersih'] ?? 0),
                          _formatAngka.format(r['stokSistem'] ?? 0),
                          _selesai.contains((r['produkId'] as num?)?.toInt())
                              ? 'Sudah Dicek'
                              : 'Belum Dicek',
                        ])
                    .toList(),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        if (_memuat) const Center(child: CircularProgressIndicator()),
        if (_pesanError != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: AppColors.latarLembut(AppColors.danger),
                borderRadius: BorderRadius.circular(8)),
            child: Text(_pesanError!,
                style: const TextStyle(color: AppColors.danger)),
          ),
        if (!_memuat && _pesanError == null && _data.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
                child: Text('Tidak ada produk terjual pada tanggal ini.')),
          ),
        if (!_memuat && _data.isNotEmpty)
          AppDataTable(
            minWidth: 1240,
            emptyText: 'Tidak ada produk pada daftar SO Harian.',
            columns: const [
              AppTableColumn('Cek', flex: 1),
              AppTableColumn('Kode / Barcode', flex: 2),
              AppTableColumn('Produk', flex: 3),
              AppTableColumn('Rak', flex: 2),
              AppTableColumn('Satuan', flex: 1),
              AppTableColumn('Terjual', flex: 1, align: TextAlign.right),
              AppTableColumn('Retur', flex: 1, align: TextAlign.right),
              AppTableColumn('Bersih', flex: 1, align: TextAlign.right),
              AppTableColumn('Stok Sistem',
                  flex: 1, align: TextAlign.right),
              AppTableColumn('Input Stok Fisik', flex: 2),
              AppTableColumn('Status / Aksi', flex: 2),
            ],
            rows: _data.map((r) {
              final produkId = (r['produkId'] as num).toInt();
              final dicek = _selesai.contains(produkId);
              final sedangSimpan = _sedangSimpanBaris.contains(produkId);
              final ctrl = _controllerFisik(produkId);
              final rakNama =
                  '${r['rakNama'] ?? r['rak_nama'] ?? r['rakUtamaNama'] ?? 'Rak Belum Ditentukan'}';
              return AppTableRowData(cells: [
                AppTableCell(
                  flex: 1,
                  child: Checkbox(
                    value: dicek,
                    onChanged: (v) => _ubahChecklist(produkId, v == true),
                  ),
                ),
                AppTableCell.text(
                    '${r['kode'] ?? ''}${('${r['barcode'] ?? ''}').isEmpty ? '' : '\n${r['barcode']}'}',
                    flex: 2,
                    maxLines: 2),
                AppTableCell.text('${r['nama'] ?? ''}', flex: 3, maxLines: 2),
                AppTableCell.text(rakNama, flex: 2, maxLines: 2),
                AppTableCell.text('${r['satuan'] ?? '-'}', flex: 1),
                AppTableCell.text(_formatAngka.format(r['qtyTerjual'] ?? 0),
                    flex: 1, align: TextAlign.right),
                AppTableCell.text(_formatAngka.format(r['qtyRetur'] ?? 0),
                    flex: 1, align: TextAlign.right),
                AppTableCell.text(
                    _formatAngka.format(r['qtyTerjualBersih'] ?? 0),
                    flex: 1,
                    align: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                AppTableCell.text(_formatAngka.format(r['stokSistem'] ?? 0),
                    flex: 1,
                    align: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                AppTableCell(
                  flex: 2,
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      controller: ctrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onSubmitted: (_) => _simpanOpnameBaris(r),
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: '${r['stokSistem'] ?? 0}',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ),
                AppTableCell(
                  flex: 2,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(dicek ? Icons.check_circle : Icons.pending_outlined,
                          size: 16,
                          color: dicek ? AppColors.success : AppColors.warning),
                      const SizedBox(width: 4),
                      TextButton(
                        onPressed:
                            sedangSimpan ? null : () => _simpanOpnameBaris(r),
                        child: Text(sedangSimpan ? '...' : 'Simpan'),
                      ),
                    ],
                  ),
                ),
              ]);
            }).toList(),
          ),
      ],
    );
  }
}

class _TabInputOpname extends StatefulWidget {
  final int? rakAktifId;
  final String rakAktifNama;
  final List<Map<String, dynamic>> daftarRak;

  const _TabInputOpname({
    this.rakAktifId,
    this.rakAktifNama = '',
    this.daftarRak = const [],
  });

  @override
  State<_TabInputOpname> createState() => _TabInputOpnameState();
}

class _TabInputOpnameState extends State<_TabInputOpname> with JejakGalat {
  final _barcodeController = TextEditingController();
  final _stokFisikController = TextEditingController();
  final _keteranganController = TextEditingController();
  bool _mencari = false;
  bool _menyimpan = false;
  String? _pesanError;
  Map<String, dynamic>? _produkDitemukan;
  List<Map<String, dynamic>> _riwayatHariIni = [];
  DateTime _tanggalRiwayat = DateTime.now();
  int? _dokumenDraftAktifId;
  String _dokumenDraftAktifKode = '';
  String get _tanggalRiwayatTeks =>
      DateFormat('yyyy-MM-dd').format(_tanggalRiwayat);
  // Diff emisi baca lokal-dulu (daftarCacheDulu) -- menggerakkan kilau baris
  // + banner "pembaruan dari server" (opname yang dicatat petugas lain).
  final Map<Object, double?> _hpp = {};
  final Set<Object> _hppCache = {};
  int _versiHpp = 0;
  List<Object?> get _konteksHpp => [
        ApiClient.baseUrl,
        Sesi.instance.tenantId,
        Sesi.instance.userId,
        Sesi.instance.idTokoTerpilih
      ];

  Future<void> _muatHpp() async {
    if (!AppVariant.isAlBahjah) return;
    final versi = ++_versiHpp;
    final konteks = _konteksHpp;
    final tokoId = Sesi.instance.idTokoTerpilih;
    await HppOpname.muat(
      _riwayatHariIni,
      aktif: () =>
          mounted &&
          versi == _versiHpp &&
          jsonEncode(konteks) == jsonEncode(_konteksHpp),
      baca: (row, onData) => MasterOffline.objekCacheDulu(
          'so_produk_scan',
          {'barcode': row['kode'], if (tokoId != null) 'toko_id': tokoId},
          HppOpname.kunci(konteks, row),
          onData: onData),
      onData: (id, nilai, cache) => setStateIfMounted(() {
        _hpp[id] = nilai;
        if (cache) {
          _hppCache.add(id);
        } else {
          _hppCache.remove(id);
        }
      }),
    );
  }

  final DiffDaftarLokal _diff = DiffDaftarLokal();

  @override
  void initState() {
    super.initState();
    _muatRiwayat();
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _stokFisikController.dispose();
    _keteranganController.dispose();
    super.dispose();
  }

  Future<void> _muatRiwayat() async {
    _versiHpp++;
    _hpp.clear();
    _hppCache.clear();
    try {
      // BACA LOKAL DULU (MasterOffline.daftarCacheDulu): snapshot cache tampil
      // seketika, hasil server menyusul + diff utk kilau baris. Jalur SIMPAN
      // opname TETAP online-only lewat ApiClient (transaksional).
      await MasterOffline.daftarCacheDulu(
          'so_riwayat',
          {'limit': 30, 'tanggal': _tanggalRiwayatTeks},
          'master:so_riwayat:${Sesi.instance.idTokoTerpilih ?? "semua"}:$_tanggalRiwayatTeks', onData: (hasil) {
        if (!mounted) return;
        setStateIfMounted(() => _riwayatHariIni = _diff.terapkan(hasil));
        unawaited(_muatHpp());
      });
    } catch (_) {
      // riwayat gagal dimuat bukan blocker utk input baru.
    }
  }

  Future<void> _pilihTanggalRiwayat() async {
    final pilihan = await showDatePicker(
      context: context,
      initialDate: _tanggalRiwayat,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      helpText: 'Pilih tanggal riwayat opname',
    );
    if (pilihan == null || !mounted) return;
    setStateIfMounted(() => _tanggalRiwayat = pilihan);
    await _muatRiwayat();
  }

  Future<void> _cariProduk(String barcode) async {
    final kode = barcode.trim();
    if (kode.isEmpty) return;
    setStateIfMounted(() {
      _mencari = true;
      _pesanError = null;
      _produkDitemukan = null;
    });
    try {
      // Local-first: barcode yang baru diedit dan masih PENDING di perangkat
      // harus langsung dapat dipakai SO. Server tetap menjadi tujuan akhir
      // saat so_simpan dikirim dan menghitung ulang selisih aktual.
      final hasil = await cariProdukLokalPersis(kode) ??
          await ApiClient.instance.aksi('so_produk_scan', {'barcode': kode});
      setStateIfMounted(() {
        _produkDitemukan = hasil;
        _stokFisikController.text = '';
        _keteranganController.text = '';
      });
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _mencari = false);
    }
  }

  Future<void> _scanKamera() async {
    final kode = await BarcodeScannerScreen.pindai(context,
        judul: 'Scan Barcode Produk');
    if (kode != null) {
      _barcodeController.text = kode;
      await _cariProduk(kode);
    }
  }

  Future<void> _simpanOpname() async {
    final p = _produkDitemukan;
    if (p == null) return;
    final stokFisik = double.tryParse(
        _stokFisikController.text.replaceAll(RegExp('[^0-9.]'), ''));
    if (stokFisik == null) {
      setStateIfMounted(() => _pesanError = 'Stok fisik wajib diisi angka.');
      return;
    }
    // Tolak bila qty fisik = kode/barcode produk (indikasi hasil scanner salah
    // masuk ke kolom hasil hitung, bukan jumlah fisik sebenarnya).
    final kodeP = '${p['kode'] ?? ''}'.trim();
    final barcodeP = '${p['barcode'] ?? ''}'.trim();
    final teksAngka = (stokFisik - stokFisik.roundToDouble()).abs() < 0.000001
        ? stokFisik.round().toString()
        : stokFisik.toString();
    if ((kodeP.isNotEmpty && teksAngka == kodeP) ||
        (barcodeP.isNotEmpty && teksAngka == barcodeP)) {
      setStateIfMounted(() => _pesanError =
          'Stok fisik sama dengan kode/barcode produk — isi jumlah barang yang benar-benar dihitung.');
      return;
    }
    setStateIfMounted(() {
      _menyimpan = true;
      _pesanError = null;
    });
    try {
      // Tahap 1 Alur Stok Opname Terpadu: simpan ke Draft Dokumen Opname terlebih dahulu
      // (mode_draft: true) agar kuantitas masih bisa diedit & wajib Cetak Daftar Selisih
      // serta Berita Acara sebelum Adjustment stok disetujui secara permanen.
      final hasil = await MasterOffline.simpanAtauAntre(
        'so_simpan',
        {
          'produk_id': p['produkId'],
          'stok_fisik': stokFisik,
          'mode_draft': true,
          'jenis_so': 'INPUT_MANUAL',
          'tanggal_opname': _tanggalRiwayatTeks,
          'keterangan': _keteranganController.text.trim(),
          if (widget.rakAktifId != null) 'rak_id': widget.rakAktifId,
          if (widget.rakAktifId != null) 'rakId': widget.rakAktifId,
        },
      );
      final offline = hasil['offline'] == true;
      final selisih = (hasil['selisih'] as num?)?.toDouble() ??
          (stokFisik - ((p['stokSistem'] as num?)?.toDouble() ?? 0));
      if (hasil['dokumen'] is Map) {
        final dokMap = Map<String, dynamic>.from(hasil['dokumen'] as Map);
        _dokumenDraftAktifId = (dokMap['id'] as num?)?.toInt();
        _dokumenDraftAktifKode = '${dokMap['kode'] ?? ''}';
      }
      unawaited(SinkronStokOpname.jalankan());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Tersimpan di Draft Opname${_dokumenDraftAktifKode.isEmpty ? '' : ' ($_dokumenDraftAktifKode)'}${offline ? ' [menunggu sinkron]' : ''}. '
              'Selisih sementara: ${selisih > 0 ? "+" : ""}${_formatAngka.format(selisih)}. Lanjutkan ke Proses SO untuk Cetak Selisih & Adjustment.'),
        ));
      }
      setStateIfMounted(() {
        _produkDitemukan = null;
        _barcodeController.clear();
        _stokFisikController.clear();
        _keteranganController.clear();
      });
      await _muatRiwayat();
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  /// Tabel "Riwayat Hari Ini" -- dipakai baik di jalur admin/manager maupun
  /// jalur read-only, mengikuti pola [AppDataTable] yg sama spt halaman
  /// Pelanggan/Produk supaya tampilan list konsisten di seluruh aplikasi.
  Widget _riwayatTable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BannerPerubahanServer(
          key: ValueKey('perubahan:${_diff.versi}'),
          baru: _diff.idBaru.length,
          berubah: _diff.idBerubah.length,
          dihapus: _diff.jumlahHapus,
        ),
        if (AppVariant.isAlBahjah)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
                'HPP/unit: harga beli master saat ini per satuan dasar, bukan harga historis saat opname. '
                'Label "tersimpan" berarti memakai salinan perangkat.',
                style: TextStyle(fontSize: 12)),
          ),
        _riwayatTabelData(),
      ],
    );
  }

  Widget _riwayatTabelData() {
    return AppDataTable(
      minWidth: AppVariant.isAlBahjah ? 1200 : 1040,
      emptyText: 'Belum ada catatan hari ini.',
      columns: const [
        AppTableColumn('Waktu', flex: 2),
        AppTableColumn('Kode', flex: 1),
        AppTableColumn('Produk', flex: 3),
        AppTableColumn('Rak', flex: 2),
        if (AppVariant.isAlBahjah)
          AppTableColumn('HPP/unit', flex: 2, align: TextAlign.right),
        AppTableColumn('Sistem', flex: 1, align: TextAlign.right),
        AppTableColumn('Fisik', flex: 1, align: TextAlign.right),
        AppTableColumn('Selisih', flex: 1, align: TextAlign.right),
        AppTableColumn('Keterangan', flex: 2),
        AppTableColumn('Status / Aksi', flex: 2),
      ],
      rows: _riwayatHariIni.map((k) {
        final selisih = (k['selisih'] as num?)?.toDouble() ?? 0;
        final warnaSelisih = selisih == 0
            ? AppColors.textSecondaryOf(context)
            : (selisih > 0 ? AppColors.success : AppColors.danger);
        final dibatalkan = k['dibatalkan'] == true;
        final jurnalPembatalan = k['jurnalPembatalan'] == true;
        final terkunciPermanen = k['terkunciPermanen'] == true;
        final dokSoId = (k['dokumenSoId'] as num?)?.toInt();
        return AppTableRowData(
          cells: [
            AppTableCell(
              flex: 2,
              child: KilauBaris(
                kunci: '${k['id'] ?? k['_kunci'] ?? ''}',
                idBaru: _diff.idBaru,
                idBerubah: _diff.idBerubah,
                child: Text('${k['waktu'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5)),
              ),
            ),
            AppTableCell.text('${k['kode'] ?? ''}',
                flex: 1,
                style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    fontSize: 12.5)),
            AppTableCell.text('${k['nama'] ?? ''}', flex: 3, maxLines: 2),
            AppTableCell.text(
                '${k['rakNama'] ?? k['rak_nama'] ?? 'Rak Belum Ditentukan'}',
                flex: 2,
                maxLines: 2),
            if (AppVariant.isAlBahjah)
              AppTableCell.text(
                  _hpp[k['produkId']] == null
                      ? 'Belum tersedia'
                      : '${_formatRupiah.format(_hpp[k['produkId']])}${_hppCache.contains(k['produkId']) ? '\n(tersimpan)' : ''}',
                  flex: 2,
                  align: TextAlign.right,
                  maxLines: 2),
            AppTableCell.text(_formatAngka.format(k['stokSistem'] ?? 0),
                flex: 1, align: TextAlign.right),
            AppTableCell.text(_formatAngka.format(k['stokFisik'] ?? 0),
                flex: 1, align: TextAlign.right),
            AppTableCell.text(
              '${selisih > 0 ? "+" : ""}${_formatAngka.format(selisih)}',
              flex: 1,
              align: TextAlign.right,
              style:
                  TextStyle(fontWeight: FontWeight.w700, color: warnaSelisih),
            ),
            AppTableCell.text('${k['keterangan'] ?? ''}', flex: 2, maxLines: 2),
            AppTableCell(
              flex: 2,
              child: terkunciPermanen
                  ? InkWell(
                      onTap: (dokSoId != null && dokSoId > 0)
                          ? () => ProsesStokOpnameDialog.buka(
                                context,
                                dokumenId: dokSoId,
                              )
                          : null,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock, size: 15, color: AppColors.success),
                          SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Disetujui (Terkunci · BA)',
                              style: TextStyle(
                                  color: AppColors.success,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                    )
                  : (dibatalkan || jurnalPembatalan)
                      ? Text(
                          jurnalPembatalan ? 'Jurnal pembatalan' : 'Dibatalkan',
                          style: TextStyle(
                              color: jurnalPembatalan
                                  ? AppColors.warning
                                  : AppColors.textSecondaryOf(context),
                              fontWeight: FontWeight.w700,
                              fontSize: 12),
                        )
                      : AksiBarisMenu(aksi: [
                          AksiBaris(
                              ikon: Icons.undo,
                              label: 'Batalkan',
                              onTap: (Sesi.instance.bolehKelola ||
                                      Sesi.instance.bolehAksiPos('stokopname', 'delete'))
                                  ? () => _batalkanOpname(k)
                                  : null,
                              merusak: true),
                        ]),
            ),
          ],
        );
      }).toList(),
    );
  }

  Future<void> _batalkanOpname(Map<String, dynamic> opname) async {
    final alasan = TextEditingController();
    final setuju = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Batalkan Stok Opname?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${opname['kode'] ?? ''} · ${opname['nama'] ?? ''}'),
            const SizedBox(height: 8),
            const Text(
              'Catatan awal tidak dihapus. Sistem membuat jurnal pembalik dan menyamakan kembali stok seluruh kasir dengan server.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: alasan,
              autofocus: true,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Alasan pembatalan (minimal 5 karakter) *',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          AksiBarisMenu(aksi: [
            AksiBaris(
                ikon: Icons.arrow_back,
                label: 'Kembali',
                onTap: () => Navigator.pop(dialogContext, false)),
            AksiBaris(
                ikon: Icons.undo,
                label: 'Buat Jurnal Pembatalan',
                onTap: () {
                  if (alasan.text.trim().length < 5) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(
                        content: Text('Alasan pembatalan minimal 5 karakter.'),
                      ),
                    );
                    return;
                  }
                  Navigator.pop(dialogContext, true);
                },
                merusak: true),
          ]),
        ],
      ),
    );
    final teksAlasan = alasan.text.trim();
    alasan.dispose();
    if (setuju != true || teksAlasan.length < 5 || !mounted) return;
    setStateIfMounted(() => _menyimpan = true);
    try {
      // LOKAL DULU: membatalkan opname adalah keputusan atas dokumen milik toko
      // sendiri -- tidak ada pihak lain yang keputusannya dapat bertabrakan.
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'so_batalkan',
        kunci: 'so_batalkan:${opname['id']}',
        body: {
          'opname_id': opname['id'],
          'alasan': teksAlasan,
        },
      );
      // Stok akhir dihitung SERVER; saat offline nilainya belum ada, jadi
      // pembaruan cache dilewati dan penyelarasan stok berikutnya yang
      // membereskannya -- bukan ditebak di sini.
      final produkId = (hasil['produkId'] as num?)?.toInt();
      final stokAkhir = hasil['stokAkhir'] as num?;
      if (produkId != null && stokAkhir != null) {
        await CoreDb.instance.produkCachePerbaruiStok(produkId, stokAkhir);
        MasterOffline.revisiBaris.value++;
      }
      await SinkronStokOpname.jalankan();
      await _muatRiwayat();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Opname dibatalkan dengan jurnal koreksi. Stok akhir: ${_formatAngka.format(stokAkhir ?? 0)}.'),
        ));
      }
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) setStateIfMounted(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Sesi.instance.bolehAksiPos('stokopname', 'create')) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.latarLembut(AppColors.warning),
              borderRadius: BorderRadius.circular(10),
              border:
                  Border.all(color: AppColors.warning.withValues(alpha: 0.22)),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock_outline,
                    color: AppColors.warning, size: 20),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(
                        'Akun ini belum mendapat izin untuk mencatat hasil Stok Opname. Minta admin toko memeriksa izin Stok Opname: Buat.',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textPrimaryOf(context)))),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text('Riwayat Hari Ini',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          _riwayatTable(),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: AppColors.latarLembut(AppColors.primary),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Alur Input Opname Manual: 1) Simpan Draft Hitung Fisik -> 2) Edit Qty & Cetak Selisih + Berita Acara -> 3) Adjustment Permanen'
                '${_dokumenDraftAktifKode.isEmpty ? '' : ' · Aktif: $_dokumenDraftAktifKode'}',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (_dokumenDraftAktifId != null && _dokumenDraftAktifId! > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () async {
                        final berubah = await ProsesStokOpnameDialog.buka(
                          context,
                          dokumenId: _dokumenDraftAktifId!,
                        );
                        if (berubah) await _muatRiwayat();
                      },
                      icon: const Icon(Icons.fact_check_outlined, size: 16),
                      label: const Text(
                          'Proses SO, Cetak Selisih/BA & Adjustment'),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () async {
                      final berubah = await DaftarDokumenOpnameSheet.buka(
                        context,
                        filterJenisSo: 'INPUT_MANUAL',
                      );
                      if (berubah) await _muatRiwayat();
                    },
                    icon: const Icon(Icons.folder_open_outlined, size: 16),
                    label: const Text('Daftar Dokumen & Berita Acara'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: PencarianProdukBanbox(
                controller: _barcodeController,
                tampilkanScanner: false,
                label: 'Kode / Barcode / Nama Produk',
                icon: Icons.search,
                onPilih: _cariProduk,
              ),
            ),
            const SizedBox(width: 8),
            AksiBarisMenu(aksi: [
              AksiBaris(
                  ikon: Icons.qr_code_scanner,
                  label: 'Scan pakai kamera',
                  onTap: _scanKamera),
            ]),
          ],
        ),
        const SizedBox(height: 12),
        if (_mencari) const Center(child: CircularProgressIndicator()),
        if (_pesanError != null)
          Container(
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8)),
            child: Text(_pesanError!,
                style: TextStyle(color: Colors.red.shade700)),
          ),
        if (_produkDitemukan != null) ...[
          Card(
            color: AppColors.latarLembut(AppColors.warning),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_produkDitemukan!['nama'] ?? '',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16)),
                  Text('Kode: ${_produkDitemukan!['kode'] ?? ''}'),
                  Text(
                      'Stok Sistem: ${_formatAngka.format(_produkDitemukan!['stokSistem'] ?? 0)}'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _stokFisikController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    decoration: const InputDecoration(
                        labelText: 'Stok Fisik (hasil hitung) *',
                        border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _keteranganController,
                    decoration: const InputDecoration(
                        labelText: 'Keterangan (opsional)',
                        border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: AksiBarisMenu(aksi: [
                      AksiBaris(
                          ikon: Icons.save_outlined,
                          label: 'Simpan Hasil Opname',
                          onTap: _menyimpan ? null : _simpanOpname),
                    ]),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            Expanded(
              child: Text(
                'Riwayat Opname · ${DateFormat('dd MMM yyyy', 'id_ID').format(_tanggalRiwayat)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            AksiBarisMenu(aksi: [
              AksiBaris(
                ikon: Icons.calendar_month,
                label: 'Pilih tanggal riwayat opname',
                onTap: _pilihTanggalRiwayat,
              ),
              if (_tanggalRiwayatTeks !=
                  DateFormat('yyyy-MM-dd').format(DateTime.now()))
                AksiBaris(
                  ikon: Icons.today,
                  label: 'Kembali ke hari ini',
                  onTap: () async {
                    setStateIfMounted(() => _tanggalRiwayat = DateTime.now());
                    await _muatRiwayat();
                  },
                ),
            ]),
          ],
        ),
        const SizedBox(height: 8),
        _riwayatTable(),
      ],
    );
  }
}

/// "SO by Scan" -- antrean batch: tiap scan/entry kode HANYA ditambah ke
/// daftar lokal (`_antrean`), stok fisik diisi INLINE per baris, dan baru
/// dikirim ke server (satu panggilan `so_simpan` per baris, berurutan) saat
/// kasir menekan "Simpan Semua" -- padanan mode cepat versi Electron utk
/// menghitung banyak produk berturut-turut tanpa menunggu tiap simpan
/// selesai sebelum scan berikutnya (beda dari _TabInputOpname yg simpan
/// LANGSUNG per satu produk).
class _TabSoByScan extends StatefulWidget {
  final bool aktif;
  final int? rakAktifId;
  final String rakAktifNama;
  final List<Map<String, dynamic>> daftarRak;

  const _TabSoByScan({
    required this.aktif,
    this.rakAktifId,
    this.rakAktifNama = '',
    this.daftarRak = const [],
  });

  @override
  State<_TabSoByScan> createState() => _TabSoByScanState();
}

class _AntreanSo {
  final Map<String, dynamic> produk;
  final TextEditingController stokFisik;
  final TextEditingController keterangan;
  String? statusKirim; // null=belum, 'ok', atau pesan error
  _AntreanSo(this.produk)
      : stokFisik = TextEditingController(),
        keterangan = TextEditingController();
}

class _TabSoByScanState extends State<_TabSoByScan>
    with WidgetsBindingObserver, JejakGalat {
  final _barcodeController = TextEditingController();
  final _barcodeFocus = FocusNode(debugLabel: 'so-by-scan-barcode');
  bool _mencari = false;
  bool _mengirim = false;
  String? _pesanError;
  final List<_AntreanSo> _antrean = [];
  int? _dokumenScanAktifId;
  String _dokumenScanAktifKode = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fokusBarcode();
  }

  @override
  void didUpdateWidget(covariant _TabSoByScan oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.aktif && widget.aktif) _fokusBarcode();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _fokusBarcode();
  }

  /// Mengarahkan fokus kembali ke kolom scan barcode hanya bila tab Stok Opname
  /// sedang benar-benar aktif, rute paling atas (tidak sedang tertutup dialog),
  /// dan node fokus diizinkan menerima fokus (tidak sedang offstage di
  /// `IndexedStack` workspace tab lain).
  void _fokusBarcode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.aktif || _mencari || _mengirim) return;
      final rute = ModalRoute.of(context);
      if (rute != null && !rute.isCurrent) return;
      if (!_barcodeFocus.canRequestFocus) return;
      _barcodeFocus.requestFocus();
      _barcodeController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _barcodeController.text.length,
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _barcodeFocus.dispose();
    _barcodeController.dispose();
    for (final a in _antrean) {
      a.stokFisik.dispose();
      a.keterangan.dispose();
    }
    super.dispose();
  }

  Future<void> _tambahKeAntrean(String barcode) async {
    final kode = barcode.trim();
    if (kode.isEmpty) return;
    setStateIfMounted(() {
      _mencari = true;
      _pesanError = null;
    });
    try {
      final hasil = await cariProdukLokalPersis(kode) ??
          await ApiClient.instance.aksi('so_produk_scan', {'barcode': kode});
      if (_antrean.any((a) => a.produk['produkId'] == hasil['produkId'])) {
        setStateIfMounted(
            () => _pesanError = '${hasil['nama']} sudah ada di antrean.');
      } else {
        setStateIfMounted(() => _antrean.insert(0, _AntreanSo(hasil)));
      }
      _barcodeController.clear();
    } catch (e) {
      setStateIfMounted(() => _pesanError = terapkanGalat(e));
    } finally {
      if (mounted) {
        setStateIfMounted(() => _mencari = false);
        _fokusBarcode();
      }
    }
  }

  Future<void> _scanKamera() async {
    try {
      final kode = await BarcodeScannerScreen.pindai(context,
          judul: 'Scan Barcode Produk');
      if (kode != null) await _tambahKeAntrean(kode);
    } finally {
      _fokusBarcode();
    }
  }

  void _hapusDariAntrean(_AntreanSo a) {
    setStateIfMounted(() => _antrean.remove(a));
    a.stokFisik.dispose();
    a.keterangan.dispose();
    _fokusBarcode();
  }

  Future<void> _simpanSemua() async {
    final belumDikirim = _antrean.where((a) => a.statusKirim != 'ok').toList();
    if (belumDikirim.isEmpty) return;

    final batchItems = <Map<String, dynamic>>[];
    final validRows = <_AntreanSo>[];
    for (final a in belumDikirim) {
      final stok =
          double.tryParse(a.stokFisik.text.replaceAll(',', '.').replaceAll(RegExp('[^0-9.]'), ''));
      if (stok == null) {
        setStateIfMounted(() => a.statusKirim = 'Stok fisik wajib diisi');
        continue;
      }
      // Laporan "SO by Scan": angka qty fisik terisi angka KODE produk
      // (mis. 105411) sehingga selisih melambung. Tolak dan minta isi ulang
      // jumlah yang benar-benar dihitung.
      final kodeP = '${a.produk['kode'] ?? ''}'.trim();
      final barcodeP = '${a.produk['barcode'] ?? ''}'.trim();
      final teksAngka = (stok - stok.roundToDouble()).abs() < 0.000001
          ? stok.round().toString()
          : stok.toString();
      if ((kodeP.isNotEmpty && teksAngka == kodeP) ||
          (barcodeP.isNotEmpty && teksAngka == barcodeP)) {
        setStateIfMounted(() => a.statusKirim =
            'Stok fisik sama dengan kode/barcode — isi jumlah yang benar');
        continue;
      }
      batchItems.add({
        'produk_id': a.produk['produkId'],
        'produkId': a.produk['produkId'],
        'stok_fisik': stok,
        'stokFisik': stok,
        'keterangan': a.keterangan.text.trim(),
        if (widget.rakAktifId != null && widget.rakAktifId! > 0)
          'rak_id': widget.rakAktifId,
      });
      validRows.add(a);
    }
    if (batchItems.isEmpty) return;

    setStateIfMounted(() => _mengirim = true);
    int? dokIdBaru;
    try {
      // Kirim dalam 1 transaksi dokumen draft SO_SCAN agar seluruh hasil scan
      // berkumpul dalam satu Dokumen Stok Opname untuk Cetak Selisih, Berita Acara, & Adjustment.
      final res = await ApiClient.instance.aksi('so_dokumen_simpan_draft', {
        if (Sesi.instance.idTokoTerpilih != null)
          'toko_id': Sesi.instance.idTokoTerpilih,
        if (_dokumenScanAktifId != null && _dokumenScanAktifId! > 0)
          'dokumen_id': _dokumenScanAktifId,
        if (widget.rakAktifId != null && widget.rakAktifId! > 0)
          'rak_id': widget.rakAktifId,
        'jenis_so': 'SO_SCAN',
        'items': batchItems,
        'keterangan': 'Hasil SO by Scan',
      });
      if (res['dokumen'] is Map) {
        final dokMap = Map<String, dynamic>.from(res['dokumen'] as Map);
        dokIdBaru = (dokMap['id'] as num?)?.toInt();
        _dokumenScanAktifId = dokIdBaru;
        _dokumenScanAktifKode = '${dokMap['kode'] ?? ''}';
      }
      for (final a in validRows) {
        a.statusKirim = 'ok';
      }
      if (mounted) {
        setStateIfMounted(() {
          _mengirim = false;
          _antrean.removeWhere((a) => a.statusKirim == 'ok');
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${validRows.length} item hasil scan disimpan ke Draft $_dokumenScanAktifKode. Membuka Proses SO untuk Cetak Selisih, Berita Acara & Adjustment...'),
        ));
        if (dokIdBaru != null && dokIdBaru > 0) {
          await ProsesStokOpnameDialog.buka(context, dokumenId: dokIdBaru);
        }
        _fokusBarcode();
      }
      return;
    } catch (_) {
      // Fallback antrean offline bila sedang tanpa koneksi internet
      var berhasil = 0;
      for (var i = 0; i < validRows.length; i++) {
        final a = validRows[i];
        final it = batchItems[i];
        try {
          final r = await MasterOffline.simpanAtauAntre('so_simpan', {
            ...it,
            'mode_draft': true,
            'jenis_so': 'SO_SCAN',
          });
          setStateIfMounted(
              () => a.statusKirim = r['offline'] == true ? 'antre' : 'ok');
          berhasil++;
        } catch (e) {
          setStateIfMounted(() => a.statusKirim = e.toString());
        }
      }
      setStateIfMounted(() => _mengirim = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '$berhasil dari ${validRows.length} baris disimpan ke antrean perangkat.')));
        setStateIfMounted(
            () => _antrean.removeWhere((a) => a.statusKirim == 'ok'));
        _fokusBarcode();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Sesi.instance.bolehAksiPos('stokopname', 'create')) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'Akun ini belum mendapat izin untuk mencatat hasil Stok Opname. Minta admin toko memeriksa izin Stok Opname: Buat.',
          style: TextStyle(
              fontSize: 12, color: AppColors.textSecondaryOf(context)),
        ),
      );
    }
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.latarLembut(AppColors.primary),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Alur SO by Scan: 1) Scan & Simpan Draft -> 2) Edit Qty & Cetak Daftar Selisih + Berita Acara -> 3) Setujui Adjustment Permanen'
                '${_dokumenScanAktifKode.isEmpty ? '' : ' · Aktif: $_dokumenScanAktifKode'}',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (_dokumenScanAktifId != null && _dokumenScanAktifId! > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => ProsesStokOpnameDialog.buka(
                        context,
                        dokumenId: _dokumenScanAktifId!,
                      ),
                      icon: const Icon(Icons.fact_check_outlined, size: 16),
                      label: const Text(
                          'Proses SO, Cetak Selisih/BA & Adjustment'),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => DaftarDokumenOpnameSheet.buka(
                      context,
                      filterJenisSo: 'SO_SCAN',
                    ),
                    icon: const Icon(Icons.folder_open_outlined, size: 16),
                    label: const Text('Dokumen & Berita Acara Scan'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: PencarianProdukBanbox(
                  controller: _barcodeController,
                  tampilkanScanner: false,
                  focusNode: _barcodeFocus,
                  autofocus: true,
                  label: 'Scan / Ketik Kode / Nama Produk',
                  icon: Icons.qr_code,
                  aktif: !_mencari,
                  onPilih: _tambahKeAntrean,
                ),
              ),
              const SizedBox(width: 8),
              AksiBarisMenu(aksi: [
                AksiBaris(
                    ikon: Icons.camera_alt,
                    label: 'Scan pakai kamera',
                    onTap: _mencari ? null : _scanKamera),
              ]),
            ],
          ),
        ),
        if (_mencari) const LinearProgressIndicator(),
        if (_pesanError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(_pesanError!,
                style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
          ),
        Expanded(
          child: _antrean.isEmpty
              ? const Center(
                  child: Text('Antrean kosong -- scan produk utk mulai.'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _antrean.length,
                  itemBuilder: (context, i) {
                    final a = _antrean[i];
                    final sukses = a.statusKirim == 'ok';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      color: sukses ? Colors.green.shade50 : null,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                      '${a.produk['nama']}  ·  Sistem ${_formatAngka.format(a.produk['stokSistem'] ?? 0)}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13)),
                                ),
                                if (!sukses)
                                  AksiBarisMenu(aksi: [
                                    AksiBaris(
                                        ikon: Icons.remove_circle_outline,
                                        label: 'Hapus dari antrean',
                                        onTap: () => _hapusDariAntrean(a),
                                        merusak: true),
                                  ]),
                              ],
                            ),
                            if (a.statusKirim != null && !sukses)
                              Text(a.statusKirim!,
                                  style: const TextStyle(
                                      color: Colors.red, fontSize: 11)),
                            if (!sukses)
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: a.stokFisik,
                                      keyboardType: TextInputType.number,
                                      // Tolak huruf/simbol supaya hasil scanner
                                      // tidak masuk ke kolom kuantitas fisik.
                                      inputFormatters: [
                                        FilteringTextInputFormatter.allow(
                                            RegExp(r'[0-9.,]')),
                                      ],
                                      decoration: const InputDecoration(
                                          labelText: 'Stok Fisik',
                                          isDense: true,
                                          border: OutlineInputBorder()),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: a.keterangan,
                                      decoration: const InputDecoration(
                                          labelText: 'Keterangan',
                                          isDense: true,
                                          border: OutlineInputBorder()),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (_antrean.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: Align(
                alignment: Alignment.centerRight,
                child: AksiBarisMenu(aksi: [
                  AksiBaris(
                      ikon: Icons.save_outlined,
                      label: 'Simpan Draft & Lanjut Proses SO (${_antrean.length})',
                      onTap: _mengirim ? null : _simpanSemua),
                ]),
              ),
            ),
          ),
      ],
    );
  }
}
