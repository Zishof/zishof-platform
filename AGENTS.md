# ATURAN INTI FLUTTER POS & MOBILE (`CodeBaseDesktopDanMobile`)

Aturan umum ekosistem, paritas 3-arsitektur (`ZKoss <-> New UI <-> esuite.id`), serta kontrak backend Java POS/Koperasi mengacu tunggal ke `C:\opt\AIS\ais\src\main\docs\AGENTS.md` (dilarang diduplikasi ke file ini).
- **DISIPLIN HEMAT TOKEN & ANTI-REDUNDANSI (BATAS KERAS `<= 5 KB` / `<= 60 BARIS`)**: Hanya tulis invarian arsitektur yang **100% unik bagi klien Flutter/SQLite** dan menjadi pokok bahasan permanen. Dilarang menulis catatan tiket/kasus satu kali, narasi panjang, atau mengulang aturan yang sudah ada. Jika menambah aturan, gabungkan/padatkan ke poin yang sejenis.

## 1. Arsitektur Local-First Mutlak (Release Gate — `docs/pos/ATURAN-WAJIB-LOCAL-FIRST.md`)
- **Baca**: Tampilkan cache/SQLite lokal lebih dulu per halaman (dilarang membentuk snapshot penuh di UI thread), lalu segarkan server di latar. Pada `MasterOffline.daftarDenganCache`/`objekDenganCache`, gagal simpan cache lokal dilarang membuang data server yang sudah diterima.
- **Tulis Queueable**: Transaksi SQLite lokal + outbox idempoten **sebelum** jaringan (tahan restart, auto-retry, status Pending/Gagal jelas, foto/lampiran dari file lokal + antrean unggah, dilarang kirim ID lokal negatif ke payload server, faktur kulakan berpenanda `"Menunggu Terkirim"`). Dilarang `ApiClient.aksi(...)` mutasi langsung tanpa klasifikasi tertulis.
- **Online-Only (Integritas)**: Auth/PIN/biometrik, cek saldo, approval, posting/closing jurnal, pembatalan irreversible, dan impor massal wajib konfirmasi server (dilarang sukses lokal palsu; jelaskan syarat koneksi). Wajib ada tes kontrak local-first sebelum rilis.

## 2. Migrasi SQLite Idempoten (`CoreDb`) & Penanganan Error UI
- **Dilarang `ALTER TABLE ... ADD COLUMN` telanjang**: Wajib `_tambahKolomJikaBelumAda` (cek `PRAGMA table_info` case-insensitive + abaikan `duplicate column name`), dan daftarkan kolom tabel inti (`produk_cache`, `anggota_cache`, `transaksi_pending`) di `_buatSkema`, `_upgradeSkema`, **serta** `_pastikanKolomSkemaIntiTersedia` (*self-healing*).
- **Error UI**: Seluruh error layar wajib via `AppErrorPanel` (`AppErrorInfo.dari(...)`), dilarang mencetak `$e` mentah.

## 3. Anti-Overflow Frame, UX Kasir Desktop/Mobile & Keamanan OTA
- **0 Horizontal Overflow**: Dilarang `Text`/badge dinamis langsung di `Row` tanpa `Expanded`/`Flexible`; deretan filter/chip/`> 2` tombol wajib `Wrap` atau `LayoutBuilder` (`constraints.maxWidth`) + Dartdoc pada widget/layar baru.
- **UX Kasir & OTA**: Sinkronkan tab Kasir saat `"Muat ke Keranjang"`, pertahankan scrollbar permanen desktop, bungkus tab tidak aktif `IndexedStack` dengan `ExcludeFocus`, cache cakupan member/voucher offline per `idTokoTerpilih`, dan wajibkan verifikasi SHA-256 *fail-closed* pada auto-update `.exe`/`.apk`.

## 4. Simetri Klien Impor DBF (`dbf_parser.dart` & `tab_impor_dbf.dart`)
- Wajib simetris 1:1 dengan `SalesInventoryDbfImportTenant` + lulus `test/dbf_parser_legacy_parity_test.dart`: kirim `baris_ke` 1-based, `HARGAJUAL2 <= 0 -> null` (bukan `0`), serta pecah `Tran_Hut`/`Tran_Piut`/`PIUTSEMEN` menjadi gelombang positif (`hutang_legacy`/`piutang_legacy`), gelombang negatif (`pembayaran_*_legacy`), lalu langkah akhir `saldo_stok`.

## 5. Build Installer Windows (`*.exe`) Tanpa PC Windows
- Flutter **tidak** bisa cross-compile Windows dari Linux/Docker (butuh MSVC); jalur resmi adalah runner GitHub Actions `windows-2022` lewat `.github/workflows/build-windows-variant.yml` (`workflow_dispatch`, pilih `variant`/`version`). Prosedur lengkap, perintah `gh`/REST, prasyarat PAT ber-scope `workflow`, dan checklist verifikasi: `docs/pos/BUILD-EXE-CI.md`.
