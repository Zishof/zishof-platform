## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.165 (build 331)

### Pembaruan & Perbaikan Utama
1. **Perbaikan Ganti Shift / Closing Kasir (tombol "Kas" tidak lagi mati/disabled)**:
   - Tombol **Kas / Tutup Kas** di layar Kasir/POS sebelumnya tampak *disabled* (abu-abu) saat status sesi kas belum terbaca atau ketika sesi masih terikat perangkat lain, sehingga kasir tidak bisa melakukan *closing pergantian shift*.
   - Sekarang tombol tersebut **selalu aktif** dan menjadi **"Cek Kas"** saat status belum terbaca, serta memeriksa ulang status sesi saat sesi masih di perangkat lain — kasir selalu punya jalan untuk menutup shift tanpa terkunci.
   - Menu aksi mobile juga disamakan: item kas selalu bisa ditekan, dan saat sesi di perangkat lain diarahkan ke pemeriksaan ulang (bukan dialog Buka Kas polos yang menyesatkan).
2. **Sinkronisasi Otomatis Stok Produk & Stok Rak Seketika Setelah Retur Penjualan / Koreksi Nota**:
   - Menyegarkan otomatis tampilan sisa stok di layar **Produk** dan **Kasir / POS** setelah Retur Penjualan, Retur Pembelian, Kulakan, atau Koreksi Transaksi, tanpa perlu menekan tombol *Sinkron Produk* secara manual.
3. **Cetak Struk, Laporan Tutup Kas & Rekap Item via Bluetooth Thermal Langsung dari Tablet Android**:
   - Dukungan native **Bluetooth Thermal ESC/POS (58mm & 80mm)** langsung dari aplikasi Android serta filter **Pejuang Banat Cirebon 1** pada modul Pelanggan & Saldo Voucher tetap disertakan penuh.

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.165.exe` | 86.48 MB | `0e9d25fbb35e1745e4b2a96a38be63b6ca66f56b4020f7def595f225016f0197` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.165.apk` | 195.64 MB | `d4fcc20875c62c1b812dba8502a028e018a43f43ccc4b1e1774cc474455c4736` |