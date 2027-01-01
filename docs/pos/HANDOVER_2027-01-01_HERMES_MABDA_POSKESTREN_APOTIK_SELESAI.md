# HANDOVER LENGKAP HERMES AGENT — POSKESTREN & APOTIK MABDA (`v1.34.201+367` & SVN `r124275`)

**Tanggal Pembaruan:** 01 Januari 2027 (09:01 WIB)  
**Sesi Asal:** Windows Antigravity (`7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`)  
**Sasaran Penerima:** **Hermes Agent** (VM Linux `192.168.122.250`, user `siakad`, direktori kerja `/opt/...`)  
**Status Akhir:** **100% TUNTAS, TER-DEPLOY LIVE & TERBIT DI GITHUB RELEASES**
- **Backend AIS (`/mabda`):** SVN **`r124275`** — sudah di-deploy via `/opt/update_aplikasi.sh mabda` (`BLD-20270101-053916 = SUCCESS`, HTTP `200`, `0 ms` downtime aplikasi lain).
- **Klien Flutter (`mabda`):** Git **`cd8d995`** & **`5140d5c`** (`Zishof/zishof-platform` branch `main`) — sudah clean build & terbit non-draft di GitHub Release **`mabda-v1.34.201-build367`** (`Mabda-Setup-1.34.201.exe` 88,71 MB & `Mabda-1.34.201.apk` 200,84 MB).
- **Database PostgreSQL (`mabda`):** Seluruh **70 obat & alkes (`APT0001`–`APT0070`)** dari `SO NOVEMBER.xlsx` sudah masuk lengkap beserta metadata, mutasi **Saldo Awal September**, **In/Out/Saldo Oktober**, **In/Out/Saldo Akhir November**, serta **50 Batch Expired Date** yang sah (batch salah ketik `0016-04-19` sudah dihapus bersih).

---

## 1. Tabel Konversi Path Windows (`C:\opt\...`) <-> Linux Hermes (`/opt/...`)

Seluruh path pada sesi Windows dikonversikan ke struktur direktori Linux `/opt/` sebagai berikut:

| Komponen / Repositori | Path di Windows (Sesi Ini) | Path di Linux / Hermes (`/opt/...`) | VCS & Remote |
|---|---|---|---|
| **Aturan Kanonik Utama (`AGENTS.md`)** | `C:\opt\AIS\ais\src\main\docs\AGENTS.md` | `/opt/AIS/ais/src/main/docs/AGENTS.md` (atau `/opt/ais/docs/AGENTS.md` di server Tomcat `.42`/`.46`) | SVN `svn://103.168.147.58/ais/docs` |
| **Backend Java AIS (`src/`)** | `C:\opt\AIS\ais\src\main\src\...` | `/opt/AIS/ais/src/main/src/...` (di server build Tomcat: `/opt/ais/src/...`) | SVN `svn://103.168.147.58/ais/src` (mirror Git `Zishof/AIS.git` branch `svn-mirror`) |
| **Webapp JSP/ZUL/JS/CSS (`webapp/`)** | `C:\opt\AIS\ais\src\main\webapp\...` | `/opt/AIS/ais/src/main/webapp/...` (di server build Tomcat: `/opt/ais/web/...`) | SVN `svn://103.168.147.58/ais/webapp` |
| **Dokumentasi & Handover (`docs/`)** | `C:\opt\AIS\ais\src\main\docs\...` | `/opt/AIS/ais/src/main/docs/...` | SVN `svn://103.168.147.58/ais/docs` |
| **Flutter POS Desktop & Android** | `C:\opt\CodeBaseDesktopDanMobile\...` | `/opt/CodeBaseDesktopDanMobile/...` | Git `https://github.com/Zishof/zishof-platform.git` (`main`) |
| **Aturan Khusus Flutter POS** | `C:\opt\CodeBaseDesktopDanMobile\AGENTS.md` | `/opt/CodeBaseDesktopDanMobile/AGENTS.md` | Git `Zishof/zishof-platform.git` (`main`) |
| **Aplikasi Flutter `ebisnis`** | `C:\opt\CodeBaseDesktopDanMobile\apps\ebisnis\...` | `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/...` | Git `Zishof/zishof-platform.git` (`main`) |
| **Mobile eCampus / eSchool** | `C:\opt\mobileAis\ais_mobile\...` | `/opt/mobileAis/ais_mobile/...` | Git (`master`) |
| **Platform SaaS `esuite.id`** | `C:\opt\eCampus dan eSchool Platform Lain\...` | `/var/www/sas/...` (lokal di VM Hermes `192.168.122.250`) / `/opt/AIS/ais/src/main/support/sas/...` | SVN `svn://103.168.147.58/ais/support/sas` |
| **API Key Administrasi `/Api`** | `C:\opt\key.txt` | `/opt/key.txt` (atau `/opt/SSH/key.txt`) | Rahasia — dilarang di-commit/dicetak |
| **Akses SSH Antar-Server** | `sexec.exe -profile="C:\opt\SSH\<nama>.tlp"` | `ssh -n -o BatchMode=yes bsk` (`38.47.178.46`), `pb` (`38.47.178.42`), `fauzi` (`103.168.147.58`) port `22031` | Key `/home/siakad/.ssh/id_ed25519` |
| **Deploy 1 Context `/mabda`** | POST `https://mabda-bogor.albahjah.or.id/mabda/Api` | `ssh -n -o BatchMode=yes pb '/opt/update_aplikasi.sh mabda'` atau via `/mabda/Api` | Tomcat5 di `.42` (`/opt/tomcat5`, HTTP `26880`, AJP `26809`) |

> **CATATAN PENTING UNTUK HERMES AGENT:**
> - **JANGAN** meminta ulang file `SO NOVEMBER.xlsx`, daftar 20–30 obat, contoh foto surat, atau klarifikasi fitur hapus ke Bu Yanu Putri di grup WA `Ekopel AB Bogor` — semuanya **sudah diterima, sudah diimplementasikan, sudah dimasukkan ke DB `mabda`, sudah di-deploy ke `/mabda`, dan sudah dirilis di `mabda-v1.34.201-build367`**.
> - **HUKUM BESI SERVER:** Dilarang mutlak mengubah konfigurasi jaringan apa pun di server/VM mana pun, dan dilarang mutlak menjalankan `/opt/build.sh` atau `/opt/build_demo.sh`. Untuk update backend `/mabda`, selalu gunakan `/opt/update_aplikasi.sh mabda`.

---

## 2. Rincian 9 Poin Masukan Bu Yanu Putri (`yanu304`, `Apotik Poskestren` `toko id = 10`) yang Sudah Diselesaikan

1. **Pencarian Obat Ketik-Otomatis (Autocomplete) Saat Pemeriksaan Dokter EMR**
   - **Lokasi Berkas:** `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/emedik/pelayanan_emr_poskestren_screen.dart` (`_ObatAutocomplete`).
   - **Perilaku Baru:** Dokter cukup mengetik sebagian nama/kode obat (mis. `Caviplex`, `Paracetamol`), daftar saran muncul seketika lengkap dengan sisa stoknya (`APT0003 — IBUPROFEN (TRIFA) (Stok: 58)`). Setelah klik `+ Tambah`, input otomatis di-reset (`autoResetEpoch++`) agar siap mengetik obat berikutnya, mengambil `satuanKemasan` (`TAB`, `BOTOL`, `TUBE`, dst.), serta dilengkapi pengecekan peringatan alergi pasien.

2. **Penghapusan Kata/Pilihan `"ghurfah"` pada Tempat Istirahat Surat Medis (`PKS-SKS` & `PKS-SIS`)**
   - **Lokasi Berkas:**
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/emedik/pelayanan_emr_poskestren_screen.dart`
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/emedik/poskestren_pdf_helper.dart`
     - `/opt/AIS/ais/src/main/src/ais/action/servlet/api/EmedikPoskestrenApiHelper.java`
   - **Perilaku Baru:** Default dan label field diubah menjadi `Tempat Istirahat (poskestren / rumah)` ditambah `ChoiceChip` cepat **`Poskestren`** dan **`Rumah`**. Di sisi PDF dan backend, nilai warisan `'poskestren / ghurfah'` atau `'ghurfah'` otomatis dinormalisasi menjadi `'poskestren'`.

3. **Pratinjau (Preview) PDF Tampil Lebih Dulu Sebelum Tercetak ke Printer**
   - **Lokasi Berkas:**
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/emedik/poskestren_pdf_helper.dart`
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/pubspec.yaml`
   - **Perilaku Baru:** Tombol penerbitan surat diubah menjadi **`Terbitkan & Lihat PDF`**. Klik tombol membuka dialog pratinjau interaktif berbasis `PdfPreview` dari `package:printing` (lengkap dengan tombol **`Simpan PDF`** via `SimpanBerkasHelper` dan **`Cetak ke Printer`**). Dependency berat `syncfusion_flutter_pdfviewer` yang sempat ditambahkan sesi sebelumnya telah dilepas kembali agar build Windows CMake bersih tanpa ketergantungan plugin komersial tambahan.

4. **Menyembunyikan Banner Hijau `"Pemeriksaan Poskestren Gratis (Rp 0 — Tanggungan Pondok Pesantren Al-Bahjah Bogor)"`**
   - **Lokasi Berkas:** `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/emedik/pelayanan_emr_poskestren_screen.dart`
   - **Perilaku Baru:** Kotak banner hijau dihapus pada kedua dialog (*Pemeriksaan Klinis Baru* dan *Terbitkan Surat Medis / Rujukan*), sementara tombol **`Scan Finger Pasien`** tetap dipertahankan rapi di kanan atas.

5. **Menu & Layar `"Pelayanan Resep"` di Bagian `Apotik & Farmasi` (Antrean Resep 7 Hari Terakhir)**
   - **Lokasi Berkas:**
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/widgets/app_shell.dart`
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/widgets/app_drawer.dart`
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/apotik/kasir_apotik_screen.dart` (`_PelayananResepPoskestrenView`)
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/test/mabda_sidebar_menu_role_apotik_test.dart`
     - `/opt/AIS/ais/src/main/src/ais/action/servlet/api/ApotikApiHelper.java` (`antreanFarmasiList`, `resepSerahkanPoskestren`)
     - `/opt/AIS/ais/src/main/src/ais/action/servlet/api/EmedikPoskestrenApiHelper.java` (`kunjunganSimpan`)
   - **Perilaku Baru:**
     - Pembatasan lama di `app_shell.dart` & `app_drawer.dart` yang menyembunyikan `MenuEBisnis.kasirApotik` untuk non-supervisor di `mabda` telah dibuka untuk pemilik hak `apotik_resep` / `apotik_kasir` (sehingga `yanu304` langsung melihat menu tersebut), dengan label khusus varian `mabda`: **`Pelayanan Resep`**.
     - Saat `AppProductProfile.aktif.kode == 'mabda'`, `KasirApotikScreen` merender `_PelayananResepPoskestrenView` (tanpa keranjang pembayaran kasir): menampilkan filter rentang (`Hari ini`, `7 hari terakhir`, `30 hari terakhir`), 2 tab **`Antrean Menunggu (Belum Dapat Obat)`** dan **`Sudah Dilayani (Sudah Dapat Obat)`**, rincian pasien (Nama, No. RM, Unit/Ghurfah, Dokter, Diagnosa), daftar obat ber-badge `<Qty> <Satuan>` + `Aturan pakai`, serta tombol hijau **`Proses Resep`**.
     - Klik **`Proses Resep`** menerapkan **Optimistic UI (`0 ms`)** lalu memanggil aksi `apotik_resep_serahkan_poskestren` yang dalam 1 transaksi atomik mencatat `TransaksiMedis` + `DetailTransaksiPasien` (`AJ` / jenis `-1`), memotong batch FEFO `ApotikBatchKonsumsi` yang layak, menandai `sirs.antrean_farmasi.status = 'SELESAI'`, dan memperbarui `sirs.poskestren_kunjungan.status_apotek = 'SUDAH_DILAYANI'`.

6. **Rincian Obat & Status Pelayanan Apotek pada Kartu `Daftar Kunjungan`**
   - **Lokasi Berkas:** `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/emedik/pelayanan_emr_poskestren_screen.dart`
   - **Perilaku Baru:** Setiap kartu pasien di tab `Daftar Kunjungan` kini menampilkan daftar obat yang diresepkan beserta jumlah, satuan, aturan pakai, dan badge status **`Menunggu di Apotek`** (kuning) atau **`Sudah Dilayani Apotek`** (hijau).

7. **Tab `Stok Opname` (`Obat & Persediaan`) Disamakan dengan Format Excel `SO NOVEMBER.xlsx`**
   - **Lokasi Berkas:**
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/apotik/persediaan_apotik_screen.dart` (`_TabOpname`)
     - `/opt/AIS/ais/src/main/src/ais/action/servlet/api/ApotikPersediaanHelper.java` (`opnameRekapBulanan`, `opnameRiwayat`, `opnameHapus`)
   - **Perilaku Baru:**
     - Menyajikan tabel bulanan lengkap berkolom: **`NO`**, **`KODE`**, **`NAMA BARANG`**, **`KATEGORI` (`ALKES`/`OBAT` + Indikasi)**, **`KODE REGIST` (NIE BPOM)**, **`HET`**, **`SATUAN`**, **`EXPIRED`**, **`SALDO AWAL`**, **`IN`**, **`OUT`**, **`SALDO SISTEM`**, input inline **`STOK FISIK`**, dan **`SELISIH`** otomatis.
     - Dilengkapi filter Bulan, Tahun, Jenis (`Obat + Alkes`, `Hanya Obat`, `Hanya Alkes`), pencarian cepat, tombol **`Unduh Excel SO`** (`.xlsx` via `buildSimpleXlsxReport` + `SimpanBerkasHelper`), dan **`Upload Excel SO`** (`.xlsx` via `readSimpleXlsx`).

8. **Fitur Hapus Permanen & Ubah Tanggal ED pada `Batch & Kedaluwarsa` dan `Stok Opname` + Validasi Tahun `2020..2100`**
   - **Lokasi Berkas:**
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/apotik/persediaan_apotik_screen.dart` (`_TabBatchMonitor`, `_TabPenerimaanPbf`, `_TabOpname`)
     - `/opt/AIS/ais/src/main/src/ais/action/servlet/api/ApotikPersediaanHelper.java` (`parseTanggalEdValid`, `batchEdUbah`, `batchHapus`, `opnameHapus`)
   - **Perilaku Baru:**
     - Sesuai konfirmasi Bu Yanu (*"Kalau untuk hapus hilang permanen saja ya pak"*), `apotik_batch_hapus` menghapus permanen baris `sirs.kadaluarsa` (disertai opsi centang *sekalian batalkan/kurangi stok masuk* apabila batch berasal dari salah input Penerimaan PBF), dan `apotik_opname_hapus` menghapus permanen baris koreksi `ADT`/`ADK` di `sirs.detail_transaksi_pasien`.
     - Ditambahkan filter **`Semua Batch Aktif`** (`hari_ke_depan = 0`), tombol **Ubah Tanggal ED** via kalender DatePicker, serta validasi ketat `parseTanggalEdValid` (`YYYY-MM-DD`, `setLenient(false)`, tahun wajib `2020..2100`) di klien maupun server agar salah ketik tahun `0016-04-19` tidak pernah terjadi lagi.

9. **Fitur `+ Tambah Obat / Alkes`, `Ubah`, dan `Hapus` di Tab `Formularium`**
   - **Lokasi Berkas:**
     - `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/lib/screens/apotik/persediaan_apotik_screen.dart` (`_TabFormularium`)
     - `/opt/AIS/ais/src/main/src/ais/action/servlet/api/ApotikApiHelper.java` (`metadataProfil`, `isiMetadataProfil`, `simpanMetadataProfil`, `itemSimpan`, `itemHapus`)
   - **Keputusan Arsitektur Penting (Aman `@Audited` Hibernate Envers):**
     - `ItemMedis` dan `ApotikItemProfile` menggunakan `@Audited` (Envers). Menambah kolom SQL baru pada entity `@Audited` berisiko merusak `new_audit.*__audit` jika tidak dimigrasikan serentak di semua DB tenant.
     - Oleh sebab itu, metadata Poskestren (`jenisItem`: `OBAT`/`ALKES`, `kategoriKlinis`, `kodeRegistrasi`, `het`, `satuanKemasan`, `edKeterangan`, `nonaktif`) disimpan terstruktur sebagai **JSON di dalam `ApotikItemProfile.keterangan`** (mengikuti pola resmi `lokasiPenyimpanan` yang sudah ada di `ApotikApiHelper`). `0` perubahan DDL skema, `100%` kompatibel lintas seluruh tenant!
     - Bila kolom Kode dikosongkan saat tambah obat baru, server otomatis membangkitkan kode urut berikutnya (`APT0071`, `APT0072`, dst.), serta mendukung pengisian opsional Stok Awal & Tanggal ED Batch Awal dalam satu langkah.

---

## 3. Daftar Seluruh Endpoint Baru yang Terdaftar di Backend (`SVN r124275`)

Seluruh aksi baru berikut sudah terdaftar lengkap di **3 gerbang wajib** (`ApotikApiDispatcher.java`, `PosApi.bolehAksesActionKantin`, dan `MutasiIdempotenEBisnisUtil.AKSI_MASTER_ANTREAN`):

| Nama `action` API | Helper & Method | Fungsi Utama |
|---|---|---|
| `apotik_item_hapus` | `ApotikApiHelper.itemHapus` | Menghapus/menonaktifkan item dari seluruh daftar aktif Formularium, Pencarian EMR, dan Stok Opname tanpa memutus FK rekam medis lama. |
| `apotik_resep_serahkan_poskestren` | `ApotikApiHelper.resepSerahkanPoskestren` | Memproses penyerahan resep Poskestren 1-klik: potong stok ledger `AJ`, potong batch FEFO layak, set `antrean_farmasi = SELESAI` & `poskestren_kunjungan.status_apotek = SUDAH_DILAYANI`. |
| `apotik_batch_ed_ubah` | `ApotikPersediaanHelper.batchEdUbah` | Memperbarui tanggal kedaluwarsa batch (`2020..2100`) beserta jejak audit. |
| `apotik_batch_hapus` | `ApotikPersediaanHelper.batchHapus` | Menghapus batch kedaluwarsa (opsional `batalkan_stok = true` untuk membalik stok masuk yang salah input). |
| `apotik_opname_rekap_bulanan` | `ApotikPersediaanHelper.opnameRekapBulanan` | Mengembalikan tabel kertas kerja Stok Opname bulanan berformat Excel Poskestren (`saldoAwal`, `masuk`, `keluar`, `saldoSistem`, metadata lengkap). |
| `apotik_opname_riwayat` | `ApotikPersediaanHelper.opnameRiwayat` | Menampilkan daftar riwayat koreksi Stok Opname Apotik terakhir (`ADT`/`ADK`). |
| `apotik_opname_hapus` | `ApotikPersediaanHelper.opnameHapus` | Menghapus permanen baris koreksi Stok Opname Apotik yang salah input sehingga stok kembali ke angka semula. |

---

## 4. Perbaikan Tambahan pada Pipeline Rilis Installer Mabda (`Git 5140d5c`)

- Pada commit sebelumnya oleh sesi lain (`c02cd4e`), `apps/ebisnis/installer/mabda.iss` diubah menghasilkan `OutputBaseFilename=Mabda-Setup-{#AppVersion}` (`Mabda-Setup-1.34.201.exe`), tetapi skrip pemaket belum disinkronkan sehingga masih mencari `TokoQu-KantinQu-Mabda-Setup-1.34.201.exe`.
- Di sesi ini, `/opt/CodeBaseDesktopDanMobile/build_albahjah_nahl.bat` dan `/opt/CodeBaseDesktopDanMobile/apps/ebisnis/tool/build_semua_varian.ps1` sudah diselaraskan ke **`Mabda-Setup-$versi.exe`** dan **`Mabda-$versi.apk`**, lalu diverifikasi sampai terunggah penuh ke GitHub Release:
  - Release Tag: [`mabda-v1.34.201-build367`](https://github.com/Zishof/zishof-platform/releases/tag/mabda-v1.34.201-build367) (`isDraft: false`)
  - Windows Installer: `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.201-build367/Mabda-Setup-1.34.201.exe` (`93.018.344` bytes / 88,71 MB)
  - Android APK: `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.201-build367/Mabda-1.34.201.apk` (`210.593.325` bytes / 200,84 MB)

---

## 5. Status Data Riil Database `mabda` Saat Ini (Terverifikasi)

- **`sirs.item_medis` & `sirs.apotik_item_profile`**: **70 baris** (`id 71..140`, kode `APT0001..APT0070`), seluruhnya sudah berisi JSON metadata Poskestren (`jenisItem`, `kategoriKlinis`, `kodeRegistrasi`, `het`, `satuanKemasan`, `edKeterangan`) + `golongan_obat` baku (`BEBAS` / `BEBAS_TERBATAS` / `KERAS`).
- **`sirs.detail_transaksi_pasien`**: Seluruh mutasi historis dari `SO NOVEMBER.xlsx` (bertanda `[IMPOR-SO-NOV2026]`) untuk September (`2026-09-30`), Oktober (`2026-10-05` In, `2026-10-20` Out, `2026-10-31` rekonsiliasi), dan November (`2026-11-05` In, `2026-11-20` Out, `2026-11-30` rekonsiliasi) telah masuk sehingga angka **Saldo Awal, In, Out, dan Saldo Akhir** sama persis 100% dengan lembar Excel Bu Yanu, dan `koperasi.produk` (`toko = 10`) ikut disinkronkan stok akhirnya.
- **`sirs.kadaluarsa`**: **50 baris batch aktif** sesuai saldo akhir November > 0 dengan tanggal ED valid (`batch_aneh = 0`; baris uji `0016-04-19` & faktur uji `111111` sudah dihapus).
