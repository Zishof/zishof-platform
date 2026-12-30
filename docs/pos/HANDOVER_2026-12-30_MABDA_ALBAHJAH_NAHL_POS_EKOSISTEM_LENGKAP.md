# HANDOVER LENGKAP — Ekosistem POS Pesantren (Mabda Al-Bahjah Bogor, Al-Bahjah Cirebon/CC1/Pancalang, & TokoQu An-Nahl)

**Tanggal Pembaruan Handover:** 30 Desember 2026 (22:55 WIB)  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Status Akhir:** Seluruh perubahan kode Backend Java/JSP (SVN **`r124173`**), `esuite.id` (`r123780`), aplikasi pendamping Fingerprint Sync (`v2.3.0`), serta Flutter POS Desktop/Android (Git **`0a27b78` / `119f5d9`**, Rilis **`v1.34.199+365`**) sudah **COMMITTED, DEPLOYED LIVE DI `/mabda`, & PUBLISHED KE GITHUB RELEASES**.

---

## 1. Peta Repositori, Infrastruktur Server & Aturan Mutlak

### 1.1 Lokasi Codebase Lokal
| Komponen | Path Lokal | VCS | Versi / Revisi Saat Handover |
|---|---|---|---|
| **Backend AIS (Java 1.6/1.8)** | `C:\opt\AIS\ais\src\main\src` | SVN (`svn://103.168.147.58/ais`) | **`r124173`** (HEAD repo ~`r124180`) |
| **Web UI (ZKoss + `/WEB-INF/new` + `/WEB-INF/baru`)** | `C:\opt\AIS\ais\src\main\webapp` | SVN | **`r124173`** |
| **Dokumentasi Resmi & Uji Koneksi DB** | `C:\opt\AIS\ais\src\main\docs` | SVN | **`r124181+`** |
| **Aplikasi Pendamping Fingerprint Sync (Python/PyInstaller)** | `C:\opt\AIS\ais\src\main\support\fingerprint` | SVN | **`v2.3.0`** (`TokoQu-Mabda-Fingerprint-Sync-v2.3.exe`) |
| **POS Desktop Windows & Android Flutter (`ebisnis`)** | `C:\opt\CodeBaseDesktopDanMobile` | Git (`main`) | **`0a27b78`** (kode fitur `119f5d9`, **`v1.34.199+365`**) |
| **Mobile eCampus / eSchool (`ais_mobile`)** | `C:\opt\mobileAis\ais_mobile` | Git (`master`/`main`) | Mengikuti branch utama |
| **Platform `esuite.id` (Laravel/Livewire)** | `C:\opt\eCampus dan eSchool Platform Lain` | SVN (`support/sas`) | **`r123780+`** (`/var/www/sas` di VM `192.168.122.250`) |

### 1.2 Topologi Server, Proxy & Database Produksi
| Tenant / Varian | URL Produksi | Reverse Proxy Front-End | Instance Tomcat Backend | Database PostgreSQL |
|---|---|---|---|---|
| **`mabda`** (Ponpes Mabda Al-Bahjah Bogor) | `https://mabda-bogor.albahjah.or.id/mabda` | `103.167.112.140` (`C:\opt\SSH\ant-media-new-Proxy-Zishof.tlp`, vhost `mabdasiraj-le-ssl.conf`) | `38.47.178.42` (`/opt/tomcat5`, HTTP `26880`, AJP `26809`, Blue/Green `dedicated_webapps/mabda_slotA` & `mabda_slotB`) | DB **`mabda`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` (+ DB media **`streaming_mabda`**) |
| **`albahjah`** (LPD Al-Bahjah Cirebon, CC1, Pancalang) | `https://siraj.albahjah.or.id/albahjah` | Apache `38.47.178.46` (`C:\opt\SSH\BSK_Server_Baru.tlp`) | `38.47.178.42` (AJP `22209`) | DB **`albahjah`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |
| **`nahl`** (TokoQu Al-Bahjah An-Nahl) | Endpoint varian `nahl` | Sesuai profil server | Sesuai profil Tomcat | DB **`nahl`** di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |

### 1.3 Aturan Baku Deploy, Koneksi DB & Verifikasi (WAJIB DIPATUHI SESI BERIKUTNYA)
1. **DILARANG KERAS Memanggil `/opt/build.sh` atau `/opt/build_demo.sh`, dan DILARANG Menyentuh Konfigurasi Jaringan Server**:
   - Selalu deploy **hanya 1 context path** menggunakan `/opt/update_aplikasi.sh <context>` melalui HTTP POST ke `https://mabda-bogor.albahjah.or.id/mabda/Api` (atau `/albahjah/Api`) memakai kunci dari `C:\opt\key.txt`:
     ```json
     {
       "action": "server_build_tomcat",
       "operation": "start",
       "script": "/opt/update_aplikasi.sh",
       "contextPath": "mabda",
       "key": "<ISI_KEY_TXT>"
     }
     ```
   - Pantau progresnya dengan `"operation": "status"` dan `"buildId": "BLD-..."` sampai `state == "SUCCESS"` dan `svnUpdateFailed == false`.
2. **Akses Database Produksi (`mabda` / `albahjah` / `nahl`)**:
   - Via `/Api`: `action: "server_db_query"`, `operation: "query"` (otomatis `transaction_read_only = on`) atau `operation: "execute"` dengan `allowWrite: "true"` (blokir permanen `DROP`/`TRUNCATE`), memakai key dari `C:\opt\key.txt` (dilarang mencetak/commit isi key atau password).
   - Via SSH/script lokal: `C:\opt\AIS\ais\src\main\docs\testkoneksi\jalankan.ps1` dengan profil `C:\opt\SSH\BSK_Server_Baru.tlp`.
3. **Kompilasi Verifikasi Lokal sebelum Commit**:
   - **Java (`C:\opt\AIS\ais\src\main\src`)**: Patuhi sintaks Java 1.6 sesuai `C:\opt\AIS\ais\src\main\docs\AGENTS.md` (tanpa diamond `<>`, lambda, `switch(String)`, `try-with-resources`, multi-catch, atau underscore angka; getter non-kolom Hibernate wajib `@Transient`). Uji dengan JDK 8 (`C:\Program Files\Java\jdk1.8.0_202\bin\javac.exe`) beserta pustaka `webapp\WEB-INF\lib\*` dan `C:\opt\tomcat\apache-tomcat-9.0.89\lib\*` ke folder `%TEMP%`, lalu hapus output `.class`.
   - **JSP (`webapp/`)**: Verifikasi dengan `org.apache.jasper.JspC` menggunakan classpath `ant\jspc-lib\*;C:\opt\tomcat\apache-tomcat-9.0.89\lib\*;webapp\WEB-INF\lib\*` serta `node -c` untuk blok JavaScript.
   - **Pesan Commit UTF-8 Tanpa BOM & Disiplin Sesi Paralel**: Tulis file pesan commit `-F` dengan `[IO.File]::WriteAllText(..., (New-Object Text.UTF8Encoding $false))` ber-LF murni. Hanya commit file yang benar-benar disentuh sesi ini karena terdapat sesi lain di repo yang sama.
4. **Clean Build & Publish Rilis Flutter Varian Mabda**:
   - Setiap ada perubahan `*.dart`, jalankan `flutter clean` + `flutter pub get` di `apps\ebisnis`, lalu jalankan dari `C:\opt\CodeBaseDesktopDanMobile`:
     ```cmd
     mabda.bat -Versi 1.34.200+366 -ForceBump -SkipTests
     ```
   - Verifikasi hasil rilis dengan `gh release view mabda-vX.Y.Z-buildNNN -R Zishof/zishof-platform --json isDraft,assets` (pastikan `isDraft == false` serta kedua berkas `.exe` dan `.apk` sudah masuk; bila koneksi ke GitHub sempat TLS timeout sehingga rilis tersisa `Draft`, unggah ulang aset yang kurang dengan `gh release upload ... --clobber` lalu `gh release edit ... --draft=false --latest`).

---

## 2. Kronologi Lengkap Seluruh Proses & Fitur yang Dibangun di Sesi Ini

### Fase A — Al-Bahjah Cirebon, CC1, Pancalang & TokoQu An-Nahl (Nov – 24 Des 2026)

1. **Rak Utama Produk, SO Grand per Produk/Rak & Perbaikan Dialog Proses Stok Opname (`albahjah` & `nahl`)**:
   - Penambahan konsep **Rak Utama** produk (otomatis memotong stok rak utama saat transaksi kasir dan mendukung pindah rak saat koreksi penjualan) serta **SO Grand per Produk & per Rak** lengkap dengan tombol Unduh/Unggah Excel langsung di toolbar.
   - Impor penuh pemetaan rak fisik (`SHOWCASE CASHIER`, `RAK SINGLE & COOLER`, `FLOOR`, `RAK A03`) ke DB `albahjah`.
   - Investigasi & perbaikan bug tampilan **Proses Stok Opname, Berita Acara & Adjustment** (`proses_stok_opname_dialog.dart` & `StokOpnameWorkflowHelper.java`) di mana kolom tabel item sempat tertimpa kode produk; ditambahkan field `namaTampil`, normalisasi pembacaan item lintas jalur `so_dokumen_proses` / `SO_GRAND`, serta uji kontrak `master_offline_kontrak_test.dart`.
2. **Standar UX Tabel, Kebab Menu, Multi-Tab Workspace POS Desktop & Drill-Down Saldo Akun**:
   - Penegakan paginasi wajib di seluruh tabel, kepatuhan aturan Kebab Menu `AGENTS.md`, **Multi-Tab Workspace Bar** di POS Desktop dengan isolasi fokus (`ExcludeFocus` + `FocusScope` agar scanner barcode di tab aktif tidak bocor ke tab latar), klik angka saldo akun untuk rincian mutasi + ekspor PDF/Excel, perubahan password langsung di POS Desktop/Android, dan ubah Harga Jual langsung dari form Entri Faktur Kulakan.
3. **Ekspansi 6 Gerai Baru TokoQu CC1 (1 Gudang Utama + 5 Toko) di DB `albahjah` (`r123063`–`r123064`)**:
   - Berdasarkan diskusi audio & file Excel `master_produk.xlsx` + `NAMA_TOKO_DAN_PEJUANG_TOKOQU.xlsx`, dibangun 6 unit: `CC1 000 - GUDANG UTAMA` (`id=14`), `CC1 001 - SHOPPING CENTER BANAT` (`id=12`), `CC1 002 - SHOPPING CENTER BANIN` (`id=13`), `CC1 003 - TOKOQU BANAT` (`id=7`), `CC1 004 - TOKOQU SD BANAT` (`id=9597241`), dan `CC1 005 - TOKOQU SD BANIN` (`id=11`).
   - Impor `3.044` master produk × `6` gerai = `18.264` baris produk stok awal `0`.
   - Penonaktifan 15 akun sementara `tq_*` dan pengaktifan **15 akun kepegawaian asli Pejuang** agar username & password tetap memakai akun pegawai masing-masing.
4. **Isolasi Cakupan Member & Voucher Pejuang per Toko + In-App Auto-Update APK + Guard Deploy 1 Context (`r123190`, `r123195`, `v1.34.163+329`)**:
   - `CakupanMemberTokoUtil.java` dengan paritas penuh ZKoss (`TokoAction`), New UI (`TokoGenericCrudAdapter`), Kantin JSP (`toko.jsp`), dan Flutter POS (`Profil Toko` + isolasi cache member lokal per toko), mengunci 6 gerai `TokoQu CC1` khusus Pejuang Banat dan mengecualikannya dari toko depan.
   - Fitur **In-App Auto-Update APK Android** (progress unduhan + verifikasi SHA-256 + `FileProvider` Package Installer).
   - Hard-guard di `ServerBuildMonitorApi.java` (`r123195`) yang memblokir `/opt/build.sh` (`status: 95`) dan mewajibkan `/opt/update_aplikasi.sh {CONTEXT_PATH}`.
5. **Go-Live `TokoQu Al-Bahjah Pancalang` (`id=10`, kode `0010000030`) di DB `albahjah`**:
   - Backup & pembersihan 342 produk uji lama, lalu migrasi bersih **247 produk final** dari `ECAMPUS_PANCALANG.xlsx` lengkap dengan saldo awal (`OPENING_BALANCE`) senilai **`Rp 12.104.656,67`** dan pemetaan **173 posisi rak fisik** hingga siap jualan penuh.

---

### Fase B — Pembangunan Ekosistem Pondok Pesantren Mabda Al-Bahjah Bogor (`mabda`, 25 – 28 Des 2026, s.d. `v1.34.190+356`)

1. **Varian Build Baru `mabda`, Branding Multi-Slot Blue/Green & Fail-Closed RBAC Sidebar**:
   - Pembuatan profil produk `AppProductProfile.mabda()` (*Unit Pelayanan Al-Bahjah Bogor — TokoQu & KantinQu Mabda*), skrip `mabda.bat`, perbaikan persistensi logo Blue/Green (`Common.java`, `CommonBrandingMediaHelper.java`, `SekolahUtil.java`, dan penyimpanan permanen logo `92.080 byte` ke `streaming_mabda.public.lampiran_lain` pada `r123787`).
   - Penegakan **Fail-Closed RBAC Sidebar** (`app_shell.dart` & `mabda_sidebar_menu_role_apotik_test.dart`): role `apotik` dan `dapur_catering` hanya melihat grup menu sesuai hak akses centang di `Tbmrole.ebisnisMenu`.
2. **Integrasi Mesin Fingerprint Standalone MAGIC & `TokoQu-Mabda-Fingerprint-Sync-v2.3.exe`**:
   - **Backend (`r123784`, `r123789`, `r123795`)**: `PosFingerprintLogChallengeHelper.java`, `PosResource.java`, `Absen.java`, `BiometricApi.java`, `BiometricCrypto.java` menangani validasi sidik jari kasir POS & identifikasi pasien Poskestren dari log scan mesin MAGIC (`/mabda/Absen` & `/mabda/AbsenPos`) dengan isolasi pintar agar tidak mengotori absensi kehadiran harian pegawai/sekolah maupun Mutaba'ah Ubudiyah (`580303`, paritas 3-lapis `r123780`). Mendukung pencocokan ID 9-digit mesin MAGIC dengan NIP 11-digit (`20260921774` <-> `260921774`), `pegawai.mycode`, dan NIS 7-digit santri.
   - **Aplikasi Pendamping Windows (`support/fingerprint`, `v2.3`)**: Menyalin snapshot `att2000.mdb` ke `%TEMP%` dengan `FILE_SHARE_READ | FILE_SHARE_WRITE` (bebas blokir izin folder `Program Files (x86)`) dan memakai worker persisten PowerShell 32-bit Jet 4.0 / ODBC 32-bit untuk membaca `USERINFO.Badgenumber` pada tabel >32 kolom secara akurat (~15 ms/siklus), lengkap panduan jalan otomatis sebagai Windows Service (NSSM) / Task Scheduler.
3. **Unit Usaha Laundry Pondok (`LND-MABDA`) & Jahitan/Bordir (`JHT-MABDA`)**:
   - Mode Laundry Pondok Tanpa Harga (`LaundryPosApiHelper.java`, `r123784`–`r123942`): nota penitipan & bukti pengambilan mencetak jumlah potong pakaian tanpa harga rupiah, impor master pakaian (`Data_pakaian_laundry.xlsx`) & daftar harga jahitan (`List_data_harga_jahitan_(1).xlsx`).
   - Impor **Kode Bordir Santri** (`Data_Kode_Bordir_SMPIQU_&_SMAIQU_(1).xlsx`) ke `sekolah.siswa.nomorinduksantri` (**274 dari 275** santri aktif terpetakan; 1 santri baru `Faraz Khafizh Shafwa` NIS `2403151` otomatis fallback ke NIS) dan pencetakan baris `Kode Bordir` serta **Nama Lengkap Pejuang** (`Siti Wahidah`, bukan username `siti378`) pada struk.
4. **Modul Dapur & Catering Pondok Local-First (`DPR-MABDA`, `dapur_*`)**:
   - `DapurPosApiHelper.java` (`r123797`) & `DapurCateringScreen`: bundle offline & CRUD Local-First atas 15 tabel `public.dapur_*` (Porsi Harian `1.132` porsi/hari, Pesanan Divisi, Kegiatan Pondok, Inventaris Alat, **74 bahan RAB** dari `RAB_CATERING_FORMAL_2027_FIX.xlsx` senilai `Rp 132.857.000/bulan`, Resep Gizi, Jadwal Menu 3x Sehari, Presensi Makan, Pemakaian/Pembelian Bahan, Stok Opname Dapur, serta Smart 7-Day MRP & cetak PDF PO Catering).
5. **Modul Poskestren & Apotik Gratis (`APT-MABDA`, `emedik_*` & `apotik_*`)**:
   - `EmedikPoskestrenApiHelper.java` & `KemenkesIcd10Catalog.java`: No. RM baku 4 klasifikasi (`456` pasien aktif), `Scan Finger Pasien`, EMR SOAP + ICD-10 Kemenkes + peringatan alergi obat + Obat Jadi/Racikan, auto-create `sirs.shift` (`cariAtauBuatShiftId`, `r123955`), **4 opsi baku Rencana Rawat** (*Rawat Jalan*, *Istirahat di Poskestren*, *Istirahat di Rumah*, *Rujuk Rumah Sakit*), fitur **Hapus Kunjungan** idempoten (`emedik_kunjungan_hapus`, `r123955` & `r123959`), cetak PDF surat resmi reset bulanan atomik (`PKS-SKS`, `PKS-SIS`, `PKS-SR` sesuai `.docx` Poskestren), penyembunyian menu Kasir Apotik bagi petugas non-supervisor, peniadaan Master Kasir Medis/Tagihan menjadi murni **Laporan Penyakit (ICD-10) & Radar Surveilans Wabah 7 Hari per Ghurfah**.
6. **Mitigasi Jaringan Multi-WAN Pondok Mabda (`errno = 121` / `ERROR_SEM_TIMEOUT`)**:
   - Forensik membuktikan timeout 21 detik saat login berasal dari salah satu jalur WAN pada router Load-Balance Multi-WAN di lokasi pondok yang RTO; dimitigasi di `api_client.dart` dengan persistent HTTP Keep-Alive (`idleTimeout: 35s`) + `connectionTimeout: 7s` Fast Connect Failover.

---

### Fase C — Penyempurnaan Pasca-UAT Lapangan Mabda (28 Malam – 30 Des 2026, `v1.34.191+357` s.d. `v1.34.199+365`)

#### C.1 Overhaul Upload PIN Member Massal & Otorisasi Pembayaran PIN / Fingerprint (`r124010`, `r124012`, `c31306b`, `d94f1b5`, `ef4021e`, Rilis `v1.34.191`–`v1.34.193`)
- **QA & Perbaikan Upload PIN Massal (`tab_data_member.dart`, `simple_xlsx.dart`, `KantinHelper.anggotaPinSimpanMassal`)**:
  - Menyeragamkan aturan panjang PIN menjadi **6–8 angka** (`^[0-9]{6,8}$`) di aplikasi dan server (sebelumnya klien mengizinkan 4–8 angka sehingga PIN 4–5 angka lolos di klien tetapi ditolak keseluruhan oleh server), memunculkan tombol **`Upload PIN`** langsung di toolbar Data Member, mendukung file Excel yang disimpan ulang via Excel/WPS (`sharedStrings`), serta memparalelkan hashing PBKDF2 di server (`r124010`) sehingga unggah **457 PIN member** turun dari ~2 menit menjadi beberapa detik (ditambah batas tunggu klien 30 detik -> 5 menit).
- **Akar Masalah & Solusi Trial PIN Pejuang Gagal (`r124012`, `d94f1b5`, `ef4021e`)**:
  - Saat Ustadz Fikri menguji transaksi member Pejuang ber-PIN dengan metode non-potong-saldo, aplikasi kasir lama hanya memunculkan dialog PIN bila cara bayar memotong deposit/hutang, sedangkan server mewajibkan PIN berdasarkan pengaturan **Tipe/Jenis Member**. Akibatnya transaksi dikirim tanpa PIN, ditolak server, dan tertahan di antrean lokal sampai Wajib PIN dimatikan.
  - Diperbaiki di server maupun aplikasi sehingga **Wajib PIN murni mengikuti pengaturan Tipe/Jenis Member** untuk seluruh cara bayar, dan saat menekan *Bayar* kasir diberi pilihan fleksibel **Sidik Jari (Fingerprint) ATAU PIN Member** (salah satu berhasil langsung menyelesaikan transaksi).

#### C.2 Stabilitas GPU Laptop Lawas (ThinkPad X230) & Poskestren 2-Tahap TTV/Dokter + Pejuang (`r124080`, `a69d672`, `26dc78e`, Rilis `v1.34.194`–`v1.34.195`)
- **Windows Runner Direct3D 11 WARP Auto-Fallback (`a69d672`, `26dc78e`)**:
  - Menangani *force-close* / layar gagal render pada laptop Lenovo ThinkPad X230 (GPU Intel HD Graphics generasi lama di unit pelayanan pondok) dengan fallback otomatis ke Microsoft Basic Render Driver (WARP).
- **Poskestren 2-Tahap & Kuota Pasien Pejuang (`r124080`, `26dc78e`)**:
  - Menaikkan batas muat pasien Poskestren ke `5.000` baris sehingga seluruh data **Pejuang/Pegawai** selain Santri tampil lengkap saat dicari.
  - Mendukung alur pelayanan **2 tahap**: petugas jaga menginput pemeriksaan awal / **TTV (Tanda-Tanda Vital)** terlebih dahulu, lalu dokter/pemeriksa melanjutkan pengisian SOAP, ICD-10, resep obat, dan surat keterangan pada kunjungan yang sama.

#### C.3 Dashboard Operasional Laundry 5 Tahapan Proses & 6 Kartu KPI (`r124085`, `ad170a3`, Rilis `v1.34.196+362`)
- Menyelaraskan modul **Dashboard & Transaksi Laundry** (`dashboard_laundry_screen.dart` & `LaundryPosApiHelper.java`) agar setara dan familier dengan alur aplikasi laundry pondok sebelumnya:
  - **6 Kartu KPI Utama**: *Total Transaksi*, *Antrean*, *Cuci*, *Setrika*, *Siap Ambil*, dan *Selesai (Diambil)*.
  - **5 Tahapan Proses Cucian**: transisi status bertahap *Antrean -> Cuci -> Setrika -> Siap Ambil -> Selesai*, dilengkapi fitur **Ubah Status Massal**, filter cepat per tahap/kamar, cetak ulang nota penitipan/bukti ambil, dan hapus transaksi salah input.

#### C.4 Pemetaan 11 Divisi / Satuan Kerja 181 Pejuang & Akses 1-Klik Cetak Ulang Laporan Tutup Kas (`r124125`, `53dfb60`, Rilis `v1.34.197+363`)
- **Perbaikan Data & Prioritas Divisi Pejuang (`r124125`)**:
  - Sebelumnya seluruh 181 pegawai di Mabda menunjuk ke satu satuan kerja induk `20002000` (*Mabda Al-Bahjah Bogor*), sedangkan nama divisinya (*DIKDASMEN*, *PONDOK PESANTREN*, *EKONOMI, USAHA DAN PELAYANAN*, *SARANA DAN PRASARANA*, *MEDIA DAN DAKWAH*, dll.) berada di kolom keterangan, sehingga di menu Pelanggan POS maupun Poskestren unit seluruh Pejuang tertulis *Mabda Al-Bahjah Bogor*.
  - Dibuat **11 anak Satuan Kerja (`20002001`–`20002011`)** di bawah `20002000`, dipetakan ulang seluruh **181 `pegawai`**, `anggota_koperasi` (termasuk ID `182` & `461`), dan `poskestren_pasien_link.unit_divisi`. Di sisi kode (`KantinHelper.java`, `SatuanKerjaKantinHelper.java`, `EmedikPoskestrenApiHelper.java`), resolusi unit memprioritaskan divisi spesifik, dan skema cache member lokal Flutter dinaikkan ke `v2_divisi` agar otomatis menyegarkan cache lama.
- **Cetak Ulang Laporan Tutup Kas 1-Klik (`r124125`, `53dfb60`)**:
  - Menambahkan tombol **`Riwayat Kas`** langsung di header layar Kasir, memperjelas tab laporan menjadi **`Report Sesi / Tutup Kas`** lengkap tombol **`Lihat & Cetak`** / **`Shift Berjalan`**, menyertakan `laporanTutupKas` pada `sesiKasDaftar`, serta menyediakan tombol cetak di `ringkasan/tab_sesi_kas.dart` dan `konfigurasi/tab_sesi_kasir.dart`.

#### C.5 Pengaturan Struk Tanpa Logo & Barcode untuk Printer Dot-Matrix Kertas Rangkap (`r124153`, `3b80bd3`, Rilis `v1.34.198+364`)
- **Akar Masalah**: Printer baru di **Laundry Al-Bahjah Bogor** adalah printer *dot-matrix* kertas rangkap 2-ply (tipe TM-U220) yang tidak memahami perintah gambar raster ESC/POS (`GS v 0`) maupun barcode (`GS k`), sehingga logo tercetak sebagai puluhan baris karakter acak di atas struk dan barcode tercetak sebagai teks `BI{BLND-...` di bawah struk.
- **Solusi Kode & Konfigurasi (`Toko.java`, `PosApi.java`, `KantinHelper.java`, `TokoApiHelper.java`, `sesi.dart`, `struk_screen.dart`, `konfigurasi_screen.dart`)**:
  - Menambahkan kolom `cetak_logo_struk boolean` pada `koperasi.toko` (dan `new_audit.toko__audit`), dengan perilaku default `NULL / true` (toko berprinter thermal tetap mencetak logo & barcode).
  - Menambahkan sakelar **"Tampilkan logo & barcode di struk"** pada `Konfigurasi -> Profil Toko -> kartu Logo Struk` (tersimpan per toko ke server saat klik *Simpan Profil*). Saat `false`, struk melewati gambar logo dan mengganti barcode grafis dengan nomor nota bercetak tebal (`ESC E`), baik pada cetak langsung ESC/POS, PDF Windows, maupun pratinjau layar.
  - Di DB `mabda`, toko **`id = 11` (`Laundry Al-Bahjah Bogor`)** sudah langsung diset `cetak_logo_struk = false`.

#### C.6 Penyeragaman Format Struk Laporan Shift & Tutup Kas (`TokoQu = KantinQu`) + Pemisahan Otomatis `Saldo Santri` `SMPIQu` vs `SMAIQu` (`r124173`, `119f5d9`, Rilis `v1.34.199+365`)
- **Penyeragaman Struk Tutup Kas & Shift (`laporan_tutup_kas_dialog.dart`, `bluetooth_printer_service.dart`, `laporan_tutup_kas_pdf.dart`, `struk_screen.dart`, `SesiKasUtil.java`, `kantin/kas/index.jsp`, `kantin/pos/_pos.jsp`)**:
  - Sebelumnya di Windows Desktop (`TokoQu Mabda`), pencetakan Laporan Tutup Kas/Shift melewati jalur RAW ESC/POS dan langsung memakai PDF panjang (4 baris per metode bayar) berlebar default 80mm sehingga angka rupiah di sisi kanan terpotong pada roll thermal 58mm, berbeda dari struk `LAPORAN SHIFT` di tablet Android `Kantin Mabda` yang simpel 1 baris per metode. Selain itu `StrukScreen._cetakStruk` di Windows belum memanggil `PengaturanStruk.instance.muat()` sebelum membentuk kolom ESC/POS.
  - Sekarang Windows Desktop mencetak Laporan Shift & Tutup Kas langsung melalui **RAW ESC/POS (`cetakRawKasir`) berformat ringkas 1 baris per metode** persis seperti KantinQu (dengan fallback PDF yang formatnya juga sudah disamakan), membersihkan huruf `'T'` pada timestamp `waktuBuka`/`waktuTutup`, serta selalu memuat `PengaturanStruk.instance.muat()` pada struk Windows.
- **Pemisahan Otomatis Transaksi & Laporan `Saldo Santri` antara `SMPIQu` (SMP) dan `SMAIQu` (SMA) (`SesiKasUtil.java` & `PosApi.java`)**:
  - Tanpa perlu memecah Tipe Member (`Siswa`) ataupun menambah Metode Pembayaran baru (`Saldo Santri`), `SesiKasUtil.petaLabelSekolahAktif(conn)` mendeteksi otomatis tenant yayasan multi-sekolah (`sekolah.id = 31` -> **`SMPIQu`** [223 santri] dan `sekolah.id = 34` -> **`SMAIQu`** [52 santri]; aman dengan `Savepoint` dan tidak mengubah tenant 0/1 sekolah):
    1. **Struk & Dialog Laporan Shift / Tutup Kas**: tepat di bawah baris `Saldo Santri (Nx)  Rp ...`, otomatis tampil rincian `- SMPIQu (...x)  Rp ...` dan `- SMAIQu (...x)  Rp ...` (sedangkan metode pegawai seperti `Saldo Pejuang` tetap 1 baris ringkas).
    2. **Menu Transaksi & Laporan** (*Penerimaan per Kasir*, *Transaksi per Kasir*, dropdown filter *Metode Pembayaran*, *Riwayat Penjualan / Report Order*, dan *Report Payment*, termasuk klik rincian nota & ekspor Excel/PDF): otomatis memisahkan **`Saldo Santri - SMPIQu`** dan **`Saldo Santri - SMAIQu`** serta menampilkan tipe member **`Siswa (SMPIQu)`** / **`Siswa (SMAIQu)`**.

---

## 3. Kondisi Data & Unit Aktif di Database `mabda` Saat Handover

| `id` | `kode` | Nama Unit (`koperasi.toko`) | `cetak_logo_struk` | Catatan Konfigurasi & Data |
|---|---|---|---|---|
| `5` | `KTN-MABDA` | **Kantin Mabda** | `null` (`true` / Thermal) | Kasir POS Tablet/Desktop + Validasi Fingerprint MAGIC / PIN + pemisahan Saldo Santri SMPIQu/SMAIQu |
| `6` | `TQ-MABDA` | **TokoQu Mabda** | `null` (`true` / Thermal) | Kasir POS Desktop + Stok Opname + Kulakan + Struk Tutup Kas ringkas setara KantinQu (pastikan ukuran kertas di PC kasir diset `58 mm` bila memakai roll 58mm) |
| `10` | `APT-MABDA` | **Apotik Poskestren** | `null` (`true`) | Layanan Poskestren 100% Gratis (EMR 2-tahap TTV/Dokter, No. RM 456 pasien + Pejuang, ICD-10, Surat `PKS-SKS/SIS/SR`, 70 master obat) |
| `11` | `LND-MABDA` | **Laundry Al-Bahjah Bogor** | **`false` (Teks Murni Dot-Matrix)** | Dashboard 6 KPI & 5 Tahapan Cucian + Tanpa Harga + Kode Bordir 274/275 santri + Struk teks murni tanpa logo/barcode grafis untuk printer dot-matrix 2-ply |
| `12` | `JHT-MABDA` | **Jahitan & Bordir Al-Bahjah Bogor** | `null` (`true`) | Kasir Jasa Jahitan & Bordir |
| `13` | `DPR-MABDA` | **Dapur & Catering Al-Bahjah Bogor** | `null` (`true`) | Local-First Dapur & Catering (`74` bahan RAB, `1.132` porsi/hari, Smart 7-Day MRP & PO PDF) |

- **Sekolah Aktif di DB `mabda` (`sekolah.sekolah`)**:
  - `id = 31`: **SMP Islam Qur'ani Al-Bahjah Bogor** (`jenis = SMP`, **223** member santri -> disingkat otomatis **`SMPIQu`**).
  - `id = 34`: **SMA Islam Qur'ani Al-Bahjah Bogor** (`jenis = SMAS`, **52** member santri -> disingkat otomatis **`SMAIQu`**).
- **Satuan Kerja / Divisi Pejuang (`rab.satuan_kerja`)**:
  - Induk `20002000` (*Mabda Al-Bahjah Bogor*) memiliki **11 anak divisi (`20002001`–`20002011`)** yang sudah terpetakan ke seluruh **181 pegawai** aktif, `koperasi.anggota_koperasi`, dan `sirs.poskestren_pasien_link`.

---

## 4. Artefak Rilis Aktif Terbaru (Siap Pakai Pelanggan)

**Tag GitHub Release Terbaru:** [`mabda-v1.34.199-build365`](https://github.com/Zishof/zishof-platform/releases/tag/mabda-v1.34.199-build365) (terbit 30 Desember 2026, `isDraft = false`)
1. **Installer Windows Desktop (`.exe`, 88,69 MB)**:  
   `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.199-build365/TokoQu-KantinQu-Mabda-Setup-1.34.199.exe`
2. **Installer Android Tablet/HP (`.apk`, 200,62 MB)**:  
   `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.199-build365/TokoQu-KantinQu-Mabda-1.34.199.apk`
3. **Aplikasi Sinkronisasi Mesin Sidik Jari MAGIC Windows (`v2.3`, 16,08 MB — tidak berubah)**:  
   `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.191-build357/TokoQu-Mabda-Fingerprint-Sync-v2.3.exe`

---

## 5. Daftar Poin Pantauan / Tindak Lanjut untuk Sesi Berikutnya

1. **Verifikasi Hasil Cetak Fisik di Lapangan pada `v1.34.199 (build 365)`**:
   - **Laundry (`LND-MABDA`)**: Konfirmasi foto cetakan printer dot-matrix 2-ply setelah update ke `v1.34.198/199` dan klik *Sinkronkan* (memastikan header langsung teks `Laundry Al-Bahjah Bogor` tanpa karakter acak dan footer berupa nomor nota tebal).
   - **TokoQu (`TQ-MABDA`)**: Pastikan di PC kasir TokoQu (`DESKTOP-A23Q8EF` / `DESKTOP-QSNKU9B`) ukuran kertas pada *Konfigurasi -> Profil Toko -> Ukuran Kertas Struk* sudah diset ke **`58 mm`** lalu klik *Simpan Ukuran Kertas*, kemudian uji cetak *Laporan Shift / Tutup Kas* dan cek pemisahan `- SMPIQu` & `- SMAIQu`.
2. **Aspirasi Ustadz Fikri Terkait Aplikasi Pendidikan / Akademik Sekolah & Pesantren (Chat 30 Des 14:34)**:
   - Ustadz Fikri menyampaikan harapan agar modul pendidikan utama sekolah/pesantren ke depan juga memiliki antarmuka aplikasi yang sesimpel, secepat, dan semudah dipahami seperti aplikasi Unit Pelayanan (*TokoQu, KantinQu, Laundry, Poskestren, Catering*) serta bersih dari istilah kampus pada aktivitas pembelajaran agar mudah diperkuat di Bogor, Cirebon, dan cabang Al-Bahjah lainnya. Ini merupakan topik strategis produk yang perlu dikoordinasikan bersama Pak Fauzi (termasuk kaitannya dengan penyempurnaan terminologi sekolah/pesantren di web/New UI/`esuite.id`).
3. **Data Minor di DB `mabda`**:
   - Satu santri baru **`Faraz Khafizh Shafwa`** (`NIS: 2403151`, kamar `Sunan Giri`) belum tercantum di file Excel Kode Bordir sehingga `sekolah.siswa.nomorinduksantri` masih kosong (saat ini otomatis fallback ke NIS `2403151`); dapat di-update begitu nomor bordir resminya dikirimkan.
   - Akun `nova092` memiliki 2 baris aktif pada `koperasi.pedagang` untuk `toko = 5` (`KTN-MABDA`); tidak menghambat operasional namun dapat dirapikan bila diperlukan.
