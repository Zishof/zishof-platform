## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v1.34.158 (build 323)

### Pembaruan & Perbaikan Utama
1. **Cetak Struk, Laporan Tutup Kas & Rekap Item via Bluetooth Thermal Langsung dari Tablet Android**:
   - Menambahkan dukungan native **Bluetooth Thermal ESC/POS (RFCOMM SPP 58mm & 80mm)** langsung di dalam aplikasi Tablet/HP Android tanpa plugin atau aplikasi perantara, mencakup **Cetak Struk**, **Cetak Tiket Dapur**, **Faktur Retur**, **Laporan Tutup Kas**, dan **Rekap Penjualan Item Harian**.
   - Menambahkan kartu **Printer Struk & Laci Kasir (Bluetooth / Tablet)** pada *Konfigurasi -> Identitas Mesin* lengkap dengan pemilih perangkat *paired*, ukuran kertas, buka laci otomatis, tombol **Tes Cetak Struk**, serta dialog pilih cepat Bluetooth saat menekan *Cetak Struk*.
2. **Penyaring Hierarkis Cabang / Unit (Cirebon 1) & Banin / Banat (Perempuan) pada Pelanggan & Saldo Voucher**:
   - Menambahkan filter **Cabang / Unit**, filter **Banin / Banat (Perempuan)**, serta tombol pintas **Pejuang Banat Cirebon 1** pada *Pelanggan -> Saldo Voucher*, *Data Member*, dan *Template Topup Voucher* sehingga perhitungan total **Saldo Voucher Pejuang** murni menghitung Pejuang Banat di Cirebon 1 (termasuk yang tergabung pada divisi turunan di bawah Cabang Cirebon 1).
3. **Isolasi Sidebar Varian POS & Paritas Penuh Desktop + Android**:
   - Menyembunyikan grup menu lintas-produk (*Apotik & Farmasi*, *MitraInap*, *Inventory & Sales*) dari binary POS Al-Bahjah & An-Nahl serta menyeragamkan nomor versi .exe dan .apk pada kanal auto-update terisolasi (lbahjah-v* dan 
ahl-v*).

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
| **Al-Bahjah POS** | Windows Desktop (.exe) | `Al-Bahjah-POS-Setup-1.34.158.exe` | 86.40 MB | `3ca3f648c903fa39ed2caeaa67341fa440914a13d70c2075fe73f79756f3265d` |
| **Al-Bahjah POS** | Android Tablet/HP (.apk) | `Al-Bahjah-POS-1.34.158.apk` | 194.83 MB | `e9195916971e20da67180c8b09a617e9673811ce1d5e5d88273f06b80b499bbf` |
| **TokoQu Al-Bahjah An Nahl** | Windows Desktop (.exe) | `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.158.exe` | 86.55 MB | `663d8780b93cba514084fc8f27947feccfe05213136344ac3100d3d799f929a0` |
| **TokoQu Al-Bahjah An Nahl** | Android Tablet/HP (.apk) | `TokoQu-Al-Bahjah-An-Nahl-1.34.158.apk` | 194.82 MB | `b56a26900b7b43873f4f07642a085ef2c011a53d90abd2479123429c81261d53` |