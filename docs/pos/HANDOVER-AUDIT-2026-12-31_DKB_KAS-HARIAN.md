# Handover & Audit — Sesi DKB / AB Chicken (POS Kasir & Keuangan Kasir)

| Item | Nilai |
| :--- | :--- |
| Tenant | `dkb` — PT DUA KARYA BERKAH / AB CHICKEN (toko DR Semplak id 84, AB Bojong dsb.) |
| Produk | Flutter `apps/ebisnis`, varian `abchicken` (`id.zishof.ebisnis.abchicken`) + backend ZKoss/New UI (`/opt/ais`) |
| Jendela audit | 22–31 Desember 2026 (10 hari terakhir) |
| Disusun | 31 Desember 2026, WIB |
| Tujuan | Membuat pekerjaan bisa diaudit ulang oleh sesi lain: klaim → bukti → perintah verifikasi |
| Status | Sebagian selesai & terverifikasi; sebagian belum (lihat Bab 5) |

---

## 1. Artefak & rujukan utama

### 1.1 Repositori / VCS
- Backend AIS: SVN `svn://103.168.147.58/ais` (WC `/opt/ais`), HEAD saat audit **r124244**.
  - **r123671** — `src/ais/action/servlet/PosApi.java` (tambah `tokoAlamat/tokoKota/tokoKodePos/tokoTelp/tokoPicHp/tokoAktifId` pada respons `konfigurasi`) + `KantinHelper.java` (`sesiKasTutup` menerima `tutup_paksa` dari supervisor, dicatat `[TUTUP PAKSA SUPERVISOR <akun>]`).
  - **r124233** — tambah `docs/pos/ANALISIS-KAS-HARIAN-DKB.md`.
  - **r124236** — 14 kategori kas keluar + update memo: `SesiKasUtil.KATEGORI_MUTASI_KAS_STANDAR`, `web/WEB-INF/baru/modul/kantin/kas/index.jsp`, `web/js/baru/kas_kasir_native.js`, `docs/pos/ANALISIS-KAS-HARIAN-DKB.md`.
  - r124237, r124240, r124244 adalah kerja lain (SPMI/magang) — **bukan** milik sesi ini.
- Flutter POS: `https://github.com/Zishof/zishof-platform.git`, branch `main`.
  - `6a8b881` (24-12 16:14) — sesi 6 jam, riwayat akun login, kasir ringkas, tutup paksa shift, struk beralamat, nominal bergrup, sinkron tanpa `json_extract`.
  - `b3c798d` (24-12 17:59) — release v1.34.175+341.
  - `46e11be` (24-12 18:00) — draf balasan WA rilis.
  - `a3f60c4` — patch Bluetooth printer (`MainActivity.kt`, `bluetooth_printer_service.dart`, `konfigurasi_screen.dart`).
  - `5985b36` (31-12 14:38) — 14 kategori kas keluar (Flutter).
  - `c63102d` (31-12 14:40) — version bump 1.34.199+365 → 1.34.200+366.
  - `a13937a` (31-12 14:49) — doc rilis v1.34.200+366.
  - **HEAD terakhir `5fc990f`** (commit dokumen ini; setelah rebase atas kerja paralel). Kerja paralel lain di history: `8694227` (rilis mabda v1.34.203+369), `3aeaf8a` (v1.34.206+372), `7723333` (v1.34.205+371). Commit sesi ini masih ancestris: `git log --oneline --grep='handover & audit'`.
- APK rilis: `dkb-v1.34.199-build365` (id 504905107) dan `dkb-v1.34.200-build366` (id 505064192).

### 1.2 APK
| Versi | Build | Ukuran | SHA-256 | Sumber |
| :--- | :--- | :--- | :--- | :--- |
| 1.34.199 | 365 | 175.139.672 B | `fd87e42d5de8818bc777da93f203555b2fdaee71e76b506af90d3af4f433082b` | `a3f60c4` (Bluetooth) |
| 1.34.200 | 366 | 175.139.683 B | `5d498f1b444a6dc33d59929288abe9e553349c4da408c77ed62cc2f2fde927f9` | `c63102d` (+`5985b36`) |

Keduanya ditandatangani **debug key** (UAT), bukan keystore rilis.

### 1.3 Data verifikasi (DB `dkb` di `bsk:5432`, user postgres via sudo)
- `koperasi.mutasi_kas_sesi` = **0 baris**.
- `koperasi.sesi_kas_kasir` = **5 baris**; 1 BUKA (id 6, toko 84, modal 500.000, buka 2026-12-31 14:05, belum tutup); sisanya TUTUP tanpa mutasi.
- `akunting.kas_kecil` = 104 baris (sampel berlabel `UAT-VOL-FIN-20260904`, saldo 5.000.000) → data uji, bukan operasional.
- `abchiken.jurnal` = 658; `abchiken.jurnal_detail` = 1.489; `akunting.akun` = 317; `koperasi.anggaran_kas` = 0.
- Implikasi: fitur kas keluar shift ada di kode tapi belum pernah dipakai di data DKB; Kas Kecil hanya data uji.

### 1.4 Jaringan
- `pb` (38.47.178.42): `/etc/netplan/00-installer-config.yaml` → `eno4 38.47.178.42/30`, default via `38.47.178.41` metric 10, DNS 1.1.1.1/8.8.8.8/9.9.9.9. `ip route` kini hanya menampilkan .41 metric 10 (rute .45 metric 100 lama tidak ada). Koneksi keluar **berfungsi** (github 200, pypi 200, git push/upload 201).
- VM ini (192.168.122.250): default via `192.168.122.1` dev `enp1s0`.

---

## 2. Kronologi

### 2.1 22 Desember 2026 — HPP gudang/RPA (basis harga jual)
1. Membaca file `DATA MASTER (1).xlsx` (sheet `KODE SUPPLIER GUDANG`) dan memetakan ke `abchiken.produk.harga_beli_terakhir`.
2. Update 238 produk + 5 produk RPA dengan tabel backup (`produk_hpp_backup_20261222_094615`, `produk_hpp_backup_20261222_rpa`); 3 SKU tambahan id 69/70/268 (`G-BU09A` 140.970; `G-BU10A` 125.658; `G-BP65A` 13.800).
3. Rumus HPP satuan di aplikasi: `(qty_per_hasil / hasil_qty) * harga_beli_terakhir` (`RestaurantNetworkZkPosService.java` ~L184).

### 2.2 24 Desember 2026 (kerja berikutnya, masih relevan)
1. **HPP gudang/RPA**: pemetaan sheet `KODE SUPPLIER GUDANG` → `abchiken.produk.harga_beli_terakhir`; update 238 produk + 5 produk RPA (backup `produk_hpp_backup_20261222_094615` / `_rpa`); 3 SKU tambahan (id 69/70/268).
2. **Filter produk cache tanpa `json_extract`** (SQLite tablet tanpa JSON1): pendekatan `LIKE + REPLACE` penanda JSON; commit `6a8b881`.
3. **Alamat struk dari server**: `PosApi` mengirim `tokoAlamat`/kota/kode pos/telp; `Sesi.terapkanKonfig` menyusun ulang bila kosong. SVN **r123671**.
4. **Sesi 6 jam**: default lokal 60 → 360 menit + cek saat app resume; riwayat akun login (username saja, tanpa password); kasir ringkas (Ringkas/Mode); tutup paksa sesi oleh supervisor; `struk_screen.pair()` perbaiki pemisah nilai/placeholder alamat; dialog Uang Diterima beri "Terketik:".
5. **APK v1.34.175+341** (`b3c798d`), disalin ke `/opt/artifacts/dkb/dkb-1.34.175.apk` (170.058.038 B, sha `d74d62da…72dfe08`), release `dkb-v1.34.175-build341`.
6. **Jaringan keluar**: gateway lama `38.47.178.41` tidak meneruskan → netplan diganti ke `38.47.178.45 … on-link metric 100` (cadangan .41 metric 200); `curl github` 200. *Catatan: pada saat audit, netplan pb kembali ke .41 metric 10, namun keluar masih berfungsi.*

### 2.3 31 Desember 2026 — pagi: printer Bluetooth
7. Diagnosa "RPP02N belum tersambung": izin CONNECT+SCAN berlebihan, hanya 2 jalur sambung, `connect()` tanpa timeout, soket ditutup terlalu cepat, error mentah, tanpa tombol uji.
8. Patch: izin hanya `BLUETOOTH_CONNECT`; `sambungPrinter()` (SPM aman → tanpa enkripsi → kanal RFCOMM 1..3 via refleksi); `cobaSambung()` batas waktu; `isBonded`/`pairDevice`/`testConnection`; jeda 25 ms/650 ms; `pesanRamah`, `apakahTerpasang`, `pasangPerangkat`, `ujiKoneksi`; tombol **Pasang Printer** & **Tes Koneksi Printer** + dialog bantuan 4 langkah. Commit `a3f60c4`.
9. Build **v1.34.199+365** (build 365, 175.139.672 B, sha `fd87e42d…`), release `dkb-v1.34.199-build365` (id 504905107), unduhan verifikasi HTTP 200 + SHA cocok.

### 2.4 31 Desember 2026 — siang: analisis kas harian & keputusan tim
10. **Audit modul keuangan** (bukan kode): temukan `koperasi.sesi_kas_kasir`, `koperasi.mutasi_kas_sesi` (MASUK/KELUAR, kategori, `kode_unik` idempoten), `akunting.kas_kecil` + `penggantian_kas_kecil` (impres ber-approval), `koperasi.anggaran_kas` (tanpa toko, tak terhubung), `abchiken.jurnal/jurnal_detail` (siap diposting: `sumber_tipe/sumber_id/idempotency_key/diposting/toko_id/salesperson_id`).
11. Rumus kas di `SesiKasUtil.laporanTutupKas`: `kasSeharusnya = modalawal + tunai - returTunai + kasMasuk - kasKeluar`; `totalDiharapkan = kasSeharusnya + nonTunai`. Verifikasi screenshot (297.500 − 9.000 = 288.500; + 119.500 = 408.000) **cocok**.
12. Laporan yang sudah menggabung: struk shift (X/tutup), `laporan_harian_outlet`, `laporan_setoran_harian_outlet`.
13. **Draf balasan WA** + **jawaban tim (8 poin)**: (1) kasir & supervisor boleh catat; (2) tanpa ambang/approval; (3) bukti wajib semua; (4) kas keluar kurangi kas seharusnya; (5) 14 kategori; (6) laporan harian per kasir & per outlet untuk spv & akuntan; (7) Kas Kecil tidak dipakai; (8) tablet sering offline.
14. **Perubahan kode 14 kategori** (`5985b36`, SVN **r124236**): array di `SesiKasUtil`, fallback JSP/JS, dan `_kategoriDefault` Flutter — semua sama. Verifikasi: `javac` exit 0; `dart analyze` *No issues found!*; label kategori lama tidak ada lagi di `src`/`web`/`lib`.
15. **Rilis v1.34.200+366** (`c63102d` version bump + `a13937a` doc): build 4m20s, 175.139.683 B, sha `5d498f1b…`, release id 505064192, unduhan HTTP 200 + SHA cocok.

---

## 3. Matriks klaim → bukti → cara verifikasi

| Klaim | Bukti | Verifikasi (salin di sesi lain) |
| :--- | :--- | :--- |
| 14 kategori dipakai backend | `SesiKasUtil.java` baris ~142 | `grep -n '"Sewa Kontrakan"' /opt/ais/src/ais/action/master/koperasi/helper/SesiKasUtil.java` |
| Web memakai daftar sama | `index.jsp`, `kas_kasir_native.js` | `grep -c "Sewa Kontrakan" web/WEB-INF/baru/modul/kantin/kas/index.jsp web/js/baru/kas_kasir_native.js` (masing-masing ≥1) |
| Flutter memakai daftar sama | `kasir_screen.dart` `_kategoriDefault` | `grep -n "'Sewa Kontrakan'" apps/ebisnis/lib/screens/kasir_screen.dart` |
| Kompilasi Java OK | `javac` exit 0 (hasil dibersihkan) | `javac -nowarn -source 8 -target 8 -encoding UTF-8 -cp "web/WEB-INF/lib/*:ant/jspc-lib/*" -d /tmp/chk src/.../SesiKasUtil.java` |
| Dart OK | `dart analyze` *No issues found!* | `cd apps/ebisnis && /opt/flutter/bin/dart analyze lib/screens/kasir_screen.dart` |
| APK 366 benar | aapt: `versionCode='366' versionName='1.34.200'`; sha `5d498f1b…` | `aapt dump badging dkb-1.34.200.apk | head -1`; `sha256sum` |
| Unduhan publik cocok | HTTP 200, 175.139.683 B, SHA sama | `curl -L -o /tmp/x.apk <release url> && sha256sum /tmp/x.apk` |
| Kas keluar belum dipakai | 0 baris mutasi | `psql -d dkb -Atc "select count(*) from koperasi.mutasi_kas_sesi"` |
| Rumus kas cocok dengan laporan | kode `laporanTutupKas` + skenario 297.500/9.000/119.500 | baca `SesiKasUtil.java` ~L698–880 |
| APK rilis 365 & 366 ada | GitHub release id 504905107 / 505064192 | `curl -sI <release asset url>` → 200/206 |

---

## 4. Yang berubah (file)

**SVN r124236**
- `src/ais/action/master/koperasi/helper/SesiKasUtil.java` — array 14 kategori.
- `web/WEB-INF/baru/modul/kantin/kas/index.jsp` — fallback kategori 14.
- `web/js/baru/kas_kasir_native.js` — fallback kategori 14.
- `docs/pos/ANALISIS-KAS-HARIAN-DKB.md` — dokumen analisis + bagian 9 keputusan tim.

**Git**
- `5985b36` — `apps/ebisnis/lib/screens/kasir_screen.dart` (14 kategori).
- `c63102d` — `apps/ebisnis/pubspec.yaml` (1.34.200+366).
- `a13937a` — `docs/pos/release-v1.34.200-build366-dkb.md`.
- (`a3f60c4` — Bluetooth: `MainActivity.kt`, `bluetooth_printer_service.dart`, `konfigurasi_screen.dart`.)

**Tidak saya sentuh** (tidak termasuk commit): `web/WEB-INF/new/_shared/ui/page.jsp`, `spmi_ptk_ami_workspace_body.jsp`, `_shared/ui/crud_page.jsp`, `web/js/baru/generic-crud.js` (ada modifikasi lain di WC, milik proses/sesi lain).

---

## 5. Status fitur

| Fitur | Status |
| :--- | :--- |
| 14 kategori kas keluar (server + web + Flutter) | **Selesai & terverifikasi** (belum di-deploy ke DKB) |
| APK v1.34.200+366 publik GitHub | **Selesai** (unduh & SHA terverifikasi) |
| Bukti foto wajib semua kas keluar | **Belum** — butuh kolom (`bukti_nama/tipe/ukuran/path`) + validasi server + unggah |
| Antrean offline (catat + foto di perangkat, kirim saat tersambung) | **Belum** — butuh queue lokal + upload + idempoten (`kode_unik` sudah ada) |
| Laporan harian per kasir & per outlet (spv & akuntan) | **Belum** — perlu perluasan `laporan_harian_outlet`/laporan baru + hak akses |
| Approval/ambang nominal | **Tidak diperlukan** sesuai keputusan (a) |
| Kas Kecil | **Tidak dipakai** — jangan dikembangkan untuk kebutuhan ini |
| Printer Bluetooth (RPP02N) | Kode diperbaiki, **belum diuji di perangkat nyata**; belum ada bukti koneksi berhasil |
| Server DKB diperbarui dengan r124236 | **Belum** — butuh `/opt/update_aplikasi.sh dkb` (satu context) |

---

## 6. Risiko / catatan penting

1. **APK UAT**: debug key. Rilis produksi butuh keystore pemilik.
2. **Belum ada uji perangkat nyata** untuk printer Bluetooth dan untuk alur kas keluar + foto (belum ada fitur foto).
3. **Backend belum ter-deploy**: web masih memakai daftar kategori lama sampai update context `dkb`.
4. **HEAD git bergerak** (`8694227`, kerja paralel mabda). Jangan menyimpulkan bahwa kode DKB tidak ada; cek ancestry `a13937a`.
5. **Jaringan pb**: netplan kembali ke gateway .41 metric 10; keluar masih OK. Jika .41 lagi gagal, konfigurasi .45 metric 100 tidak tersimpan — siapkan ulang bila perlu.
6. **Data DKB**: 0 mutasi kas keluar dan 1 sesi BUKA (id 6) — jangan dianggap produksi aktif untuk laporan harian.
7. **SVN**: commit dilakukan dengan path eksplisit karena ada modifikasi lain di WC yang bukan milik sesi ini.

---

## 7. Checklist audit untuk sesi lain

1. `cd /opt/ais && svn status` dan `svn log -q -r 124230:HEAD` → pastikan r124236 ada dan modifikasi lain terpisah.
2. `cd /opt/CodeBaseDesktopDanMobile && git log --oneline -12 && git log --oneline --grep='handover & audit'` (pastikan commit dokumen ada di history).
3. Bandingkan SHA APK: `sha256sum /tmp/dkb-1.34.200.apk` = `5d498f1b444a6dc33d59929288abe9e553349c4da408c77ed62cc2f2fde927f9`.
4. Cek versi APK: `aapt dump badging … | head -1` → `versionCode='366' versionName='1.34.200'`.
5. Cek kategori di ketiga lapisan (bagian 3).
6. Cek data: 0 mutasi; sesi id 6 BUKA modal 500.000.
7. Cek jaringan: `curl -s -o /dev/null -w '%{http_code}\n' https://github.com` dari pb dan dari VM ini.
8. Baca `docs/pos/ANALISIS-KAS-HARIAN-DKB.md` (bab 9 = keputusan tim) dan `docs/pos/release-v1.34.200-build366-dkb.md`.

---

## 8. Komunikasi & keputusan dengan tim DKB (grup WA)

| Tanggal | Isi | Hasil |
| :--- | :--- | :--- |
| 31-12 (pagi) | Draf WA rilis v1.34.199+365 (perbaikan printer Bluetooth + panduan menu closing shift/tarik data + akun uji `niken_semplak`/`hendar_semplak`) | Terkirim ke grup |
| 31-12 (siang) | Draf WA 8 pertanyaan (siapa mencatat, ambang approval, bukti, dampak ke kas, kategori, pelaporan, Kas Kecil, offline) | Dijawab tim: 1) a dan b; 2) a; 3) a; 4) a; 5) 14 kategori; 6) spv & akuntan, harian, per kasir & per outlet; 7) tidak; 8) ya |
| 31-12 (sore) | Draf WA pengumuman rilis v1.34.200+366 (14 kategori + tautan APK) | Terkirim ke grup |

Keputusan yang mengikat: tanpa ambang & tanpa approval; bukti wajib semua; kas keluar selalu mengurangi kas seharusnya; Kas Kecil tidak dipakai; tablet harus bisa offline. Rincian pada `docs/pos/ANALISIS-KAS-HARIAN-DKB.md` bab 9. Teks lengkap draf WA tersimpan di riwayat sesi Hermes (tidak di repo).

## 9. Tautan

- Release 366: https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.200-build366
- APK 366: https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.200-build366/dkb-1.34.200.apk
- Release 365: https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.199-build365
- Repo: https://github.com/Zishof/zishof-platform (branch `main`)
