# Rilis DKB v1.34.187 (build 353) — Paritas Penuh Windows + Android, Kas Masuk/Keluar Shift, Cetak Laporan Shift & Laporan Harian Keuangan

Tanggal: 27 Desember 2026
Varian: `abchicken` / **dkb** (**Windows Desktop `.exe` + Android `.apk`**)
Server produksi: `https://dkb.ebisnis.id/dkb/` (`SVN r123820`, `buildId=BLD-20261227-022358`)

## 1. Tautan Unduhan Seragam (Desktop & Android)

| Platform | Tautan Unduhan | SHA-256 |
| :--- | :--- | :--- |
| **Android (`.apk`)** | https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.187-build353/dkb-1.34.187.apk | `b8f1ff3a7576ece6c1d30b5a4e33011d7de4eb1e985854d7b868ff65b4afb1a9` |
| **Windows Installer (`.exe`)** | https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.187-build353/dkb-Setup-1.34.187.exe | `f02678c4b6a60fb67a0d026558649a5d026558649a5d6ec97d3e4bf31cf526b258750baef87c` |
| **Halaman Rilis** | https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.187-build353 | — |

## 2. Temuan Audit Menyeluruh & Penyelesaian

1. **Sinkronisasi Penuh HPP Gudang + RPA (Termasuk P.10) ke Seluruh 267 Resep & Katalog POS (`dkb`)**:
   - Menambahkan SKU master RPA Parting-10 (`AB-ING-098 Ayam Marinasi Kecil P.10` @ `Rp 3.784/Pcs`, `AB-ING-099 Ayam Marinasi Besar P.10` @ `Rp 5.311/Pcs`, serta referensi Bag P.9 `Rp 47.001` & Bag P.10 `Rp 47.002`).
   - Menghitung ulang HPP 267 resep BOM dan menyinkronkannya ke `abchiken.produk.harga_beli_terakhir`, `koperasi.produk.hargabeli`, dan array JSON `koperasi.produk.bahanbaku` (`0` selisih; `ML01 = 8.857,99`, `ML02 = 10.555,71`, `ML03 = 11.446,99`, `ML04 = 13.144,71`, serta koreksi nilai anomali `PR20 = 1.504,16`, `MN06 = 5.153,37`, `MN07 = 2.939,62`).
   - Melengkapi metadata alamat/telepon outlet `AB Bojong` (`AB-OUT-002`) dan `DR Semplak` (`AB-OUT-079`).
2. **Kas Keluar / Kas Masuk per Shift Kasir (`koperasi.mutasi_kas_sesi`) & Cetak Laporan Shift Berjalan (X-Report)**:
   - Implementasi penuh 4-platform (ZKoss, New UI `/WEB-INF/new/`, Baru JSP, dan Flutter POS Local-First `prosesSimpanMaster` -> `sesi_kas_mutasi_simpan` / `sesi_kas_mutasi_hapus`) dengan 20 preset kategori setoran/pengeluaran harian outlet.
   - `Kas Seharusnya` kini menghitung `Modal Awal + Penjualan Tunai - Retur Tunai + Kas Masuk - Kas Keluar`, dilengkapi kuantitas **Produk Terjual**, **Produk Refund**, **Setor Tunai Bersih**, dan tombol **Cetak Laporan Shift** (Bluetooth thermal 58mm/80mm seperti `iware IW-C58XS` maupun printer Windows) sebelum shift ditutup.
3. **Perbaikan Tutup Paksa Sesi Kasir (Pergantian Shift Niken / Hendar / SPV)**:
   - `sesiKasStatus` kini selalu mengirimkan `idSesiLain` / `kodeSesiKas` / `kasirNamaLain` / `kasSaatIniLain` ketika perangkat dikunci oleh sesi kasir sebelumnya, dan `sesiKasTutup` mendukung penutupan paksa baik langsung oleh akun Supervisor maupun melalui verifikasi kredensial Supervisor di dialog kasir pengganti.
4. **Penyatuan Sumber Data Laporan POS Tenant & Laporan Baru `Form Setoran, Kas Shift & Penggunaan Barang Harian`**:
   - Seluruh laporan penjualan, sesi kasir, mutasi barang, dan kebutuhan/pemakaian bahan pada `RestaurantNetworkZkReportHelper` kini membaca gabungan `{t}.*` dan transaksi nyata POS `koperasi.*` milik outlet tenant (bebas duplikasi).
   - Menambahkan laporan **`Form Setoran, Kas Shift & Penggunaan Barang Harian`** (`laporan_setoran_harian_outlet`) sesuai format Google Sheet Keuangan DR Semplak (Blok 1 Setoran & Pengeluaran per Shift 1/2, Blok 2 Potongan Ayam Terjual AB/AK, Blok 3 Penggunaan Bahan BOM & Saldo Stok).
