## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.161 (build 327)

### Pembaruan & Perbaikan Utama
1. **Sinkronisasi Otomatis Stok Produk & Stok Rak Seketika Setelah Retur Penjualan / Koreksi Nota**:
   - Memperbaiki perhitungan ulang sisa stok barang dan stok rak saat transaksi **Retur Penjualan** disimpan, diubah, atau dibatalkan, sehingga barang retur yang berstatus *Kembalikan ke Stok* langsung menambah sisa stok tanpa tertahan pada angka sebelum retur.
   - Menyegarkan otomatis tampilan sisa stok di layar **Produk** dan **Kasir / POS** pada aplikasi Desktop Windows (.exe) maupun Tablet/HP Android (.apk) segera setelah Retur Penjualan, Retur Pembelian, Kulakan, atau Koreksi Transaksi dilakukan tanpa perlu menekan tombol *Sinkron Produk* secara manual.
2. **Cetak Struk, Laporan Tutup Kas & Rekap Item via Bluetooth Thermal Langsung dari Tablet Android**:
   - Dukungan native **Bluetooth Thermal ESC/POS (58mm & 80mm)** langsung dari aplikasi Android serta filter **Pejuang Banat Cirebon 1** pada modul Pelanggan & Saldo Voucher tetap disertakan penuh.

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.161.exe` | 86.42 MB | `caf003cb805138a872d8e14a93c63561ce94da9358dffee5a3db83e9da02162e` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.161.apk` | 194.99 MB | `659a87167bb3fba870c42f493ea6ca818093ba991be1b265e8565b6c6b43c7a7` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.161.exe` | 86.57 MB | `1f1a62f59d915e8af4c38c8b07b11875ec088df5550d0914a51df8e6db7ae58a` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.161.apk` | 194.98 MB | `9d832f45a52af4132fcec20522088b160695295451d12fd17c8c90da33d6cfbe` |