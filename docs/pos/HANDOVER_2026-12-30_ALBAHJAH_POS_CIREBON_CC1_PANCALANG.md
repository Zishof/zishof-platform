# HANDOVER KHUSUS VARIAN `albahjah` — Al-Bahjah POS (Cirebon Pusat, 6 Gerai CC1, & TokoQu Pancalang)

**Tanggal Handover:** 30 Desember 2026  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Dokumen Terkait (Terpisah per Tenant):**
- Handover An-Nahl (`nahl`): `HANDOVER_2026-12-30_NAHL_TOKOQU_ANNAHL.md`
- Handover Mabda Bogor (`mabda`): `HANDOVER_2026-12-30_MABDA_BOGOR_UNIT_PELAYANAN.md`

---

## 1. Identitas Tenant, Infrastruktur & Build Varian `albahjah`

| Parameter | Nilai Resmi `albahjah` |
|---|---|
| **Nama Aplikasi / Varian** | **Al-Bahjah POS** (`AppProductProfile.alBahjah()`, `AppVariant.isAlBahjah`) |
| **Aset Branding** | `apps/ebisnis/assets/images/albahjah/icon.png` & `login-background.png` |
| **URL Server Produksi** | `https://ecampus.staialbahjah.ac.id/albahjah` / `https://siraj.albahjah.or.id/albahjah` |
| **Context Path** | **`albahjah`** |
| **Topologi Server** | Proxy Apache **`bsk` (`38.47.178.46`)** -> Tomcat **di host yang sama (`bsk`)**: AJP `127.0.0.1:7409`, HTTP `7480`, standby AJP `192.168.45.128:8009` (`status=+H`). **`pb` (`38.47.178.42`) TIDAK melayani `/albahjah`** — tidak ada `<Context path="/albahjah">` di seluruh `server.xml` pb. |
| **Perintah Deploy Server** | `ssh -n -o BatchMode=yes bsk '/opt/update_aplikasi.sh albahjah'` (skrip ada di `bsk`; `docBase` aktif = `/opt/tomcat/master_webapp`) |
| **Database PostgreSQL** | **`albahjah`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |
| **Perintah Build & Publish** | `cmd.exe /c "build_albahjah_nahl.bat -Hanya albahjah -Versi X.Y.Z+BUILD -ForceBump -SkipTests"` (dari `C:\opt\CodeBaseDesktopDanMobile`) |
| **Rilis GitHub Terakhir Khusus `albahjah`** | [`albahjah-v1.34.176-build342`](https://github.com/Zishof/zishof-platform/releases/tag/albahjah-v1.34.176-build342) *(kode `main` terbaru sudah di `v1.34.199+365` / `119f5d9`, siap dibuild ulang kapan pun diperlukan)* |

### Aturan Mutlak Deploy & Database `albahjah`
1. **Deploy Server WAJIB Hanya 1 Context Path (`albahjah`)**:
   - **DILARANG KERAS** memanggil `/opt/build.sh` atau `/opt/build_demo.sh`, serta **DILARANG** menyentuh konfigurasi jaringan server.
   - Gunakan HTTP POST ke `https://siraj.albahjah.or.id/albahjah/Api` dengan `key` dari `C:\opt\key.txt`:
     ```json
     {
       "action": "server_build_tomcat",
       "operation": "start",
       "script": "/opt/update_aplikasi.sh",
       "contextPath": "albahjah",
       "key": "<ISI_KEY_TXT>"
     }
     ```
2. **Akses Database `albahjah`**:
   - Via `/albahjah/Api` (`action: "server_db_query"`, `operation: "query"` read-only atau `"execute"` + `allowWrite: "true"` tanpa `DROP`/`TRUNCATE`), atau via `C:\opt\AIS\ais\src\main\docs\testkoneksi\jalankan.ps1` (`-- @tlp C:\opt\SSH\BSK_Server_Baru.tlp`, `-- @db albahjah`, `-- @port 5432`).

---

## 2. Riwayat Lengkap Pengembangan & Migrasi Data Khusus `albahjah` di Sesi Ini

### 2.1 Ekspansi 6 Gerai Baru `TokoQu CC1` (1 Gudang Utama + 5 Toko, SVN `r123063`–`r123064`)
Berdasarkan rekaman diskusi operasional serta berkas `master_produk.xlsx` dan `NAMA_TOKO_DAN_PEJUANG_TOKOQU.xlsx`, telah dibangun dan distandardisasi 6 unit usaha baru di DB `albahjah` (`koperasi.toko`):
1. **`CC1 000 - GUDANG UTAMA`** (`id = 14`)
2. **`CC1 001 - SHOPPING CENTER BANAT`** (`id = 12`)
3. **`CC1 002 - SHOPPING CENTER BANIN`** (`id = 13`)
4. **`CC1 003 - TOKOQU BANAT`** (`id = 7`)
5. **`CC1 004 - TOKOQU SD BANAT`** (`id = 9597241`)
6. **`CC1 005 - TOKOQU SD BANIN`** (`id = 11`)

- **Master Produk**: Sebanyak **`3.044` master produk** diimpor seragam ke ke-6 unit (`18.264` baris produk) dengan stok awal `0` siap SO/Kulakan.
- **Migrasi Akun Pejuang Asli**: Seluruh 15 akun sementara berawalan `tq_*` telah **dinonaktifkan**, lalu digantikan dengan **15 akun kepegawaian asli masing-masing Pejuang** sehingga setiap kasir/koordinator login memakai username & password akun pegawai lamanya (dilengkapi fitur ganti password langsung di dalam aplikasi POS Desktop/Android).

### 2.2 Isolasi Cakupan Member & Voucher Pejuang per Toko (`r123190`, `v1.34.163+329`)
- Dibangun mesin `ais/action/servlet/api/CakupanMemberTokoUtil.java` dengan paritas penuh di ZKoss (`TokoAction`), New UI (`TokoGenericCrudAdapter`), Kantin JSP (`toko.jsp`), dan Flutter POS (`Konfigurasi -> Profil Toko` + isolasi cache member lokal per `tokoId`).
- Memungkinkan ke-6 gerai `TokoQu CC1` dikunci hanya melayani kelompok member/voucher yang ditentukan (mis. Pejuang Banat CC1), sementara `Toko Al-Bahjah Cirebon` depan mengecualikan kelompok tersebut agar pemotongan voucher tidak tertukar antar-unit.

### 2.3 Go-Live Penuh `TokoQu Al-Bahjah Pancalang` (`id = 10`, Kode `0010000030`)
- Berdasarkan percakapan grup WA Pancalang & berkas `ECAMPUS_PANCALANG.xlsx`:
  1. Dilakukan pencadangan & pembersihan 342 produk uji coba lama pada toko `id = 10`.
  2. Dimigrasikan secara bersih **`247` produk final** lengkap beserta harga pokok, harga jual, barcode, satuan, dan **Saldo Awal (`OPENING_BALANCE`)** dengan total nilai persediaan **`Rp 12.104.656,67`**.
  3. Dipetakan **`173` posisi rak fisik** produk hingga status `TokoQu Pancalang` **100% siap jualan**.

### 2.4 Rak Utama, SO Grand & Perbaikan Bug Tabel `Proses Stok Opname` (`v1.34.171`–`v1.34.176`)
- **Rak Utama Produk & SO Grand**: Penjualan kasir otomatis memotong stok pada **Rak Utama** produk; tersedia mode **SO Grand per Produk & per Rak** lengkap dengan tombol Unduh/Unggah Excel langsung di toolbar serta impor penuh pemetaan rak fisik (`SHOWCASE CASHIER`, `RAK SINGLE & COOLER`, `FLOOR`, `RAK A03`) di DB `albahjah`.
- **Perbaikan Bug Kolom Tabel `Proses Stok Opname, Berita Acara & Adjustment`**:
  - Menangani kasus pada dokumen `DSO/1/202612/0002` (`SO_GRAND`, `dokumen_id = 3`) di mana baris tabel sempat merender kode produk di seluruh kolom; diperbaiki pada `StokOpnameWorkflowHelper.java` (`namaTampil`, fallback harga beli) dan `apps/ebisnis/lib/screens/proses_stok_opname_dialog.dart` + uji regresi `test/master_offline_kontrak_test.dart`.

### 2.5 Fitur Bersama Terbaru di `main` yang Otomatis Tersedia Saat Rebuild `albahjah` Berikutnya
Apabila `albahjah` di-deploy & dibuild ulang dari `HEAD` saat ini (`SVN r124173+`, `Git 119f5d9`), `albahjah` juga otomatis mendapatkan:
1. **Multi-Tab Workspace POS Desktop** dengan isolasi fokus scanner antar-tab, **In-App Auto-Update APK Android**, dan **Drill-Down Saldo Akun** (PDF/Excel).
2. **Perbaikan Upload PIN Member Massal (6–8 angka, paralel PBKDF2 cepat)** dan pilihan **PIN ATAU Fingerprint** mengikuti aturan Tipe Member (`r124010`, `r124012`).
3. **Auto-Fallback Direct3D 11 WARP** untuk PC/laptop Windows ber-GPU Intel HD generasi lama (`a69d672`).
4. **Akses 1-Klik Cetak Ulang Laporan Tutup Kas** (`Riwayat Kas` di layar Kasir & `Report Sesi / Tutup Kas`, `53dfb60`).
5. **Sakelar Per-Toko `Tampilkan logo & barcode di struk`** untuk printer dot-matrix (`r124153`, `3b80bd3`).
6. **Penyeragaman Struk Laporan Shift & Tutup Kas Ringkas ESC/POS di Windows = Android** serta **pemisahan otomatis transaksi/laporan `Saldo Santri` per unit sekolah** (`SDIQu` / `SMPIQu` / `SMAIQu` sesuai `sekolah.sekolah` aktif di DB `albahjah`, `r124173`, `119f5d9`).

### 2.6 Perbaikan Produksi 30 Desember 2026 (setelah handover awal, sudah live di `albahjah`)
| Area | Akar Masalah | Revisi |
|---|---|---|
| Laporan TokoQu — Penjualan per Cabang | `?::timestamp` di-bind `setLong`; urutan parameter keyword sebelum timestamp; jumlah kolom SELECT beda per mode (cabang 3, barang/pelanggan 4) | `r123705`, `r123706`, `r123727` |
| Laporan TokoQu — cakupan | Laporan hanya memakai 1 toko aktif; kini memakai `KantinHelper.daftarTokoBolehDiakses` (`toko_ids` hanya menyaring, tidak memperluas) | `r123706` |
| Stok Opname — dokumen gagal dibuka | `muatDaftarItemJson` tanpa alias & tanpa `addScalar` → kode produk berhuruf (`PRD-245725`) dibaca sebagai double | `r123709` |
| Simpan gagal (kulakan/SO) | Tabel audit Envers ketinggalan kolom (`pengadaan_faktur__audit.alasan_tolak`, dll.) — **121 kolom** ditambahkan di DB `albahjah` (+135 `mabda`, +130 `ktr`) | data |
| PMB `/albahjah/Data` OutOfMemoryError | `jsonObject.toString()` membangun String raksasa; kini `jsonObject.write(writer)` | `r123732` |
| Kepondokan Data Santri gagal "could not execute query" | Rujukan kolom `telepon_siswa` yang tidak ada di DB `albahjah`; 7 daftar pilihan dimuat tanpa pelindung; jalur ZKoss tidak memanggil `ensureSchemaReady()` | `r124180`, `r124181` |
| Data master POS | 12 kode produk ganda dirapikan (6 duplikat dinonaktifkan `-DUP2`, 6 produk berbeda diberi `-B`), `toko` id 1 = **Toko Al-Bahjah Cirebon**, akses 8 akun back office = 6 gerai CC1 + Toko Al-Bahjah Cirebon (Pancalang & Gudang Utama disembunyikan) | data |
| Prasyarat deploy | `koperasi.toko.cetak_logo_struk` + `new_audit.toko__audit.cetak_logo_struk` **sudah ditambahkan** di DB `albahjah` | data |

> **Keputusan pemilik (30-12-2026):** tampilan `albahjah` **tetap memakai tampilan lama (ZKoss klasik)**; menu Kepondokan **tidak** diarahkan ke New UI.

---

## 3. Poin Pantauan / Tindak Lanjut Khusus `albahjah`
1. Jika tim Cirebon, CC1, atau Pancalang meminta pembaruan aplikasi ke fitur terbaru (`v1.34.199+`), jalankan deploy satu context `/opt/update_aplikasi.sh albahjah` via `/albahjah/Api` terlebih dahulu (termasuk memastikan kolom `ALTER TABLE koperasi.toko ADD COLUMN IF NOT EXISTS cetak_logo_struk boolean` sudah terpasang bila belum), lalu jalankan `build_albahjah_nahl.bat -Hanya albahjah -Versi <versi_baru> -ForceBump -SkipTests`.
2. Pantau operasional harian 6 gerai `TokoQu CC1` dan `TokoQu Pancalang` (rekonsiliasi SO Harian/Grand serta mutasi antar-gudang dari `CC1 000 - GUDANG UTAMA`).
