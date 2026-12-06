## POS Desktop Al-Bahjah, An-Nahl & eBisnis v1.34.143 (build 306)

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
5. **Stabilitas Database Lokal & Bulk Entry Faktur Kulakan (Windows SQLite FFI)**:
   - Mencegah kerusakan pegangan koneksi lintas-engine (SQLITE_MISUSE / code 21 pada BEGIN IMMEDIATE), mengisolasi koneksi snapshot VACUUM INTO, serta memulihkan koneksi FFI otomatis tanpa kehilangan data saat Posting Bulk Entry Faktur puluhan baris.
