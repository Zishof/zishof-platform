# HANDOVER KHUSUS VARIAN `dkb` — DKB (PT Dua Karya Berkah / AB Chicken) POS & Operations

**Tanggal Handover:** 31 Desember 2026  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Status Produksi `dkb`:** Server `https://dkb.ebisnis.id/dkb/` aktif (`SVN r123820+`, siap di-update ke `HEAD r124173+` kapan pun diperlukan) & GitHub Release aktif di [`dkb-v1.34.187-build353`](https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.187-build353) (`.exe` + `.apk`).  
**Dokumen Terkait (Terpisah per Tenant):**
- Handover Al-Bahjah Cirebon/CC1/Pancalang (`albahjah`): `HANDOVER_2026-12-30_ALBAHJAH_POS_CIREBON_CC1_PANCALANG.md`
- Handover An-Nahl (`nahl`): `HANDOVER_2026-12-30_NAHL_TOKOQU_ANNAHL.md`
- Handover Mabda Bogor (`mabda`): `HANDOVER_2026-12-30_MABDA_BOGOR_UNIT_PELAYANAN.md`

---

## 1. Identitas Tenant, Infrastruktur & Build Varian `dkb`

| Parameter | Nilai Resmi `dkb` |
|---|---|
| **Nama Aplikasi / Varian** | **`dkb`** — PT Dua Karya Berkah / AB Chicken POS & Operations |
| **Kode Profil Internal Flutter** | `kode: 'abchicken'` (`AppProductProfile.abChicken()`, `AppVariant.isAbChicken`, `namaAplikasi: 'dkb'`, `namaSidebar: 'dkb'`, `updateAssetKeyword: 'dkb'`, `updateTagPrefix: 'dkb-'`) |
| **Grup Fitur & Layar Awal** | `{FiturGrup.pos, FiturGrup.inventorySales}`, `layarAwalDkbSesuaiPeran()` (kasir langsung masuk Kasir/POS; supervisor/admin masuk sesuai hak akses) |
| **Aset Branding** | `apps/ebisnis/assets/images/abchicken/icon.png` |
| **URL Server Produksi** | `https://dkb.ebisnis.id/dkb` (`https://dkb.ebisnis.id/dkb/`) |
| **Context Path** | **`dkb`** |
| **Database PostgreSQL** | **`dkb`** di `C:\opt\SSH\BSK_Server_Baru.tlp` (`38.47.178.46`) port `5432` (skema terdedikasi `abchiken.*` + `koperasi.*` + `public.tenant_registry`; profil uji: `docs/testkoneksi/dkb.sql`) |
| **Perintah Build & Publish (`.exe` + `.apk`)** | `cd apps\ebisnis && flutter clean && flutter pub get && cd ..\.. && build_dkb.bat -Versi X.Y.Z+BUILD -ForceBump -SkipTests` *(tersedia juga `-OnlyApk` / `build_dkb_apk.bat` atau `-OnlyExe`)* |
| **Rilis GitHub Aktif Terakhir** | [`dkb-v1.34.187-build353`](https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.187-build353) *(kode `main` terbaru sudah di `v1.34.199+365` / `119f5d9`, siap dibuild ulang kapan pun diperlukan)* |

### Aturan Mutlak Deploy & Database `dkb`
1. **Deploy Server WAJIB Hanya 1 Context Path (`dkb`)**:
   - **DILARANG KERAS** memanggil `/opt/build.sh` atau `/opt/build_demo.sh`, serta **DILARANG** menyentuh konfigurasi jaringan server di host/VM mana pun.
   - Gunakan HTTP POST ke `https://dkb.ebisnis.id/dkb/Api` dengan `key` dari `C:\opt\key.txt`:
     ```json
     {
       "action": "server_build_tomcat",
       "operation": "start",
       "script": "/opt/update_aplikasi.sh",
       "contextPath": "dkb",
       "key": "<ISI_KEY_TXT>"
     }
     ```
   - Pantau progresnya dengan `"operation": "status"` dan `"buildId": "BLD-..."` hingga `state == "SUCCESS"` dan `svnUpdateFailed == false`.
2. **Akses Database `dkb`**:
   - Via `/dkb/Api`: `action: "server_db_query"`, `operation: "query"` (otomatis read-only) atau `operation: "execute"` dengan `allowWrite: "true"` (blokir permanen `DROP`/`TRUNCATE`).
   - Via profil SQL lokal: `C:\opt\AIS\ais\src\main\docs\testkoneksi\dkb.sql` menggunakan `jalankan.ps1` (`-- @tlp C:\opt\SSH\BSK_Server_Baru.tlp`, `-- @db dkb`, `-- @port 5432`).

---

## 2. Riwayat Lengkap Pengembangan & Audit Khusus `dkb`

### 2.1 Sinkronisasi Penuh HPP Gudang + RPA (Termasuk Parting-10 / P.10) ke 267 Resep BOM & Katalog POS
- Penambahan SKU master bahan baku RPA Parting-10:
  - `AB-ING-098 Ayam Marinasi Kecil P.10` (`Rp 3.784 / Pcs`)
  - `AB-ING-099 Ayam Marinasi Besar P.10` (`Rp 5.311 / Pcs`)
  - Referensi kemasan Bag P.9 (`Rp 47.001`) & Bag P.10 (`Rp 47.002`).
- Perhitungan ulang HPP seluruh **267 resep Bill of Materials (BOM)** dan sinkronisasi 3 arah antara `abchiken.produk.harga_beli_terakhir`, `koperasi.produk.hargabeli`, dan array JSON `koperasi.produk.bahanbaku` hingga **`0` selisih** (termasuk verifikasi `ML01 = 8.857,99`, `ML02 = 10.555,71`, `ML03 = 11.446,99`, `ML04 = 13.144,71`, serta koreksi nilai anomali `PR20 = 1.504,16`, `MN06 = 5.153,37`, `MN07 = 2.939,62`).
- Kelengkapan metadata alamat & nomor telepon outlet seperti `AB Bojong` (`AB-OUT-002`) dan `DR Semplak` (`AB-OUT-079`) agar tercetak rapi pada header struk.

### 2.2 Master Menu, Resep BOM, & Harga Jual per Kanal Penjualan (*Sales Type*)
- Editor **Harga Jual per Kanal Penjualan (*Sales Type*: Dine-In, Take Away, Delivery/Ojol, dll.)** langsung pada form Produk POS.
- Tampilan kartu produk Kasir F&B yang ergonomis: **badge kategori kecil di kiri atas kartu** dan *word-wrap* nama menu panjang agar tidak terpotong di layar tablet maupun desktop.
- Kontrak struktur menu & navigasi (`lib/services/abchicken_feature_contract.dart`) diselaraskan dengan standar operasional POS F&B multi-outlet.

### 2.3 Kas Masuk / Kas Keluar Shift (`koperasi.mutasi_kas_sesi`), Cetak Laporan Shift & Tutup Paksa Supervisor
- **Mutasi Kas Shift Local-First (20 Preset Kategori Operasional Outlet)**:
  - Mendukung pencatatan pengeluaran/pemasukan laci kasir selama shift berjalan (*Transportasi/Kurir Lalamove/Ojol*, *Belanja Es Batu/Galon/Gas/Bahan Darurat*, *Token Listrik*, *Lemburan*, *General Cleaning*, *Setoran Kas Sementara*, dll.) secara offline-first (`sesi_kas_mutasi_simpan` / `sesi_kas_mutasi_hapus`) di Flutter POS, ZKoss, New UI, dan Baru JSP.
  - Rumus `Kas Seharusnya = Modal Awal + Penjualan Tunai - Retur Tunai + Kas Masuk - Kas Keluar`, lengkap informasi **Produk Terjual**, **Produk Refund**, dan **Setor Tunai Bersih**.
- **Cetak Laporan Shift Berjalan (X-Report)** langsung ke printer thermal Bluetooth 58mm/80mm (seperti `iware IW-C58XS` di outlet DR Semplak) maupun printer kasir Windows sebelum shift ditutup.
- **Tutup Paksa Sesi Kasir Lintas Shift (`sesiKasStatus` & `sesiKasTutup`)**:
  - Ketika tablet/PC kasir masih terkunci oleh sesi kasir shift sebelumnya (mis. pergantian shift Niken / Hendar), kasir berikutnya dapat memicu Tutup Paksa dengan otorisasi kredensial Supervisor langsung di dialog, atau ditutup langsung oleh akun Supervisor.

### 2.4 Penyatuan Sumber Data Laporan Outlet & `Form Setoran, Kas Shift & Penggunaan Barang Harian`
- `RestaurantNetworkZkReportHelper` menggabungkan data skema tenant `abchiken.*` dan transaksi nyata POS `koperasi.*` milik outlet secara bebas duplikasi untuk seluruh laporan penjualan, sesi kasir, mutasi barang, dan pemakaian bahan baku BOM.
- Penambahan laporan khusus **`Form Setoran, Kas Shift & Penggunaan Barang Harian`** (`laporan_setoran_harian_outlet`) yang mereplikasi format rekonsiliasi Google Sheet Keuangan outlet (Blok 1 Setoran & Pengeluaran per Shift 1/2, Blok 2 Potongan Ayam Terjual Ayam Besar/Ayam Kecil, Blok 3 Penggunaan Bahan Baku BOM & Saldo Stok).

---

## 3. Peningkatan Terbaru di `main` (`v1.34.199+365` / `SVN r124173+`) yang Siap Dibawa Saat Update `dkb` Berikutnya

Apabila server `/dkb` di-deploy ulang dan aplikasi `dkb` dibuild ulang dari `HEAD` saat ini, `dkb` otomatis memperoleh peningkatan lintas-varian berikut:
1. **Penyeragaman Struk Laporan Shift & Tutup Kas Ringkas ESC/POS di Windows = Android (`r124173`, `119f5d9`)**:
   - PC Windows kasir kini mencetak Laporan Shift & Tutup Kas langsung melalui **RAW ESC/POS (`cetakRawKasir`) berformat ringkas 1 baris per metode** persis seperti hasil cetak Bluetooth thermal tablet Android (`iware IW-C58XS`), sehingga angka rupiah di sisi kanan pada kertas roll 58mm tidak pernah terpotong oleh margin driver PDF Windows.
   - `StrukScreen._cetakStruk` pada Windows juga selalu memuat `PengaturanStruk.instance.muat()` terlebih dahulu sehingga ukuran kertas `58 mm` / `80 mm` selalu dihormati sejak aplikasi baru dibuka.
2. **Akses 1-Klik `Riwayat Kas` & Cetak Ulang Laporan Tutup Kas (`r124125`, `53dfb60`)**:
   - Tombol **`Riwayat Kas`** tersedia langsung di header layar Kasir serta tombol **`Lihat & Cetak`** pada tab `Report Sesi / Tutup Kas`, `Ringkasan -> Sesi Kas`, dan `Konfigurasi -> Sesi Kasir`.
3. **Sakelar Per-Toko `Tampilkan logo & barcode di struk` (`r124153`, `3b80bd3`)**:
   - Mendukung outlet/gudang yang menggunakan printer dot-matrix kertas rangkap (`Konfigurasi -> Profil Toko -> kartu Logo Struk`).
4. **Auto-Fallback Direct3D 11 WARP (`a69d672`, `26dc78e`)**:
   - Mencegah *force-close* pada PC/laptop kasir Windows dengan GPU Intel HD generasi lama.
5. **Ketahanan Jaringan Multi-WAN / ISP (`api_client.dart`)**:
   - Persistent HTTP Keep-Alive + `connectionTimeout: 7s` Fast Connect Failover untuk koneksi outlet yang memakai router dual-ISP / sinyal seluler fluktuatif.

---

## 4. Artefak Rilis Aktif & Poin Tindak Lanjut `dkb`

### 4.1 Tautan Unduhan Rilis Aktif Saat Ini (`dkb-v1.34.187-build353`)
- **Android Tablet/HP (`.apk`)**:  
  `https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.187-build353/dkb-1.34.187.apk`
- **Windows Desktop Installer (`.exe`)**:  
  `https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.187-build353/dkb-Setup-1.34.187.exe`

### 4.2 Checklist Sebelum Deploy & Rilis Baru `dkb`
1. Sebelum men-deploy `HEAD` SVN terbaru ke `/dkb`, tambahkan kolom idempoten berikut pada DB `dkb` melalui `/dkb/Api` (`server_db_query` -> `execute`, `allowWrite: "true"`):
   ```sql
   ALTER TABLE koperasi.toko ADD COLUMN IF NOT EXISTS cetak_logo_struk boolean;
   ```
   *(serta pada `new_audit.toko__audit` apabila tabel audit tersebut ada di DB `dkb`)*.
2. Jalankan deploy satu context `/opt/update_aplikasi.sh dkb` melalui `https://dkb.ebisnis.id/dkb/Api` dan tunggu hingga `SUCCESS COMPLETED 100`.
3. Untuk menerbitkan installer Windows + APK Android versi baru secara seragam, jalankan `flutter clean` + `flutter pub get` di `apps\ebisnis`, lalu `build_dkb.bat -Versi <versi_baru> -ForceBump -SkipTests`, dan verifikasi `isDraft == false` serta kelengkapan berkas `.exe` + `.apk` pada GitHub Releases.
