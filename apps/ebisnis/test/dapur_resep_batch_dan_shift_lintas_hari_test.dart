import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'Master Menu Dapur Catering tidak menampilkan Rekomendasi Waktu Makan, '
      'mendukung Kategori Menu kustom, Basis Porsi resep batch, dan Multi-Bahan bumbu',
      () {
    final src =
        File('lib/screens/dapur/dapur_catering_screen.dart').readAsStringSync();

    // 1. Rekomendasi Waktu Makan sudah dihapus dari form Master Menu
    expect(src.contains("labelText: 'Rekomendasi Waktu Makan'"), isFalse);

    // 2. Kategori Menu mendukung pembuatan kategori baru secara local-first
    expect(src, contains("labelText: 'Kategori Menu *'"));
    expect(src, contains("aksi: 'dapur_kategori_menu_simpan'"));

    // 3. Basis porsi resep (1 menu bisa untuk N porsi, mis. 100/350 porsi)
    expect(src, contains("labelText: 'Resep Ini Untuk Berapa Porsi? *'"));
    expect(src, contains("'porsi_basis': porsiBasisFinal"));
    expect(src, contains('Otomatis per 1 porsi:'));

    // 4. Multi-bahan + auto-commit saat klik Simpan Menu & Resep
    expect(src, contains("label: const Text('Tambah Bahan')"));
    expect(src, contains('tambahBahanKeResep(setModal)'));

    // 5. Modul Tambah Bahan Produksi (Nama Bahan + Kategori Bahan) & tombol Hapus di semua tab
    expect(src, contains("'Tambah Bahan Produksi'"));
    expect(src, contains("labelText: 'Kategori Bahan *'"));
    expect(src, contains("aksiApi: 'dapur_bahan_hapus'"));
    expect(src, contains("aksiApi: 'dapur_menu_hapus'"));
    expect(src, contains("aksiApi: 'dapur_jadwal_hapus'"));
    expect(src, contains("aksiApi: 'dapur_porsi_hapus'"));
    expect(src, contains("aksiApi: 'dapur_so_hapus'"));
    expect(src, contains("aksiApi: 'dapur_aset_hapus'"));
  });

  test(
      'Dialog Shift Saat Ini & Laporan Tutup Kas menampilkan rincian Penjualan Tunai '
      'per tanggal untuk shift lintas hari beserta pintasan Kas Keluar setoran kemarin',
      () {
    final kasirSrc = File('lib/screens/kasir_screen.dart').readAsStringSync();
    final dialogSrc =
        File('lib/screens/laporan_tutup_kas_dialog.dart').readAsStringSync();
    final pdfSrc =
        File('lib/services/laporan_tutup_kas_pdf.dart').readAsStringSync();
    final btSrc =
        File('lib/services/bluetooth_printer_service.dart').readAsStringSync();

    expect(kasirSrc, contains('Shift Lintas Hari'));
    expect(kasirSrc, contains('rincianPerTanggal'));
    expect(kasirSrc, contains('Setoran uang tunai shift hari sebelumnya'));
    expect(dialogSrc, contains('rincianPerTanggal'));
    expect(pdfSrc, contains('rincianPerTanggal'));
    expect(btSrc, contains('rincianPerTanggal'));
  });
}
