# HANDOVER LENGKAP — Ekosistem POS Pesantren (Mabda Al-Bahjah Bogor, Al-Bahjah Cirebon/Pancalang, & TokoQu An-Nahl)

**Tanggal Handover:** 28 Desember 2026 (16:15 WIB)  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Dokumen Induk (SVN):** `C:\opt\AIS\ais\src\main\docs\HANDOVER_2026-12-28_MABDA_ALBAHJAH_NAHL_POS_EKOSISTEM.md`  
**Status Akhir:** Seluruh perubahan kode Backend Java/JSP (SVN `r123959`), `esuite.id` (`r123780`), dan Flutter POS Desktop/Android (Git `84fbfbc`, Rilis `v1.34.190+356`) sudah **COMMITTED, DEPLOYED LIVE, & PUBLISHED KE GITHUB RELEASES**.

---

## 1. Peta Repositori, Infrastruktur Server & Aturan Mutlak

### 1.1 Lokasi Codebase Lokal
| Komponen | Path Lokal | VCS | Versi / Revisi Saat Handover |
|---|---|---|---|
| **Backend AIS (Java 1.6/1.8)** | `C:\opt\AIS\ais\src\main\src` | SVN | **`r123959`** |
| **Web UI (ZKoss + `/WEB-INF/new` + `/WEB-INF/baru`)** | `C:\opt\AIS\ais\src\main\webapp` | SVN | **`r123959`** |
| **Dokumentasi Resmi & Uji Koneksi DB** | `C:\opt\AIS\ais\src\main\docs` | SVN | **`r123959`** |
| **Aplikasi Pendamping Fingerprint Sync (Python/PyInstaller)** | `C:\opt\AIS\ais\src\main\support\fingerprint` | SVN | **`v2.3.0`** (`TokoQu-Mabda-Fingerprint-Sync-v2.3.exe`) |
| **POS Desktop Windows & Android Flutter (`ebisnis`)** | `C:\opt\CodeBaseDesktopDanMobile` | Git (`main`) | **`84fbfbc`** (**`v1.34.190+356`**) |
| **Mobile eCampus / eSchool (`ais_mobile`)** | `C:\opt\mobileAis\ais_mobile` | Git (`main`) | Mengikuti branch `main` |
| **Platform `esuite.id` (Laravel/Blade)** | `C:\opt\eCampus dan eSchool Platform Lain` | SVN | **`r123780`** (`/var/www/sas`) |

### 1.2 Topologi Server, Proxy & Database Produksi
| Tenant / Varian | URL Produksi | Reverse Proxy Front-End | Instance Tomcat Backend | Database PostgreSQL |
|---|---|---|---|---|
| **`mabda`** (Ponpes Mabda Al-Bahjah Bogor) | `https://mabda-bogor.albahjah.or.id/mabda` | `103.167.112.140` (`C:\opt\SSH\ant-media-new-Proxy-Zishof.tlp`, vhost `/etc/apache2/sites-available/mabdasiraj-le-ssl.conf`) | `38.47.178.42` (`/opt/tomcat5`, HTTP `26880`, AJP `26809`, Blue/Green `dedicated_webapps/mabda_slotA` & `mabda_slotB`) | DB **`mabda`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` (+ DB media **`streaming_mabda`**) |
| **`albahjah`** (LPD Al-Bahjah Cirebon, CC1, Pancalang) | `https://siraj.albahjah.or.id/albahjah` | Apache `38.47.178.46` (`C:\opt\SSH\BSK_Server_Baru.tlp`) | `38.47.178.42` (AJP `22209`, `/opt/tomcat/master_webapp` atau dedicated slot) | DB **`albahjah`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |
| **`nahl`** (TokoQu Al-Bahjah An-Nahl) | Endpoint varian `nahl` | Sesuai profil server | Sesuai profil Tomcat | DB **`nahl`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |

### 1.3 Aturan Baku Deploy & Operasi (WAJIB DIPATUHI SESI BERIKUTNYA)
1. **DILARANG KERAS Memanggil `/opt/build.sh` atau `/opt/build_demo.sh`**:
   - Selalu deploy **hanya 1 context path** menggunakan `/opt/update_aplikasi.sh <context>` melalui HTTP POST ke `/Api` (contoh: `https://mabda-bogor.albahjah.or.id/mabda/Api` atau `https://siraj.albahjah.or.id/albahjah/Api`) dengan kunci dari baris pertama `C:\opt\SSH\key.txt` (atau `C:\opt\key.txt`).
   - Payload JSON standar untuk memulai build:
     ```json
     {
       "action": "server_build_tomcat",
       "operation": "start",
       "key": "<ISI_KEY_TXT>",
       "script": "/opt/update_aplikasi.sh",
       "contextPath": "mabda"
     }
     ```
   - Payload cek status: ubah `"operation": "status"`.
   - **Perhatian Lock Global**: File state `/var/tmp/ais_server_build.state.json` dipakai bersama lintas context. Jika `server_build_tomcat` mengembalikan `"alreadyRunning": true` (misal sesi lain sedang mem-build `imds` atau `ikifa`), tunggu sampai `state == "COMPLETED"` / `"SUCCESS"`, lalu **wajib** jalankan `operation: "start"` lagi untuk `contextPath` kita agar revisi SVN terbaru benar-benar terkompilasi ke slot context tersebut.
2. **Cara Koneksi Read-Only / Administrasi Database PostgreSQL**:
   - Gunakan `C:\opt\AIS\ais\src\main\docs\testkoneksi\jalankan.ps1` dengan berkas `.sql` sementara yang memiliki **ketiga header wajib** di baris teratas:
     ```sql
     -- @tlp C:\opt\SSH\BSK_Server_Baru.tlp
     -- @db mabda
     -- @port 5432
     ```
   - Set environment variable `$env:AIS_SUDO_PW = (Get-Content 'C:\opt\SSH\password_zishof.txt' -TotalCount 1).Trim()` di sesi PowerShell sebelum memanggil `jalankan.ps1`, dan selalu hapus file `.sql` sementara setelah selesai. **Jangan pernah** menuliskan isi password atau membocorkan PII ke log/commit/dokumen.
3. **Kompilasi Verifikasi Lokal sebelum Commit**:
   - **Java (`C:\opt\AIS\ais\src\main\src`)**: Patuhi kompatibilitas sintaks Java 1.6 sesuai `C:\opt\AIS\ais\src\main\docs\AGENTS.md`. Uji kompilasi ke folder `%TEMP%` (lalu langsung hapus):
     ```powershell
     & "C:\Program Files\Java\jdk1.8.0_202\bin\javac.exe" -encoding UTF-8 -source 1.8 -target 1.8 `
       -sourcepath "C:\opt\AIS\ais\src\main\src" `
       -cp "C:\opt\AIS\ais\src\main\webapp\WEB-INF\classes;C:\opt\AIS\ais\src\main\webapp\WEB-INF\lib\*;C:\opt\AIS\ais\src\main\ant\jspc-lib\*" `
       -d $tmpDir "<PATH_FILE_JAVA>"
     ```
   - **UTF-8 Tanpa BOM**: Saat menulis file pesan commit `-F` di PowerShell 5.1, wajib gunakan `New-Object System.Text.UTF8Encoding($false)` (jangan `Set-Content -Encoding UTF8` bawaan PS 5.1 karena menyisipkan BOM `ï»¿`).
   - **Sesi Paralel**: Banyak sesi AI bekerja bersamaan di `C:\opt\AIS` dan `C:\opt\CodeBaseDesktopDanMobile`. Hanya `svn commit` / `git add` file yang benar-benar kita ubah, gunakan `git pull --rebase --autostash origin main`, dan cek `Get-Process cmake,ninja,gradle` sebelum menjalankan `mabda.bat` / `build_albahjah_nahl.bat` agar folder build Windows ephemeral tidak saling menimpa.
4. **Build & Publish Rilis Flutter Varian Mabda**:
   - Jalankan dari `C:\opt\CodeBaseDesktopDanMobile`:
     ```cmd
     mabda.bat -Versi 1.34.191+357 -ForceBump -SkipTests
     ```
     *(Format `-Versi` wajib `X.Y.Z+BUILD` dengan tanda `+`)*.
   - Setelah tag rilis `mabda-vX.Y.Z-buildNNN` terbuat di GitHub Releases (`Zishof/zishof-platform`), selalu unggah pula berkas pendamping `TokoQu-Mabda-Fingerprint-Sync-v2.3.exe` ke tag rilis terbaru tersebut agar link unduhan pelanggan selalu satu pintu.

---

## 2. Kronologi Lengkap Seluruh Pekerjaan di Sesi Ini

### Fase A — Al-Bahjah Cirebon, CC1, Pancalang & TokoQu An-Nahl (Nov – 24 Des 2026)
1. **Audit Stok, Rak Fisik, Rak Utama & SO Grand (`albahjah` & `nahl`)**:
   - Penambahan konsep **Rak Utama** produk dan **SO Grand per Produk & per Rak** (lengkap dengan tombol Unduh/Unggah Excel di toolbar).
   - Impor penuh pemetaan rak fisik (`SHOWCASE CASHIER`, `RAK SINGLE & COOLER`, `FLOOR`, `RAK A03`) ke database `albahjah`.
   - Perbaikan tampilan dialog **Proses Stok Opname, Berita Acara & Adjustment** (`proses_stok_opname_dialog.dart` & `StokOpnameWorkflowHelper.java` — field `namaTampil`, ringkasan Lebih/Kurang/Nilai Selisih, dan pencegahan qty tertimpa kode produk).
2. **Standar UX Tabel, Kebab Menu, Multi-Tab Workspace & Drill-Down Saldo Akun**:
   - Penegakan paginasi wajib, aturan Kebab Menu sesuai `AGENTS.md`, **Multi-Tab Workspace Bar** di POS Desktop (`ExcludeFocus` + `FocusScope` antar-tab), klik angka saldo akun (popup Saldo Awal, Mutasi Debet/Kredit, Saldo Akhir + PDF/Excel), serta edit **Harga Jual langsung pada Entri Faktur Kulakan**.
3. **Ekspansi 6 Gerai Baru TokoQu CC1 (1 Gudang Utama + 5 Toko) di DB `albahjah` (`r123063`–`r123064`)**:
   - Standardisasi 6 unit (`CC1 000 - GUDANG UTAMA`, `CC1 001 - SHOPPING CENTER BANAT`, `CC1 002 - SHOPPING CENTER BANIN`, `CC1 003 - TOKOQU BANAT`, `CC1 004 - TOKOQU SD BANAT`, `CC1 005 - TOKOQU SD BANIN`), impor `3.044 × 6 = 18.264` baris produk, penonaktifan 15 akun sementara `tq_*`, dan pemakaian 15 akun kepegawaian asli masing-masing Pejuang.
4. **Isolasi Cakupan Member & Voucher Pejuang per Toko + In-App Auto-Update APK (`r123190`, `r123195`, `v1.34.163+329`)**:
   - Mesin `CakupanMemberTokoUtil` berparitas penuh (ZKoss, New UI, Kantin JSP, Flutter POS), fitur **Auto-Update APK Android di dalam aplikasi** (progress + SHA-256 + `FileProvider`), serta hard-guard `ServerBuildMonitorApi.java` (`r123195`) mewajibkan `/opt/update_aplikasi.sh {CONTEXT_PATH}`.
5. **Kesiapan Penuh `TokoQu Al-Bahjah Pancalang` (`id=10`, kode `0010000030`) di DB `albahjah`**:
   - Pembersihan 342 produk lama dan migrasi bersih **247 produk final** dari `ECAMPUS_PANCALANG.xlsx` (`Rp 12.104.656,67`) + 173 posisi rak fisik hingga siap jualan.

### Fase B — Integrasi Penuh Pondok Pesantren Mabda Al-Bahjah Bogor (`mabda`, 25 – 28 Des 2026)
1. **Varian Build `mabda`, Logo Multi-Slot Blue/Green (`r123787`), & RBAC Sidebar Fail-Closed**:
   - Profil `AppProductProfile.mabda()`, skrip `mabda.bat`, penyimpanan permanen logo Mabda di `streaming_mabda.public.lampiran_lain`, dan gerbang menu sidebar fail-closed mengikuti `Tbmrole.ebisnisMenu`.
2. **Integrasi Mesin Fingerprint Standalone MAGIC & `TokoQu-Mabda-Fingerprint-Sync-v2.3.exe` (`r123784`, `r123789`, `r123795`)**:
   - Validasi pembayaran POS & berobat Poskestren berbasis log scan mesin MAGIC (`/mabda/Absen` & `/mabda/AbsenPos`) yang terisolasi bersih dari absensi harian/Ubudiyah; live-listening menu **580303 (Mutaba'ah & Absensi Ubudiyah)**; serta aplikasi Windows **v2.3** berbasis worker 32-bit Jet 4.0 di atas snapshot `%TEMP%` untuk membaca `USERINFO.Badgenumber` (>32 kolom) secara akurat.
3. **Laundry Pondok Tanpa Harga (`LND-MABDA`) & Jahitan/Bordir (`JHT-MABDA`) (`r123784`, `r123811`, `r123828`, `r123942`)**:
   - Nota penitipan ber-barcode & bukti pengambilan tanpa nominal rupiah, pencetakan otomatis **`Kode Bordir`** santri (`274/275` santri aktif sudah terisi dari `Data_Kode_Bordir_SMPIQU_&_SMAIQU_(1).xlsx`) dan **`Nama Lengkap Pejuang`** (`userNama`, mis. `Siti Wahidah`) pada baris Kasir di struk, serta panel monitor KPI & SLA Laundry per Ghurfah.
4. **Modul Dapur & Catering Pondok Local-First (`DPR-MABDA`, `dapur_*`) (`r123797`, `v1.34.185+`, `v1.34.188+`)**:
   - Bundle offline & outbox Local-First untuk 13 sub-modul `public.dapur_*` (`74` bahan RAB senilai `Rp 132.857.000/bulan`, `1.132` porsi/hari, Smart 7-Day MRP, dan cetak PDF PO Catering ke Purchasing).
5. **Modul Poskestren & Apotik (`APT-MABDA`, `emedik_*` & `apotik_*`) — Hingga `v1.34.190+356` (`r123955`, `r123959`)**:
   - No. RM 4 klasifikasi (`456` pasien aktif), identifikasi berobat via `Scan Finger Pasien`, EMR SOAP + ICD-10 Kemenkes + Safety Guard Alergi + Obat Jadi/Racikan, penomoran surat bulanan atomik `001/PKS-SKS|SIS|SR/<ROMAWI>/<TAHUN>`, dan radar wabah 7 hari per Ghurfah.
   - **Perbaikan 28 Des 2026 (`v1.34.190+356`)**:
     - Auto-resolve/create `sirs.shift` (`cariAtauBuatShiftId`) pada `EmedikPoskestrenApiHelper.kunjunganSimpan` (mengatasi gagal sinkron `null value in column "shift" of relation "diagnosa_penyakit"`).
     - Peniadaan total **Master Kasir Medis** (Tagihan, Deposit, Penjamin), penyembunyian **Kasir Apotik** bagi non-supervisor, dan penghapusan tab **Penjualan** di Laporan Apotik pada varian Mabda; menu disederhanakan menjadi **`Laporan Penyakit (ICD-10)`**.
     - Perubahan opsi **Rencana Rawat** menjadi tepat 4 pilihan: `Rawat Jalan`, `Istirahat di Poskestren`, `Istirahat di Rumah`, `Rujuk Rumah Sakit`.
     - Penambahan fitur **Hapus Daftar Kunjungan** (`emedik_kunjungan_hapus` + Optimistic UI + pembersihan outbox lokal).
6. **Mitigasi Jaringan Multi-WAN (`errno = 121` / `ERROR_SEM_TIMEOUT` 21s)**:
   - Persistent `IOClient` HTTP Keep-Alive + 7s Fast Connect Failover di `lib/api_client.dart`.

---

## 3. Tautan Rilis Aktif & Tindak Lanjut Sesi Berikutnya

- **GitHub Release Aktif:** [`mabda-v1.34.190-build356`](https://github.com/Zishof/zishof-platform/releases/tag/mabda-v1.34.190-build356)
  - Windows (`.exe`): `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.190-build356/TokoQu-KantinQu-Mabda-Setup-1.34.190.exe`
  - Android (`.apk`): `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.190-build356/TokoQu-KantinQu-Mabda-1.34.190.apk`
  - Fingerprint Sync (`.exe`): `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.190-build356/TokoQu-Mabda-Fingerprint-Sync-v2.3.exe`
- **Tindak Lanjut yang Perlu Dipantau:**
  1. Pantau hasil uji coba Bu Yanu Putri (`yanu304`) dan Mbak Ida (`siti378`) di Grup `Ekopel AB Bogor` setelah update ke `v1.34.190 (build 356)`.
  2. Bila nomor bordir untuk 1 santri baru (`Faraz Khafizh Shafwa`, NIS `2403151`, kamar `Sunan Giri`) sudah diberikan pihak pondok, perbarui kolom `sekolah.siswa.nomorinduksantri` di DB `mabda`.
  3. Baca dokumen induk `C:\opt\AIS\ais\src\main\docs\HANDOVER_2026-12-28_MABDA_ALBAHJAH_NAHL_POS_EKOSISTEM.md` untuk tabel lengkap 6 unit usaha, akun per unit, dan daftar file backend/frontend.
