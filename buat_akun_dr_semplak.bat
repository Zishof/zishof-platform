@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo ============================================================================
echo   DKB - PEMBUATAN AKUN OUTLET DR SEMPLAK ^& VERIFIKASI LOGIN OTOMATIS (v3)
echo   1. Niken (Kasir)  ^|  2. Hendar (Kasir)  ^|  3. Kurnia Fazri (Supervisor)
echo ============================================================================

if not exist "C:\opt\key.txt" (
    echo [GAGAL] Berkas C:\opt\key.txt tidak ditemukan.
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0buat_akun_dr_semplak.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Pembuatan/verifikasi akun berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SELESAI] Ketiga akun DR Semplak aktif ^& terverifikasi! Teks WA sudah disalin ke Clipboard.
exit /b 0
