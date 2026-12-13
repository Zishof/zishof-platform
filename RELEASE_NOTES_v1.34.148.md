## POS Desktop Al-Bahjah, An-Nahl & eBisnis v1.34.148 (build 311)

### Pembaruan & Perbaikan Utama
1. **Kulakan & Perlindungan HPP Saat Ada Diskon Supplier (TokoQu Al-Bahjah An Nahl & Seluruh Varian)**:
   - Menambahkan input **Diskon Baris (Rp)** langsung pada *Entri Faktur* agar nominal total faktur selalu sama persis dengan struk fisik supplier tanpa harus memalsukan harga beli dasar.
   - Menambahkan pilihan **Penyesuaian HPP / Harga Beli Master**:
     - **Rata-rata Tertimbang Stok Lama + Baru (Default Â· Anti-Rugi)**: Menghitung HPP proporsional antara sisa stok lama dan stok baru berdiskon.
     - **Pertahankan HPP Normal / Tanpa Diskon**: Diskon dicatat mengurangi nilai faktur sesuai struk, namun HPP Master barang tetap memakai harga normal sebelum diskon.
     - **Ikuti Harga Beli Netto Faktur Terakhir**.
   - Dilengkapi kotak simulasi HPP langsung di layar serta jaminan **Harga Jual tidak pernah turun otomatis**.
2. **Kasir & Riwayat Penjualan (Auto-Reset & Koreksi Pembayaran)**:
   - Seusai pembayaran selesai, Kasir otomatis mengembalikan pelanggan ke **Umum** dan metode pembayaran ke **Tunai**.
   - Supervisor kini dapat membuka kunci metode pembayaran dan menekan **Setel Umum** / **Ganti Member** pada *Edit Transaksi* (misal mengoreksi *Kasbon Divisi* menjadi *Tunai*).
3. **Tambah Produk Cepat di Input Faktur & Pembersihan Draf Kulakan Lama**:
   - Tombol **+ Tambah Produk**, tautan cepat di bawah kolom cari, serta pilihan langsung **+ Tambah Produk Baru "..."** di dalam dropdown pencarian pada *Entri Faktur*, *Bulk Entry Faktur*, dan *Penerimaan BAST*, sehingga produk yang belum tersedia dapat langsung dibuat dan dimasukkan ke faktur tanpa pindah menu (< 1 detik).
   - Pembersihan draf lokal usang bernilai Rp 0 yang sudah tercatat di server.
4. **Sinkronisasi Multi-Toko (Pusat & Cabang)**:
   - Pemilih toko di bilah atas menyinkronkan penuh Dashboard, Produk, Kulakan, dan Laporan sesuai toko aktif, serta mereset sesi toko saat keluar akun.
5. **Stabilitas Database Lokal, Auto-Save Draft & Pembaruan 1-Klik (Windows Desktop)**:
   - **Auto-Save Draft Otomatis & Export Draft ke Excel** pada *Bulk Entry Faktur Kulakan*: setiap ketikan baris tersimpan otomatis ke perangkat (di luar SQLite) sehingga draf tidak pernah hilang walau aplikasi ditutup, laptop restart, atau selesai update, dilengkapi tombol **Export Draft ke Excel** dan **Salin Draft**.
   - **Jalur Cadangan Langsung ke Server (Direct-to-Server Fallback)** & pemulihan koneksi SQLite FFI (SQLITE_MISUSE / code 21 pada BEGIN IMMEDIATE), sehingga penyimpanan faktur maupun master tetap sukses ke server tanpa terblokir kendala database lokal.
   - **Perbarui Otomatis 1-Klik dari Dalam Aplikasi**: aplikasi mengenali rilis pos-desktop-v* sesuai varian secara *fail-closed*, memverifikasi SHA-256, memasang pembaruan secara senyap, dan membuka kembali POS otomatis.
6. **Pemulihan Draf Faktur Kulakan Lokal & Penyempurnaan Popup Asal Angka Laporan**:
   - Faktur kulakan lokal yang tertahan validasi server kini menampilkan **alasan penolakan secara spesifik**, **seluruh rincian item draf lokal**, serta tombol **Buka & Perbaiki di Bulk Entry** (tanpa ketik ulang) dan **Hapus Draf Lokal**.
   - Validasi pra-posting pada *Bulk Entry* mencegah perubahan Harga Jual di bawah HPP unit serta menjaga nilai Diskon Baris pada barang multi-qty tidak bergeser ke Harga Jual.
   - Popup **Asal Angka** laporan menampilkan **scrollbar horizontal** penuh agar kolom Qty, Harga, dan Total Produk selalu terlihat utuh serta menyembunyikan tombol *Buka Voucher Jurnal* pada laporan non-akuntansi.
7. **Multi-Select Ceklis Divisi / Satuan Kerja & Kategori / Tipe Member pada Template Topup Voucher**:
   - Pemilih **Satuan Kerja / Divisi / Unit** dan **Filter Kategori / Tipe Member** pada *Pelanggan -> Topup -> Template Excel* kini mendukung **kotak ceklis di sebelah kanan (multi-select)** lengkap dengan pencarian cepat, tombol *Ceklis Semua* / *Reset ke Semua*, penggabungan entri duplikat otomatis, serta kolom tambahan TIPE_MEMBER di berkas Excel.
8. **Tampilan Sisa Stok & Barcode Item di Transaksi Kasir + Isolasi Penuh Master Produk Multi-Toko**:
   - **Khusus Tampilan Transaksi Kasir**: Setiap item pada keranjang transaksi kini menampilkan **Sisa Stok** (terhitung *live* saat qty bertambah/berkurang beserta satuan dan indikator warna stok) tepat di sebelah nama item serta **Barcode / SKU** di bawahnya, tanpa ditampilkan pada *Layar Pelanggan* maupun struk cetak.
   - **Isolasi Cache Master Produk Multi-Toko (Pusat & Cabang)**: Mempartisi produk_cache SQLite lokal per 	oko_id (beserta migrasi otomatis database lokal) serta mengunci batasan cakupan toko pada server sehingga perpindahan antara *Toko Al-Bahjah Cirebon* dan *TokoQu Al-Bahjah Pancalang* selalu menampilkan master produk cabang yang dipilih secara murni tanpa tercampur produk toko lain, sekaligus merapikan chip kategori ganda (BUCKET).
9. **Input Barcode Manual Saat Buat Produk Baru di Input Faktur / Bulk Entry & Navigasi Kategori Data Produk**:
   - **Input Barcode Manual Produk Baru di Kulakan**: Saat membuat master produk baru langsung di *Bulk Entry Faktur* maupun *Entri Faktur*, pengisian/scan barcode asli produk di kolom *Kode / Barcode* tidak lagi tertimpa kode otomatis PRD-xxxxxx, tidak terhapus saat menekan Enter di kolom Nama, tidak berubah menjadi Produk #-... ketika memulihkan draf lokal, serta otomatis menyimpan barcode langsung ke *Master Produk* lengkap dengan deteksi dini apabila barcode sudah terdaftar pada produk lain di toko yang sama.
   - **Geser & Pilih Cepat Kategori di Data Produk**: Bar kategori pada *Produk -> Data Produk* dan *Kasir* kini mendukung geser memakai *mouse wheel*, *drag mouse*, tombol panah kiri/kanan (< / >), serta tombol pencarian cepat **Kategori: Semua (N)** untuk memilih seluruh kategori dari A sampai Z.
