<# :
@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS DESKTOP - AUTOMATED BUILD ^& GITHUB RELEASE PUBLISHER
echo   Varian Default: albahjah, nahl (TokoQu An-Nahl), ebisnis
echo ============================================================================
set "AIS_BUILD_ARGS=%*"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = Get-Content -LiteralPath '%~f0' -Raw; $sb = [ScriptBlock]::Create($raw); if ([string]::IsNullOrWhiteSpace($env:AIS_BUILD_ARGS)) { & $sb } else { Invoke-Expression ('& $sb ' + $env:AIS_BUILD_ARGS) }"
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Proses build/publish berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SUKSES] Build ^& Publish GitHub selesai! Draf WA lengkap tersimpan di .tmp-wa-reply.txt ^(dan disalin ke Clipboard^).
exit /b 0
#>

param(
    [string[]]$Hanya = @('albahjah', 'nahl', 'ebisnis'),
    [switch]$AllowUnsigned,
    [switch]$RequireSigned,
    [switch]$ForceRebuild,
    [switch]$SkipTests,
    [switch]$SkipPush,
    [string]$Repo = 'Zishof/zishof-platform'
)

$ErrorActionPreference = 'Stop'

# Helper aman untuk memanggil executable native (git, gh, flutter) di Windows PowerShell 5.1
# agar output stderr biasa (seperti progress git push atau "release not found" pada gh release view)
# TIDAK memicu NativeCommandError palsu saat $ErrorActionPreference = 'Stop'.
function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$Command,
        [string]$ErrorMessage = 'Perintah eksternal gagal dijalankan.',
        [switch]$AllowNonZeroExit
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Command
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ((-not $AllowNonZeroExit) -and ($code -ne 0)) {
        throw "$ErrorMessage (exit code: $code)"
    }
    return $code
}

$repoRoot = (Get-Location).Path
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'))) {
    $repoRoot = 'C:\opt\CodeBaseDesktopDanMobile'
}
Set-Location -LiteralPath $repoRoot

$flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
$flutterExe = if ($flutterCmd) { $flutterCmd.Source }
              elseif (Test-Path 'C:\opt\flutter\bin\flutter.bat') { 'C:\opt\flutter\bin\flutter.bat' }
              else { throw 'Flutter CLI tidak ditemukan di PATH maupun C:\opt\flutter\bin\flutter.bat.' }

$ghCmd = Get-Command gh -ErrorAction SilentlyContinue
$ghExe = if ($ghCmd) { $ghCmd.Source }
         elseif (Test-Path 'C:\Program Files\GitHub CLI\gh.exe') { 'C:\Program Files\GitHub CLI\gh.exe' }
         elseif (Test-Path "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe") { "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe" }
         else { throw 'GitHub CLI (gh.exe) tidak ditemukan. Pastikan GitHub CLI sudah terpasang dan login (gh auth status).' }

$varianList = @($Hanya | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
if ($varianList.Count -eq 0) {
    $varianList = @('albahjah', 'nahl', 'ebisnis')
}
$daftarVarian = $varianList -join ','

$izinkanUnsigned = $AllowUnsigned.IsPresent -or ((-not $RequireSigned.IsPresent) -and [string]::IsNullOrWhiteSpace($env:AIS_WINDOWS_SIGNING_THUMBPRINT))

$pubspecPath = Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'
$verMatch = Select-String -Path $pubspecPath -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)'
if (-not $verMatch) {
    throw "Format version x.y.z+build tidak ditemukan di $pubspecPath"
}
$versi = $verMatch.Matches[0].Groups[1].Value
$buildNo = $verMatch.Matches[0].Groups[2].Value
$tag = "pos-desktop-v$versi-build$buildNo"
$title = "POS Desktop Al-Bahjah, An-Nahl & eBisnis v$versi (build $buildNo)"

Write-Host ">> Repo Root : $repoRoot" -ForegroundColor Cyan
Write-Host ">> Versi     : $versi (build $buildNo)" -ForegroundColor Cyan
Write-Host ">> Varian    : $daftarVarian" -ForegroundColor Cyan
Write-Host ">> Signing   : $(if ($izinkanUnsigned) { 'Unsigned / UAT Diizinkan' } else { 'Wajib Authenticode Produksi' })" -ForegroundColor Cyan
Write-Host ">> Release   : $tag" -ForegroundColor Cyan

# Peta nama file Setup .exe per varian untuk deteksi reuse artefak cerdas
$petaSetup = @{
    'ebisnis'         = "eBisnis-Setup-$versi.exe"
    'albahjah'        = "Al-Bahjah-POS-Setup-$versi.exe"
    'nahl'            = "TokoQu-Al-Bahjah-An-Nahl-Setup-$versi.exe"
    'inventory-sales' = "eBisnis-Inventory-Sales-Setup-$versi.exe"
    'abchicken'       = "AB-Chicken-Setup-$versi.exe"
    'apotik'          = "eBisnis-POS-Apotik-Setup-$versi.exe"
    'emedik'          = "eBisnis-POS-eMedik-Setup-$versi.exe"
    'petra'           = "eKantin-Petra-Setup-$versi.exe"
}

$artifactDir = Join-Path $repoRoot "apps\ebisnis\release-artifacts\semua-varian\$versi"
$perluBuildWindows = $true

if ((-not $ForceRebuild.IsPresent) -and (Test-Path -LiteralPath $artifactDir)) {
    $semuaExeAda = $true
    $waktuExeTertua = [DateTime]::MaxValue
    foreach ($vk in $varianList) {
        if ($petaSetup.ContainsKey($vk)) {
            $jalurExe = Join-Path $artifactDir $petaSetup[$vk]
            if (-not (Test-Path -LiteralPath $jalurExe)) {
                $semuaExeAda = $false
                break
            }
            $infoExe = Get-Item -LiteralPath $jalurExe
            if ($infoExe.Length -lt 10MB) {
                $semuaExeAda = $false
                break
            }
            if ($infoExe.LastWriteTimeUtc -lt $waktuExeTertua) {
                $waktuExeTertua = $infoExe.LastWriteTimeUtc
            }
        }
    }
    if ($semuaExeAda) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $dirtySrc = @(& git status --porcelain -- 'apps/ebisnis/lib' 'apps/ebisnis/pubspec.yaml' 'apps/ebisnis/installer' 'packages')
            $lastSrcEpochRaw = (& git log -1 --format=%ct -- 'apps/ebisnis/lib' 'apps/ebisnis/pubspec.yaml' 'apps/ebisnis/installer' 'packages' 2>$null)
        } finally {
            $ErrorActionPreference = $prevEap
        }
        $lastSrcUtc = [DateTime]::MinValue
        if ($lastSrcEpochRaw -match '^\d+$') {
            $lastSrcUtc = [DateTimeOffset]::FromUnixTimeSeconds([long]$lastSrcEpochRaw).UtcDateTime
        }
        if (($dirtySrc.Count -eq 0) -and ($lastSrcUtc -le $waktuExeTertua)) {
            $perluBuildWindows = $false
        }
    }
}

# 1. Jalankan unit & contract test sebelum kompilasi Windows
if (-not $SkipTests -and $perluBuildWindows) {
    Write-Host "`n[1/5] Menjalankan kontrak & regresi Flutter test..." -ForegroundColor Yellow
    Push-Location (Join-Path $repoRoot 'apps\ebisnis')
    try {
        Invoke-NativeCommand -ErrorMessage 'Flutter test gagal! Perbaiki kegagalan tes sebelum rilis.' -Command {
            & $flutterExe test `
                test/master_offline_kontrak_test.dart `
                test/dropdown_referensi_lokal_test.dart `
                test/toko_id_payload_test.dart `
                test/toko_terpilih_profil_test.dart `
                test/pengaturan_koreksi_transaksi_test.dart `
                test/kulakan_bulk_entry_total_hpp_test.dart `
                test/albahjah_kulakan_dan_multitoko_test.dart `
                test/template_voucher_multiselect_test.dart `
                test/kasir_stok_barcode_dan_isolasi_toko_test.dart
        } | Out-Null
    } finally {
        Pop-Location
    }
} elseif (-not $perluBuildWindows) {
    Write-Host "`n[1/5] Melewati ulang Flutter test (artefak v$versi sudah teruji & mutakhir)." -ForegroundColor DarkGray
}

# 2. Build Installer Windows (.exe) via build_semua_varian.ps1 (atau pakai artefak mutakhir)
if ($perluBuildWindows) {
    Write-Host "`n[2/5] Mem-build installer Windows ($daftarVarian)..." -ForegroundColor Yellow
    $buildScript = Join-Path $repoRoot 'apps\ebisnis\tool\build_semua_varian.ps1'
    $buildArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $buildScript, '-SkipAndroid', '-Hanya', $daftarVarian)
    if ($izinkanUnsigned) { $buildArgs += '-IzinkanUnsignedWindows' }

    Invoke-NativeCommand -ErrorMessage 'Build installer Windows gagal.' -Command {
        & powershell @buildArgs
    } | Out-Null
} else {
    Write-Host "`n[2/5] Installer Windows v$versi ($daftarVarian) sudah tersedia & mutakhir di:" -ForegroundColor Green
    Write-Host "      $artifactDir" -ForegroundColor Green
    Write-Host "      (Gunakan parameter -ForceRebuild bila ingin memaksa kompilasi ulang)." -ForegroundColor DarkGray
}

$exeFiles = @(Get-ChildItem -LiteralPath $artifactDir -Filter '*.exe' -File)
$shaFiles = @(Get-ChildItem -LiteralPath $artifactDir -Filter '*.sha256.txt' -File)
if ($exeFiles.Count -eq 0) {
    throw "Tidak ada installer .exe yang ditemukan di $artifactDir"
}

# 3. Buat berkas Release Notes otomatis
Write-Host "`n[3/5] Menyiapkan catatan rilis..." -ForegroundColor Yellow
$notesRelPath = "RELEASE_NOTES_v$versi.md"
$notesPath = Join-Path $repoRoot $notesRelPath
$notesContent = @"
## $title

### Pembaruan & Perbaikan Utama
1. **Kulakan & Perlindungan HPP Saat Ada Diskon Supplier (TokoQu Al-Bahjah An Nahl & Seluruh Varian)**:
   - Menambahkan input **Diskon Baris (Rp)** langsung pada *Entri Faktur* agar nominal total faktur selalu sama persis dengan struk fisik supplier tanpa harus memalsukan harga beli dasar.
   - Menambahkan pilihan **Penyesuaian HPP / Harga Beli Master**:
     - **Rata-rata Tertimbang Stok Lama + Baru (Default · Anti-Rugi)**: Menghitung HPP proporsional antara sisa stok lama dan stok baru berdiskon.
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
   - **Jalur Cadangan Langsung ke Server (`Direct-to-Server Fallback`)** & pemulihan koneksi SQLite FFI (`SQLITE_MISUSE / code 21` pada `BEGIN IMMEDIATE`), sehingga penyimpanan faktur maupun master tetap sukses ke server tanpa terblokir kendala database lokal.
   - **Perbarui Otomatis 1-Klik dari Dalam Aplikasi**: aplikasi mengenali rilis `pos-desktop-v*` sesuai varian secara *fail-closed*, memverifikasi SHA-256, memasang pembaruan secara senyap, dan membuka kembali POS otomatis.
6. **Pemulihan Draf Faktur Kulakan Lokal & Penyempurnaan Popup Asal Angka Laporan**:
   - Faktur kulakan lokal yang tertahan validasi server kini menampilkan **alasan penolakan secara spesifik**, **seluruh rincian item draf lokal**, serta tombol **Buka & Perbaiki di Bulk Entry** (tanpa ketik ulang) dan **Hapus Draf Lokal**.
   - Validasi pra-posting pada *Bulk Entry* mencegah perubahan `Harga Jual` di bawah `HPP unit` serta menjaga nilai `Diskon Baris` pada barang multi-qty tidak bergeser ke `Harga Jual`.
   - Popup **Asal Angka** laporan menampilkan **scrollbar horizontal** penuh agar kolom `Qty`, `Harga`, dan `Total Produk` selalu terlihat utuh serta menyembunyikan tombol *Buka Voucher Jurnal* pada laporan non-akuntansi.
7. **Multi-Select Ceklis Divisi / Satuan Kerja & Kategori / Tipe Member pada Template Topup Voucher**:
   - Pemilih **Satuan Kerja / Divisi / Unit** dan **Filter Kategori / Tipe Member** pada *Pelanggan -> Topup -> Template Excel* kini mendukung **kotak ceklis di sebelah kanan (multi-select)** lengkap dengan pencarian cepat, tombol *Ceklis Semua* / *Reset ke Semua*, penggabungan entri duplikat otomatis, serta kolom tambahan `TIPE_MEMBER` di berkas Excel.
8. **Tampilan Sisa Stok & Barcode Item di Transaksi Kasir + Isolasi Penuh Master Produk Multi-Toko**:
   - **Khusus Tampilan Transaksi Kasir**: Setiap item pada keranjang transaksi kini menampilkan **Sisa Stok** (terhitung *live* saat qty bertambah/berkurang beserta satuan dan indikator warna stok) tepat di sebelah nama item serta **Barcode / SKU** di bawahnya, tanpa ditampilkan pada *Layar Pelanggan* maupun struk cetak.
   - **Isolasi Cache Master Produk Multi-Toko (Pusat & Cabang)**: Mempartisi `produk_cache` SQLite lokal per `toko_id` (beserta migrasi otomatis database lokal) serta mengunci batasan cakupan toko pada server sehingga perpindahan antara *Toko Al-Bahjah Cirebon* dan *TokoQu Al-Bahjah Pancalang* selalu menampilkan master produk cabang yang dipilih secara murni tanpa tercampur produk toko lain, sekaligus merapikan chip kategori ganda (`BUCKET`).
9. **Input Barcode Manual Saat Buat Produk Baru di Input Faktur / Bulk Entry & Navigasi Kategori Data Produk**:
   - **Input Barcode Manual Produk Baru di Kulakan**: Saat membuat master produk baru langsung di *Bulk Entry Faktur* maupun *Entri Faktur*, pengisian/scan barcode asli produk di kolom *Kode / Barcode* tidak lagi tertimpa kode otomatis `PRD-xxxxxx`, tidak terhapus saat menekan Enter di kolom Nama, tidak berubah menjadi `Produk #-...` ketika memulihkan draf lokal, serta otomatis menyimpan barcode langsung ke *Master Produk* lengkap dengan deteksi dini apabila barcode sudah terdaftar pada produk lain di toko yang sama.
   - **Geser & Pilih Cepat Kategori di Data Produk**: Bar kategori pada *Produk -> Data Produk* dan *Kasir* kini mendukung geser memakai *mouse wheel*, *drag mouse*, tombol panah kiri/kanan (`<` / `>`), serta tombol pencarian cepat **Kategori: Semua (N)** untuk memilih seluruh kategori dari A sampai Z.
"@
Set-Content -LiteralPath $notesPath -Value $notesContent -Encoding UTF8

# 4. Commit & Push ke GitHub
if (-not $SkipPush) {
    Write-Host "`n[4/5] Menyinkronkan commit ke GitHub..." -ForegroundColor Yellow
    Invoke-NativeCommand -ErrorMessage 'git add gagal.' -Command {
        & git -c core.safecrlf=false add -- 'apps' 'packages' 'build.bat' $notesRelPath
    } | Out-Null

    $diffExit = Invoke-NativeCommand -AllowNonZeroExit -Command {
        & git diff --cached --quiet
    }
    if ($diffExit -eq 1) {
        Invoke-NativeCommand -ErrorMessage 'git commit gagal.' -Command {
            & git commit -m "release(pos-desktop): v$versi+$buildNo input barcode manual produk baru faktur & navigasi kategori produk"
        } | Out-Null
    } elseif ($diffExit -ne 0) {
        throw "Pemeriksaan git diff --cached gagal (exit code: $diffExit)."
    } else {
        Write-Host "Tidak ada perubahan kode baru untuk di-commit (working tree bersih)." -ForegroundColor DarkGray
    }

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $branch = (& git branch --show-current).Trim()
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ([string]::IsNullOrEmpty($branch)) { throw "Branch Git aktif tidak terdeteksi." }

    $pushExit = Invoke-NativeCommand -AllowNonZeroExit -Command {
        & git push origin $branch
    }
    if ($pushExit -ne 0) {
        Write-Host "Push langsung ditolak remote; menjalankan git pull --rebase --autostash..." -ForegroundColor Yellow
        Invoke-NativeCommand -ErrorMessage 'git pull --rebase gagal.' -Command {
            & git pull --rebase --autostash origin $branch
        } | Out-Null
        Invoke-NativeCommand -ErrorMessage "git push ke origin/$branch gagal." -Command {
            & git push origin $branch
        } | Out-Null
    }

    # 5. Buat / Perbarui GitHub Release & Unggah Aset .exe + .sha256.txt
    Write-Host "`n[5/5] Mengunggah $($exeFiles.Count) installer ke GitHub Release ($Repo -> $tag)..." -ForegroundColor Yellow
    $uploadPaths = @($exeFiles.FullName) + @($shaFiles.FullName)

    # Cek keberadaan release secara aman tanpa memicu NativeCommandError PowerShell 5.1
    $viewExit = Invoke-NativeCommand -AllowNonZeroExit -Command {
        & $ghExe release view $tag --repo $Repo > $null 2>&1
    }

    if ($viewExit -eq 0) {
        Write-Host "Release $tag sudah ada -> mengunggah ulang aset (--clobber) & memperbarui catatan rilis..." -ForegroundColor Cyan
        Invoke-NativeCommand -ErrorMessage 'Upload ulang aset ke GitHub Release gagal.' -Command {
            & $ghExe release upload $tag @uploadPaths --clobber --repo $Repo
        } | Out-Null
        Invoke-NativeCommand -ErrorMessage 'Update deskripsi GitHub Release gagal.' -Command {
            & $ghExe release edit $tag --title $title --notes-file $notesPath --repo $Repo
        } | Out-Null
    } else {
        Write-Host "Membuat GitHub Release baru: $tag dan mengunggah aset (~260 MB, mohon tunggu)..." -ForegroundColor Cyan
        Invoke-NativeCommand -ErrorMessage 'Pembuatan GitHub Release gagal.' -Command {
            & $ghExe release create $tag @uploadPaths --target $branch --title $title --notes-file $notesPath --repo $Repo
        } | Out-Null
    }
}

$albahjahUrl = "https://github.com/$Repo/releases/download/$tag/Al-Bahjah-POS-Setup-$versi.exe"
$nahlUrl     = "https://github.com/$Repo/releases/download/$tag/TokoQu-Al-Bahjah-An-Nahl-Setup-$versi.exe"
$ebisnisUrl  = "https://github.com/$Repo/releases/download/$tag/eBisnis-Setup-$versi.exe"

$waText = @"
=== [1] BALASAN WA UNTUK USTADZ FIKRI RIZKY PRATAMA (TOKO AL-BAHJAH AN NAHL) ===
Wa'alaikumussalam warahmatullahi wabarakatuh Ustadz Fikri,
Pertanyaan dari tim Toko Al-Bahjah An Nahl sangat tepat sekali. Berikut penjelasan sekaligus fitur penyesuaian yang sudah langsung kami tambahkan pada *TokoQu Al-Bahjah An Nahl v$versi (build $buildNo)*:

1. *Apakah Harga Jual Ikut Turun Jika Kulakan Baru Dapat Diskon?*
- *Tidak ikut turun otomatis*. Harga jual di kasir tetap aman memakai harga jual yang berlaku, sehingga toko *tidak akan merugi* pada sisa stok lama yang harga belinya lebih tinggi.

2. *Apakah Diskon dari Supplier Tetap Dimasukkan Agar Sama dengan Struk?*
- *Wajib tetap dimasukkan sesuai struk fisik*, supaya total tagihan/kas keluar di Kulakan sama persis dengan nota supplier.
- Agar diskon tersebut tidak merusak patokan harga beli (HPP) stok lama yang masih ada di rak, di menu *Kulakan -> Entri Faktur* (maupun *Bulk Entry*) kini sudah kami sediakan *kolom Diskon Baris (Rp)* serta pilihan *Penyesuaian HPP / Harga Beli Master*:
  a) *Rata-rata Tertimbang Stok Lama + Baru (Otomatis/Default - Anti-Rugi)*: Misalnya sisa stok lama ada 10 pcs @ Rp 10.000 lalu masuk stok diskon 10 pcs @ Rp 8.000, maka struk kulakan tetap tercatat Rp 80.000 (cocok dengan nota), sedangkan HPP produk otomatis dihitung rata-rata menjadi Rp 9.000/pcs.
  b) *Pertahankan HPP Normal / Tanpa Diskon*: Nilai struk faktur tetap dipotong diskon sesuai nota supplier, tetapi HPP Master barang tetap memakai harga normal sebelum diskon (misal tetap Rp 10.000).
- Saat mengetik barang di *Entri Faktur*, simulasi angka HPP baru langsung tampil di layar sebelum disimpan.

*Link Download Installer Terbaru TokoQu Al-Bahjah An Nahl — Versi $versi (build $buildNo)*:
$nahlUrl

*Langkah Update*: Tutup aplikasi TokoQu Al-Bahjah An Nahl -> jalankan installer di atas sampai selesai -> pastikan di kiri bawah tertulis *Versi $versi (build $buildNo)*. Jazakumullahu khairan.

================================================================================
=== [2] BALASAN WA UNTUK GRUP BACK OFFICE TOKO AL-BAHJAH & MAS ASROFI ===
Assalamu'alaikum warahmatullahi wabarakatuh,
Berikut kami sampaikan rilis pembaruan *Al-Bahjah POS v$versi (build $buildNo)* beserta pembaruan server pusat:

1. *Koreksi Metode Pembayaran di Riwayat Penjualan & Auto-Reset Kasir*
- Transaksi yang salah metode bayar (seperti *Kasbon Divisi* Rp 440.500 yang seharusnya *Tunai*) kini sudah bisa langsung dikoreksi oleh Supervisor lewat *Riwayat Penjualan -> klik Transaksi -> Edit Transaksi -> klik Setel Umum / Ganti Member -> pilih Tunai -> Simpan Koreksi*.
- Layar Kasir kini otomatis mereset pembeli ke *Umum* dan metode bayar ke *Tunai* setiap selesai klik *Bayar*.

2. *Tombol "+ Master Baru" Instan, Diskon Baris & Proteksi HPP di Kulakan*
- Tambah master produk baru kini bisa langsung dari dalam *Entri Faktur* (< 1 detik) tanpa pindah menu, lengkap dengan kolom *Diskon Baris* dan perlindungan *HPP Rata-rata Stok Lama + Baru*, serta draf lokal lama bernilai Rp 0 otomatis dibersihkan.

3. *Perbaikan Monitor Lintas Toko (Pusat & Pancalang)*
- Pemilihan toko di pojok kiri atas kini langsung menyinkronkan Dashboard, Produk, Kulakan, dan Laporan secara akurat.

*Link Download Al-Bahjah POS — Versi $versi (build $buildNo)*:
$albahjahUrl
"@

$waFile = Join-Path $repoRoot '.tmp-wa-reply.txt'
Set-Content -LiteralPath $waFile -Value $waText -Encoding UTF8
try { Set-Clipboard -Value $waText } catch {}

Write-Host "`n============================================================================" -ForegroundColor Green
Write-Host "  AL-BAHJAH POS : $albahjahUrl" -ForegroundColor Green
Write-Host "  AN-NAHL POS   : $nahlUrl" -ForegroundColor Green
Write-Host "  EBISNIS POS   : $ebisnisUrl" -ForegroundColor Green
Write-Host "============================================================================`n" -ForegroundColor Green
Write-Host $waText
