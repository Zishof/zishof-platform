## DKB (AB Chicken) POS & Operations v2026.8.22 (build 319)

- **Varian Build**: `abchicken` / **dkb** (Desktop Windows & Android Mobile - Versi Seragam `2026.8.22+319`)
- **Endpoint Produksi**: `https://dkb.ebisnis.id/dkb/`
- **Kanal Auto-Update**: `dkb-` (keyword aset: `dkb`, verifikasi SHA-256 *fail-closed*)

### Ringkasan Kapabilitas & Pembaruan Varian DKB
1. **Paritas Penuh Desktop Windows & Android Mobile**: Installer Windows (`dkb-Setup-2026.8.22.exe`) dan paket Android (`dkb-2026.8.22.apk`) dibangun dari basis kode dan nomor versi yang sama persis (`v2026.8.22+319`).
2. **Pemisahan Layar Awal Berbasis Peran**: Akun pengelola (Admin / Supervisor) langsung diarahkan ke **Dashboard**, sedangkan akun kasir murni langsung masuk ke **Kasir / POS** tanpa menampilkan menu Pusat Operasi Rantai Pasok.
3. **Operasional Multi-Outlet, Gudang Pusat, Produksi & Pengiriman**: Mendukung siklus POS berbasis BOM & HPP otomatis, Stok Opname Harian Partial lintas format respons tenant, serta perpindahan Inventaris GA antar-outlet.
4. **Arsitektur Local-First & Pembaruan Otomatis**: Pembacaan cache SQLite instan per `toko_id`, antrean outbox transaksi idempoten saat koneksi terputus, serta deteksi pembaruan rilis `dkb-v*` otomatis di Windows dan Android.

### Riwayat Commit Terakhir (sejak `dkb-v1.34.154-build317`)
- `32da7ec ```python import zipfile`
- `0af7bd8 release(dkb): v2026.8.22+319 build & publish varian abchicken/dkb`
- `92a9cbe ```python import zipfile`
- `ade6262 fix(dkb-pos): Dashboard selalu tampil untuk kasir & supervisor di varian dkb (v1.34.154+317)`
- `2423167 feat(dkb-pos): samakan struktur menu dkb dengan albahjah; kasir->Kasir/POS, admin/supervisor->Dashboard (v1.34.153+316)`
- `388cda7 fix(dkb-pos): pisahkan menu kasir murni setara albahjah & gerbang Pusat Operasi sesuai peran (v1.34.152+315)`
- `5139793 feat(dkb-pos): ubah identitas aplikasi, binary, installer, APK, & kanal rilis dari AB-Chicken menjadi dkb (v1.34.151+314)`
- `e096b31 feat(abchicken-pos): matriks Harga Menu per Sales Type 12 kanal, resolusi SKU dual-plane, & katalog 257 menu DR Semplak (v1.34.150+313)`
- `7a765f2 fix(pos): ketahanan identitas mesin anti-mati-listrik & pemulihan sesi kas`
- `11d0ba4 feat(ebisnis): banner cakupan produk, kunci cepat 1 item, & header Excel/PDF pada Mutasi per Tanggal (v1.34.149+312)`
- `2cb633a docs(abchicken): add comprehensive POS tutorial PDF (Kasir, Backoffice, Kulakan, Stok Opname)`
- `044bc7e release(pos-desktop): v1.34.148+311 input barcode manual produk baru faktur & navigasi kategori produk`

### Artefak & Checksum SHA-256
| Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :---: | :--- |
| Windows Desktop (.exe) | `dkb-Setup-2026.8.22.exe` | 86.60 MB | `8802474756a26f5c1893c904c5ee8c0692a998b412f7e8f7612f0d8f91c4a4a3` |
| Android Mobile (.apk) | `dkb-2026.8.22.apk` | 194.76 MB | `10a43e70c7a721e6720cb113473fdeb38c76ef1ea4d0a7b30c38b035154989d4` |