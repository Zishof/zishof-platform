## Rilis (mabda) v1.34.185 (build 351)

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
|| **TokoQu & KantinQu Mabda** | Windows Desktop (.exe) | `TokoQu-KantinQu-Mabda-Setup-1.34.185.exe` | 88.57 MB | `ea5de3b664900d9ad5abaf593a016c8d6b18cbfce81342e695287f10027f1e56` |
| **TokoQu & KantinQu Mabda** | Android Tablet/HP (.apk) | `TokoQu-KantinQu-Mabda-1.34.185.apk` | 199.20 MB | `e84d4b793a0a69ed0daf8cc14e97a5fddc4014b02c68a002d86565f9ed0af48b` |