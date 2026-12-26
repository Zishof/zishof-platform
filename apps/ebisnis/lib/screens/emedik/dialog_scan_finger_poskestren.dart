import 'dart:async';

import 'package:flutter/material.dart';

import '../../api_client.dart';
import '../../theme/app_colors.dart';

/// Dialog pemindaian sidik jari pasien pada mesin fingerprint Poskestren
/// (ZKTeco / MAGIC / Attendance Sync yang terhubung ke `/Absen`).
///
/// Begitu Santri atau Pejuang menempelkan jari pada mesin fingerprint di meja
/// Poskestren, server langsung mencocokkan ID sidik jari tersebut ke profil
/// Nomor Rekam Medis (`RM-YYYY-01/02/03-xxxx`) dan mengembalikan objek pasien
/// sehingga petugas/dokter tidak memerlukan kartu berobat fisik.
class DialogScanFingerPoskestren extends StatefulWidget {
  const DialogScanFingerPoskestren({super.key});

  static Future<Map<String, dynamic>?> tampilkan(BuildContext context) {
    return showDialog<Map<String, dynamic>?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const DialogScanFingerPoskestren(),
    );
  }

  @override
  State<DialogScanFingerPoskestren> createState() =>
      _DialogScanFingerPoskestrenState();
}

class _DialogScanFingerPoskestrenState
    extends State<DialogScanFingerPoskestren> {
  Timer? _timer;
  bool _memulai = true;
  bool _polling = false;
  bool _berhasil = false;
  int? _challengeId;
  int _sisaDetik = 120;
  String? _galat;
  String _pesanStatus = 'Menghubungkan ke mesin fingerprint Poskestren...';

  @override
  void initState() {
    super.initState();
    _mulai();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _mulai() async {
    _timer?.cancel();
    setState(() {
      _memulai = true;
      _berhasil = false;
      _galat = null;
      _pesanStatus = 'Menyiapkan mode baca sidik jari pasien...';
    });
    try {
      final res = await ApiClient.instance.aksi('emedik_finger_mulai', const {
        'ttlDetik': 120,
      });
      if (!mounted) return;
      final cid = (res['challengeId'] as num?)?.toInt();
      if (cid == null || cid <= 0) {
        setState(() {
          _memulai = false;
          _galat =
              '${res['description'] ?? res['message'] ?? 'Gagal memulai scan fingerprint.'}';
        });
        return;
      }
      setState(() {
        _memulai = false;
        _challengeId = cid;
        _sisaDetik = (res['ttlDetik'] as num?)?.toInt() ?? 120;
        _pesanStatus =
            'Silakan tempelkan jari Santri / Pejuang pada mesin Fingerprint di meja Poskestren...';
      });
      _timer = Timer.periodic(
        const Duration(milliseconds: 1200),
        (_) => _cekStatus(),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _memulai = false;
        _galat = '$e';
      });
    }
  }

  Future<void> _cekStatus() async {
    if (_polling || _challengeId == null || !mounted || _berhasil) return;
    _polling = true;
    try {
      final res = await ApiClient.instance.aksi('emedik_finger_status', {
        'challengeId': _challengeId,
      });
      if (!mounted) return;
      final verified = res['verified'] == true;
      final status = '${res['challengeStatus'] ?? 'WAITING'}'.toUpperCase();
      final sisa = (res['sisaDetik'] as num?)?.toInt();

      if (verified) {
        _timer?.cancel();
        final rawPasien = res['pasien'];
        if (rawPasien is Map) {
          final pasien = Map<String, dynamic>.from(rawPasien);
          setState(() {
            _berhasil = true;
            _pesanStatus =
                'Sidik jari cocok: ${pasien['nama'] ?? '-'} (${pasien['noRm'] ?? '-'})';
          });
          await Future<void>.delayed(const Duration(milliseconds: 450));
          if (mounted) Navigator.of(context).pop(pasien);
          return;
        }
        setState(() {
          _galat =
              '${res['description'] ?? 'Sidik jari terbaca namun belum terdaftar di Rekam Medis Poskestren.'}';
        });
        return;
      }

      if (status == 'EXPIRED') {
        _timer?.cancel();
        setState(() {
          _sisaDetik = 0;
          _galat =
              'Waktu tunggu scan sidik jari habis (120 detik). Klik "Ulangi Scan" lalu tempelkan jari pasien.';
        });
        return;
      }

      if (sisa != null) {
        setState(() => _sisaDetik = sisa);
      }
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  Future<void> _batal() async {
    _timer?.cancel();
    final cid = _challengeId;
    if (cid != null) {
      unawaited(ApiClient.instance
          .aksi('emedik_finger_batal', {'challengeId': cid})
          .catchError((_) => <String, dynamic>{}));
    }
    if (mounted) Navigator.of(context).pop(null);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(
            _berhasil ? Icons.verified : Icons.fingerprint,
            color: _berhasil ? AppColors.success : const Color(0xFF047857),
            size: 28,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Berobat dengan Sidik Jari (Fingerprint Poskestren)',
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: const Color(0xFF047857).withValues(alpha: 0.3)),
              ),
              child: Column(
                children: [
                  if (_memulai)
                    const CircularProgressIndicator()
                  else
                    Icon(
                      _berhasil
                          ? Icons.check_circle
                          : (_galat != null
                              ? Icons.error_outline
                              : Icons.fingerprint),
                      size: 56,
                      color: _berhasil
                          ? AppColors.success
                          : (_galat != null
                              ? AppColors.danger
                              : const Color(0xFF047857)),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    _galat ?? _pesanStatus,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: _galat != null
                          ? AppColors.danger
                          : const Color(0xFF065F46),
                    ),
                  ),
                  if (!_memulai && !_berhasil && _galat == null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Sisa waktu tunggu: $_sisaDetik detik',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Tanpa kartu fisik: Nomor Rekam Medis (No. RM) & riwayat klinis Santri/Pejuang terbuka otomatis begitu sidik jari ditempelkan.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: Colors.black54),
            ),
          ],
        ),
      ),
      actions: [
        if (_galat != null)
          OutlinedButton.icon(
            onPressed: _mulai,
            icon: const Icon(Icons.refresh, size: 17),
            label: const Text('Ulangi Scan'),
          ),
        TextButton(
          onPressed: _batal,
          child: const Text('Tutup'),
        ),
      ],
    );
  }
}
