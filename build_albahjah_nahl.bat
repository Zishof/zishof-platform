<# :
@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS - AUTOMATED DUAL VARIANT BUILD ^& GITHUB PUBLISHER (v4)
echo   Varian : albahjah (Al-Bahjah POS) ^& nahl (TokoQu Al-Bahjah An Nahl)
echo   Target : Windows Installer (.exe) + Android Tablet/HP (.apk) Versi Seragam
echo ============================================================================
set "AIS_BUILD_ARGS=%*"
set "AIS_SCRIPT_PATH=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:AIS_SCRIPT_PATH, [System.Text.Encoding]::UTF8); $sb = [ScriptBlock]::Create($raw); if ([string]::IsNullOrWhiteSpace($env:AIS_BUILD_ARGS)) { & $sb } else { Invoke-Expression ('& $sb ' + $env:AIS_BUILD_ARGS) }"
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Proses build/publish Al-Bahjah ^& An-Nahl berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SUKSES] Build ^& Publish Al-Bahjah + An-Nahl selesai! Draf WA tersimpan di .tmp-wa-reply-albahjah-nahl.txt ^(dan disalin ke Clipboard^).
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
$asing = $varianList | Where-Object { @('albahjah', 'nahl') -notcontains $_ }
if ($asing) {
    throw "Skrip ini dikhususkan untuk varian 'albahjah' dan 'nahl'. Varian tidak valid: $($asing -join ', ')"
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
    if ($t -match '^(?:albahjah-v|nahl-v|pos-desktop-v|v)(1\.\d+\.\d+)(?:-build(\d+))?') {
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
Write-Host "`n[3/5] Menyiapkan catatan rilis Al-Bahjah & An-Nahl..." -ForegroundColor Yellow
$notesRelPath = "RELEASE_NOTES_albahjah_nahl_v$versi.md"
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
## Rilis Serentak Al-Bahjah POS & TokoQu Al-Bahjah An Nahl v$versi (build $buildNo)
$blokCatatan
### Pembaruan & Perbaikan Utama
1. **Cetak Struk, Laporan Tutup Kas & Rekap Item via Bluetooth Thermal Langsung dari Tablet Android**:
   - Menambahkan dukungan native **Bluetooth Thermal ESC/POS (RFCOMM SPP 58mm & 80mm)** langsung di dalam aplikasi Tablet/HP Android tanpa plugin atau aplikasi perantara, mencakup **Cetak Struk**, **Cetak Tiket Dapur**, **Faktur Retur**, **Laporan Tutup Kas**, dan **Rekap Penjualan Item Harian**.
   - Menambahkan kartu **Printer Struk & Laci Kasir (Bluetooth / Tablet)** pada *Konfigurasi -> Identitas Mesin* lengkap dengan pemilih perangkat *paired*, ukuran kertas, buka laci otomatis, tombol **Tes Cetak Struk**, serta dialog pilih cepat Bluetooth saat menekan *Cetak Struk*.
2. **Penyaring Hierarkis Cabang / Unit (Cirebon 1) & Banin / Banat (Perempuan) pada Pelanggan & Saldo Voucher**:
   - Menambahkan filter **Cabang / Unit**, filter **Banin / Banat (Perempuan)**, serta tombol pintas **Pejuang Banat Cirebon 1** pada *Pelanggan -> Saldo Voucher*, *Data Member*, dan *Template Topup Voucher* sehingga perhitungan total **Saldo Voucher Pejuang** murni menghitung Pejuang Banat di Cirebon 1 (termasuk yang tergabung pada divisi turunan di bawah Cabang Cirebon 1).
3. **Isolasi Sidebar Varian POS & Paritas Penuh Desktop + Android**:
   - Menyembunyikan grup menu lintas-produk (*Apotik & Farmasi*, *MitraInap*, *Inventory & Sales*) dari binary POS Al-Bahjah & An-Nahl serta menyeragamkan nomor versi `.exe` dan `.apk` pada kanal auto-update terisolasi (`albahjah-v*` dan `nahl-v*`).

### Daftar Artefak & Checksum SHA-256
| Varian | Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :--- | :---: | :--- |
$($barisTabelMd -join "`r`n")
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

    Invoke-NativeCommand -ErrorMessage 'git add gagal.' -Command {
        & git -c core.safecrlf=false add -- @pathsToAdd
    } | Out-Null

    $diffExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command { & git diff --cached --quiet }
    if ($diffExit -eq 1) {
        $pesanCommit = if ([string]::IsNullOrWhiteSpace($Catatan)) {
            "release(albahjah,nahl): v$versi+$buildNo cetak printer bluetooth tablet langsung, filter pejuang banat cirebon 1 & rilis exe+apk"
        } else {
            "release(albahjah,nahl): v$versi+$buildNo $($Catatan.Trim())"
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
    # [5/5] Publikasikan GitHub Release Terisolasi per Kanal Varian
    # ========================================================================
    Write-Host "`n[5/5] Mengunggah artefak ke kanal GitHub Release masing-masing varian..." -ForegroundColor Yellow
    foreach ($vk in $varianList) {
        $m = $metaVarian[$vk]
        $tagVarian = $m.Tag
        $uploads   = $artefakPerVarian[$vk].UploadPaths

        $viewExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
            & $ghExe release view $tagVarian --repo $Repo
        }
        if ($viewExit -eq 0) {
            Write-Host "   -> Memperbarui rilis $tagVarian ($($uploads.Count) berkas)..." -ForegroundColor Cyan
            Invoke-NativeCommand -ErrorMessage "Upload ulang $tagVarian gagal." -Command {
                & $ghExe release upload $tagVarian @uploads --clobber --repo $Repo
            } | Out-Null
            Invoke-NativeCommand -ErrorMessage "Edit catatan rilis $tagVarian gagal." -Command {
                & $ghExe release edit $tagVarian --title $m.Title --notes-file $notesPath --repo $Repo
            } | Out-Null
        } else {
            Write-Host "   -> Membuat rilis baru $tagVarian ($($uploads.Count) berkas)..." -ForegroundColor Cyan
            Invoke-NativeCommand -ErrorMessage "Pembuatan rilis $tagVarian gagal." -Command {
                & $ghExe release create $tagVarian @uploads --target $branch --title $m.Title --notes-file $notesPath --repo $Repo
            } | Out-Null
        }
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

$waText = @"
Wa'alaikumussalam warahmatullahi wabarakatuh Ustadz Fikri,
Alhamdulillah sudah kami tambahkan dukungan *Cetak Struk Bluetooth Langsung dari Tablet* beserta filter khusus *Pejuang Banat Cirebon 1* pada rilis terbaru *Al-Bahjah POS* & *TokoQu Al-Bahjah An Nahl - Versi $versi (build $buildNo)*:

1. *Cetak Struk Printer Bluetooth Langsung dari Tablet (Tanpa Aplikasi Tambahan)*
- Kendala tombol *Cetak Struk* di tablet yang sebelumnya belum merespons sudah diperbaiki, dan sekarang aplikasi mendukung koneksi *Bluetooth Thermal Langsung* untuk Cetak Struk, Tiket Dapur, Laporan Tutup Kas, maupun Rekap Penjualan Item.
- *Cara Setting di Tablet*:
  a) Nyalakan printer Bluetooth lalu *pairing* sekali saja di Pengaturan Bluetooth Tablet (PIN standar biasanya `0000` atau `1234`).
  b) Buka aplikasi POS di Tablet -> masuk ke menu *Konfigurasi -> Identitas Mesin* -> gulir ke bagian bawah *Printer Struk & Laci Kasir (Bluetooth / Tablet)*.
  c) Ketuk *Muat / Izinkan Bluetooth* -> pilih nama printer Bluetooth & ukuran kertas (*58 mm* atau *80 mm*) -> ketuk *Simpan Pengaturan Printer* lalu uji dengan tombol *Tes Cetak Struk*.
  d) Setelah tersimpan, setiap selesai transaksi kasir cukup tekan *Cetak Struk* dan kertas langsung tercetak.

2. *Filter Member & Saldo Voucher Khusus Pejuang Cirebon 1 - Banat (Perempuan)*
- Di menu *Pelanggan -> Saldo Voucher*, *Data Member*, serta *Topup (Template Excel)* kini sudah tersedia filter *Cabang / Unit (Cirebon 1)*, filter *Banin / Banat (Perempuan)*, serta tombol pintas *Pejuang Banat Cirebon 1*.
- Saat tombol *Pejuang Banat Cirebon 1* diklik, angka *Total Saldo Voucher Pejuang* beserta ekspor PDF/Excel otomatis murni menghitung Pejuang Banat di Cirebon 1 saja.

3. *Link Download Resmi (Desktop Windows .exe & Tablet Android .apk - Versi Seragam)*:
$teksLinkWa

*(Untuk link uji coba LMS Desktop bahan pertemuan Pontren, segera kami susulkan secara terpisah ya Ustadz).*

Jazakumullahu khairan Ustadz.
"@

$waFile = Join-Path $repoRoot '.tmp-wa-reply-albahjah-nahl.txt'
[System.IO.File]::WriteAllText($waFile, $waText, (New-Object System.Text.UTF8Encoding($false)))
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
