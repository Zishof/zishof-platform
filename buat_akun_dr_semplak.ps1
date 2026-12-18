param(
    [string]$ApiUrl     = 'https://dkb.ebisnis.id/dkb/Api',
    [string]$PosApiUrl  = 'https://dkb.ebisnis.id/dkb/Api_eBisnis',
    [string]$KeyPath    = 'C:\opt\key.txt',
    [string]$NamaOutlet = 'DR Semplak',
    [string]$PassKasir  = 'Dkb@2026',
    [string]$PassSpv    = 'DkbSpv@2026'
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not (Test-Path -LiteralPath $KeyPath)) {
    throw "Berkas kunci otorisasi tidak ditemukan di $KeyPath."
}
$dbKey = ([System.IO.File]::ReadAllText($KeyPath)).Trim()
if ([string]::IsNullOrWhiteSpace($dbKey)) {
    throw "Berkas $KeyPath kosong."
}

# Enkripsi identik dengan Java ais.common.DesEncrypter("AIS_UIN") - PBEWithMD5AndDES (19 iterasi)
function Protect-AisDesPassword {
    param([Parameter(Mandatory = $true)][string]$PlainText)
    $passBytes = [System.Text.Encoding]::UTF8.GetBytes('AIS_UIN')
    [byte[]]$salt = 0xA9, 0x9B, 0xC8, 0x32, 0x56, 0x35, 0xE3, 0x03
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $buf = New-Object byte[] ($passBytes.Length + $salt.Length)
        [System.Buffer]::BlockCopy($passBytes, 0, $buf, 0, $passBytes.Length)
        [System.Buffer]::BlockCopy($salt, 0, $buf, $passBytes.Length, $salt.Length)
        $dk = $md5.ComputeHash($buf)
        for ($i = 1; $i -lt 19; $i++) {
            $dk = $md5.ComputeHash($dk)
        }
        [byte[]]$key = $dk[0..7]
        [byte[]]$iv  = $dk[8..15]
        $des = New-Object System.Security.Cryptography.DESCryptoServiceProvider
        try {
            $des.Mode    = [System.Security.Cryptography.CipherMode]::CBC
            $des.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
            $enc = $des.CreateEncryptor($key, $iv)
            try {
                $utf8 = [System.Text.Encoding]::UTF8.GetBytes($PlainText)
                $out  = $enc.TransformFinalBlock($utf8, 0, $utf8.Length)
                return [System.Convert]::ToBase64String($out)
            } finally { $enc.Dispose() }
        } finally { $des.Dispose() }
    } finally { $md5.Dispose() }
}

$ujiHello = Protect-AisDesPassword -PlainText 'Hello'
if ($ujiHello -ne 'lRFhjBUp5xU=') {
    throw "Self-test enkripsi DES gagal: dapat '$ujiHello', seharusnya 'lRFhjBUp5xU='."
}

function Invoke-AisDbApi {
    param(
        [Parameter(Mandatory = $true)][string]$Sql,
        [switch]$Write,
        [int]$MaxRows = 500
    )
    $bodyObj = @{
        action         = 'server_db_query'
        key            = $dbKey
        operation      = if ($Write) { 'execute' } else { 'query' }
        sql            = $Sql
        timeoutSeconds = 60
    }
    if ($Write) { $bodyObj['allowWrite'] = 'true' } else { $bodyObj['maxRows'] = $MaxRows }
    $json = $bodyObj | ConvertTo-Json -Depth 6 -Compress
    $resp = Invoke-RestMethod -Uri $ApiUrl -Method Post -ContentType 'application/json; charset=UTF-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($json))
    if ("$($resp.status)" -ne '00') {
        throw "API DB menolak perintah (status=$($resp.status)): $($resp.description) $($resp.message)"
    }
    return $resp
}

function ConvertTo-SqlStr([string]$s) {
    if ($null -eq $s) { return 'NULL' }
    return "'" + $s.Replace("'", "''") + "'"
}

function ConvertTo-SqlLong($val) {
    if ($null -eq $val -or "$val".Trim() -eq '') { return 'NULL' }
    return "$([long]$val)"
}

function Sync-TableSerialSequence {
    param(
        [Parameter(Mandatory = $true)][string]$SchemaName,
        [Parameter(Mandatory = $true)][string]$TableName,
        [string]$IdColumn = 'id'
    )
    $doSql = @"
DO `$seq`$
DECLARE
    seq_name text;
    def_expr text;
    max_val  bigint;
BEGIN
    IF to_regclass('"$SchemaName"."$TableName"') IS NULL THEN
        RETURN;
    END IF;
    EXECUTE 'SELECT COALESCE(MAX("$IdColumn"), 0) FROM "$SchemaName"."$TableName"' INTO max_val;
    seq_name := pg_get_serial_sequence('"$SchemaName"."$TableName"', '$IdColumn');
    IF seq_name IS NULL THEN
        SELECT split_part(split_part(column_default, '''', 2), '''', 1)
          INTO def_expr
          FROM information_schema.columns
         WHERE table_schema = '$SchemaName'
           AND table_name   = '$TableName'
           AND column_name  = '$IdColumn'
           AND column_default LIKE 'nextval(%';
        IF def_expr IS NOT NULL AND length(trim(def_expr)) > 0 THEN
            seq_name := def_expr;
        END IF;
    END IF;
    IF seq_name IS NOT NULL THEN
        BEGIN
            PERFORM setval(seq_name, GREATEST(max_val, 1), max_val > 0);
        EXCEPTION WHEN OTHERS THEN
            NULL;
        END;
    END IF;
END `$seq`$;
"@
    try {
        Invoke-AisDbApi -Write -Sql $doSql | Out-Null
    } catch {
        # Abaikan bila user DB tidak memiliki hak setval pada sequence milik owner lain;
        # seluruh INSERT tetap menggunakan COALESCE(MAX(id), 0) + 1 secara eksplisit.
    }
}

Write-Host "============================================================================" -ForegroundColor Cyan
Write-Host "  PROVISIONING 3 AKUN OUTLET '$NamaOutlet' (v3) -> $ApiUrl" -ForegroundColor Cyan
Write-Host "  1. Niken (Kasir) | 2. Hendar (Kasir) | 3. Kurnia Fazri (Supervisor)" -ForegroundColor Cyan
Write-Host "============================================================================" -ForegroundColor Cyan

# 1. Deteksi Tenant & Schema aktif DKB
$tenRes = Invoke-AisDbApi -Sql @"
SELECT id, slug, schema_name, owner_pendaftar_id
FROM public.tenant_registry
WHERE LOWER(slug) IN ('abchiken','abchicken','dkb')
  AND status IN ('READY','ACTIVE')
ORDER BY id ASC LIMIT 1
"@
if (-not $tenRes.rows -or $tenRes.rows.Count -eq 0) {
    throw "Tenant DKB/ABChicken aktif tidak ditemukan di public.tenant_registry."
}
$tenRow       = $tenRes.rows[0]
$tenantId     = [long]$tenRow.id
$tenantSchema = "$($tenRow.schema_name)".Trim()
$ownerPendId  = [long]$tenRow.owner_pendaftar_id
Write-Host "[1/4] Tenant ditemukan: id=$tenantId, schema=$tenantSchema, owner_pendaftar_id=$ownerPendId" -ForegroundColor Green

# 2. Cari ID Toko 'DR Semplak' di schema tenant & koperasi.toko
$tokoTenRes = Invoke-AisDbApi -Sql @"
SELECT id, kode, nama FROM "$tenantSchema".toko
WHERE COALESCE(aktif, true) = true AND LOWER(TRIM(nama)) = LOWER(TRIM($(ConvertTo-SqlStr $NamaOutlet)))
ORDER BY id ASC LIMIT 1
"@
if (-not $tokoTenRes.rows -or $tokoTenRes.rows.Count -eq 0) {
    throw "Outlet '$NamaOutlet' tidak ditemukan pada $tenantSchema.toko."
}
$tokoTenantId = [long]$tokoTenRes.rows[0].id

$tokoKopRes = Invoke-AisDbApi -Sql @"
SELECT id, kode, nama FROM koperasi.toko
WHERE COALESCE(aktif, true) = true
  AND (id = $tokoTenantId OR LOWER(TRIM(nama)) = LOWER(TRIM($(ConvertTo-SqlStr $NamaOutlet))))
ORDER BY CASE WHEN id = $tokoTenantId THEN 0 ELSE 1 END, id ASC LIMIT 1
"@
$tokoKopId = if ($tokoKopRes.rows -and $tokoKopRes.rows.Count -gt 0) { [long]$tokoKopRes.rows[0].id } else { $tokoTenantId }
Write-Host "      Outlet '$NamaOutlet': tenant_toko_id=$tokoTenantId | koperasi_toko_id=$tokoKopId" -ForegroundColor Green

# Selaraskan sequence seluruh tabel akun (termasuk public.pendaftar)
foreach ($tblInfo in @(
    @{ S = 'public';        T = 'pendaftar' },
    @{ S = 'koperasi';      T = 'pedagang' },
    @{ S = 'public';        T = 'tenant_membership' },
    @{ S = $tenantSchema;   T = 'pengguna_tenant' },
    @{ S = $tenantSchema;   T = 'user_role_tenant' },
    @{ S = $tenantSchema;   T = 'pedagang' },
    @{ S = 'koperasi';      T = 'pos_device_token' }
)) {
    Sync-TableSerialSequence -SchemaName $tblInfo.S -TableName $tblInfo.T
}

# Ambil atribut role template dari akun kasir_semplak & spv_semplak
$tplKasirRes = Invoke-AisDbApi -Sql @"
SELECT u.userid, u.userrole, u.perguruan_tinggi, u.satuan_kerja
FROM public.tbmuser u
LEFT JOIN public.tenant_membership tm ON tm.tbmuser_id = u.userid AND tm.tenant_id = $tenantId
WHERE u.userid = 'kasir_semplak' OR tm.role_code = 'KASIR_OUTLET'
ORDER BY CASE WHEN u.userid = 'kasir_semplak' THEN 0 ELSE 1 END LIMIT 1
"@
$tplSpvRes = Invoke-AisDbApi -Sql @"
SELECT u.userid, u.userrole, u.perguruan_tinggi, u.satuan_kerja
FROM public.tbmuser u
LEFT JOIN public.tenant_membership tm ON tm.tbmuser_id = u.userid AND tm.tenant_id = $tenantId
WHERE u.userid = 'spv_semplak' OR tm.role_code = 'SUPERVISOR_OUTLET'
ORDER BY CASE WHEN u.userid = 'spv_semplak' THEN 0 ELSE 1 END LIMIT 1
"@

if (-not $tplKasirRes.rows -or $tplKasirRes.rows.Count -eq 0) {
    throw "Akun referensi kasir (kasir_semplak / KASIR_OUTLET) tidak ditemukan di public.tbmuser."
}
$rowTplKasir  = $tplKasirRes.rows[0]
$rowTplSpv    = if ($tplSpvRes.rows -and $tplSpvRes.rows.Count -gt 0) { $tplSpvRes.rows[0] } else { $rowTplKasir }

$roleTbmKasir = "$($rowTplKasir.userrole)"
$roleTbmSpv   = "$($rowTplSpv.userrole)"
$ptIdSql      = ConvertTo-SqlLong $rowTplKasir.perguruan_tinggi
$skIdSql      = ConvertTo-SqlLong $rowTplKasir.satuan_kerja

$colRes = Invoke-AisDbApi -Sql "SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name='tbmuser' AND column_name IN ('is_encripted','toko_aktif_multi_toko')"
$tbmCols = @($colRes.rows | ForEach-Object { "$($_.column_name)" })
$hasIsEncripted = $tbmCols -contains 'is_encripted'
$hasTokoAktif   = $tbmCols -contains 'toko_aktif_multi_toko'

$cekTenPedTbl = Invoke-AisDbApi -Sql "SELECT COUNT(*) AS n FROM information_schema.tables WHERE table_schema = $(ConvertTo-SqlStr $tenantSchema) AND table_name = 'pedagang'"
$adaTenantPedagang = ([int]$cekTenPedTbl.rows[0].n -gt 0)

$daftarAkun = @(
    @{ No = 1; Nama = 'Niken';        UserId = 'niken_semplak';  Password = $PassKasir; Supervisor = $false; RoleTenant = 'KASIR_OUTLET';      RoleTbm = $roleTbmKasir; Jabatan = 'Kasir' },
    @{ No = 2; Nama = 'Hendar';       UserId = 'hendar_semplak'; Password = $PassKasir; Supervisor = $false; RoleTenant = 'KASIR_OUTLET';      RoleTbm = $roleTbmKasir; Jabatan = 'Kasir' },
    @{ No = 3; Nama = 'Kurnia Fazri'; UserId = 'kurnia_semplak'; Password = $PassSpv;   Supervisor = $true;  RoleTenant = 'SUPERVISOR_OUTLET'; RoleTbm = $roleTbmSpv;   Jabatan = 'Supervisor' }
)

Write-Host "`n[2/4] Membuat / memperbarui 3 akun di database DKB..." -ForegroundColor Yellow

foreach ($ak in $daftarAkun) {
    $uid     = $ak.UserId
    $nama    = $ak.Nama
    $encPass = Protect-AisDesPassword -PlainText $ak.Password
    $isSpv   = if ($ak.Supervisor) { 'true' } else { 'false' }
    $ket     = "$($ak.Jabatan) Outlet $NamaOutlet"

    $uidSql  = ConvertTo-SqlStr $uid
    $namaSql = ConvertTo-SqlStr $nama
    $passSql = ConvertTo-SqlStr $encPass
    $roleSql = ConvertTo-SqlStr $ak.RoleTbm
    $rtSql   = ConvertTo-SqlStr $ak.RoleTenant
    $ketSql  = ConvertTo-SqlStr $ket

    $extraInsertCols = ''
    $extraInsertVals = ''
    $extraUpdateSets = ''
    if ($hasIsEncripted) {
        $extraInsertCols += ', is_encripted'
        $extraInsertVals += ', true'
        $extraUpdateSets += ', is_encripted = true'
    }
    if ($hasTokoAktif) {
        $extraInsertCols += ', toko_aktif_multi_toko'
        $extraInsertVals += ", $tokoKopId"
        $extraUpdateSets += ", toko_aktif_multi_toko = $tokoKopId"
    }

    # A) Upsert public.tbmuser
    # PENTING: kolom pendaftar pada public.tbmuser akun staf outlet WAJIB NULL agar:
    # 1) FilterLoginAis tidak mengalihkan login ke domain akun pribadi,
    # 2) PosApi.pendaftarIdPengguna membaca pendaftar pemilik toko (5) via relasi pedagang -> toko.
    $cekUser = Invoke-AisDbApi -Sql "SELECT userid FROM public.tbmuser WHERE userid = $uidSql"
    if ($cekUser.rows -and $cekUser.rows.Count -gt 0) {
        Invoke-AisDbApi -Write -Sql @"
UPDATE public.tbmuser
SET usernama = $namaSql,
    userpassword = $passSql,
    userrole = $roleSql,
    aktif = true,
    pendaftar = NULL $extraUpdateSets
WHERE userid = $uidSql
"@ | Out-Null
    } else {
        Invoke-AisDbApi -Write -Sql @"
INSERT INTO public.tbmuser (userid, usernama, userpassword, userrole, aktif, pendaftar, perguruan_tinggi, satuan_kerja $extraInsertCols)
VALUES ($uidSql, $namaSql, $passSql, $roleSql, true, NULL, $ptIdSql, $skIdSql $extraInsertVals)
"@ | Out-Null
    }

    # B) Upsert koperasi.pedagang (ID eksplisit COALESCE(MAX(id),0)+1)
    $cekPed = Invoke-AisDbApi -Sql "SELECT id FROM koperasi.pedagang WHERE userid = $uidSql OR tbmuser = $uidSql ORDER BY id ASC LIMIT 1"
    if ($cekPed.rows -and $cekPed.rows.Count -gt 0) {
        $pedId = [long]$cekPed.rows[0].id
        Invoke-AisDbApi -Write -Sql @"
UPDATE koperasi.pedagang
SET userid = $uidSql, tbmuser = $uidSql, nama = $namaSql, pass = $passSql,
    toko = $tokoKopId, aktif = true, supervisor = $isSpv, keterangan = $ketSql, tanggal_dirubah = NOW()
WHERE id = $pedId
"@ | Out-Null
    } else {
        Invoke-AisDbApi -Write -Sql @"
INSERT INTO koperasi.pedagang (id, userid, tbmuser, nama, pass, toko, aktif, supervisor, keterangan, tanggal_dirubah)
SELECT COALESCE(MAX(id), 0) + 1, $uidSql, $uidSql, $namaSql, $passSql, $tokoKopId, true, $isSpv, $ketSql, NOW()
FROM koperasi.pedagang
"@ | Out-Null
        $newPed = Invoke-AisDbApi -Sql "SELECT id FROM koperasi.pedagang WHERE userid = $uidSql ORDER BY id DESC LIMIT 1"
        $pedId  = [long]$newPed.rows[0].id
    }
    Invoke-AisDbApi -Write -Sql "UPDATE public.tbmuser SET pedagang = $pedId WHERE userid = $uidSql" | Out-Null

    # B2) Sinkronkan juga ke {schema}.pedagang bila tabel tersedia
    if ($adaTenantPedagang) {
        $cekTenPed = Invoke-AisDbApi -Sql "SELECT id FROM `"$tenantSchema`".pedagang WHERE LOWER(userid) = LOWER($uidSql) LIMIT 1"
        if ($cekTenPed.rows -and $cekTenPed.rows.Count -gt 0) {
            $tenPedId = [long]$cekTenPed.rows[0].id
            Invoke-AisDbApi -Write -Sql @"
UPDATE "$tenantSchema".pedagang
SET userid = $uidSql, pass = $passSql, nama = $namaSql, toko_id = $tokoTenantId,
    supervisor = $isSpv, aktif = true, tanggal_dirubah = NOW()
WHERE id = $tenPedId
"@ | Out-Null
        } else {
            Invoke-AisDbApi -Write -Sql @"
INSERT INTO "$tenantSchema".pedagang (id, userid, pass, nama, toko_id, supervisor, aktif, tanggal_dirubah)
SELECT COALESCE(MAX(id), 0) + 1, $uidSql, $passSql, $namaSql, $tokoTenantId, $isSpv, true, NOW()
FROM "$tenantSchema".pedagang
"@ | Out-Null
        }
    }

    # C) Upsert baris anchor khusus di public.pendaftar + public.tenant_membership
    # Karena public.tenant_membership memiliki UNIQUE (tenant_id, pendaftar_id), setiap staf outlet
    # wajib memiliki 1 baris anchor sendiri di public.pendaftar (dengan password_hash = NULL).
    $cekTm = Invoke-AisDbApi -Sql "SELECT id, pendaftar_id FROM public.tenant_membership WHERE tenant_id = $tenantId AND tbmuser_id = $uidSql LIMIT 1"
    if ($cekTm.rows -and $cekTm.rows.Count -gt 0) {
        $tmId       = [long]$cekTm.rows[0].id
        $userPendId = [long]$cekTm.rows[0].pendaftar_id
        Invoke-AisDbApi -Write -Sql @"
UPDATE public.pendaftar
SET nama = $namaSql, keterangan = $ketSql, aktif = true, tanggal_dirubah = NOW()
WHERE id = $userPendId AND id <> $ownerPendId
"@ | Out-Null
        Invoke-AisDbApi -Write -Sql @"
UPDATE public.tenant_membership
SET status = 'ACTIVE', is_owner = false, role_code = $rtSql
WHERE id = $tmId
"@ | Out-Null
    } else {
        $slugStaff  = "akun-$tenantSchema-" + ($uid.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
        $slugSql    = ConvertTo-SqlStr $slugStaff
        $cekPendAnc = Invoke-AisDbApi -Sql @"
SELECT p.id
FROM public.pendaftar p
WHERE LOWER(p.domain) = LOWER($slugSql)
  AND NOT EXISTS (
      SELECT 1 FROM public.tenant_membership tm
      WHERE tm.tenant_id = $tenantId AND tm.pendaftar_id = p.id
  )
ORDER BY p.id ASC LIMIT 1
"@
        if ($cekPendAnc.rows -and $cekPendAnc.rows.Count -gt 0) {
            $userPendId = [long]$cekPendAnc.rows[0].id
            Invoke-AisDbApi -Write -Sql @"
UPDATE public.pendaftar
SET nama = $namaSql, keterangan = $ketSql, aktif = true, tanggal_dirubah = NOW()
WHERE id = $userPendId
"@ | Out-Null
        } else {
            # Pastikan domain unik di public.pendaftar
            $cekDomExist = Invoke-AisDbApi -Sql "SELECT COUNT(*) AS n FROM public.pendaftar WHERE LOWER(domain) = LOWER($slugSql)"
            if ([int]$cekDomExist.rows[0].n -gt 0) {
                $slugStaff = "$slugStaff-" + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
                $slugSql   = ConvertTo-SqlStr $slugStaff
            }
            Invoke-AisDbApi -Write -Sql @"
INSERT INTO public.pendaftar (id, kode, nama, domain, keterangan, negara, aktif, dibuat_pada, tanggal_dirubah)
SELECT COALESCE(MAX(id), 0) + 1, $slugSql, $namaSql, $slugSql, $ketSql, 'Indonesia', true, NOW(), NOW()
FROM public.pendaftar
"@ | Out-Null
            $newPendRes = Invoke-AisDbApi -Sql "SELECT id FROM public.pendaftar WHERE LOWER(domain) = LOWER($slugSql) ORDER BY id DESC LIMIT 1"
            $userPendId = [long]$newPendRes.rows[0].id
        }

        Invoke-AisDbApi -Write -Sql @"
INSERT INTO public.tenant_membership (id, tenant_id, pendaftar_id, tbmuser_id, status, is_owner, role_code, created_at, version)
SELECT COALESCE(MAX(id), 0) + 1, $tenantId, $userPendId, $uidSql, 'ACTIVE', false, $rtSql, NOW(), 0
FROM public.tenant_membership
"@ | Out-Null
    }

    # D) Upsert {schema}.pengguna_tenant & {schema}.user_role_tenant (kunci ke outlet DR Semplak = 84)
    $cekPt = Invoke-AisDbApi -Sql "SELECT id FROM `"$tenantSchema`".pengguna_tenant WHERE LOWER(userid) = LOWER($uidSql) LIMIT 1"
    if ($cekPt.rows -and $cekPt.rows.Count -gt 0) {
        $ptTenId = [long]$cekPt.rows[0].id
        Invoke-AisDbApi -Write -Sql @"
UPDATE "$tenantSchema".pengguna_tenant
SET userid = $uidSql, nama = $namaSql, toko_id = $tokoTenantId, aktif = true, tanggal_dirubah = NOW()
WHERE id = $ptTenId
"@ | Out-Null
    } else {
        Invoke-AisDbApi -Write -Sql @"
INSERT INTO "$tenantSchema".pengguna_tenant (id, userid, nama, toko_id, aktif, dibuat_pada, tanggal_dirubah)
SELECT COALESCE(MAX(id), 0) + 1, $uidSql, $namaSql, $tokoTenantId, true, NOW(), NOW()
FROM "$tenantSchema".pengguna_tenant
"@ | Out-Null
        $newPt   = Invoke-AisDbApi -Sql "SELECT id FROM `"$tenantSchema`".pengguna_tenant WHERE userid = $uidSql LIMIT 1"
        $ptTenId = [long]$newPt.rows[0].id
    }

    $roleTenRes = Invoke-AisDbApi -Sql "SELECT id FROM `"$tenantSchema`".role_tenant WHERE kode = $rtSql LIMIT 1"
    if ($roleTenRes.rows -and $roleTenRes.rows.Count -gt 0) {
        $roleTenId = [long]$roleTenRes.rows[0].id
        Invoke-AisDbApi -Write -Sql "DELETE FROM `"$tenantSchema`".user_role_tenant WHERE pengguna_tenant_id = $ptTenId" | Out-Null
        Invoke-AisDbApi -Write -Sql @"
INSERT INTO "$tenantSchema".user_role_tenant (id, pengguna_tenant_id, role_tenant_id, dibuat_pada, tanggal_dirubah)
SELECT COALESCE(MAX(id), 0) + 1, $ptTenId, $roleTenId, NOW(), NOW()
FROM "$tenantSchema".user_role_tenant
"@ | Out-Null
    }

    Write-Host "   [OK] $($ak.No). $($ak.Nama) -> userid='$uid' ($($ak.RoleTenant) @ $NamaOutlet, ped_id=$pedId)" -ForegroundColor Green
}

# Selaraskan kembali seluruh sequence ke MAX(id) terbaru
foreach ($tblInfo in @(
    @{ S = 'public';        T = 'pendaftar' },
    @{ S = 'koperasi';      T = 'pedagang' },
    @{ S = 'public';        T = 'tenant_membership' },
    @{ S = $tenantSchema;   T = 'pengguna_tenant' },
    @{ S = $tenantSchema;   T = 'user_role_tenant' },
    @{ S = $tenantSchema;   T = 'pedagang' },
    @{ S = 'koperasi';      T = 'pos_device_token' }
)) {
    Sync-TableSerialSequence -SchemaName $tblInfo.S -TableName $tblInfo.T
}

# 3. Verifikasi Login Nyata + Cek Konfigurasi Toko, Supervisor & Konteks Tenant ke /Api_eBisnis
Write-Host "`n[3/4] Menguji login, penguncian outlet & role tenant ketiga akun ke $PosApiUrl ..." -ForegroundColor Yellow
foreach ($ak in $daftarAkun) {
    $loginPayload = @{
        action         = 'login'
        username       = $ak.UserId
        password       = $ak.Password
        labelPerangkat = 'Verifikasi-Provisioning-Admin'
    } | ConvertTo-Json -Compress
    $loginResp = Invoke-RestMethod -Uri $PosApiUrl -Method Post -ContentType 'application/json; charset=UTF-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($loginPayload))
    if ("$($loginResp.status)" -eq 'success' -and (-not [string]::IsNullOrWhiteSpace("$($loginResp.token)"))) {
        $authHeaders = @{ Authorization = "Bearer $($loginResp.token)" }
        $konfInfo = ''
        try {
            $konfBody = (@{ action = 'konfigurasi' } | ConvertTo-Json -Compress)
            $konfResp = Invoke-RestMethod -Uri $PosApiUrl -Method Post -Headers $authHeaders -ContentType 'application/json; charset=UTF-8' -Body $konfBody
            $konfInfo += " | toko='$($konfResp.tokoNama)' (id=$($konfResp.tokoId)) | supervisor=$($konfResp.supervisor)"
        } catch {}
        try {
            $tcBody = (@{ action = 'tenant_context' } | ConvertTo-Json -Compress)
            $tcResp = Invoke-RestMethod -Uri $PosApiUrl -Method Post -Headers $authHeaders -ContentType 'application/json; charset=UTF-8' -Body $tcBody
            if ($tcResp.data) {
                $konfInfo += " | tenantRole=$($tcResp.data.membershipRole)"
            }
        } catch {}
        Write-Host "   [LOGIN LULUS] $($ak.UserId) ($($ak.Jabatan))$konfInfo" -ForegroundColor Green
        try {
            $logoutBody = (@{ action = 'logout' } | ConvertTo-Json -Compress)
            Invoke-RestMethod -Uri $PosApiUrl -Method Post -Headers $authHeaders -ContentType 'application/json; charset=UTF-8' -Body $logoutBody | Out-Null
        } catch {}
    } else {
        throw "Verifikasi login GAGAL untuk $($ak.UserId): $($loginResp | ConvertTo-Json -Compress)"
    }
}

# 4. Susun & Salin Balasan WA Japri ke Mas Kurnia Fazri
$waText = @"
Assalamu'alaikum Mas Kurnia,
Sudah kami buatkan 3 akun untuk outlet *DR Semplak* (2 Kasir & 1 Supervisor) sebagai berikut:

1. *Niken* (Kasir - DR Semplak)
   - Username : niken_semplak
   - Password : $PassKasir

2. *Hendar* (Kasir - DR Semplak)
   - Username : hendar_semplak
   - Password : $PassKasir

3. *Kurnia Fazri* (Supervisor - DR Semplak)
   - Username : kurnia_semplak
   - Password : $PassSpv

*Catatan Penggunaan*:
- Ketiga akun sudah aktif dan otomatis terkunci ke outlet *DR Semplak* (bisa langsung login di aplikasi *DKB* Desktop Windows, Android/Tablet, maupun Web https://dkb.ebisnis.id/dkb/).
- Demi keamanan, masing-masing pengguna dapat mengganti password awal kapan saja melalui menu *Akun Saya -> Ganti Kata Sandi* setelah login.
- Saat pergantian shift kasir di perangkat yang sama, pastikan kasir sebelumnya melakukan *Tutup Kas* terlebih dahulu sebelum kasir berikutnya login dan *Buka Kas*.

Silakan dicoba Mas Kurnia, kabari ya bila ada yang perlu disesuaikan. Terima kasih.
"@

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$waOutTmp  = Join-Path $scriptDir '.tmp-wa-kurnia-dr-semplak.txt'
$waOutTxt  = Join-Path $scriptDir 'WA_JAPRI_MAS_KURNIA_FAZRI.txt'
[System.IO.File]::WriteAllText($waOutTmp, $waText, (New-Object System.Text.UTF8Encoding($false)))
[System.IO.File]::WriteAllText($waOutTxt, $waText, (New-Object System.Text.UTF8Encoding($false)))
try { Set-Clipboard -Value $waText } catch {}

Write-Host "`n[4/4] SUKSES! Balasan WA japri tersimpan di WA_JAPRI_MAS_KURNIA_FAZRI.txt dan otomatis disalin ke Clipboard:`n" -ForegroundColor Cyan
Write-Host $waText
