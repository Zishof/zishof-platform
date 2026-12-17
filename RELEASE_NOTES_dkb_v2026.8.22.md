## DKB (AB Chicken) POS & Operations v2026.8.22 (build 319)

- **Varian Build**: `abchicken` / **dkb**
- **Endpoint Produksi**: `https://dkb.ebisnis.id/dkb/`
- **Kanal Auto-Update**: `dkb-` (keyword aset: `dkb`, verifikasi SHA-256 *fail-closed*)

### Ringkasan Kapabilitas & Pembaruan Varian DKB
1. **Pemisahan Layar Awal Berbasis Peran**: Akun pengelola (Admin / Supervisor) langsung diarahkan ke **Dashboard**, sedangkan akun kasir murni langsung masuk ke **Kasir / POS** tanpa menampilkan menu Pusat Operasi Rantai Pasok.
2. **Operasional Multi-Outlet, Gudang Pusat, Produksi & Pengiriman**: Mendukung penuh siklus POS berbasis BOM & HPP otomatis, Stok Opname Harian Partial lintas format respons tenant, serta perpindahan Inventaris GA antar-outlet.
3. **Arsitektur Local-First & Pembaruan Otomatis 1-Klik**: Pembacaan cache SQLite instan per `toko_id`, antrean outbox transaksi idempoten saat koneksi terputus, serta pembaruan otomatis aplikasi Windows secara senyap dari kanal rilis `dkb-v*`.

### Riwayat Commit Terakhir (sejak `dkb-v1.34.154-build317`)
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
- `048d72c release(pos-desktop): v1.34.147+310 sisa stok & barcode kasir serta isolasi produk_cache multi-toko`
- `25f81ba release(pos-desktop): v1.34.146+309 ceklis multi-pilih Divisi & Kategori Member pada Template Topup Voucher`

### Artefak & Checksum SHA-256
| Berkas | Ukuran | SHA-256 |
| :--- | :---: | :--- |
| `dkb-Setup-2026.8.22.exe` | 86.60 MB | `8802474756a26f5c1893c904c5ee8c0692a998b412f7e8f7612f0d8f91c4a4a3` |