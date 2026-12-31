# Rilis DKB v1.34.200 (build 366) — Android

Tanggal: 31 Desember 2026
Varian: `abchicken` / **dkb** (khusus **Android / APK** — tablet & HP kasir)
Server produksi: `https://dkb.ebisnis.id/dkb/`

## 1. Tautan unduhan

| Item | Tautan |
| :--- | :--- |
| APK Android | https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.200-build366/dkb-1.34.200.apk |
| Halaman rilis | https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.200-build366 |

- Berkas: `dkb-1.34.200.apk` — 175.139.683 byte (±167,0 MB)
- SHA-256: `5d498f1b444a6dc33d59929288abe9e553349c4da408c77ed62cc2f2fde927f9`
- Ditandatangani debug key untuk UAT (`AIS_ALLOW_DEBUG_SIGNING=true`).
- Tag Git: `dkb-v1.34.200-build366` (commit `c63102d`).

## 2. Isi rilis ini: 14 kategori kas keluar sesuai keputusan tim DKB

Daftar kategori pada dialog **Kas Keluar/Kas Masuk** (tablet) dan halaman **Kas** (web) diganti menjadi 14 kategori yang dipakai tim:

1. Gas
2. Galon
3. Belanja Bahan
4. Sumbangan Albahjah
5. Token Listrik
6. Inventaris
7. Lembur
8. Admin
9. Komunikasi
10. Transportasi
11. Sampah
12. Keamanan
13. Sewa Kontrakan
14. Lain-lain

- Sumber daftar: `SesiKasUtil.KATEGORI_MUTASI_KAS_STANDAR` (backend, SVN r124236), fallback JSP/JS web, dan `_kategoriDefault` Flutter (git 5985b36) — ketiga lapisan sama.
- Data lama dengan label kategori sebelumnya tetap tersimpan dan tampil di laporan historis; tidak diubah atau dihapus.
- Aturan yang tetap berjalan: kasir dan supervisor boleh mencatat kas keluar, tanpa ambang nominal dan tanpa approval; kas keluar selalu mengurangi "kas seharusnya".

## 3. Belum ada di rilis ini (rencana berikutnya)

- Bukti foto/berkas wajib untuk setiap kas keluar (perlu kolom + unggah + validasi server).
- Antrean penyimpanan saat tablet offline (catat + foto di perangkat, kirim saat tersambung).
- Laporan harian per kasir dan per outlet untuk spv & akuntan.

## 4. Cara update di tablet

1. Unduh `dkb-1.34.200.apk` dari tautan di atas → buka file APK → pasang pembaruan.
   (Aplikasi 1.34.199 build 365 tidak perlu di-uninstall.)
2. Buka aplikasi, pastikan tertulis **Versi 1.34.200 (build 366)**.
3. Uji cepat: layar **Kasir → menu ⋮ → Tutup Kas** (atau halaman **Kas** di web) → buka form kas keluar → pilih salah satu dari 14 kategori.

## 5. Catatan

- APK untuk UAT (debug key). Rilis produksi memakai keystore rilis pemilik.
- Hanya Android; tidak ada paket Windows untuk versi ini.
