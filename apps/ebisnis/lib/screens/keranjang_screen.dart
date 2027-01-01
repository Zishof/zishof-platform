import 'dart:async';
import 'dart:convert';

import 'package:core_db/core_db.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:core_device/core_device.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../api_client.dart';
import '../models.dart';
import '../product_profile.dart';
import '../sesi.dart';
import '../app_variant.dart';
import '../services/kebijakan_offline_pembayaran.dart';
import '../services/layar_pelanggan_broadcaster.dart';
import '../services/master_offline.dart';
import '../services/pencarian_nama_member_helper.dart';
import '../services/pengaturan_nomor_struk.dart';
import '../services/pengaturan_nomor_antrian.dart';
import '../services/pengaturan_pembayaran.dart';
import '../services/payload_pembayaran.dart';
import '../services/status_jaringan.dart';
import '../services/transaksi_outbox_service.dart';
import '../services/uom_konversi.dart';
import '../services/validasi_saldo_pembayaran.dart';
import '../services/biometric_capture_bridge.dart';
import '../theme/app_colors.dart';
import 'pesanan_screen.dart';
import 'struk_screen.dart';
import '../widgets/safe_state.dart';
import '../widgets/app_components.dart';
import '../widgets/app_error_info.dart';
import '../widgets/proses_simpan_master.dart';
import '../widgets/jejak_galat.dart';
import '../widgets/pemilih_metode_split.dart';
import '../widgets/dialog_validasi_mesin_fingerprint.dart';
import '../widgets/laundry_pengambilan_dialog.dart';

final _formatRupiah =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

const _alasanTahanBawaan = <String>[
  'Pelanggan masih memilih barang',
  'Pelanggan mengambil uang',
  'Pelanggan mengambil kartu pembayaran',
  'Pelanggan membuka aplikasi pembayaran',
  'Menunggu konfirmasi harga',
  'Menunggu pengecekan stok',
  'Menunggu persetujuan supervisor',
  'Menunggu data member',
  'Menunggu perubahan metode pembayaran',
  'Menunggu pembayaran tunai',
  'Menunggu pembayaran QRIS',
  'Menunggu pembayaran transfer',
  'Menunggu saldo member mencukupi',
  'Menunggu pesanan dilengkapi',
  'Barang perlu ditimbang ulang',
  'Barcode atau produk perlu diperiksa',
  'Antrean dialihkan sementara',
  'Pelanggan akan kembali',
  'Pesanan perlu dikonfirmasi ulang',
  'Kendala jaringan atau perangkat sementara',
];

/// Layar Keranjang + Checkout, versi Mobile/Android -- bungkus tipis
/// `Scaffold`+`AppBar` di sekitar [PanelKeranjang] (dipush via Navigator,
/// full-screen, padanan pola lama). Di Windows Desktop, [PanelKeranjang]
/// dipakai LANGSUNG tertanam di sisi kanan `kasir_screen.dart` (padanan
/// tampilan referensi Electron: grid+keranjang berdampingan satu layar,
/// bukan navigasi terpisah) -- lihat `kasir_screen.dart` utk mode "Fokus
/// Keranjang" (F7) yg menyembunyikan grid & melebarkan panel ini.
class KeranjangScreen extends StatelessWidget {
  final List<ItemKeranjang> keranjang;

  /// Diisi bila keranjang ini dimuat ulang dari Keranjang Tertahan (layar
  /// Pesanan, "Muat ke Keranjang") -- dikirim sbg `draftPembelianAnggotaKoperasi`
  /// saat Tahan/Bayar berikutnya supaya server MEMPERBARUI draft yang sama,
  /// bukan membuat baris baru (lihat JavaDoc `_buatPayload` & KantinHelper.bayar).
  final int? draftIdSumber;
  final String? draftKodeSumber;
  final Anggota? memberAwal;
  final DateTime? waktuTransaksiAwal;
  final bool semuaCaraBayarUntukMemberAwal;
  final String jenisPenjualan;
  const KeranjangScreen(
      {super.key,
      required this.keranjang,
      this.draftIdSumber,
      this.draftKodeSumber,
      this.memberAwal,
      this.waktuTransaksiAwal,
      this.semuaCaraBayarUntukMemberAwal = false,
      this.jenisPenjualan = 'TOKO'});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Keranjang')),
      body: PanelKeranjang(
          keranjang: keranjang,
          draftIdSumber: draftIdSumber,
          draftKodeSumber: draftKodeSumber,
          memberAwal: memberAwal,
          waktuTransaksiAwal: waktuTransaksiAwal,
          semuaCaraBayarUntukMemberAwal: semuaCaraBayarUntukMemberAwal,
          jenisPenjualan: jenisPenjualan),
    );
  }
}

/// Isi Keranjang+Checkout (TANPA Scaffold/AppBar) -- lihat JavaDoc
/// [KeranjangScreen]. Menerima referensi list yang SAMA dengan pemanggil
/// (bukan salinan), jadi perubahan qty/hapus otomatis tercermin balik.
///
/// Alur checkout (padanan pos-renderer.js): pilih member (opsional) ->
/// evaluasi diskon otomatis (debounced) -> gerbang PIN bila member wajib-PIN
/// -> bayar offline-first (tulis lokal dulu, baru coba server; gagal jaringan
/// TIDAK membatalkan transaksi, hanya menunda sinkronisasinya).
class PanelKeranjang extends StatefulWidget {
  final List<ItemKeranjang> keranjang;
  final int? draftIdSumber;
  final String? draftKodeSumber;
  final Anggota? memberAwal;
  final DateTime? waktuTransaksiAwal;
  final bool semuaCaraBayarUntukMemberAwal;
  final Widget? pencarianBarang;

  /// Header "Keranjang" + [aksiHeader] di kanannya (mis. tombol toggle Fokus
  /// Keranjang di Desktop) -- disembunyikan di Mobile krn `AppBar` pembungkus
  /// [KeranjangScreen] sudah menampilkan judul yang sama.
  final bool tampilkanJudul;
  final Widget? aksiHeader;

  /// Dipanggil setelah Tahan/Bayar sukses (keranjang baru saja dikosongkan)
  /// -- dipakai pemanggil yg TIDAK ikut navigasi pergi (mis. KasirScreen versi
  /// Desktop yg menanamkan panel ini langsung) utk menyegarkan status lain
  /// (mis. badge jumlah transaksi belum sinkron).
  final VoidCallback? onSelesai;

  /// Kanal penjualan dipilih di layar kasir; ikut disimpan pada header transaksi.
  final String jenisPenjualan;

  /// Menampilkan pilihan "Jenis / Mode Transaksi" (Jajan Harian, Delivery,
  /// Kebutuhan, Pre-Order, Manager/Crew Meal) di panel pembayaran walaupun
  /// mode aktif masih NORMAL. Default false: saat NORMAL daftar itu
  /// disembunyikan supaya tampilan kasir lebih ringkas; aktif otomatis bila
  /// mode yang sedang berjalan bukan NORMAL.
  final bool tampilkanModeTransaksi;

  const PanelKeranjang({
    super.key,
    required this.keranjang,
    this.draftIdSumber,
    this.draftKodeSumber,
    this.memberAwal,
    this.waktuTransaksiAwal,
    this.semuaCaraBayarUntukMemberAwal = false,
    this.pencarianBarang,
    this.tampilkanJudul = false,
    this.aksiHeader,
    this.onSelesai,
    this.jenisPenjualan = 'TOKO',
    this.tampilkanModeTransaksi = false,
  });

  @override
  State<PanelKeranjang> createState() => _PanelKeranjangState();
}

class _PanelKeranjangState extends State<PanelKeranjang> {
  static const _pageSizeKeranjang = 15;
  List<CaraBayar> _caraBayarTersedia = [];
  CaraBayar? _caraBayarTerpilih;

  /// Split pembayaran (s/d 5 metode/transaksi, mis. separuh Transfer + separuh
  /// Tunai): kosong ATAU 1 elemen = mode lama satu-metode (identik perilaku
  /// sebelum fitur ini ada, `_caraBayarTerpilih` tetap sumber kebenaran).
  /// >=2 elemen = mode split aktif; elemen pertama SELALU sama dgn
  /// `_caraBayarTerpilih` (slot 1 di payload/server), sisanya dikirim sbg
  /// `caraBayarTambahan`. Lihat [PemilihMetodeSplit].
  List<SlotBayar> _splitBayar = [];
  bool _memuatCaraBayar = false;
  bool _izinCaraBayarMemberTidakDisetel = false;
  bool _caraBayarDikunciTipe = false;
  String _infoTipeCaraBayarMember = '';
  bool _caraBayarDariCache = false;
  bool _konteksCaraBayarSiap = false;
  int? _konteksCaraBayarMemberId;
  int _versiPermintaanCaraBayar = 0;
  bool _pilihanCaraBayarPerluKonfirmasi = false;
  bool _memproses = false;
  Anggota? _memberTerpilih;
  double? _saldoMember;

  /// Kode transaksi yang sudah menghasilkan pengajuan limit di server.
  ///
  /// Persetujuan supervisor diikat ke member, nominal, dan kode transaksi yang
  /// tepat. Karena itu percobaan Bayar setelah pengajuan disetujui wajib memakai
  /// kembali kode ini, bukan membuat nomor struk baru. Nilai dibersihkan hanya
  /// setelah pembayaran benar-benar berhasil.
  String? _kodePengajuanLimitTertunda;

  /// Metadata tampilan promo manual, dipetakan berdasarkan id aturan. Sumber
  /// kebenaran tetap berada pada setiap [ItemKeranjang], sehingga dua barang
  /// dalam transaksi yang sama boleh menggunakan promo/cashback berbeda.
  final Map<int, Map<String, dynamic>> _metadataPromoManual = {};
  Timer? _debounceDiskon;
  final _uangDiterimaController = TextEditingController(text: '0');
  final _catatanPesananController = TextEditingController();
  String _tipeDiskonFaktur = 'NOMINAL';
  double _nilaiDiskonFaktur = 0;
  bool _abaikanDiskonOtomatis = false;
  String _jenisKonsumsi = 'NORMAL';
  String? _nomorAntrianPercobaan;
  bool _uangDiterimaManual = false;
  int _halamanKeranjang = 1;
  ItemKeranjang? _itemTeratasTerakhir;
  bool _langsungTerlayani = true;
  late DateTime _waktuTransaksi;

  /// MitraInap LANGKAH 4: transaksi outlet ini ditagihkan ke folio kamar.
  /// Berisi baris dari aksi `hotel_room_charge_lookup`
  /// ({id, tamu_nama, kamar_nomor, properti_id, properti_nama}); null =
  /// pembayaran biasa. Server memvalidasi ulang (in-house + folio OPEN)
  /// SEBELUM penjualan disimpan, lalu mem-posting POS_CHARGE idempoten
  /// per bill -- di sini murni pemilihan.
  Map<String, dynamic>? _roomChargeStay;

  /// MitraInap LANGKAH 5: kirim nota ini ke dapur (server membuat TiketDapur
  /// QUEUED, idempoten per nota). SENGAJA sticky -- outlet restoran memakai
  /// ini utk hampir semua nota, jadi tidak di-reset setelah bayar.
  bool _buatTiketDapur = false;

  /// Stok master terkini per ID produk di keranjang, disegarkan dari
  /// `produk_cache` lokal saat item keranjang berubah atau `MasterOffline.revisiBaris`
  /// naik sehingga badge `Sisa Stok` khusus kasir selalu akurat.
  final Map<int, int> _stokCachePerProdukId = <int, int>{};
  String _sidikIdProdukKeranjang = '';
  int _generasiMuatStokKeranjang = 0;

  @override
  void initState() {
    super.initState();
    _memberTerpilih = widget.memberAwal;
    _waktuTransaksi = widget.waktuTransaksiAwal ?? DateTime.now();
    // Draft tetap tunduk pada izin member; flag lama bukan otorisasi bypass.
    final memberEfektif = _memberTerpilih?.id;
    _konteksCaraBayarMemberId = memberEfektif;
    // Daftar dari konfigurasi login adalah daftar umum. Jangan pernah
    // menggunakannya untuk member tertentu sebelum izin member itu tersedia.
    _konteksCaraBayarSiap = memberEfektif == null;
    _caraBayarTersedia = memberEfektif == null
        ? List<CaraBayar>.of(Sesi.instance.caraBayar)
        : <CaraBayar>[];
    _caraBayarDariCache = _caraBayarTersedia.isNotEmpty;
    if (_caraBayarTersedia.isNotEmpty) {
      _caraBayarTerpilih =
          PengaturanPembayaran.instance.pilihDefault(_caraBayarTersedia);
    }
    _muatPreferensiDanCaraBayar();
    Sesi.instance.revisiCaraBayar.addListener(_saatMasterCaraBayarBerubah);
    MasterOffline.revisiBaris.addListener(_saatStokCacheBerubah);
    _pastikanStokKeranjangTersegar(paksa: true);
    _sinkronkanUangDiterima();
    if (widget.keranjang.isNotEmpty) {
      _jadwalkanEvaluasiDiskon();
    }
  }

  @override
  void didUpdateWidget(covariant PanelKeranjang oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pastikanStokKeranjangTersegar();
  }

  void _saatStokCacheBerubah() {
    if (!mounted) return;
    _pastikanStokKeranjangTersegar(paksa: true);
  }

  void _pastikanStokKeranjangTersegar({bool paksa = false}) {
    final ids = <int>{
      for (final item in widget.keranjang)
        if (item.produk.id > 0) item.produk.id,
    }.toList()
      ..sort();
    final sidik = ids.join(',');
    if (!paksa && sidik == _sidikIdProdukKeranjang) return;
    _sidikIdProdukKeranjang = sidik;
    if (ids.isEmpty) {
      _stokCachePerProdukId.clear();
      return;
    }
    final gen = ++_generasiMuatStokKeranjang;
    unawaited(() async {
      try {
        final rows = await CoreDb.instance.produkCacheResolveByIds(ids);
        if (!mounted || gen != _generasiMuatStokKeranjang) return;
        var berubah = false;
        for (final r in rows) {
          final id = (r['id'] as num?)?.toInt();
          final stok = (r['stok'] as num?)?.round();
          if (id != null && stok != null && _stokCachePerProdukId[id] != stok) {
            _stokCachePerProdukId[id] = stok;
            berubah = true;
          }
        }
        if (berubah && mounted) {
          setStateIfMounted(() {});
        }
      } catch (_) {
        // Pada widget test tanpa inisialisasi SQLite, fallback ke item.produk.stok.
      }
    }());
  }

  void _saatMasterCaraBayarBerubah() {
    if (!mounted) return;
    _muatCaraBayarUntukMember(_memberTerpilih?.id);
  }

  void _pilihJenisKonsumsi(String nilai) {
    setStateIfMounted(() {
      _jenisKonsumsi = nilai;
      if (nilai == 'MANAGER_MEAL') {
        _tipeDiskonFaktur = 'PERSEN';
        _nilaiDiskonFaktur = 100;
      } else if (nilai == 'CREW_MEAL') {
        _tipeDiskonFaktur = 'PERSEN';
        _nilaiDiskonFaktur = 10;
      } else if (_nilaiDiskonFaktur == 100 || _nilaiDiskonFaktur == 10) {
        _tipeDiskonFaktur = 'NOMINAL';
        _nilaiDiskonFaktur = 0;
      }
    });
    _sinkronkanUangDiterima();
  }

  Future<void> _muatPreferensiDanCaraBayar() async {
    await PengaturanPembayaran.instance.muat();
    if (!mounted) return;
    if (_caraBayarTersedia.isNotEmpty) {
      setStateIfMounted(() {
        _caraBayarTerpilih =
            PengaturanPembayaran.instance.pilihDefault(_caraBayarTersedia);
      });
    }
    await _muatCaraBayarUntukMember(_memberTerpilih?.id);
  }

  /// Memuat ulang metode pembayaran setiap kali member berubah, sama seperti
  /// `loadMetodePembayaranPOS` di `_pos.jsp`. Tanpa member server mengembalikan
  /// semua cara bayar aktif; dengan member server memfilter berdasarkan
  /// irisan izin Jenis Member dan Tipe Member. Respons juga membawa metode
  /// default serta status kunci agar perilaku Desktop/Android sama.
  ///
  /// Nomor versi mencegah respons lama menimpa pilihan member yang lebih baru
  /// bila kasir mengganti member ketika permintaan sebelumnya masih berjalan.
  /// Snapshot permanen dibaca lebih dahulu supaya server down tidak mengunci
  /// checkout. Snapshot dipisahkan sampai tenant/pengguna/toko/member; ketika
  /// member berubah, daftar konteks lama langsung dibuang (fail-closed).
  Future<bool> _muatCaraBayarUntukMember(int? memberId) async {
    final versi = ++_versiPermintaanCaraBayar;
    final konteksBerubah =
        !_konteksCaraBayarSiap || _konteksCaraBayarMemberId != memberId;
    if (mounted) {
      setStateIfMounted(() {
        _memuatCaraBayar = true;
        _konteksCaraBayarMemberId = memberId;
        if (konteksBerubah) {
          _pilihanCaraBayarPerluKonfirmasi = false;
          _caraBayarTersedia = memberId == null
              ? List<CaraBayar>.of(Sesi.instance.caraBayar)
              : <CaraBayar>[];
          _caraBayarTerpilih = _caraBayarTersedia.isEmpty
              ? null
              : PengaturanPembayaran.instance.pilihDefault(_caraBayarTersedia);
          _splitBayar = [];
          _izinCaraBayarMemberTidakDisetel = false;
          _caraBayarDikunciTipe = false;
          _infoTipeCaraBayarMember = '';
          _konteksCaraBayarSiap = memberId == null;
          _caraBayarDariCache = _caraBayarTersedia.isNotEmpty;
        }
      });
    }
    final cacheKey = KebijakanOfflinePembayaran.kunciCache(
      varian: AppVariant.storageNamespace,
      tenantId: Sesi.instance.tenantId,
      userId: Sesi.instance.userId,
      tokoId: Sesi.instance.idTokoTerpilih,
      memberId: memberId,
    );
    try {
      final lokal = await MasterOffline.ambilObjekTersimpan(cacheKey);
      if (lokal != null) {
        _terapkanSnapshotCaraBayar(lokal, versi, memberId,
            masihMemuat: true, dariCache: true);
      }
      final hasil = await MasterOffline.objekDenganCache(
          'cara_bayar_list',
          {
            'id_member': memberId,
            'id_toko': Sesi.instance.idTokoTerpilih,
          },
          cacheKey);
      final dariCache = hasil['offline'] == true;
      _terapkanSnapshotCaraBayar(hasil, versi, memberId,
          masihMemuat: false, dariCache: dariCache);
      return !dariCache;
    } catch (_) {
      if (!mounted || versi != _versiPermintaanCaraBayar) return false;
      // Gagal tanpa cache: daftar konfigurasi umum tetap dapat dipakai hanya
      // untuk konteks umum. Konteks member tanpa snapshot tetap fail-closed.
      setStateIfMounted(() {
        _memuatCaraBayar = false;
        _caraBayarDariCache = _caraBayarTersedia.isNotEmpty;
        if (_caraBayarTersedia.isEmpty) {
          _izinCaraBayarMemberTidakDisetel = false;
          _konteksCaraBayarSiap = false;
        }
      });
      return false;
    }
  }

  void _terapkanSnapshotCaraBayar(
    Map<String, dynamic> hasil,
    int versi,
    int? memberId, {
    required bool masihMemuat,
    required bool dariCache,
  }) {
    if (!mounted ||
        versi != _versiPermintaanCaraBayar ||
        _konteksCaraBayarMemberId != memberId) {
      return;
    }
    final izinTidakDisetel = hasil['izinTidakDisetel'] == true;
    final caraBayarTerkunci = hasil['caraBayarTerkunci'] == true;
    final caraBayarDefaultId = (hasil['caraBayarDefaultId'] as num?)?.toInt();
    final tipeMemberNama = '${hasil['tipeMemberNama'] ?? ''}'.trim();
    final jenisMemberNama = '${hasil['jenisMemberNama'] ?? ''}'.trim();
    final infoTipe = tipeMemberNama.isNotEmpty
        ? 'Tipe Member: $tipeMemberNama'
        : (jenisMemberNama.isNotEmpty ? 'Jenis Member: $jenisMemberNama' : '');
    final daftar = ((hasil['caraBayar'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => CaraBayar.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final idTerpilih = _caraBayarTerpilih?.id;
    final izin = daftar.map((cara) => cara.id).toSet();
    if (!caraBayarTerkunci &&
        ((idTerpilih != null && !izin.contains(idTerpilih)) ||
            _splitBayar.any((slot) => !izin.contains(slot.caraBayar.id)))) {
      // Tetap minta pilihan eksplisit meskipun cache lalu respons server
      // diterapkan berurutan. Null akibat pencabutan izin bukan pilihan awal.
      _pilihanCaraBayarPerluKonfirmasi = true;
    }
    final pilihan = PengaturanPembayaran.instance.pilihSaatPenyegaran(
      daftar,
      idTerpilih: _caraBayarTerpilih?.id,
      idDefaultMember: caraBayarDefaultId,
      terkunci: caraBayarTerkunci,
      perluKonfirmasi: _pilihanCaraBayarPerluKonfirmasi,
    );

    final metodeMenurutId = <int, CaraBayar>{
      for (final cara in daftar) cara.id: cara,
    };
    final splitMasihDiizinkan = !caraBayarTerkunci &&
        _splitBayar.isNotEmpty &&
        _splitBayar
            .every((slot) => metodeMenurutId.containsKey(slot.caraBayar.id));
    final splitTersegar = splitMasihDiizinkan
        ? urutkanSlotSplitPaten(_splitBayar.map(
            (slot) => SlotBayar(metodeMenurutId[slot.caraBayar.id]!, slot.nominal)))
        : <SlotBayar>[];

    setStateIfMounted(() {
      _caraBayarTersedia = daftar;
      _caraBayarTerpilih = pilihan;
      _izinCaraBayarMemberTidakDisetel = memberId != null && izinTidakDisetel;
      _caraBayarDikunciTipe = memberId != null && caraBayarTerkunci;
      _infoTipeCaraBayarMember = memberId != null ? infoTipe : '';
      _splitBayar = splitTersegar;
      if (_splitBayar.isNotEmpty) {
        _caraBayarTerpilih = _splitBayar.first.caraBayar;
      }
      _memuatCaraBayar = masihMemuat;
      _caraBayarDariCache = dariCache;
      _konteksCaraBayarSiap = true;
      if (!dariCache && memberId == null) {
        Sesi.instance.caraBayar = List<CaraBayar>.of(daftar);
      }
      _sinkronkanUangDiterima();
    });
  }

  @override
  void dispose() {
    Sesi.instance.revisiCaraBayar.removeListener(_saatMasterCaraBayarBerubah);
    MasterOffline.revisiBaris.removeListener(_saatStokCacheBerubah);
    _debounceDiskon?.cancel();
    _catatanPesananController.dispose();
    _uangDiterimaController.dispose();
    LayarPelangganBroadcaster.instance.berhenti();
    super.dispose();
  }

  /// Siarkan isi keranjang saat ini ke Layar Pelanggan (spec §16) --
  /// dipanggil di tiap titik mutasi keranjang (qty/member/diskon), sama
  /// dgn titik panggil `_jadwalkanEvaluasiDiskon()`.
  void _siarkanKeranjang() {
    LayarPelangganBroadcaster.instance.jadwalkanKirim(
      items: widget.keranjang
          .map((i) => {
                'nama': i.produk.nama,
                'jumlah': i.jumlah,
                'harga': i.hargaSatuanEfektif,
                'subtotal': i.subtotalSetelahDiskon,
              })
          .toList(),
      subtotal: _subtotal,
      diskon: _totalDiskonSemua,
      total: _total,
      memberNama: _memberTerpilih?.nama,
    );
  }

  double get _subtotal => widget.keranjang.fold(0, (s, i) => s + i.subtotal);
  double get _totalDiskon => widget.keranjang.fold(0, (s, i) => s + i.diskon);
  double get _totalCashback =>
      widget.keranjang.fold(0, (s, i) => s + i.cashback);

  double get _dasarDiskonFaktur =>
      (_subtotal - _totalDiskon).clamp(0, double.infinity).toDouble();
  double get _diskonFaktur {
    if (_nilaiDiskonFaktur <= 0) return 0;
    final nilai = _tipeDiskonFaktur == 'PERSEN'
        ? _dasarDiskonFaktur * _nilaiDiskonFaktur.clamp(0, 100) / 100
        : _nilaiDiskonFaktur;
    return nilai.clamp(0, _dasarDiskonFaktur).toDouble();
  }

  double get _totalDiskonSemua => _totalDiskon + _diskonFaktur;

  /// `basisPajak = subtotal - totalDiskon`; `pajak = basisPajak * pajakPersen%`;
  /// `total = basisPajak + pajak` -- persis rumus Desktop (spesifikasi §3.3).
  /// `pajakPersen` bernilai 0 utk toko yg tak mengaktifkan PPN, jadi rumus ini
  /// otomatis identik dgn perilaku lama (tanpa pajak) tanpa perlu flag terpisah.
  double get _basisPajak => _subtotal - _totalDiskonSemua;
  double get _pajak => _basisPajak * Sesi.instance.pajakPersen / 100;
  double get _total => _basisPajak + _pajak;

  double get _uangDiterima =>
      double.tryParse(
          _uangDiterimaController.text.replaceAll(RegExp('[^0-9.]'), '')) ??
      0;
  double get _kembalian => _uangDiterima - _total;
  bool get _metodeTunai {
    final caraBayar = _caraBayarTerpilih;
    if (caraBayar == null) return false;
    return caraBayar.adalahTunai;
  }

  bool get _splitAktif => _splitBayar.length >= 2;

  bool _metodeMemotongDeposit(CaraBayar caraBayar) {
    if (caraBayar.masukSebagaiHutang) return false;
    return caraBayar.memotongDepositEfektif;
  }

  double _nominalDepositTerpakai() {
    if (_splitAktif) {
      return _splitBayar
          .where((slot) => _metodeMemotongDeposit(slot.caraBayar))
          .fold<double>(0, (sum, slot) => sum + slot.nominal);
    }
    final caraBayar = _caraBayarTerpilih;
    if (caraBayar == null || !_metodeMemotongDeposit(caraBayar)) return 0;
    return _total;
  }

  List<Map<String, dynamic>> _pembayaranStruk() {
    if (_splitAktif) {
      return _splitBayar
          .map((slot) => {
                'nama': slot.caraBayar.nama,
                'nominal': slot.nominal,
              })
          .toList();
    }
    final caraBayar = _caraBayarTerpilih;
    if (caraBayar == null) return const [];
    return [
      {'nama': caraBayar.nama, 'nominal': _total}
    ];
  }

  List<Map<String, dynamic>> _pembayaranPayload() {
    final slots = _splitAktif
        ? _splitBayar
        : (_caraBayarTerpilih == null
            ? const <SlotBayar>[]
            : [SlotBayar(_caraBayarTerpilih!, _total)]);
    return slots
        .map((slot) => {
              'caraBayar': slot.caraBayar.id,
              'caraBayarId': slot.caraBayar.id,
              'idCaraBayar': slot.caraBayar.id,
              'nama': slot.caraBayar.nama,
              'namaCaraBayar': slot.caraBayar.nama,
              'metode': slot.caraBayar.nama,
              'metodePembayaran': slot.caraBayar.nama,
              'nominal': slot.nominal,
              'jumlah': slot.nominal,
              'amount': slot.nominal,
            })
        .toList();
  }

  double? _angkaDariMap(Map<String, dynamic>? map, Iterable<String> keys) {
    if (map == null) return null;
    for (final key in keys) {
      final nilai = map[key];
      if (nilai is num) return nilai.toDouble();
      if (nilai is String) {
        final parsed =
            double.tryParse(nilai.replaceAll(RegExp('[^0-9.-]'), ''));
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  double? _saldoDepositDariResponse(Map<String, dynamic>? hasil) {
    const keys = [
      'saldo',
      'saldoSisa',
      'sisaSaldo',
      'saldoAkhir',
      'saldoMember',
      'sisaDeposit',
      'depositSisa',
      'depositAkhir',
    ];
    final langsung = _angkaDariMap(hasil, keys);
    if (langsung != null) return langsung;
    final data = hasil?['data'];
    if (data is Map<String, dynamic>) return _angkaDariMap(data, keys);
    if (data is Map) {
      return _angkaDariMap(Map<String, dynamic>.from(data), keys);
    }
    return null;
  }

  double? _saldoDepositSetelahBayar(Map<String, dynamic>? hasilBayar) {
    final saldoResponse = _saldoDepositDariResponse(hasilBayar);
    if (saldoResponse != null) return saldoResponse;
    // Tanpa angka server, jangan menampilkan perkiraan sebagai saldo final.
    return null;
  }

  /// Memeriksa saldo OTORITATIF sebelum membuat transaksi atau outbox.
  ///
  /// Saldo yang tampil ketika member dipilih hanya snapshot untuk membantu
  /// kasir. Ia bisa berubah karena transaksi dari perangkat/toko lain. Karena
  /// itu pembayaran saldo selalu online-only dan membaca ulang `saldo_member`
  /// tepat saat Bayar ditekan. Server tetap memvalidasi secara atomik di aksi
  /// `bayar`; pemeriksaan awal ini memberi penolakan lebih cepat dan mencegah
  /// saldo lama menghasilkan transaksi lokal berstatus pending.
  Future<bool> _validasiSaldoPusatSebelumBayar() async {
    final nominal = _nominalDepositTerpakai();
    if (nominal <= 0.0001) return true;
    final member = _memberTerpilih;
    if (member == null) return false;

    try {
      final hasil = await ApiClient.instance
          .aksi('saldo_member', {'id_member': member.id});
      final data = hasil['data'];
      final saldo =
          data is num ? data.toDouble() : _saldoDepositDariResponse(hasil);
      if (saldo == null) {
        throw const FormatException(
            'Respons saldo_member tidak memuat saldo yang dapat dibaca.');
      }
      if (mounted) setStateIfMounted(() => _saldoMember = saldo);

      final keputusan = ValidasiSaldoPembayaran.evaluasi(
        saldo: saldo,
        nominal: nominal,
      );
      if (keputusan.mencukupi) return true;

      await CoreDb.instance.catatErrorLog(
        sumber: 'checkout-saldo-preflight',
        tingkat: 'WARN',
        pesan: 'Pembayaran saldo dihentikan sebelum transaksi dibuat.',
        detail: 'member_id=${member.id}; saldo=$saldo; nominal=$nominal; '
            'kekurangan=${keputusan.kekurangan}',
      );
      if (!mounted) return false;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Saldo tidak mencukupi — transaksi belum dibuat'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Saldo terbaru: ${_formatRupiah.format(saldo)}'),
                Text('Akan dipotong: ${_formatRupiah.format(nominal)}'),
                Text(
                  'Kekurangan: ${_formatRupiah.format(keputusan.kekurangan)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Pembayaran dihentikan sebelum nomor transaksi, data lokal, '
                  'atau antrean sinkron dibuat. Lakukan topup sesuai bukti '
                  'pembayaran atau tekan F4 untuk memilih metode lain.',
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Mengerti'),
            ),
          ],
        ),
      );
      return false;
    } catch (error, stackTrace) {
      await CoreDb.instance.catatErrorLog(
        sumber: 'checkout-saldo-preflight',
        tingkat: 'ERROR',
        pesan: 'Saldo pusat belum dapat diverifikasi; transaksi tidak dibuat.',
        detail: '$error\n$stackTrace',
      );
      if (!mounted) return false;
      final sumber = error is ApiException
          ? error.info
          : AppErrorInfo.dari(error,
              aktivitas: 'memverifikasi saldo sebelum pembayaran');
      await tampilkanKesalahan(
        context,
        AppErrorInfo(
          judul: 'Saldo belum dapat diverifikasi',
          pesan: 'Pembayaran saldo memerlukan konfirmasi server dan dihentikan '
              'sebelum transaksi dibuat. Keranjang tetap utuh.',
          solusi: const [
            'Pastikan koneksi server sudah pulih, lalu tekan Bayar satu kali.',
            'Jika perlu tetap melayani, tekan F4 dan pilih metode manual yang '
                'memang sudah diterima secara fisik.',
            'Jangan membuat nota pengganti untuk pembayaran yang belum diterima.',
          ],
          teknis: sumber.teknis,
          kodeReferensi: sumber.kodeReferensi,
        ),
      );
      return false;
    }
  }

  // Saat split aktif, "Uang Diterima" mengacu ke TOTAL transaksi tapi kasir
  // membaginya ke beberapa metode -- validasi "uang kurang dari total" tidak
  // relevan lagi (kasir bisa saja terima Rp0 tunai kalau semua slot non-tunai),
  // jadi gerbang ini dilewati saat split aktif; nominal per slot sudah
  // divalidasi seimbang dgn total di [PemilihMetodeSplit] sendiri.
  bool get _uangTunaiKurang =>
      !_splitAktif && _metodeTunai && _uangDiterima + 0.0001 < _total;
  int? get _memberCaraBayarAktif => _memberTerpilih?.id;
  bool get _snapshotCaraBayarSesuai =>
      KebijakanOfflinePembayaran.snapshotSesuai(
        konteksSiap: _konteksCaraBayarSiap,
        konteksSnapshotMemberId: _konteksCaraBayarMemberId,
        memberAktifId: _memberCaraBayarAktif,
      );
  bool get _pemilihCaraBayarBisaDibuka =>
      KebijakanOfflinePembayaran.bolehBukaPemilih(
        terkunci: _caraBayarDikunciTipe,
        sedangMemuat: _memuatCaraBayar,
        punyaSnapshot: _caraBayarTersedia.isNotEmpty,
        konteksSesuai: _snapshotCaraBayarSesuai,
      );
  bool get _modeLaundrySantriGratis =>
      Sesi.instance.modeLaundryTanpaHarga && _subtotal <= 0.01;

  bool get _bisaBayar => _modeLaundrySantriGratis
      ? (!_memproses && widget.keranjang.isNotEmpty)
      : KebijakanOfflinePembayaran.bolehBayar(
          sedangMemproses: _memproses,
          punyaPilihan: _caraBayarTerpilih != null,
          adaKeranjang: widget.keranjang.isNotEmpty,
          uangTunaiKurang: _uangTunaiKurang,
          konteksSesuai: _snapshotCaraBayarSesuai,
        );

  void _aturUangDiterima(double nilai) {
    setStateIfMounted(() {
      _uangDiterimaManual = true;
      _uangDiterimaController.text =
          nilai <= 0 ? '0' : nilai.toStringAsFixed(0);
    });
  }

  Future<void> _bukaDialogUangDiterima() async {
    final nilai = await showDialog<double>(
      context: context,
      builder: (_) => _DialogUangDiterima(
        nilaiAwal: _uangDiterima,
        total: _total,
      ),
    );
    if (nilai != null) _aturUangDiterima(nilai);
  }

  /// "Uang Diterima" default = total (spec §3.4) SELAMA kasir belum mengetik
  /// nilai sendiri -- begitu kasir mengubahnya manual, berhenti auto-ikut
  /// total (mis. saat menerima uang pas beda dari total, spt uang tunai fisik
  /// yang dibulatkan).
  void _sinkronkanUangDiterima() {
    if (!_metodeTunai) {
      _uangDiterimaManual = false;
    }
    if (_uangDiterimaManual) return;
    final teks = _total > 0 ? _total.toStringAsFixed(0) : '0';
    if (_uangDiterimaController.text != teks) {
      _uangDiterimaController.text = teks;
    }
  }

  void _ubahJumlah(ItemKeranjang item, int delta) {
    setStateIfMounted(() {
      item.jumlah += delta;
      if (item.jumlah <= 0) {
        widget.keranjang.remove(item);
      }
      _sinkronkanUangDiterima();
    });
    _siarkanKeranjang();
    _jadwalkanEvaluasiDiskon();
  }

  void _aturJumlahItem(ItemKeranjang item, int jumlah) {
    final jumlahBaru = jumlah < 1 ? 1 : jumlah;
    if (!widget.keranjang.contains(item) || item.jumlah == jumlahBaru) return;
    setStateIfMounted(() {
      item.jumlah = jumlahBaru;
      _sinkronkanUangDiterima();
    });
    _siarkanKeranjang();
    _jadwalkanEvaluasiDiskon();
  }

  /// Debounce 250ms (sama seperti pos-renderer.js) supaya tidak memanggil
  /// server di setiap ketukan stepper qty -- cukup sekali setelah kasir
  /// berhenti mengubah keranjang sesaat.
  void _jadwalkanEvaluasiDiskon() {
    _debounceDiskon?.cancel();
    _debounceDiskon = Timer(const Duration(milliseconds: 250), _evaluasiDiskon);
  }

  Future<void> _evaluasiDiskon() async {
    if (widget.keranjang.isEmpty) return;
    try {
      // SENGAJA tidak menyertakan `i.ekstra` di sini -- baris ekstra memang
      // belum dibuat diskon-eligible sendiri di fase ini (bukan oversight),
      // diskon tetap dievaluasi hanya thd produk dasar per baris.
      //
      // Baris dgn `promoManual == true` (gap-closure "Aktivasi Manual")
      // menyertakan `hanya_aturan_id` PER-ITEM (bukan diomit) supaya server
      // hanya mengevaluasi ulang rule yang sengaja dipilih kasir utk baris
      // itu -- max-potongan cap-nya tetap segar tiap recalc, sama seperti
      // baris auto-apply, sekaligus mencegah baris ini "lolos" kembali ke
      // mode auto-apply. Baris lain (promoManual == false) tetap dikirim
      // TANPA `hanya_aturan_id`, jadi satu batch call ini otomatis mendukung
      // keranjang campuran (sebagian manual, sebagian auto).
      final hasil = await ApiClient.instance.aksi('diskon_evaluasi', {
        // Wajib dikirim juga untuk akun admin/multi-toko. Tanpa ini server hanya
        // dapat menebak toko dari akun pedagang; pada kasir multi-toko evaluasi
        // gagal lalu keranjang tampak seolah tidak memperoleh diskon grup.
        'toko_id': Sesi.instance.tokoId,
        'id_member': _memberTerpilih?.id,
        if (_abaikanDiskonOtomatis) 'abaikan_diskon_otomatis': true,
        'items': widget.keranjang
            .map((i) => {
                  'id': i.produk.id,
                  'harga': i.hargaSatuanEfektif,
                  'jumlah': i.jumlah,
                  if (i.promoManual && i.promoManualAturanId != null)
                    'hanya_aturan_id': i.promoManualAturanId,
                })
            .toList(),
      });
      final items = (hasil['items'] as List?) ?? [];
      // Fase A: peta produkId->harga satuan grosir dari mesin server yang SAMA
      // dengan checkout. Aman diterapkan per produk.id (bukan per-indeks seperti
      // diskon) karena aturan grosir berlaku per PRODUK -- dua baris berproduk
      // sama memang harus berharga sama.
      final petaGrosir = (hasil['hargaGrosir'] as Map?)
              ?.map((k, v) => MapEntry('$k', (v as num).toDouble())) ??
          const <String, double>{};
      if (!mounted) return;
      setStateIfMounted(() {
        for (final baris in widget.keranjang) {
          baris.hargaGrosir = petaGrosir['${baris.produk.id}'];
        }
        // Dipetakan per-INDEKS (BUKAN per produk.id) -- respons server `items`
        // SEJAJAR urutan `items` yg dikirim di request (index i <-> keranjang[i]
        // krn dibangun dari `widget.keranjang.map(...)` di atas, urutan sama).
        // Wajib per-indeks krn 2 baris keranjang boleh punya produk.id SAMA
        // (kombinasi Produk Ekstra beda) sekaligus status manual/auto berbeda --
        // kalau dikunci id (`.where(id==produkId).first`), hasil satu baris bisa
        // salah menimpa baris lain yg id-nya kebetulan sama.
        for (var idx = 0;
            idx < items.length && idx < widget.keranjang.length;
            idx++) {
          final m = items[idx] as Map<String, dynamic>;
          final item = widget.keranjang[idx];
          if (item.diskonBebas) {
            final nilaiBaris = item.subtotal;
            final diskon = item.diskonBebasTipe == 'PERSEN'
                ? nilaiBaris * item.diskonBebasNilai.clamp(0, 100) / 100
                : item.diskonBebasNilai.clamp(0, nilaiBaris);
            item
              ..diskon = diskon.toDouble()
              ..cashback = 0
              ..aturanDiskonId = null;
            continue;
          }
          widget.keranjang[idx]
            ..diskon = (m['diskon'] as num?)?.toDouble() ?? 0
            ..cashback = (m['cashback'] as num?)?.toDouble() ?? 0
            ..aturanDiskonId = m['aturanDiskon'] as int?;
        }
        _sinkronkanUangDiterima();
      });
    } catch (e) {
      // Evaluasi diskon gagal (mis. offline) -- keranjang tetap bisa dibayar
      // tanpa diskon otomatis, bukan alasan memblokir transaksi.
      //
      // TAPI kegagalan ini TIDAK boleh senyap: server tetap menghitung ulang
      // promo saat menyimpan dan tidak memakai nilai kasir, jadi keranjang yang
      // tampak tanpa diskon bisa tercatat dengan diskon. Struk kertas lalu
      // menyebut angka lebih besar daripada yang tercatat, dan pelanggan
      // terlanjur membayar kelebihan (kasus nota AB22008202600004, 20-08-2026).
      // Kasir diberi tahu supaya sadar angka di layar belum tentu final.
      unawaited(CoreDb.instance.catatErrorLog(
        sumber: 'diskon-evaluasi',
        tingkat: 'WARN',
        pesan: 'Evaluasi diskon otomatis gagal; keranjang memakai harga penuh.',
        detail: '$e',
      ));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          duration: Duration(seconds: 4),
          backgroundColor: Colors.orange,
          content: Text('Diskon otomatis belum dapat diperiksa. Total di layar'
              ' memakai harga penuh dan masih bisa disesuaikan server.'),
        ));
      }
    }
    _siarkanKeranjang();
  }

  Future<void> _pilihMember() async {
    final terpilih = await showDialog<Anggota>(
      context: context,
      builder: (_) => const _DialogPilihMember(),
    );
    if (terpilih != null) {
      setStateIfMounted(() {
        _memberTerpilih = terpilih;
        _saldoMember = null;
      });
      unawaited(_muatCaraBayarUntukMember(terpilih.id));
      _siarkanKeranjang();
      _jadwalkanEvaluasiDiskon();
      try {
        final hasil = await ApiClient.instance
            .aksi('saldo_member', {'id_member': terpilih.id});
        if (mounted) {
          setStateIfMounted(
              () => _saldoMember = (hasil['data'] as num?)?.toDouble());
        }
      } catch (_) {
        // Saldo tak terambil (mis. offline) -- bukan alasan membatalkan pemilihan member.
      }
    }
  }

  void _hapusMember() {
    setStateIfMounted(() {
      _memberTerpilih = null;
      _saldoMember = null;
    });
    unawaited(_muatCaraBayarUntukMember(null));
    _siarkanKeranjang();
    _jadwalkanEvaluasiDiskon();
  }

  /// Buka picker "Promo Manual" (gap-closure "Aktivasi Manual", Fase 2
  /// Stretch) -- padanan `_pilihMember` di atas, tapi sumber daftarnya aksi
  /// `diskon_manual_list` (HANYA rule `aktivasiManual=true` yg eligible utk
  /// minimal satu item keranjang saat ini, lihat kontrak server di JavaDoc
  /// modul ini). Batal (tutup sheet tanpa pilih) -- tidak mengubah apa pun.
  Future<void> _bukaPickerPromoManual([ItemKeranjang? itemPilihan]) async {
    if (widget.keranjang.isEmpty) return;
    final target = itemPilihan ??
        await showModalBottomSheet<ItemKeranjang>(
          context: context,
          isScrollControlled: true,
          builder: (_) => _SheetPilihItemPromoManual(
              daftar: List<ItemKeranjang>.of(widget.keranjang)),
        );
    if (target == null || !mounted) return;
    List<Map<String, dynamic>> daftar;
    try {
      final hasil = await ApiClient.instance.aksi('diskon_manual_list', {
        'toko_id': Sesi.instance.tokoId,
        'id_member': _memberTerpilih?.id,
        'items': [
          {
            'id': target.produk.id,
            'harga': target.hargaSatuanEfektif,
            'jumlah': target.jumlah,
          }
        ],
      });
      daftar = ((hasil['promo'] as List?) ?? []).cast<Map<String, dynamic>>();
    } catch (_) {
      // Diskon bebas tetap tersedia saat daftar master promo tidak dapat
      // dimuat, termasuk ketika kasir sedang offline.
      daftar = <Map<String, dynamic>>[];
    }
    if (!mounted) return;
    final dipilih = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _SheetPilihPromoManual(daftar: daftar, namaItem: target.produk.nama),
    );
    if (dipilih == null) return;
    if (dipilih['diskonBebas'] == true) {
      await _terapkanDiskonBebas(target);
    } else {
      await _terapkanPromoManual(target, dipilih);
    }
  }

  Future<void> _terapkanDiskonBebas(ItemKeranjang target) async {
    var tipe = target.diskonBebas ? target.diskonBebasTipe : 'NOMINAL';
    final controller = TextEditingController(
        text: target.diskonBebas && target.diskonBebasNilai > 0
            ? target.diskonBebasNilai.toStringAsFixed(0)
            : '');
    String? pesan;
    final hasil = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Diskon Bebas - ${target.produk.nama}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: tipe,
                  decoration: const InputDecoration(
                      labelText: 'Jenis diskon', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(
                        value: 'NOMINAL', child: Text('Nominal (Rp)')),
                    DropdownMenuItem(
                        value: 'PERSEN', child: Text('Persentase (%)')),
                  ],
                  onChanged: (v) => setDialogState(() {
                    tipe = v ?? 'NOMINAL';
                    pesan = null;
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: tipe == 'PERSEN'
                        ? 'Persentase diskon'
                        : 'Nominal diskon',
                    suffixText: tipe == 'PERSEN' ? '%' : 'Rp',
                    helperText:
                        'Maksimal nilai item ${_formatRupiah.format(target.subtotal)}.',
                    errorText: pesan,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Batal')),
            FilledButton(
              onPressed: () {
                final nilai = double.tryParse(
                    controller.text.replaceAll(',', '.').trim());
                final tidakValid = nilai == null ||
                    nilai < 0 ||
                    (tipe == 'PERSEN' && nilai > 100) ||
                    (tipe == 'NOMINAL' && nilai > target.subtotal);
                if (tidakValid) {
                  setDialogState(() => pesan = tipe == 'PERSEN'
                      ? 'Persentase harus antara 0 sampai 100.'
                      : 'Nominal tidak boleh melebihi nilai item.');
                  return;
                }
                Navigator.pop(dialogContext, {'tipe': tipe, 'nilai': nilai});
              },
              child: const Text('Terapkan'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (hasil == null || !mounted) return;
    final nilai = (hasil['nilai'] as num).toDouble();
    final jenis = '${hasil['tipe']}';
    setStateIfMounted(() {
      target
        ..diskonBebas = true
        ..diskonBebasTipe = jenis
        ..diskonBebasNilai = nilai
        ..diskon = jenis == 'PERSEN'
            ? target.subtotal * nilai / 100
            : nilai.clamp(0, target.subtotal).toDouble()
        ..cashback = 0
        ..aturanDiskonId = null
        ..promoManual = false
        ..promoManualAturanId = null;
      _sinkronkanUangDiterima();
    });
    _siarkanKeranjang();
  }

  /// Terapkan satu aturan hanya pada satu baris barang. Server tetap menjadi
  /// sumber kebenaran untuk eligibilitas dan nominal diskon/cashback.
  Future<void> _terapkanPromoManual(
      ItemKeranjang target, Map<String, dynamic> promo) async {
    final aturanId = promo['id'] as int;
    try {
      final hasil = await ApiClient.instance.aksi('diskon_evaluasi', {
        'toko_id': Sesi.instance.tokoId,
        'id_member': _memberTerpilih?.id,
        'items': [
          {
            'id': target.produk.id,
            'harga': target.hargaSatuanEfektif,
            'jumlah': target.jumlah,
            'hanya_aturan_id': aturanId,
          }
        ],
      });
      final items = (hasil['items'] as List?) ?? [];
      if (!mounted) return;
      final m = items.isEmpty ? null : items.first as Map<String, dynamic>;
      final aturanDiskon = m?['aturanDiskon'] as int?;
      final cocok = aturanDiskon != null;
      setStateIfMounted(() {
        target
          ..diskon = (m?['diskon'] as num?)?.toDouble() ?? 0
          ..cashback = (m?['cashback'] as num?)?.toDouble() ?? 0
          ..aturanDiskonId = aturanDiskon
          ..promoManual = cocok
          ..promoManualAturanId = cocok ? aturanId : null
          ..diskonBebas = false
          ..diskonBebasNilai = 0;
        if (cocok) _metadataPromoManual[aturanId] = promo;
        _sinkronkanUangDiterima();
      });
      _siarkanKeranjang();
      if (!mounted) return;
      if (!cocok) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Promo "${promo['namaAturan'] ?? ''}" tidak berlaku untuk ${target.produk.nama}.')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal menerapkan promo: $e')));
    }
  }

  void _hapusPromoManualItem(ItemKeranjang item) {
    setStateIfMounted(() {
      item
        ..promoManual = false
        ..promoManualAturanId = null
        ..diskonBebas = false
        ..diskonBebasNilai = 0;
    });
    _jadwalkanEvaluasiDiskon();
  }

  /// Lepas semua promo manual; setiap baris kembali ke evaluasi otomatis.
  void _hapusPromoManual() {
    setStateIfMounted(() {
      for (final i in widget.keranjang) {
        if (i.promoManual || i.diskonBebas) {
          i.promoManual = false;
          i.promoManualAturanId = null;
          i.diskonBebas = false;
          i.diskonBebasNilai = 0;
        }
      }
      _metadataPromoManual.clear();
    });
    _jadwalkanEvaluasiDiskon();
  }

  bool get _saldoAkanDipotong => _nominalDepositTerpakai() > 0.0001;

  bool get _pinWajibUntukMetodeTerpilih {
    final member = _memberTerpilih;
    if (member == null) return false;
    if (_splitAktif) {
      final aktif = _splitBayar
          .where((slot) => slot.nominal > 0)
          .map((slot) => slot.caraBayar)
          .toList();
      if (pembayaranMemerlukanPin(aktif)) return true;
      // Server (BiometricApi.validateRequiredPosVerification) mewajibkan PIN untuk
      // SEMUA pembelian member ketika Jenis/Tipe Member ber-wajibPin, tanpa melihat
      // apakah metode memotong saldo. Sebelumnya klien hanya meminta PIN bila metode
      // memotong saldo/menjadi hutang, sehingga transaksi tunai lolos di layar kasir
      // TANPA PIN lalu DITOLAK server dan menggantung sebagai transaksi pending.
      return member.wajibPin;
    }
    final cara = _caraBayarTerpilih;
    if (cara == null) return false;
    if (pembayaranMemerlukanPin([cara])) return true;
    return member.wajibPin;
  }

  /// Batas nominal belanja otomatis bila kasir memilih Mode Transaksi Santri:
  /// - `JAJAN_HARIAN` -> Rp 20.000
  /// - `DELIVERY` -> Rp 100.000
  /// - `KEBUTUHAN` -> Rp 250.000
  /// - `PRE_ORDER` -> 0 (Tidak dibatasi)
  /// - `NORMAL` -> 0 (Mengikuti pengaturan Tipe Member)
  double get _batasModeTransaksiSantri {
    switch (_jenisKonsumsi) {
      case 'JAJAN_HARIAN':
        return 20000;
      case 'DELIVERY':
        return 100000;
      case 'KEBUTUHAN':
        return 250000;
      default:
        return 0;
    }
  }

  String _ringkasanModeTransaksi(String kode) {
    switch (kode) {
      case 'JAJAN_HARIAN':
        return 'Jajan Harian • Maks. Rp 20.000';
      case 'DELIVERY':
        return 'Delivery • Maks. Rp 100.000';
      case 'KEBUTUHAN':
        return 'Kebutuhan • Maks. Rp 250.000';
      case 'PRE_ORDER':
        return 'Pre-Order • Tidak Dibatasi';
      case 'MANAGER_MEAL':
        return 'Manager Meal • Maks. Rp 20.000';
      case 'CREW_MEAL':
        return 'Crew Meal • Diskon 10%';
      case 'NORMAL':
      default:
        return 'Penjualan Normal';
    }
  }

  bool get _modeTransaksiWajibMember =>
      _jenisKonsumsi == 'JAJAN_HARIAN' ||
      _jenisKonsumsi == 'DELIVERY' ||
      _jenisKonsumsi == 'KEBUTUHAN' ||
      _jenisKonsumsi == 'MANAGER_MEAL' ||
      _jenisKonsumsi == 'CREW_MEAL';

  bool get _memberMemilikiLimitTransaksi {
    if (_jenisKonsumsi == 'PRE_ORDER') return false;
    if (_batasModeTransaksiSantri > 0) return true;
    final member = _memberTerpilih;
    return member != null &&
        (member.maksimalTransaksiHarian > 0 ||
            member.maksimalTransaksiMingguan > 0 ||
            member.maksimalTransaksiBulanan > 0);
  }

  bool get _biometrikWajibUntukSaldo {
    final member = _memberTerpilih;
    return member != null &&
        _saldoAkanDipotong &&
        (member.wajibBiometricWajah || member.wajibBiometricFingerprint);
  }

  bool get _hutangAkanDipakai {
    if (_caraBayarTerpilih?.masukSebagaiHutang == true) return true;
    if (_splitAktif) {
      return _splitBayar
          .any((s) => s.caraBayar.masukSebagaiHutang && s.nominal > 0);
    }
    return false;
  }

  bool _metodeTunaiManual(CaraBayar caraBayar) {
    final nama = caraBayar.nama.toLowerCase();
    return caraBayar.manual &&
        !caraBayar.memotongDepositEfektif &&
        !caraBayar.wajibPin &&
        !caraBayar.wajibPilihMember &&
        !caraBayar.masukSebagaiHutang &&
        (nama.contains('tunai') || nama == 'cash' || nama == 'kas');
  }

  bool _metodeWajibOnline(CaraBayar caraBayar) {
    if (_metodeTunaiManual(caraBayar)) return false;
    final nama = caraBayar.nama.toLowerCase();
    return !caraBayar.manual ||
        caraBayar.memotongDepositEfektif ||
        caraBayar.wajibPin ||
        caraBayar.wajibPilihMember ||
        caraBayar.masukSebagaiHutang ||
        nama.contains('voucher') ||
        nama.contains('saldo') ||
        nama.contains('deposit') ||
        nama.contains('tabungan') ||
        nama.contains('qris') ||
        nama.contains('transfer') ||
        nama.contains('debit') ||
        nama.contains('kredit') ||
        nama.contains('edc') ||
        caraBayar.online ||
        caraBayar.onlineBmt ||
        nama.contains('bmt') ||
        nama.contains('online') ||
        nama.contains('virtual account') ||
        nama.contains('va ');
  }

  /// Menampilkan dialog tunggu pembayaran untuk metode Online BMT / QRIS pada Kasir POS.
  /// Memanggil aksi `checkBayar` ke backend AIS untuk membangkitkan Nomor Tagihan BMT (`BMT...`)
  /// dan memantau status pelunasan setiap 2,5 detik. Mengembalikan ID `KodePembayaranOnline`
  /// bila pembayaran diterima, atau `null` bila kasir membatalkan.
  Future<int?> _tungguPembayaranOnlineBmt({
    required String kodeUnik,
    required CaraBayar caraBayar,
    required double nominal,
  }) async {
    Timer? pollTimer;
    bool dialogAktif = true;
    String nomorTagihan = 'Sedang membuat nomor tagihan...';
    String statusPesan = 'Menunggu konfirmasi pembayaran BMT...';
    int? kodePembayaranOnlineId;
    bool cekStatusBerjalan = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            Future<void> cekStatus() async {
              if (!dialogAktif ||
                  kodePembayaranOnlineId != null ||
                  cekStatusBerjalan) {
                return;
              }
              cekStatusBerjalan = true;
              try {
                final res = await ApiClient.instance.aksi('checkBayar', {
                  'kodeUnik': kodeUnik,
                  'idToko': Sesi.instance.tokoId ?? 0,
                  'caraBayar': caraBayar.id,
                  'id_member': _memberTerpilih?.id ?? 0,
                  'nominal': nominal,
                });
                if (!dialogAktif) return;
                final nt = '${res['nomorTagihan'] ?? ''}'.trim();
                if (nt.isNotEmpty && nt != nomorTagihan) {
                  setModalState(() {
                    nomorTagihan = nt;
                  });
                }
                final statusAsli = '${res['statusAsli'] ?? res['status'] ?? ''}';
                if (res['status'] == 'success' || statusAsli == '00') {
                  pollTimer?.cancel();
                  kodePembayaranOnlineId =
                      (res['data'] as num?)?.toInt() ?? 0;
                  setModalState(() {
                    statusPesan = 'Pembayaran BMT diterima! Menyimpan transaksi...';
                  });
                  await Future<void>.delayed(const Duration(milliseconds: 500));
                  if (dialogAktif && ctx.mounted) {
                    dialogAktif = false;
                    Navigator.of(ctx).pop();
                  }
                } else if (statusAsli == '02') {
                  pollTimer?.cancel();
                  setModalState(() {
                    statusPesan = 'Kode pembayaran sudah digunakan pada transaksi lain.';
                  });
                }
              } catch (err) {
                if (err is ApiException) {
                  final raw = err.info.teknis;
                  final match = RegExp(r'(BMT[0-9A-Za-z]+)').firstMatch(raw);
                  if (match != null && dialogAktif) {
                    final kandidat = match.group(1)!;
                    if (kandidat != nomorTagihan) {
                      setModalState(() {
                        nomorTagihan = kandidat;
                      });
                    }
                  }
                }
              } finally {
                cekStatusBerjalan = false;
              }
            }

            if (pollTimer == null) {
              Future<void>.microtask(cekStatus);
              pollTimer = Timer.periodic(
                const Duration(milliseconds: 2500),
                (_) => cekStatus(),
              );
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Row(
                children: [
                  const Icon(Icons.account_balance_wallet,
                      color: Color(0xFF1D4ED8)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Pembayaran ${caraBayar.nama}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'NOMOR TAGIHAN / INVOICE BMT',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1D4ED8),
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            nomorTagihan,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF1E3A8A),
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                  ClipboardData(text: nomorTagihan));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content:
                                      Text('Nomor Tagihan BMT berhasil disalin'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy, size: 15),
                            label: const Text('Salin Nomor Tagihan'),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Masukkan Nomor Tagihan di atas pada aplikasi BMT Mobile atau Teller BMT',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Total Tagihan: ${_formatRupiah.format(nominal)}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (kodePembayaranOnlineId == null)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          const Icon(Icons.check_circle,
                              color: Color(0xFF16A34A), size: 18),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            statusPesan,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: kodePembayaranOnlineId != null
                                  ? const Color(0xFF16A34A)
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    dialogAktif = false;
                    pollTimer?.cancel();
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Batal'),
                ),
              ],
            );
          },
        );
      },
    );

    pollTimer?.cancel();
    dialogAktif = false;
    return kodePembayaranOnlineId;
  }

  bool get _pembayaranWajibOnline {
    if (_memberMemilikiLimitTransaksi) return true;
    if (_splitAktif) {
      return _splitBayar.any(
          (slot) => slot.nominal > 0 && _metodeWajibOnline(slot.caraBayar));
    }
    final cara = _caraBayarTerpilih;
    return cara != null && _metodeWajibOnline(cara);
  }

  bool get _verifikasiMemberWajibServer {
    final member = _memberTerpilih;
    return member != null &&
        (_saldoAkanDipotong ||
            _pinWajibUntukMetodeTerpilih ||
            _hutangAkanDipakai);
  }

  Future<bool> _pastikanJaringanOnlineSebelumBayar() async {
    if (!_pembayaranWajibOnline) return true;
    var hasil = await StatusJaringan.instance.periksaSekarang();
    if (hasil.online) return true;

    // Jika status tidakStabil (misalnya latensi sebelumnya agak tinggi tapi server
    // terbukti merespons), lakukan konfirmasi cepat (probe paksa). Jika server tetap
    // merespons (online maupun tidakStabil) dan bukan offline, izinkan transaksi lanjut.
    if (hasil.status == StatusJaringanPos.tidakStabil) {
      hasil = await StatusJaringan.instance.periksaSekarang(paksa: true);
      if (hasil.bisaTransaksiOnline) {
        return true;
      }
    }

    await CoreDb.instance.catatErrorLog(
      sumber: 'checkout-jaringan-preflight',
      tingkat: 'WARN',
      pesan: 'Pembayaran online/non-tunai dihentikan sebelum transaksi dibuat.',
      detail: 'status=${hasil.status.name}; pesan=${hasil.pesan ?? ''}; '
          'metode=${_namaMetodeWajibMember()}',
    );
    if (!mounted) return false;
    await tampilkanKesalahan(
      context,
      AppErrorInfo(
        judul: 'Jaringan belum online',
        pesan: 'Metode pembayaran ini perlu konfirmasi server sebelum '
            'transaksi dibuat. Keranjang tetap utuh dan belum masuk antrean '
            'sinkron.',
        solusi: const [
          'Pastikan indikator jaringan POS sudah Online, lalu tekan Bayar satu kali.',
          'Gunakan metode Tunai hanya jika pembayaran fisik sudah benar-benar diterima.',
          'Jangan membuat nota pengganti untuk pembayaran saldo, voucher, transfer, atau QRIS yang belum terkonfirmasi server.',
        ],
        teknis: 'Status jaringan: ${hasil.status.name}\n'
            'Pesan: ${hasil.pesan ?? '-'}',
        kodeReferensi:
            'NET-${DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase()}',
      ),
    );
    return false;
  }

  Future<int?> _verifikasiBiometrik(PosBiometricCaptureBridge bridge,
      String modality, String kodeUnik) async {
    if (modality.toUpperCase() == 'FINGERPRINT') {
      try {
        final capability = await bridge.capabilities();
        final serverCap = await ApiClient.instance.aksi('biometrik_kemampuan');
        final readiness = PosBiometricReadiness(
          device: capability,
          server: serverCap,
        );
        // Bila scanner USB SDK lokal tidak aktif tetapi mode Mesin Absensi
        // Fingerprint (MAGIC / Attendance Sync) siap, gunakan alur tunggu scan mesin!
        if (!readiness.sdkVerificationReady('FINGERPRINT') &&
            readiness.fingerprintLogModeReady) {
          if (!mounted) return null;
          return DialogValidasiMesinFingerprint.tampilkan(
            context,
            memberId: _memberTerpilih!.id,
            namaMember: _memberTerpilih!.nama,
            kodeUnik: kodeUnik,
          );
        }
      } catch (_) {}
    }
    try {
      final sample = await bridge.capture(modality);
      final hasil =
          await ApiClient.instance.aksi('verifikasi_biometrik_member', {
        'memberId': _memberTerpilih!.id,
        'modality': sample.modality,
        'probe_base64': sample.templateBase64,
        'template_format': sample.templateFormat,
        'provider': sample.provider,
        'liveness_score': sample.livenessScore,
        'captured_at_epoch': DateTime.now().millisecondsSinceEpoch,
        'reference_type': 'POS_PURCHASE',
        'reference_id': kodeUnik,
        'clientMutationId':
            'pos-bio-$kodeUnik-${sample.modality.toLowerCase()}',
      });
      final ok = hasil['ok'] == true;
      final eventId = (hasil['biometricEventId'] as num?)?.toInt();
      if (!ok || eventId == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content:
                  Text('${hasil['message'] ?? 'Biometrik tidak cocok.'}')));
        }
        return null;
      }
      return eventId;
    } catch (e) {
      if (mounted) snackbarGalat(context, e);
      return null;
    }
  }

  Future<int?> _verifikasiPin(String kodeUnik) async {
    if (!mounted) return null;
    // Member diwajibkan PIN tetapi PIN-nya belum pernah diatur: kasir perlu tahu
    // bahwa PIN master siswa/pegawai masih dapat dipakai, atau admin harus
    // mengatur PIN lewat Pelanggan > Kelola PIN. Tanpa petunjuk ini kasir hanya
    // melihat "PIN salah" berulang tanpa tahu harus berbuat apa.
    final member = _memberTerpilih;
    if (member != null && member.wajibPin && !member.pinSudahDiatur) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'PIN member belum diatur. Gunakan PIN siswa/pegawai, atau minta '
              'admin mengatur PIN di Pelanggan > Kelola PIN.'),
          duration: Duration(seconds: 6),
        ),
      );
    }
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => const _DialogMasukkanPin(),
    );
    if (pin == null || pin.isEmpty) return null;
    try {
      final hasil = await ApiClient.instance.aksi('verifikasi_pin', {
        'memberId': _memberTerpilih!.id,
        'pin': pin,
        'captured_at_epoch': DateTime.now().millisecondsSinceEpoch,
        'reference_type': 'POS_PURCHASE',
        'reference_id': kodeUnik,
        'clientMutationId': 'pos-pin-$kodeUnik',
      });
      final ok = hasil['ok'] == true;
      if (!ok && mounted) {
        final pesan = '${hasil['message'] ?? ''}'.trim();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(pesan.isEmpty ? 'PIN salah.' : pesan)),
        );
      }
      if (!ok) return null;
      return (hasil['pinVerificationEventId'] as num?)?.toInt();
    } catch (e) {
      if (mounted) snackbarGalat(context, e);
      return null;
    }
  }

  /// Mengembalikan event biometrik yang harus ikut payload checkout. Null
  /// berarti verifikasi dibatalkan/gagal dan pembayaran tidak boleh lanjut.
  Future<Map<String, int>?> _verifikasiMemberJikaPerlu(String kodeUnik) async {
    final member = _memberTerpilih;
    if (member == null) return <String, int>{};
    if (!_biometrikWajibUntukSaldo && !_pinWajibUntukMetodeTerpilih) {
      return <String, int>{};
    }
    final bridge = PosBiometricCaptureBridge();
    final Map<String, dynamic> capability;
    final Map<String, dynamic> serverCapability;
    try {
      capability = await bridge.capabilities();
      serverCapability = await ApiClient.instance.aksi('biometrik_kemampuan');
    } catch (error) {
      if (mounted) snackbarGalat(context, error);
      return null;
    }
    final readiness = PosBiometricReadiness(
      device: capability,
      server: serverCapability,
    );
    if (!mounted) return null;

    final fpSiap = readiness.verificationReady('FINGERPRINT');
    final faceSiap = readiness.verificationReady('FACE');
    final bolehPilihPin =
        _pinWajibUntukMetodeTerpilih || member.wajibPin || member.pinSudahDiatur;
    final opsiTersedia = <String>[
      if (fpSiap && (member.wajibBiometricFingerprint || _pinWajibUntukMetodeTerpilih))
        'FINGERPRINT',
      if (faceSiap && (member.wajibBiometricWajah || _pinWajibUntukMetodeTerpilih))
        'FACE',
      if (bolehPilihPin) 'PIN',
    ];

    if (opsiTersedia.isEmpty) {
      final kurang = <String>[
        if (member.wajibBiometricWajah && !faceSiap)
          readiness.reason('FACE', enrollment: false),
        if (member.wajibBiometricFingerprint && !fpSiap)
          readiness.reason('FINGERPRINT', enrollment: false),
      ];
      if (mounted && kurang.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Perangkat biometrik belum siap'),
            content: Text(
                'Pembayaran dihentikan karena verifikasi wajib belum siap:\n\n'
                '• ${kurang.join('\n• ')}\n\n'
                'Atur PIN member sebagai alternatif atau lengkapi perangkat/konfigurasi server.'),
            actions: [
              FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Mengerti')),
            ],
          ),
        );
      }
      return null;
    }

    String? pilihan;
    if (opsiTersedia.length == 1) {
      pilihan = opsiTersedia.single;
    } else {
      pilihan = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Pilih Verifikasi Pembayaran'),
          children: [
            if (opsiTersedia.contains('FINGERPRINT'))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'FINGERPRINT'),
                child: ListTile(
                  leading: const Icon(Icons.fingerprint),
                  title: const Text('Sidik jari (Fingerprint)'),
                  subtitle: Text(readiness.sdkVerificationReady('FINGERPRINT')
                      ? 'Verifikasi melalui scanner USB'
                      : 'Scan jari pada mesin fingerprint kasir'),
                ),
              ),
            if (opsiTersedia.contains('FACE'))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'FACE'),
                child: const ListTile(
                  leading: Icon(Icons.face),
                  title: Text('Pengenalan wajah'),
                  subtitle: Text('Memerlukan pemeriksaan liveness'),
                ),
              ),
            if (opsiTersedia.contains('PIN'))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'PIN'),
                child: const ListTile(
                  leading: Icon(Icons.pin),
                  title: Text('PIN member'),
                  subtitle: Text('Masukkan 6-8 angka PIN transaksi member'),
                ),
              ),
          ],
        ),
      );
    }
    if (pilihan == null) return null;
    final bukti = <String, int>{};
    if (pilihan == 'PIN') {
      final pinEventId = await _verifikasiPin(kodeUnik);
      if (pinEventId == null) return null;
      bukti['pin_verification_event_id'] = pinEventId;
      return bukti;
    }
    final id = await _verifikasiBiometrik(bridge, pilihan, kodeUnik);
    if (id == null) return null;
    bukti[pilihan == 'FACE'
        ? 'biometric_face_event_id'
        : 'biometric_fingerprint_event_id'] = id;
    return bukti;
  }

  Future<String> _buatKodeUnik() async {
    final kodeDraft = widget.draftKodeSumber?.trim();
    if (widget.draftIdSumber != null &&
        kodeDraft != null &&
        kodeDraft.isNotEmpty) {
      return kodeDraft;
    }
    return PengaturanNomorStruk.instance.buatNomor();
  }

  String _formatWaktuServer(DateTime d) {
    String pad(int x) => x.toString().padLeft(2, '0');
    return '${pad(d.day)}-${pad(d.month)}-${d.year} ${pad(d.hour)}:${pad(d.minute)}:${pad(d.second)}';
  }

  /// Kontrol "Tagihkan ke Kamar" -- hanya dirakit pada varian MitraInap
  /// (lihat pemakaian di build). Memilih tamu butuh koneksi (lookup server);
  /// transaksi offline tetap sah asal tamu sudah dipilih saat online, karena
  /// payload dibawa outbox apa adanya.
  Widget _pemilihRoomCharge() {
    final stay = _roomChargeStay;
    return InkWell(
      onTap: _memproses ? null : _pilihRoomCharge,
      borderRadius: BorderRadius.circular(10),
      child: InputDecorator(
        decoration: const InputDecoration(
            labelText: 'Tagihkan ke Kamar (folio tamu)',
            border: _radiusInput,
            isDense: true),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                  stay == null
                      ? 'Tidak (bayar langsung)'
                      : '${stay['tamu_nama'] ?? '-'} — Kamar ${stay['kamar_nomor'] ?? '-'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            if (stay != null)
              InkWell(
                onTap: () => setStateIfMounted(() => _roomChargeStay = null),
                child: const Icon(Icons.clear, size: 18),
              )
            else
              const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }

  Future<void> _pilihRoomCharge() async {
    List<Map<String, dynamic>> daftarStay;
    try {
      final res = await ApiClient.instance.aksi('hotel_room_charge_lookup', {});
      if (res['status'] != '00' && res['status'] != 'success') {
        throw Exception(res['description'] ?? 'Gagal memuat tamu in-house.');
      }
      daftarStay = ((res['stay'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('Butuh koneksi server untuk memuat tamu in-house: $e')));
      return;
    }
    if (!mounted) return;
    if (daftarStay.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Tidak ada tamu in-house. Check-in dilakukan dari menu Check-in / Check-out.')));
      return;
    }
    final pilihan = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (c) {
        var filter = '';
        return StatefulBuilder(builder: (c2, setD) {
          final tersaring = daftarStay.where((s) {
            if (filter.isEmpty) return true;
            final teks =
                '${s['tamu_nama'] ?? ''} ${s['kamar_nomor'] ?? ''} ${s['properti_nama'] ?? ''}'
                    .toLowerCase();
            return teks.contains(filter);
          }).toList();
          return AlertDialog(
            title: const Text('Tagihkan ke Kamar'),
            content: SizedBox(
              width: 420,
              height: 380,
              child: Column(children: [
                AppSearchField(
                  hintText: 'Cari nama tamu / nomor kamar',
                  autofocus: true,
                  debounce: Duration.zero,
                  onChanged: (v) => setD(() => filter = v.trim().toLowerCase()),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: tersaring.isEmpty
                      ? const Center(child: Text('Tidak ada yang cocok.'))
                      : ListView.builder(
                          itemCount: tersaring.length,
                          itemBuilder: (context, i) {
                            final s = tersaring[i];
                            return ListTile(
                              dense: true,
                              leading: const Icon(Icons.hotel_outlined),
                              title: Text(
                                  '${s['tamu_nama'] ?? '-'} — Kamar ${s['kamar_nomor'] ?? '-'}'),
                              subtitle: Text('${s['properti_nama'] ?? ''}'),
                              onTap: () => Navigator.of(c2).pop(s),
                            );
                          },
                        ),
                ),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(c2).pop(),
                  child: const Text('Batal')),
            ],
          );
        });
      },
    );
    if (pilihan == null) return;
    setStateIfMounted(() => _roomChargeStay = pilihan);
  }

  Map<String, dynamic> _buatPayload(
    String kodeUnik,
    DateTime waktu, {
    bool sertakanStatusPelayanan = false,
  }) {
    final pembayaranSplit =
        _splitAktif ? _pembayaranPayload() : const <Map<String, dynamic>>[];
    final pembayaranUtama =
        pembayaranSplit.isNotEmpty ? pembayaranSplit.first['nominal'] : null;
    return {
      'kodeUnik': kodeUnik,
      'clientTrxId': kodeUnik,
      'idToko': Sesi.instance.tokoId,
      'tokoId': Sesi.instance.tokoId,
      'kasir': Sesi.instance.userId,
      'waktu': _formatWaktuServer(waktu),
      'caraBayar': _caraBayarTerpilih!.id,
      'caraBayarNama': _caraBayarTerpilih!.nama,
      if (_splitAktif) ...{
        'caraBayarNominal': pembayaranUtama,
        'nominalCaraBayar': pembayaranUtama,
        'caraBayarUtamaNominal': pembayaranUtama,
        'caraBayarTambahan': _splitBayar
            .skip(1)
            .map((s) => {
                  'caraBayar': s.caraBayar.id,
                  'caraBayarId': s.caraBayar.id,
                  'nama': s.caraBayar.nama,
                  'namaCaraBayar': s.caraBayar.nama,
                  'metode': s.caraBayar.nama,
                  'metodePembayaran': s.caraBayar.nama,
                  'nominal': s.nominal,
                  'jumlah': s.nominal,
                })
            .toList(),
        'pembayaran': pembayaranSplit,
        'rincianPembayaran': pembayaranSplit,
        'metodePembayaranList': pembayaranSplit,
        'splitPembayaran': pembayaranSplit,
        'multiPembayaran': pembayaranSplit,
      },
      'total': _total,
      'pajak': _pajak,
      'diskon_faktur_tipe': _tipeDiskonFaktur,
      'diskon_faktur_nilai': _nilaiDiskonFaktur,
      if (_abaikanDiskonOtomatis) 'abaikan_diskon_otomatis': true,
      'id_member': _memberTerpilih?.id,
      'nama_member': _memberTerpilih?.nama,
      'nama_mesin': IdentitasMesin.instance.namaMesin,
      'id_perangkat': IdentitasMesin.instance.idMesin,
      'nomor_antrian': _nomorAntrianPercobaan,
      'keterangan': _catatanPesananController.text.trim(),
      'jenis_konsumsi': _jenisKonsumsi,
      'mode_transaksi': _jenisKonsumsi,
      'jenis_penjualan': widget.jenisPenjualan,
      if (_roomChargeStay != null) ...{
        'hotel_menginap_id': _roomChargeStay!['id'],
        'hotel_properti_id': _roomChargeStay!['properti_id'],
      },
      if (_buatTiketDapur) 'hotel_tiket_dapur': true,
      if (widget.draftIdSumber != null) ...{
        // `id` adalah nama kanonis yang dibaca endpoint draft_bayar. Alias
        // di bawah tetap dikirim untuk kompatibilitas server/klien lama.
        // Tanpa field kanonis ini, menahan ulang keranjang hasil resume
        // dianggap sebagai draft baru dan menimbulkan transaksi ganda.
        'id': widget.draftIdSumber,
        'draftPembelianAnggotaKoperasi': widget.draftIdSumber,
        'draftPembelianAnggotaKoperasiId': widget.draftIdSumber,
        'idDraftPembelianAnggotaKoperasi': widget.draftIdSumber,
        'draft_pembelian_anggota_koperasi': widget.draftIdSumber,
        'draft_pembelian_anggota_koperasi_id': widget.draftIdSumber,
        'id_draft_pembelian_anggota_koperasi': widget.draftIdSumber,
        'draftPembelianId': widget.draftIdSumber,
        'draft_pembelian_id': widget.draftIdSumber,
        'draftId': widget.draftIdSumber,
        'draft_id': widget.draftIdSumber,
        'idDraft': widget.draftIdSumber,
      },
      if (widget.draftKodeSumber != null &&
          widget.draftKodeSumber!.trim().isNotEmpty) ...{
        'kodeDraft': widget.draftKodeSumber!.trim(),
        'draftKode': widget.draftKodeSumber!.trim(),
        'kodeDraftPembelianAnggotaKoperasi': widget.draftKodeSumber!.trim(),
        'kode_draft_pembelian_anggota_koperasi': widget.draftKodeSumber!.trim(),
      },
      if (sertakanStatusPelayanan) ...{
        'terlayani': _langsungTerlayani,
        'langsungTerlayani': _langsungTerlayani,
        'statusTerlayani': _langsungTerlayani,
        'langsungDilayani': _langsungTerlayani,
        'sudahTerlayani': _langsungTerlayani,
        'dilayani': _langsungTerlayani,
        'statusPelayanan': _langsungTerlayani ? 'TERLAYANI' : 'MENUNGGU',
      },
      'transaksi': widget.keranjang
          .map((i) => {
                'id': i.produk.id,
                'kode': i.produk.kode,
                'nama': i.produk.nama,
                'harga': i.hargaSatuanEfektif,
                'jumlah': i.jumlah,
                // Fase B: server menghitung ulang jumlah dari qty_input x
                // faktor miliknya -- kiriman ini pratinjau + snapshot.
                if (i.satuanJualKonsisten) ...{
                  'satuan_jual_id': i.satuanJualId,
                  'qty_input': i.qtyInput,
                },
                'diskon': i.diskon,
                'aturanDiskon': i.aturanDiskonId,
                'promo_manual': i.promoManual,
                'diskon_bebas': i.diskonBebas,
                if (i.diskonBebas) ...{
                  'diskon_bebas_tipe': i.diskonBebasTipe,
                  'diskon_bebas_nilai': i.diskonBebasNilai,
                },
                'cashback': i.cashback,
                // Purely ADDITIVE (gap-closure "Produk Ekstra") -- selalu
                // disertakan sbg array, kosong utk mayoritas baris tanpa
                // add-on (lihat JavaDoc [ItemEkstra] di models.dart).
                'ekstra': i.ekstra
                    .map((e) => {
                          'id': e.id,
                          'kode': e.kode,
                          'nama': e.nama,
                          'harga': e.harga,
                          'jumlah': e.jumlah,
                        })
                    .toList(),
              })
          .toList(),
    };
  }

  /// "Tahan" -- simpan keranjang sbg draft belum lunas (aksi `draft_bayar`,
  /// bentuk payload SAMA dgn `bayar`) lalu kosongkan keranjang. BEDA dari
  /// Bayar: TIDAK offline-first (draft yg gagal tersimpan krn offline lebih
  /// baik gagal jelas drpd diam-diam antre lokal tanpa ada layar Pesanan
  /// utk memuatnya kembali).
  Future<String?> _pilihAlasanTahan() async {
    final daftar = Sesi.instance.alasanTahan.isEmpty
        ? _alasanTahanBawaan
        : Sesi.instance.alasanTahan;
    var pilihan = daftar.first;
    final lainController = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Mengapa transaksi ditahan?'),
            content: SizedBox(
              width: 520,
              height: 520,
              child: Column(
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Pilih satu alasan. Alasan akan disimpan dan ditampilkan pada daftar Pesanan.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final alasan in daftar)
                          RadioListTile<String>(
                            dense: true,
                            value: alasan,
                            groupValue: pilihan,
                            title: Text(alasan),
                            onChanged: (nilai) => setDialogState(
                                () => pilihan = nilai ?? pilihan),
                          ),
                        RadioListTile<String>(
                          dense: true,
                          value: '__LAINNYA__',
                          groupValue: pilihan,
                          title: const Text('Lainnya'),
                          onChanged: (_) =>
                              setDialogState(() => pilihan = '__LAINNYA__'),
                        ),
                        if (pilihan == '__LAINNYA__')
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: TextField(
                              controller: lainController,
                              autofocus: true,
                              maxLength: 200,
                              maxLines: 3,
                              decoration: const InputDecoration(
                                labelText: 'Tuliskan alasan lainnya',
                                border: OutlineInputBorder(),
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
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () {
                  final hasil = pilihan == '__LAINNYA__'
                      ? lainController.text.trim()
                      : pilihan;
                  if (hasil.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Alasan lainnya wajib diisi.')));
                    return;
                  }
                  Navigator.pop(dialogContext, hasil);
                },
                child: const Text('Tahan Transaksi'),
              ),
            ],
          ),
        ),
      );
    } finally {
      lainController.dispose();
    }
  }

  Future<void> _tahan() async {
    if (widget.keranjang.isEmpty) return;
    if (_caraBayarTerpilih == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Pilih metode pembayaran terlebih dahulu.')));
      return;
    }
    final alasanTahan = await _pilihAlasanTahan();
    if (alasanTahan == null || alasanTahan.isEmpty) return;
    setStateIfMounted(() => _memproses = true);
    try {
      final kodeUnik = await _buatKodeUnik();
      // Menahan ulang adalah aktivitas baru. Jangan simpan kembali timestamp
      // draft lama maupun waktu saat draft pertama kali dimuat.
      final waktu = waktuTransaksiDraftDilanjutkan();
      _waktuTransaksi = waktu;
      final payload = _buatPayload(kodeUnik, waktu);
      payload['keterangan'] = alasanTahan;
      await ApiClient.instance.aksi('draft_bayar', payload);
      widget.keranjang.clear();
      LayarPelangganBroadcaster.instance
          .jadwalkanKirim(items: const [], subtotal: 0, diskon: 0, total: 0);
      if (!mounted) return;
      setStateIfMounted(() {
        _memberTerpilih = null;
        _saldoMember = null;
        _langsungTerlayani = true;
        _uangDiterimaManual = false;
        _uangDiterimaController.text = '0';
        _splitBayar = [];
        _nilaiDiskonFaktur = 0;
        _tipeDiskonFaktur = 'NOMINAL';
        _abaikanDiskonOtomatis = false;
      });
      unawaited(_muatCaraBayarUntukMember(null));
      final keteranganSukses = widget.draftIdSumber == null
          ? 'Transaksi ditahan (kode: $kodeUnik).'
          : 'Transaksi tertahan diperbarui (kode: $kodeUnik, tanggal: ${DateFormat('dd-MM-yyyy HH:mm').format(waktu)}).';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(keteranganSukses)));
      PesananScreen.beritahuPerubahanPesanan();
      widget.onSelesai?.call();
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        snackbarGalat(context, e);
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memproses = false);
    }
  }

  /// Mengembalikan objek [CaraBayar] yang memicu kewajiban memilih pelanggan
  /// (baik pada pembayaran tunggal maupun split).
  CaraBayar? _metodePemicuWajibMember() {
    if (!_splitAktif && _caraBayarTerpilih != null) {
      if (_caraBayarTerpilih!.wajibPilihMember ||
          _metodeMemotongDeposit(_caraBayarTerpilih!)) {
        return _caraBayarTerpilih;
      }
    }
    for (final s in _splitBayar) {
      if (s.caraBayar.wajibPilihMember && s.nominal > 0) {
        return s.caraBayar;
      }
    }
    for (final s in _splitBayar) {
      if (_metodeMemotongDeposit(s.caraBayar) && s.nominal > 0) {
        return s.caraBayar;
      }
    }
    return _caraBayarTerpilih;
  }

  /// Nama metode yang MEMICU keharusan memilih pelanggan. Pada split bayar
  /// pemicunya belum tentu slot 1, dan menyebut metode yang salah di dialog
  /// membuat kasir mencari-cari kesalahan di tempat yang keliru.
  String _namaMetodeWajibMember() {
    return _metodePemicuWajibMember()?.nama ?? '';
  }

  /// Menyusun pesan penjelasan yang akurat pada dialog `Pilih Member / PIC`
  /// sesuai dengan sifat metode pembayaran yang dipilih (Piutang/Kasbon,
  /// Potong Saldo/Deposit/Voucher, atau metode umum yang disetel Wajib PIC).
  String _pesanDialogWajibMember() {
    final metode = _metodePemicuWajibMember();
    final nama = metode?.nama ?? '';
    if (metode != null && metode.masukSebagaiHutang) {
      return 'Metode "$nama" wajib mempunyai penanggung jawab. '
          'Pilih member/PIC terlebih dahulu agar transaksi dapat ditelusuri tim '
          'keuangan. Semua metode Kasbon langsung dicatat sebagai piutang customer; '
          'untuk Kasbon Divisi/Operasional, member menjadi customer sekaligus PJ/PIC '
          'yang mewakili divisi.';
    }
    if (metode != null && _metodeMemotongDeposit(metode)) {
      return 'Metode "$nama" memotong saldo deposit/voucher anggota. '
          'Pilih member terlebih dahulu untuk memeriksa dan memotong saldo anggota.';
    }
    return 'Metode "$nama" disetel wajib memilih member/PIC pada pengaturan '
        'Cara Pembayaran. Pilih member/PIC terlebih dahulu sebelum melanjutkan.';
  }

  /// True bila metode bayar terpilih (slot 1 atau slot split mana pun) menuntut
  /// member sebagai pemilik hutang atau sekadar PJ/PIC, tetapi belum dipilih.
  bool get _perluMemberAtauPic {
    if (_memberTerpilih != null) return false;
    // Memakai wajibPilihMember, BUKAN hanya masukSebagaiHutang: selain seluruh
    // Kasbon, metode potong saldo juga tidak bermakna tanpa pemilik/PIC.
    if (_caraBayarTerpilih?.wajibPilihMember == true) return true;
    if (_saldoAkanDipotong) return true;
    for (final s in _splitBayar) {
      if (s.caraBayar.wajibPilihMember && s.nominal > 0) return true;
    }
    return false;
  }

  bool get _metodeTerpilihWajibMember {
    if (_caraBayarTerpilih?.wajibPilihMember == true) return true;
    if (_saldoAkanDipotong) return true;
    for (final s in _splitBayar) {
      if (s.nominal <= 0) continue;
      if (s.caraBayar.wajibPilihMember || _metodeMemotongDeposit(s.caraBayar)) {
        return true;
      }
    }
    return false;
  }

  String? _galatIdentitasMemberSaatBayar() {
    if (!_metodeTerpilihWajibMember && !_modeTransaksiWajibMember) return null;
    final member = _memberTerpilih;
    if (member == null) {
      if (_modeTransaksiWajibMember) {
        return 'Mode "${_ringkasanModeTransaksi(_jenisKonsumsi)}" wajib memilih Member/Santri terlebih dahulu.';
      }
      return 'Metode "${_namaMetodeWajibMember()}" wajib memilih Member/Pembeli sebelum Bayar.';
    }
    if (member.id <= 0 || member.nama.trim().isEmpty) {
      return 'Data Member/Pembeli belum lengkap. Pilih ulang member sebelum Bayar.';
    }
    return null;
  }

  Future<bool> _konfirmasiRincianPembayaran() async {
    final metode = _splitAktif
        ? urutkanSlotSplitPaten(_splitBayar)
        : [SlotBayar(_caraBayarTerpilih!, _total)];
    final rupiah =
        NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
    final setuju = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Periksa pembayaran'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                  'Pastikan metode dan nominal sesuai dengan uang tunai/voucher yang benar-benar diterima.'),
              const SizedBox(height: 12),
              for (var idx = 0; idx < metode.length; idx++) ...[
                Builder(builder: (_) {
                  final slot = metode[idx];
                  final cara = slot.caraBayar;
                  final warna = cara.adalahTunai
                      ? const Color(0xFF1B7F3B)
                      : (cara.masukSebagaiHutang
                          ? const Color(0xFFB45309)
                          : const Color(0xFF4338CA));
                  return Container(
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: warna.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: warna.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        if (metode.length >= 2) ...[
                          Text('${idx + 1}. ',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, color: warna)),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(cara.nama,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              Text(
                                labelKategoriCaraBayar(cara),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: warna,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          rupiah.format(slot.nominal),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: warna,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
              const Divider(height: 20),
              Row(
                children: [
                  const Expanded(
                      child: Text('Total transaksi',
                          style: TextStyle(fontWeight: FontWeight.bold))),
                  Text(rupiah.format(_total),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                  'Jika ada nominal yang tertukar, tekan "Kembali, periksa lagi" sebelum transaksi diproses.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Kembali, periksa lagi'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Sesuai, lanjutkan'),
          ),
        ],
      ),
    );
    return setuju == true;
  }

  Future<void> _catatPenitipanLaundry() async {
    if (_memproses || widget.keranjang.isEmpty) return;
    if (_memberTerpilih == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Pilih Santri / Pemilik pakaian terlebih dahulu sebelum mencatat nota laundry.'),
      ));
      await _pilihMember();
      if (!mounted || _memberTerpilih == null) return;
    }

    setStateIfMounted(() => _memproses = true);
    try {
      final itemsPayload = widget.keranjang
          .map((i) => {
                'produkId': i.produk.id,
                'nama': i.produk.nama,
                'jumlah': i.jumlah,
                'qty': i.jumlah,
              })
          .toList();
      final catatan = _catatanPesananController.text.trim();
      final sekarang = DateTime.now();
      final kunciMutasi =
          'laundry_masuk:${_memberTerpilih!.id}:${sekarang.microsecondsSinceEpoch}';
      final nomorNotaCadangan =
          'LND-${DateFormat('yyMMdd-HHmmss').format(sekarang)}-${(sekarang.microsecond % 900) + 100}';
      final bordirMember = _memberTerpilih!.nomorBordir.trim();
      final ghurfahMember = _memberTerpilih!.ghurfah.trim();
      final res = await MasterOffline.simpanAtauAntre(
        'laundry_simpan_penitipan',
        {
          'memberId': _memberTerpilih!.id,
          'namaPemilik': _memberTerpilih!.nama,
          if (bordirMember.isNotEmpty) 'nomorBordir': bordirMember,
          if (ghurfahMember.isNotEmpty) 'ghurfah': ghurfahMember,
          if (Sesi.instance.tokoId != null) 'tokoId': Sesi.instance.tokoId,
          'keterangan': catatan,
          'items': itemsPayload,
        },
        kunci: kunciMutasi,
      );
      final tersinkronLangsung = res['offline'] != true;
      final nomorNotaServer = '${res['nomorNota'] ?? ''}'.trim();
      final nomorNota =
          nomorNotaServer.isNotEmpty ? nomorNotaServer : nomorNotaCadangan;
      final ghurfah = '${res['ghurfah'] ?? ghurfahMember}'.trim();
      final detail = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : const <String, dynamic>{};
      final rawBordir = [
        '${res['nomorBordir'] ?? ''}'.trim(),
        '${detail['nomorBordir'] ?? ''}'.trim(),
        bordirMember,
        '${res['nis'] ?? ''}'.trim(),
        _memberTerpilih?.kode.trim() ?? '',
      ].firstWhere((s) => s.isNotEmpty && s != '-', orElse: () => '');
      final kodeBordir = rawBordir.isEmpty ? null : rawBordir;
      final estOffline = DateFormat('dd-MM-yyyy').format(
        sekarang.add(
            Duration(days: Sesi.instance.laundryBatasAmbilHari.clamp(1, 14))),
      );
      final targetAmbil =
          '${detail['tanggalAmbilTarget'] ?? (tersinkronLangsung ? '' : estOffline)}'
              .trim();
      final itemStruk = widget.keranjang
          .map((i) => {
                'nama': i.produk.nama,
                'qty': i.jumlah,
                'harga': 0.0,
              })
          .toList();
      final pelangganLabel = ghurfah.isNotEmpty && ghurfah != '-'
          ? '${_memberTerpilih!.nama} ($ghurfah)'
          : _memberTerpilih!.nama;
      final catatanGabung = [
        if (targetAmbil.isNotEmpty) 'Est. Ambil: $targetAmbil',
        if (catatan.isNotEmpty) catatan,
      ].join(' | ');

      widget.keranjang.clear();
      LayarPelangganBroadcaster.instance.kirimSukses();
      setStateIfMounted(() {
        _memberTerpilih = null;
        _saldoMember = null;
        _catatanPesananController.clear();
      });
      widget.onSelesai?.call();
      if (!mounted) return;
      final nav = Navigator.of(context);
      final strukRoute = MaterialPageRoute(
        builder: (_) => StrukScreen(
          kode: nomorNota,
          waktu: _formatWaktuServer(sekarang),
          item: itemStruk,
          total: 0,
          metode: 'LAUNDRY PONDOK',
          tersinkron: tersinkronLangsung,
          bukaLaciSaatCetak: false,
          tanpaHarga: true,
          pelanggan: pelangganLabel,
          kodeBordir: kodeBordir,
          statusLabel: 'PENITIPAN (BELUM DIAMBIL)',
          jenisDokumen: 'NOTA PENITIPAN LAUNDRY',
          catatanPesanan: catatanGabung.isEmpty ? null : catatanGabung,
        ),
      );
      if (nav.canPop()) {
        nav.pushReplacement(strukRoute);
      } else {
        nav.push(strukRoute);
      }
    } catch (e, st) {
      await CoreDb.instance.catatErrorLog(
        sumber: 'laundry-simpan-penitipan',
        tingkat: 'ERROR',
        pesan: '$e',
        detail: '$st',
      );
      if (mounted) {
        await tampilkanKesalahan(context, e,
            aktivitas: 'mencatat penitipan laundry');
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memproses = false);
    }
  }

  Future<void> _bayar() async {
    if (_modeLaundrySantriGratis) {
      await _catatPenitipanLaundry();
      return;
    }
    // Pertahanan terhadap pintasan F2/race: member baru memicu pemuatan ulang
    // aturan pembayaran. Jangan pernah mengirim transaksi memakai snapshot
    // metode member sebelumnya sebelum aturan server selesai diterapkan.
    if (!_bisaBayar) return;
    if (widget.keranjang.isEmpty) return;
    if (_caraBayarTerpilih == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Pilih metode pembayaran terlebih dahulu.')));
      return;
    }
    if (_uangTunaiKurang) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Uang diterima kurang ${_formatRupiah.format((_total - _uangDiterima).abs())}.')));
      return;
    }
    if (_splitAktif) {
      final galatSplit = validasiAlokasiPembayaran(_splitBayar, _total);
      if (galatSplit != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(galatSplit)));
        await _pilihMetode();
        return;
      }
    }
    // PIUTANG WAJIB BERPEMILIK: metode ber-flag masukSebagaiHutang membentuk
    // tagihan toko ke pelanggan. Tanpa nama pelanggan, tim keuangan tidak dapat
    // menagih -- server pun menolaknya. Kasir langsung diarahkan memilih
    // pelanggan di sini, bukan dibiarkan gagal setelah menekan Bayar.
    if (_perluMemberAtauPic) {
      final lanjut = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Pilih Member / PIC'),
          content: Text(_pesanDialogWajibMember()),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Pilih Member / PIC')),
          ],
        ),
      );
      if (!mounted) return;
      if (lanjut == true) await _pilihMember();
      if (!mounted) return;
      if (_memberTerpilih == null) return; // tetap belum dipilih -> batalkan
      // Pemilihan member memuat aturan secara asinkron. Jangan lanjut dengan
      // metode umum yang dipilih sebelum member tersedia.
      if (!_bisaBayar) return;
    }
    if (_modeTransaksiWajibMember && _memberTerpilih == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Mode "${_ringkasanModeTransaksi(_jenisKonsumsi)}" wajib memilih Member/Santri terlebih dahulu.')));
      await _pilihMember();
      if (!mounted || _memberTerpilih == null) return;
    }
    if (_jenisKonsumsi == 'MANAGER_MEAL' && _dasarDiskonFaktur > 20000.5) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Manager Meal maksimal Rp20.000. Kurangi item atau gunakan Penjualan Normal.')));
      return;
    }
    final batasModeSantri = _batasModeTransaksiSantri;
    if (batasModeSantri > 0 && _total > batasModeSantri + 0.5) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          backgroundColor: AppColors.danger,
          content: Text(
              'Mode "${_ringkasanModeTransaksi(_jenisKonsumsi)}" terkunci maksimal ${_formatRupiah.format(batasModeSantri)} (total keranjang saat ini ${_formatRupiah.format(_total)}). Kurangi barang atau pilih Mode Transaksi yang sesuai.')));
      return;
    }
    final galatMember = _galatIdentitasMemberSaatBayar();
    if (galatMember != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(galatMember)),
      );
      await _pilihMember();
      if (!mounted || _galatIdentitasMemberSaatBayar() != null) return;
    }

    String? kodePercobaan;
    setStateIfMounted(() => _memproses = true);
    try {
      if (!await _konfirmasiRincianPembayaran()) return;
      // Gerbang ini WAJIB berada sebelum pembuatan kode transaksi, verifikasi
      // biometrik/PIN, simpanTransaksiPending, dan aksi bayar. Jika saldo tidak
      // cukup atau server tidak dapat dihubungi, keranjang tetap utuh dan tidak
      // ada baris PENDING baru yang harus dibersihkan saat tutup kasir.
      if (!await _pastikanJaringanOnlineSebelumBayar()) return;
      if (!await _validasiSaldoPusatSebelumBayar()) return;
      kodePercobaan = _kodePengajuanLimitTertunda ?? await _buatKodeUnik();
      final kodeUnik = kodePercobaan;
      _nomorAntrianPercobaan ??= await PengaturanNomorAntrian.instance
          .buat(tokoId: Sesi.instance.tokoId!);
      final buktiBiometrik = await _verifikasiMemberJikaPerlu(kodeUnik);
      if (buktiBiometrik == null) return;
      final waktu =
          widget.draftIdSumber == null ? DateTime.now() : _waktuTransaksi;
      final payload = payloadBayarAman(
        _buatPayload(kodeUnik, waktu, sertakanStatusPelayanan: true),
        melanjutkanDraft: widget.draftIdSumber != null,
        buktiVerifikasi: buktiBiometrik,
      );
      payload.addAll(buktiBiometrik);
      String kodeSesiKas = '';
      try {
        final sesiKasLokal = await CoreDb.instance.sesiKasAktif();
        kodeSesiKas = '${sesiKasLokal?['kode'] ?? ''}'.trim();
      } catch (e, st) {
        debugPrint('Peringatan: Gagal membaca sesi kas lokal saat bayar: $e\n$st');
      }
      if (kodeSesiKas.isNotEmpty) payload['kode_sesi_kas'] = kodeSesiKas;

      final bool metodeOnlineBmtAktif = !_splitAktif &&
          _caraBayarTerpilih != null &&
          // Hanya metode yang DIKONFIRMASI server sebagai Online BMT (kanal BMT aktif)
          // yang membuka dialog Nomor Tagihan BMT. Metode manual seperti QRIS BSI,
          // QRIS BMT, Voucher BMT, atau EDC tetap dicatat langsung oleh kasir.
          _caraBayarTerpilih!.onlineBmt;
      if (metodeOnlineBmtAktif) {
        final idPembayaranOnline = await _tungguPembayaranOnlineBmt(
          kodeUnik: kodeUnik,
          caraBayar: _caraBayarTerpilih!,
          nominal: _total,
        );
        if (idPembayaranOnline == null || idPembayaranOnline <= 0) {
          return;
        }
        payload['kodePembayaranOnline'] = idPembayaranOnline;
      }

      final payloadPending = Map<String, dynamic>.from(payload);
      payloadPending['pengiriman_pending'] = true;
      Map<String, dynamic>? hasilServer;
      if (_verifikasiMemberWajibServer ||
          _memberMemilikiLimitTransaksi ||
          metodeOnlineBmtAktif) {
        // Semua pembayaran yang memotong saldo pusat wajib menunggu ACK server.
        // Saldo dapat berubah di perangkat/toko lain sehingga cache lokal tidak
        // boleh dipakai sebagai izin membelanjakan uang. Bukti biometrik juga
        // berumur pendek dan diikat ke kode transaksi. Hal yang sama berlaku
        // bila tipe member mempunyai limit: server harus menghitung periode dan,
        // bila perlu, membuat pengajuan supervisor sebelum kasir menganggap
        // transaksi selesai. Saat offline keranjang tetap utuh; kasir dapat
        // memilih Tunai/metode manual aman atau menunggu koneksi pulih.
        hasilServer = await ApiClient.instance.aksi('bayar', payload);
        await CoreDb.instance.simpanTransaksiPending(
            kodeUnik, jsonEncode(payloadPending),
            akunKunci: Sesi.instance.userId,
            tokoId: Sesi.instance.tokoId,
            idPerangkat: IdentitasMesin.instance.idMesin);
        await CoreDb.instance.simpanHasilServerTransaksi(kodeUnik, hasilServer);
        await CoreDb.instance.tandaiTransaksiSinkron(kodeUnik);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(_verifikasiMemberWajibServer
                ? 'Saldo/identitas member sudah diverifikasi. Pembayaran sudah diterima server.'
                : 'Batas transaksi member sudah diverifikasi. Pembayaran diterima server.')));
      } else {
        // Transaksi biasa tetap local-first: tulis PENDING sebelum mencoba
        // server, lalu kirim/retry idempoten di background.
        await CoreDb.instance.simpanTransaksiPending(
            kodeUnik, jsonEncode(payloadPending),
            akunKunci: Sesi.instance.userId,
            tokoId: Sesi.instance.tokoId,
            idPerangkat: IdentitasMesin.instance.idMesin);
        TransaksiOutboxService.instance.kirimDiBackground();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Transaksi aman tersimpan di lokal. Pengiriman ke server berjalan di background; jika gagal akan dicoba lagi dalam 10 menit.')));
      }

      // Ekstra diratakan (flatten) jadi baris tersendiri TEPAT setelah induknya
      // -- StrukScreen tak kenal struktur bersarang, cuma daftar {nama,qty,
      // harga} datar (lihat JavaDoc StrukScreen._itemPdf). Prefiks "   + "
      // sbg indentasi visual, qty ekstra ikut qty induk (kontrak server: 1
      // ekstra berlaku per 1 unit induk, lihat JavaDoc [ItemEkstra]).
      final itemStruk = <Map<String, dynamic>>[];
      for (final i in widget.keranjang) {
        itemStruk.add({
          // Label kemasan ikut ke struk: "Beras (2 x Karung 50kg)" --
          // pembeli grosir memeriksa struknya dalam hitungan kemasan.
          'nama': i.labelSatuanJual != null
              ? '${i.produk.nama} (${i.labelSatuanJual})'
              : i.labelKemasan == null
                  ? i.produk.nama
                  : '${i.produk.nama} (${i.labelKemasan})',
          'qty': i.jumlah,
          'harga': i.hargaSatuanEfektif,
          'diskon': i.diskon,
          'cashback': i.cashback,
        });
        for (final e in i.ekstra) {
          itemStruk.add({
            'nama': '   + ${e.nama}',
            'qty': i.jumlah,
            'harga': e.harga,
          });
        }
      }
      final metodeNama = _caraBayarTerpilih!.nama;
      final pelangganStruk = _memberTerpilih?.nama;
      final totalStruk = _total;
      final diskonFakturStruk = _diskonFaktur;
      final pajakStruk = _pajak;
      final pembayaranStruk = _pembayaranStruk();
      final bool metodeTunggalTunai =
          !_splitAktif && (_caraBayarTerpilih?.adalahTunai ?? false);
      // Baris "Dibayar" & "Kembali" pada struk hanya berlaku untuk pembayaran Tunai
      // (uang fisik laci kasir). Untuk pembayaran Non-Tunai (QRIS, Transfer, Voucher,
      // Kasbon) maupun Split, nilainya null sehingga struk fisik dan struk sistem
      // di Riwayat Penjualan 100% identik tanpa angka sisa input Uang Diterima.
      final double? uangDiterimaStruk =
          metodeTunggalTunai ? _uangDiterima : null;
      final double? kembalianStruk =
          metodeTunggalTunai ? (_kembalian < 0 ? 0.0 : _kembalian) : null;
      final saldoStruk = _saldoDepositSetelahBayar(hasilServer);
      final nomorAntrianStruk = _nomorAntrianPercobaan;
      final catatanPesananStruk = _catatanPesananController.text.trim();
      final jenisKonsumsiStruk = _jenisKonsumsi;
      _kodePengajuanLimitTertunda = null;
      _nomorAntrianPercobaan = null;
      widget.keranjang.clear();
      // Broadcast "sukses" (bukan sekadar keranjang-kosong biasa) --
      // mengosongkan tampilan keranjang di Layar Pelanggan SEKALIGUS memberi
      // sinyal pindah ke layar ucapan terima kasih + rating (gap-closure
      // "Survey Kepuasan Pelanggan", lihat JavaDoc kirimSukses).
      LayarPelangganBroadcaster.instance.kirimSukses();
      setStateIfMounted(() {
        _memberTerpilih = null;
        _saldoMember = null;
        _caraBayarDikunciTipe = false;
        _izinCaraBayarMemberTidakDisetel = false;
        _infoTipeCaraBayarMember = '';
        _langsungTerlayani = true;
        _uangDiterimaManual = false;
        _uangDiterimaController.text = '0';
        _splitBayar = [];
        _nilaiDiskonFaktur = 0;
        _tipeDiskonFaktur = 'NOMINAL';
        _abaikanDiskonOtomatis = false;
        _roomChargeStay = null;
        _catatanPesananController.clear();
        _jenisKonsumsi = 'NORMAL';
      });
      unawaited(_muatCaraBayarUntukMember(null));
      PesananScreen.beritahuPerubahanPesanan();
      widget.onSelesai?.call();
      if (!mounted) return;
      final nav = Navigator.of(context);
      final strukRoute = MaterialPageRoute(
        builder: (_) => StrukScreen(
          kode: kodeUnik,
          waktu: _formatWaktuServer(waktu),
          item: itemStruk,
          total: totalStruk,
          metode: metodeNama,
          pembayaran: pembayaranStruk,
          pajak: pajakStruk,
          diskonFaktur: diskonFakturStruk,
          tersinkron: false,
          pelanggan: pelangganStruk,
          uangDiterima: uangDiterimaStruk,
          kembalian: kembalianStruk,
          saldo: saldoStruk,
          nomorAntrian: nomorAntrianStruk,
          catatanPesanan: catatanPesananStruk,
          jenisKonsumsi: jenisKonsumsiStruk,
        ),
      );
      // Di Desktop Multi-Tab Workspace, PanelKeranjang tertanam langsung di
      // dalam root route KasirScreen (nav.canPop() == false). Jangan gunakan
      // pushReplacement bila ini adalah route pertama karena akan membuang
      // (dispose) host KasirScreen dan seluruh IndexedStack workspace!
      // Sebaliknya di Mobile (KeranjangScreen dibuka via push), gunakan
      // pushReplacement agar kembali dari Struk langsung mendarat di KasirScreen.
      if (nav.canPop()) {
        nav.pushReplacement(strukRoute);
      } else {
        nav.push(strukRoute);
      }
    } catch (e, stackTrace) {
      if (e is ApiException &&
          e.kode == 'PENGAJUAN_LIMIT_MENUNGGU' &&
          kodePercobaan != null) {
        final pesanLimit = e.pesan.toLowerCase();
        // Keputusan ditolak atau isi checkout sudah berubah berarti persetujuan
        // lama tidak boleh digunakan. Selain dua keadaan itu, jangan mengganti
        // kode pada retry karena persetujuan supervisor di backend hanya sah
        // untuk transaksi, member, dan nominal yang sama.
        _kodePengajuanLimitTertunda =
            pesanLimit.contains('ditolak') || pesanLimit.contains('berbeda')
                ? null
                : kodePercobaan;
      }
      // Kegagalan sebelum pemanggilan API (mis. tulis outbox SQLite, pembuatan
      // nomor struk, atau serialisasi payload) dahulu hanya sampai ke zone
      // handler global. Akibatnya tombol kembali normal tanpa penjelasan dan
      // kasir mengira tombol Bayar tidak bekerja. Semua kegagalan checkout
      // sekarang selalu dicatat dan ditampilkan dengan detail yang bisa disalin.
      await CoreDb.instance.catatErrorLog(
        sumber: 'checkout-pos',
        tingkat: 'ERROR',
        pesan: e.toString(),
        detail: stackTrace.toString(),
      );
      if (mounted) {
        await tampilkanKesalahan(context, e, aktivitas: 'menyimpan pembayaran');
      }
    } finally {
      if (mounted) setStateIfMounted(() => _memproses = false);
    }
  }

  /// F4 "Pilih Metode Pembayaran" (padanan pos-renderer.js) -- di Electron
  /// tombol ini membuka picker khusus; di sini kita reuse dropdown metode
  /// yang sudah ada, cukup ditampilkan sbg bottom sheet supaya tetap ada
  /// TARGET nyata utk pintasan F4 (bukan sekadar fokus ke dropdown).
  Future<void> _pilihMetode() async {
    if (!_pemilihCaraBayarBisaDibuka) return;
    final memberId = _memberCaraBayarAktif;
    // Snapshot aman dibuka seketika. Penyegaran tetap berjalan di latar agar
    // perubahan admin masuk tanpa membuat kasir menunggu timeout data centre.
    if (_caraBayarTersedia.isEmpty || !_snapshotCaraBayarSesuai) {
      await _muatCaraBayarUntukMember(memberId);
    } else if (!_memuatCaraBayar) {
      unawaited(_muatCaraBayarUntukMember(memberId));
    }
    if (!mounted || _caraBayarTersedia.isEmpty) return;
    final awal = _splitBayar.isNotEmpty
        ? _splitBayar
        : (_caraBayarTerpilih != null
            ? [SlotBayar(_caraBayarTerpilih!, _total)]
            : <SlotBayar>[]);
    final namaMemberLabel = _memberTerpilih?.nama.trim() ?? '';
    final labelFilterMember = _memberTerpilih == null
        ? null
        : (_infoTipeCaraBayarMember.isNotEmpty && namaMemberLabel.isNotEmpty
            ? 'Pelanggan "$namaMemberLabel" ($_infoTipeCaraBayarMember)'
            : (_infoTipeCaraBayarMember.isNotEmpty
                ? _infoTipeCaraBayarMember
                : (namaMemberLabel.isNotEmpty
                    ? 'Pelanggan "$namaMemberLabel"'
                    : 'Tipe Member pelanggan ini')));
    final hasil = await showModalBottomSheet<List<SlotBayar>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PemilihMetodeSplit(
        daftarMetode: _caraBayarTersedia,
        terpilihAwal: awal,
        total: _total,
        semuaMetodeToko:
            _memberTerpilih != null ? Sesi.instance.caraBayar : null,
        infoFilterMember: labelFilterMember,
        // Tombol "Sinkronkan cara pembayaran" DI DALAM sheet (permintaan
        // lapangan): admin bisa mengubah izin metode member ketika sheet
        // sedang terbuka -- kasir tidak perlu menutup lalu membuka ulang.
        muatUlang: () async {
          final berhasil = await _muatCaraBayarUntukMember(_memberTerpilih?.id);
          return berhasil ? _caraBayarTersedia : null;
        },
      ),
    );
    if (hasil == null || hasil.isEmpty) return;
    final idSaatIni = _caraBayarTersedia.map((e) => e.id).toSet();
    if (!_snapshotCaraBayarSesuai ||
        hasil.any((slot) => !idSaatIni.contains(slot.caraBayar.id))) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Daftar metode pembayaran berubah. Buka kembali F4 '
              'dan pilih metode yang masih diizinkan.'),
        ));
      }
      return;
    }
    final hasilUrut = urutkanSlotSplitPaten(hasil);
    setStateIfMounted(() {
      _pilihanCaraBayarPerluKonfirmasi = false;
      _caraBayarTerpilih = hasilUrut.first.caraBayar;
      _splitBayar = hasilUrut.length >= 2 ? hasilUrut : [];
      _sinkronkanUangDiterima();
    });
  }

  Future<void> _aturDiskonFaktur() async {
    var tipe = _tipeDiskonFaktur;
    final controller = TextEditingController(
        text: _nilaiDiskonFaktur > 0
            ? _nilaiDiskonFaktur.toStringAsFixed(
                _nilaiDiskonFaktur == _nilaiDiskonFaktur.roundToDouble()
                    ? 0
                    : 2)
            : '');
    try {
      final hasil = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Potongan Faktur'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                      'Potongan ini mengurangi total pembelian dan akan tercetak pada struk.'),
                  const SizedBox(height: 16),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                          value: 'NOMINAL', label: Text('Nominal Rupiah')),
                      ButtonSegment(value: 'PERSEN', label: Text('Persentase')),
                    ],
                    selected: {tipe},
                    onSelectionChanged: (nilai) =>
                        setDialogState(() => tipe = nilai.first),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))
                    ],
                    decoration: InputDecoration(
                      labelText: tipe == 'PERSEN'
                          ? 'Persentase potongan (%)'
                          : 'Nominal potongan (Rp)',
                      helperText: tipe == 'PERSEN'
                          ? 'Maksimal 100%'
                          : 'Maksimal sebesar total barang',
                      border: _radiusInput,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Batal')),
              TextButton(
                  onPressed: () => Navigator.pop(
                      dialogContext, {'tipe': 'NOMINAL', 'nilai': 0.0}),
                  child: const Text('Hapus Potongan')),
              FilledButton(
                onPressed: () {
                  final nilai = double.tryParse(controller.text
                          .replaceAll('.', '')
                          .replaceAll(',', '.')) ??
                      0;
                  Navigator.pop(dialogContext, {'tipe': tipe, 'nilai': nilai});
                },
                child: const Text('Terapkan'),
              ),
            ],
          ),
        ),
      );
      if (hasil == null) return;
      setStateIfMounted(() {
        _tipeDiskonFaktur = hasil['tipe'] as String;
        final nilai = (hasil['nilai'] as num).toDouble();
        _nilaiDiskonFaktur = _tipeDiskonFaktur == 'PERSEN'
            ? nilai.clamp(0, 100).toDouble()
            : nilai.clamp(0, _dasarDiskonFaktur).toDouble();
        _splitBayar = [];
        _sinkronkanUangDiterima();
      });
      _siarkanKeranjang();
    } finally {
      controller.dispose();
    }
  }

  /// Pintasan keyboard F2 Bayar/F3 Tahan/F4 Metode/F5 Member -- padanan
  /// pos-renderer.js `PETA_TOMBOL_KASIR` (lihat kasir_screen.dart utk
  /// F7/F8/F9). Desktop-only; diam di Android.
  bool _sedangInputTeksAktif() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final context = focus.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _tanganiTombolKeranjang(FocusNode node, KeyEvent event) {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final rute = ModalRoute.of(context);
    if (rute != null && !rute.isCurrent) return KeyEventResult.ignored;
    if (_sedangInputTeksAktif()) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      if (_bisaBayar) _bayar();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f3) {
      if (!_memproses) _tahan();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f4) {
      _pilihMetode();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f5) {
      _pilihMember();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static const _radiusInput =
      OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(10)));

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _tanganiTombolKeranjang,
      child: ColoredBox(
        color: AppColors.pageBgOf(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.tampilkanJudul && widget.pencarianBarang == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.shopping_cart,
                        size: 18, color: AppColors.textPrimaryOf(context)),
                    const SizedBox(width: 8),
                    Text('Keranjang',
                        style: TextStyle(
                            color: AppColors.textPrimaryOf(context),
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                    const Spacer(),
                    if (widget.aksiHeader != null) widget.aksiHeader!,
                  ],
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final checkoutSamping = constraints.maxWidth >= 760;
                  if (checkoutSamping) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _kartuManajemenItem()),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 360,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: constraints.maxHeight,
                            ),
                            child: _panelCheckout(samping: true),
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _daftarItemKeranjang()),
                      // Pada panel kanan desktop yang sempit/pendek, checkout
                      // wajib ikut menerima batas tinggi dari viewport. Isi
                      // panel sendiri sudah scrollable sehingga semua kontrol
                      // tetap dapat diakses tanpa RenderFlex overflow.
                      Flexible(child: _panelCheckout(samping: false)),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pemilihMember() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _labelBagian('Ambil Data Member'),
          const SizedBox(height: 8),
          _memberTerpilih == null
              ? SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _pilihMember,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.person_add_alt, size: 18),
                          SizedBox(width: 6),
                          Text(
                            'Pilih Member (opsional) - F5',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : Container(
                  decoration: BoxDecoration(
                    color: AppColors.latarLembut(AppColors.warning),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    leading: CircleAvatar(
                      backgroundColor: AppColors.warning,
                      foregroundColor: Colors.white,
                      child: Text(_memberTerpilih!.nama.isNotEmpty
                          ? _memberTerpilih!.nama[0].toUpperCase()
                          : '?'),
                    ),
                    title: Text(_memberTerpilih!.nama,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: Text(
                        [
                          if (_memberTerpilih!.kodeIdentitas.isNotEmpty)
                            _memberTerpilih!.kodeIdentitas,
                          'Saldo: ${_saldoMember == null ? "..." : _formatRupiah.format(_saldoMember)}',
                          if (_saldoAkanDipotong)
                            'Diperiksa ulang sebelum transaksi dibuat',
                          if (_memberTerpilih!.wajibPin &&
                              _memberTerpilih!.wajibBiometricFingerprint)
                            'PIN / Fingerprint'
                          else ...[
                            if (_memberTerpilih!.wajibPin) 'Wajib PIN',
                            if (_memberTerpilih!.wajibBiometricFingerprint)
                              'Wajib Fingerprint',
                          ],
                          if (_memberTerpilih!.wajibBiometricWajah)
                            'Wajib Wajah',
                          if (_memberTerpilih!.tidakDapatDiskon ||
                              _memberTerpilih!.tipeTidakDapatDiskon)
                            'Tanpa Diskon Otomatis',
                        ].join(' - '),
                        style: const TextStyle(fontSize: 11.5)),
                    trailing: IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: _hapusMember),
                  ),
                ),
        ],
      ),
    );
  }

  Future<void> _pilihWaktuTransaksi() async {
    final sekarang = DateTime.now();
    final tanggalAwal =
        _waktuTransaksi.isAfter(sekarang) ? sekarang : _waktuTransaksi;
    final tanggal = await showDatePicker(
      context: context,
      initialDate: tanggalAwal,
      firstDate: DateTime(2000),
      lastDate: sekarang,
      helpText: 'Pilih tanggal transaksi',
    );
    if (tanggal == null || !mounted) return;
    final jam = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_waktuTransaksi),
      helpText: 'Pilih jam transaksi',
    );
    if (jam == null || !mounted) return;
    final pilihan = DateTime(
      tanggal.year,
      tanggal.month,
      tanggal.day,
      jam.hour,
      jam.minute,
    );
    if (pilihan.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Tanggal dan jam transaksi tidak boleh di masa depan.')));
      return;
    }
    setStateIfMounted(() => _waktuTransaksi = pilihan);
  }

  Widget _pemilihWaktuTransaksiTertahan() {
    if (widget.draftIdSumber == null) return const SizedBox.shrink();
    final kodeDraft = (widget.draftKodeSumber ?? '').trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.latarLembut(AppColors.success),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: AppColors.success.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.shopping_cart_checkout,
                    size: 18, color: AppColors.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Melanjutkan Pesanan Tertahan${kodeDraft.isEmpty ? '' : ' ($kodeDraft)'}\n'
                    'Silakan klik/scan produk untuk menambah barang, lalu tekan '
                    '"Simpan Tertahan - F3" (simpan perubahan) atau "Bayar - F2" (lunasi sekarang). '
                    'Tanggal transaksi otomatis diperbarui ke hari ini (${DateFormat('dd-MM-yyyy').format(_waktuTransaksi)}).',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimaryOf(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
          _labelBagian('Tanggal transaksi'),
          const SizedBox(height: 8),
          InkWell(
            onTap: _memproses ? null : _pilihWaktuTransaksi,
            borderRadius: BorderRadius.circular(10),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Tanggal dan jam transaksi (diperbarui ke hari ini)',
                helperText:
                    'Transaksi tertahan akan disimpan pada tanggal/jam ini.',
                border: _radiusInput,
                isDense: true,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    DateFormat('dd-MM-yyyy HH:mm').format(_waktuTransaksi),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, color: AppColors.success),
                  ),
                  const Icon(Icons.calendar_month_outlined,
                      size: 18, color: AppColors.success),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pintu masuk pengaturan promo per barang. Kasir memilih barang dahulu,
  /// kemudian memilih promo/cashback yang eligible khusus untuk barang itu.
  Widget _promoManualPicker() {
    if (widget.keranjang.isEmpty) return const SizedBox.shrink();
    final jumlahAktif =
        widget.keranjang.where((i) => i.promoManual || i.diskonBebas).length;
    final adaDiskonOtomatis = widget.keranjang
        .any((i) => i.diskon > 0 && !i.promoManual && !i.diskonBebas);
    final memberTanpaDiskon = _memberTerpilih != null &&
        (_memberTerpilih!.tidakDapatDiskon ||
            _memberTerpilih!.tipeTidakDapatDiskon);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _labelBagian('Promo Manual'),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _bukaPickerPromoManual(),
              icon: const Icon(Icons.sell_outlined, size: 18),
              label: Text(jumlahAktif == 0
                  ? 'Atur Promo per Item'
                  : '$jumlahAktif item memakai promo/diskon bebas'),
              style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          if (!memberTanpaDiskon && (_abaikanDiskonOtomatis || adaDiskonOtomatis))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: CheckboxListTile(
                value: _abaikanDiskonOtomatis,
                onChanged: _memproses
                    ? null
                    : (aktif) {
                        final nilaiBaru = aktif ?? false;
                        setStateIfMounted(() {
                          _abaikanDiskonOtomatis = nilaiBaru;
                          if (nilaiBaru) {
                            for (final i in widget.keranjang) {
                              if (!i.promoManual && !i.diskonBebas) {
                                i
                                  ..diskon = 0
                                  ..cashback = 0
                                  ..aturanDiskonId = null;
                              }
                            }
                          }
                          _sinkronkanUangDiterima();
                        });
                        _siarkanKeranjang();
                        _jadwalkanEvaluasiDiskon();
                      },
                dense: true,
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'Tanpa Diskon Otomatis (Harga Normal)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          if (jumlahAktif > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _hapusPromoManual,
                icon: const Icon(Icons.close, size: 16),
                label: const Text('Lepas semua promo/diskon'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _labelBagian(String teks) {
    final warna = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: BoxDecoration(
            color: warna,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          teks,
          style: TextStyle(
            color: warna,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  Widget _kartuManajemenItem() {
    if (widget.pencarianBarang == null) return _daftarItemKeranjang();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 0, 12),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardBgOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderOf(context)),
          boxShadow: AppColors.gelap(context)
              ? const []
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _labelBagian('Item yang dibeli'),
                  const SizedBox(height: 10),
                  widget.pencarianBarang!,
                ],
              ),
            ),
            Divider(height: 1, color: AppColors.borderOf(context)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.shopping_cart,
                      size: 18, color: AppColors.textPrimaryOf(context)),
                  const SizedBox(width: 8),
                  Text('Keranjang',
                      style: TextStyle(
                          color: AppColors.textPrimaryOf(context),
                          fontSize: 16,
                          fontWeight: FontWeight.bold)),
                ],
              ),
            ),
            Expanded(child: _daftarItemKeranjang(dibungkusCard: false)),
          ],
        ),
      ),
    );
  }

  Widget _daftarItemKeranjang({bool dibungkusCard = true}) {
    if (widget.keranjang.isEmpty) {
      _itemTeratasTerakhir = null;
      _sidikIdProdukKeranjang = '';
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shopping_cart_outlined,
                size: 40, color: AppColors.borderOf(context)),
            const SizedBox(height: 8),
            Text('Belum ada produk dipilih.',
                style: TextStyle(color: AppColors.textSecondaryOf(context))),
          ],
        ),
      );
    }
    _pastikanStokKeranjangTersegar();
    // Bila hasil scan baru mengubah item teratas ketika kasir sedang berada
    // di halaman paging berikutnya, langsung kembali ke halaman pertama agar
    // item yang baru dipindai benar-benar terlihat tanpa klik tambahan.
    final itemTeratas = widget.keranjang.first;
    if (!identical(_itemTeratasTerakhir, itemTeratas)) {
      _itemTeratasTerakhir = itemTeratas;
      _halamanKeranjang = 1;
    }
    final qtyPerProdukId = <int, int>{};
    for (final baris in widget.keranjang) {
      qtyPerProdukId[baris.produk.id] =
          (qtyPerProdukId[baris.produk.id] ?? 0) + baris.jumlah;
    }
    final totalHalaman = (widget.keranjang.length / _pageSizeKeranjang)
        .ceil()
        .clamp(1, 999999)
        .toInt();
    final halaman = _halamanKeranjang.clamp(1, totalHalaman).toInt();
    final awal = (halaman - 1) * _pageSizeKeranjang;
    final itemHalamanIni =
        widget.keranjang.skip(awal).take(_pageSizeKeranjang).toList();
    final tabel = AppDataTable(
      minWidth: 620,
      columns: const [
        AppTableColumn('Item', flex: 4),
        AppTableColumn('Harga', flex: 2, align: TextAlign.right),
        AppTableColumn('Qty', width: 154, align: TextAlign.center),
        AppTableColumn('Subtotal', flex: 2, align: TextAlign.right),
      ],
      rows: itemHalamanIni
          .map((item) {
            final infoKasir = hitungInfoBarcodeDanSisaStokKasir(
              produk: item.produk,
              qtyProdukDiKeranjang: qtyPerProdukId[item.produk.id] ?? item.jumlah,
              stokCacheTerbaru: _stokCachePerProdukId[item.produk.id],
            );
            final warnaStok = (infoKasir.sisaStok ?? 0) <= 0
                ? AppColors.danger
                : ((infoKasir.sisaStok ?? 0) <= 5
                    ? AppColors.warning
                    : AppColors.success);
            return AppTableRowData(cells: [
                AppTableCell(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(item.produk.nama,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13.5)),
                          ),
                          if (infoKasir.sisaStok != null) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message:
                                  'Stok sistem: ${infoKasir.stokSistem} · Di keranjang: ${infoKasir.qtyDiKeranjang} · Sisa stok: ${infoKasir.sisaStok}',
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.latarLembut(warnaStok),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: warnaStok.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Text(
                                  infoKasir.labelSisaStok,
                                  style: TextStyle(
                                    color: warnaStok,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (infoKasir.labelBarcode.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.qr_code_2,
                                  size: 12.5,
                                  color: AppColors.textSecondaryOf(context)),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  infoKasir.labelBarcode,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.textSecondaryOf(context),
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      // Label satuan jual (Fase B) -- swa-batal bila qty
                      // dasar diubah hingga tak sejalan lagi.
                      if (item.labelSatuanJual != null)
                        Text(item.labelSatuanJual!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: AppColors.textSecondaryOf(context),
                                fontSize: 11.5)),
                      // Label kemasan (snapshot saat baris ditambah) --
                      // qty tetap satuan dasar, ini murni keterbacaan.
                      if (item.labelKemasan != null &&
                          item.labelSatuanJual == null)
                        Text(item.labelKemasan!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: AppColors.textSecondaryOf(context),
                                fontSize: 11.5)),
                      // Sub-baris ekstra terpilih -- gaya sama dgn sub-baris
                      // Diskon di bawah ini (indentasi via prefiks "+", warna
                      // sekunder supaya tetap kalah tonjol drpd nama produk).
                      for (final e in item.ekstra)
                        Text('+ ${e.nama}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: AppColors.textSecondaryOf(context),
                                fontSize: 11.5)),
                      if (item.diskon > 0)
                        Text('Diskon ${_formatRupiah.format(item.diskon)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: AppColors.warning, fontSize: 11.5)),
                      if (item.cashback > 0)
                        Text('Cashback ${_formatRupiah.format(item.cashback)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: AppColors.success, fontSize: 11.5)),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton.icon(
                            onPressed: () => _bukaPickerPromoManual(item),
                            style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(0, 28),
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap),
                            icon: Icon(
                                item.promoManual || item.diskonBebas
                                    ? Icons.sell
                                    : Icons.sell_outlined,
                                size: 14),
                            label: Text(
                              item.diskonBebas
                                  ? 'Diskon bebas ${item.diskonBebasTipe == 'PERSEN' ? '${item.diskonBebasNilai.toStringAsFixed(0)}%' : _formatRupiah.format(item.diskonBebasNilai)}'
                                  : item.promoManual
                                      ? '${_metadataPromoManual[item.promoManualAturanId]?['namaAturan'] ?? 'Promo manual'}'
                                      : 'Atur promo item',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                          if (item.promoManual || item.diskonBebas)
                            IconButton(
                              tooltip: 'Lepas promo item ini',
                              onPressed: () => _hapusPromoManualItem(item),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              icon: const Icon(Icons.close, size: 14),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                AppTableCell.text(
                    _modeLaundrySantriGratis
                        ? '-'
                        : _formatRupiah.format(item.produk.hargaJual),
                    flex: 2,
                    align: TextAlign.right),
                AppTableCell(
                  width: 154,
                  align: TextAlign.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _tombolBulat(Icons.remove, () => _ubahJumlah(item, -1)),
                      SizedBox(
                        width: 32,
                        child: Text('${item.jumlah}',
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      _tombolBulat(Icons.add, () => _ubahJumlah(item, 1)),
                      const SizedBox(width: 4),
                      _tombolQtyManual(item),
                      // Fase B: pilih satuan jual (Karung/Dus/dst) --
                      // hanya untuk produk yang punya satuan dasar.
                      if (item.produk.satuanId != null) ...[
                        const SizedBox(width: 4),
                        _tombolSatuanJual(item),
                      ],
                    ],
                  ),
                ),
                AppTableCell.text(
                    _modeLaundrySantriGratis
                        ? '${item.jumlah}x'
                        : _formatRupiah.format(item.subtotalSetelahDiskon),
                    flex: 2,
                    align: TextAlign.right,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13)),
              ]);
          })
          .toList(),
      pagination: AppTablePagination(
        halaman: halaman,
        totalHalaman: totalHalaman,
        totalData: widget.keranjang.length,
        labelData: 'item',
        onSebelumnya: halaman > 1
            ? () => setStateIfMounted(() => _halamanKeranjang = halaman - 1)
            : null,
        onBerikutnya: halaman < totalHalaman
            ? () => setStateIfMounted(() => _halamanKeranjang = halaman + 1)
            : null,
      ),
    );
    final daftar = SingleChildScrollView(child: tabel);
    if (!dibungkusCard) return daftar;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardBgOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderOf(context)),
          boxShadow: AppColors.gelap(context)
              ? const []
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        clipBehavior: Clip.antiAlias,
        child: daftar,
      ),
    );
  }

  Widget _panelCheckout({required bool samping}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.cardBgOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderOf(context)),
        boxShadow: AppColors.gelap(context)
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: Offset(samping ? -2 : 0, samping ? 0 : -2),
                )
              ],
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (Sesi.instance.modeLaundryTanpaHarga) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => LaundryPengambilanDialog.tampilkan(context),
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: const Text('Pengambilan Laundry (Scan Nota / Santri)'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            _pemilihWaktuTransaksiTertahan(),
            _pemilihMember(),
            _promoManualPicker(),
            const SizedBox(height: 8),
            // Mode transaksi hanya ditampilkan lengkap bila sedang BUKAN
            // NORMAL; saat normal cukup satu baris ringkas agar panel
            // pembayaran tidak penuh pilihan yang jarang dipakai kasir.
            if (_jenisKonsumsi != 'NORMAL' || widget.tampilkanModeTransaksi)
              DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _jenisKonsumsi,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Jenis / Mode Transaksi',
                border: _radiusInput,
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                    value: 'NORMAL',
                    child: Text('Penjualan Normal (Tidak Dibatasi)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'JAJAN_HARIAN',
                    child: Text('Jajan Harian (Kunci Maks. Rp 20.000)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'DELIVERY',
                    child: Text('Delivery (Kunci Maks. Rp 100.000)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'KEBUTUHAN',
                    child: Text('Kebutuhan (Kunci Maks. Rp 250.000)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'PRE_ORDER',
                    child: Text('Pre-Order (Tidak Dibatasi)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'MANAGER_MEAL',
                    child: Text('Manager Meal (Maks. Rp 20.000)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'CREW_MEAL',
                    child: Text('Crew Meal (Diskon 10%)',
                        overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _memproses
                  ? null
                  : (nilai) => _pilihJenisKonsumsi(nilai ?? 'NORMAL'),
            ),
            if (_batasModeTransaksiSantri > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: AppInfoBanner(
                  icon: _total > _batasModeTransaksiSantri + 0.5
                      ? Icons.lock_clock_outlined
                      : Icons.verified_user_outlined,
                  color: _total > _batasModeTransaksiSantri + 0.5
                      ? AppColors.danger
                      : AppColors.primary,
                  text: _total > _batasModeTransaksiSantri + 0.5
                      ? 'Mode ${_ringkasanModeTransaksi(_jenisKonsumsi)}: Total keranjang (${_formatRupiah.format(_total)}) melebihi batas maksimal ${_formatRupiah.format(_batasModeTransaksiSantri)}!'
                      : 'Mode ${_ringkasanModeTransaksi(_jenisKonsumsi)} aktif. Sisa kuota transaksi ini: ${_formatRupiah.format((_batasModeTransaksiSantri - _total).clamp(0, _batasModeTransaksiSantri))}.',
                ),
              )
            else if (_jenisKonsumsi == 'PRE_ORDER')
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      'Mode Pre-Order aktif: transaksi ini tidak dibatasi limit harian/mingguan.',
                      style: TextStyle(fontSize: 11, color: AppColors.success)),
                ),
              )
            else if (_jenisKonsumsi != 'NORMAL')
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      'Pilih member/PIC karyawan. Server akan memeriksa batas dan potongan kembali.',
                      style: TextStyle(fontSize: 11, color: Colors.orange)),
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _catatanPesananController,
              enabled: !_memproses,
              maxLength: 300,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Catatan Pesanan',
                hintText: 'Contoh: tanpa sambal, paha, dibungkus terpisah',
                border: _radiusInput,
                isDense: true,
              ),
            ),
            Divider(height: 1, color: AppColors.borderOf(context)),
            const SizedBox(height: 12),
            _labelBagian('Pilih metode pembayaran'),
            const SizedBox(height: 8),
            InkWell(
              // Refresh server tidak mengunci snapshot lokal yang aman.
              onTap: _pemilihCaraBayarBisaDibuka ? _pilihMetode : null,
              borderRadius: BorderRadius.circular(10),
              child: InputDecorator(
                decoration: const InputDecoration(
                    labelText: 'Metode Pembayaran - F4',
                    border: _radiusInput,
                    isDense: true),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                          _memuatCaraBayar && _caraBayarTersedia.isEmpty
                              ? 'Memuat metode...'
                              : _caraBayarTersedia.isEmpty
                                  ? (_memberTerpilih == null
                                      ? 'Tidak ada metode aktif'
                                      : 'Tidak ada metode yang diizinkan')
                                  : _splitAktif
                                      ? '${_splitBayar.length} Metode (Split)'
                                      : _caraBayarTerpilih?.nama ?? 'Pilih',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    if (_memuatCaraBayar)
                      const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                    else if (_caraBayarDikunciTipe)
                      const Icon(Icons.lock_outline, size: 18)
                    else
                      const Icon(Icons.chevron_right, size: 18),
                  ],
                ),
              ),
            ),
            if (_splitAktif) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.pageBgOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderOf(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var idx = 0; idx < _splitBayar.length; idx++)
                      Padding(
                        padding: EdgeInsets.only(top: idx == 0 ? 0 : 4),
                        child: Row(
                          children: [
                            Text(
                              '${idx + 1}. ${_splitBayar[idx].caraBayar.nama}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _splitBayar[idx].caraBayar.adalahTunai
                                    ? const Color(0xFF1B7F3B)
                                    : null,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              _formatRupiah.format(_splitBayar[idx].nominal),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _splitBayar[idx].caraBayar.adalahTunai
                                    ? const Color(0xFF1B7F3B)
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if ((_splitBayar.fold<double>(
                                    0, (s, item) => s + item.nominal) -
                                _total)
                            .abs() >=
                        1) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'Total belanja berubah — tekan F4 untuk menyesuaikan nominal split.',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.red),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (_caraBayarTersedia.isNotEmpty &&
                (_memuatCaraBayar || _caraBayarDariCache)) ...[
              const SizedBox(height: 6),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Metode tersimpan siap dipakai. Penyegaran server berjalan '
                  'di latar; saldo, PIN, dan otorisasi khusus tetap diverifikasi '
                  'sesuai aturannya.',
                  style: TextStyle(fontSize: 11, color: AppColors.info),
                ),
              ),
            ],
            if (_izinCaraBayarMemberTidakDisetel) ...[
              const SizedBox(height: 6),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Izin metode pembayaran untuk jenis member ini belum '
                  'disetel. Sementara semua metode aktif dapat dipilih; '
                  'mohon admin melengkapi konfigurasinya.',
                  style: TextStyle(fontSize: 11, color: Colors.orange),
                ),
              ),
            ],
            if (_caraBayarDikunciTipe) ...[
              const SizedBox(height: 6),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Cara pembayaran dikunci oleh Tipe Member dan dipilih otomatis.',
                  style: TextStyle(fontSize: 11, color: AppColors.success),
                ),
              ),
            ],
            if (AppProductProfile.aktif.isMitraInap) ...[
              const SizedBox(height: 8),
              _pemilihRoomCharge(),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Buat tiket dapur untuk nota ini'),
                value: _buatTiketDapur,
                onChanged: _memproses
                    ? null
                    : (v) =>
                        setStateIfMounted(() => _buatTiketDapur = v == true),
              ),
            ],
            const SizedBox(height: 12),
            Divider(height: 1, color: AppColors.borderOf(context)),
            const SizedBox(height: 12),
            if (_totalDiskon > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Diskon',
                        style: TextStyle(color: Color(0xFFC0563D))),
                    Text('-${_formatRupiah.format(_totalDiskon)}',
                        style: const TextStyle(color: Color(0xFFC0563D))),
                  ],
                ),
              ),
            if (_diskonFaktur > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                        _tipeDiskonFaktur == 'PERSEN'
                            ? 'Potongan Faktur (${_nilaiDiskonFaktur.toStringAsFixed(2).replaceFirst(RegExp(r'\.00$'), '')}%)'
                            : 'Potongan Faktur',
                        style: const TextStyle(color: Color(0xFFC0563D))),
                    Text('-${_formatRupiah.format(_diskonFaktur)}',
                        style: const TextStyle(color: Color(0xFFC0563D))),
                  ],
                ),
              ),
            if (_totalCashback > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Cashback (masuk saldo)',
                        style: TextStyle(color: Color(0xFF2E7D32))),
                    Text('+${_formatRupiah.format(_totalCashback)}',
                        style: const TextStyle(color: Color(0xFF2E7D32))),
                  ],
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Subtotal',
                    style:
                        TextStyle(color: AppColors.textSecondaryOf(context))),
                Text(_formatRupiah.format(_subtotal),
                    style:
                        TextStyle(color: AppColors.textSecondaryOf(context))),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                      'Pajak (${Sesi.instance.pajakPersen.toStringAsFixed(0)}%)',
                      style:
                          TextStyle(color: AppColors.textSecondaryOf(context))),
                  Text(_formatRupiah.format(_pajak),
                      style:
                          TextStyle(color: AppColors.textSecondaryOf(context))),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                    _modeLaundrySantriGratis ? 'Total Pakaian' : 'Total',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                Text(
                    _modeLaundrySantriGratis
                        ? '${widget.keranjang.fold<int>(0, (s, i) => s + i.jumlah)} potong'
                        : _formatRupiah.format(_total),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _memproses || widget.keranjang.isEmpty
                    ? null
                    : _aturDiskonFaktur,
                icon: const Icon(Icons.percent_outlined, size: 18),
                label: Text(_diskonFaktur > 0
                    ? 'Ubah Potongan Faktur'
                    : 'Tambah Potongan Faktur'),
              ),
            ),
            if (!_splitAktif && _metodeTunai) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: AppColors.borderOf(context)),
              const SizedBox(height: 12),
              InkWell(
                onTap: _memproses ? null : _bukaDialogUangDiterima,
                borderRadius: BorderRadius.circular(10),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Uang Diterima',
                    border: _radiusInput,
                    isDense: true,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _formatRupiah.format(_uangDiterima),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.payments_outlined,
                        size: 18,
                        color: AppColors.textSecondaryOf(context),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _memproses ? null : _bukaDialogUangDiterima,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Input Uang Diterima'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              if (_uangDiterima > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Kembalian',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        _formatRupiah.format(_kembalian.abs()),
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: _kembalian < 0
                                ? AppColors.danger
                                : AppColors.success),
                      ),
                    ],
                  ),
                ),
              if (_uangTunaiKurang)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: AppInfoBanner(
                    icon: Icons.warning_amber_outlined,
                    color: AppColors.danger,
                    text:
                        'Uang diterima kurang ${_formatRupiah.format((_total - _uangDiterima).abs())}.',
                  ),
                ),
            ],
            const SizedBox(height: 14),
            CheckboxListTile(
              value: _langsungTerlayani,
              onChanged: _memproses
                  ? null
                  : (v) =>
                      setStateIfMounted(() => _langsungTerlayani = v ?? true),
              title: const Text(
                'Langsung terlayani',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _langsungTerlayani
                    ? 'Riwayat tersimpan sebagai Terlayani'
                    : 'Riwayat tersimpan sebagai Menunggu',
              ),
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _memproses || widget.keranjang.isEmpty ? null : _tahan,
                    icon: const Icon(Icons.pause_circle_outline, size: 18),
                    label: Text(
                        widget.draftIdSumber == null
                            ? 'Tahan - F3'
                            : 'Simpan Tertahan - F3',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: _bisaBayar ? _bayar : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: _memproses
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(
                            _modeLaundrySantriGratis
                                ? 'Catat & Cetak Nota - F2'
                                : 'Bayar - F2',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _bukaDialogQtyManual(ItemKeranjang item) async {
    final jumlah = await showDialog<int>(
      context: context,
      builder: (_) => _DialogInputJumlahKeranjang(
        namaProduk: item.produk.nama,
        jumlahAwal: item.jumlah,
      ),
    );
    if (jumlah != null) _aturJumlahItem(item, jumlah);
  }

  Widget _tombolSatuanJual(ItemKeranjang item) {
    return SizedBox(
      width: 28,
      height: 28,
      child: IconButton(
        tooltip: 'Jual per satuan besar (Karung/Dus/...)',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.straighten, size: 15),
        style: IconButton.styleFrom(
          backgroundColor: AppColors.pageBgOf(context),
          foregroundColor:
              item.satuanJualKonsisten ? AppColors.success : AppColors.primary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () => _pilihSatuanJual(item),
      ),
    );
  }

  /// Pemilih satuan jual per baris (Fase B). Daftar satuan diambil dari
  /// master UOM dan disaring SEKATEGORI dengan satuan dasar produk --
  /// pratinjau konversi memakai [UomKonversi], tetapi server tetap
  /// menghitung ulang jumlah dasar miliknya sendiri saat bayar
  /// (KantinHelper.terapkanSatuanJual menimpa kiriman klien).
  Future<void> _pilihSatuanJual(ItemKeranjang item) async {
    List<Map<String, dynamic>> uom;
    try {
      // Satuan adalah data MASTER, tetapi tanpanya pemilihan satuan jual
      // mati total saat offline -- baris keranjang terkunci pada satuan
      // dasarnya. Kunci cache DIPISAH dari layar Produk: daftar di sana
      // menyertakan satuan nonaktif, dan satu kunci untuk dua konteks akan
      // menyuguhkan satuan mati sebagai pilihan jual tanpa tanda apa pun.
      final r = await MasterOffline.daftarDenganCache('uom_list',
          {'keyword': '', 'page': 1, 'page_size': 500}, 'master:uom:aktif');
      uom = ((r['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Perlu daring untuk memuat daftar satuan: $e')));
      return;
    }
    Map<String, dynamic>? dasar;
    for (final u in uom) {
      if ((u['id'] as num?)?.toInt() == item.produk.satuanId) dasar = u;
    }
    if (dasar == null || !mounted) return;
    final kategori = '${dasar['kategori'] ?? 'UNIT'}'.toUpperCase();
    final pilihanSatuan = uom
        .where((u) =>
            u['aktif'] != false &&
            (u['id'] as num?)?.toInt() != item.produk.satuanId &&
            '${u['kategori'] ?? 'UNIT'}'.toUpperCase() == kategori)
        .toList();
    if (pilihanSatuan.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Belum ada satuan lain sekategori. Tambahkan di Master Data > Satuan/UOM.')));
      return;
    }
    final qtyCtrl = TextEditingController(text: '1');
    Map<String, dynamic>? terpilih = pilihanSatuan.first;
    final jadi = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) {
          double? faktor;
          double? hasilDasar;
          double? nominalPerSatuan;
          double? totalPratinjau;
          bool packCocok = false;
          try {
            faktor =
                UomKonversi.konversi(jumlah: 1, dari: terpilih!, ke: dasar!);
            final q = double.tryParse(qtyCtrl.text.replaceAll(',', '.'));
            if (q != null && q > 0) hasilDasar = q * faktor;
            // Nominal per satuan jual (umpan balik 31-08): produk ber-Pack
            // memakai harga TETAP per pack; satuan lain diperkirakan dari
            // harga katalog. Harga grosir/pack FINAL tetap dihitung server
            // saat bayar -- kalimat helper mengatakannya apa adanya.
            packCocok = item.produk.packAktif &&
                item.produk.satuanPackId != null &&
                item.produk.satuanPackId ==
                    (terpilih!['id'] as num?)?.toInt() &&
                (item.produk.hargaPack ?? 0) > 0;
            nominalPerSatuan = packCocok
                ? item.produk.hargaPack!
                : faktor * item.produk.hargaJual;
            if (q != null && q > 0) totalPratinjau = q * nominalPerSatuan;
          } catch (_) {}
          final namaSatuanJual = '${terpilih?['nama'] ?? ''}';
          final satuanDasar =
              item.produk.satuanNama.isEmpty ? 'unit' : item.produk.satuanNama;
          final dasarTeks = hasilDasar == null
              ? ''
              : (hasilDasar == hasilDasar.roundToDouble()
                  ? '${hasilDasar.round()}'
                  : '$hasilDasar');
          return AlertDialog(
            title: Text('Satuan jual - ${item.produk.nama}'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<Map<String, dynamic>>(
                value: terpilih,
                isExpanded: true,
                items: pilihanSatuan
                    .map((u) =>
                        DropdownMenuItem(value: u, child: Text('${u['nama']}')))
                    .toList(),
                onChanged: (v) => setDialog(() => terpilih = v),
                decoration: const InputDecoration(labelText: 'Satuan'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qtyCtrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                onChanged: (_) => setDialog(() {}),
                decoration: InputDecoration(
                  labelText: 'Qty ($namaSatuanJual)',
                  helperText: hasilDasar == null
                      ? 'Masukkan qty lebih dari nol.'
                      : '= $dasarTeks $satuanDasar',
                ),
              ),
              if (nominalPerSatuan != null) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    packCocok
                        ? 'Harga pack: ${_formatRupiah.format(nominalPerSatuan)} / $namaSatuanJual'
                            '${totalPratinjau == null ? '' : ' · total ${_formatRupiah.format(totalPratinjau)}'}'
                        : 'Perkiraan ${_formatRupiah.format(nominalPerSatuan)} / $namaSatuanJual'
                            '${totalPratinjau == null ? '' : ' · total ${_formatRupiah.format(totalPratinjau)}'}',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimaryOf(c)),
                  ),
                ),
                const SizedBox(height: 2),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    packCocok
                        ? 'Harga tetap per pack dari master produk; server menetapkan ulang saat bayar.'
                        : 'Dari harga katalog. Bila ada aturan harga grosir untuk kuantitas ini, server memakai harga grosir saat keranjang dihitung ulang.',
                    style: TextStyle(
                        fontSize: 11, color: AppColors.textSecondaryOf(c)),
                  ),
                ),
              ],
            ]),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Batal')),
              FilledButton(
                  onPressed: hasilDasar == null ||
                          (hasilDasar - hasilDasar.roundToDouble()).abs() > 1e-6
                      ? null
                      : () => Navigator.pop(c, true),
                  child: const Text('Terapkan')),
            ],
          );
        },
      ),
    );
    if (jadi != true || !mounted || terpilih == null) return;
    final q = double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0;
    double faktor;
    try {
      faktor = UomKonversi.konversi(jumlah: 1, dari: terpilih!, ke: dasar);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    setStateIfMounted(() {
      item
        ..satuanJualId = (terpilih!['id'] as num?)?.toInt()
        ..satuanJualNama = '${terpilih!['nama'] ?? ''}'
        ..qtyInput = q
        ..faktorKeDasar = faktor
        ..jumlah = (q * faktor).round()
        // PDF Pack 31-08: memilih satuan PACK produk ber-Pack memakai harga
        // pack tetap sebagai pratinjau (server menimpa yang sama saat bayar).
        ..hargaPackPerDasar = (item.produk.packAktif &&
                item.produk.satuanPackId != null &&
                item.produk.satuanPackId ==
                    (terpilih!['id'] as num?)?.toInt() &&
                (item.produk.hargaPack ?? 0) > 0 &&
                faktor > 0)
            ? item.produk.hargaPack! / faktor
            : null;
      _sinkronkanUangDiterima();
    });
    _evaluasiDiskon();
    _siarkanKeranjang();
  }

  Widget _tombolQtyManual(ItemKeranjang item) {
    return SizedBox(
      width: 28,
      height: 28,
      child: IconButton(
        tooltip: 'Input qty manual',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.edit_outlined, size: 15),
        style: IconButton.styleFrom(
          backgroundColor: AppColors.pageBgOf(context),
          foregroundColor: AppColors.primary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () => _bukaDialogQtyManual(item),
      ),
    );
  }

  Widget _tombolBulat(IconData icon, VoidCallback onPressed) {
    return SizedBox(
      width: 30,
      height: 30,
      child: IconButton(
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 16),
        style: IconButton.styleFrom(
            backgroundColor: AppColors.pageBgOf(context),
            foregroundColor: AppColors.textPrimaryOf(context),
            shape: const CircleBorder()),
        onPressed: onPressed,
      ),
    );
  }
}

class _DialogInputJumlahKeranjang extends StatefulWidget {
  final String namaProduk;
  final int jumlahAwal;
  const _DialogInputJumlahKeranjang({
    required this.namaProduk,
    required this.jumlahAwal,
  });
  @override
  State<_DialogInputJumlahKeranjang> createState() =>
      _DialogInputJumlahKeranjangState();
}

class _DialogInputJumlahKeranjangState
    extends State<_DialogInputJumlahKeranjang> {
  late final TextEditingController _controller;
  String? _error;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.jumlahAwal.toString());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _terapkan() {
    final nilai = int.tryParse(_controller.text.trim());
    if (nilai == null || nilai < 1) {
      setState(() => _error = 'Qty minimal 1.');
      return;
    }
    Navigator.of(context).pop(nilai);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Input Qty Manual'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.namaProduk,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textInputAction: TextInputAction.done,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              decoration: InputDecoration(
                labelText: 'Qty',
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _terapkan(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _terapkan,
          child: const Text('Terapkan'),
        ),
      ],
    );
  }
}

/// Langkah pertama promo manual: pilih tepat satu baris keranjang. Object
/// dikembalikan berdasarkan identitas baris, sehingga dua baris produk sama
/// dengan ekstra berbeda tidak saling tertukar.
class _SheetPilihItemPromoManual extends StatelessWidget {
  final List<ItemKeranjang> daftar;
  const _SheetPilihItemPromoManual({required this.daftar});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: Icon(Icons.shopping_cart_outlined),
              title: Text('Pilih item yang akan diberi promo',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('Promo/cashback manual diterapkan per item.'),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: daftar.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = daftar[index];
                  return ListTile(
                    leading: CircleAvatar(child: Text('${index + 1}')),
                    title: Text(item.produk.nama),
                    subtitle: Text([
                      '${item.jumlah} x ${_formatRupiah.format(item.produk.hargaJual)}',
                      if (item.diskonBebas) 'Sudah memakai diskon bebas',
                      if (item.promoManual) 'Sudah memakai promo manual',
                    ].join(' - ')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pop(item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet "Promo Manual" (gap-closure "Aktivasi Manual", Fase 2 Stretch)
/// -- padanan visual `_SheetPilihEkstra` (kasir_screen.dart): daftar
/// ListTile, tap SATU baris = pilih & tutup (tanpa tombol konfirmasi
/// terpisah, sama seperti baris metode pembayaran non-split di
/// [PemilihMetodeSplit] di atas). Sumber daftar HANYA rule
/// `aktivasiManual=true` yg eligible utk minimal satu item keranjang saat
/// ini (aksi `diskon_manual_list`, sudah difilter server -- lihat JavaDoc
/// [_PanelKeranjangState._bukaPickerPromoManual]).
class _SheetPilihPromoManual extends StatelessWidget {
  final List<Map<String, dynamic>> daftar;
  final String namaItem;
  const _SheetPilihPromoManual({required this.daftar, required this.namaItem});

  String _keterangan(Map<String, dynamic> promo) {
    final persentase = (promo['persentase'] as num?)?.toDouble() ?? 0;
    final nominal = (promo['nominal'] as num?)?.toDouble() ?? 0;
    final potonganLangsung = promo['potonganLangsung'] != false;
    final besaran = persentase > 0
        ? 'Potongan ${persentase.toStringAsFixed(0)}%'
        : 'Potongan ${_formatRupiah.format(nominal)}';
    return potonganLangsung ? besaran : '$besaran (cashback)';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Row(
                  children: [
                    Icon(Icons.sell_outlined,
                        size: 18, color: AppColors.textPrimaryOf(context)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Pilih promo untuk $namaItem',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppColors.textPrimaryOf(context),
                              fontSize: 15,
                              fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: daftar.length + 1,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return ListTile(
                        leading: const Icon(Icons.percent_outlined),
                        title: const Text('Diskon Bebas'),
                        subtitle: const Text(
                            'Masukkan potongan nominal atau persentase tanpa master promo.'),
                        onTap: () => Navigator.of(context)
                            .pop(<String, dynamic>{'diskonBebas': true}),
                      );
                    }
                    final p = daftar[i - 1];
                    return ListTile(
                      leading: const Icon(Icons.sell_outlined),
                      title: Text('${p['namaAturan'] ?? ''}'),
                      subtitle: Text([
                        _keterangan(p),
                        if ('${p['keterangan'] ?? ''}'.isNotEmpty)
                          '${p['keterangan']}',
                      ].join(' - ')),
                      onTap: () => Navigator.of(context).pop(p),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dialog cari+pilih member -- online (`cari_member`) dgn fallback offline
/// ke cache lokal (CoreDb.cariAnggotaCache) bila server tak terjangkau.
/// Pemilih member bersama untuk POS dan input transaksi supervisor.
Future<Anggota?> pilihMemberPos(BuildContext context) => showDialog<Anggota>(
    context: context, builder: (_) => const _DialogPilihMember());

class _DialogPilihMember extends StatefulWidget {
  const _DialogPilihMember();

  @override
  State<_DialogPilihMember> createState() => _DialogPilihMemberState();
}

class _DialogPilihMemberState extends State<_DialogPilihMember> {
  final _controller = TextEditingController();
  Timer? _debounce;
  Timer? _penyegarTransaksiTerbaru;
  List<Anggota> _hasil = [];
  bool _mencari = false;
  bool _modeOffline = false;
  bool _transaksiTerbaru = false;

  @override
  void initState() {
    super.initState();
    _muatTransaksiTerbaru();
    // Segarkan tiap 20 detik SELAMA kotak cari masih kosong (spec §3.5) --
    // "pelanggan tadi" bisa berubah kalau kasir lain jg sedang transaksi.
    _penyegarTransaksiTerbaru =
        Timer.periodic(const Duration(seconds: 20), (_) {
      if (_controller.text.trim().isEmpty) _muatTransaksiTerbaru();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _penyegarTransaksiTerbaru?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _muatTransaksiTerbaru() async {
    try {
      final hasil = await ApiClient.instance.aksi('anggota_transaksi_terbaru',
          {'id_toko': Sesi.instance.idTokoTerpilih, 'limit': 10});
      final arr = (hasil['data'] as List?) ?? [];
      if (mounted && _controller.text.trim().isEmpty) {
        setStateIfMounted(() {
          _hasil = arr
              .map((e) => Anggota.fromJson(e as Map<String, dynamic>))
              .toList();
          _transaksiTerbaru = true;
          _modeOffline = false;
        });
      }
    } catch (_) {
      // Gagal muat "Transaksi Terbaru" (mis. offline) -- biarkan kotak cari
      // tetap kosong bukan alasan mengganggu, kasir tinggal mengetik manual.
    }
  }

  void _onBerubah(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _cari(v));
  }

  Future<void> _cari(String kataKunci) async {
    if (kataKunci.trim().length < 2) {
      if (kataKunci.trim().isEmpty) {
        await _muatTransaksiTerbaru();
      } else {
        setStateIfMounted(() => _hasil = []);
      }
      return;
    }
    setStateIfMounted(() {
      _mencari = true;
      _transaksiTerbaru = false;
    });
    try {
      final varian = PencarianNamaMemberHelper.bangunVarianKataKunci(kataKunci);
      final gabungan = <Anggota>[];
      final seenIds = <int>{};
      for (final v in varian) {
        final hasil = await ApiClient.instance.aksi('cari_member', {
          'keyword': v,
          'id_toko': Sesi.instance.idTokoTerpilih,
        });
        final arr = (hasil['member'] as List?) ?? [];
        for (final e in arr) {
          final ag = Anggota.fromJson(e as Map<String, dynamic>);
          if (seenIds.add(ag.id)) {
            gabungan.add(ag);
          }
        }
        if (gabungan.length >= 10 && v == varian.first && varian.length <= 1) {
          break;
        }
      }
      if (mounted) {
        setStateIfMounted(() {
          _hasil = gabungan;
          _modeOffline = false;
        });
      }
    } catch (_) {
      try {
        final sp = await SharedPreferences.getInstance();
        final tokoKini = '${Sesi.instance.idTokoTerpilih ?? 'semua'}';
        if (sp.getString('anggota_cache_toko_id_aktif') != tokoKini) {
          await CoreDb.instance.kosongkanAnggotaCache();
          await sp.setString('anggota_cache_toko_id_aktif', tokoKini);
        }
      } catch (_) {}
      final cache = await CoreDb.instance.cariAnggotaCache(kataKunci);
      if (mounted) {
        setStateIfMounted(() {
          _hasil = cache.map(Anggota.fromCache).toList();
          _modeOffline = true;
        });
      }
    } finally {
      if (mounted) setStateIfMounted(() => _mencari = false);
    }
  }

  Future<void> _tambahMemberBaru() async {
    final kataKunciAwal = _controller.text.trim();
    final anggota = await showDialog<Anggota>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogTambahMemberCepat(kataKunciAwal: kataKunciAwal),
    );
    if (anggota != null && mounted) Navigator.of(context).pop(anggota);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pilih Member'),
      content: SizedBox(
        width: 360,
        height: 420,
        child: Column(
          children: [
            AppSearchField(
              controller: _controller,
              hintText: 'Cari nama/kode/telepon/email...',
              autofocus: true,
              debounce: Duration.zero,
              onChanged: _onBerubah,
            ),
            if (_modeOffline)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Menampilkan data cache (offline)',
                    style: TextStyle(color: Colors.orange, fontSize: 12)),
              ),
            if (_transaksiTerbaru && _hasil.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Transaksi Terbaru',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textSecondaryOf(context)))),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: _mencari
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: _hasil.length,
                      itemBuilder: (context, i) {
                        final a = _hasil[i];
                        return ListTile(
                          leading: const Icon(Icons.person),
                          title: Text(a.nama),
                          subtitle: Text([
                            if (a.nomorBordir.trim().isNotEmpty &&
                                a.nomorBordir.trim() != '-')
                              'Bordir: ${a.nomorBordir.trim()}',
                            if (a.ghurfah.trim().isNotEmpty &&
                                a.ghurfah.trim() != '-')
                              a.ghurfah.trim(),
                            if (a.tipeNama.trim().isNotEmpty &&
                                a.tipeNama.trim() != '-')
                              a.tipeNama.trim(),
                            if (a.unit.trim().isNotEmpty &&
                                a.unit.trim() != '-')
                              a.unit.trim(),
                            if (a.kodeIdentitas.isNotEmpty) a.kodeIdentitas,
                            if (a.hp.isNotEmpty) a.hp,
                            if (a.hp.isEmpty && a.telp.isNotEmpty) a.telp,
                            if (a.email.isNotEmpty) a.email,
                          ].join(' • ')),
                          trailing: a.wajibBiometricWajah ||
                                  a.wajibBiometricFingerprint
                              ? const Icon(Icons.verified_user_outlined,
                                  size: 18, color: Colors.teal)
                              : a.wajibPin
                                  ? const Icon(Icons.pin,
                                      size: 18, color: Colors.orange)
                                  : null,
                          onTap: () => Navigator.of(context).pop(a),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
            onPressed: _tambahMemberBaru,
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Tambah Member Baru')),
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal')),
      ],
    );
  }
}

/// Dialog pendaftaran member cepat langsung dari Kasir/POS.
///
/// Menyediakan pilihan **Kategori / Tipe Member** (`tipe_anggota_list`,
/// terfilter per toko aktif dan otomatis pra-pilih **Umum**) serta **Jenis
/// Keanggotaan** (`jenis_anggota_list`, otomatis pra-pilih opsi bawaan seperti
/// `Biasa`). Apabila kasir memilih kategori sivitas internal (`Santri`/`Siswa`,
/// `Mahasiswa`, `Pejuang`/`Pegawai`, `Dosen`, `Guru`), ditampilkan pengingat
/// tata kelola divisi agar pendaftaran resmi diutamakan lewat Sekolah/Pondok,
/// Akademik, atau SDM tanpa menghalangi transaksi mendesak.
class _DialogTambahMemberCepat extends StatefulWidget {
  final String kataKunciAwal;

  const _DialogTambahMemberCepat({this.kataKunciAwal = ''});

  @override
  State<_DialogTambahMemberCepat> createState() =>
      _DialogTambahMemberCepatState();
}

class _DialogTambahMemberCepatState extends State<_DialogTambahMemberCepat> {
  final _formKey = GlobalKey<FormState>();
  final _nama = TextEditingController();
  final _hp = TextEditingController();
  bool _menyimpan = false;
  bool _memuatKategori = true;

  List<Kategori> _daftarTipe = const [];
  List<Kategori> _daftarJenis = const [];
  int? _tipeId;
  int? _jenisId;

  @override
  void initState() {
    super.initState();
    final awal = widget.kataKunciAwal.trim();
    if (awal.isNotEmpty) {
      final hanyaAngkaTelepon = RegExp(r'^[0-9+() -]{6,}$').hasMatch(awal);
      if (hanyaAngkaTelepon) {
        _hp.text = awal;
      } else {
        _nama.text = awal;
      }
    }
    _muatReferensiKategori();
  }

  /// Daftar kategori bawaan (fallback client-side) apabila server belum mengembalikan
  /// `tipe_anggota_list` (misalnya saat offline atau sebelum server memperbarui
  /// gerbang akses role kasir). ID negatif (`<= 0`) menandakan opsi panduan lokal
  /// yang tidak dikirim sebagai FK numerik mentah, melainkan menampilkan panduan
  /// alur divisi (Sekolah/Pondok, Akademik, SDM) secara konsisten.
  static final List<Kategori> _fallbackKategoriKasir = [
    Kategori(
      id: 0,
      nama: 'Umum (Pelanggan Toko)',
      defaultKasir: true,
      kategoriSivitas: false,
      wajibHp: true,
    ),
    Kategori(
      id: -101,
      nama: 'Santri / Siswa (Melalui Divisi Sekolah / Pondok)',
      kategoriSivitas: true,
      wajibHp: false,
    ),
    Kategori(
      id: -102,
      nama: 'Pejuang / Pegawai (Melalui Divisi SDM)',
      kategoriSivitas: true,
      wajibHp: true,
    ),
    Kategori(
      id: -103,
      nama: 'Mahasiswa (Melalui Divisi Akademik)',
      kategoriSivitas: true,
      wajibHp: false,
    ),
    Kategori(
      id: -104,
      nama: 'Guru / Ustadz (Melalui Divisi Sekolah / SDM)',
      kategoriSivitas: true,
      wajibHp: true,
    ),
    Kategori(
      id: -105,
      nama: 'Dosen (Melalui Divisi Akademik / SDM)',
      kategoriSivitas: true,
      wajibHp: true,
    ),
  ];

  Future<void> _muatReferensiKategori() async {
    final idToko = Sesi.instance.idTokoTerpilih;
    List<Kategori> tipe = const [];
    List<Kategori> jenis = const [];
    try {
      final resTipe = await MasterOffline.daftarDenganCache(
        'tipe_anggota_list',
        {if (idToko != null) 'toko_id': idToko},
        'master:tipe_anggota_pilihan_kasir:${idToko ?? 0}',
      );
      tipe = ((resTipe['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Kategori.fromJson(Map<String, dynamic>.from(e)))
          .where((k) => k.id > 0 && k.nama.trim().isNotEmpty)
          .toList();
    } catch (_) {
      try {
        final fallback = await MasterOffline.daftarDenganCache(
          'tipe_anggota_list',
          const {},
          'master:tipe_anggota_pilihan',
        );
        tipe = ((fallback['data'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Kategori.fromJson(Map<String, dynamic>.from(e)))
            .where((k) => k.id > 0 && k.nama.trim().isNotEmpty)
            .toList();
      } catch (_) {}
    }

    if (tipe.isEmpty) {
      tipe = _fallbackKategoriKasir;
    }

    try {
      final resJenis = await MasterOffline.daftarDenganCache(
        'jenis_anggota_list',
        const {},
        'master:jenis_anggota_pilihan',
      );
      jenis = ((resJenis['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Kategori.fromJson(Map<String, dynamic>.from(e)))
          .where((k) => k.id > 0 && k.nama.trim().isNotEmpty)
          .toList();
    } catch (_) {}

    if (!mounted) return;
    int? defaultTipeId;
    for (final t in tipe) {
      if (t.defaultKasir || t.nama.trim().toLowerCase() == 'umum') {
        defaultTipeId = t.id;
        break;
      }
    }
    defaultTipeId ??= tipe.isNotEmpty ? tipe.first.id : null;

    int? defaultJenisId;
    for (final j in jenis) {
      if (j.dipilih || j.nama.trim().toLowerCase() == 'biasa') {
        defaultJenisId = j.id;
        break;
      }
    }
    defaultJenisId ??= jenis.isNotEmpty ? jenis.first.id : null;

    setStateIfMounted(() {
      _daftarTipe = tipe;
      _daftarJenis = jenis;
      _tipeId = defaultTipeId;
      _jenisId = defaultJenisId;
      _memuatKategori = false;
    });
  }

  Kategori? get _tipeTerpilih {
    if (_tipeId == null) return null;
    for (final t in _daftarTipe) {
      if (t.id == _tipeId) return t;
    }
    return null;
  }

  bool get _adalahKategoriSivitas {
    final t = _tipeTerpilih;
    if (t == null) return false;
    if (t.kategoriSivitas) return true;
    final n = t.nama.trim().toLowerCase();
    return n.contains('siswa') ||
        n.contains('santri') ||
        n.contains('mahasiswa') ||
        n.contains('pegawai') ||
        n.contains('pejuang') ||
        n.contains('dosen') ||
        n.contains('guru');
  }

  bool get _wajibHpEfektif {
    final t = _tipeTerpilih;
    if (t != null && t.wajibHp != null) return t.wajibHp!;
    if (t == null) return true;
    final n = t.nama.trim().toLowerCase();
    if (n.contains('siswa') || n.contains('santri') || n.contains('mahasiswa')) {
      return false;
    }
    return true;
  }

  @override
  void dispose() {
    _nama.dispose();
    _hp.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _menyimpan = true);
    try {
      final body = <String, dynamic>{
        'nama': _nama.text.trim(),
        'hp': _hp.text.trim(),
        if (_tipeId != null && _tipeId! > 0)
          'tipe_anggota_koperasi_id': _tipeId,
        if (_jenisId != null && _jenisId! > 0)
          'jenis_anggota_koperasi_id': _jenisId,
        if (Sesi.instance.idTokoTerpilih != null)
          'toko_id': Sesi.instance.idTokoTerpilih,
      };
      // Alur "lokal dulu" ber-indikator animasi (prosesSimpanMaster) -- dialog
      // proses tampil di atas dialog tambah-member kasir (memang diinginkan).
      final hasil = await prosesSimpanMaster(
        context,
        aksi: 'anggota_simpan_cepat',
        body: body,
        kunci: 'anggota:baru:${DateTime.now().microsecondsSinceEpoch}',
        cacheKey: 'master:anggota',
        rowLokal: body,
      );
      if (hasil['offline'] == true) {
        // Belum ada id dari server -- member tersimpan lokal tapi belum bisa
        // dipilih utk transaksi ini; tutup dialog tanpa memilih member.
        if (!mounted) return;
        Navigator.of(context).pop();
        return;
      }
      final raw = hasil['member'];
      if (raw is! Map) {
        throw const FormatException('Data member tidak tersedia pada balasan.');
      }
      final anggota = Anggota.fromJson(Map<String, dynamic>.from(raw));
      if (!mounted) return;
      final sudahAda = hasil['dipakaiYangSudahAda'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(sudahAda
            ? 'Nomor sudah terdaftar. Member ${anggota.nama} dipilih; tidak dibuat duplikat.'
            : 'Member ${anggota.nama} (${anggota.tipeNama.isNotEmpty && anggota.tipeNama != '-' ? anggota.tipeNama : 'Umum'}) berhasil ditambahkan.'),
      ));
      Navigator.of(context).pop(anggota);
    } catch (e) {
      if (mounted) {
        await tampilkanKesalahan(context, e is ApiException ? e.info : e,
            aktivitas: 'menambahkan member');
      }
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wajibHp = _wajibHpEfektif;
    return AlertDialog(
      title: const Text('Tambah Member Baru'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Pilih kategori member dan isi identitas dasar. Jika nomor telepon sudah terdaftar, aplikasi otomatis memilih member lama agar tidak terjadi data ganda.',
                ),
                const SizedBox(height: 16),
                if (_memuatKategori)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                DropdownButtonFormField<int?>(
                  value: _daftarTipe.any((t) => t.id == _tipeId) ? _tipeId : null,
                  decoration: const InputDecoration(
                    labelText: 'Kategori / Tipe Member *',
                    prefixIcon: Icon(Icons.category_outlined),
                  ),
                  items: _daftarTipe.isEmpty
                      ? const [
                          DropdownMenuItem<int?>(
                            value: null,
                            child: Text('Umum (Otomatis)'),
                          ),
                        ]
                      : _daftarTipe
                          .map((t) => DropdownMenuItem<int?>(
                                value: t.id,
                                child: Text(t.nama),
                              ))
                          .toList(),
                  onChanged: _menyimpan
                      ? null
                      : (v) => setStateIfMounted(() => _tipeId = v),
                ),
                if (_adalahKategoriSivitas) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: Colors.amber.shade700.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline,
                            size: 18, color: Colors.amber.shade900),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Catatan Alur Divisi: Pendaftaran resmi Santri/Siswa dianjurkan melalui Divisi Sekolah/Pondok, Mahasiswa melalui Akademik, dan Pejuang/Pegawai melalui Divisi SDM agar otomatis tersinkron. Untuk pelanggan toko biasa, pilih kategori Umum.',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: AppColors.textPrimaryOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_daftarJenis.length > 1) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    value:
                        _daftarJenis.any((j) => j.id == _jenisId) ? _jenisId : null,
                    decoration: const InputDecoration(
                      labelText: 'Jenis Keanggotaan',
                      prefixIcon: Icon(Icons.card_membership_outlined),
                    ),
                    items: _daftarJenis
                        .map((j) => DropdownMenuItem<int?>(
                              value: j.id,
                              child: Text(j.nama),
                            ))
                        .toList(),
                    onChanged: _menyimpan
                        ? null
                        : (v) => setStateIfMounted(() => _jenisId = v),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _nama,
                  autofocus: _nama.text.isEmpty,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Nama Member *',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Nama member wajib diisi.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _hp,
                  autofocus: _nama.text.isNotEmpty && _hp.text.isEmpty,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9+() -]')),
                  ],
                  decoration: InputDecoration(
                    labelText: wajibHp
                        ? 'Nomor Telepon / WhatsApp *'
                        : 'Nomor Telepon / WhatsApp (opsional untuk kategori ini)',
                    hintText: 'Contoh: 081234567890',
                    prefixIcon: const Icon(Icons.phone_outlined),
                  ),
                  validator: (v) {
                    final digit = (v ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                    if (digit.isEmpty) {
                      return wajibHp ? 'Nomor telepon wajib diisi.' : null;
                    }
                    if (digit.length < 9 || digit.length > 16) {
                      return 'Nomor telepon belum valid.';
                    }
                    return null;
                  },
                  onFieldSubmitted: (_) {
                    if (!_menyimpan) _simpan();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _menyimpan ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton.icon(
          onPressed: _menyimpan ? null : _simpan,
          icon: _menyimpan
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: Text(_menyimpan ? 'Menyimpan...' : 'Simpan & Pilih'),
        ),
      ],
    );
  }
}

class _DialogUangDiterima extends StatefulWidget {
  final double nilaiAwal;
  final double total;

  const _DialogUangDiterima({
    required this.nilaiAwal,
    required this.total,
  });

  @override
  State<_DialogUangDiterima> createState() => _DialogUangDiterimaState();
}

class _DialogUangDiterimaState extends State<_DialogUangDiterima> {
  static const _nominalCepat = <int>[
    5000,
    10000,
    15000,
    20000,
    25000,
    30000,
    50000,
    75000,
    100000,
    150000,
    200000,
    250000,
    300000,
    500000,
    750000,
    1000000,
  ];

  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final nilai =
        widget.nilaiAwal > 0 ? widget.nilaiAwal : widget.total.ceilToDouble();
    _controller = TextEditingController(
      text: nilai <= 0 ? '' : nilai.toStringAsFixed(0),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _nilai {
    final teks = _controller.text.replaceAll(RegExp(r'[^0-9]'), '');
    return double.tryParse(teks) ?? 0;
  }

  /// Tampilan ribuan pada kolom Nominal Uang (33000 -> 33.000) supaya angka
  /// yang diketik kasir mudah dibaca dan tidak tertukar nol. Isi kolom tetap
  /// digit murni; pemformatan hanya pada teks yang ditampilkan.
  String _formatPemisah(String digit) {
    final bersih = digit.replaceAll(RegExp(r'[^0-9]'), '');
    if (bersih.isEmpty) return '';
    final buffer = StringBuffer();
    for (var i = 0; i < bersih.length; i++) {
      final posisiDariBelakang = bersih.length - i;
      if (i > 0 && posisiDariBelakang % 3 == 0) buffer.write('.');
      buffer.write(bersih[i]);
    }
    return buffer.toString();
  }

  void _pilihNominal(int nominal) {
    setState(() {
      _controller.text = nominal.toString();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  void _simpan() => Navigator.of(context).pop(_nilai);

  @override
  Widget build(BuildContext context) {
    final nilai = _nilai;
    final kembalian = nilai - widget.total;
    return AlertDialog(
      title: const Text('Uang Diterima'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Nominal Uang',
                prefixText: 'Rp ',
                border: const OutlineInputBorder(),
                helperText: _nilai > 0
                    ? 'Terketik: ${_formatPemisah(_nilai.toStringAsFixed(0))}'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _simpan(),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final jumlahKolom = constraints.maxWidth >= 480 ? 4 : 3;
                final lebarTombol =
                    (constraints.maxWidth - ((jumlahKolom - 1) * 8)) /
                        jumlahKolom;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _nominalCepat
                      .map(
                        (nominal) => SizedBox(
                          width: lebarTombol,
                          child: OutlinedButton(
                            onPressed: () => _pilihNominal(nominal),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(_formatRupiah.format(nominal)),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Total',
                  style: TextStyle(color: AppColors.textSecondaryOf(context)),
                ),
                Text(
                  _formatRupiah.format(widget.total),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  kembalian < 0 ? 'Kurang' : 'Kembalian',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  _formatRupiah.format(kembalian.abs()),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: kembalian < 0 ? AppColors.danger : AppColors.success,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _simpan,
          child: const Text('Gunakan Nominal'),
        ),
      ],
    );
  }
}

/// Dialog input PIN -- gerbang wajib sebelum Bayar bila member.wajibPin.
/// Dijalankan langsung di HP kasir (tanpa jalur "layar pelanggan"/monitor
/// kedua milik versi Desktop -- pada HP satu layar memang cukup begini).
class _DialogMasukkanPin extends StatefulWidget {
  const _DialogMasukkanPin();

  @override
  State<_DialogMasukkanPin> createState() => _DialogMasukkanPinState();
}

class _DialogMasukkanPinState extends State<_DialogMasukkanPin> {
  final _controller = TextEditingController();

  void _tekanAngka(String angka) {
    // Aturan PIN member 6-8 angka (sama dengan server). Dulu batasnya 12 sehingga
    // kasir bisa mengetik PIN yang pasti ditolak server tanpa penjelasan.
    if (_controller.text.length >= 8) return;
    setState(() => _controller.text += angka);
  }

  void _hapusSatu() {
    if (_controller.text.isEmpty) return;
    setState(() => _controller.text =
        _controller.text.substring(0, _controller.text.length - 1));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Masukkan PIN Member'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(8),
              ],
              decoration: const InputDecoration(
                labelText: 'PIN numerik (6-8 angka)',
                helperText: 'Masukkan 6 sampai 8 angka sesuai PIN member.',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (v) =>
                  v.isEmpty ? null : Navigator.of(context).pop(v.trim()),
            ),
            const SizedBox(height: 16),
            GridView.count(
              shrinkWrap: true,
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.75,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final angka in const [
                  '1',
                  '2',
                  '3',
                  '4',
                  '5',
                  '6',
                  '7',
                  '8',
                  '9'
                ])
                  FilledButton.tonal(
                    onPressed: () => _tekanAngka(angka),
                    child: Text(angka),
                  ),
                OutlinedButton(
                  onPressed: _controller.text.isEmpty
                      ? null
                      : () => setState(() => _controller.clear()),
                  child: const Text('C'),
                ),
                FilledButton.tonal(
                  onPressed: () => _tekanAngka('0'),
                  child: const Text('0'),
                ),
                OutlinedButton(
                  onPressed: _controller.text.isEmpty ? null : _hapusSatu,
                  child: const Icon(Icons.backspace_outlined),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal')),
        ElevatedButton(
            onPressed: _controller.text.isEmpty
                ? null
                : () => Navigator.of(context).pop(_controller.text.trim()),
            child: const Text('Verifikasi')),
      ],
    );
  }
}

/// Informasi Barcode dan Sisa Stok yang ditampilkan KHUSUS pada layar transaksi
/// Kasir (`PanelKeranjang`) -- tidak pernah ikut disiarkan ke Layar Pelanggan
/// (`LayarPelangganBroadcaster`) maupun struk cetak (`StrukScreen`).
@visibleForTesting
({
  String labelBarcode,
  int? stokSistem,
  int qtyDiKeranjang,
  int? sisaStok,
  String labelSisaStok,
}) hitungInfoBarcodeDanSisaStokKasir({
  required Produk produk,
  required int qtyProdukDiKeranjang,
  int? stokCacheTerbaru,
}) {
  final bc = produk.barcode.trim();
  final kd = produk.kode.trim();
  final labelBarcode = bc.isNotEmpty ? bc : kd;

  final int? stokBasis = stokCacheTerbaru ??
      (produk.stok >= 999999 ? null : produk.stok);
  final int? sisa =
      stokBasis == null ? null : (stokBasis - qtyProdukDiKeranjang);
  final uom = produk.satuanNama.trim();
  final uomPendek =
      (uom.isNotEmpty && uom.length <= 8) ? ' $uom' : '';
  final labelSisa =
      sisa == null ? '' : 'Sisa Stok: $sisa$uomPendek';
  return (
    labelBarcode: labelBarcode,
    stokSistem: stokBasis,
    qtyDiKeranjang: qtyProdukDiKeranjang,
    sisaStok: sisa,
    labelSisaStok: labelSisa,
  );
}
