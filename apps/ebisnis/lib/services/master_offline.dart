import 'dart:async';
import 'dart:convert';

import 'package:core_db/core_db.dart';
import 'package:flutter/foundation.dart';

import '../api_client.dart';

List<dynamic>? _uraiSnapshotDaftar(String mentah) {
  try {
    final hasil = jsonDecode(mentah);
    return hasil is List ? hasil : null;
  } catch (_) {
    return null;
  }
}

/// Fase sinkronisasi utk indikator UI (lihat IndikatorSinkronMaster).
enum FaseSinkron { diam, adaAntrean, mengirim, baruTersinkron, adaGagal }

/// Snapshot status sinkron master -- immutable supaya ValueNotifier terpicu.
class StatusSinkronMaster {
  final FaseSinkron fase;
  final int antrean;
  final int gagal;
  const StatusSinkronMaster(this.fase, this.antrean, this.gagal);

  @override
  bool operator ==(Object other) =>
      other is StatusSinkronMaster &&
      other.fase == fase &&
      other.antrean == antrean &&
      other.gagal == gagal;

  @override
  int get hashCode => Object.hash(fase, antrean, gagal);
}

/// <h3>Offline-first CRUD data MASTER (anggota, produk, jenis produk, dst).</h3>
///
/// Pola lama [simpanAtauAntre] mencoba server dulu; bila kegagalan teknis
/// ([dapatDicobaUlang]) mutasi diantre di tabel `outbox_master` (core_db
/// v10, coalesce per [kunci] -- edit berulang baris yang sama saat offline
/// hanya menyisakan payload terakhir) lalu dikirim ulang di latar oleh
/// [flush] (timer periodik + segera setelah antre). Penolakan BISNIS server
/// tidak pernah diantre -- dilempar lagi supaya user membaca pesannya.
///
/// Sisi baca: [daftarDenganCache] menyimpan snapshot daftar ke
/// `cache_referensi` setiap fetch sukses dan menyajikannya kembali saat
/// offline; [terapkanLokal] meng-update snapshot itu optimistis begitu ada
/// mutasi offline sehingga user langsung melihat hasil editnya di tabel.
///
/// [status] (ValueNotifier) menggerakkan indikator animasi: badge antrean ->
/// ikon berputar saat kirim -> centang "tersinkron" sesaat setelah sukses.
///
/// CATATAN duplikasi: replay `*_simpan` ber-`id` idempoten (update). Create
/// baru mengandalkan penolakan duplikat-nama di server (pola master AIS);
/// baris antrean yang ditolak ditandai GAGAL permanen dan tampil di badge.
/// Status satu BARIS master utk indikator per-baris di tabel
/// (lihat IndikatorBarisSinkron).
enum StatusBarisSinkron { menunggu, gagal, baruTersinkron }

class MasterOffline {
  MasterOffline._();

  /// Penolakan yang pasti tidak akan pulih hanya dengan mengirim payload yang
  /// sama. Daftar ini sengaja tertutup: kode baru/asing dianggap gangguan
  /// teknis supaya perubahan lokal tidak hilang karena server lama membungkus
  /// exception database sebagai HTTP 200 + SERVER_ERROR.
  static const Set<String> kodePenolakanPermanen = {
    'DATA_TIDAK_LENGKAP',
    'VALIDASI_GAGAL',
    'TIDAK_DITEMUKAN',
    'AKSES_DITOLAK',
    'TIDAK_BERWENANG',
    'DUPLIKAT_DATA',
    'DUPLIKAT_KODE',
    'DUPLIKAT_BARCODE',
  };

  /// True bila kegagalan layak dicoba lagi dengan client_mutation_id yang
  /// sama. HTTP 5xx, timeout, jawaban non-JSON, SERVER_ERROR, dan kode server
  /// baru termasuk gangguan teknis. Hanya kode bisnis di atas yang permanen.
  static bool dapatDicobaUlang(Object error) {
    if (error is! ApiException) return true;
    if (error.statusHttp == 401 || error.statusHttp == 403) return false;
    if (error.offline ||
        error.statusHttp == 408 ||
        error.statusHttp == 429 ||
        (error.statusHttp ?? 0) >= 500) {
      return true;
    }
    final kode = (error.kode ?? '').trim().toUpperCase();
    // Respons endpoint lama sering mengirim HTTP 200 + status error TANPA
    // kode. Tidak aman menyimpulkan itu validasi bisnis: insiden FK pemasok
    // produk juga berbentuk demikian. Default tanpa/asing kode = retry.
    if (kode.isEmpty) return true;
    return !kodePenolakanPermanen.contains(kode);
  }

  static final ValueNotifier<StatusSinkronMaster> status =
      ValueNotifier<StatusSinkronMaster>(
          const StatusSinkronMaster(FaseSinkron.diam, 0, 0));

  /// Berubah setiap ada pergeseran status per-baris (antre/sukses/gagal) --
  /// murah didengarkan oleh banyak baris tabel sekaligus.
  static final ValueNotifier<int> revisiBaris = ValueNotifier<int>(0);

  // kunci -> PENDING | GAGAL (cermin outbox; dihidrasi ulang dari DB).
  static final Map<String, String> _statusBaris = <String, String>{};
  // kunci yang BARU SAJA terbukti sampai server -> centang animasi sesaat.
  static final Set<String> _barisBaruSukses = <String>{};
  static final Map<String, Timer> _timerHapusSukses = <String, Timer>{};

  /// Lama centang per-baris tampil sebelum memudar.
  static const Duration durasiCentangBaris = Duration(seconds: 4);

  static Timer? _timer;
  static bool _sedangFlush = false;
  static Timer? _timerKembaliDiam;

  /// Status baris utk [kunci] ('entitas:id' / '_kunci' pada baris cache),
  /// null bila baris tidak sedang antre/gagal/baru-tersinkron.
  static StatusBarisSinkron? statusBaris(String kunci) {
    if (_barisBaruSukses.contains(kunci)) {
      return StatusBarisSinkron.baruTersinkron;
    }
    switch (_statusBaris[kunci]) {
      case 'PENDING':
        return StatusBarisSinkron.menunggu;
      case 'GAGAL':
        return StatusBarisSinkron.gagal;
    }
    return null;
  }

  static void _tandaiBarisMenunggu(String? kunci) {
    if (kunci == null) return;
    _statusBaris[kunci] = 'PENDING';
    revisiBaris.value++;
  }

  static void _tandaiBarisGagal(String? kunci) {
    if (kunci == null) return;
    _statusBaris[kunci] = 'GAGAL';
    revisiBaris.value++;
  }

  static void _tandaiBarisSukses(String? kunci) {
    if (kunci == null) return;
    _statusBaris.remove(kunci);
    _barisBaruSukses.add(kunci);
    revisiBaris.value++;
    _timerHapusSukses[kunci]?.cancel();
    _timerHapusSukses[kunci] = Timer(durasiCentangBaris, () {
      _barisBaruSukses.remove(kunci);
      _timerHapusSukses.remove(kunci);
      revisiBaris.value++;
    });
  }

  /// Utk widget test: suntik status baris tanpa DB/jaringan.
  @visibleForTesting
  static void aturStatusBarisUntukTest(String kunci, String? status,
      {bool baruSukses = false}) {
    if (status == null) {
      _statusBaris.remove(kunci);
    } else {
      _statusBaris[kunci] = status;
    }
    if (baruSukses) {
      _barisBaruSukses.add(kunci);
    } else {
      _barisBaruSukses.remove(kunci);
    }
    revisiBaris.value++;
  }

  /// Interval retry latar (permintaan bisnis: +-5 menit sekali). Publik agar
  /// test bisa memeriksa kontraknya. Timer BERHENTI otomatis saat antrean
  /// kosong (lihat _muatUlangHitungan) dan hidup lagi begitu ada yang antre.
  static const Duration intervalFlush = Duration(minutes: 5);

  /// Mulai flush periodik (idempoten; dipanggil dari indikator/layar mana pun).
  static void pastikanTimer() {
    _timer ??= Timer.periodic(intervalFlush, (_) => flush());
    unawaited(_muatUlangHitunganAman());
  }

  static Future<void> _muatUlangHitunganAman({FaseSinkron? paksaFase}) async {
    try {
      await _muatUlangHitungan(paksaFase: paksaFase);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('MasterOffline._muatUlangHitunganAman dilewati: $e');
      }
    }
  }

  /// Hentikan timer (utk test / logout).
  @visibleForTesting
  static void hentikanTimer() {
    _timer?.cancel();
    _timer = null;
  }

  static Future<void> _muatUlangHitungan({FaseSinkron? paksaFase}) async {
    final pending = await CoreDb.instance.outboxMasterPending();
    final gagalRows = await CoreDb.instance.outboxMasterGagal(batas: 500);
    final antrean = pending.length;
    final gagal = gagalRows.length;
    final fase = paksaFase ??
        (antrean > 0
            ? FaseSinkron.adaAntrean
            : gagal > 0
                ? FaseSinkron.adaGagal
                : FaseSinkron.diam);
    status.value = StatusSinkronMaster(fase, antrean, gagal);
    // Antrean kosong = tidak ada yang perlu dikirim ulang -> hentikan timer
    // (pengecekan berhenti otomatis; hidup lagi lewat pastikanTimer saat ada
    // mutasi baru yang diantre atau layar master dibuka).
    if (antrean == 0 && paksaFase == null) {
      _timer?.cancel();
      _timer = null;
    }
    // Hidrasi status per-baris dari DB (bertahan melewati restart aplikasi).
    final baru = <String, String>{
      for (final r in pending)
        if (r['kunci'] != null) '${r['kunci']}': 'PENDING',
      for (final r in gagalRows)
        if (r['kunci'] != null) '${r['kunci']}': 'GAGAL',
    };
    if (!mapEquals(baru, _statusBaris)) {
      _statusBaris
        ..clear()
        ..addAll(baru);
      revisiBaris.value++;
    }
  }

  /// Jalur kompatibilitas programatik yang tetap LOCAL-FIRST: tulis outbox
  /// lebih dahulu, lalu coba kirim baris yang sama. Form interaktif sebaiknya
  /// memakai `prosesSimpanMaster` agar tahapannya terlihat oleh pengguna;
  /// pemanggil programatik mendapat jaminan urutan penyimpanan yang sama.
  ///
  /// [kunci] identitas baris utk coalesce, mis. `'produk:123'` (edit) atau
  /// `'produk:baru:<stempel>'` (create -- unik per draf). [cacheKey] +
  /// [rowLokal] opsional: bila offline, baris diterapkan optimistis ke
  /// snapshot daftar sehingga tabel langsung memperlihatkan perubahan;
  /// [hapusLokal] true berarti baris dihapus dari snapshot (utk aksi hapus,
  /// cocokkan lewat kolom 'id' di [rowLokal]).
  static Future<Map<String, dynamic>> simpanAtauAntre(
    String aksi,
    Map<String, dynamic> body, {
    String? kunci,
    String? cacheKey,
    Map<String, dynamic>? rowLokal,
    bool hapusLokal = false,
  }) async {
    final idAntrean = await antreLokal(
      aksi,
      body,
      kunci: kunci,
      cacheKey: cacheKey,
      rowLokal: rowLokal,
      hapusLokal: hapusLokal,
    );
    try {
      return await kirimSatuAntrean(idAntrean, aksi, kunci: kunci);
    } on ApiException catch (e) {
      if (!dapatDicobaUlang(e)) {
        // Baris sudah ditandai GAGAL oleh kirimSatuAntrean dan snapshot lokal
        // tetap ada agar pengguna dapat memperbaikinya tanpa kehilangan isian.
        rethrow;
      }
      return {'status': 'success', 'offline': true};
    }
  }

  /// LANGKAH 1 alur "simpan lokal dulu" (dialog TombolSimpan/prosesSimpan):
  /// tulis mutasi ke antrean + terapkan optimistis ke snapshot daftar, TANPA
  /// menyentuh jaringan. Return id baris antrean utk [kirimSatuAntrean].
  static Future<int> antreLokal(
    String aksi,
    Map<String, dynamic> body, {
    String? kunci,
    String? cacheKey,
    Map<String, dynamic>? rowLokal,
    bool hapusLokal = false,
    int? idLokal,
    String entitas = 'master',
  }) async {
    pastikanTimer();
    final antreBody = <String, dynamic>{
      ...body,
      'client_mutation_id':
          '${kunci ?? aksi}:${DateTime.now().microsecondsSinceEpoch}',
      // Baris BARU yang dibuat offline membawa id sementaranya sendiri supaya
      // pasangannya bisa dicatat begitu server memberi id sungguhan.
      if (idLokal != null) 'id_lokal': idLokal,
    };
    if (idLokal != null) {
      await CoreDb.instance.idSementaraCatat(idLokal, entitas);
    }
    final id = await CoreDb.instance
        .outboxMasterTambah(aksi, kunci, jsonEncode(antreBody));
    if (cacheKey != null && rowLokal != null) {
      try {
        await terapkanLokal(cacheKey, rowLokal,
            hapus: hapusLokal, kunci: kunci);
      } catch (e) {
        // Mutasi utama SUDAH aman tercatat di `outbox_master`. Kegagalan
        // memperbarui snapshot daftar tampilan tidak boleh menggagalkan
        // langkah pengiriman ke server.
        if (kDebugMode) {
          debugPrint('MasterOffline.antreLokal terapkanLokal dilewati: $e');
        }
      }
    }
    _tandaiBarisMenunggu(kunci);
    await _muatUlangHitunganAman();
    return id;
  }

  /// Jaring pengaman terpusat apabila penyimpanan lokal SQLite mengalami
  /// kendala tak terduga padahal jaringan ke server aktif, sehingga pekerjaan
  /// pengguna tetap tersimpan ke server pusat tanpa memanggil `ApiClient`
  /// langsung dari layar UI.
  static Future<Map<String, dynamic>> kirimDaruratKeServer(
    String aksi,
    Map<String, dynamic> body, {
    Duration batasTunggu = const Duration(seconds: 25),
  }) {
    return ApiClient.instance.aksi(aksi, body).timeout(batasTunggu);
  }

  /// LANGKAH 2 alur "simpan lokal dulu": coba kirim SATU baris antrean itu
  /// segera. Sukses -> baris ditandai SYNCED + centang per-baris, return
  /// respons server. Gangguan teknis -> percobaan dicatat, lempar ulang (baris
  /// tetap PENDING; pemanggil menutup jendela). Penolakan BISNIS -> baris
  /// ditandai GAGAL tetapi TIDAK dihapus, sehingga perubahan lokal tetap
  /// terlindungi dan user dapat memperbaiki/mengirim ulang dengan jejak jelas.
  static Future<Map<String, dynamic>> kirimSatuAntrean(
      int idAntrean, String aksi,
      {String? kunci}) async {
    try {
      final row = await CoreDb.instance.outboxMasterDenganId(idAntrean);
      if (row == null || '${row['status'] ?? ''}' != 'PENDING') {
        // Coalesce dapat mengganti edit lama dengan edit lebih baru sebelum
        // percobaan jaringan dimulai. Jangan pernah mengirim payload lama yang
        // sudah tidak menjadi sumber kebenaran lokal.
        throw ApiException(
          'Perubahan lokal sudah digantikan versi yang lebih baru dan akan '
          'dikirim dari antrean terbaru.',
          offline: true,
          aktivitas: aksi,
        );
      }
      Map<String, dynamic> payload;
      try {
        payload = Map<String, dynamic>.from(
            jsonDecode('${row['payload_json']}') as Map);
      } catch (e) {
        await CoreDb.instance
            .outboxMasterTandaiGagal(idAntrean, 'Payload lokal rusak: $e');
        throw ApiException(
          'Perubahan lokal tidak dapat dibaca. Periksa Riwayat Sinkronisasi.',
          aktivitas: aksi,
          kode: 'DATA_TIDAK_LENGKAP',
        );
      }
      // Rujukan ke baris yang dibuat offline ditukar dgn id server yang sudah ada;
      // bila pembuatnya belum terkirim, kiriman ini ditahan (tetap antre).
      final peta = await CoreDb.instance.idSementaraTerpetakan();
      final siap = await tukarIdSementara(payload, peta);
      if (siap == null) {
        throw ApiException(
            'Menunggu data induk yang dibuat offline selesai terkirim.',
            offline: true,
            aktivitas: aksi);
      }
      final hasil = await ApiClient.instance.aksi(aksi, siap);
      await _terapkanEfekRespons(aksi, siap, hasil);
      await _catatPemetaan(siap, hasil);
      final idHasil = hasil['id'];
      if (idHasil != null) {
        await CoreDb.instance.outboxMasterSimpanHasilServer(
          idAntrean,
          <String, Object?>{'id': idHasil},
        );
      }
      await CoreDb.instance.outboxMasterTandaiSukses(idAntrean);
      _tandaiBarisSukses(kunci);
      await _muatUlangHitungan();
      // Server terbukti terjangkau -- sekalian kosongkan antrean lama.
      unawaited(flush());
      return hasil;
    } on ApiException catch (e) {
      if (dapatDicobaUlang(e)) {
        await CoreDb.instance.outboxMasterCatatPercobaan(idAntrean, e.pesan);
        await _muatUlangHitungan();
        rethrow;
      }
      if (aksi == 'kulakan_faktur_simpan' &&
          (e.kode ?? '').trim().toUpperCase() == 'DUPLIKAT_KODE') {
        await _bersihkanDrafKulakanDuplikatLokal(kunci);
      }
      await CoreDb.instance.outboxMasterTandaiGagal(idAntrean, e.pesan);
      _tandaiBarisGagal(kunci);
      await _muatUlangHitungan();
      rethrow;
    }
  }

  // ==================== ID SEMENTARA UNTUK BARIS OFFLINE ====================
  //
  // Baris master yang dibuat saat offline belum punya id server, padahal baris lain
  // bisa langsung menunjuknya (Penggunaan Anggaran -> item anggaran, Bank -> akun).
  // Klien memberi id SEMENTARA bernilai negatif; saat antrean dikirim, setiap rujukan
  // ke id itu ditukar dengan id sungguhan yang sudah diketahui. Rujukan yang belum
  // punya pasangan DITAHAN (bukan dikirim apa adanya) supaya tidak pernah ada baris
  // yang menunjuk data yang belum ada di server.

  static int _urutIdSementara = 0;

  /// Id sementara baru: NEGATIF (id server selalu positif, jadi mustahil bentrok)
  /// dan menaik sehingga unik lintas entitas pada satu perangkat.
  static int idSementaraBaru() {
    _urutIdSementara = (_urutIdSementara + 1) % 1000;
    return -(DateTime.now().millisecondsSinceEpoch * 1000 + _urutIdSementara);
  }

  static bool _idSementara(Object? v) => v is int && v < 0;

  /// Kolom yang isinya RUJUKAN id -- hanya kolom inilah yang boleh ditukar. Menukar
  /// semua bilangan negatif berbahaya: nominal debet/kredit pun bisa negatif.
  static bool _kolomId(String kunci) {
    final k = kunci.toLowerCase();
    return k == 'id' ||
        k.endsWith('id') && !k.endsWith('void') ||
        k.endsWith('_id');
  }

  /// Tukar seluruh rujukan id sementara di [body] dengan id server yang sudah
  /// diketahui. Mengembalikan null bila masih ada rujukan yang BELUM punya
  /// pasangan -- pemanggil wajib menahan pengiriman baris itu.
  static Future<Map<String, dynamic>?> tukarIdSementara(
      Map<String, dynamic> body, Map<int, int> peta) async {
    var tertunda = false;

    Object? telusuri(String kunci, Object? nilai) {
      if (nilai is Map) {
        return {
          for (final e in nilai.entries)
            '${e.key}': telusuri('${e.key}', e.value)
        };
      }
      if (nilai is List) {
        return [for (final e in nilai) telusuri(kunci, e)];
      }
      if (_kolomId(kunci) && _idSementara(nilai)) {
        final server = peta[nilai as int];
        if (server == null) {
          // Kekecualian: 'id_lokal' memang MENYIMPAN id sementaranya sendiri.
          if (kunci.toLowerCase() != 'id_lokal') tertunda = true;
          return nilai;
        }
        return server;
      }
      return nilai;
    }

    final hasil = <String, dynamic>{
      for (final e in body.entries) e.key: telusuri(e.key, e.value)
    };
    return tertunda ? null : hasil;
  }

  /// Catat pasangan id sementara -> id server setelah baris pembuatnya terkirim.
  static Future<void> _catatPemetaan(
      Map<String, dynamic> body, Map<String, dynamic> hasil) async {
    final lokal = body['id_lokal'];
    final server = hasil['id'];
    if (lokal is int && lokal < 0 && server is num) {
      await CoreDb.instance.idSementaraPetakan(lokal, server.toInt());
      // Sekali terpetakan, baris antrean lain yang menunggunya bisa ikut jalan.
      revisiBaris.value++;
    }
  }

  /// GENERIK semua modul CRUD: apakah cache daftar [cacheKey] masih kosong --
  /// pemicu sinkron awal ber-progress (lihat [hidrasiAwal] +
  /// widgets/progress_sinkron_awal.dart).
  static Future<bool> perluSinkronAwal(String cacheKey) async {
    return !(await CoreDb.instance.adaCacheReferensiList(cacheKey));
  }

  /// GENERIK: jumlah baris cache daftar lokal (0 bila belum ada).
  static Future<int> jumlahCacheLokal(String cacheKey) {
    return CoreDb.instance.jumlahCacheReferensiList(cacheKey);
  }

  /// GENERIK semua modul CRUD: HIDRASI AWAL -- unduh SELURUH daftar dari aksi
  /// list ber-halaman dan simpan utuh ke cache lokal [cacheKey]. [lapor]
  /// dipanggil per halaman (tersinkron, total-bila-diketahui) utk progress
  /// bar; pasangkan dgn `jalankanDenganProgressSinkron` di widget. Return
  /// jumlah baris tersinkron. Kegagalan di tengah: halaman yang SUDAH
  /// terunduh tetap disimpan sebelum error diteruskan (sinkron ulang aman,
  /// replace penuh).
  static Future<int> hidrasiAwal(
    String aksi,
    Map<String, dynamic> bodyDasar,
    String cacheKey, {
    String fieldData = 'data',
    int pageSize = 500,
    String paramPage = 'page',
    String paramPageSize = 'page_size',
    int maksBaris = 100000,
    void Function(int tersinkron, int? total)? lapor,
  }) async {
    final semua = <dynamic>[];
    var page = 1;
    int? total;
    try {
      while (semua.length < maksBaris) {
        final hasil = await ApiClient.instance.aksi(aksi, {
          ...bodyDasar,
          paramPage: page,
          paramPageSize: pageSize,
        });
        final data = (hasil[fieldData] as List?) ?? const [];
        semua.addAll(data);
        // 'total' bisa berupa objek agregat pd sebagian aksi -- jangan
        // di-cast paksa (lihat catatan di daftarCacheDulu).
        final totalMentah = hasil['total'];
        total = total ?? (totalMentah is num ? totalMentah.toInt() : null);
        if (lapor != null) lapor(semua.length, total);
        final habis =
            data.length < pageSize || (total != null && semua.length >= total);
        if (habis) break;
        page++;
      }
    } catch (e) {
      if (semua.isNotEmpty) {
        await CoreDb.instance.simpanCacheReferensi(cacheKey, jsonEncode(semua));
      }
      rethrow;
    }
    await CoreDb.instance.simpanCacheReferensi(cacheKey, jsonEncode(semua));
    return semua.length;
  }

  /// Menyimpan snapshot lengkap dari server tanpa menimpa perubahan lokal
  /// yang masih berada di outbox. Dipakai sinkron manual berskala penuh
  /// (misalnya seluruh katalog produk), setelah pemanggil berhasil mengunduh
  /// SEMUA halaman server. Baris lokal bertanda [_kunci] yang masih
  /// menunggu/gagal dikirim tetap menang atas salinan server.
  static Future<void> simpanDaftarLengkapDariServer(
    String cacheKey,
    List<dynamic> dataServer, {
    String? kolomKunci,
  }) async {
    pastikanTimer();
    List<dynamic> lokal = const [];
    final tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
    if (tersimpan != null) {
      try {
        lokal = List<dynamic>.from(jsonDecode(tersimpan) as List);
      } catch (_) {
        lokal = const [];
      }
    }

    final terlindungi = <String, dynamic>{};
    for (final baris in lokal) {
      if (baris is! Map) continue;
      final kunciOutbox = baris['_kunci'];
      final kunciBaris = _kunciDiff(baris, kolomKunci);
      if (kunciBaris != null &&
          kunciOutbox is String &&
          _statusBaris.containsKey(kunciOutbox)) {
        terlindungi[kunciBaris] = baris;
      }
    }

    final hasil = <dynamic>[];
    final kunciServer = <String>{};
    for (final baris in dataServer) {
      final kunci = _kunciDiff(baris, kolomKunci);
      if (kunci != null) kunciServer.add(kunci);
      hasil.add(kunci != null && terlindungi.containsKey(kunci)
          ? terlindungi[kunci]
          : baris);
    }
    for (final entri in terlindungi.entries) {
      if (!kunciServer.contains(entri.key)) hasil.add(entri.value);
    }

    await CoreDb.instance.simpanCacheReferensi(cacheKey, jsonEncode(hasil));
    revisiBaris.value++;
  }

  /// Hasil satu emisi [daftarCacheDulu]: data + asal + diff vs tampilan lama.
  /// [idBaru]/[idBerubah] dipakai layar utk animasi kilau baris; [jumlahHapus]
  /// utk banner "N data dihapus dari server" (barisnya sudah lenyap dari list).
  /// Kunci diff = kolom 'id' (fallback '_kunci' utk draf offline).
  static Map<String, dynamic> _hasilDaftar(List data,
      {required bool dariServer,
      Set<String>? idBaru,
      Set<String>? idBerubah,
      int jumlahHapus = 0,
      String fieldData = 'data',
      int? total,
      Map<String, dynamic>? responsAsli}) {
    return {
      // Field top-level LAIN dari respons server diteruskan apa adanya --
      // banyak layar membaca ringkasan/summary/totalOutstanding/daftarKasir
      // di samping barisnya. Membuangnya membuat KPI layar diam-diam nol
      // (ditemukan saat konversi hutang/piutang 2026-08-19).
      ...?responsAsli,
      'status': '00',
      /* Baris yang dihapus secara lokal disaring DI SINI, satu tempat untuk
       * seluruh layar. Menyaringnya di tiap layar berarti setiap layar baru
       * harus ingat melakukannya, dan yang lupa akan menampilkan baris yang
       * menurut penggunanya sudah dihapus. Barisnya sendiri tetap tersimpan
       * di snapshot supaya penghapusannya masih dapat dibatalkan. */
      fieldData:
          data.where((e) => !(e is Map && e['_dihapus'] == true)).toList(),
      'dariServer': dariServer,
      if (!dariServer) 'offline': true,
      // total server WAJIB diteruskan -- tanpanya layar jatuh ke data.length
      // (satu halaman) dan paginasi macet di "Halaman 1/1".
      if (total != null) 'total': total,
      'idBaru': idBaru ?? const <String>{},
      'idBerubah': idBerubah ?? const <String>{},
      'jumlahHapus': jumlahHapus,
    };
  }

  /// Kunci baris versi PUBLIK -- dipakai layar utk `KilauBaris(kunci: ...)`
  /// supaya persis sama dengan kunci diff internal. WAJIB dipakai bila layar
  /// menyetel [kolomKunci] pada [daftarCacheDulu]; memakai nilai kolom
  /// telanjang membuat kilau tidak pernah menyala.
  static String kunciBaris(dynamic row, [String? kolomKunci]) =>
      _kunciDiff(row, kolomKunci) ?? '';

  /// Kunci identitas satu baris daftar. Urutan: [kolomKunci] bila diberikan
  /// layar (mis. 'produkId'/'fakturId' utk daftar yang server-nya tidak
  /// mengirim kolom 'id'), lalu 'id', lalu '_kunci' (draf create offline).
  /// Baris tanpa ketiganya TIDAK bisa di-diff maupun di-merge dengan aman.
  static String? _kunciDiff(dynamic e, [String? kolomKunci]) {
    if (e is! Map) return null;
    if (kolomKunci != null) {
      final alt = e[kolomKunci];
      if (alt != null) return '$kolomKunci=$alt';
    }
    final id = e['id'];
    if (id != null) return '$id';
    final k = e['_kunci'];
    return k == null ? null : '$k';
  }

  static int? _angkaPaginasi(Map<String, dynamic> body, List<String> kunci) {
    for (final nama in kunci) {
      final nilai = body[nama];
      if (nilai is num) return nilai.toInt();
      final parsed = int.tryParse('${nilai ?? ''}');
      if (parsed != null) return parsed;
    }
    return null;
  }

  /// Menerjemahkan kontrak paginasi API yang umum menjadi LIMIT/OFFSET lokal.
  /// Bila request memang tidak berhalaman, null dikembalikan agar layar yang
  /// membutuhkan dataset lengkap (mis. kalkulasi/agregasi) tetap utuh.
  @visibleForTesting
  static Map<String, int>? paginasiLokalUntukTest(Map<String, dynamic> body) {
    final limit =
        _angkaPaginasi(body, const ['page_size', 'pageSize', 'limit', 'batas']);
    if (limit == null || limit <= 0) return null;
    final offsetLangsung = _angkaPaginasi(body, const ['offset', 'mulai']);
    final halaman = _angkaPaginasi(body, const ['page', 'halaman']) ?? 1;
    return {
      'limit': limit,
      'offset': offsetLangsung != null && offsetLangsung >= 0
          ? offsetLangsung
          : ((halaman < 1 ? 1 : halaman) - 1) * limit,
    };
  }

  /// <h3>Muat daftar LOKAL DULU, lalu server di latar (permintaan bisnis).</h3>
  ///
  /// Emisi lewat [onData] (bisa dipanggil 1-2 kali):
  /// 1. Snapshot lokal seketika (bila ada) -- layar langsung render tanpa
  ///    menunggu jaringan.
  /// 2. Hasil server saat tiba, DIGABUNG (merge/upsert per baris) ke cache
  ///    lokal -- DATA LOKAL TIDAK PERNAH DIHAPUS oleh respons parsial
  ///    (halaman/pencarian): baris yang dikirim server = otoritatif
  ///    (diperbarui), baris yang tidak dikirim = tetap dipertahankan lokal.
  ///    Diff ('idBaru'/'idBerubah'/'jumlahHapus') disertakan utk animasi --
  ///    termasuk perubahan dari kasir LAIN.
  ///
  /// [responsLengkap] true HANYA utk aksi yang mengembalikan SELURUH daftar
  /// (tanpa paginasi/filter): barulah baris lokal yang tak ada di respons
  /// boleh dianggap benar-benar terhapus di server (di-drop + dihitung di
  /// 'jumlahHapus'). Default false = merge murni tanpa penghapusan.
  ///
  /// Saat offline/gangguan teknis server hanya emisi (1) yang terjadi (tanpa
  /// error); bila belum ada cache sama sekali, ApiException diteruskan.
  static Future<void> daftarCacheDulu(
    String aksi,
    Map<String, dynamic> body,
    String cacheKey, {
    required void Function(Map<String, dynamic> hasil) onData,
    String fieldData = 'data',
    bool responsLengkap = false,
    String? kolomKunci,
  }) async {
    pastikanTimer();
    List? lokal;
    try {
      final tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
      if (tersimpan != null) {
        final paginasi = paginasiLokalUntukTest(body);
        if (paginasi != null) {
          final halaman = await CoreDb.instance.ambilCacheReferensiHalaman(
              cacheKey,
              limit: paginasi['limit']!,
              offset: paginasi['offset']!);
          if (halaman != null) {
            onData(_hasilDaftar(halaman.data,
                dariServer: false, fieldData: fieldData, total: halaman.total));
            // Beri kesempatan Flutter melukis halaman lokal sebelum snapshot
            // lengkap dibaca untuk kebutuhan merge respons server di latar.
            await Future<void>.delayed(Duration.zero);
          }
        }
        // Merge server masih memerlukan snapshot lengkap, tetapi parsing-nya
        // dipindahkan dari isolate UI supaya scroll/navigasi tidak membeku.
        lokal = await compute(_uraiSnapshotDaftar, tersimpan);
        if (lokal == null) throw const FormatException('Cache bukan daftar');
        if (paginasi == null) {
          onData(_hasilDaftar(lokal, dariServer: false, fieldData: fieldData));
        }
      }
    } catch (_) {
      lokal =
          null; // cache rusak atau sqlite error -- lanjut jalur server biasa.
    }
    try {
      final hasil = await ApiClient.instance.aksi(aksi, body);
      final data = hasil[fieldData];
      if (data is List) {
        // Diff vs isi lokal: baru, berubah isi, dan (bila respons lengkap)
        // hilang. Kunci = id / _kunci draf offline.
        final petaLama = <String, String>{};
        final barisLama = <String, dynamic>{};
        for (final e in (lokal ?? const [])) {
          final k = _kunciDiff(e, kolomKunci);
          if (k != null) {
            petaLama[k] = jsonEncode(e);
            barisLama[k] = e;
          }
        }
        // PAGAR 1: baris lokal yang masih ANTRE/GAGAL kirim (punya _kunci di
        // peta status) per definisi LEBIH BARU daripada salinan server --
        // jangan ditimpa, jangan dihitung terhapus.
        final nomorFakturServer = <String>{
          for (final e in data)
            if (e is Map &&
                e['fakturId'] != null &&
                '${e['nomorFaktur'] ?? ''}'.trim().isNotEmpty)
              '${e['nomorFaktur']}'.trim().toLowerCase(),
        };
        bool adalahDrafKulakanUsangAtauTerkirim(Map m) {
          if (kolomKunci != 'fakturId' || m['fakturId'] != null) return false;
          final noLokal = '${m['nomorFaktur'] ?? ''}'.trim().toLowerCase();
          if (noLokal.isNotEmpty && nomorFakturServer.contains(noLokal)) {
            return true;
          }
          final ko = m['_kunci'];
          if (ko is! String || _statusBaris[ko] != 'PENDING') {
            return true;
          }
          return false;
        }
        final kunciDilindungi = <String>{
          for (final entri in barisLama.entries)
            if (entri.value is Map &&
                (entri.value as Map)['_kunci'] is String &&
                _statusBaris
                    .containsKey((entri.value as Map)['_kunci'] as String) &&
                !adalahDrafKulakanUsangAtauTerkirim(entri.value as Map))
              entri.key,
        };
        final idBaru = <String>{};
        final idBerubah = <String>{};
        final kunciServer = <String>{};
        for (final e in data) {
          final k = _kunciDiff(e, kolomKunci);
          if (k == null) continue;
          kunciServer.add(k);
          final lama = petaLama[k];
          if (lama == null) {
            if (lokal != null) idBaru.add(k); // emisi pertama tak perlu kilau.
          } else if (lama != jsonEncode(e) && !kunciDilindungi.contains(k)) {
            idBerubah.add(k);
          }
        }
        // PAGAR 2: penghapusan hanya boleh disimpulkan dari respons yang
        // BENAR-BENAR memuat seluruh daftar: dinyatakan lengkap oleh caller
        // DAN tanpa filter kata kunci DAN jumlah baris mencakup total server
        // (bila server mengirim total). Respons berhalaman/terfilter TIDAK
        // PERNAH menghapus data lokal (akar insiden "41 dihapus" 2026-08-19).
        final kataKunci = '${body['keyword'] ?? body['q'] ?? ''}'.trim();
        // Sebagian aksi memakai 'total' utk OBJEK agregat (mis.
        // pembantu_piutang_list), bukan cacah baris -- jangan di-cast paksa.
        final totalMentah = hasil['total'];
        final totalServer = totalMentah is num ? totalMentah.toInt() : null;
        final benarLengkap = responsLengkap &&
            kataKunci.isEmpty &&
            (totalServer == null || data.length >= totalServer);
        var jumlahHapus = 0;
        List gabungan;
        if (benarLengkap) {
          // Replace: yang hilang memang terhapus di server -- kecuali baris
          // terlindungi, yang tetap dipertahankan (dan dipakai menggantikan
          // salinan server yang lebih lama utk id yang sama).
          final tertahan = <dynamic>[
            for (final k in kunciDilindungi)
              if (!kunciServer.contains(k)) barisLama[k],
          ];
          gabungan = [
            ...tertahan,
            for (final e in data)
              kunciDilindungi.contains(_kunciDiff(e, kolomKunci) ?? '')
                  ? barisLama[_kunciDiff(e, kolomKunci)]
                  : e,
          ];
          if (lokal != null) {
            jumlahHapus = petaLama.keys
                .where((k) =>
                    !kunciServer.contains(k) && !kunciDilindungi.contains(k))
                .length;
          }
        } else {
          // MERGE: baris server menimpa versi lokalnya (kecuali terlindungi);
          // baris lokal di luar cakupan respons (halaman/filter lain)
          // DIPERTAHANKAN.
          final petaGabung = <String, dynamic>{};
          // Baris TANPA kunci tidak bisa dicocokkan antar-muat. Menyimpannya
          // dgn nomor urut membuat cache menggandakan diri tiap refresh
          // (ditemukan saat konversi daftar Inventory & Sales yang server-nya
          // tidak mengirim kolom 'id'). Aturan: bila respons server memuat
          // baris tanpa kunci, baris tanpa kunci versi LOKAL dibuang dan
          // digantikan versi server; layar yang barisnya memang tak ber-id
          // sebaiknya menyetel [kolomKunci].
          final adaServerTanpaKunci =
              data.any((e) => _kunciDiff(e, kolomKunci) == null);
          final tanpaKunciServer = <dynamic>[];
          final tanpaKunciLokal = <dynamic>[];
          for (final e in (lokal ?? const [])) {
            if (e is Map && adalahDrafKulakanUsangAtauTerkirim(e)) {
              continue;
            }
            final k = _kunciDiff(e, kolomKunci);
            if (k != null) {
              petaGabung[k] = e;
            } else if (!adaServerTanpaKunci) {
              tanpaKunciLokal.add(e);
            }
          }
          for (final e in data) {
            final k = _kunciDiff(e, kolomKunci);
            if (k != null) {
              if (!kunciDilindungi.contains(k)) petaGabung[k] = e;
            } else {
              tanpaKunciServer.add(e);
            }
          }
          gabungan = [
            ...tanpaKunciLokal,
            ...petaGabung.values,
            ...tanpaKunciServer,
          ];
        }
        try {
          await CoreDb.instance
              .simpanCacheReferensi(cacheKey, jsonEncode(gabungan));
        } catch (e) {
          // Kegagalan tulis cache lokal tidak boleh membatalkan tampilan data
          // otoritatif yang SUDAH berhasil diterima dari server.
          if (kDebugMode) {
            debugPrint(
                'MasterOffline.daftarCacheDulu simpanCacheReferensi gagal: $e');
          }
        }
        // Yang ditampilkan pun memakai versi lokal utk baris terlindungi.
        // Selain itu, pada halaman pertama (tanpa filter kata kunci, atau saat
        // draf lokal cocok dengan kata kunci), baris lokal yang masih
        // ANTRE/GAGAL di outbox_master dan belum ada di respons server WAJIB
        // ditampilkan di paling atas daftar agar pengguna tidak mengira data
        // yang baru disimpan hilang ketika daftar berhalaman (mis. Riwayat
        // Faktur Kulakan) menyegarkan halaman 1 dari server.
        final halamanPermintaan =
            _angkaPaginasi(body, const ['page', 'halaman']) ?? 1;
        final offsetPermintaan =
            _angkaPaginasi(body, const ['offset', 'mulai']) ?? 0;
        final diHalamanPertama =
            halamanPermintaan <= 1 && offsetPermintaan <= 0;
        final kataKunciKecil = kataKunci.toLowerCase();
        final drafBelumDiServer = <dynamic>[
          if (diHalamanPertama)
            for (final k in kunciDilindungi)
              if (!kunciServer.contains(k) &&
                  barisLama[k] != null &&
                  (kataKunciKecil.isEmpty ||
                      jsonEncode(barisLama[k])
                          .toLowerCase()
                          .contains(kataKunciKecil)))
                barisLama[k],
        ];
        final tampil = [
          ...drafBelumDiServer,
          for (final e in data)
            kunciDilindungi.contains(_kunciDiff(e, kolomKunci) ?? '')
                ? barisLama[_kunciDiff(e, kolomKunci)]
                : e,
        ];
        final totalTampil = totalServer != null
            ? totalServer + drafBelumDiServer.length
            : null;
        onData(_hasilDaftar(tampil,
            dariServer: true,
            idBaru: idBaru,
            idBerubah: idBerubah,
            jumlahHapus: jumlahHapus,
            fieldData: fieldData,
            total: totalTampil,
            responsAsli: hasil));
      } else {
        onData({...hasil, 'dariServer': true});
      }
    } on ApiException catch (e) {
      if (!dapatDicobaUlang(e)) rethrow;
      if (lokal == null) rethrow; // belum pernah online -> biarkan layar tahu.
      // Cache sudah tampil: cukup diam. Ini mencakup jaringan putus, timeout,
      // HTTP 5xx, dan respons gateway non-JSON; penolakan bisnis tetap dilempar.
    }
  }

  /// Muat daftar master: server dulu (snapshot disimpan ke cache), gangguan
  /// teknis -> snapshot terakhir + `{offline: true}`. [petaData] mengambil
  /// List dari respons (default field 'data').
  ///
  /// PENTING: Apabila server SUDAH berhasil mengembalikan data online, gangguan
  /// tulis/migrasi pada SQLite lokal (`simpanCacheReferensi`) tidak boleh
  /// membatalkan respons server tersebut (mencegah layar online seperti
  /// `Pelanggan -> Saldo Voucher` gagal tampil hanya karena kendala cache lokal).
  static Future<Map<String, dynamic>> daftarDenganCache(
    String aksi,
    Map<String, dynamic> body,
    String cacheKey, {
    String fieldData = 'data',
  }) async {
    pastikanTimer();
    try {
      final hasil = await ApiClient.instance.aksi(aksi, body);
      final data = hasil[fieldData];
      if (data is List) {
        try {
          await CoreDb.instance
              .simpanCacheReferensi(cacheKey, jsonEncode(data));
        } catch (e) {
          if (kDebugMode) {
            debugPrint(
                'MasterOffline.daftarDenganCache simpanCacheReferensi gagal: $e');
          }
        }
      }
      return hasil;
    } on ApiException catch (e) {
      if (!dapatDicobaUlang(e)) rethrow;
      String? tersimpan;
      try {
        tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
      } catch (_) {
        tersimpan = null;
      }
      if (tersimpan == null) rethrow; // belum pernah online -> apa adanya.
      return {
        'status': '00',
        fieldData: jsonDecode(tersimpan),
        'offline': true,
      };
    }
  }

  /// Ambil snapshot objek TANPA menyentuh jaringan. Dipakai layar yang harus
  /// merender referensi penting seketika sebelum penyegaran server berjalan.
  /// Kunci wajib sudah dipisahkan menurut seluruh konteks akses oleh caller.
  static Future<Map<String, dynamic>?> ambilObjekTersimpan(
      String cacheKey) async {
    String? tersimpan;
    try {
      tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
    } catch (_) {
      return null;
    }
    if (tersimpan == null) return null;
    try {
      final decoded = jsonDecode(tersimpan);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Cache rusak tidak boleh membuat layar macet; caller dapat melanjutkan
      // ke server dan snapshot valid berikutnya akan menggantikannya.
      return null;
    }
  }

  /// Padanan [daftarDenganCache] utk aksi yang responsnya OBJEK, bukan daftar
  /// (konfigurasi, profil toko): server dulu (seluruh respons disimpan ke
  /// cache), gangguan teknis -> snapshot terakhir + `{offline: true}`. Aksi yang
  /// hasilnya bergantung konteks (mis. toko) wajib menyertakan konteks itu di
  /// [cacheKey] -- satu kunci utk dua konteks membuat fallback offline
  /// menyajikan konteks yang salah tanpa ada tanda apa pun.
  static Future<Map<String, dynamic>> objekDenganCache(
    String aksi,
    Map<String, dynamic> body,
    String cacheKey,
  ) async {
    pastikanTimer();
    final kunciEfektif =
        (aksi == 'produk_statistik' && cacheKey == 'produk_statistik')
            ? 'produk_statistik:${ApiClient.susunPayload(aksi, body)['toko_id'] ?? 'semua'}'
            : cacheKey;
    try {
      final hasil = await ApiClient.instance.aksi(aksi, body);
      try {
        await CoreDb.instance
            .simpanCacheReferensi(kunciEfektif, jsonEncode(hasil));
      } catch (e) {
        if (kDebugMode) {
          debugPrint(
              'MasterOffline.objekDenganCache simpanCacheReferensi gagal: $e');
        }
      }
      return hasil;
    } on ApiException catch (e) {
      if (!dapatDicobaUlang(e)) rethrow;
      Map<String, dynamic>? snapshot;
      try {
        snapshot = await ambilObjekTersimpan(kunciEfektif);
      } catch (_) {
        snapshot = null;
      }
      if (snapshot == null) rethrow; // belum pernah online -> apa adanya.
      return {
        ...snapshot,
        'offline': true,
      };
    }
  }

  /// Baca satu amplop/objek dari SQLite TERLEBIH DAHULU, lalu segarkan dari
  /// server. Cocok untuk draf posting, dashboard, dan laporan yang beberapa
  /// bagiannya harus disimpan sebagai satu kesatuan, bukan satu daftar saja.
  ///
  /// `onData` dapat dipanggil dua kali: salinan lokal membawa
  /// `dariServer=false, offline=true`; balasan baru membawa `dariServer=true`.
  /// Hak/otorisasi dari salinan lokal tidak boleh dipakai untuk mengaktifkan
  /// aksi final — pemanggil wajib menunggu emisi server untuk itu.
  static Future<void> objekCacheDulu(
    String aksi,
    Map<String, dynamic> body,
    String cacheKey, {
    required void Function(Map<String, dynamic> hasil) onData,
  }) async {
    pastikanTimer();
    final lokal = await ambilObjekTersimpan(cacheKey);
    if (lokal != null) {
      onData({
        ...lokal,
        'dariServer': false,
        'offline': true,
      });
    }
    try {
      final hasil = await ApiClient.instance.aksi(aksi, body);
      final tersimpan = <String, dynamic>{
        ...hasil,
        '_disimpanPada': DateTime.now().toIso8601String(),
      };
      try {
        await CoreDb.instance
            .simpanCacheReferensi(cacheKey, jsonEncode(tersimpan));
      } catch (e) {
        // Kegagalan tulis cache lokal tidak boleh membatalkan data otoritatif
        // yang sudah berhasil diterima dari server.
        if (kDebugMode) {
          debugPrint(
              'MasterOffline.objekCacheDulu simpanCacheReferensi gagal: $e');
        }
      }
      onData({
        ...hasil,
        'dariServer': true,
        'offline': false,
      });
    } on ApiException catch (e) {
      if (!dapatDicobaUlang(e) || lokal == null) rethrow;
      // Salinan sudah diberikan. Gangguan teknis tidak boleh menutupinya.
    }
  }

  /// Terapkan satu baris ke snapshot daftar (optimistis, saat offline).
  /// Cocokkan lewat 'id' bila ada; tanpa 'id' (create offline) baris
  /// ditambahkan di depan dengan penanda `_offline: true` utk ditampilkan
  /// berbeda oleh layar bila mau. [kunci] ikut disimpan sebagai `_kunci`
  /// supaya baris (terutama create tanpa id) tetap bisa menampilkan
  /// indikator per-baris (lihat kunciBarisMaster).
  /// Hapus satu draf faktur kulakan lokal yang belum tercatat di server
  /// (berstatus PENDING atau GAGAL) atas permintaan eksplisit pengguna, beserta
  /// baris optimistisnya pada seluruh variasi cache `master:kulakan_faktur*`.
  static Future<void> hapusDrafKulakanLokal({
    int? outboxId,
    String? kunci,
    String? nomorFaktur,
  }) async {
    if (outboxId != null) {
      await CoreDb.instance.outboxMasterHapus(outboxId);
    }
    if (kunci != null && kunci.isNotEmpty) {
      await CoreDb.instance.outboxMasterHapusKunci(kunci);
      try {
        final aktif = await CoreDb.instance.outboxMasterAktif(
          aksi: 'kulakan_faktur_simpan',
          awalanKunci: kunci,
        );
        for (final r in aktif) {
          final id = (r['id'] as num?)?.toInt();
          if (id != null && '${r['kunci'] ?? ''}' == kunci) {
            await CoreDb.instance.outboxMasterHapus(id);
          }
        }
      } catch (_) {}
    }
    await _bersihkanDrafKulakanDuplikatLokal(kunci, nomorFaktur: nomorFaktur);
    await _muatUlangHitunganAman();
  }

  static Future<void> _bersihkanDrafKulakanDuplikatLokal(
    String? kunci, {
    String? nomorFaktur,
  }) async {
    final noTarget = (nomorFaktur ?? '').trim().toLowerCase();
    if ((kunci == null || kunci.isEmpty) && noTarget.isEmpty) return;
    try {
      final semuaCache = await CoreDb.instance.listCacheReferensi();
      final kandidat = <String>{
        'master:kulakan_faktur',
        for (final r in semuaCache)
          if ('${r['kunci'] ?? ''}'.startsWith('master:kulakan_faktur'))
            '${r['kunci']}',
      };
      for (final ck in kandidat) {
        final tersimpan = await CoreDb.instance.ambilCacheReferensi(ck);
        if (tersimpan == null) continue;
        final daftar = List<dynamic>.from(jsonDecode(tersimpan) as List);
        final awal = daftar.length;
        daftar.removeWhere((e) {
          if (e is! Map || e['fakturId'] != null) return false;
          if (kunci != null && kunci.isNotEmpty && e['_kunci'] == kunci) {
            return true;
          }
          if (noTarget.isNotEmpty &&
              '${e['nomorFaktur'] ?? ''}'.trim().toLowerCase() == noTarget) {
            return true;
          }
          return false;
        });
        if (daftar.length != awal) {
          await CoreDb.instance.simpanCacheReferensi(ck, jsonEncode(daftar));
        }
      }
    } catch (_) {}
  }

  static Future<void> terapkanLokal(String cacheKey, Map<String, dynamic> row,
      {bool hapus = false, String? kunci}) async {
    if (cacheKey == 'master:produk_list') {
      final mentah = await CoreDb.instance.ambilCacheReferensi(cacheKey);
      if (mentah != null && mentah.length > 65536) {
        return;
      }
    }
    final tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
    final List daftar =
        tersimpan == null ? [] : (jsonDecode(tersimpan) as List);
    final id = row['id'];
    final indeks = id == null
        ? -1
        : daftar.indexWhere((e) => e is Map && '${e['id']}' == '$id');
    if (hapus) {
      /* HAPUS LOKAL BERSIFAT LUNAK. Barisnya TIDAK dibuang dari snapshot,
       * melainkan ditandai. Alasannya: penghapusan yang dikerjakan saat offline
       * baru sampai ke server belakangan, dan sampai saat itu satu-satunya
       * salinan datanya ada di perangkat ini. Membuangnya seketika berarti
       * salah tekan tidak dapat dipulihkan sama sekali.
       *
       * Baris bertanda ini disaring di [daftarCacheDulu] sehingga tidak tampil
       * di layar mana pun -- pengguna melihatnya seolah benar-benar terhapus --
       * dan dibersihkan sendiri ketika daftarnya dimuat ulang dari server, yang
       * memang tidak lagi mengirimkannya. Pemulihannya lewat [pulihkanLokal].
       *
       * Sisi server tidak memerlukan ini: di sana sudah ada AuditTrails. */
      if (indeks >= 0) {
        daftar[indeks] = {
          ...daftar[indeks] as Map,
          '_dihapus': true,
          '_dihapusPada': DateTime.now().toIso8601String(),
          if (kunci != null) '_kunci': kunci,
        };
      }
    } else if (indeks >= 0) {
      daftar[indeks] = {
        ...daftar[indeks] as Map,
        ...row,
        '_offline': true,
        if (kunci != null) '_kunci': kunci,
      };
    } else {
      daftar.insert(0, {
        ...row,
        '_offline': true,
        if (kunci != null) '_kunci': kunci,
      });
    }
    await CoreDb.instance.simpanCacheReferensi(cacheKey, jsonEncode(daftar));
  }

  /// Batalkan penghapusan lokal sebuah baris.
  ///
  /// Dua hal dikerjakan sekaligus, dan keduanya wajib: tanda hapus pada snapshot
  /// dilepas, DAN perintah hapus yang masih mengantre dibuang. Melewatkan yang
  /// kedua berarti barisnya kembali tampil di layar tetapi tetap terhapus di
  /// server begitu jaringan tersambung -- kegagalan yang paling membingungkan
  /// karena tampak berhasil lebih dulu.
  ///
  /// Mengembalikan true bila memang ada baris yang dipulihkan.
  static Future<bool> pulihkanLokal(String cacheKey, Object id,
      {String? kunci}) async {
    final tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
    if (tersimpan == null) return false;
    final List daftar = jsonDecode(tersimpan) as List;
    final indeks = daftar.indexWhere((e) => e is Map && '${e['id']}' == '$id');
    if (indeks < 0) return false;
    final baris = Map<String, dynamic>.from(daftar[indeks] as Map);
    if (baris['_dihapus'] != true) return false;
    baris.remove('_dihapus');
    baris.remove('_dihapusPada');
    daftar[indeks] = baris;
    await CoreDb.instance.simpanCacheReferensi(cacheKey, jsonEncode(daftar));
    final kunciAntrean = kunci ?? '${baris['_kunci'] ?? ''}';
    if (kunciAntrean.isNotEmpty) {
      await CoreDb.instance.outboxMasterHapusKunci(kunciAntrean);
    }
    await _muatUlangHitungan();
    return true;
  }

  /// Baris yang sedang bertanda terhapus pada satu cache, terbaru lebih dahulu.
  /// Dipakai layar pemulihan untuk menawarkan pengembalian.
  static Future<List<Map<String, dynamic>>> daftarTerhapusLokal(
      String cacheKey) async {
    final tersimpan = await CoreDb.instance.ambilCacheReferensi(cacheKey);
    if (tersimpan == null) return const [];
    final List daftar = jsonDecode(tersimpan) as List;
    final hasil = daftar
        .whereType<Map>()
        .where((e) => e['_dihapus'] == true)
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    hasil.sort((a, b) =>
        '${b['_dihapusPada'] ?? ''}'.compareTo('${a['_dihapusPada'] ?? ''}'));
    return hasil;
  }

  static int _terkirimPadaFlushTerakhir = 0;

  /// Jumlah item yang berhasil dikirim pada putaran [flush] terakhir.
  static int get terkirimPadaFlushTerakhir => _terkirimPadaFlushTerakhir;

  /// Kirim ulang seluruh antrean PENDING. Aman dipanggil kapan pun; berhenti
  /// pada kegagalan jaringan pertama (masih offline). Return jumlah terkirim.
  static Future<int> flush() async {
    if (_sedangFlush) return 0;
    _sedangFlush = true;
    var terkirim = 0;
    try {
      final pending = await CoreDb.instance.outboxMasterPending();
      if (pending.isEmpty) return 0;
      await _muatUlangHitungan(paksaFase: FaseSinkron.mengirim);
      for (final row in pending) {
        final id = (row['id'] as num).toInt();
        final aksi = '${row['aksi']}';
        final kunci = row['kunci'] == null ? null : '${row['kunci']}';
        Map<String, dynamic> body;
        try {
          body = Map<String, dynamic>.from(
              jsonDecode('${row['payload_json']}') as Map);
        } catch (e) {
          await CoreDb.instance
              .outboxMasterTandaiGagal(id, 'Payload rusak: $e');
          _tandaiBarisGagal(kunci);
          continue;
        }
        // Tukar rujukan id sementara -> id server. Peta dibaca ULANG tiap baris
        // karena baris sebelumnya dalam putaran ini mungkin baru saja mengisinya.
        final peta = await CoreDb.instance.idSementaraTerpetakan();
        final siap = await tukarIdSementara(body, peta);
        if (siap == null) {
          // Induknya belum terkirim -- lewati dulu, jangan ditandai gagal.
          continue;
        }
        try {
          final hasil = await ApiClient.instance.aksi(aksi, siap);
          await _terapkanEfekRespons(aksi, siap, hasil);
          await _catatPemetaan(siap, hasil);
          await CoreDb.instance.outboxMasterTandaiSukses(id);
          _tandaiBarisSukses(kunci);
          terkirim++;
        } on ApiException catch (e) {
          if (dapatDicobaUlang(e)) {
            await CoreDb.instance.outboxMasterCatatPercobaan(id, e.pesan);
            if (e.offline || (e.statusHttp ?? 0) >= 500) {
              break; // server tak tersedia -- sisanya akan sama, coba nanti.
            }
            // Error teknis satu payload (mis. FK server belum siap) tidak
            // boleh menghalangi CRUD lain di antrean untuk ikut dicoba.
            continue;
          }
          if (aksi == 'kulakan_faktur_simpan' &&
              (e.kode ?? '').trim().toUpperCase() == 'DUPLIKAT_KODE') {
            await _bersihkanDrafKulakanDuplikatLokal(kunci);
          }
          // Validasi bisnis eksplisit -> perlu koreksi user, payload disimpan.
          await CoreDb.instance.outboxMasterTandaiGagal(id, e.pesan);
          _tandaiBarisGagal(kunci);
        }
      }
    } finally {
      _terkirimPadaFlushTerakhir = terkirim;
      _sedangFlush = false;
      if (terkirim > 0) {
        // Pemetaan id sementara yang sudah lama selesai tidak dirujuk siapa pun lagi;
        // dibersihkan berkala supaya tabelnya tidak tumbuh tanpa batas.
        unawaited(CoreDb.instance.idSementaraBersihkan());
        // Fase "baru tersinkron" sesaat -> indikator menganimasikan centang,
        // lalu kembali ke fase kalkulasi normal.
        await _muatUlangHitungan(paksaFase: FaseSinkron.baruTersinkron);
        _timerKembaliDiam?.cancel();
        _timerKembaliDiam = Timer(const Duration(seconds: 3), () {
          _muatUlangHitungan();
        });
      } else {
        await _muatUlangHitungan();
      }
    }
    return terkirim;
  }

  /// Terapkan efek server yang harus langsung terlihat oleh pembaca SQLite.
  /// Khusus Stok Opname dan Kulakan, respons server adalah sumber stok akhir otoritatif.
  static Future<void> _terapkanEfekRespons(String aksi,
      Map<String, dynamic> body, Map<String, dynamic> hasil) async {
    if (aksi == 'kulakan_faktur_simpan') {
      final fakturId = hasil['fakturId'] ?? hasil['id'];
      final nomorFaktur =
          '${body['nomor_faktur'] ?? hasil['nomorFaktur'] ?? ''}'
              .trim()
              .toLowerCase();
      var stokDiperbarui = false;
      final daftarStokAkhir = hasil['stokProdukAkhir'];
      if (daftarStokAkhir is List) {
        for (final item in daftarStokAkhir) {
          if (item is! Map) continue;
          final pid = item['produkId'];
          final stokAkhir = item['stokAkhir'];
          if (pid is num && stokAkhir is num) {
            await CoreDb.instance
                .produkCachePerbaruiStok(pid.toInt(), stokAkhir);
            stokDiperbarui = true;
          }
        }
      }
      if (!stokDiperbarui) {
        // Fallback apabila terhubung ke server versi sebelumnya yang belum
        // menyertakan stokProdukAkhir: tambahkan qty ke stok lokal produk_cache
        // secara optimistis agar layar Produk & Kasir langsung melihat stok baru.
        final items = body['items'];
        if (items is List) {
          for (final item in items) {
            if (item is! Map) continue;
            final pid = item['produk_id'] ?? item['produkId'];
            final qty = item['qty'];
            if (pid is num && pid.toInt() > 0 && qty is num && qty > 0) {
              try {
                final cocok = await CoreDb.instance
                    .produkCacheResolveByIds(<int>[pid.toInt()]);
                if (cocok.isNotEmpty) {
                  final stokLama =
                      (cocok.first['stok'] as num?)?.toDouble() ?? 0.0;
                  await CoreDb.instance.produkCachePerbaruiStok(
                      pid.toInt(), stokLama + qty.toDouble());
                  stokDiperbarui = true;
                }
              } catch (_) {}
            }
          }
        }
      }
      if (fakturId != null || nomorFaktur.isNotEmpty) {
        final semuaCache = await CoreDb.instance.listCacheReferensi();
        final kandidat = <String>{
          'master:kulakan_faktur',
          for (final r in semuaCache)
            if ('${r['kunci'] ?? ''}'.startsWith('master:kulakan_faktur'))
              '${r['kunci']}',
        };
        for (final ck in kandidat) {
          final tersimpan = await CoreDb.instance.ambilCacheReferensi(ck);
          if (tersimpan == null) continue;
          try {
            final daftar =
                List<dynamic>.from(jsonDecode(tersimpan) as List);
            var berubah = false;
            for (var i = 0; i < daftar.length; i++) {
              final e = daftar[i];
              if (e is! Map) continue;
              final noLokal = '${e['nomorFaktur'] ?? ''}'.trim().toLowerCase();
              if (e['fakturId'] == null &&
                  noLokal.isNotEmpty &&
                  noLokal == nomorFaktur) {
                daftar[i] = {
                  ...e,
                  if (fakturId != null) 'fakturId': fakturId,
                  if (fakturId != null) 'id': fakturId,
                  if (hasil['totalHitung'] != null)
                    'totalHitung': hasil['totalHitung'],
                  if (hasil['diskon'] != null) 'diskon': hasil['diskon'],
                  if (hasil['totalFakturFinal'] != null)
                    'totalFakturFinal': hasil['totalFakturFinal'],
                  '_offline': false,
                };
                berubah = true;
              }
            }
            if (berubah) {
              await CoreDb.instance
                  .simpanCacheReferensi(ck, jsonEncode(daftar));
            }
          } catch (_) {}
        }
      }
      revisiBaris.value++;
      return;
    }
    if (aksi != 'so_simpan' && aksi != 'so_batalkan') return;
    final produkMentah = hasil['produkId'] ?? body['produk_id'];
    final stokMentah = hasil['stokAkhir'];
    if (produkMentah is num && stokMentah is num) {
      await CoreDb.instance
          .produkCachePerbaruiStok(produkMentah.toInt(), stokMentah);
      revisiBaris.value++;
    }
  }
}
