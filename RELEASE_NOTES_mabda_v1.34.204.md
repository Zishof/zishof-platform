## Rilis (mabda) v1.34.204 (build 370)

### Catatan Tambahan
- Master Menu Catering fokus Kategori Menu (tanpa waktu makan), basis porsi resep batch (mis. 100/350 porsi) dan multi-bahan bumbu, serta rincian Penjualan Tunai per tanggal pada Shift Saat Ini dan Tutup Kas lintas hari (exe+apk)

### Pembaruan & Perbaikan Utama
1. **Struktur menu sidebar kini MENGIKUTI grid Hak Akses Pedagang (Pengaturan Grup Pengguna)**:
   - Login **role apotik** pada aplikasi TokoQu & KantinQu Mabda sebelumnya menampilkan menu POS generik (*Self Order / QR Menu, Otomasi Shift Kasir, Satuan / UOM, Distribusi & Pengiriman, Produksi*) padahal seluruh kunci POS peran itu dimatikan di grid, dan menu Apotik yang dicentang justru tidak tampil.
   - Kini menu yang muncul hanya yang dicentang admin: grup **Apotik & Farmasi** (Dashboard Apotik, Kasir Apotik, Obat & Persediaan, Laporan Apotik) beserta tab di dalamnya (Formularium, Batch & Kedaluwarsa, Penerimaan PBF, Stok Opname, Retur Obat).
2. **Menu yang belum terdaftar di katalog server kini FAIL-CLOSED** (kunci tidak dikirim server = tidak boleh tampil), sama persis dengan drawer Android. Sebelumnya kunci yang hilang dianggap "boleh", sehingga menu pengelola toko bocor ke setiap peran; kini hanya Pengelola/Supervisor/Admin yang melihatnya.
3. **Grup "Apotik & Farmasi" hanya tampil untuk peran yang memegang minimal satu hak farmasi/medis** (*apotik_kasir, apotik_resep, apotik_racikan, apotik_formularium, apotik_batch, apotik_pengadaan, apotik_stok_opname, apotik_retur, apotik_narkotika, apotik_laporan, emedik_**). Kasir TokoQu/KantinQu tidak lagi melihat Dashboard Apotik kosong.
4. **Capaian rilis sebelumnya tetap disertakan penuh**: perbaikan ringkasan Stok Opname (Lebih/Kurang/Nilai Selisih), qty fisik menolak kode/barcode produk, tombol Kas / Tutup Kas selalu aktif, serta Cetak Struk & Rekap via Bluetooth Thermal ESC/POS (58mm & 80mm) dari tablet Android.
5. **Catatan data**: masker *kode produk ganda* (beberapa produk berbeda memakai kode yang sama, mis. 101528) sedang ditelusuri agar nama produk tidak tertukar saat pencarian/scan.

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
|| **Mabda** | Windows Desktop (.exe) | `Mabda-Setup-1.34.204.exe` | 88.74 MB | `412bfdde70fbd5600bfca487d66455a779c891a57090600b2542e25ca6827ae1` |
| **Mabda** | Android Tablet/HP (.apk) | `Mabda-1.34.204.apk` | 201.15 MB | `b931e6b6c28931046d0d547b2ff94e1fc42692a2614040e76e542472422d528c` |