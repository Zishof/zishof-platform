# HANDOVER KHUSUS VARIAN `nahl` — TokoQu Al-Bahjah An-Nahl

**Tanggal Handover:** 30 Desember 2026  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Dokumen Terkait (Terpisah per Tenant):**
- Handover Al-Bahjah Cirebon/CC1/Pancalang (`albahjah`): `HANDOVER_2026-12-30_ALBAHJAH_POS_CIREBON_CC1_PANCALANG.md`
- Handover Mabda Bogor (`mabda`): `HANDOVER_2026-12-30_MABDA_BOGOR_UNIT_PELAYANAN.md`

---

## 1. Identitas Tenant, Infrastruktur & Build Varian `nahl`

| Parameter | Nilai Resmi `nahl` |
|---|---|
| **Nama Aplikasi / Varian** | **TokoQu Al-Bahjah An Nahl** (`AppProductProfile.nahl()`, `AppVariant.isNahl`, entrypoint `lib/main_nahl.dart`) |
| **Aset Branding & Namespace** | `apps/ebisnis/assets/images/nahl/icon.png` & `login-background.jpg` (namespace penyimpanan lokal terisolasi dari `albahjah` & `mabda`) |
| **URL Server Produksi** | `https://an-nahl.santri.info/nahl` |
| **Context Path** | **`nahl`** |
| **Database PostgreSQL** | **`nahl`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |
| **Perintah Build & Publish** | `cmd.exe /c "build_albahjah_nahl.bat -Hanya nahl -Versi X.Y.Z+BUILD -ForceBump -SkipTests"` (dari `C:\opt\CodeBaseDesktopDanMobile`) |
| **Rilis GitHub Terakhir Khusus `nahl`** | [`nahl-v1.34.176-build342`](https://github.com/Zishof/zishof-platform/releases/tag/nahl-v1.34.176-build342) *(kode `main` terbaru sudah di `v1.34.199+365` / `119f5d9`, siap dibuild ulang kapan pun diperlukan)* |

### Aturan Mutlak Deploy & Database `nahl`
1. **Deploy Server WAJIB Hanya 1 Context Path (`nahl`)**:
   - **DILARANG KERAS** memanggil `/opt/build.sh` atau `/opt/build_demo.sh`, serta **DILARANG** mengubah konfigurasi jaringan server.
   - Gunakan HTTP POST ke `https://an-nahl.santri.info/nahl/Api` dengan `key` dari `C:\opt\key.txt`:
     ```json
     {
       "action": "server_build_tomcat",
       "operation": "start",
       "script": "/opt/update_aplikasi.sh",
       "contextPath": "nahl",
       "key": "<ISI_KEY_TXT>"
     }
     ```
2. **Akses Database `nahl`**:
   - Via `/nahl/Api` (`action: "server_db_query"`, `operation: "query"` read-only atau `"execute"` + `allowWrite: "true"` tanpa `DROP`/`TRUNCATE`), atau via `C:\opt\AIS\ais\src\main\docs\testkoneksi\jalankan.ps1` (`-- @tlp C:\opt\SSH\BSK_Server_Baru.tlp`, `-- @db nahl`, `-- @port 5432`).

---

## 2. Riwayat Lengkap Pengembangan & Perbaikan Khusus `nahl` di Sesi Ini

### 2.1 Rekap Produk Terjual Kumulatif & Mutasi Barang (`laporan_transaksi_screen.dart` & `produk_mutasi_barang_tab.dart`)
- Penyempurnaan laporan **Rekap Produk Terjual** dan **Rincian Produk Terjual** (filter periode, kategori/jenis produk, metode bayar, serta ekspor PDF & Excel) beserta peringatan cakupan filter multi-produk pada tab **Mutasi Barang** agar angka Saldo Awal/Akhir tidak disalahartikan ketika kata kunci mencakup beberapa varian produk sekaligus.

### 2.2 Optimistic UI, Pengaturan Perangkat POS Desktop, Rak Utama & Stok Opname
- Penerapan **Optimistic UI (`0 ms`)** lintas operasi kasir, master produk, rak, dan stok opname tanpa dialog penghambat (*blocking spinner*).
- Panduan & penyempurnaan pengaturan printer struk, ukuran kertas (`58 mm` / `80 mm`), dan laci kasir (`PengaturanLaci` & `PengaturanStruk`) pada menu **Konfigurasi** di POS Desktop Windows maupun Android.
- Dukungan penuh **Rak Utama Produk**, **SO Harian (klik kartu Produk Terjual -> popup rincian + Excel/PDF)**, **SO Grand per Produk & per Rak**, serta input/ubah **Harga Jual langsung pada Entri Faktur Kulakan**.

### 2.3 Standar Tabel Berpaginasi, Multi-Tab Workspace & Rekonsiliasi Kasir
- Penegakan paginasi wajib pada seluruh tabel, kepatuhan Kebab Menu sesuai `AGENTS.md`, **Multi-Tab Workspace Bar** di POS Desktop dengan isolasi fokus scanner (`ExcludeFocus` + `FocusScope`), klik saldo akun untuk rincian mutasi (PDF/Excel), serta **In-App Auto-Update APK Android**.

### 2.4 Fitur Bersama Terbaru di `main` yang Otomatis Tersedia Saat Rebuild `nahl` Berikutnya
Karena `nahl` dibangun dari codebase bersama `apps/ebisnis` (`main` saat ini di `119f5d9` / `SVN r124173+`), saat `nahl` di-deploy & dibuild ulang berikutnya akan otomatis membawa:
1. **Upload PIN Member Massal cepat (6–8 angka, paralel PBKDF2)** + otorisasi kasir **PIN ATAU Fingerprint** sesuai Tipe Member (`r124010`, `r124012`).
2. **Auto-Fallback Direct3D 11 WARP** untuk PC/laptop kasir Windows ber-GPU Intel HD lawas (`a69d672`).
3. **Tombol 1-Klik `Riwayat Kas` & Cetak Ulang Laporan Tutup Kas** (`r124125`, `53dfb60`).
4. **Sakelar Per-Toko `Tampilkan logo & barcode di struk`** untuk dukungan printer dot-matrix (`r124153`, `3b80bd3`).
5. **Struk Laporan Shift & Tutup Kas Ringkas ESC/POS yang Seragam antara Windows Desktop dan Android Tablet** (`r124173`, `119f5d9`).

---

## 3. Poin Pantauan / Tindak Lanjut Khusus `nahl`
1. Saat menerbitkan rilis baru untuk `TokoQu Al-Bahjah An-Nahl`, jalankan deploy server satu context `/opt/update_aplikasi.sh nahl` terlebih dahulu (pastikan kolom `cetak_logo_struk` pada `koperasi.toko` di DB `nahl` sudah ditambahkan dengan `ALTER TABLE koperasi.toko ADD COLUMN IF NOT EXISTS cetak_logo_struk boolean`), lalu jalankan `build_albahjah_nahl.bat -Hanya nahl -Versi <versi_baru> -ForceBump -SkipTests`.
2. Bila ingin merilis `albahjah` dan `nahl` dengan nomor versi seragam sekaligus, cukup panggil `build_albahjah_nahl.bat -Versi <versi_baru> -ForceBump -SkipTests` tanpa parameter `-Hanya`.
