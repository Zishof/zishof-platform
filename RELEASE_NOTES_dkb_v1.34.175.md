## DKB (AB Chicken) POS & Operations v1.34.175 (build 341)

- **Varian Build**: `abchicken` / **dkb** (Android Mobile — versi `1.34.175+341`)
- **Endpoint Produksi**: `https://dkb.ebisnis.id/dkb/`
- **Kanal Auto-Update**: `dkb-` (keyword aset: `dkb`, verifikasi SHA-256 *fail-closed*)

### Perbaikan & Permintaan Operasional (WA Kurnia / AB Bojong & DR Semplak, 19–24 Des 2026)

1. **Sesi 6 jam** — tab yang tidak dipakai > 6 jam kini terkunci dan minta login lagi, termasuk saat aplikasi kembali dari background (sebelumnya pemeriksaan hanya saat aplikasi dibuka dari nol). Batas bisa diubah di Konfigurasi → Sesi Kasir.
2. **Riwayat akun di layar Masuk** — chip username yang pernah login di perangkat (maks 5, ada tombol Hapus riwayat) + tombol mata untuk melihat password yang sedang diketik. Password **tidak** disimpan di perangkat.
3. **Tampilan kasir lebih ringkas** — tombol *Ringkas* melipat panel keranjang menjadi tombol melayang (jumlah item + total); tombol *Mode* menyembunyikan pilihan Jenis/Mode Transaksi. Preferensi tersimpan per perangkat.
4. **Nominal pembayaran** — dialog Uang Diterima menampilkan pemisah ribuan ("Terketik: 33.000").
5. **Struk: logo, alamat & format angka** — konfigurasi POS kini mengirim alamat/kota/kode pos/telepon toko sehingga kop struk lengkap; placeholder "Alamat toko" dihapus (tidak dicetak bila kosong); perbaikan tata letak agar pemisah ribuan tidak lagi terpotong menjadi spasi.
6. **Akses cepat Riwayat Transaksi** — menu *Riwayat Transaksi* di menu aksi kasir (Android).
7. **Tutup paksa sesi kas oleh supervisor** — tombol *Tutup Paksa Sesi (Supervisor)* di overlay Buka Kas untuk kasir pengganti ketika kasir sebelumnya belum menutup kas / tablet hilang. Tercatat di keterangan sesi.
8. **Sinkronisasi katalog tidak lagi gagal di tablet tertentu** — perbaikan `no such function: json_extract` (SQLite tanpa ekstensi JSON1) pada sinkronisasi `produk_cache` dan filter pemasok.
9. **Member bersifat global** lintas outlet dalam satu tenant (bisa dibatasi per toko lewat Profil Toko bila diinginkan).

### Artefak & Checksum SHA-256

| Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :---: | :--- |
| Android Mobile (.apk) | `dkb-1.34.175.apk` | 162.2 MB | `d74d62dac455629a1d29361dea892480525f222b307b711c271dff88a72dfe08` |

### Tag Rilis & Tautan Unduhan

- Tag: `dkb-v1.34.175-build341`
- Unduhan APK: `https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.175-build341/dkb-1.34.175.apk`
- Halaman rilis: `https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.175-build341`

### Catatan Build

- APK ditandatangani dengan debug key (build UAT) — `AIS_ALLOW_DEBUG_SIGNING=true`; rilis produksi tetap memakai keystore rilis milik pemilik.
- Rilis DKB saat ini **hanya untuk Android (APK)** — tablet/HP kasir. Paket Windows (.exe) tidak dirilis untuk versi ini.
