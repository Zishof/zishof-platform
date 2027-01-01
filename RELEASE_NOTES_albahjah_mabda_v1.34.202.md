## Rilis (albahjah,mabda) v1.34.202 (build 368)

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
|| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.202.exe` | 88.71 MB | `b5dc50f39cc0a7ff40f17a5b0b092918befa31ab71edabfc5a61b20ecdbba63b` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.202.apk` | 200.98 MB | `f2f04773ac6202894e8976e82c690d3fdd35ab3af99f7189cfe06058fddc8e42` |
| **Mabda** | Windows Desktop (.exe) | `Mabda-Setup-1.34.202.exe` | 88.72 MB | `8eb755c8bbfd60b7ba796b955055d9429765ed2b750a797178b5f64a5b9f556e` |
| **Mabda** | Android Tablet/HP (.apk) | `Mabda-1.34.202.apk` | 200.84 MB | `10571ecc492bf957e9711f72321dd399f57abac556e3e98476e828581350f78d` |