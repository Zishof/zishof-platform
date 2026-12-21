## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.164 (build 330)

### Catatan Tambahan
- perbaikan installer Windows otomatis tutup proses aplikasi lama (bebas error DeleteFile code 5 camera_windows_plugin.dll) + dukungan alur distribusi Gudang Utama ke Toko Cabang (SOP 01, 09, 16)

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
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.164.exe` | 86.46 MB | `7c48c467ea7ff5ad81904cedf104055da407159acaf2bc47fa63c67ccd0de656` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.164.apk` | 195.57 MB | `e195004916952a2445f809af4c92d9abf39443f306c3731e54eb9d065dc85880` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.164.exe` | 86.62 MB | `0e6e9c721e20320e2a584d51b27a1abd466b512068fd509115e5f12e0c4af03f` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.164.apk` | 195.57 MB | `ad51a1b29bb8de5d863d8538668220016151595b2aa6a2bf73dc3f51332dc3da` |