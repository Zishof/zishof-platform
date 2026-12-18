## DKB (AB Chicken) POS & Operations v2026.8.23 (build 324)

- **Varian Build**: `abchicken` / **dkb** (Desktop Windows & Android Mobile - Versi Seragam `2026.8.23+324`)
- **Endpoint Produksi**: `https://dkb.ebisnis.id/dkb/`
- **Kanal Auto-Update**: `dkb-` (keyword aset: `dkb`, verifikasi SHA-256 *fail-closed*)

### Ringkasan Kapabilitas & Pembaruan Varian DKB
1. **Paritas Penuh Desktop Windows & Android Mobile**: Installer Windows (`dkb-Setup-2026.8.23.exe`) dan paket Android (`dkb-2026.8.23.apk`) dibangun dari basis kode dan nomor versi yang sama persis (`v2026.8.23+324`).
2. **Pemisahan Layar Awal Berbasis Peran**: Akun pengelola (Admin / Supervisor) langsung diarahkan ke **Dashboard**, sedangkan akun kasir murni langsung masuk ke **Kasir / POS** tanpa menampilkan menu Pusat Operasi Rantai Pasok.
3. **Operasional Multi-Outlet, Gudang Pusat, Produksi & Pengiriman**: Mendukung siklus POS berbasis BOM & HPP otomatis, Stok Opname Harian Partial lintas format respons tenant, serta perpindahan Inventaris GA antar-outlet.
4. **Arsitektur Local-First & Pembaruan Otomatis**: Pembacaan cache SQLite instan per `toko_id`, antrean outbox transaksi idempoten saat koneksi terputus, serta deteksi pembaruan rilis `dkb-v*` otomatis di Windows dan Android.

### Riwayat Commit Terakhir (sejak `dkb-v2026.8.22-build319`)
- `0bbbade === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === feat(produk,kasir,dkb): editor Harga Jual per Kanal Penjualan di form Produk, badge kategori & wrap kartu Kasir, serta kunci versi build DKB`
- `0bb4a23 release(dkb): v2026.8.23+324 build & publish exe & apk varian abchicken/dkb`
- `72fc138 === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === feat(kasir,produk): badge kategori kiri atas & wrap kartu kasir, serta hidrasi presisi HPP satuan resep DKB`
- `1f39e77 === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === feat(kasir): tampilkan badge kategori kecil di kiri atas kartu produk & wrap nama produk panjang ke bawah`
- `267a541 release(albahjah,nahl): v1.34.158+323 cetak printer bluetooth tablet langsung, filter pejuang banat cirebon 1 & rilis exe+apk`
- `9e4e129 === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === fix(albahjah,nahl): cetak thermal bluetooth tablet langsung, filter hierarki pejuang banat cirebon 1 & build_albahjah_nahl.bat`
- `c00e7fd === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === fix(albahjah,nahl): cetak thermal bluetooth tablet langsung, filter hierarki pejuang banat cirebon 1 & build_albahjah_nahl.bat`
- `4a35e4f === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === fix(albahjah,nahl): cetak thermal bluetooth tablet langsung, filter hierarki pejuang banat cirebon 1 & build_albahjah_nahl.bat`
- `688d28b === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === fix(albahjah,nahl): cetak thermal bluetooth tablet langsung, filter hierarki pejuang banat cirebon 1 & build_albahjah_nahl.bat`
- `4379058 === [1] PESAN COMMIT GIT (CodeBaseDesktopDanMobile - Flutter) === fix(albahjah,nahl): cetak struk bluetooth tablet langsung, filter pejuang banat cirebon 1 & build_albahjah_nahl.bat`
- `35d2a5c release(dkb): v2026.8.22+319 build & publish apk android varian abchicken/dkb`
- `32da7ec ```python import zipfile`

### Artefak & Checksum SHA-256
| Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :---: | :--- |
| Windows Desktop (.exe) | `dkb-Setup-2026.8.23.exe` | 86.63 MB | `a70b1d6659a8823fdcbbd1cbc324bbb8f2577d4b4da953f31e1669972f66ecef` |
| Android Mobile (.apk) | `dkb-2026.8.23.apk` | 195.20 MB | `c09132bce2a377538c991ece9b257f75249aa5d7dbf99468a39cc3ffb12ff7a5` |