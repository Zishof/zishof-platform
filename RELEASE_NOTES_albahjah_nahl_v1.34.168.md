## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.168 (build 334)

### Pembaruan & Perbaikan Utama
1. **Stok Opname — Ringkasan (Lebih / Kurang / Nilai Selisih) tidak lagi salah & tidak lagi basi**:
   - Pada layar *Proses Stok Opname, Berita Acara & Adjustment*, ringkasan dokumen sebelumnya bisa menampilkan angka terbalik: *Lebih +4 | Kurang 4 | Estimasi Nilai Selisih Rp 4*, padahal rincian itemnya *+4 pcs / Rp 22.650*.
   - Perbaikan di server (r123519) menghitung ulang ringkasan dengan benar, termasuk untuk dokumen yang sudah *DISETUJUI / terkunci permanen* (item tetap tidak diubah).
   - Angka dokumen yang sudah terlanjur tersimpan salah ikut dikoreksi (mis. DSO/1/202612/0004 → Lebih +4 / Kurang 0 / Rp 22.649,6; DSO/1/202612/0005 → +682 / 60 / Rp 1.791.959,9).
2. **Stok Opname — qty fisik tidak bisa lagi terisi kode/barcode produk (selisih melambung)**:
   - Kolom *Stok Fisik / Qty Fisik* kini hanya menerima angka, dan sistem menolak penyimpanan bila angka qty sama persis dengan kode/barcode produk (biasanya karena hasil scanner salah kolom) — dengan pesan edukatif.
   - Dialog Proses SO menampilkan konfirmasi tambahan bila selisih sangat besar sebelum disimpan.
3. **Perbaikan Ganti Shift / Closing Kasir (tombol "Kas" tidak lagi mati/disabled)**:
   - Tombol **Kas / Tutup Kas** kini selalu aktif — menjadi **"Cek Kas"** saat status sesi belum terbaca, dan memeriksa ulang saat sesi masih di perangkat lain.
4. **Sinkronisasi Otomatis Stok Produk & Stok Rak Setelah Retur Penjualan / Koreksi Nota**, serta **Cetak Struk, Laporan Tutup Kas & Rekap Item via Bluetooth Thermal ESC/POS (58mm & 80mm) langsung dari Tablet Android** tetap disertakan penuh.
5. **Catatan data**: masker *kode produk ganda* (beberapa produk berbeda memakai kode yang sama, mis. 101528) sedang ditelusuri agar nama produk tidak tertukar saat pencarian/scan.

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
|| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.168.exe` | 86.49 MB | `0dc483462f165b675415e099bbf6c1cf714ebc3868dde0c3882c4fc1a403da0e` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.168.apk` | 195.68 MB | `97c25f1664e483c486868a2e3233602b1d82b8af4168bb1e3ebd9a1e00c1f8c6` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.168.exe` | 86.61 MB | `ca9df22e64b6f15ef2fd29c2692c215b7aa7371e7adf4e7e33a788df0e865101` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.168.apk` | 195.68 MB | `dabeb019434c6180b20d7f7e0fd85daaf8ed6e9cf3eae3c642397da21cb314f0` |