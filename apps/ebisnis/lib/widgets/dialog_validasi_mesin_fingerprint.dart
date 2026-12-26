import 'dart:async';

import 'package:flutter/material.dart';

import '../api_client.dart';
import '../sesi.dart';
import '../theme/app_colors.dart';

/// Dialog menunggu scan jari pada mesin absensi fingerprint (MAGIC / ZKTeco /
/// Attendance Management Sync) yang terhubung ke `/Absen`.
///
/// Alur:
/// 1. Memanggil `pos_finger_challenge_mulai` untuk membuat tantangan `WAITING`
///    yang terikat pada `memberId` / `targetUserId` dan `kodeUnik` transaksi.
/// 2. Santri / Member menempelkan jari pada mesin fingerprint kasir.
/// 3. Aplikasi sinkronisasi absensi mengirim log ke server; server menandai
///    tantangan menjadi `VERIFIED` dan menerbitkan `biometricEventId`.
/// 4. Dialog ini melakukan polling `pos_finger_challenge_status` setiap 1,2 detik
///    dan otomatis menutup diri sambil mengembalikan `biometricEventId` begitu
///    status `VERIFIED` diterima.
class DialogValidasiMesinFingerprint extends StatefulWidget {
  const DialogValidasiMesinFingerprint({
    super.key,
    this.memberId,
    this.targetUserId,
    required this.namaMember,
    required this.kodeUnik,
    this.modeUjiCoba = false,
  });

  final int? memberId;
  final String? targetUserId;
  final String namaMember;
  final String kodeUnik;
  final bool modeUjiCoba;

  static Future<int?> tampilkan(
    BuildContext context, {
    int? memberId,
    String? targetUserId,
    required String namaMember,
    required String kodeUnik,
    bool modeUjiCoba = false,
  }) {
    return showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DialogValidasiMesinFingerprint(
        memberId: memberId,
        targetUserId: targetUserId,
        namaMember: namaMember,
        kodeUnik: kodeUnik,
        modeUjiCoba: modeUjiCoba,
      ),
    );
  }

  @override
  State<DialogValidasiMesinFingerprint> createState() =>
      _DialogValidasiMesinFingerprintState();
}

class _DialogValidasiMesinFingerprintState
    extends State<DialogValidasiMesinFingerprint> {
  Timer? _timer;
  bool _memulai = true;
  bool _polling = false;
  bool _terverifikasi = false;
  int? _challengeId;
  String _displayIdFinger = '-';
  List<String> _kandidatId = const [];
  int _sisaDetik = 120;
  String? _galat;
  String _pesanStatus = 'Menyiapkan permintaan validasi ke server...';

  @override
  void initState() {
    super.initState();
    _mulaiChallenge();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _mulaiChallenge() async {
    _timer?.cancel();
    setState(() {
      _memulai = true;
      _galat = null;
      _terverifikasi = false;
      _pesanStatus = 'Menyiapkan permintaan validasi fingerprint...';
    });
    try {
      final res = await ApiClient.instance.aksi('pos_finger_challenge_mulai', {
        if (widget.memberId != null) 'memberId': widget.memberId,
        if (widget.targetUserId != null && widget.targetUserId!.isNotEmpty)
          'target_user_id': widget.targetUserId,
        'kodeUnik': widget.kodeUnik,
        if (Sesi.instance.idTokoTerpilih != null)
          'tokoId': Sesi.instance.idTokoTerpilih,
        'ttlDetik': 120,
      });
      if (!mounted) return;
      final id = (res['challengeId'] as num?)?.toInt();
      if (id == null || id <= 0) {
        setState(() {
          _memulai = false;
          _galat = '${res['description'] ?? res['message'] ?? 'Gagal memulai validasi fingerprint.'}';
        });
        return;
      }
      final kandidat = ((res['kandidatIdFinger'] as List?) ?? const [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      setState(() {
        _memulai = false;
        _challengeId = id;
        _displayIdFinger = '${res['displayIdFinger'] ?? '-'}';
        _kandidatId = kandidat;
        _sisaDetik = (res['ttlDetik'] as num?)?.toInt() ?? 120;
        _pesanStatus =
            'Silakan tempelkan jari ${widget.namaMember} pada mesin fingerprint (MAGIC)...';
      });
      _timer = Timer.periodic(
        const Duration(milliseconds: 1200),
        (_) => _periksaStatus(),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _memulai = false;
        _galat = '$e';
      });
    }
  }

  Future<void> _periksaStatus() async {
    if (_polling || _challengeId == null || !mounted || _terverifikasi) return;
    _polling = true;
    try {
      final res = await ApiClient.instance.aksi('pos_finger_challenge_status', {
        'challengeId': _challengeId,
        'kodeUnik': widget.kodeUnik,
      });
      if (!mounted) return;
      final verified = res['verified'] == true || res['ok'] == true;
      final status = '${res['challengeStatus'] ?? 'WAITING'}'.toUpperCase();
      final eventId = (res['biometricEventId'] as num?)?.toInt();
      final sisa = (res['sisaDetik'] as num?)?.toInt();

      if (verified && eventId != null && eventId > 0) {
        _timer?.cancel();
        setState(() {
          _terverifikasi = true;
          _pesanStatus =
              'Sidik jari cocok! (${res['matchedIdFinger'] ?? _displayIdFinger})';
        });
        await Future<void>.delayed(const Duration(milliseconds: 450));
        if (mounted) {
          Navigator.of(context).pop(eventId);
        }
        return;
      }

      if (status == 'EXPIRED') {
        _timer?.cancel();
        setState(() {
          _sisaDetik = 0;
          _galat =
              'Waktu tunggu scan sidik jari habis (120 detik). Klik "Ulangi" lalu tempelkan jari kembali.';
        });
        return;
      }

      setState(() {
        if (sisa != null) _sisaDetik = sisa;
      });
    } catch (_) {
      // Abaikan gangguan jaringan sesaat selama polling berlangsung
    } finally {
      _polling = false;
    }
  }

  Future<void> _batalDanTutup() async {
    _timer?.cancel();
    final id = _challengeId;
    if (id != null) {
      unawaited(ApiClient.instance.aksi('pos_finger_challenge_batal', {
        'challengeId': id,
        'kodeUnik': widget.kodeUnik,
      }).catchError((_) => <String, dynamic>{}));
    }
    if (mounted) {
      Navigator.of(context).pop(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(
            _terverifikasi ? Icons.verified : Icons.fingerprint,
            color: _terverifikasi ? AppColors.success : AppColors.primary,
            size: 26,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.modeUjiCoba
                  ? 'Uji Scan Mesin Fingerprint'
                  : 'Menunggu Validasi Sidik Jari',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _terverifikasi
                    ? AppColors.success.withValues(alpha: 0.10)
                    : AppColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _terverifikasi
                      ? AppColors.success.withValues(alpha: 0.4)
                      : AppColors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.namaMember,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ID Finger / NIS Terdaftar: $_displayIdFinger',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondaryOf(context),
                    ),
                  ),
                  if (_kandidatId.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'ID diterima: ${_kandidatId.join(', ')}',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondaryOf(context),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (_galat != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _galat!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else
              Row(
                children: [
                  if (_terverifikasi)
                    const Icon(Icons.check_circle,
                        color: AppColors.success, size: 22)
                  else
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.3),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _pesanStatus,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _terverifikasi ? AppColors.success : null,
                          ),
                        ),
                        if (!_memulai && !_terverifikasi)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              'Sisa waktu tunggu: $_sisaDetik detik · Otomatis lanjut begitu mesin mengirim data.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondaryOf(context),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        if (_galat != null)
          OutlinedButton.icon(
            onPressed: _mulaiChallenge,
            icon: const Icon(Icons.refresh, size: 17),
            label: const Text('Ulangi'),
          ),
        TextButton(
          onPressed: _terverifikasi ? null : _batalDanTutup,
          child: const Text('Batal'),
        ),
      ],
    );
  }
}
