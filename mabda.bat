@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS - BUILD KHUSUS VARIAN MABDA
echo   Pondok Pesantren Mabda Al-Bahjah Bogor (Unit Usaha: TokoQu ^& KantinQu ^& Apotik/Poskestren)
echo   Server : https://mabda-bogor.albahjah.or.id/mabda
echo   Target : Windows Installer (.exe) + Android (.apk)
echo   Jalur  : BUILD COMMIT PUBLISH -> GitHub Release mabda-vX.Y.Z-buildNNN
echo ============================================================================
echo.
echo  Pemakaian:
echo    mabda.bat                  : build .exe + .apk lalu publish ke GitHub
echo    mabda.bat -OnlyExe         : installer Windows saja
echo    mabda.bat -OnlyApk         : APK Android saja
echo    mabda.bat -SkipPush        : build saja, tanpa commit/publish
echo    mabda.bat -SkipTests       : lewati flutter test (lebih cepat)
echo.
echo  PENTING: mabda.bat memanggil build_albahjah_nahl.bat -Hanya mabda
echo  yang mengerjakan seluruh jalur: build, commit, git push, lalu
echo  membuat GitHub Release dan mengunggah .exe + .apk sebagai asset.
echo  Jadi mabda.bat sekaligus BUILD DAN UPLOAD ke GitHub.
echo    mabda.bat -Versi 1.34.181+347 -ForceBump
echo.
echo  PENTING: parameter -Versi WAJIB berformat x.y.z+build (pakai tanda +),
echo           bukan x.y.z saja. Contoh benar: -Versi 1.34.181+347
echo           Tanpa -Versi, skrip otomatis memakai versi pubspec.yaml.
echo.
echo  Catatan: mabda.bat hanya meneruskan pekerjaan ke
echo  build_albahjah_nahl.bat -Hanya mabda supaya jalur build/publish
echo  yang sudah teruji dipakai apa adanya (tag rilis: mabda-vX.Y.Z-buildNNN).
echo ============================================================================
echo.

echo [Pra-pengecekan] ...
set "CDHOME=%~dp0"
cd /d "%CDHOME%"

rem Cek tool release: gh (GitHub CLI) wajib ada untuk upload asset
where gh >nul 2>nul
if errorlevel 1 (
    echo.
    echo [GAGAL] GitHub CLI tidak ditemukan.
    echo         Install https://cli.github.com/ lalu jalankan: gh auth login
    exit /b 1
)

rem Cek autentikasi gh (blokir upload bila belum)
gh auth status >nul 2>nul
if errorlevel 1 (
    echo.
    echo [GAGAL] GitHub CLI belum terautentikasi.
    echo         Jalankan: gh auth login --web
    exit /b 1
)

rem Cek working tree bersih (menyembunyikan "uncommitted changes" di saat commit)
git rev-parse --is-inside-work-tree >nul 2>nul
if errorlevel 1 (
    echo [PERINGATAN] Bukan repositori git, lanjutkan build saja.
) else (
    for /f %%A in ('git status --porcelain') do set "ADA_KOMIT=1"
    if defined ADA_KOMIT (
        echo [PERINGATAN] Ada perubahan belum di-commit; akan ikut di-commit oleh skrip.
    )
)

echo.
echo [MEMULAI] BUILD + COMMIT + PUSH + UPLOAD GITHUB
echo.
call "%~dp0build_albahjah_nahl.bat" -Hanya mabda %*
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Build/publish varian mabda berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SUKSES] Build ^& Publish varian mabda selesai.
echo.
echo Unduhan versi ini diunggah ke GitHub Release:
echo   https://github.com/Zishof/zishof-platform/releases/tag/mabda-v<X.Y.Z>-build<NNN>
echo.
echo Cek sendiri keduanya:
echo   gh release list --limit 1
echo   gh release view mabda-v<X.Y.Z>-build<NNN> --json tagName,name,assets
exit /b 0
