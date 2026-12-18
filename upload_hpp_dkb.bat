@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo ============================================================================
echo   DKB HPP ^& RESEP BATCH UPLOADER -^> https://dkb.ebisnis.id/dkb/Api
echo ============================================================================

if not exist "C:\opt\key.txt" (
    echo [GAGAL] Berkas kunci otorisasi C:\opt\key.txt tidak ditemukan.
    exit /b 1
)

where python >nul 2>&1
if "%ERRORLEVEL%"=="0" (
    set "PY_EXE=python"
) else (
    where py >nul 2>&1
    if "%ERRORLEVEL%"=="0" (
        set "PY_EXE=py -3"
    ) else (
        echo [GAGAL] Python 3 tidak ditemukan di PATH Windows.
        exit /b 1
    )
)

if "%~1"=="" (
    echo Menjalankan PRATINJAU ^(DRY-RUN^) terlebih dahulu tanpa mengubah database...
    %PY_EXE% "%~dp0batch_upload_hpp_dkb.py"
    if not "%ERRORLEVEL%"=="0" exit /b %ERRORLEVEL%
    echo.
    set /p KONFIRM="Lanjutkan APPLY batch upload HPP ke https://dkb.ebisnis.id/dkb/Api sekarang? (Y/N): "
    if /I "%KONFIRM%"=="Y" (
        %PY_EXE% "%~dp0batch_upload_hpp_dkb.py" --apply
    ) else (
        echo Dibatalkan oleh pengguna. Tidak ada data yang diubah di server.
    )
) else (
    %PY_EXE% "%~dp0batch_upload_hpp_dkb.py" %*
)
exit /b %ERRORLEVEL%
