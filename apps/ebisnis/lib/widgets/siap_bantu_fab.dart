import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../screens/bantuan_screen.dart';
import '../services/server_config.dart';

/// Layanan "Siap Bantu" — tombol mengambang Operator Sistem (chatbot AI) di
/// sudut kanan-bawah, seragam dengan FAB `.ec-ai-fab` pada portal eSuite.id /
/// eCampus / eSchool.
///
/// Perilaku:
/// * Satu tombol bulat 62px (ikon avatar tersenyum ber-headset, titik hijau
///   "online" + lencana gelembung "Siap Bantu!").
/// * Ketuk -> panel obrolan (bukan halaman baru) berisi pertanyaan terpopuler
///   untuk portal `EBISNIS_POS` (diambil dari `<context>/asisten-ai`) dan
///   kolom tanya-jawab.
/// * Tetap ada tautan "Bantuan Halaman Ini / Semua Bantuan" ke [BantuanScreen]
///   agar panduan lokal aplikasi tidak hilang.
///
/// Sengaja TIDAK memakai [FloatingActionButton] (lihat catatan di
/// `bantuan_fab.dart`): layar tertentu sudah punya FAB sendiri dan dua FAB
/// dalam satu pohon widget memicu bentrok `heroTag`. Widget ini menggantikan
/// tombol "?" mengambang lama pada [AppShell].
class SiapBantuFab extends StatefulWidget {
  /// Nama enum menu aktif (mis. `kasir`), dipakai untuk tautan bantuan lokal.
  final String menuId;

  /// Judul halaman, dipakai sebagai konteks pertanyaan & judul bantuan.
  final String judul;

  const SiapBantuFab({super.key, required this.menuId, required this.judul});

  @override
  State<SiapBantuFab> createState() => _SiapBantuFabState();
}

class _SiapBantuFabState extends State<SiapBantuFab> {
  static const String _portalCode = 'EBISNIS_POS';

  bool _buka = false;
  bool _memuatSaran = false;
  bool _mengirim = false;
  List<String> _saran = const <String>[];
  final List<_SbPesan> _pesan = <_SbPesan>[];
  final TextEditingController _kontrol = TextEditingController();
  final ScrollController _gulir = ScrollController();

  @override
  void initState() {
    super.initState();
    _pesan.add(const _SbPesan(
      dariBot: true,
      teks: 'Halo! Saya *Operator Sistem* — siap membantu seputar aplikasi '
          'POS, kasir, stok, dan penggunaan menu di halaman ini. Silakan '
          'pilih pertanyaan di bawah atau tulis pertanyaan Anda.',
    ));
  }

  @override
  void dispose() {
    _kontrol.dispose();
    _gulir.dispose();
    super.dispose();
  }

  /// `scheme://host/contextPath/asisten-ai` — endpoint chatbot AIS yang
  /// berada pada konteks yang SAMA dengan `Api_eBisnis`.
  Uri? _uriAsisten() {
    final cfg = ServerConfig.instance;
    if (!cfg.sudahDiatur) return null;
    return Uri.tryParse('${cfg.baseUrlTanpaEndpoint}asisten-ai');
  }

  Future<void> _bukaPanel() async {
    setState(() => _buka = true);
    if (_saran.isEmpty) {
      await _muatSaran();
    }
  }

  Future<void> _muatSaran() async {
    final uri = _uriAsisten();
    if (uri == null) return;
    setState(() => _memuatSaran = true);
    try {
      final r = await http
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'action': 'suggestions',
              'portal_hint': _portalCode,
              'page_context': widget.judul,
              'per_page': 5,
            }),
          )
          .timeout(const Duration(seconds: 20));
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      final items = (data is Map ? data['items'] : null) as List?;
      final hasil = <String>[];
      if (items != null) {
        for (final it in items) {
          if (it is Map && it['question_text'] != null) {
            final t = '${it['question_text']}'.trim();
            if (t.isNotEmpty) hasil.add(t);
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _memuatSaran = false;
        _saran = hasil;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _memuatSaran = false);
    }
  }

  Future<void> _kirim(String teks) async {
    final pesan = teks.trim();
    if (pesan.isEmpty || _mengirim) return;
    final uri = _uriAsisten();
    if (uri == null) return;

    setState(() {
      _mengirim = true;
      _pesan.add(_SbPesan(dariBot: false, teks: pesan));
      _kontrol.clear();
    });
    _gulirKeBawah();

    try {
      final r = await http
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'action': 'ask',
              'portal_hint': _portalCode,
              'page_context': widget.judul,
              'page_url_path': '/pos/${widget.menuId}',
              'message': pesan,
            }),
          )
          .timeout(const Duration(seconds: 90));
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      String? balasan;
      if (data is Map && data['messages'] is List) {
        for (final m in (data['messages'] as List).reversed) {
          final st = '${m['sender_type'] ?? ''}';
          if (m is Map && (st == 'ai' || st == 'operator')) {
            balasan = '${m['message_text'] ?? ''}'.trim();
            break;
          }
        }
      }
      if (balasan == null || balasan.isEmpty) {
        balasan = 'Maaf, saya belum bisa menjawab pertanyaan itu. '
            'Silakan buka menu Bantuan untuk panduan lengkap.';
      }
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _pesan.add(_SbPesan(dariBot: true, teks: balasan!));
      });
      _gulirKeBawah();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _mengirim = false;
        _pesan.add(const _SbPesan(
          dariBot: true,
          teks: 'Maaf, jaringan sedang sibuk atau server belum bisa dihubungi. '
              'Silakan coba kirim ulang beberapa saat lagi.',
        ));
      });
      _gulirKeBawah();
    }
  }

  void _gulirKeBawah() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_gulir.hasClients) return;
      _gulir.animateTo(
        _gulir.position.maxScrollExtent + 120,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _bukaanBantuan({String? cariAwal}) {
    setState(() => _buka = false);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BantuanScreen(
        menuId: widget.menuId,
        menuJudul: widget.judul,
        cariAwal: cariAwal,
      ),
    ));
  }

  /// Tampilkan sejumlah kecil *markdown* (tebal + baris baru) tanpa paket tambahan.
  Widget _richText(String teks, {required bool dariBot}) {
    final warna = dariBot ? const Color(0xFF0F172A) : Colors.white;
    final spans = <InlineSpan>[];
    final bagianTebal = RegExp(r'\*\*(.+?)\*\*');
    int awal = 0;
    for (final m in bagianTebal.allMatches(teks)) {
      if (m.start > awal) {
        spans.add(TextSpan(text: teks.substring(awal, m.start)));
      }
      spans.add(TextSpan(
        text: m.group(1),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ));
      awal = m.end;
    }
    if (awal < teks.length) spans.add(TextSpan(text: teks.substring(awal)));
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 13,
          height: 1.42,
          color: warna,
          fontFamily: 'Roboto',
        ),
        children: spans,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_buka)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              elevation: 14,
              borderRadius: BorderRadius.circular(16),
              color: Colors.white,
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380, maxHeight: 520),
                child: SizedBox(width: 340, child: _panelObrolan()),
              ),
            ),
          ),
        _tombolFab(),
      ],
    );
  }

  Widget _tombolFab() {
    return Semantics(
      button: true,
      label: 'Siap Bantu - Operator Sistem',
      child: InkWell(
        key: const Key('siap-bantu-fab'),
        borderRadius: BorderRadius.circular(40),
        onTap: () {
          if (_buka) {
            setState(() => _buka = false);
          } else {
            _bukaPanel();
          }
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 62,
              height: 62,
              decoration: const BoxDecoration(
                color: Color(0xFF3F6212),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x40000000),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.support_agent_rounded,
                color: Colors.white,
                size: 30,
              ),
            ),
            Positioned(
              right: 3,
              bottom: 3,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: const Color(0xFF22C55E),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
            if (!_buka)
              Positioned(
                right: 0,
                top: -26,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x26000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Text(
                    'Siap Bantu!',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1F2937),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _panelObrolan() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF3F6212), Color(0xFF4D7C0F)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Row(
            children: [
              const Icon(Icons.support_agent_rounded,
                  color: Colors.white, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Operator Sistem',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      'Siap Bantu • online',
                      style: TextStyle(color: Color(0xFFD9F99D), fontSize: 11),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Bantuan halaman ini',
                onPressed: () => _bukaanBantuan(),
                icon: const Icon(Icons.menu_book_outlined,
                    color: Colors.white, size: 19),
              ),
              IconButton(
                tooltip: 'Tutup',
                onPressed: () => setState(() => _buka = false),
                icon: const Icon(Icons.close, color: Colors.white, size: 20),
              ),
            ],
          ),
        ),
        Flexible(
          child: Container(
            color: const Color(0xFFF8FAFC),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: ListView.builder(
              controller: _gulir,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: _pesan.length + (_mengirim ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == _pesan.length) {
                  return const _SbTypingIndicator(
                    teks: 'Operator Sistem sedang menyusun jawaban...',
                  );
                }
                final p = _pesan[i];
                return Align(
                  alignment:
                      p.dariBot ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: p.dariBot
                          ? Colors.white
                          : const Color(0xFF3F6212),
                      borderRadius: BorderRadius.circular(12),
                      border: p.dariBot
                          ? Border.all(color: const Color(0xFFE2E8F0))
                          : null,
                    ),
                    child: _richText(p.teks, dariBot: p.dariBot),
                  ),
                );
              },
            ),
          ),
        ),
        if (_saran.isNotEmpty)
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Color(0xFFF1F5F9),
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pertanyaan Terpopuler:',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 132),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final s in _saran)
                          InkWell(
                            onTap: () => _kirim(s),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• $s',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF1E293B),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (_memuatSaran)
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Text('Memuat pertanyaan terpopuler...',
                style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          ),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _kontrol,
                  enabled: !_mengirim,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty) {
                      _kirim(v);
                    }
                  },
                  decoration: const InputDecoration(
                    hintText: 'Tulis pertanyaan...',
                    isDense: true,
                    border: InputBorder.none,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Kirim',
                onPressed: _mengirim ? null : () => _kirim(_kontrol.text),
                icon: const Icon(Icons.send_rounded,
                    color: Color(0xFF3F6212), size: 21),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SbPesan {
  final bool dariBot;
  final String teks;
  const _SbPesan({required this.dariBot, required this.teks});
}

/// Indikator ketik beranimasi "Operator Sistem sedang menyusun jawaban...":
/// avatar bulat berdenyut + tiga titik memantul + teks gradasi berkilau.
class _SbTypingIndicator extends StatefulWidget {
  final String teks;
  const _SbTypingIndicator({this.teks = 'Operator Sistem sedang menyusun jawaban...'});

  @override
  State<_SbTypingIndicator> createState() => _SbTypingIndicatorState();
}

class _SbTypingIndicatorState extends State<_SbTypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    )..repeat();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: const Color(0xFF3F6212),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF3F6212).withValues(alpha: 0.35),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.smart_toy_rounded,
                color: Colors.white, size: 15),
          ),
          const SizedBox(width: 8),
          AnimatedBuilder(
            animation: _ctl,
            builder: (context, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (i) {
                  final t = (_ctl.value - i * 0.16) % 1.0;
                  final naik = t < 0.4 ? (t / 0.4) : 1 - ((t - 0.4) / 0.6);
                  final y = -4.0 * (naik < 0 ? 0 : naik);
                  final op = (0.35 + 0.65 * (naik < 0 ? 0 : naik)).clamp(0.35, 1.0);
                  return Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: Transform.translate(
                      offset: Offset(0, y),
                      child: Opacity(
                        opacity: op.toDouble(),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: Color(0xFF3F6212),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              );
            },
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              widget.teks,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
