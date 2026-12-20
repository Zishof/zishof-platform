## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.163 (build 329)

### Catatan Tambahan
- auto-update OTA APK Android dalam aplikasi + isolasi cakupan member & voucher Pejuang per toko (TokoQu Banat vs Toko Al-Bahjah Depan & Laporan Keuangan)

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
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.163.exe` | 86.46 MB | `049646ed86afa6a96ac7f8f59390a2c047bd78661dfeceb898d648419e323248` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.163.apk` | 195.57 MB | `43c6af2f99653312ae91e26a1e77c58384196e0654156e5d2005257a29e7f8be` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.163.exe` | 86.62 MB | `8f2d02d334057403d39c857989f48a3322752f350061d4241df56b1e20886b9c` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.163.apk` | 195.57 MB | `a28892199583aed3770b0b0c8473c684e7f8a02b2670e2a2d96f34c17d369830` |