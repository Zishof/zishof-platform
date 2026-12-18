<# :
@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS - AUTOMATED APK BUILD ^& GITHUB PUBLISHER (VARIAN DKB)
echo   Mode   : Android APK (Otomatis Samakan Versi dengan *.exe)
echo   Varian : abchicken / dkb (https://dkb.ebisnis.id/dkb/)
echo ============================================================================
set "AIS_BUILD_ARGS=%*"
set "AIS_SCRIPT_PATH=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:AIS_SCRIPT_PATH, [System.Text.Encoding]::UTF8); $sb = [ScriptBlock]::Create($raw); if ([string]::IsNullOrWhiteSpace($env:AIS_BUILD_ARGS)) { & $sb } else { Invoke-Expression ('& $sb ' + $env:AIS_BUILD_ARGS) }"
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo.
    echo [GAGAL] Proses build/publish DKB berhenti dengan kode error %EXIT_CODE%.
    exit /b %EXIT_CODE%
)
echo.
echo [SUKSES] Build ^& Publish GitHub DKB selesai! Draf WA tersimpan di .tmp-wa-reply-dkb.txt ^(dan disalin ke Clipboard^).
exit /b 0
#>

param(
    [switch]$OnlyApk = $true,
    [switch]$OnlyExe,
    [switch]$SkipWindows,
    [switch]$SkipAndroid,
    [switch]$SyncExe = $true,
    [switch]$NoBump = $true,
    [switch]$ForceBump,
    [string]$Versi = '',
    [string]$Catatan = '',
    [switch]$AllowUnsigned,
    [switch]$RequireSigned,
    [switch]$ForceRebuild = $true,
    [switch]$SkipTests,
    [switch]$SkipPush,
    [string]$Repo = 'Zishof/zishof-platform'
)

$ErrorActionPreference = 'Stop'

# Helper aman memanggil executable native (git, gh, flutter) di Windows PowerShell 5.1
function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$Command,
        [string]$ErrorMessage = 'Perintah eksternal gagal dijalankan.',
        [switch]$AllowNonZeroExit,
        [switch]$Quiet
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($Quiet) {
            & $Command *> $null
        } else {
            & $Command | Out-Host
        }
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
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$Command
    )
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
        $relRaw = Get-Content -LiteralPath $relFile -Raw -ErrorAction SilentlyContinue
        if ($relRaw -match 'JAVA_VERSION="1\.(\d+)') { return [int]$Matches[1] }
        if ($relRaw -match 'JAVA_VERSION="(\d+)')    { return [int]$Matches[1] }
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $verLines = & $javaExe -version 2>&1
    } finally {
        $ErrorActionPreference = $prevEap
    }
    $combined = ($verLines -join ' ')
    if ($combined -match 'version "1\.(\d+)') { return [int]$Matches[1] }
    if ($combined -match 'version "(\d+)')    { return [int]$Matches[1] }
    return 0
}

$repoRoot = (Get-Location).Path
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'))) {
    $repoRoot = 'C:\opt\CodeBaseDesktopDanMobile'
}
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'))) {
    throw "Direktori repo tidak valid (apps\ebisnis\pubspec.yaml tidak ditemukan di $repoRoot)."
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

if (-not $SkipPush) {
    $authCheck = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & $ghExe auth status
    }
    if ($authCheck -ne 0) {
        throw 'GitHub CLI belum login. Jalankan "gh auth login" terlebih dahulu sebelum build & upload ke GitHub.'
    }
}

# Resolusi target platform (.exe dan/atau .apk)
if ($OnlyExe.IsPresent) {
    $bangunWindows = $true
    $bangunAndroid = $false
} elseif ($SkipWindows.IsPresent -or ($OnlyApk.IsPresent -and (-not $OnlyExe.IsPresent))) {
    $bangunWindows = $false
    $bangunAndroid = -not $SkipAndroid.IsPresent
} else {
    $bangunWindows = -not $SkipWindows.IsPresent
    $bangunAndroid = -not $SkipAndroid.IsPresent
}
if (-not $bangunWindows -and -not $bangunAndroid) {
    throw 'Tidak ada target platform yang dipilih (Windows dan Android sama-sama dilewati).'
}

# Auto-deteksi Android SDK & JDK 17/21 bila membangun APK Android
# (Penting agar Gradle 8.13 + AGP 8.7.0 serta verify_apk_signing.ps1 menemukan apksigner.bat & JDK 17+)
if ($bangunAndroid) {
    $flutterJdkSetting = ''
    $sdkCandidates = @()
    if ($env:ANDROID_SDK_ROOT) { $sdkCandidates += $env:ANDROID_SDK_ROOT }
    if ($env:ANDROID_HOME)     { $sdkCandidates += $env:ANDROID_HOME }

    $localPropsPath = Join-Path $repoRoot 'apps\ebisnis\android\local.properties'
    if (Test-Path -LiteralPath $localPropsPath) {
        foreach ($lpLine in (Get-Content -LiteralPath $localPropsPath -ErrorAction SilentlyContinue)) {
            if ($lpLine -match '^\s*sdk\.dir\s*=\s*(.+)$') {
                $unescapedSdk = $Matches[1].Trim() -replace '\\:', ':' -replace '\\\\', '\' -replace '/', '\'
                $sdkCandidates += $unescapedSdk
            }
        }
    }
    foreach ($fsPath in @((Join-Path $env:USERPROFILE '.flutter_settings'), (Join-Path $env:APPDATA '.flutter_settings'))) {
        if ($fsPath -and (Test-Path -LiteralPath $fsPath)) {
            try {
                $fsJson = Get-Content -LiteralPath $fsPath -Raw | ConvertFrom-Json
                if ($fsJson.'android-sdk') { $sdkCandidates += [string]$fsJson.'android-sdk' }
                if ($fsJson.'jdk-dir')     { $flutterJdkSetting = [string]$fsJson.'jdk-dir' }
            } catch {}
        }
    }
    $sdkCandidates += @(
        "$env:LOCALAPPDATA\Android\Sdk",
        'C:\opt\android-sdk',
        'C:\Android\Sdk',
        'C:\Android\sdk',
        'D:\Android\Sdk',
        'E:\Android\Sdk'
    )
    $resolvedSdk = $sdkCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if ($resolvedSdk) {
        $env:ANDROID_SDK_ROOT = $resolvedSdk
        $env:ANDROID_HOME     = $resolvedSdk
    } else {
        throw 'Android SDK tidak ditemukan. Pastikan Android SDK terpasang atau ANDROID_SDK_ROOT / android/local.properties sudah diatur.'
    }

    # Pastikan JAVA_HOME memakai JDK 17 atau JDK 21 (agar tidak bentrok dengan JDK 1.7/1.8 AIS)
    $jdkCandidates = @()
    if ($flutterJdkSetting) { $jdkCandidates += $flutterJdkSetting }
    if ($env:JAVA_HOME)     { $jdkCandidates += $env:JAVA_HOME }
    foreach ($searchRoot in @(
        'C:\Program Files\Eclipse Adoptium',
        'C:\Program Files\Java',
        'C:\Program Files\Microsoft',
        'C:\Program Files\BellSoft',
        'C:\Program Files\Zulu',
        'C:\opt'
    )) {
        if (Test-Path -LiteralPath $searchRoot) {
            $dirs17 = @(Get-ChildItem -LiteralPath $searchRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '17' } | Sort-Object Name -Descending)
            $dirs21 = @(Get-ChildItem -LiteralPath $searchRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '21' } | Sort-Object Name -Descending)
            foreach ($d in ($dirs17 + $dirs21)) { $jdkCandidates += $d.FullName }
        }
    }
    $jdkCandidates += @(
        'C:\Program Files\Android\Android Studio\jbr',
        "$env:LOCALAPPDATA\Programs\Android Studio\jbr"
    )

    $resolvedJdk = $null
    foreach ($cand in $jdkCandidates) {
        if ($cand -and (Test-Path -LiteralPath $cand)) {
            $maj = Get-JavaMajorVersion -JdkHome $cand
            if ($maj -ge 17 -and $maj -le 21) {
                $resolvedJdk = $cand
                break
            }
        }
    }
    if ($resolvedJdk) {
        $env:JAVA_HOME = $resolvedJdk
        $env:PATH      = "$(Join-Path $resolvedJdk 'bin');$env:PATH"
    }
}

$keyPropsPath       = Join-Path $repoRoot 'apps\ebisnis\android\key.properties'
$izinkanUnsignedWin = $AllowUnsigned.IsPresent -or ((-not $RequireSigned.IsPresent) -and [string]::IsNullOrWhiteSpace($env:AIS_WINDOWS_SIGNING_THUMBPRINT))
$izinkanDebugApk    = $AllowUnsigned.IsPresent -or ((-not $RequireSigned.IsPresent) -and (-not (Test-Path -LiteralPath $keyPropsPath)))

# ============================================================================
# [0/5] Sinkronisasi Versi (Samakan Versi APK dengan *.exe & GitHub Releases)
# ============================================================================
Write-Host "`n[0/5] Memeriksa versi pubspec.yaml, artefak *.exe, dan GitHub Releases ($Repo)..." -ForegroundColor Yellow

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
$headMsgRes  = Invoke-NativeCapture -Command { & git log -1 --pretty=%s }
$headSubject = $headMsgRes.Output

$maxRemoteVer   = [version]'0.0.0'
$maxRemoteBuild = 0
$prevDkbTag     = ''
$prevDkbVer     = [version]'0.0.0'
$latestExeVer   = [version]'0.0.0'
$latestExeStr   = ''
$latestExeBuild = 0
$semuaTag       = New-Object System.Collections.Generic.HashSet[string]
$remoteDkbMap   = @{}

if (-not $SkipPush) {
    Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & git fetch origin --tags --quiet
    } | Out-Null

    $relJsonRes = Invoke-NativeCapture -Command {
        & $ghExe release list --repo $Repo --limit 50 --json tagName
    }
    if ($relJsonRes.ExitCode -eq 0 -and (-not [string]::IsNullOrWhiteSpace($relJsonRes.Output))) {
        try {
            $relItems = $relJsonRes.Output | ConvertFrom-Json
            foreach ($item in $relItems) {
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

# Pindai tag rilis semver resmi (abaikan tag tanggal non-rilis selain kanal aplikasi)
$dkbTagsSorted = @()
foreach ($t in $semuaTag) {
    if ($t -match '^(?:dkb-v|abchicken-v|pos-desktop-v|albahjah-v|nahl-v|apotik-v|emedik-v|petra-v|frozenfood-v|inventory-sales-v|v)(\d+\.\d+\.\d+)(?:-build(\d+))?') {
        $tv = [version]$Matches[1]
        $tbNo = if ($Matches[2]) { [int]$Matches[2] } else { 0 }
        if ($tv -gt $maxRemoteVer)     { $maxRemoteVer = $tv }
        if ($tbNo -gt $maxRemoteBuild) { $maxRemoteBuild = $tbNo }

        if ($t -like 'dkb-v*' -or $t -like 'abchicken-v*') {
            $dkbTagsSorted += [pscustomobject]@{ Tag = $t; VerObj = $tv; VerStr = $Matches[1]; Build = $tbNo }
            if ($tv -gt $prevDkbVer) {
                $prevDkbVer = $tv
                $prevDkbTag = $t
            }
        }
    }
}

# Periksa rilis DKB terbaru di GitHub untuk melihat apakah *.exe sudah ada / *.apk belum ada
$dkbTagsSorted = @($dkbTagsSorted | Sort-Object VerObj, Build -Descending)
if ((-not $SkipPush) -and $dkbTagsSorted.Count -gt 0) {
    $topDkb = $dkbTagsSorted[0]
    $topViewRes = Invoke-NativeCapture -Command {
        & $ghExe release view $topDkb.Tag --repo $Repo --json tagName,assets
    }
    if ($topViewRes.ExitCode -eq 0 -and (-not [string]::IsNullOrWhiteSpace($topViewRes.Output))) {
        try {
            $topRelObj = $topViewRes.Output | ConvertFrom-Json
            $remoteDkbMap[$topDkb.Tag] = $topRelObj
            $hasRemoteExe = $false
            foreach ($a in $topRelObj.assets) {
                if ($a.name -like 'dkb-Setup-*.exe') { $hasRemoteExe = $true }
            }
            if ($hasRemoteExe) {
                $latestExeVer   = $topDkb.VerObj
                $latestExeStr   = $topDkb.VerStr
                $latestExeBuild = if ($topDkb.Build -gt 0) { $topDkb.Build } else { $curBuild }
            }
        } catch {}
    }
}

# Periksa juga artefak lokal dkb-Setup-*.exe di release-artifacts\semua-varian\*
$semuaVarianRoot = Join-Path $repoRoot 'apps\ebisnis\release-artifacts\semua-varian'
if (Test-Path -LiteralPath $semuaVarianRoot) {
    $localExes = @(Get-ChildItem -LiteralPath $semuaVarianRoot -Filter 'dkb-Setup-*.exe' -File -Recurse -ErrorAction SilentlyContinue)
    foreach ($fExe in $localExes) {
        if ($fExe.Name -match '^dkb-Setup-([0-9]+\.[0-9]+\.[0-9]+)\.exe$') {
            $lvStr = $Matches[1]
            $lvObj = [version]$lvStr
            if ($lvObj -gt $latestExeVer) {
                $latestExeVer   = $lvObj
                $latestExeStr   = $lvStr
                $latestExeBuild = if ($lvStr -eq $curVerStr) { $curBuild }
                                  elseif ($lvObj -eq $headVerObj) { $headBuild }
                                  else { ($curBuild, $maxRemoteBuild | Measure-Object -Maximum).Maximum }
            }
        }
    }
}

$calonTagCur = "dkb-v$curVerStr-build$curBuild"
$curLocalExe = Join-Path $repoRoot "apps\ebisnis\release-artifacts\semua-varian\$curVerStr\dkb-Setup-$curVerStr.exe"
$curHasExe   = (Test-Path -LiteralPath $curLocalExe)
$curHasRemoteApk = $false
if ($remoteDkbMap.ContainsKey($calonTagCur)) {
    foreach ($a in $remoteDkbMap[$calonTagCur].assets) {
        if ($a.name -like 'dkb-Setup-*.exe') { $curHasExe = $true }
        if ($a.name -like '*.apk')           { $curHasRemoteApk = $true }
    }
}

$dirtyCodeCheck = Invoke-NativeCapture -Command {
    & git status --porcelain -- 'apps/ebisnis/lib' 'apps/ebisnis/android' 'apps/ebisnis/installer/abchicken.iss' 'apps/ebisnis/windows' 'packages'
}
$kodeBersih = [string]::IsNullOrWhiteSpace($dirtyCodeCheck.Output)

$versiDiubah = $false
if (-not [string]::IsNullOrWhiteSpace($Versi)) {
    if ($Versi.Trim() -notmatch '^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$') {
        throw "Parameter -Versi harus berformat x.y.z+build (contoh: 2026.8.22+319). Nilai diterima: $Versi"
    }
    $targetVerStr = $Matches[1]
    $targetBuild  = [int]$Matches[2]
    if ($targetVerStr -ne $curVerStr -or $targetBuild -ne $curBuild) {
        $versiDiubah = $true
    }
} elseif ($SyncExe -and (-not $ForceBump.IsPresent) -and (-not [string]::IsNullOrWhiteSpace($latestExeStr))) {
    # Mode SyncExe: kunci versi APK sama persis dengan versi dkb-Setup-*.exe terbaru
    $targetVerStr = $latestExeStr
    $targetBuild  = if ($latestExeBuild -gt 0) { $latestExeBuild } else { $curBuild }
    if ($targetVerStr -ne $curVerStr -or $targetBuild -ne $curBuild) {
        $versiDiubah = $true
    }
    Write-Host ">> Menyamakan versi APK dengan installer Windows (dkb-Setup-$targetVerStr.exe) -> $targetVerStr+$targetBuild" -ForegroundColor Green
} elseif ($NoBump -and (-not $ForceBump.IsPresent)) {
    $targetVerStr = $curVerStr
    $targetBuild  = $curBuild
    Write-Host ">> Mengunci versi tetap pada versi sebelumnya (tanpa menaikkan versi): $targetVerStr+$targetBuild" -ForegroundColor Green
} else {
    $sudahBumpManual = ($curVerObj -gt $headVerObj) -and
                       ($curVerObj -gt $maxRemoteVer) -and
                       ($curBuild -gt $headBuild) -and
                       ($curBuild -gt $maxRemoteBuild)

    $retryRilisTertunda = (-not $semuaTag.Contains($calonTagCur)) -and
                          ($curVerObj -gt $maxRemoteVer) -and
                          ($headSubject -like "release(dkb): v$curVerStr+$curBuild*") -and
                          $kodeBersih

    # Jika versi saat ini sudah punya *.exe tetapi belum punya *.apk di GitHub dan kode belum berubah,
    # otomatis pertahankan versi *.exe tersebut agar versi *.apk dan *.exe 100% seragam!
    $lengkapiApkUntukExeSaatIni = $bangunAndroid -and $curHasExe -and (-not $curHasRemoteApk) -and $kodeBersih

    if (($sudahBumpManual -or $retryRilisTertunda -or $lengkapiApkUntukExeSaatIni) -and (-not $ForceBump.IsPresent)) {
        $targetVerStr = $curVerStr
        $targetBuild  = $curBuild
        if ($lengkapiApkUntukExeSaatIni) {
            Write-Host ">> Menyinkronkan versi APK agar sama persis dengan dkb-Setup-$targetVerStr.exe -> $targetVerStr+$targetBuild" -ForegroundColor Green
        } else {
            Write-Host ">> Menggunakan versi terbaru yang belum terbit penuh di GitHub: $targetVerStr+$targetBuild" -ForegroundColor Green
        }
    } else {
        $basisVer = $curVerObj
        if ($headVerObj -gt $basisVer)   { $basisVer = $headVerObj }
        if ($maxRemoteVer -gt $basisVer) { $basisVer = $maxRemoteVer }

        $basisBuild   = ($curBuild, $headBuild, $maxRemoteBuild | Measure-Object -Maximum).Maximum
        $patchBaru    = $basisVer.Build + 1
        $targetVerStr = "$($basisVer.Major).$($basisVer.Minor).$patchBaru"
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
$tag     = "dkb-v$versi-build$buildNo"
$title   = "DKB (AB Chicken) POS & Operations v$versi (build $buildNo)"

# Jangan timpa prevDkbTag dengan tag yang sama dengan rilis target saat ini
if ($prevDkbTag -eq $tag) {
    $olderDkb = $dkbTagsSorted | Where-Object { $_.Tag -ne $tag } | Select-Object -First 1
    $prevDkbTag = if ($olderDkb) { $olderDkb.Tag } else { '' }
}

$artifactDir      = Join-Path $repoRoot "apps\ebisnis\release-artifacts\semua-varian\$versi"
$setupExeName     = "dkb-Setup-$versi.exe"
$rawApkName       = 'app-dkb-release.apk'
$versionedApk     = "dkb-$versi.apk"
$setupExePath     = Join-Path $artifactDir $setupExeName
$rawApkPath       = Join-Path $artifactDir $rawApkName
$versionedApkPath = Join-Path $artifactDir $versionedApk

# Cek apakah Windows .exe atau Android .apk perlu dikompilasi ulang
$perluBuildWin = $bangunWindows
$perluBuildApk = $bangunAndroid

if ((-not $ForceRebuild) -and (-not $versiDiubah) -and (Test-Path -LiteralPath $artifactDir) -and $kodeBersih) {
    $epochRes = Invoke-NativeCapture -Command {
        & git log -1 --format=%ct -- 'apps/ebisnis/lib' 'apps/ebisnis/android' 'apps/ebisnis/installer/abchicken.iss' 'apps/ebisnis/windows' 'packages'
    }
    $lastSrcUtc = [DateTime]::MinValue
    if ($epochRes.Output -match '^\d+$') {
        $lastSrcUtc = [DateTimeOffset]::FromUnixTimeSeconds([long]$epochRes.Output).UtcDateTime
    }

    if ($bangunWindows -and (Test-Path -LiteralPath $setupExePath)) {
        $exeInfo = Get-Item -LiteralPath $setupExePath
        if (($exeInfo.Length -ge 10MB) -and ($lastSrcUtc -le $exeInfo.LastWriteTimeUtc)) {
            $perluBuildWin = $false
        }
    }
    if ($bangunAndroid -and (Test-Path -LiteralPath $versionedApkPath)) {
        $apkInfo = Get-Item -LiteralPath $versionedApkPath
        if (($apkInfo.Length -ge 5MB) -and ($lastSrcUtc -le $apkInfo.LastWriteTimeUtc)) {
            $perluBuildApk = $false
        }
    }
}

$platformLabel = if ($bangunWindows -and $bangunAndroid) { 'Windows Installer (.exe) + Android (.apk)' }
                 elseif ($bangunWindows) { 'Windows Installer (.exe)' }
                 else { 'Android (.apk)' }

Write-Host ">> Repo Root : $repoRoot" -ForegroundColor Cyan
Write-Host ">> Varian    : abchicken / dkb (https://dkb.ebisnis.id/dkb/)" -ForegroundColor Cyan
Write-Host ">> Platform  : $platformLabel" -ForegroundColor Cyan
Write-Host ">> Versi     : $versi (build $buildNo)" -ForegroundColor Cyan
if ($bangunAndroid) {
    Write-Host ">> SDK / JDK : $env:ANDROID_SDK_ROOT | JAVA_HOME=$env:JAVA_HOME" -ForegroundColor Cyan
    Write-Host ">> Sign APK  : $(if ($izinkanDebugApk) { 'Debug/UAT Signing Diizinkan' } else { 'Keystore Produksi (key.properties)' })" -ForegroundColor Cyan
}
if ($bangunWindows) {
    Write-Host ">> Sign EXE  : $(if ($izinkanUnsignedWin) { 'Unsigned/UAT Diizinkan' } else { 'Authenticode Produksi' })" -ForegroundColor Cyan
}
Write-Host ">> Release   : $tag ($Repo)" -ForegroundColor Cyan

# ============================================================================
# [1/5] Jalankan Unit & Contract Test Varian abchicken / dkb
# ============================================================================
if ((-not $SkipTests) -and ($perluBuildWin -or $perluBuildApk)) {
    Write-Host "`n[1/5] Menjalankan kontrak & regresi Flutter test varian abchicken / dkb..." -ForegroundColor Yellow
    Push-Location (Join-Path $repoRoot 'apps\ebisnis')
    try {
        $daftarTesDkb = @(
            'test/abchicken_contract_test.dart',
            'test/abchicken_platform_parity_test.dart',
            'test/product_profile_test.dart',
            'test/update_channel_active_test.dart',
            'test/app_variant_login_branding_test.dart',
            'test/master_offline_kontrak_test.dart',
            'test/ga_inventaris_contract_test.dart',
            'test/toko_id_payload_test.dart'
        )
        $soTestPath = Join-Path (Get-Location).Path 'test\so_harian_contract_test.dart'
        if ((Test-Path -LiteralPath $soTestPath) -and
            ((Get-Content -LiteralPath $soTestPath -Raw) -notmatch "AppTableColumn\('Sisa Stok Saat Ini'")) {
            $daftarTesDkb += 'test/so_harian_contract_test.dart'
        }
        foreach ($extraTest in @(
            'test/kasir_kartu_kategori_wrap_test.dart',
            'test/produk_resep_hpp_fallback_test.dart',
            'test/produk_harga_kanal_editor_test.dart'
        )) {
            if (Test-Path -LiteralPath ($extraTest -replace '/', '\')) {
                $daftarTesDkb += $extraTest
            }
        }

        Invoke-NativeCommand -ErrorMessage 'Flutter test varian DKB gagal! Perbaiki kegagalan tes sebelum rilis.' -Command {
            & $flutterExe test --dart-define=EBISNIS_VARIANT=abchicken @daftarTesDkb
        } | Out-Null
    } finally {
        Pop-Location
    }
} elseif (-not ($perluBuildWin -or $perluBuildApk)) {
    Write-Host "`n[1/5] Melewati ulang Flutter test (artefak DKB v$versi sudah teruji & mutakhir)." -ForegroundColor DarkGray
} else {
    Write-Host "`n[1/5] Melewati Flutter test (-SkipTests aktif)." -ForegroundColor DarkGray
}

# ============================================================================
# [2/5] Build Varian abchicken / dkb via build_semua_varian.ps1
# ============================================================================
if ($perluBuildWin -or $perluBuildApk) {
    $sedangDibangun = @()
    if ($perluBuildWin) { $sedangDibangun += "Windows ($setupExeName)" }
    if ($perluBuildApk) { $sedangDibangun += "Android ($versionedApk)" }
    if ($bangunWindows -and (-not $perluBuildWin)) {
        Write-Host "`n      [INFO] Reuse installer Windows mutakhir: $setupExePath" -ForegroundColor Green
    }
    Write-Host "`n[2/5] Mem-build varian abchicken / dkb: $($sedangDibangun -join ' + ')..." -ForegroundColor Yellow

    $buildScript = Join-Path $repoRoot 'apps\ebisnis\tool\build_semua_varian.ps1'
    $buildArgs = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $buildScript,
        '-Hanya', 'abchicken'
    )
    if (-not $perluBuildApk) { $buildArgs += '-SkipAndroid' }
    if (-not $perluBuildWin) { $buildArgs += '-SkipWindows' }
    if ($perluBuildWin -and $izinkanUnsignedWin) { $buildArgs += '-IzinkanUnsignedWindows' }
    if ($perluBuildApk -and $izinkanDebugApk)    { $buildArgs += '-IzinkanDebugSigning' }

    Invoke-NativeCommand -ErrorMessage 'Build varian abchicken / dkb gagal.' -Command {
        & powershell @buildArgs
    } | Out-Null
} else {
    Write-Host "`n[2/5] Artefak DKB v$versi sudah tersedia & mutakhir di:" -ForegroundColor Green
    Write-Host "      $artifactDir" -ForegroundColor Green
    Write-Host "      (Gunakan parameter -ForceRebuild bila ingin memaksa kompilasi ulang)." -ForegroundColor DarkGray
}

# Salin app-dkb-release.apk -> dkb-<versi>.apk agar penamaan selaras dengan dkb-Setup-<versi>.exe
# sekaligus cocok dengan UpdateChecker Android (keyword 'dkb', ekstensi '.apk')
if ($bangunAndroid) {
    if ((Test-Path -LiteralPath $rawApkPath) -and
        ((-not (Test-Path -LiteralPath $versionedApkPath)) -or $perluBuildApk -or
         ((Get-Item -LiteralPath $rawApkPath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $versionedApkPath).LastWriteTimeUtc))) {
        Copy-Item -LiteralPath $rawApkPath -Destination $versionedApkPath -Force
    }
    if (-not (Test-Path -LiteralPath $versionedApkPath)) {
        throw "APK Android DKB tidak ditemukan setelah build: $versionedApkPath"
    }
    $apkShaPath = "$versionedApkPath.sha256.txt"
    $hashApk    = (Get-FileHash -LiteralPath $versionedApkPath -Algorithm SHA256).Hash.ToLower()
    "$hashApk  $versionedApk" | Set-Content -LiteralPath $apkShaPath -Encoding ascii
}

if ($bangunWindows) {
    if (-not (Test-Path -LiteralPath $setupExePath)) {
        throw "Installer Windows DKB tidak ditemukan setelah build: $setupExePath"
    }
    $setupShaPath = "$setupExePath.sha256.txt"
    if ((-not (Test-Path -LiteralPath $setupShaPath)) -or $perluBuildWin) {
        $hashExe = (Get-FileHash -LiteralPath $setupExePath -Algorithm SHA256).Hash.ToLower()
        "$hashExe  $setupExeName" | Set-Content -LiteralPath $setupShaPath -Encoding ascii
    }
}

# Periksa aset yang sudah ada pada rilis $tag di GitHub (bila rilis sudah terbit sebelumnya)
$existingRemoteAssets = @{}
if (-not $SkipPush) {
    if (-not $remoteDkbMap.ContainsKey($tag)) {
        $tagViewRes = Invoke-NativeCapture -Command {
            & $ghExe release view $tag --repo $Repo --json tagName,assets
        }
        if ($tagViewRes.ExitCode -eq 0 -and (-not [string]::IsNullOrWhiteSpace($tagViewRes.Output))) {
            try { $remoteDkbMap[$tag] = ($tagViewRes.Output | ConvertFrom-Json) } catch {}
        }
    }
    if ($remoteDkbMap.ContainsKey($tag)) {
        foreach ($ra in $remoteDkbMap[$tag].assets) {
            if ($ra.name) { $existingRemoteAssets[[string]$ra.name] = $ra }
        }
    }
}

# Susun daftar unggahan & daftar lengkap artefak rilis (.exe + .apk) untuk Release Notes dan WA
$uploadPaths      = @()
$ringkasanArtefak = @()

# 1) Informasi Installer Windows (.exe) -- sertakan di catatan rilis & WA baik baru dibangun maupun sudah ada di rilis
if (Test-Path -LiteralPath $setupExePath) {
    $setupShaPath = "$setupExePath.sha256.txt"
    if (-not (Test-Path -LiteralPath $setupShaPath)) {
        $hExe = (Get-FileHash -LiteralPath $setupExePath -Algorithm SHA256).Hash.ToLower()
        "$hExe  $setupExeName" | Set-Content -LiteralPath $setupShaPath -Encoding ascii
    }
    $exeItem = Get-Item -LiteralPath $setupExePath
    $exeSha  = ((Get-Content -LiteralPath $setupShaPath -Raw).Trim() -split '\s+')[0]
    $ringkasanArtefak += [pscustomobject]@{
        Platform = 'Windows Desktop (.exe)'
        Nama     = $setupExeName
        Ukuran   = "{0:N2} MB" -f ($exeItem.Length / 1MB)
        Sha256   = $exeSha
        Url      = "https://github.com/$Repo/releases/download/$tag/$setupExeName"
    }
    if ($bangunWindows) {
        $perluUploadExe = $perluBuildWin -or (-not $existingRemoteAssets.ContainsKey($setupExeName)) -or (-not $existingRemoteAssets.ContainsKey("$setupExeName.sha256.txt")) -or [bool]$ForceRebuild
        if ($perluUploadExe) {
            $uploadPaths += $setupExePath, $setupShaPath
        }
    }
} elseif ($existingRemoteAssets.ContainsKey($setupExeName)) {
    $raExe = $existingRemoteAssets[$setupExeName]
    $raSha = if ($raExe.digest) { ([string]$raExe.digest) -replace '^sha256:', '' } else { '-' }
    $ringkasanArtefak += [pscustomobject]@{
        Platform = 'Windows Desktop (.exe)'
        Nama     = $setupExeName
        Ukuran   = "{0:N2} MB" -f ([double]$raExe.size / 1MB)
        Sha256   = $raSha
        Url      = "https://github.com/$Repo/releases/download/$tag/$setupExeName"
    }
}

# 2) Informasi Paket Android (.apk)
if (Test-Path -LiteralPath $versionedApkPath) {
    $apkShaPath = "$versionedApkPath.sha256.txt"
    if (-not (Test-Path -LiteralPath $apkShaPath)) {
        $hApk = (Get-FileHash -LiteralPath $versionedApkPath -Algorithm SHA256).Hash.ToLower()
        "$hApk  $versionedApk" | Set-Content -LiteralPath $apkShaPath -Encoding ascii
    }
    $apkItem = Get-Item -LiteralPath $versionedApkPath
    $apkSha  = ((Get-Content -LiteralPath $apkShaPath -Raw).Trim() -split '\s+')[0]
    $ringkasanArtefak += [pscustomobject]@{
        Platform = 'Android Mobile (.apk)'
        Nama     = $versionedApk
        Ukuran   = "{0:N2} MB" -f ($apkItem.Length / 1MB)
        Sha256   = $apkSha
        Url      = "https://github.com/$Repo/releases/download/$tag/$versionedApk"
    }
    if ($bangunAndroid) {
        $perluUploadApk = $perluBuildApk -or (-not $existingRemoteAssets.ContainsKey($versionedApk)) -or (-not $existingRemoteAssets.ContainsKey("$versionedApk.sha256.txt")) -or [bool]$ForceRebuild
        if ($perluUploadApk) {
            $uploadPaths += $versionedApkPath, $apkShaPath
        }
    }
} elseif ($existingRemoteAssets.ContainsKey($versionedApk)) {
    $raApk = $existingRemoteAssets[$versionedApk]
    $raSha = if ($raApk.digest) { ([string]$raApk.digest) -replace '^sha256:', '' } else { '-' }
    $ringkasanArtefak += [pscustomobject]@{
        Platform = 'Android Mobile (.apk)'
        Nama     = $versionedApk
        Ukuran   = "{0:N2} MB" -f ([double]$raApk.size / 1MB)
        Sha256   = $raSha
        Url      = "https://github.com/$Repo/releases/download/$tag/$versionedApk"
    }
}

# ============================================================================
# [3/5] Buat / Perbarui Berkas Release Notes DKB (Mencakup EXE + APK)
# ============================================================================
Write-Host "`n[3/5] Menyiapkan catatan rilis DKB..." -ForegroundColor Yellow
$notesRelPath = "RELEASE_NOTES_dkb_v$versi.md"
$notesPath    = Join-Path $repoRoot $notesRelPath

$gitLogRes = $null
if ($prevDkbTag) {
    $gitLogRes = Invoke-NativeCapture -Command { & git log "$prevDkbTag..HEAD" --oneline --no-merges -n 20 }
}
if (($null -eq $gitLogRes) -or ($gitLogRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($gitLogRes.Output)) {
    $gitLogRes = Invoke-NativeCapture -Command { & git log -n 12 --oneline --no-merges }
}

$daftarCommitMd = ''
if ($gitLogRes.ExitCode -eq 0 -and (-not [string]::IsNullOrWhiteSpace($gitLogRes.Output))) {
    $barisCommit = $gitLogRes.Lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { "- ``$_``" }
    $daftarCommitMd = ($barisCommit -join "`r`n")
} else {
    $daftarCommitMd = "- Pembaruan kompilasi rilis terbaru DKB v$versi (build $buildNo)."
}

$blokCatatanTambahan = ''
if (-not [string]::IsNullOrWhiteSpace($Catatan)) {
    $blokCatatanTambahan = "`r`n### Catatan Rilis Tambahan`r`n- $($Catatan.Trim())`r`n"
}

$tabelArtefakMd = ($ringkasanArtefak | ForEach-Object {
    "| $($_.Platform) | ``$($_.Nama)`` | $($_.Ukuran) | ``$($_.Sha256)`` |"
}) -join "`r`n"

$notesContent = @"
## $title

- **Varian Build**: ``abchicken`` / **dkb** (Desktop Windows & Android Mobile - Versi Seragam ``$versi+$buildNo``)
- **Endpoint Produksi**: ``https://dkb.ebisnis.id/dkb/``
- **Kanal Auto-Update**: ``dkb-`` (keyword aset: ``dkb``, verifikasi SHA-256 *fail-closed*)
$blokCatatanTambahan
### Ringkasan Kapabilitas & Pembaruan Varian DKB
1. **Paritas Penuh Desktop Windows & Android Mobile**: Installer Windows (``$setupExeName``) dan paket Android (``$versionedApk``) dibangun dari basis kode dan nomor versi yang sama persis (``v$versi+$buildNo``).
2. **Pemisahan Layar Awal Berbasis Peran**: Akun pengelola (Admin / Supervisor) langsung diarahkan ke **Dashboard**, sedangkan akun kasir murni langsung masuk ke **Kasir / POS** tanpa menampilkan menu Pusat Operasi Rantai Pasok.
3. **Operasional Multi-Outlet, Gudang Pusat, Produksi & Pengiriman**: Mendukung siklus POS berbasis BOM & HPP otomatis, Stok Opname Harian Partial lintas format respons tenant, serta perpindahan Inventaris GA antar-outlet.
4. **Arsitektur Local-First & Pembaruan Otomatis**: Pembacaan cache SQLite instan per ``toko_id``, antrean outbox transaksi idempoten saat koneksi terputus, serta deteksi pembaruan rilis ``dkb-v*`` otomatis di Windows dan Android.

### Riwayat Commit Terakhir $(if ($prevDkbTag) { "(sejak ``$prevDkbTag``)" } else { '' })
$daftarCommitMd

### Artefak & Checksum SHA-256
| Platform | Berkas | Ukuran | SHA-256 |
| :--- | :--- | :---: | :--- |
$tabelArtefakMd
"@
[System.IO.File]::WriteAllText($notesPath, $notesContent, (New-Object System.Text.UTF8Encoding($false)))

# ============================================================================
# [4/5] Commit & Push ke GitHub
# ============================================================================
if (-not $SkipPush) {
    Write-Host "`n[4/5] Menyinkronkan commit ke GitHub..." -ForegroundColor Yellow

    $pathsToAdd = @('apps', 'packages', $notesRelPath)
    foreach ($batFile in @('build_dkb.bat', 'build_dkb_apk.bat')) {
        if (Test-Path -LiteralPath (Join-Path $repoRoot $batFile)) {
            $pathsToAdd += $batFile
        }
    }

    Invoke-NativeCommand -ErrorMessage 'git add gagal.' -Command {
        & git -c core.safecrlf=false add -- @pathsToAdd
    } | Out-Null

    $diffExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & git diff --cached --quiet
    }
    if ($diffExit -eq 1) {
        $labelTarget = if ($bangunWindows -and $bangunAndroid) { 'exe & apk' }
                       elseif ($bangunAndroid) { 'apk android' }
                       else { 'installer windows' }
        $pesanCommit = if ([string]::IsNullOrWhiteSpace($Catatan)) {
            "release(dkb): v$versi+$buildNo build & publish $labelTarget varian abchicken/dkb"
        } else {
            "release(dkb): v$versi+$buildNo $($Catatan.Trim())"
        }
        Invoke-NativeCommand -ErrorMessage 'git commit gagal.' -Command {
            & git commit -m $pesanCommit
        } | Out-Null
    } elseif ($diffExit -ne 0) {
        throw "Pemeriksaan git diff --cached gagal (exit code: $diffExit)."
    } else {
        Write-Host "Tidak ada perubahan berkas baru untuk di-commit (working tree bersih)." -ForegroundColor DarkGray
    }

    $branchRes = Invoke-NativeCapture -Command { & git branch --show-current }
    $branch = $branchRes.Output
    if ([string]::IsNullOrEmpty($branch)) {
        throw 'Branch Git aktif tidak terdeteksi.'
    }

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

    # ========================================================================
    # [5/5] Buat / Perbarui GitHub Release & Unggah Aset DKB (.exe / .apk)
    # ========================================================================
    $viewExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & $ghExe release view $tag --repo $Repo
    }

    if ($viewExit -eq 0) {
        if ($uploadPaths.Count -gt 0) {
            Write-Host "`n[5/5] Mengunggah $($uploadPaths.Count) berkas ke GitHub Release yang sudah ada ($Repo -> $tag)..." -ForegroundColor Yellow
            Invoke-NativeCommand -ErrorMessage 'Upload aset DKB ke GitHub Release gagal.' -Command {
                & $ghExe release upload $tag @uploadPaths --clobber --repo $Repo
            } | Out-Null
        } else {
            Write-Host "`n[5/5] Seluruh berkas artefak sudah terunggah di GitHub Release ($tag), memperbarui catatan rilis..." -ForegroundColor Cyan
        }
        Invoke-NativeCommand -ErrorMessage 'Update deskripsi GitHub Release gagal.' -Command {
            & $ghExe release edit $tag --title $title --notes-file $notesPath --repo $Repo
        } | Out-Null
    } else {
        if ($uploadPaths.Count -eq 0) {
            if (Test-Path -LiteralPath $setupExePath)     { $uploadPaths += $setupExePath, "$setupExePath.sha256.txt" }
            if (Test-Path -LiteralPath $versionedApkPath) { $uploadPaths += $versionedApkPath, "$versionedApkPath.sha256.txt" }
        }
        Write-Host "`n[5/5] Membuat GitHub Release baru: $tag dan mengunggah $($uploadPaths.Count) berkas (mohon tunggu)..." -ForegroundColor Yellow
        Invoke-NativeCommand -ErrorMessage 'Pembuatan GitHub Release DKB gagal.' -Command {
            & $ghExe release create $tag @uploadPaths --target $branch --title $title --notes-file $notesPath --repo $Repo
        } | Out-Null
    }

    $verifyRel = Invoke-NativeCapture -Command {
        & $ghExe release view $tag --repo $Repo --json url,tagName
    }
    if ($verifyRel.ExitCode -ne 0) {
        throw "Verifikasi pasca-upload gagal untuk GitHub Release $tag."
    }
} else {
    Write-Host "`n[4/5] Melewati git commit & push (-SkipPush aktif)." -ForegroundColor DarkGray
    Write-Host "[5/5] Melewati unggah GitHub Release (-SkipPush aktif)." -ForegroundColor DarkGray
}

$releasePageUrl = "https://github.com/$Repo/releases/tag/$tag"
$daftarLinkWa = ($ringkasanArtefak | ForEach-Object {
    "- *$($_.Platform)* - *$($_.Nama)* ($($_.Ukuran)):`r`n  $($_.Url)"
}) -join "`r`n"

$waText = @"
Assalamu'alaikum warahmatullahi wabarakatuh,
Berikut kami sampaikan rilis terbaru aplikasi *DKB (AB Chicken) POS & Operations - Versi $versi (build $buildNo)*:

*Server Produksi*:
https://dkb.ebisnis.id/dkb/

*Link Download Resmi (Versi Seragam Desktop & Android)*:
$daftarLinkWa

*Halaman Rilis GitHub*:
$releasePageUrl

*Langkah Update*:
- *Desktop Windows*: Klik *Perbarui Otomatis* pada bilah bawah aplikasi, atau tutup aplikasi DKB lalu jalankan *$setupExeName* sampai selesai.
- *Android (HP / Tablet Kasir)*: Unduh *$versionedApk* dari tautan di atas -> buka berkas APK untuk memasang pembaruan -> pastikan tertulis *Versi $versi (build $buildNo)*.
"@

$waFile = Join-Path $repoRoot '.tmp-wa-reply-dkb.txt'
[System.IO.File]::WriteAllText($waFile, $waText, (New-Object System.Text.UTF8Encoding($false)))
try { Set-Clipboard -Value $waText } catch {}

Write-Host "`n============================================================================" -ForegroundColor Green
Write-Host "  RELEASE TAG : $tag" -ForegroundColor Green
Write-Host "  GITHUB PAGE : $releasePageUrl" -ForegroundColor Green
foreach ($art in $ringkasanArtefak) {
    Write-Host "  ARTEFAK     : [$($art.Platform)] $($art.Url) ($($art.Ukuran))" -ForegroundColor Green
}
Write-Host "============================================================================`n" -ForegroundColor Green
Write-Host $waText
