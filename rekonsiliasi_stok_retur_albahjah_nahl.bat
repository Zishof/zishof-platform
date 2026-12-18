@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo ============================================================================
echo   REKONSILIASI LIVE STOK RETUR PENJUALAN (v3 - AL-BAHJAH ^& AN-NAHL)
echo   Tanpa Restart Tomcat - Memakai Otorisasi C:\opt\key.txt
echo ============================================================================

if not exist "C:\opt\key.txt" (
    echo [GAGAL] Berkas C:\opt\key.txt tidak ditemukan.
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0rekonsiliasi_stok_retur_albahjah_nahl.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Rekonsiliasi berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SELESAI] Rekonsiliasi stok produk ^& rak retur penjualan selesai dijalankan.
exit /b 0
