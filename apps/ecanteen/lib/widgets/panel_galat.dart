import 'package:flutter/material.dart';

import 'siap_bantu_fab.dart';

/// Panel galat yang menampilkan pesan apa adanya dari server -- termasuk
/// alamat endpoint saat gangguan jaringan, supaya pengguna/IT bisa menelusuri
/// tanpa membuka log.
class PanelGalat extends StatelessWidget {
  final String pesan;
  final VoidCallback? onCobaLagi;
  const PanelGalat({super.key, required this.pesan, this.onCobaLagi});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.08),
        border: Border.all(color: Colors.red.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: SelectableText(pesan,
                  style: const TextStyle(fontSize: 13)),
            ),
          ]),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Tanya / Bantuan (Operator Sistem)',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: () => SiapBantuFab.tanyaNotifikasi(
                  context,
                  judul: 'Kendala eCanteen',
                  pesan: pesan,
                ),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFEFF6FF),
                  foregroundColor: const Color(0xFF1E40AF),
                  side: const BorderSide(color: Color(0xFF93C5FD)),
                ),
                icon: const Icon(Icons.support_agent_rounded, size: 18),
              ),
              if (onCobaLagi != null)
                TextButton.icon(
                  onPressed: onCobaLagi,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Coba lagi'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
