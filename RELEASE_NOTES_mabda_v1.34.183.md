## Rilis (mabda) v1.34.183 (build 349)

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
|| **TokoQu & KantinQu Mabda** | Windows Desktop (.exe) | `TokoQu-KantinQu-Mabda-Setup-1.34.183.exe` | 88.47 MB | `8720a3215495bb2764c1f13f35bfa8fd43e05a8bbb308f5d25ae8495ef4911fb` |
| **TokoQu & KantinQu Mabda** | Android Tablet/HP (.apk) | `TokoQu-KantinQu-Mabda-1.34.183.apk` | 198.16 MB | `75428886edb3499a5be6b7d5f957162a2027169eea58147932c188e7b478e4e4` |