import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

Future<bool> printerKasirAktifTerdeteksi({String? namaPrinter}) async {
  final target = namaPrinter?.trim();
  try {
    final printers = await Printing.listPrinters();
    if (printers.isEmpty) return false;

    bool siapUntukRaw(Printer p) =>
        p.isAvailable && !_printerEksporPdfSistem(p.name);

    if (target != null && target.isNotEmpty) {
      return printers.any((p) => p.name == target && siapUntukRaw(p));
    }
    return printers.any((p) => p.isDefault && siapUntukRaw(p));
  } catch (_) {
    return true;
  }
}

bool _printerEksporPdfSistem(String nama) {
  final lower = nama.toLowerCase();
  return lower.contains('pdf') ||
      lower.contains('xps') ||
      lower.contains('onenote');
}

Future<void> cetakPdfDenganDialogOs({
  required pw.Document dokumen,
  required String nama,
}) async {
  await Printing.layoutPdf(onLayout: (_) async => dokumen.save(), name: nama);
}

/// Mengirim aliran byte RAW ESC/POS langsung ke printer thermal jaringan LAN/Wi-Fi (port 9100).
Future<void> cetakEscPosViaTcp({
  required String host,
  int port = 9100,
  required Uint8List bytes,
  bool bukaLaci = false,
  bool pinAlternatif = false,
}) async {
  final target = host.trim();
  if (target.isEmpty) {
    throw Exception('Alamat IP printer thermal belum diisi.');
  }
  final socket = await Socket.connect(
    target,
    port,
    timeout: const Duration(seconds: 6),
  );
  try {
    socket.add(bytes);
    if (bukaLaci) {
      socket.add(
        pinAlternatif
            ? const [0x1B, 0x70, 0x01, 0x19, 0xFA]
            : const [0x1B, 0x70, 0x00, 0x19, 0xFA],
      );
    }
    await socket.flush();
  } finally {
    await socket.close();
  }
}

/// Cetak langsung ke printer default Windows TANPA dialog pilih-printer, dan
/// otomatis fallback secara aman ke `Printing.layoutPdf` pada Android/iOS
/// (di mana `Printing.listPrinters()` tidak diimplementasikan plugin `printing`).
Future<void> cetakLangsungKePrinterDefault(
    {required pw.Document dokumen,
    required String nama,
    PdfPageFormat? format}) async {
  List<Printer> printers = const [];
  try {
    printers = await Printing.listPrinters();
  } catch (_) {
    printers = const [];
  }
  Printer? default_;
  for (final p in printers) {
    if (p.isDefault && p.isAvailable) {
      default_ = p;
      break;
    }
  }
  if (default_ == null) {
    await Printing.layoutPdf(
        onLayout: (_) async => dokumen.save(),
        name: nama,
        format: format ?? PdfPageFormat.standard,
        dynamicLayout: format == null);
    return;
  }
  final bytes = await dokumen.save();
  await Printing.directPrintPdf(
      printer: default_,
      format: format ?? PdfPageFormat.standard,
      dynamicLayout: format == null,
      onLayout: (_) async => Uint8List.fromList(bytes),
      name: nama);
}
