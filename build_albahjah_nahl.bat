<# :
@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS - AUTOMATED MULTI-VARIANT BUILD ^& GITHUB PUBLISHER (v6)
echo   Varian : albahjah (Al-Bahjah POS) ^& nahl (TokoQu An Nahl) ^& mabda (TokoQu ^& KantinQu Mabda Bogor)
echo   Target : Windows Installer (.exe) + Android Tablet/HP (.apk) Versi Seragam
echo ============================================================================
set "AIS_BUILD_ARGS=%*"
set "AIS_SCRIPT_PATH=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:AIS_SCRIPT_PATH, [System.Text.Encoding]::UTF8); $sb = [ScriptBlock]::Create($raw); if ([string]::IsNullOrWhiteSpace($env:AIS_BUILD_ARGS)) { & $sb } else { Invoke-Expression ('& $sb ' + $env:AIS_BUILD_ARGS) }"
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Proses build/publish berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SUKSES] Build ^& Publish selesai! Draf WA tersimpan di .tmp-wa-reply-^<varian^>.txt ^(dan disalin ke Clipboard^).
exit /b 0
#>

param(
    [string[]]$Hanya = @('albahjah', 'nahl'),
    [switch]$OnlyExe,
    [switch]$OnlyApk,
    [switch]$SkipWindows,
    [switch]$SkipAndroid,
    [switch]$NoBump,
    [switch]$ForceBump,
    [string]$Versi = '',
    [string]$Catatan = '',
    [switch]$AllowUnsigned,
    [switch]$RequireSigned,
    [switch]$ForceRebuild,
    [switch]$SkipTests,
    [switch]$SkipPush,
    [switch]$SkipRekonsiliasi,
    [string]$Repo = 'Zishof/zishof-platform'
)

$ErrorActionPreference = 'Stop'

function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Command,
        [string]$ErrorMessage = 'Perintah eksternal gagal dijalankan.',
        [switch]$AllowNonZeroExit,
        [switch]$Quiet
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($Quiet) { & $Command *> $null } else { & $Command | Out-Host }
        $code = [int]$LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ((-not $AllowNonZeroExit) -and ($code -ne 0)) {
        throw "$ErrorMessage (exit code: $code)"
    }
    return $code
}

function Invoke-NativeCapture {
    param([Parameter(Mandatory = $true)][scriptblock]$Command)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Command 2>$null
        $code = [int]$LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = ($out -join "`n").Trim()
        Lines    = @($out)
    }
}

function Invoke-GhReleaseWithRetry {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [string]$Label = 'GitHub Release'
    )
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $code = Invoke-NativeCommand -AllowNonZeroExit -Command $Action
        if ($code -eq 0) { return }
        if ($attempt -lt 3) {
            Write-Host "   [RETRY $attempt/3] $Label belum selesai (exit $code), mencoba ulang dalam 5 detik..." -ForegroundColor Yellow
            Start-Sleep -Seconds 5
        } else {
            throw "$Label gagal setelah 3 percobaan (exit code: $code)."
        }
    }
}

function Get-JavaMajorVersion {
    param([string]$JdkHome)
    if ([string]::IsNullOrWhiteSpace($JdkHome)) { return 0 }
    $javaExe = Join-Path $JdkHome 'bin\java.exe'
    if (-not (Test-Path -LiteralPath $javaExe)) { return 0 }
    $relFile = Join-Path $JdkHome 'release'
    if (Test-Path -LiteralPath $relFile) {
        $relRaw = [System.IO.File]::ReadAllText($relFile)
        if ($relRaw -match 'JAVA_VERSION="1\.(\d+)') { return [int]$Matches[1] }
        if ($relRaw -match 'JAVA_VERSION="(\d+)')    { return [int]$Matches[1] }
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $verLines = & $javaExe -version 2>&1 } finally { $ErrorActionPreference = $prevEap }
    $combined = ($verLines -join ' ')
    if ($combined -match 'version "1\.(\d+)') { return [int]$Matches[1] }
    if ($combined -match 'version "(\d+)')    { return [int]$Matches[1] }
    return 0
}

# ============================================================================
# Deteksi Repo Root & Auto-Sync bila ZIP diekstrak ke dalam subfolder
# Menggunakan [System.IO.Path]::GetDirectoryName (kompatibel penuh PS 5.1 & 7+)
# ============================================================================
$scriptDir = if (-not [string]::IsNullOrWhiteSpace($env:AIS_SCRIPT_PATH)) {
    [System.IO.Path]::GetDirectoryName($env:AIS_SCRIPT_PATH)
} else {
    (Get-Location).Path
}
$scriptParentDir = if (-not [string]::IsNullOrWhiteSpace($scriptDir)) {
    [System.IO.Path]::GetDirectoryName($scriptDir)
} else {
    ''
}

$repoRoot = (Get-Location).Path
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot '.git'))) {
    if ($scriptDir -and (Test-Path -LiteralPath (Join-Path $scriptDir '.git'))) {
        $repoRoot = $scriptDir
    } elseif ($scriptParentDir -and (Test-Path -LiteralPath (Join-Path $scriptParentDir '.git'))) {
        $repoRoot = $scriptParentDir
    } elseif (Test-Path -LiteralPath 'C:\opt\CodeBaseDesktopDanMobile\.git') {
        $repoRoot = 'C:\opt\CodeBaseDesktopDanMobile'
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'))) {
    $repoRoot = 'C:\opt\CodeBaseDesktopDanMobile'
}
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'))) {
    throw "Direktori repo tidak valid (apps\ebisnis\pubspec.yaml tidak ditemukan di $repoRoot)."
}
Set-Location -LiteralPath $repoRoot

# Cek apakah ada subfolder hasil Extract All (mis. patch_albahjah_nahl_bluetooth*) yang belum diratakan ke root
$patchSubdirs = @()
if ($scriptDir -and ($scriptDir -ne $repoRoot) -and (Test-Path -LiteralPath (Join-Path $scriptDir 'apps\ebisnis\lib\services\bluetooth_printer_service.dart'))) {
    $patchSubdirs += (Get-Item -LiteralPath $scriptDir)
}
$foundSubdirs = @(Get-ChildItem -LiteralPath $repoRoot -ErrorAction SilentlyContinue |
    Where-Object {
        $_.PSIsContainer -and
        ($_.Name -like 'patch_albahjah_nahl*' -or $_.Name -like 'update_albahjah_nahl*') -and
        (Test-Path -LiteralPath (Join-Path $_.FullName 'apps\ebisnis'))
    } | Sort-Object LastWriteTimeUtc -Descending)
foreach ($sd in $foundSubdirs) {
    if (-not ($patchSubdirs | Where-Object { $_.FullName -eq $sd.FullName })) {
        $patchSubdirs += $sd
    }
}

if ($patchSubdirs.Count -gt 0) {
    $activePatchDir = $patchSubdirs[0].FullName
    Write-Host ">> Mendeteksi folder ekstraksi patch ($activePatchDir) -> menyelaraskan berkas ke root repo..." -ForegroundColor Cyan
    foreach ($subName in @('apps', 'packages')) {
        $srcSub = Join-Path $activePatchDir $subName
        if (Test-Path -LiteralPath $srcSub) {
            Copy-Item -LiteralPath $srcSub -Destination $repoRoot -Recurse -Force
        }
    }
    $batInSub = Join-Path $activePatchDir 'build_albahjah_nahl.bat'
    if ((Test-Path -LiteralPath $batInSub) -and ($batInSub -ne (Join-Path $repoRoot 'build_albahjah_nahl.bat'))) {
        Copy-Item -LiteralPath $batInSub -Destination (Join-Path $repoRoot 'build_albahjah_nahl.bat') -Force
    }
    foreach ($topFile in @('rekonsiliasi_stok_retur_albahjah_nahl.ps1', 'WA_BALASAN_MBA_EVICHA.txt')) {
        $tfSrc = Join-Path $activePatchDir $topFile
        if ((Test-Path -LiteralPath $tfSrc) -and ($tfSrc -ne (Join-Path $repoRoot $topFile))) {
            Copy-Item -LiteralPath $tfSrc -Destination (Join-Path $repoRoot $topFile) -Force
        }
    }
    $javaPatch = Join-Path $activePatchDir 'src\ais\action\servlet\api\KantinHelper.java'
    if ((Test-Path -LiteralPath $javaPatch) -and (Test-Path -LiteralPath 'C:\opt\AIS\ais\src\main\src\ais\action\servlet\api')) {
        Copy-Item -LiteralPath $javaPatch -Destination 'C:\opt\AIS\ais\src\main\src\ais\action\servlet\api\KantinHelper.java' -Force
        Write-Host ">> Backend KantinHelper.java otomatis disalin ke C:\opt\AIS\ais\src\main\..." -ForegroundColor Green
    }
    foreach ($sd in $foundSubdirs) {
        if ($sd.FullName.StartsWith($repoRoot, [System.StringComparison]::OrdinalIgnoreCase) -and ($sd.FullName -ne $scriptDir)) {
            try { Remove-Item -LiteralPath $sd.FullName -Recurse -Force } catch {}
        }
    }
}

$rootJavaPatch = Join-Path $repoRoot 'src\ais\action\servlet\api\KantinHelper.java'
if ((Test-Path -LiteralPath $rootJavaPatch) -and (Test-Path -LiteralPath 'C:\opt\AIS\ais\src\main\src\ais\action\servlet\api')) {
    Copy-Item -LiteralPath $rootJavaPatch -Destination 'C:\opt\AIS\ais\src\main\src\ais\action\servlet\api\KantinHelper.java' -Force
    Write-Host ">> Backend KantinHelper.java tersinkron ke C:\opt\AIS\ais\src\main\src\ais\action\servlet\api\KantinHelper.java" -ForegroundColor Green
}

$rekonScriptPath = Join-Path $repoRoot 'rekonsiliasi_stok_retur_albahjah_nahl.ps1'
# Rekonsiliasi live menyentuh stok Al-Bahjah & An-Nahl; lewati bila yang
# dibangun hanya varian mabda agar data tenant lain tidak tersentuh.
$hanyaMabda = ($Hanya -and (@($Hanya | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ }) -notcontains 'albahjah') -and (@($Hanya | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ }) -notcontains 'nahl'))
if ($hanyaMabda) {
    Write-Host "`n[0a/5] Rekonsiliasi live stok Al-Bahjah/An-Nahl dilewati (build khusus varian mabda)." -ForegroundColor DarkGray
} elseif ((-not $SkipRekonsiliasi.IsPresent) -and (Test-Path -LiteralPath $rekonScriptPath) -and (Test-Path -LiteralPath 'C:\opt\key.txt')) {
    Write-Host "`n[0a/5] Menjalankan rekonsiliasi live stok Retur Penjualan (Al-Bahjah & An-Nahl) tanpa restart server..." -ForegroundColor Yellow
    try {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $rekonScriptPath
    } catch {
        Write-Host "[PERINGATAN] Rekonsiliasi live dilewati: $_" -ForegroundColor Yellow
    }
}

# Self-healing penjaga kontrak teks saldo_voucher_resmi_test.dart
$tsvCheckPath = Join-Path $repoRoot 'apps\ebisnis\lib\screens\anggota\tab_saldo_voucher.dart'
if (Test-Path -LiteralPath $tsvCheckPath) {
    $tsvRaw = [System.IO.File]::ReadAllText($tsvCheckPath)
    if ($tsvRaw -notmatch 'anggota yang memiliki mutasi pada rentang tanggal terpilih') {
        $tsvFixed = $tsvRaw.Replace(
            'Saldo akhir mengikuti hitungan resmi server.',
            'Saldo akhir mengikuti hitungan resmi server (mencakup anggota yang memiliki mutasi pada rentang tanggal terpilih, bukan otomatis saldo seluruh anggota tanpa mutasi).'
        )
        if ($tsvFixed -ne $tsvRaw) {
            [System.IO.File]::WriteAllText($tsvCheckPath, $tsvFixed, (New-Object System.Text.UTF8Encoding($false)))
            Write-Host ">> Menyelaraskan teks kontrak cakupan mutasi pada tab_saldo_voucher.dart..." -ForegroundColor Cyan
        }
    }
}

$flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
$flutterExe = if ($flutterCmd) { $flutterCmd.Source }
              elseif (Test-Path -LiteralPath 'C:\opt\flutter\bin\flutter.bat') { 'C:\opt\flutter\bin\flutter.bat' }
              else { throw 'Flutter CLI tidak ditemukan di PATH maupun C:\opt\flutter\bin\flutter.bat.' }

$ghCmd = Get-Command gh -ErrorAction SilentlyContinue
$ghExe = if ($ghCmd) { $ghCmd.Source }
         elseif (Test-Path -LiteralPath 'C:\Program Files\GitHub CLI\gh.exe') { 'C:\Program Files\GitHub CLI\gh.exe' }
         elseif (Test-Path -LiteralPath "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe") { "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe" }
         else { throw 'GitHub CLI (gh.exe) tidak ditemukan. Pastikan GitHub CLI terpasang dan login.' }

if (-not $SkipPush) {
    $authCheck = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command { & $ghExe auth status }
    if ($authCheck -ne 0) {
        throw 'GitHub CLI belum login. Jalankan "gh auth login" terlebih dahulu.'
    }
}

$varianList = @($Hanya | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
if ($varianList.Count -eq 0) { $varianList = @('albahjah', 'nahl') }
# Varian yang dilayani skrip ini: albahjah, nahl, dan mabda (Pondok Pesantren
# Mabda Al-Bahjah Bogor -- TokoQu & KantinQu). Varian lain dibangun lewat
# apps\ebisnis\tool\build_semua_varian.ps1 langsung.
$asing = $varianList | Where-Object { @('albahjah', 'nahl', 'mabda') -notcontains $_ }
if ($asing) {
    throw "Skrip ini dikhususkan untuk varian 'albahjah', 'nahl', dan 'mabda'. Varian tidak valid: $($asing -join ', ')"
}
$daftarVarian = $varianList -join ','

if ($OnlyExe.IsPresent) {
    $bangunWindows = $true;  $bangunAndroid = $false
} elseif ($OnlyApk.IsPresent) {
    $bangunWindows = $false; $bangunAndroid = $true
} else {
    $bangunWindows = -not $SkipWindows.IsPresent
    $bangunAndroid = -not $SkipAndroid.IsPresent
}
if (-not $bangunWindows -and -not $bangunAndroid) {
    throw 'Tidak ada target platform yang dipilih.'
}

# Auto-deteksi Android SDK & JDK 17/21 untuk kompilasi APK Android
if ($bangunAndroid) {
    $flutterJdkSetting = ''
    $sdkCandidates = @()
    if ($env:ANDROID_SDK_ROOT) { $sdkCandidates += $env:ANDROID_SDK_ROOT }
    if ($env:ANDROID_HOME)     { $sdkCandidates += $env:ANDROID_HOME }
    $localPropsPath = Join-Path $repoRoot 'apps\ebisnis\android\local.properties'
    if (Test-Path -LiteralPath $localPropsPath) {
        foreach ($lpLine in ([System.IO.File]::ReadAllLines($localPropsPath))) {
            if ($lpLine -match '^\s*sdk\.dir\s*=\s*(.+)$') {
                $sdkCandidates += ($Matches[1].Trim() -replace '\\:', ':' -replace '\\\\', '\' -replace '/', '\')
            }
        }
    }
    foreach ($fsPath in @((Join-Path $env:USERPROFILE '.flutter_settings'), (Join-Path $env:APPDATA '.flutter_settings'))) {
        if ($fsPath -and (Test-Path -LiteralPath $fsPath)) {
            try {
                $fsJson = [System.IO.File]::ReadAllText($fsPath) | ConvertFrom-Json
                if ($fsJson.'android-sdk') { $sdkCandidates += [string]$fsJson.'android-sdk' }
                if ($fsJson.'jdk-dir')     { $flutterJdkSetting = [string]$fsJson.'jdk-dir' }
            } catch {}
        }
    }
    $sdkCandidates += @("$env:LOCALAPPDATA\Android\Sdk", 'C:\opt\android-sdk', 'C:\Android\Sdk', 'D:\Android\Sdk', 'E:\Android\Sdk')
    $resolvedSdk = $sdkCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if (-not $resolvedSdk) {
        throw 'Android SDK tidak ditemukan. Atur ANDROID_SDK_ROOT atau gunakan -OnlyExe bila hanya ingin membangun installer Windows.'
    }
    $env:ANDROID_SDK_ROOT = $resolvedSdk
    $env:ANDROID_HOME     = $resolvedSdk

    $jdkCandidates = @()
    if ($flutterJdkSetting) { $jdkCandidates += $flutterJdkSetting }
    if ($env:JAVA_HOME)     { $jdkCandidates += $env:JAVA_HOME }
    foreach ($rootJdk in @('C:\Program Files\Eclipse Adoptium', 'C:\Program Files\Java', 'C:\Program Files\Microsoft', 'C:\Program Files\BellSoft', 'C:\opt')) {
        if (Test-Path -LiteralPath $rootJdk) {
            $dirs = @(Get-ChildItem -LiteralPath $rootJdk -ErrorAction SilentlyContinue |
                Where-Object { $_.PSIsContainer -and ($_.Name -match '17|21') } |
                Sort-Object Name -Descending)
            foreach ($d in $dirs) { $jdkCandidates += $d.FullName }
        }
    }
    $jdkCandidates += @('C:\Program Files\Android\Android Studio\jbr', "$env:LOCALAPPDATA\Programs\Android Studio\jbr")
    foreach ($cand in $jdkCandidates) {
        if ($cand -and (Test-Path -LiteralPath $cand)) {
            $maj = Get-JavaMajorVersion -JdkHome $cand
            if ($maj -ge 17 -and $maj -le 21) {
                $env:JAVA_HOME = $cand
                $env:PATH      = "$(Join-Path $cand 'bin');$env:PATH"
                break
            }
        }
    }
}

$keyPropsPath       = Join-Path $repoRoot 'apps\ebisnis\android\key.properties'
$izinkanUnsignedWin = $AllowUnsigned.IsPresent -or ((-not $RequireSigned.IsPresent) -and [string]::IsNullOrWhiteSpace($env:AIS_WINDOWS_SIGNING_THUMBPRINT))
$izinkanDebugApk    = $AllowUnsigned.IsPresent -or ((-not $RequireSigned.IsPresent) -and (-not (Test-Path -LiteralPath $keyPropsPath)))

# ============================================================================
# [0/5] Penentuan Versi Terbaru Seragam (pubspec.yaml vs Git vs GitHub)
# ============================================================================
Write-Host "`n[0/5] Memeriksa versi terbaru di pubspec.yaml, Git, dan GitHub Releases ($Repo)..." -ForegroundColor Yellow

$pubspecPath  = Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'
$pubspecBytes = [System.IO.File]::ReadAllBytes($pubspecPath)
$hasUtf8Bom   = ($pubspecBytes.Length -ge 3 -and $pubspecBytes[0] -eq 0xEF -and $pubspecBytes[1] -eq 0xBB -and $pubspecBytes[2] -eq 0xBF)
$pubspecRaw   = [System.IO.File]::ReadAllText($pubspecPath)

$verMatch = [regex]::Match($pubspecRaw, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)')
if (-not $verMatch.Success) {
    throw "Format version x.y.z+build tidak ditemukan di $pubspecPath"
}
$curVerStr = $verMatch.Groups[1].Value
$curBuild  = [int]$verMatch.Groups[2].Value
$curVerObj = [version]$curVerStr

$headVerObj = [version]'0.0.0'
$headBuild  = 0
$headRes = Invoke-NativeCapture -Command { & git show HEAD:apps/ebisnis/pubspec.yaml }
if ($headRes.ExitCode -eq 0 -and $headRes.Output -match '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)') {
    $headVerObj = [version]$Matches[1]
    $headBuild  = [int]$Matches[2]
}

$maxRemoteSemver = [version]'1.34.154'
$maxRemoteBuild  = 317
$semuaTag        = New-Object System.Collections.Generic.HashSet[string]

if (-not $SkipPush) {
    Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command { & git fetch origin --tags --quiet } | Out-Null
    $relJsonRes = Invoke-NativeCapture -Command { & $ghExe release list --repo $Repo --limit 60 --json tagName }
    if ($relJsonRes.ExitCode -eq 0 -and (-not [string]::IsNullOrWhiteSpace($relJsonRes.Output))) {
        try {
            foreach ($item in ($relJsonRes.Output | ConvertFrom-Json)) {
                if ($item.tagName) { [void]$semuaTag.Add([string]$item.tagName) }
            }
        } catch {}
    }
}
$gitTagRes = Invoke-NativeCapture -Command { & git tag -l }
if ($gitTagRes.ExitCode -eq 0) {
    foreach ($t in $gitTagRes.Lines) {
        $tb = ([string]$t).Trim()
        if ($tb) { [void]$semuaTag.Add($tb) }
    }
}

foreach ($t in $semuaTag) {
    if ($t -match '^(?:albahjah-v|nahl-v|mabda-v|pos-desktop-v|v)(1\.\d+\.\d+)(?:-build(\d+))?') {
        $tv = [version]$Matches[1]
        if ($tv -gt $maxRemoteSemver) { $maxRemoteSemver = $tv }
    }
    if ($t -match 'build(\d+)') {
        $tbNo = [int]$Matches[1]
        if ($tbNo -gt $maxRemoteBuild) { $maxRemoteBuild = $tbNo }
    }
}

$basisSemver = if ($curVerObj.Major -ge 2000) { $maxRemoteSemver } else { $curVerObj }
if ($headVerObj.Major -eq 1 -and $headVerObj -gt $basisSemver) { $basisSemver = $headVerObj }
if ($maxRemoteSemver -gt $basisSemver) { $basisSemver = $maxRemoteSemver }

$versiDiubah = $false
if (-not [string]::IsNullOrWhiteSpace($Versi)) {
    if ($Versi.Trim() -notmatch '^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$') {
        throw "Parameter -Versi harus berformat x.y.z+build (contoh: 1.34.155+320)."
    }
    $targetVerStr = $Matches[1]
    $targetBuild  = [int]$Matches[2]
    if ($targetVerStr -ne $curVerStr -or $targetBuild -ne $curBuild) { $versiDiubah = $true }
} elseif ($NoBump.IsPresent) {
    $targetVerStr = $curVerStr
    $targetBuild  = $curBuild
} else {
    $sudahBumpManual = ($curVerObj.Major -lt 2000) -and
                       ($curVerObj -gt $headVerObj) -and
                       ($curVerObj -gt $maxRemoteSemver) -and
                       ($curBuild -gt $headBuild) -and
                       ($curBuild -gt $maxRemoteBuild)
    if ($sudahBumpManual -and (-not $ForceBump.IsPresent)) {
        $targetVerStr = $curVerStr
        $targetBuild  = $curBuild
    } else {
        $basisBuild   = ($curBuild, $headBuild, $maxRemoteBuild | Measure-Object -Maximum).Maximum
        $patchBaru    = $basisSemver.Build + 1
        $targetVerStr = "$($basisSemver.Major).$($basisSemver.Minor).$patchBaru"
        $targetBuild  = $basisBuild + 1
        $versiDiubah  = $true
    }
}

if ($versiDiubah) {
    Write-Host ">> Memperbarui versi pubspec.yaml: $curVerStr+$curBuild -> $targetVerStr+$targetBuild" -ForegroundColor Cyan
    $pubspecUpdated = [regex]::Replace(
        $pubspecRaw,
        '(?m)^version:\s*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+',
        "version: $targetVerStr+$targetBuild",
        1
    )
    [System.IO.File]::WriteAllText($pubspecPath, $pubspecUpdated, (New-Object System.Text.UTF8Encoding($hasUtf8Bom)))
}

$versi   = $targetVerStr
$buildNo = "$targetBuild"

$metaVarian = @{
    'albahjah' = @{
        Nama      = 'Al-Bahjah POS'
        Server    = 'https://ecampus.staialbahjah.ac.id/albahjah/'
        Tag       = "albahjah-v$versi-build$buildNo"
        Title     = "Al-Bahjah POS Desktop & Android v$versi (build $buildNo)"
        SetupName = "Al-Bahjah-POS-Setup-$versi.exe"
        RawApk    = 'app-albahjah-release.apk'
        OutApk    = "Al-Bahjah-POS-$versi.apk"
    }
    'nahl' = @{
        Nama      = 'TokoQu Al-Bahjah An Nahl'
        Server    = 'https://an-nahl.santri.info/nahl/'
        Tag       = "nahl-v$versi-build$buildNo"
        Title     = "TokoQu Al-Bahjah An Nahl Desktop & Android v$versi (build $buildNo)"
        SetupName = "TokoQu-Al-Bahjah-An-Nahl-Setup-$versi.exe"
        RawApk    = 'app-nahl-release.apk'
        OutApk    = "TokoQu-Al-Bahjah-An-Nahl-$versi.apk"
    }
    'mabda' = @{
        Nama      = 'Mabda'
        Server    = 'https://mabda-bogor.albahjah.or.id/mabda/'
        Tag       = "mabda-v$versi-build$buildNo"
        Title     = "Unit Pelayanan Al-Bahjah Bogor (Mabda) v$versi (build $buildNo)"
        SetupName = "Mabda-Setup-$versi.exe"
        RawApk    = 'app-mabda-release.apk'
        OutApk    = "Mabda-$versi.apk"
    }
}

$artifactDir = Join-Path $repoRoot "apps\ebisnis\release-artifacts\semua-varian\$versi"
$platformLabel = if ($bangunWindows -and $bangunAndroid) { 'Windows Installer (.exe) + Android (.apk)' }
                 elseif ($bangunWindows) { 'Windows Installer (.exe)' }
                 else { 'Android (.apk)' }

Write-Host ">> Repo Root : $repoRoot" -ForegroundColor Cyan
Write-Host ">> Varian    : $daftarVarian" -ForegroundColor Cyan
Write-Host ">> Platform  : $platformLabel" -ForegroundColor Cyan
Write-Host ">> Versi     : $versi (build $buildNo)" -ForegroundColor Cyan

# ============================================================================
# [1/5] Jalankan Unit & Contract Test untuk Al-Bahjah & An-Nahl
# ============================================================================
if (-not $SkipTests) {
    Write-Host "`n[1/5] Menjalankan kontrak & regresi Flutter test untuk varian: $daftarVarian..." -ForegroundColor Yellow
    Push-Location -LiteralPath (Join-Path $repoRoot 'apps\ebisnis')
    try {
        $daftarBerkasTes = @(
            'test/product_profile_test.dart',
            'test/update_channel_active_test.dart',
            'test/app_variant_login_branding_test.dart',
            'test/master_offline_kontrak_test.dart',
            'test/albahjah_kulakan_dan_multitoko_test.dart',
            'test/template_voucher_multiselect_test.dart',
            'test/saldo_voucher_resmi_test.dart',
            'test/anggota_unit_kontrak_test.dart',
            'test/struk_printer_fallback_test.dart',
            'test/laci_kas_cetak_ulang_test.dart',
            'test/laporan_tutup_kas_cetak_test.dart',
            'test/kunci_sesi_kontrak_test.dart',
            'test/prefs_guard_kontrak_test.dart',
            'test/toko_id_payload_test.dart'
        )
        if (Test-Path -LiteralPath 'test\albahjah_nahl_bluetooth_dan_filter_banat_test.dart') {
            $daftarBerkasTes += 'test/albahjah_nahl_bluetooth_dan_filter_banat_test.dart'
        }
        if (Test-Path -LiteralPath 'test\retur_stok_sinkron_kontrak_test.dart') {
            $daftarBerkasTes += 'test/retur_stok_sinkron_kontrak_test.dart'
        }
        if (Test-Path -LiteralPath 'test\windows_installer_file_lock_kontrak_test.dart') {
            $daftarBerkasTes += 'test/windows_installer_file_lock_kontrak_test.dart'
        }
        if (Test-Path -LiteralPath 'test\struk_ukuran_font_escpos_test.dart') {
            $daftarBerkasTes += 'test/struk_ukuran_font_escpos_test.dart'
        }
        if (Test-Path -LiteralPath 'test\dapur_resep_batch_dan_shift_lintas_hari_test.dart') {
            $daftarBerkasTes += 'test/dapur_resep_batch_dan_shift_lintas_hari_test.dart'
        }
        foreach ($vk in $varianList) {
            Write-Host "   -> Menguji kontrak varian [$vk] ($($daftarBerkasTes.Count) suite)..." -ForegroundColor Cyan
            $testCode = Invoke-NativeCommand -AllowNonZeroExit -Command {
                & $flutterExe test --reporter expanded --dart-define=EBISNIS_VARIANT=$vk @daftarBerkasTes
            }
            if ($testCode -ne 0) {
                throw "Flutter test varian $vk gagal! Periksa rincian baris gagal [E] di atas. (exit code: $testCode)"
            }
        }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "`n[1/5] Melewati Flutter test (-SkipTests aktif)." -ForegroundColor DarkGray
}

# ============================================================================
# [2/5] Build Kedua Varian Sekaligus via build_semua_varian.ps1
# ============================================================================
Write-Host "`n[2/5] Mem-build varian ($daftarVarian) untuk versi v$versi+$buildNo..." -ForegroundColor Yellow
$buildScript = Join-Path $repoRoot 'apps\ebisnis\tool\build_semua_varian.ps1'
$buildArgs = @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-File', $buildScript,
    '-Hanya', $daftarVarian
)
if (-not $bangunAndroid) { $buildArgs += '-SkipAndroid' }
if (-not $bangunWindows) { $buildArgs += '-SkipWindows' }
if ($bangunWindows -and $izinkanUnsignedWin) { $buildArgs += '-IzinkanUnsignedWindows' }
if ($bangunAndroid -and $izinkanDebugApk)    { $buildArgs += '-IzinkanDebugSigning' }

Invoke-NativeCommand -ErrorMessage "Build varian ($daftarVarian) gagal." -Command {
    & powershell @buildArgs
} | Out-Null

# Siapkan penamaan APK ber-versi & berkas SHA-256 per varian
$artefakPerVarian = @{}
foreach ($vk in $varianList) {
    $m = $metaVarian[$vk]
    $listBerkas = @()
    $infoArtefak = @()

    if ($bangunWindows) {
        $exePath = Join-Path $artifactDir $m.SetupName
        if (-not (Test-Path -LiteralPath $exePath)) {
            throw "Installer Windows tidak ditemukan: $exePath"
        }
        $exeShaPath = "$exePath.sha256.txt"
        $hExe = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash.ToLower()
        [System.IO.File]::WriteAllText($exeShaPath, "$hExe  $($m.SetupName)`r`n", [System.Text.Encoding]::ASCII)
        $listBerkas += $exePath, $exeShaPath
        $infoArtefak += [pscustomobject]@{
            Platform = 'Windows Desktop (.exe)'
            Nama     = $m.SetupName
            Ukuran   = "{0:N2} MB" -f ((Get-Item -LiteralPath $exePath).Length / 1MB)
            Sha256   = $hExe
            Url      = "https://github.com/$Repo/releases/download/$($m.Tag)/$($m.SetupName)"
        }
    }

    if ($bangunAndroid) {
        $rawApkPath = Join-Path $artifactDir $m.RawApk
        $outApkPath = Join-Path $artifactDir $m.OutApk
        if (-not (Test-Path -LiteralPath $rawApkPath)) {
            throw "APK Android tidak ditemukan: $rawApkPath"
        }
        Copy-Item -LiteralPath $rawApkPath -Destination $outApkPath -Force
        $apkShaPath = "$outApkPath.sha256.txt"
        $hApk = (Get-FileHash -LiteralPath $outApkPath -Algorithm SHA256).Hash.ToLower()
        [System.IO.File]::WriteAllText($apkShaPath, "$hApk  $($m.OutApk)`r`n", [System.Text.Encoding]::ASCII)
        $listBerkas += $outApkPath, $apkShaPath
        $infoArtefak += [pscustomobject]@{
            Platform = 'Android Tablet/HP (.apk)'
            Nama     = $m.OutApk
            Ukuran   = "{0:N2} MB" -f ((Get-Item -LiteralPath $outApkPath).Length / 1MB)
            Sha256   = $hApk
            Url      = "https://github.com/$Repo/releases/download/$($m.Tag)/$($m.OutApk)"
        }
    }

    $artefakPerVarian[$vk] = [pscustomobject]@{
        UploadPaths = $listBerkas
        Ringkasan   = $infoArtefak
    }
}

# ============================================================================
# [3/5] Siapkan Berkas Catatan Rilis
# ============================================================================
Write-Host "`n[3/5] Menyiapkan catatan rilis ($daftarVarian)..." -ForegroundColor Yellow
$slugCatatan = ($varianList -join "_")
$notesRelPath = "RELEASE_NOTES_${slugCatatan}_v$versi.md"
$notesPath    = Join-Path $repoRoot $notesRelPath

$barisTabelMd = @()
foreach ($vk in $varianList) {
    $m = $metaVarian[$vk]
    foreach ($a in $artefakPerVarian[$vk].Ringkasan) {
        $barisTabelMd += "| **$($m.Nama)** | $($a.Platform) | ``$($a.Nama)`` | $($a.Ukuran) | ``$($a.Sha256)`` |"
    }
}
$blokCatatan = if ([string]::IsNullOrWhiteSpace($Catatan)) { '' } else { "`r`n### Catatan Tambahan`r`n- $($Catatan.Trim())`r`n" }

$notesContent = @"
## Rilis ($daftarVarian) v$versi (build $buildNo)
$blokCatatan
### Pembaruan & Perbaikan Utama
1. **Struktur menu sidebar kini MENGIKUTI grid Hak Akses Pedagang (Pengaturan Grup Pengguna)**:
   - Login **role apotik** pada aplikasi TokoQu & KantinQu Mabda sebelumnya menampilkan menu POS generik (*Self Order / QR Menu, Otomasi Shift Kasir, Satuan / UOM, Distribusi & Pengiriman, Produksi*) padahal seluruh kunci POS peran itu dimatikan di grid, dan menu Apotik yang dicentang justru tidak tampil.
   - Kini menu yang muncul hanya yang dicentang admin: grup **Apotik & Farmasi** (Dashboard Apotik, Kasir Apotik, Obat & Persediaan, Laporan Apotik) beserta tab di dalamnya (Formularium, Batch & Kedaluwarsa, Penerimaan PBF, Stok Opname, Retur Obat).
2. **Menu yang belum terdaftar di katalog server kini FAIL-CLOSED** (kunci tidak dikirim server = tidak boleh tampil), sama persis dengan drawer Android. Sebelumnya kunci yang hilang dianggap "boleh", sehingga menu pengelola toko bocor ke setiap peran; kini hanya Pengelola/Supervisor/Admin yang melihatnya.
3. **Grup "Apotik & Farmasi" hanya tampil untuk peran yang memegang minimal satu hak farmasi/medis** (*apotik_kasir, apotik_resep, apotik_racikan, apotik_formularium, apotik_batch, apotik_pengadaan, apotik_stok_opname, apotik_retur, apotik_narkotika, apotik_laporan, emedik_**). Kasir TokoQu/KantinQu tidak lagi melihat Dashboard Apotik kosong.
4. **Capaian rilis sebelumnya tetap disertakan penuh**: perbaikan ringkasan Stok Opname (Lebih/Kurang/Nilai Selisih), qty fisik menolak kode/barcode produk, tombol Kas / Tutup Kas selalu aktif, serta Cetak Struk & Rekap via Bluetooth Thermal ESC/POS (58mm & 80mm) dari tablet Android.
5. **Catatan data**: masker *kode produk ganda* (beberapa produk berbeda memakai kode yang sama, mis. 101528) sedang ditelusuri agar nama produk tidak tertukar saat pencarian/scan.

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
|$($barisTabelMd -join "`r`n")
"@
[System.IO.File]::WriteAllText($notesPath, $notesContent, (New-Object System.Text.UTF8Encoding($false)))

# ============================================================================
# [4/5] Commit & Push ke GitHub
# ============================================================================
if (-not $SkipPush) {
    Write-Host "`n[4/5] Menyinkronkan commit ke GitHub..." -ForegroundColor Yellow
    $pathsToAdd = @('apps', 'packages', $notesRelPath)
    if (Test-Path -LiteralPath (Join-Path $repoRoot 'build_albahjah_nahl.bat')) {
        $pathsToAdd += 'build_albahjah_nahl.bat'
    }
    if (Test-Path -LiteralPath (Join-Path $repoRoot 'mabda.bat')) {
        $pathsToAdd += 'mabda.bat'
    }

    Invoke-NativeCommand -ErrorMessage 'git add gagal.' -Command {
        & git -c core.safecrlf=false add -- @pathsToAdd
    } | Out-Null

    $diffExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command { & git diff --cached --quiet }
    if ($diffExit -eq 1) {
        $pesanCommit = if ([string]::IsNullOrWhiteSpace($Catatan)) {
            "release($daftarVarian): v$versi+$buildNo struktur menu sidebar mengikuti Hak Akses Pedagang (role apotik Mabda tidak lagi melihat menu POS generik; grup Apotik & Farmasi tampil sesuai centang) (exe+apk)"
        } else {
            "release($daftarVarian): v$versi+$buildNo $($Catatan.Trim())"
        }
        Invoke-NativeCommand -ErrorMessage 'git commit gagal.' -Command {
            & git commit -m $pesanCommit
        } | Out-Null
    } elseif ($diffExit -ne 0) {
        throw "Pemeriksaan git diff --cached gagal (exit code: $diffExit)."
    } else {
        Write-Host "Tidak ada perubahan kode baru untuk di-commit (working tree bersih)." -ForegroundColor DarkGray
    }

    $branchRes = Invoke-NativeCapture -Command { & git branch --show-current }
    $branch = $branchRes.Output
    if ([string]::IsNullOrEmpty($branch)) { throw 'Branch Git aktif tidak terdeteksi.' }

    $pushExit = Invoke-NativeCommand -AllowNonZeroExit -Command { & git push origin $branch }
    if ($pushExit -ne 0) {
        Write-Host "Push langsung ditolak remote; menjalankan git pull --rebase --autostash..." -ForegroundColor Yellow
        Invoke-NativeCommand -ErrorMessage 'git pull --rebase gagal.' -Command {
            & git pull --rebase --autostash origin $branch
        } | Out-Null
        Invoke-NativeCommand -ErrorMessage "git push ke origin/$branch gagal." -Command {
            & git push origin $branch
        } | Out-Null
    }

    # ========================================================================
    # [5/5] Publikasikan GitHub Release Terisolasi per Kanal Varian (3x Retry)
    # ========================================================================
    Write-Host "`n[5/5] Mengunggah artefak (.exe + .apk) ke kanal GitHub Release masing-masing varian..." -ForegroundColor Yellow
    foreach ($vk in $varianList) {
        $m = $metaVarian[$vk]
        $tagVarian = $m.Tag
        $uploads   = $artefakPerVarian[$vk].UploadPaths

        $viewExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
            & $ghExe release view $tagVarian --repo $Repo
        }
        if ($viewExit -eq 0) {
            Write-Host "   -> Memperbarui rilis $tagVarian ($($uploads.Count) berkas)..." -ForegroundColor Cyan
            Invoke-GhReleaseWithRetry -Label "Upload rilis $tagVarian" -Action {
                & $ghExe release upload $tagVarian @uploads --clobber --repo $Repo
            }
            Invoke-GhReleaseWithRetry -Label "Edit catatan rilis $tagVarian" -Action {
                & $ghExe release edit $tagVarian --title $m.Title --notes-file $notesPath --repo $Repo
            }
        } else {
            Write-Host "   -> Membuat rilis baru $tagVarian ($($uploads.Count) berkas)..." -ForegroundColor Cyan
            Invoke-GhReleaseWithRetry -Label "Buat rilis $tagVarian" -Action {
                & $ghExe release create $tagVarian @uploads --target $branch --title $m.Title --notes-file $notesPath --repo $Repo
            }
        }

        $verifyRel = Invoke-NativeCapture -Command {
            & $ghExe release view $tagVarian --repo $Repo --json url,tagName
        }
        if ($verifyRel.ExitCode -ne 0) {
            throw "Verifikasi pasca-upload gagal untuk GitHub Release $tagVarian."
        }

        # --- VERIFIKASI ARSIP TERUNGGAH = VERSI TERBARU (bukan sisa rilis lama) ---
        # Keluhan lapangan: pengguna mengunduh dari GitHub tetapi masih mendapat versi lama.
        # Pastikan: (1) tag rilis memang versi terbaru yang baru di-build;
        #           (2) setiap aset ada & ukurannya sama dengan file lokal (bukan 0 byte / setengah upload).
        # CATATAN: `gh release view --json assets --jq ...` TIDAK selalu ada (butuh gh >= 2.x
        # dgn dukungan --jq); di lapangan perintah itu gagal dan build menggantung di tahap ini
        # padahal unggahan SUDAH sukses (v1.34.168 build 334). Karena itu sekarang tiga lapis:
        #   (1) gh api (REST) -- tersedia luas, hasil JSON di-parse PowerShell;
        #   (2) fallback gh release view --json assets (tanpa --jq);
        #   (3) fallback web URL HTML /releases/tag/<tag> (regex ukuran) -- paling buruk.
        $asetRemote = @{}
        $errVerif = @()

        function _VerifAmbilAsetDariJsonText([string]$jsonText) {
            $map = @{}
            if ([string]::IsNullOrWhiteSpace($jsonText)) { return $map }
            try {
                $obj = $jsonText | ConvertFrom-Json
                $daftar = $null
                if ($obj -is [System.Array]) { $daftar = $obj }
                elseif ($obj.PSObject.Properties.Name -contains 'assets') { $daftar = $obj.assets }
                foreach ($it in $daftar) {
                    if ($null -eq $it) { continue }
                    $nm = [string]$it.name
                    $sz = $it.size
                    if ($nm -and $null -ne $sz) { $map[$nm] = [int64]$sz }
                }
            } catch { }
            return $map
        }

        # Lapis 1: GitHub REST API via `gh api` (aman di semua versi gh).
        $apiRes = Invoke-NativeCapture -Command {
            & $ghExe api "repos/$Repo/releases/tags/$tagVarian"
        }
        if ($apiRes.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($apiRes.Output)) {
            $asetRemote = _VerifAmbilAsetDariJsonText $apiRes.Output
            if ($asetRemote.Count -eq 0) { $errVerif += 'gh api: JSON tidak memuat assets' }
        } else {
            $errVerif += "gh api (exit $($apiRes.ExitCode))"
        }

        # Lapis 2: `gh release view --json assets` (tanpa --jq supaya tidak tergantung dukungan jq).
        if ($asetRemote.Count -eq 0) {
            $jv = Invoke-NativeCapture -Command {
                & $ghExe release view $tagVarian --repo $Repo --json assets
            }
            if ($jv.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($jv.Output)) {
                $asetRemote = _VerifAmbilAsetDariJsonText $jv.Output
                if ($asetRemote.Count -eq 0) { $errVerif += 'gh release view: JSON tidak memuat assets' }
            } else {
                $errVerif += "gh release view --json assets (exit $($jv.ExitCode))"
            }
        }

        # Lapis 3: halaman web rilis (paling akhir) — baca nama berkas & ukuran dari HTML.
        if ($asetRemote.Count -eq 0) {
            try {
                $htmlUrl = "https://github.com/$Repo/releases/expanded_assets/$tagVarian"
                $html = (Invoke-WebRequest -Uri $htmlUrl -UseBasicParsing -TimeoutSec 60).Content
                foreach ($m in [regex]::Matches($html, '(?s)href="[^"]*/releases/download/[^"]*/([^"/]+)"[^>]*>.*?([0-9.]+\s*(?:MB|KB|GB))')) {
                    $nm = [System.Uri]::UnescapeDataString($m.Groups[1].Value)
                    $teks = $m.Groups[2].Value.Trim()
                    if ($teks -match '([0-9.]+)\s*(KB|MB|GB)') {
                        $angka = [double]$Matches[1]
                        $kali = switch ($Matches[2]) { 'KB' { 1KB } 'MB' { 1MB } default { 1GB } }
                        $asetRemote[$nm] = [int64]($angka * $kali)
                    }
                }
                if ($asetRemote.Count -eq 0) { $errVerif += 'halaman web rilis: pola aset tidak terbaca' }
            } catch {
                $errVerif += "halaman web rilis: $($_.Exception.Message)"
            }
        }

        if ($asetRemote.Count -eq 0) {
            throw "Gagal membaca daftar aset rilis $tagVarian. Langkah: $($errVerif -join '; ')"
        }
        foreach ($a in $artefakPerVarian[$vk].Ringkasan) {
            if (-not $asetRemote.ContainsKey($a.Nama)) {
                throw "Aset '$($a.Nama)' TIDAK ADA di GitHub Release $tagVarian — upload versi $versi gagal."
            }
            $ukuranLokal = (Get-Item -LiteralPath (Join-Path $artifactDir $a.Nama) -ErrorAction SilentlyContinue).Length
            $ukuranRemote = [int64]$asetRemote[$a.Nama]
            if ($ukuranLokal -and $ukuranRemote -gt 0) {
                # Toleransi tipe ukuran HTML (MB dibulatkan 2 desimal) -> beda maks 1%.
                $beda = [Math]::Abs($ukuranLokal - $ukuranRemote)
                $toler = [Math]::Max(1MB * 0.02, $ukuranLokal * 0.01)
                if ($beda -gt $toler) {
                    throw "Ukuran aset '$($a.Nama)' di GitHub ($ukuranRemote byte) BEDA dengan file lokal ($ukuranLokal byte) — upload belum selesai/terpotong. Ulangi build."
                }
            }
        }
        Write-Host "   -> Terverifikasi: tag $tagVarian memuat $($artefakPerVarian[$vk].Ringkasan.Count) berkas versi $versi (ukuran cocok)." -ForegroundColor Green
    }
} else {
    Write-Host "`n[4/5] Melewati git commit & push (-SkipPush aktif)." -ForegroundColor DarkGray
    Write-Host "[5/5] Melewati unggah GitHub Release (-SkipPush aktif)." -ForegroundColor DarkGray
}

$blokLinkWa = @()
foreach ($vk in $varianList) {
    $m = $metaVarian[$vk]
    $blokLinkWa += "*$($m.Nama) - Versi $versi (build $buildNo)*:"
    foreach ($a in $artefakPerVarian[$vk].Ringkasan) {
        $blokLinkWa += "- $($a.Platform) ($($a.Ukuran)):`r`n  $($a.Url)"
    }
    $blokLinkWa += ""
}
$teksLinkWa = ($blokLinkWa -join "`r`n").Trim()

if ($hanyaMabda) {
    # Build khusus Mabda: draf WA tidak membahas Stok Opname Al-Bahjah.
    $waText = @"
Assalamu'alaikum warahmatullahi wabarakatuh,

Alhamdulillah aplikasi *TokoQu & KantinQu Mabda* (Pondok Pesantren Mabda
Al-Bahjah Bogor) versi *$versi (build $buildNo)* sudah siap.

*Link Unduhan*:
$teksLinkWa

*Cara Pasang*:
- *Windows*: tutup aplikasi bila sedang terbuka, lalu jalankan file *Setup .exe*
  di atas sampai selesai.
- *Android (tablet/HP)*: unduh file *.apk* lalu buka untuk memasang pembaruan.

*Alamat server bawaan*: https://mabda-bogor.albahjah.or.id/mabda
(akun kasir/admin dibuatkan oleh pengelola pondok).

*Yang sudah tersedia*: data produk TokoQu & KantinQu (1.292 item) sudah masuk
ke database, jadi tinggal atur stok awal lewat menu *Stok Opname* atau
*Kulakan/Pengadaan*, lalu transaksi kasir bisa langsung dipakai.

Silakan dicoba, dan bila ada yang perlu disesuaikan mohon kabari kami.
Jazakumullahu khairan.
"@
} else {
$waText = @"
Wa'alaikumussalam warahmatullahi wabarakatuh,
Terima kasih atas laporan dan tangkapan layarnya terkait *Stok Opname* (ringkasan angka yang tidak sesuai serta kolom nama produk yang tampil kode). Alhamdulillah sudah kami periksa menyeluruh dan kami perbaiki. Berikut penjelasannya:

1. *Mengapa angka ringkasan di Proses Stok Opname tidak sesuai?*
- Di dokumen DSO/1/202612/0004 tertulis *Lebih +4, Kurang 4, Estimasi Nilai Selisih Rp 4*, padahal rinciannya *+4 pcs dengan nilai Rp 22.650*.
- Penyebabnya: saat sistem menghitung ulang ringkasan, angka "Kurang" dan "Nilai Selisih" ikut terbaca dari angka "Lebih"; selain itu untuk dokumen yang sudah *Disetujui* perhitungannya tidak ikut diperbarui.

2. *Yang sudah kami perbaiki (di server — sudah aktif)*:
- Ringkasan dihitung ulang dengan benar, termasuk untuk dokumen yang sudah *Disetujui / terkunci* (isinya tidak diubah, hanya angka ringkasannya).
- Angka dokumen yang terlanjur tersimpan salah ikut dikoreksi, misalnya:
   • DSO/1/202612/0004 → Lebih +4, Kurang 0, Nilai Selisih Rp 22.649,6
   • DSO/1/202612/0005 → Lebih +682, Kurang 60, Nilai Selisih Rp 1.791.959,9
- *Qty fisik tidak bisa lagi terisi kode/barcode produk*: kolom hanya menerima angka, dan bila angka qty sama persis dengan kode/barcode produk (biasanya scanner salah kolom) sistem menolak dan memberi peringatan — jadi selisih tidak bisa melambung lagi.
- Karena qty sudah tersimpan benar sejak tahap awal, petugas tidak perlu mengisi ulang angka di tahap *Bandingkan / Adjustment*. Bila qty diubah, cukup cetak ulang *Daftar Selisih* sebelum menekan *Setujui*.

3. *Kolom Nama Produk tampil angka/kode (Mas Rakhmat)*:
- Di data sistem namanya sudah benar (contoh: 101528 = ASTOR SINGLES 12,5 GR). Namun kami menemukan *beberapa produk berbeda memakai kode yang sama* (mis. 101528 dipakai lebih dari satu produk), sehingga bisa muncul kode/produk tertukar di layar. Ini sedang kami rapikan bersama tim.
- Mohon bantuannya mengirim foto layar + nama produk yang tampil aneh agar cepat kami telusuri.

4. *Langkah mudah di toko*:
- Aplikasi *Desktop Windows (.exe)* dan *Tablet/HP Android (.apk)* terbaru ada di tautan berikut — silakan perbarui.
- Setelah itu *tutup lalu buka lagi* menu *Stok Opname / Proses Stok Opname* (atau keluar-masuk aplikasi).
- Tidak ada data riwayat yang dihapus — kami hanya membetulkan angka ringkasannya.

5. *Link Update Aplikasi Resmi (Versi $versi build $buildNo)*:
$teksLinkWa

*Cara Update Aplikasi*:
- *Komputer / Laptop Windows*: Klik tombol *Perbarui Otomatis* di bagian bawah aplikasi, atau tutup aplikasi POS lalu jalankan file *Setup .exe* di atas sampai selesai.
- *Tablet / HP Android*: Unduh file *.apk* dari tautan di atas lalu buka untuk memasang pembaruan.

Silakan dicek ulang setelah pembaruan. Apabila masih ada yang belum sesuai, mohon kabari kembali. Jazakumullahu khairan.
"@
}

$waFile    = Join-Path $repoRoot ".tmp-wa-reply-$(($varianList -join '-')).txt"
$waDocFile = Join-Path $repoRoot 'WA_BALASAN_STOK_OPNAME.txt'
[System.IO.File]::WriteAllText($waFile, $waText, (New-Object System.Text.UTF8Encoding($false)))
[System.IO.File]::WriteAllText($waDocFile, $waText, (New-Object System.Text.UTF8Encoding($false)))
try { Set-Clipboard -Value $waText } catch {}

Write-Host "`n============================================================================" -ForegroundColor Green
foreach ($vk in $varianList) {
    $m = $metaVarian[$vk]
    Write-Host "  [$($m.Nama)] https://github.com/$Repo/releases/tag/$($m.Tag)" -ForegroundColor Green
    foreach ($a in $artefakPerVarian[$vk].Ringkasan) {
        Write-Host "    -> $($a.Url) ($($a.Ukuran))" -ForegroundColor Green
    }
}
Write-Host "============================================================================`n" -ForegroundColor Green
Write-Host $waText
