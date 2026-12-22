# ============================================================================
# bersihkan_disk_build.ps1 -- membebaskan ruang disk yang dipakai build Flutter
#
# Tujuan: memulihkan "No space left on device" saat `flutter build apk`
# (llvm-strip NDK / Copy-Item artefak gagal karena disk C: penuh).
#
# Aman: TIDAK menyentuh kode sumber, keystore (android/key.properties,
# *.jks), .dart_tool/package_config berisi path, maupun git. Yang dihapus
# hanya cache/artefak yang akan dibangun ulang otomatis (bisa diunduh lagi).
#
# Pemakaian:
#   powershell -ExecutionPolicy Bypass -File tool\bersihkan_disk_build.ps1
#   powershell -ExecutionPolicy Bypass -File tool\bersihkan_disk_build.ps1 -DryRun
# ============================================================================
param(
    [switch]$DryRun,
    [switch]$TermasukGradleCache,
    [switch]$TermasukArtefakRilis
)

$ErrorActionPreference = 'Stop'

function Ukuran-Gb([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    try {
        $bytes = (Get-ChildItem -LiteralPath $path -Recurse -File -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum).Sum
        if (-not $bytes) { return 0 }
        return [math]::Round($bytes / 1GB, 2)
    } catch { return 0 }
}

function Hapus-JikaAda([string]$label, [string]$path) {
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host ("  [skip] {0} -- tidak ada" -f $label) -ForegroundColor DarkGray
        return
    }
    $gb = Ukuran-Gb $path
    if ($DryRun) {
        Write-Host ("  [dry]  {0} -> akan dibebaskan ~{1} GB ({2})" -f $label, $gb, $path) -ForegroundColor Yellow
        return
    }
    Write-Host ("  [hapus] {0} (~{1} GB) ..." -f $label, $gb) -ForegroundColor Cyan
    try {
        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
        Write-Host ("           OK, bebas ~{0} GB" -f $gb) -ForegroundColor Green
    } catch {
        Write-Host ("           GAGAL: {0}" -f $_.Exception.Message) -ForegroundColor Red
    }
}

$repoRoot = Split-Path $PSScriptRoot -Parent
$appDir   = Join-Path $repoRoot 'apps\ebisnis'

$bebasAwal = (Get-PSDrive C).Free
Write-Host ("\n== RUANG DISK C: SEBELUM: {0} GB bebas ==" -f [math]::Round($bebasAwal / 1GB, 2)) -ForegroundColor Magenta

Write-Host "\n== [1] Cache build Flutter/Gradle proyek (akan dibangun ulang) ==" -ForegroundColor Cyan
Hapus-JikaAda 'build ebisnis'                (Join-Path $appDir 'build')
Hapus-JikaAda 'android\.gradle'              (Join-Path $appDir 'android\.gradle')
Hapus-JikaAda '.dart_tool\flutter_build'     (Join-Path $appDir '.dart_tool\flutter_build')
Hapus-JikaAda 'build semua apps/*'           (Join-Path $repoRoot 'apps\ecanteen\build')

Write-Host "\n== [2] Cache Gradle & Flutter global (diunduh ulang otomatis) ==" -ForegroundColor Cyan
$gradleHome = if ($env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME } else { Join-Path $env:USERPROFILE '.gradle' }
Hapus-JikaAda 'gradle daemon'                (Join-Path $gradleHome 'daemon')
Hapus-JikaAda 'gradle logs'                  (Join-Path $gradleHome 'logs')
if ($TermasukGradleCache) {
    Hapus-JikaAda 'gradle caches (BESAR!)'   (Join-Path $gradleHome 'caches')
} else {
    Write-Host ("  [info] {0}\caches tidak dihapus (tambahkan -TermasukGradleCache bila masih kurang ruang)" -f $gradleHome) -ForegroundColor DarkGray
}
Hapus-JikaAda 'flutter pub-cache'            (Join-Path $env:LOCALAPPDATA 'Pub\Cache\hosted')

Write-Host "\n== [3] Temp & artefak rilis lama ==" -ForegroundColor Cyan
Hapus-JikaAda 'Temp user'                    $env:TEMP
Hapus-JikaAda 'Temp Windows'                 $env:WINDIR'\Temp'
if ($TermasukArtefakRilis) {
    Hapus-JikaAda 'release-artifacts semua-varian' (Join-Path $appDir 'release-artifacts\semua-varian')
} else {
    Write-Host '  [info] release-artifacts tidak dihapus (tambahkan -TermasukArtefakRilis bila perlu)' -ForegroundColor DarkGray
}

$bebasAkhir = (Get-PSDrive C).Free
Write-Host ("\n== RUANG DISK C: SESUDAH: {0} GB bebas (dibebaskan ~{1} GB) ==" -f
    [math]::Round($bebasAkhir / 1GB, 2),
    [math]::Round(($bebasAkhir - $bebasAwal) / 1GB, 2)) -ForegroundColor Magenta

$perluGb = 70
if ([math]::Round($bebasAkhir / 1GB, 2) -lt $perluGb) {
    Write-Host ("\n[PERINGATAN] Sisa ruang < {0} GB. Jalankan ulang dengan -TermasukGradleCache -TermasukArtefakRilis," -f $perluGb) -ForegroundColor Yellow
    Write-Host "             atau hapus data lain di C: (file unduhan lama, dll). Build APK butuh ruang lebih banyak saat Gradle menyatukan native libs." -ForegroundColor Yellow
} else {
    Write-Host ("\n[SELESAI] Ruang cukup (>= {0} GB). Lanjutkan build: build_albahjah_nahl.bat" -f $perluGb) -ForegroundColor Green
}
