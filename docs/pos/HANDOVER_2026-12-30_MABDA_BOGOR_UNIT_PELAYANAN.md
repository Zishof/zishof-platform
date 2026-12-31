# HANDOVER KHUSUS VARIAN `mabda` — Unit Pelayanan Pondok Pesantren Mabda Al-Bahjah Bogor

**Tanggal Handover:** 30 Desember 2026  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Status Akhir `mabda`:** Server `/mabda` **LIVE** di SVN **`r124173`** (`BLD-20261230-180321 = SUCCESS`) & GitHub Release **LIVE** di **`mabda-v1.34.199-build365`** (`Git 0a27b78 / 119f5d9`).  
**Dokumen Terkait (Terpisah per Tenant):**
- Handover Al-Bahjah Cirebon/CC1/Pancalang (`albahjah`): `HANDOVER_2026-12-30_ALBAHJAH_POS_CIREBON_CC1_PANCALANG.md`
- Handover An-Nahl (`nahl`): `HANDOVER_2026-12-30_NAHL_TOKOQU_ANNAHL.md`

---

## 1. Identitas Tenant, Infrastruktur & Build Varian `mabda`

| Parameter | Nilai Resmi `mabda` |
|---|---|
| **Nama Aplikasi / Varian** | **Unit Pelayanan Al-Bahjah Bogor — TokoQu & KantinQu Mabda** (`AppProductProfile.mabda()`, `lib/main_mabda.dart`) |
| **Aset Branding** | `apps/ebisnis/assets/images/mabda/icon.png` & `login-background.png` (logo `92.080 byte` tersimpan permanen di `streaming_mabda.public.lampiran_lain`) |
| **URL Server Produksi** | `https://mabda-bogor.albahjah.or.id/mabda` |
| **Context Path** | **`mabda`** |
| **Topologi Server** | Proxy `103.167.112.140` (`ant-media-new-Proxy-Zishof.tlp`, `mabdasiraj-le-ssl.conf`) -> Tomcat `38.47.178.42` (`/opt/tomcat5`, HTTP `26880`, AJP `26809`, Blue/Green `mabda_slotA` & `mabda_slotB`) |
| **Database PostgreSQL** | **`mabda`** (+ **`streaming_mabda`**) di `C:\opt\SSH\BSK_Server_Baru.tlp` port `5432` |
| **Perintah Clean Build & Publish** | `cd apps\ebisnis && flutter clean && flutter pub get && cd ..\.. && mabda.bat -Versi X.Y.Z+BUILD -ForceBump -SkipTests` |
| **Rilis GitHub Aktif Terbaru** | [`mabda-v1.34.199-build365`](https://github.com/Zishof/zishof-platform/releases/tag/mabda-v1.34.199-build365) (`.exe` 88,69 MB & `.apk` 200,62 MB) + Fingerprint Sync [`v2.3`](https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.191-build357/TokoQu-Mabda-Fingerprint-Sync-v2.3.exe) |

### Aturan Mutlak Deploy & Database `mabda`
1. **Deploy Server WAJIB Hanya 1 Context Path (`mabda`)**:
   - **DILARANG KERAS** memanggil `/opt/build.sh` atau `/opt/build_demo.sh`, dan **DILARANG** menyentuh konfigurasi jaringan server.
   - Gunakan HTTP POST ke `https://mabda-bogor.albahjah.or.id/mabda/Api` memakai `key` dari `C:\opt\key.txt`:
     ```json
     {
       "action": "server_build_tomcat",
       "operation": "start",
       "script": "/opt/update_aplikasi.sh",
       "contextPath": "mabda",
       "key": "<ISI_KEY_TXT>"
     }
     ```
2. **Akses Database `mabda`**:
   - Via `/mabda/Api` (`action: "server_db_query"`, `operation: "query"` atau `"execute"` + `allowWrite: "true"` tanpa `DROP`/`TRUNCATE`), atau via `C:\opt\AIS\ais\src\main\docs\testkoneksi\jalankan.ps1` (`-- @tlp C:\opt\SSH\BSK_Server_Baru.tlp`, `-- @db mabda`, `-- @port 5432`).

---

## 2. Peta 6 Unit Pelayanan, Sekolah & Divisi di Database `mabda`

### 2.1 Daftar 6 Unit Usaha (`koperasi.toko`)
| `id` | `kode` | Nama Unit | `cetak_logo_struk` | Modul & Konfigurasi Aktif |
|---|---|---|---|---|
| `5` | `KTN-MABDA` | **Kantin Mabda** | `null` (`true` / Thermal) | Kasir POS Tablet/Desktop + Validasi Fingerprint MAGIC / PIN + pemisahan Saldo Santri SMPIQu/SMAIQu |
| `6` | `TQ-MABDA` | **TokoQu Mabda** | `null` (`true` / Thermal) | Kasir POS Desktop + Stok Opname + Kulakan + Struk Tutup Kas ringkas setara KantinQu |
| `10` | `APT-MABDA` | **Apotik Poskestren** | `null` (`true`) | Layanan Poskestren 100% Gratis (EMR 2-tahap TTV/Dokter, No. RM 456 pasien, ICD-10, Surat `PKS-SKS/SIS/SR`, 70 obat) |
| `11` | `LND-MABDA` | **Laundry Al-Bahjah Bogor** | **`false` (Dot-Matrix Teks Murni)** | Dashboard 6 KPI & 5 Tahapan Cucian + Tanpa Harga + Kode Bordir 274/275 santri + Struk tanpa logo/barcode grafis |
| `12` | `JHT-MABDA` | **Jahitan & Bordir Al-Bahjah Bogor** | `null` (`true`) | Kasir Jasa Jahitan & Bordir (`List_data_harga_jahitan_(1).xlsx`) |
| `13` | `DPR-MABDA` | **Dapur & Catering Al-Bahjah Bogor** | `null` (`true`) | Local-First Dapur & Catering (`74` bahan RAB `Rp 132.857.000/bln`, `1.132` porsi/hari, Smart 7-Day MRP & PO PDF) |

### 2.2 Dua Unit Sekolah Santri (`sekolah.sekolah`) & 5 Metode Pembayaran (`koperasi.cara_pembayaran_koperasi`)
- **Sekolah Santri (275 member `Siswa`)**:
  - `sekolah.id = 31`: **SMP Islam Qur'ani Al-Bahjah Bogor** (`jenis = SMP`, **223 santri** -> label otomatis **`SMPIQu`**).
  - `sekolah.id = 34`: **SMA Islam Qur'ani Al-Bahjah Bogor** (`jenis = SMAS`, **52 santri** -> label otomatis **`SMAIQu`**).
- **Metode Pembayaran Aktif**: `1: Tunai`, `2: Transfer`, `3: Piutang Divisi` (`masuk_sebagai_hutang=true`), `4: Saldo Santri` (`memotong_deposit=true`), `5: Saldo Pejuang` (`memotong_deposit=true`).
- **Satuan Kerja / Divisi Pejuang (`rab.satuan_kerja`)**: Induk `20002000` (*Mabda Al-Bahjah Bogor*) memiliki **11 anak divisi (`20002001`–`20002011`)** yang telah dipetakan ke seluruh **181 `pegawai`**, `anggota_koperasi`, dan `poskestren_pasien_link.unit_divisi`.

---

## 3. Kronologi Lengkap Seluruh Fitur & Perbaikan `mabda` (`v1.34.180` -> `v1.34.199`)

1. **Integrasi Mesin Fingerprint Standalone MAGIC & `TokoQu-Mabda-Fingerprint-Sync-v2.3.exe` (`r123784`–`r123795`)**:
   - Validasi sidik jari kasir POS (`pos_finger_challenge_mulai/status/batal`) & `Scan Finger Pasien` Poskestren dari log scan `att2000.mdb` ke `/mabda/Absen` & `/mabda/AbsenPos`, terisolasi dari absensi kehadiran harian maupun Mutaba'ah Ubudiyah (`580303`).
   - Aplikasi Windows `v2.3` membaca snapshot `att2000.mdb` di `%TEMP%` via worker persisten PowerShell 32-bit Jet 4.0 / ODBC 32-bit (`USERINFO.Badgenumber`, ~15 ms/siklus, bebas blokir izin non-Admin & tabel >32 kolom).
2. **Laundry Pondok Tanpa Harga, Kode Bordir & Dashboard 5 Tahapan (`r123784`, `r123942`, `r124085`, `v1.34.189`–`v1.34.196`)**:
   - Nota penitipan & pengambilan tanpa harga rupiah, mencetak **`Kode Bordir`** (`sekolah.siswa.nomorinduksantri`, 274/275 santri terpetakan) dan **Nama Lengkap Pejuang** (`Siti Wahidah`, bukan `siti378`).
   - **Dashboard Transaksi Laundry** (`dashboard_laundry_screen.dart` & `LaundryPosApiHelper.java`): **6 Kartu KPI** + **5 Tahapan Proses Cucian** (*Antrean -> Cuci -> Setrika -> Siap Ambil -> Selesai*), ubah status massal, cetak ulang, dan hapus transaksi salah input.
3. **Dapur & Catering Pondok Local-First (`r123797`, `v1.34.185+`)**:
   - `DapurPosApiHelper.java` & `DapurCateringScreen`: 13 sub-modul offline-first atas `public.dapur_*` (`1.132` porsi/hari, `74` bahan RAB, jadwal menu 3x sehari, stok opname dapur, Smart 7-Day MRP & cetak PDF PO Catering).
4. **Poskestren & Apotik 100% Gratis + Alur 2-Tahap TTV/Dokter (`r123797`–`r123959`, `r124080`, `v1.34.190`–`v1.34.195`)**:
   - No. RM 4 klasifikasi (`456` pasien aktif, kuota muat `5.000` baris sehingga seluruh **Pejuang** tampil utuh), `Scan Finger Pasien`, EMR SOAP **2 tahap (TTV Petugas -> Pemeriksaan Dokter)**, ICD-10 Kemenkes + peringatan alergi + Obat Jadi/Racikan, auto-create `sirs.shift`, **4 opsi baku Rencana Rawat**, tombol **Hapus Kunjungan** idempoten, cetak PDF surat resmi reset bulanan atomik (`PKS-SKS`, `PKS-SIS`, `PKS-SR`), penyembunyian menu Kasir Apotik bagi non-supervisor, dan perubahan Master Kasir Medis menjadi **Laporan Penyakit (ICD-10) & Radar Surveilans Wabah 7 Hari per Ghurfah**.
5. **Ketahanan Jaringan Multi-WAN (`errno = 121`) & Laptop GPU Lawas ThinkPad X230 (`v1.34.189`, `v1.34.194`–`v1.34.195`)**:
   - Persistent HTTP Keep-Alive + `connectionTimeout: 7s` Fast Connect Failover di `api_client.dart` mengatasi RTO salah satu jalur WAN MikroTik pondok.
   - Auto-fallback Direct3D 11 WARP di runner C++ Windows mencegah *force-close* pada laptop Lenovo ThinkPad X230.
6. **Overhaul Upload PIN Member Massal & Otorisasi Pembayaran PIN / Fingerprint (`r124010`, `r124012`, `v1.34.191`–`v1.34.193`)**:
   - Validasi PIN seragam **6–8 angka**, tombol `Upload PIN` langsung di toolbar Data Member, paralelisasi PBKDF2 di server (457 PIN selesai dalam beberapa detik), batas tunggu klien 5 menit, **Wajib PIN mengikuti Tipe/Jenis Member** untuk seluruh cara bayar, dan pilihan **Sidik Jari ATAU PIN Member** saat bayar.
7. **Pemetaan 11 Divisi 181 Pejuang & Cetak Ulang Laporan Tutup Kas 1-Klik (`r124125`, `53dfb60`, `v1.34.197`)**:
   - Pemisahan 11 divisi Pejuang pada Data Member & Poskestren (`v2_divisi`) serta tombol **`Riwayat Kas`** di layar Kasir dan tombol **`Lihat & Cetak`** pada tab **`Report Sesi / Tutup Kas`**.
8. **Pengaturan Struk Tanpa Logo & Barcode untuk Printer Dot-Matrix Laundry (`r124153`, `3b80bd3`, `v1.34.198`)**:
   - Sakelar per-toko **"Tampilkan logo & barcode di struk"** di `Konfigurasi -> Profil Toko -> kartu Logo Struk` (`koperasi.toko.cetak_logo_struk`), dan sudah diset **`false`** untuk **`Laundry Al-Bahjah Bogor` (`toko id = 11`)** agar printer dot-matrix 2-ply mencetak teks murni + nomor nota tebal tanpa karakter acak.
9. **Penyeragaman Struk Laporan Shift & Tutup Kas (`TokoQu = KantinQu`) + Pemisahan Otomatis `Saldo Santri` `SMPIQu` vs `SMAIQu` (`r124173`, `119f5d9`, `v1.34.199`)**:
   - Windows Desktop (`TokoQu`) kini mencetak Laporan Shift & Tutup Kas via **RAW ESC/POS ringkas 1 baris per metode** (`cetakRawKasir`) persis seperti tablet Android `KantinQu` (pratinjau dialog, PDF, `SesiKasUtil.laporanTeks`, dan JSP Kas Kasir juga disamakan; `StrukScreen` Windows selalu memuat `PengaturanStruk.instance.muat()`).
   - Tanpa mengubah Tipe Member maupun Metode Pembayaran, struk Shift/Tutup Kas otomatis menampilkan sub-baris `- SMPIQu` & `- SMAIQu` di bawah `Saldo Santri`, dan menu **Transaksi & Laporan** (*Penerimaan per Kasir*, *Transaksi per Kasir*, filter *Metode Pembayaran*, *Riwayat Penjualan*, *Report Payment*, serta ekspor Excel/PDF) otomatis memisahkan **`Saldo Santri - SMPIQu`** dan **`Saldo Santri - SMAIQu`** serta memberi label **`Siswa (SMPIQu)`** / **`Siswa (SMAIQu)`**.

---

## 4. Tautan Unduhan Aktif & Tindak Lanjut Sesi Berikutnya (`mabda`)

### 4.1 Link Unduhan Resmi untuk Grup Mabda / Ustadz Fikri & Pak Ridho
- **Windows Desktop (`.exe`, 88,69 MB)**:  
  `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.199-build365/TokoQu-KantinQu-Mabda-Setup-1.34.199.exe`
- **Android Tablet/HP (`.apk`, 200,62 MB)**:  
  `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.199-build365/TokoQu-KantinQu-Mabda-1.34.199.apk`
- **Sinkron Mesin Fingerprint MAGIC Windows (`v2.3`, 16,08 MB)**:  
  `https://github.com/Zishof/zishof-platform/releases/download/mabda-v1.34.191-build357/TokoQu-Mabda-Fingerprint-Sync-v2.3.exe`

### 4.2 Daftar Pantauan Lanjutan
1. **Konfirmasi Cetak Fisik `v1.34.199`**:
   - **Laundry (`LND-MABDA`)**: Pastikan setelah update & klik *Sinkronkan*, hasil cetak printer dot-matrix 2-ply bersih tanpa karakter acak di header/footer.
   - **TokoQu (`TQ-MABDA`)**: Pastikan di PC kasir TokoQu dipilih *Konfigurasi -> Profil Toko -> Ukuran Kertas Struk -> `58 mm` -> Simpan Ukuran Kertas*, lalu uji cetak *Laporan Shift / Tutup Kas* dan menu *Transaksi & Laporan -> Penerimaan per Kasir*.
2. **Aspirasi Ustadz Fikri Mengenai Aplikasi Pendidikan Sekolah/Pesantren**:
   - Masukan strategis tanggal 30 Des 2026 (14:34 WIB) agar modul akademik/pendidikan utama sekolah & pesantren memiliki antarmuka aplikasi yang sesimpel dan secepat aplikasi Unit Pelayanan serta bersih dari istilah kampus (untuk penguatan di Bogor, Cirebon, dan cabang lain) — perlu arahan keputusan produk dari Pak Fauzi.
3. **Data Minor DB `mabda`**:
   - Update `sekolah.siswa.nomorinduksantri` untuk 1 santri baru **`Faraz Khafizh Shafwa`** (`NIS: 2403151`, kamar `Sunan Giri`) bila nomor bordir resminya sudah diberikan tim Laundry.
   - Opsional merapikan 1 baris duplikat `nova092` pada `koperasi.pedagang` di `toko = 5`.

---

## 5. Operasi 31 Des 2026 — Opname Stok November Apotik & Stok Minus (Mabda)

### 5.1 Opname stok November (dokumen)
- **File sumber**: `SO-NOVEMBER.xlsx` (70 baris obat). Pemisahan kolom dikonfirmasi pemilik: **Oktober = H masuk, I keluar, J saldo**; **November = K masuk, L keluar, M saldo**.
- **Hasil validasi**: `J + K − L = M` cocok **64/70**; 6 baris tidak balance (dianggap manual, bukan dikoreksi diam-diam): AMLODIPINE 10MG, SUPERHOID, BETAMETHASONE, BETADINE 60ml, KASSA STERIL, FLUTOP SYR.
- **Tabel target**: `koperasi.dokumen_stok_opname_item` (baris), header `koperasi.dokumen_stok_opname`. Catatan: `produk_id` merujuk ke **`koperasi.produk`**, **bukan** `sirs.item_medis` — kesalahan awal saat mapping ke `item_medis` ditolak FK (`produk_id 71`).
- **Hasil**: dokumen id **2**, kode `OPN-2026-11-APT-MABDA`, tanggal 2026-11-30, toko 10 (`APT-MABDA`), `total_item = 70`, **70 baris** terpasang, 0 hilang.
- **Mapping 4 produk yang barcode di file Excel keliru** (disambung lewat nama produk, bukan barcode):
  - DIONICOL `id 12535` (barcode sistem `DKL979207084A1`)
  - FLUCADEX `id 12566` (barcode sistem kosong; `55574` di file sebenarnya HET)
  - KASSA STERIL `id 12561` (barcode sistem `AKD11603310399`; file `-`)
  - ULTRAFIX ONEMED `id 12557` (barcode sistem `AKD10902421034`; file `-`)
- **Status dokumen**: `BELUM_DIPROSES` → **`SELESAI`** (`diproses_oleh = 'sisa'`, `diproses_pada` 2026-12-31). Kolom status bebas teks (tanpa CHECK constraint), jadi token `SELESAI` adalah konvensi, bukan validasi DB.
- **Tidak ada perubahan stok** di `koperasi.produk.stok` (opname hanya mendokumentasikan).

### 5.2 Temuan stok minus pada 5 SKU (sebelum/ setelah opname)
| ID | Produk | Toko | Stok | Min. | `izinkan_jual_minus_stok` |
|---|---|---|---|---|---|
| 11001 | ADEM SARI GUAVA 320 ML | 6 | −6 | 5 | false (sebelumnya NULL → di-set false) |
| 11002 | ADEM SARI LEMON BOTOL | 6 | −9 | 5 | false |
| 11003 | ADEM SARI LEMON KALENG | 6 | −6 | 5 | false (sebelumnya NULL) |
| 11009 | AICE CHOCOLATE CRISPY STICK | 6 | −5 | 5 | false (sebelumnya NULL) |
| 12162 | KANTIN AIR PANAS | 5 | −4 | 5 | false (sebelumnya NULL) |

- Transaksi penyebab ada di **`koperasi.pembelian`** (baris barang per transaksi POS), bukan di `koperasi.inventory_movement` (tabel itu **kosong** untuk kelima SKU ini → ledger pergerakan tidak mencatat).
- 24 baris transaksi; 31 Des 09:40–14:03 (konsentrasi 14:03:49); sisanya 28–29 Des. Metode bayar banyak `Saldo Pejuang`, `Saldo Santri`, `Piutang Divisi`, sebagian `Tunai`.
- **Bypass batas minus**: `lib/screens/kasir_screen.dart:78` → `produk.stok > 0 || paksaStokMinusToko || produk.izinkanJualMinusStok`, dan `paksaStokMinusToko` = `Sesi.instance.bolehTransaksiStokHabis` (kasir_screen.dart:1900/2000/3833/4005). Nilai itu dari konfigurasi `konfig['bolehTransaksiStokHabis']` (`lib/sesi.dart:276`), disimpan `boleh_transaksi_stok_habis` dan ada toggle di `konfigurasi_screen.dart` (~2657).
- Konsekuensi: toggle global aktif = penjualan **semua** produk dengan `false` tetap bisa minus (terutama jalur saldo). 11002 (`false`) tetap minus karena flag global, bukan karena produk.
- **Keputusan owner (31 Des 2026): opsi 3** — perilaku dibiarkan, tidak ada perubahan kode/toggle; `izinkan_jual_minus_stok` tetap `false` untuk kelima produk (4 yang NULL sudah di-update).
- Catatan monitoring: 5 SKU minus (−4 s/d −9) perlu dicek stok awalnya (apakah minus sebelum 28 Des) dan ada penjualan tanpa stok masuk yang mengisi.

### 5.3 Tindak lanjut / catatan teknis
- `apotik_batch_konsumsi` (sirs) **kosong (0 baris)** → bukan sumber stok apotik.
- `sirs.item_medis` punya kolom `tanggal_kedaluwarsa date` (nullable, 70 baris, cadangan `item_medis_bak_tanggal_kedaluwarsa_20261231`) — belum dipakai aplikasi.
- Pratinjau PDF (`pdf/printing.layoutPdf`) belum diuji di Windows; butuh viewer Flutter (`syncfusion_flutter_pdfviewer`) yang belum bisa dipasang di server Linux (pub.dev resolving gagal) — untuk diuji di PC user.
