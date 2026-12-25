# Rilis DKB v1.34.175 (build 341) — Android + Pembaruan HPP RPA

Tanggal: 25 Desember 2026
Varian: `abchicken` / **dkb** (khusus **Android / APK** — tablet & HP kasir)
Server produksi: `https://dkb.ebisnis.id/dkb/`

## 1. Tautan unduhan

| Item | Tautan |
| :--- | :--- |
| APK Android | https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.175-build341/dkb-1.34.175.apk |
| Halaman rilis | https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.175-build341 |

- Berkas: `dkb-1.34.175.apk` — 170.058.038 byte (±162,2 MB)
- SHA-256: `d74d62dac455629a1d29361dea892480525f222b307b711c271dff88a72dfe08`
- Ditandatangani debug key untuk UAT (`AIS_ALLOW_DEBUG_SIGNING=true`).
- Tag Git: `dkb-v1.34.175-build341`. Rilis ini **tidak** menyertakan paket Windows (.exe).

## 2. Perbaikan aplikasi (keluhan operasional AB Bojong & DR Semplak)

1. **Sesi 6 jam** — tablet yang tidak dipakai > 6 jam terkunci dan minta login lagi, termasuk saat aplikasi kembali dari background (sebelumnya hanya dicek saat aplikasi dibuka dari nol).
2. **Riwayat akun di layar Masuk** — chip username yang pernah login (maks 5, bisa dihapus) + tombol lihat password. Kata sandi tidak disimpan di perangkat.
3. **Tampilan kasir lebih ringkas** — tombol *Ringkas* melipat panel keranjang menjadi tombol melayang; tombol *Mode* menyembunyikan pilihan Jenis/Mode Transaksi. Preferensi tersimpan per perangkat.
4. **Nominal pembayaran** — dialog Uang Diterima menampilkan pemisah ribuan (`Terketik: 33.000`).
5. **Struk: alamat & logo** — alamat/kota/kode pos/telepon toko otomatis di kop struk (server mengirim field alamat pada aksi `konfigurasi`); placeholder `"Alamat toko"` dihapus bila kosong. Logo struk diatur per tablet (Konfigurasi → Logo Struk).
6. **Format angka struk** — pemisah ribuan tidak lagi terpotong menjadi spasi; `pair()` ESC/POS menjamin minimal satu spasi pemisah dan memindahkan nilai ke baris berikutnya bila tidak muat.
7. **Riwayat transaksi** — menu *Riwayat Transaksi* pada menu aksi kasir (Android).
8. **Tutup paksa sesi kas (supervisor)** — tombol *Tutup Paksa Sesi (Supervisor)* di overlay Buka Kas untuk kasir pengganti saat kas kasir sebelumnya masih terbuka / tablet hilang; penutupan dicatat pada keterangan sesi.
9. **Sinkronisasi katalog** — perbaikan `no such function: json_extract` pada tablet dengan SQLite tanpa JSON1 (sinkron `produk_cache` & filter pemasok).

## 3. Pembaruan HPP bahan baku ayam (data server, tanpa update aplikasi)

Sumber: data RPA (Mbak Restina). Nilai `abchiken.produk.harga_beli_terakhir` yang dipakai rumus HPP BOM:

| Bahan baku | HPP lama | HPP baru |
| :--- | ---: | ---: |
| Ayam marinasi kecil | 3.900 | **3.784** |
| Ayam marinasi besar | 5.400 | **6.373** |
| Ayam frozen kecil | 3.900 | **5.922** |
| Ayam frozen besar | 5.400 | **8.511** |
| Kulit | 3.500 | **2.400** |

Dampak HPP produk jadi:

| Produk | HPP sebelumnya | HPP sekarang |
| :--- | ---: | ---: |
| ML01 | 8.973,99 | **8.857,99** |
| ML02 | 10.671,71 → (sebelum RPA) / 10.555,71 (benar) | **10.555,71** |
| ML03 | 10.473,99 | **11.446,99** |
| ML04 | 12.171,71 | **13.144,71** |

Total **142 dari 267 produk jadi** berubah HPP. Selisih terbesar: frozen besar **+3.111**, frozen kecil **+2.022**, marinasi besar **+973**, marinasi kecil **−116**, kulit **−1.100**.

Catatan P.10: HPP ayam marinasi besar P.10 = **Rp 5.311/pcs**, tetapi SKU P.10 belum ada di database sehingga belum bisa ditautkan ke BOM — menunggu penambahan SKU.

Backup sebelum perubahan: `abchiken.produk_hpp_backup_20261222_094615` (238 bahan baku dari Excel "Harga Jual" gudang) dan `abchiken.produk_hpp_backup_20261222_rpa` (5 bahan baku ayam).

## 4. Pasangan backend (AIS / SVN)

- **SVN r123671** — `PosApi` mengirim `tokoAlamat`/`tokoKota`/`tokoKodePos`/`tokoTelp` pada aksi `konfigurasi`; `KantinHelper.sesiKasTutup` menerima `tutup_paksa` dari SUPERVISOR/ADMIN toko.

## 5. Langkah update di tablet

1. Unduh `dkb-1.34.175.apk` dari tautan di atas.
2. Buka berkas APK → pasang pembaruan.
3. Pastikan di aplikasi tertulis **Versi 1.34.175 (build 341)**.
4. Cetak satu struk uji: cek kop (alamat toko) dan pemisah ribuan pada nominal.
