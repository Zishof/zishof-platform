## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.162 (build 328)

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
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.162.exe` | 86.42 MB | `62f28aceaa53a16b8e4397920f61344b3d8465842260b29fe4bbc4dd0caec0ec` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.162.apk` | 195.00 MB | `ad843c5e546e0daacc9abedc34ff4965e09f14887ca6d123fd8fd4090dd20313` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.162.exe` | 86.57 MB | `3fd54b15f630eb0e0b4b3ac89e79ef7f8e00c7157a582205c466e1058d9903a0` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.162.apk` | 194.99 MB | `91ae519b4f18e21fc16c03ba176a374a5dba31c96454ed4a0b42c769499bfdb0` |