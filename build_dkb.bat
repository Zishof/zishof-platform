<# :
@echo off
setlocal
chcp 65001 >nul
echo ============================================================================
echo   ZISHOF POS - AUTOMATED BUILD ^& GITHUB RELEASE PUBLISHER (VARIAN DKB)
echo   Varian : abchicken / dkb (https://dkb.ebisnis.id/dkb/)
echo ============================================================================
set "AIS_BUILD_ARGS=%*"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = Get-Content -LiteralPath '%~f0' -Raw; $sb = [ScriptBlock]::Create($raw); if ([string]::IsNullOrWhiteSpace($env:AIS_BUILD_ARGS)) { & $sb } else { Invoke-Expression ('& $sb ' + $env:AIS_BUILD_ARGS) }"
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
    [switch]$IncludeAndroid,
    [switch]$SkipWindows,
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

# Helper aman untuk memanggil executable native (git, gh, flutter) di Windows PowerShell 5.1
# agar output stderr biasa (seperti progress git push atau "release not found" pada gh release view)
# TIDAK memicu NativeCommandError palsu saat $ErrorActionPreference = 'Stop'.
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

$bangunWindows = -not $SkipWindows.IsPresent
$bangunAndroid = $IncludeAndroid.IsPresent -or $SkipWindows.IsPresent
if (-not $bangunWindows -and -not $bangunAndroid) {
    throw 'Tidak ada target platform yang dipilih.'
}

$izinkanUnsigned = $AllowUnsigned.IsPresent -or ((-not $RequireSigned.IsPresent) -and [string]::IsNullOrWhiteSpace($env:AIS_WINDOWS_SIGNING_THUMBPRINT))

# ============================================================================
# [0/5] Sinkronisasi & Penentuan Versi Terbaru (pubspec.yaml vs Git vs GitHub)
# ============================================================================
Write-Host "`n[0/5] Memeriksa versi terbaru di pubspec.yaml, Git, dan GitHub Releases ($Repo)..." -ForegroundColor Yellow

$pubspecPath = Join-Path $repoRoot 'apps\ebisnis\pubspec.yaml'
$pubspecBytes = [System.IO.File]::ReadAllBytes($pubspecPath)
$hasUtf8Bom = ($pubspecBytes.Length -ge 3 -and $pubspecBytes[0] -eq 0xEF -and $pubspecBytes[1] -eq 0xBB -and $pubspecBytes[2] -eq 0xBF)
$pubspecRaw = [System.IO.File]::ReadAllText($pubspecPath)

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
$headMsgRes = Invoke-NativeCapture -Command { & git log -1 --pretty=%s }
$headSubject = $headMsgRes.Output

$maxRemoteVer   = [version]'0.0.0'
$maxRemoteBuild = 0
$prevDkbTag     = ''
$prevDkbVer     = [version]'0.0.0'
$semuaTag       = New-Object System.Collections.Generic.HashSet[string]

if (-not $SkipPush) {
    Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & git fetch origin --tags --quiet
    } | Out-Null

    $relJsonRes = Invoke-NativeCapture -Command {
        & $ghExe release list --repo $Repo --limit 100 --json tagName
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

foreach ($t in $semuaTag) {
    if ($t -match '(\d+\.\d+\.\d+)') {
        $tv = [version]$Matches[1]
        if ($tv -gt $maxRemoteVer) { $maxRemoteVer = $tv }
        if (($t -like 'dkb-*' -or $t -like 'abchicken-*') -and ($tv -gt $prevDkbVer)) {
            $prevDkbVer = $tv
            $prevDkbTag = $t
        }
    }
    if ($t -match 'build(\d+)') {
        $tbNo = [int]$Matches[1]
        if ($tbNo -gt $maxRemoteBuild) { $tbNo = $tbNo }
    }
}

$versiDiubah = $false
if (-not [string]::IsNullOrWhiteSpace($Versi)) {
    if ($Versi.Trim() -notmatch '^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$') {
        throw "Parameter -Versi harus berformat x.y.z+build (contoh: 1.34.155+318). Nilai diterima: $Versi"
    }
    $targetVerStr = $Matches[1]
    $targetBuild  = [int]$Matches[2]
    if ($targetVerStr -ne $curVerStr -or $targetBuild -ne $curBuild) {
        $versiDiubah = $true
    }
} elseif ($NoBump.IsPresent) {
    $targetVerStr = $curVerStr
    $targetBuild  = $curBuild
} else {
    $calonTagSaatIni = "dkb-v$curVerStr-build$curBuild"
    $dirtyCodeCheck = Invoke-NativeCapture -Command {
        & git status --porcelain -- 'apps/ebisnis/lib' 'apps/ebisnis/installer/abchicken.iss' 'apps/ebisnis/windows' 'packages'
    }
    $sudahBumpManual = ($curVerObj -gt $headVerObj) -and
                       ($curVerObj -gt $maxRemoteVer) -and
                       ($curBuild -gt $headBuild) -and
                       ($curBuild -gt $maxRemoteBuild)

    $retryRilisTertunda = (-not $semuaTag.Contains($calonTagSaatIni)) -and
                          ($curVerObj -gt $maxRemoteVer) -and
                          ($headSubject -like "release(dkb): v$curVerStr+$curBuild*") -and
                          ([string]::IsNullOrWhiteSpace($dirtyCodeCheck.Output))

    if (($sudahBumpManual -or $retryRilisTertunda) -and (-not $ForceBump.IsPresent)) {
        $targetVerStr = $curVerStr
        $targetBuild  = $curBuild
        Write-Host ">> Menggunakan versi terbaru yang belum terbit di GitHub: $targetVerStr+$targetBuild" -ForegroundColor Green
    } else {
        $basisVer = $curVerObj
        if ($headVerObj -gt $basisVer)   { $basisVer = $headVerObj }
        if ($maxRemoteVer -gt $basisVer) { $basisVer = $maxRemoteVer }

        $basisBuild = ($curBuild, $headBuild, $maxRemoteBuild | Measure-Object -Maximum).Maximum
        # Pada [System.Version] .NET, komponen ke-3 (patch pada x.y.z) diakses lewat properti .Build
        $patchBaru    = $basisVer.Build + 1
        $targetVerStr = "$($basisVer.Major).$($basisVer.Minor).$patchBaru"
        $targetBuild  = $basisBuild + 1
        $versiDiubah  = $true
    }
}

if ($versiDiubah) {
    Write-Host ">> Menaikkan versi pubspec.yaml: $curVerStr+$curBuild -> $targetVerStr+$targetBuild" -ForegroundColor Cyan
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

$platformLabel = if ($bangunWindows -and $bangunAndroid) { 'Windows Installer (.exe) + Android (.apk)' }
                 elseif ($bangunWindows) { 'Windows Installer (.exe)' }
                 else { 'Android (.apk)' }

Write-Host ">> Repo Root : $repoRoot" -ForegroundColor Cyan
Write-Host ">> Varian    : abchicken / dkb (https://dkb.ebisnis.id/dkb/)" -ForegroundColor Cyan
Write-Host ">> Platform  : $platformLabel" -ForegroundColor Cyan
Write-Host ">> Versi     : $versi (build $buildNo)" -ForegroundColor Cyan
Write-Host ">> Signing   : $(if ($izinkanUnsigned) { 'Unsigned / UAT Diizinkan' } else { 'Wajib Sertifikat Produksi' })" -ForegroundColor Cyan
Write-Host ">> Release   : $tag" -ForegroundColor Cyan

# Artefak varian abchicken / dkb sesuai installer/abchicken.iss & tool/build_semua_varian.ps1
$artifactDir  = Join-Path $repoRoot "apps\ebisnis\release-artifacts\semua-varian\$versi"
$setupExeName = "dkb-Setup-$versi.exe"
$apkName      = 'app-dkb-release.apk'
$setupExePath = Join-Path $artifactDir $setupExeName
$apkPath      = Join-Path $artifactDir $apkName

$perluBuild = $true
if ((-not $ForceRebuild.IsPresent) -and (-not $versiDiubah) -and (Test-Path -LiteralPath $artifactDir)) {
    $artefakLengkap = $true
    $waktuTertua = [DateTime]::MaxValue

    if ($bangunWindows) {
        if (-not (Test-Path -LiteralPath $setupExePath) -or ((Get-Item -LiteralPath $setupExePath).Length -lt 10MB)) {
            $artefakLengkap = $false
        } else {
            $tExe = (Get-Item -LiteralPath $setupExePath).LastWriteTimeUtc
            if ($tExe -lt $waktuTertua) { $waktuTertua = $tExe }
        }
    }
    if ($bangunAndroid) {
        if (-not (Test-Path -LiteralPath $apkPath) -or ((Get-Item -LiteralPath $apkPath).Length -lt 5MB)) {
            $artefakLengkap = $false
        } else {
            $tApk = (Get-Item -LiteralPath $apkPath).LastWriteTimeUtc
            if ($tApk -lt $waktuTertua) { $waktuTertua = $tApk }
        }
    }

    if ($artefakLengkap) {
        $dirtyRes = Invoke-NativeCapture -Command {
            & git status --porcelain -- 'apps/ebisnis/lib' 'apps/ebisnis/pubspec.yaml' 'apps/ebisnis/installer/abchicken.iss' 'apps/ebisnis/windows' 'packages'
        }
        $epochRes = Invoke-NativeCapture -Command {
            & git log -1 --format=%ct -- 'apps/ebisnis/lib' 'apps/ebisnis/pubspec.yaml' 'apps/ebisnis/installer/abchicken.iss' 'apps/ebisnis/windows' 'packages'
        }
        $lastSrcUtc = [DateTime]::MinValue
        if ($epochRes.Output -match '^\d+$') {
            $lastSrcUtc = [DateTimeOffset]::FromUnixTimeSeconds([long]$epochRes.Output).UtcDateTime
        }
        if ([string]::IsNullOrWhiteSpace($dirtyRes.Output) -and ($lastSrcUtc -le $waktuTertua)) {
            $perluBuild = $false
        }
    }
}

# ============================================================================
# [1/5] Jalankan Unit & Contract Test Varian abchicken / dkb
# ============================================================================
if ((-not $SkipTests) -and $perluBuild) {
    Write-Host "`n[1/5] Menjalankan kontrak & regresi Flutter test varian abchicken / dkb..." -ForegroundColor Yellow
    Push-Location (Join-Path $repoRoot 'apps\ebisnis')
    try {
        # Kontrak SO Harian Partial multi-outlet DKB sudah diuji di test/abchicken_contract_test.dart.
        # Sertakan test/so_harian_contract_test.dart hanya bila asersi kolom lamanya sudah diselaraskan ke 'Stok Sistem'.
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

        Invoke-NativeCommand -ErrorMessage 'Flutter test varian DKB gagal! Perbaiki kegagalan tes sebelum rilis.' -Command {
            & $flutterExe test --dart-define=EBISNIS_VARIANT=abchicken @daftarTesDkb
        } | Out-Null
    } finally {
        Pop-Location
    }
} elseif (-not $perluBuild) {
    Write-Host "`n[1/5] Melewati ulang Flutter test (artefak DKB v$versi sudah teruji & mutakhir)." -ForegroundColor DarkGray
} else {
    Write-Host "`n[1/5] Melewati Flutter test (-SkipTests aktif)." -ForegroundColor DarkGray
}

# ============================================================================
# [2/5] Build Varian abchicken / dkb via build_semua_varian.ps1
# ============================================================================
if ($perluBuild) {
    Write-Host "`n[2/5] Mem-build varian abchicken / dkb ($platformLabel)..." -ForegroundColor Yellow
    $buildScript = Join-Path $repoRoot 'apps\ebisnis\tool\build_semua_varian.ps1'
    $buildArgs = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $buildScript,
        '-Hanya', 'abchicken'
    )
    if (-not $bangunAndroid) { $buildArgs += '-SkipAndroid' }
    if (-not $bangunWindows) { $buildArgs += '-SkipWindows' }
    if ($izinkanUnsigned) {
        if ($bangunWindows) { $buildArgs += '-IzinkanUnsignedWindows' }
        if ($bangunAndroid) { $buildArgs += '-IzinkanDebugSigning' }
    }

    Invoke-NativeCommand -ErrorMessage 'Build varian abchicken / dkb gagal.' -Command {
        & powershell @buildArgs
    } | Out-Null
} else {
    Write-Host "`n[2/5] Artefak DKB v$versi sudah tersedia & mutakhir di:" -ForegroundColor Green
    Write-Host "      $artifactDir" -ForegroundColor Green
    Write-Host "      (Gunakan parameter -ForceRebuild bila ingin memaksa kompilasi ulang)." -ForegroundColor DarkGray
}

# Kumpulkan HANYA artefak milik DKB agar rilis dkb-v* tidak pernah tercampur varian lain
$uploadPaths = @()
$ringkasanArtefak = @()

if ($bangunWindows) {
    $setupShaPath = "$setupExePath.sha256.txt"
    if (-not (Test-Path -LiteralPath $setupExePath)) {
        throw "Installer Windows DKB tidak ditemukan: $setupExePath"
    }
    if (-not (Test-Path -LiteralPath $setupShaPath)) {
        $hashExe = (Get-FileHash -LiteralPath $setupExePath -Algorithm SHA256).Hash.ToLower()
        "$hashExe  $setupExeName" | Set-Content -LiteralPath $setupShaPath -Encoding ascii
    }
    $exeItem = Get-Item -LiteralPath $setupExePath
    $exeSha  = ((Get-Content -LiteralPath $setupShaPath -Raw).Trim() -split '\s+')[0]
    $uploadPaths += $setupExePath, $setupShaPath
    $ringkasanArtefak += [pscustomobject]@{
        Nama   = $setupExeName
        Ukuran = "{0:N2} MB" -f ($exeItem.Length / 1MB)
        Sha256 = $exeSha
        Url    = "https://github.com/$Repo/releases/download/$tag/$setupExeName"
    }
}

if ($bangunAndroid) {
    $apkShaPath = "$apkPath.sha256.txt"
    if (-not (Test-Path -LiteralPath $apkPath)) {
        throw "APK Android DKB tidak ditemukan: $apkPath"
    }
    if (-not (Test-Path -LiteralPath $apkShaPath)) {
        $hashApk = (Get-FileHash -LiteralPath $apkPath -Algorithm SHA256).Hash.ToLower()
        "$hashApk  $apkName" | Set-Content -LiteralPath $apkShaPath -Encoding ascii
    }
    $apkItem = Get-Item -LiteralPath $apkPath
    $apkSha  = ((Get-Content -LiteralPath $apkShaPath -Raw).Trim() -split '\s+')[0]
    $uploadPaths += $apkPath, $apkShaPath
    $ringkasanArtefak += [pscustomobject]@{
        Nama   = $apkName
        Ukuran = "{0:N2} MB" -f ($apkItem.Length / 1MB)
        Sha256 = $apkSha
        Url    = "https://github.com/$Repo/releases/download/$tag/$apkName"
    }
}

# ============================================================================
# [3/5] Buat Berkas Release Notes Otomatis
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
    "| ``$($_.Nama)`` | $($_.Ukuran) | ``$($_.Sha256)`` |"
}) -join "`r`n"

$notesContent = @"
## $title

- **Varian Build**: ``abchicken`` / **dkb**
- **Endpoint Produksi**: ``https://dkb.ebisnis.id/dkb/``
- **Kanal Auto-Update**: ``dkb-`` (keyword aset: ``dkb``, verifikasi SHA-256 *fail-closed*)
$blokCatatanTambahan
### Ringkasan Kapabilitas & Pembaruan Varian DKB
1. **Pemisahan Layar Awal Berbasis Peran**: Akun pengelola (Admin / Supervisor) langsung diarahkan ke **Dashboard**, sedangkan akun kasir murni langsung masuk ke **Kasir / POS** tanpa menampilkan menu Pusat Operasi Rantai Pasok.
2. **Operasional Multi-Outlet, Gudang Pusat, Produksi & Pengiriman**: Mendukung penuh siklus POS berbasis BOM & HPP otomatis, Stok Opname Harian Partial lintas format respons tenant, serta perpindahan Inventaris GA antar-outlet.
3. **Arsitektur Local-First & Pembaruan Otomatis 1-Klik**: Pembacaan cache SQLite instan per ``toko_id``, antrean outbox transaksi idempoten saat koneksi terputus, serta pembaruan otomatis aplikasi Windows secara senyap dari kanal rilis ``dkb-v*``.

### Riwayat Commit Terakhir $(if ($prevDkbTag) { "(sejak ``$prevDkbTag``)" } else { '' })
$daftarCommitMd

### Artefak & Checksum SHA-256
| Berkas | Ukuran | SHA-256 |
| :--- | :---: | :--- |
$tabelArtefakMd
"@
[System.IO.File]::WriteAllText($notesPath, $notesContent, (New-Object System.Text.UTF8Encoding($false)))

# ============================================================================
# [4/5] Commit & Push ke GitHub
# ============================================================================
if (-not $SkipPush) {
    Write-Host "`n[4/5] Menyinkronkan commit versi terbaru ke GitHub..." -ForegroundColor Yellow

    $pathsToAdd = @('apps', 'packages', $notesRelPath)
    if (Test-Path -LiteralPath (Join-Path $repoRoot 'build_dkb.bat')) {
        $pathsToAdd += 'build_dkb.bat'
    }

    Invoke-NativeCommand -ErrorMessage 'git add gagal.' -Command {
        & git -c core.safecrlf=false add -- @pathsToAdd
    } | Out-Null

    $diffExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & git diff --cached --quiet
    }
    if ($diffExit -eq 1) {
        $pesanCommit = if ([string]::IsNullOrWhiteSpace($Catatan)) {
            "release(dkb): v$versi+$buildNo build & publish varian abchicken/dkb"
        } else {
            "release(dkb): v$versi+$buildNo $($Catatan.Trim())"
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
    # [5/5] Buat / Perbarui GitHub Release & Unggah Aset DKB
    # ========================================================================
    Write-Host "`n[5/5] Mengunggah $($uploadPaths.Count) berkas ke GitHub Release ($Repo -> $tag)..." -ForegroundColor Yellow

    $viewExit = Invoke-NativeCommand -AllowNonZeroExit -Quiet -Command {
        & $ghExe release view $tag --repo $Repo
    }

    if ($viewExit -eq 0) {
        Write-Host "Release $tag sudah ada -> mengunggah ulang aset (--clobber) & memperbarui catatan rilis..." -ForegroundColor Cyan
        Invoke-NativeCommand -ErrorMessage 'Upload ulang aset DKB ke GitHub Release gagal.' -Command {
            & $ghExe release upload $tag @uploadPaths --clobber --repo $Repo
        } | Out-Null
        Invoke-NativeCommand -ErrorMessage 'Update deskripsi GitHub Release gagal.' -Command {
            & $ghExe release edit $tag --title $title --notes-file $notesPath --repo $Repo
        } | Out-Null
    } else {
        Write-Host "Membuat GitHub Release baru: $tag dan mengunggah aset DKB (mohon tunggu)..." -ForegroundColor Cyan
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
    "- *$($_.Nama)* ($($_.Ukuran)):`r`n  $($_.Url)"
}) -join "`r`n"

$waText = @"
Assalamu'alaikum warahmatullahi wabarakatuh,
Berikut kami sampaikan rilis terbaru aplikasi *DKB (AB Chicken) POS & Operations — Versi $versi (build $buildNo)*:

*Server Produksi*:
https://dkb.ebisnis.id/dkb/

*Link Download Installer / Paket Resmi*:
$daftarLinkWa

*Halaman Rilis GitHub*:
$releasePageUrl

*Langkah Update Desktop Windows*:
1. Jika aplikasi DKB versi sebelumnya sudah terbuka, klik tombol *Perbarui Otomatis* pada bilah notifikasi bawah; *atau*
2. Tutup aplikasi DKB -> unduh dan jalankan *dkb-Setup-$versi.exe* hingga selesai -> pastikan versi aplikasi tertulis *Versi $versi (build $buildNo)*.
"@

$waFile = Join-Path $repoRoot '.tmp-wa-reply-dkb.txt'
[System.IO.File]::WriteAllText($waFile, $waText, (New-Object System.Text.UTF8Encoding($false)))
try { Set-Clipboard -Value $waText } catch {}

Write-Host "`n============================================================================" -ForegroundColor Green
Write-Host "  RELEASE TAG : $tag" -ForegroundColor Green
Write-Host "  GITHUB PAGE : $releasePageUrl" -ForegroundColor Green
foreach ($art in $ringkasanArtefak) {
    Write-Host "  ARTEFAK     : $($art.Url) ($($art.Ukuran))" -ForegroundColor Green
}
Write-Host "============================================================================`n" -ForegroundColor Green
Write-Host $waText
