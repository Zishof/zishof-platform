## Rilis (mabda) v1.34.180 (build 346)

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
|| **TokoQu & KantinQu Mabda** | Windows Desktop (.exe) | `TokoQu-KantinQu-Mabda-Setup-1.34.180.exe` | 88.44 MB | `1995ead3569f58c89056dca21a65fb5e535c22ea4290b84d9ef4bd96c8f3f483` |
| **TokoQu & KantinQu Mabda** | Android Tablet/HP (.apk) | `TokoQu-KantinQu-Mabda-1.34.180.apk` | 197.87 MB | `42e553ece0ae63c3bedb2236fb243b24700779c71d2c6d094589f65a60dc14b7` |