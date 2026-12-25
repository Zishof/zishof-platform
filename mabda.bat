@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS - BUILD KHUSUS VARIAN MABDA
echo   Pondok Pesantren Mabda Al-Bahjah Bogor (Unit Usaha: TokoQu ^& KantinQu ^& Apotik/Poskestren)
echo   Server : https://mabda-bogor.albahjah.or.id/mabda
echo   Target : Windows Installer (.exe) + Android (.apk)
echo ============================================================================
echo.
echo  Pemakaian:
echo    mabda.bat                  : build .exe + .apk lalu publish ke GitHub
echo    mabda.bat -OnlyExe         : installer Windows saja
echo    mabda.bat -OnlyApk         : APK Android saja
echo    mabda.bat -SkipPush        : build saja, tanpa commit/publish
echo    mabda.bat -SkipTests       : lewati flutter test (lebih cepat)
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

call "%~dp0build_albahjah_nahl.bat" -Hanya mabda %*
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Build/publish varian mabda berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SUKSES] Build ^& Publish varian mabda selesai.
exit /b 0
