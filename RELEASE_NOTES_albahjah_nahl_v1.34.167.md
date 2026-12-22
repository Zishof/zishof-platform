## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.167 (build 333)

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
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.167.exe` | 86.47 MB | `ce354abb808091b2af2227de82f03f675247bde539fcd3a1e47ef80759f9e3da` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.167.apk` | 195.68 MB | `22130156522d650e0bd6e8ac9da0901f3084f2867264173eab8472d672139ede` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.167.exe` | 86.61 MB | `2ee2556f3986b762efadaa1c66411b4527ffb02fec46e942d3a83cf4b517268f` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.167.apk` | 195.68 MB | `d1be095327d26cbfbf4ba6a3a5618c97213dfedba0556d0577217fffdc5a0a16` |