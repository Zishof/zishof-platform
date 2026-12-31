# Rilis DKB v1.34.199 (build 365) — Android

Tanggal: 31 Desember 2026
Varian: `abchicken` / **dkb** (khusus **Android / APK** — tablet & HP kasir)
Server produksi: `https://dkb.ebisnis.id/dkb/`

## 1. Tautan unduhan

| Item | Tautan |
| :--- | :--- |
| APK Android | https://github.com/Zishof/zishof-platform/releases/download/dkb-v1.34.199-build365/dkb-1.34.199.apk |
| Halaman rilis | https://github.com/Zishof/zishof-platform/releases/tag/dkb-v1.34.199-build365 |

- Berkas: `dkb-1.34.199.apk` — 175.139.672 byte (±167,0 MB)
- SHA-256: `fd87e42d5de8818bc777da93f203555b2fdaee71e76b506af90d3af4f433082b`
- Ditandatangani debug key untuk UAT (`AIS_ALLOW_DEBUG_SIGNING=true`).
- Tag Git: `dkb-v1.34.199-build365` (commit `a3f60c4`).

## 2. Perbaikan utama: printer Bluetooth thermal (RPP02N) belum tersambung

Gejala (WA Kurnia, DR Semplak, 31-12-2026): printer **RPP02N** muncul & terpilih di
`Konfigurasi → Identitas Mesin` (Bluetooth Thermal Langsung, kertas 58 mm), tetapi
status masih "belum tersambung".

Akar masalah & perbaikan:

| Akar masalah | Perbaikan |
| :--- | :--- |
| Native mewajibkan izin `BLUETOOTH_CONNECT` **dan** `BLUETOOTH_SCAN`; aplikasi tidak pernah memindai perangkat baru, jadi penolakan izin "cari perangkat di sekitar" memblokir semua percetakan | Izin yang diminta kini hanya `BLUETOOTH_CONNECT` |
| Hanya dua jalur sambung (UUID SPP aman & tanpa enkripsi). Printer 58 mm murah seperti RPP02N kerap tanpa SDP record SPP → `read failed, socket might closed` | `sambungPrinter()` mencoba SPP aman → SPP tanpa enkripsi → **kanal RFCOMM 1..3** via refleksi `createRfcommSocket(int)` |
| `connect()` tanpa batas waktu bisa menggantung ±12 detik | `cobaSambung()` memasang pengawas yang menutup soket saat batas tercapai |
| Soket ditutup terlalu cepat → baris terakhir struk terpotong | Chunk 512 B + jeda 25 ms + tunggu 650 ms sebelum soket ditutup |
| Printer belum di-pair / error mentah PlatformException | Cek `bondState` sebelum cetak; method native baru `isBonded`, `pairDevice`, `testConnection`; `pesanGagalSambung()` → kalimat + tips tindakan |
| Tidak ada tombol uji di aplikasi | Tombol **Pasang Printer** dan **Tes Koneksi Printer** di Konfigurasi → Identitas Mesin; dialog bantuan 4 langkah saat gagal |

Berkas tersentuh:
`android/app/src/main/kotlin/id/zishof/ebisnis/MainActivity.kt`,
`lib/services/bluetooth_printer_service.dart`, `lib/screens/konfigurasi_screen.dart`.

### Langkah uji di tablet
1. Nyalakan printer (lampu hijau), pastikan kertas 58 mm terpasang.
2. Aplikasi → **Konfigurasi → Identitas Mesin** → Metode: *Bluetooth Thermal Langsung*, kertas *58 mm*.
3. Pilih **RPP02N** pada daftar perangkat → ketuk **Pasang Printer** (PIN 0000 / 1234 bila diminta).
4. Ketuk **Tes Koneksi Printer** → harus muncul "Printer tersambung dan siap mencetak struk".
5. Ketuk **Tes Cetak Struk**.
6. Bila masih gagal: matikan Bluetooth HP/tablet lain yang mungkin tersambung ke printer yang sama, dekatkan printer, lalu ulangi langkah 3–5.

## 3. Ikut terbawa di versi ini (rilis sebelumnya)

- Sesi otomatis terkunci setelah 6 jam tidak dipakai; riwayat akun di layar Masuk.
- Tampilan kasir ringkas (tombol *Ringkas* & *Mode*); nominal pembayaran ber-pemisah ribuan.
- Struk: alamat toko otomatis di kop, logo struk per tablet, pemisah ribuan tidak terpotong.
- Riwayat Transaksi 1-klik; Tutup Paksa Sesi Kas oleh Supervisor; sinkronisasi katalog tanpa `json_extract`.
- Cetak Laporan Shift & Tutup Kas ESC/POS ringkas; sakelar per-toko struk tanpa logo/barcode; auto-fallback Direct3D 11 WARP; Fast Connect failover multi-ISP.

## 4. Panduan menu untuk uji coba shift

| Kebutuhan | Tablet (aplikasi DKB) | Web `dkb.ebisnis.id/dkb` |
| :--- | :--- | :--- |
| Closing shift / tutup kas | Layar **Kasir** → menu ⋮ → **Tutup Kas** (saat kas terbuka) atau **Buka Kas** (saat tertutup); riwayat & cetak ulang lewat **Riwayat Kas** | **Kasir/POS** → tombol **Tutup Kas** pada chip status kas; laporan tutup kas bisa dicetak |
| Tarik data / sinkronisasi | Layar **Kasir** → menu ⋮ → **Sync** (jumlah tertunda tampil di label) dan **Muat Ulang** | **Kasir/POS** → kartu **Status Sinkronisasi** → **Sinkronkan Sekarang**; riwayat lengkap di tab **Sinkronisasi POS** |

Akun uji (database `dkb`, toko **DR Semplak** id 84, role `kasir_toko`):
`niken_semplak` (Niken) dan `hendar_semplak` (Hendar) — keduanya aktif, bukan supervisor.
