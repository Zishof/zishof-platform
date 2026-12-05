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
    [switch]$SkipTests,
    [switch]$SkipPush,
    [string]$Repo = 'Zishof/zishof-platform'
)

$ErrorActionPreference = 'Stop'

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

$daftarVarian = ($Hanya | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ','
if ([string]::IsNullOrWhiteSpace($daftarVarian)) {
    $daftarVarian = 'albahjah,nahl,ebisnis'
}

# Gunakan mode unsigned secara otomatis pada mesin lokal apabila sertifikat code-signing
# produksi (AIS_WINDOWS_SIGNING_THUMBPRINT) belum disetel dan -RequireSigned tidak diminta.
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

# 1. Jalankan unit & contract test sebelum kompilasi Windows
if (-not $SkipTests) {
    Write-Host "`n[1/5] Menjalankan kontrak & regresi Flutter test..." -ForegroundColor Yellow
    Push-Location (Join-Path $repoRoot 'apps\ebisnis')
    try {
        & $flutterExe test `
            test/master_offline_kontrak_test.dart `
            test/dropdown_referensi_lokal_test.dart `
            test/toko_id_payload_test.dart `
            test/toko_terpilih_profil_test.dart `
            test/pengaturan_koreksi_transaksi_test.dart `
            test/kulakan_bulk_entry_total_hpp_test.dart `
            test/albahjah_kulakan_dan_multitoko_test.dart
        if ($LASTEXITCODE -ne 0) { throw "Flutter test gagal! Perbaiki kegagalan tes sebelum rilis." }
    } finally {
        Pop-Location
    }
}

# 2. Build Installer Windows (.exe) via build_semua_varian.ps1
Write-Host "`n[2/5] Mem-build installer Windows ($daftarVarian)..." -ForegroundColor Yellow
$buildScript = Join-Path $repoRoot 'apps\ebisnis\tool\build_semua_varian.ps1'
$buildArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $buildScript, '-SkipAndroid', '-Hanya', $daftarVarian)
if ($izinkanUnsigned) { $buildArgs += '-IzinkanUnsignedWindows' }

& powershell @buildArgs
if ($LASTEXITCODE -ne 0) { throw "Build installer Windows gagal." }

$artifactDir = Join-Path $repoRoot "apps\ebisnis\release-artifacts\semua-varian\$versi"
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
3. **Master Produk Cepat di Entri Faktur & Pembersihan Draf Kulakan Lama**:
   - Tombol **+ Master Baru** langsung di dalam *Entri Faktur*, optimasi simpan produk instan, serta pembersihan draf lokal usang bernilai Rp 0 yang sudah tercatat di server.
4. **Sinkronisasi Multi-Toko (Pusat & Cabang)**:
   - Pemilih toko di bilah atas menyinkronkan penuh Dashboard, Produk, Kulakan, dan Laporan sesuai toko aktif, serta mereset sesi toko saat keluar akun.
"@
Set-Content -LiteralPath $notesPath -Value $notesContent -Encoding UTF8

# 4. Commit & Push ke GitHub (hanya direktori kode resmi agar file .zip / .tmp-* tidak ikut ter-stage)
if (-not $SkipPush) {
    Write-Host "`n[4/5] Menyinkronkan commit ke GitHub..." -ForegroundColor Yellow
    & git add -- 'apps' 'packages' 'build.bat' $notesRelPath
    if ($LASTEXITCODE -ne 0) { throw "git add gagal." }

    & git diff --cached --quiet
    $adaPerubahanStaged = ($LASTEXITCODE -eq 1)
    if ($adaPerubahanStaged) {
        & git commit -m "release(pos-desktop): v$versi+$buildNo proteksi HPP diskon kulakan nahl, koreksi metode bayar, master cepat, dan sinkron multi-toko"
        if ($LASTEXITCODE -ne 0) { throw "git commit gagal." }
    }

    $branch = (& git branch --show-current).Trim()
    if ([string]::IsNullOrEmpty($branch)) { throw "Branch Git aktif tidak terdeteksi." }
    & git push origin $branch
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Push langsung ditolak remote; menjalankan git pull --rebase --autostash..." -ForegroundColor Yellow
        & git pull --rebase --autostash origin $branch
        if ($LASTEXITCODE -ne 0) { throw "git pull --rebase gagal." }
        & git push origin $branch
        if ($LASTEXITCODE -ne 0) { throw "git push ke origin/$branch gagal." }
    }

    # 5. Buat / Perbarui GitHub Release & Unggah Aset .exe + .sha256.txt
    Write-Host "`n[5/5] Mengunggah installer ke GitHub Release ($Repo -> $tag)..." -ForegroundColor Yellow
    $uploadPaths = @($exeFiles.FullName) + @($shaFiles.FullName)

    & $ghExe release view $tag --repo $Repo *> $null
    if ($LASTEXITCODE -eq 0) {
        & $ghExe release upload $tag @uploadPaths --clobber --repo $Repo
        if ($LASTEXITCODE -ne 0) { throw "Upload ulang aset ke GitHub Release gagal." }
        & $ghExe release edit $tag --title $title --notes-file $notesPath --repo $Repo
        if ($LASTEXITCODE -ne 0) { throw "Update deskripsi GitHub Release gagal." }
    } else {
        & $ghExe release create $tag @uploadPaths --target $branch --title $title --notes-file $notesPath --repo $Repo
        if ($LASTEXITCODE -ne 0) { throw "Pembuatan GitHub Release gagal." }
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
