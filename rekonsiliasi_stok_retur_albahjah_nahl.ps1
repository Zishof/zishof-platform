param(
    [string]$KeyPath = 'C:\opt\key.txt',
    [string[]]$Endpoints = @(
        'https://ecampus.staialbahjah.ac.id/albahjah/Api',
        'https://an-nahl.santri.info/nahl/Api'
    )
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not (Test-Path -LiteralPath $KeyPath)) {
    throw "Berkas otorisasi C:\opt\key.txt tidak ditemukan."
}
$dbKey = ([System.IO.File]::ReadAllText($KeyPath)).Trim()
if ([string]::IsNullOrWhiteSpace($dbKey)) {
    throw "Berkas $KeyPath kosong."
}

function Invoke-DbApi {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Sql,
        [switch]$Write,
        [int]$MaxRows = 500
    )
    $sqlNormalized = (($Sql -replace '[\r\n\t]+', ' ') -replace ' {2,}', ' ').Trim()

    $body = @{
        action         = 'server_db_query'
        key            = $dbKey
        operation      = if ($Write) { 'execute' } else { 'query' }
        sql            = $sqlNormalized
        timeoutSeconds = 60
    }
    if ($Write) { $body['allowWrite'] = 'true' } else { $body['maxRows'] = $MaxRows }
    $json = $body | ConvertTo-Json -Depth 6 -Compress
    $resp = Invoke-RestMethod -Uri $Url -Method Post -ContentType 'application/json; charset=UTF-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($json))
    if ("$($resp.status)" -ne '00') {
        throw "API DB menolak perintah (status=$($resp.status)): $($resp.description) $($resp.message)"
    }
    return $resp
}

$sqlCekNota = @"
SELECT rp.id AS retur_id, COALESCE(rp.kodetransaksiasal,'') AS nota_asal, rp.qty AS qty_retur,
       rp.kembalikan_ke_stok, COALESCE(rp.kondisibarang,'') AS kondisi,
       p.id AS produk_id, p.nama AS nama_produk, COALESCE(p.stok, 0) AS stok_master,
       COALESCE((SELECT SUM(rps.stok) FROM koperasi.rak_produk_stok rps WHERE rps.produk = p.id AND rps.toko = p.toko), COALESCE(p.stok, 0)) AS total_stok_rak,
       p.toko AS toko_id
FROM koperasi.retur_penjualan rp
JOIN koperasi.produk p ON p.id = rp.produk
WHERE COALESCE(rp.kodetransaksiasal,'') ILIKE '%AB2612161032560VNQ%'
   OR p.nama ILIKE '%DEL MONTE SACHET EXTRA HOT%'
ORDER BY rp.id DESC LIMIT 20
"@

$sqlCekNotaTanpaRak = @"
SELECT rp.id AS retur_id, COALESCE(rp.kodetransaksiasal,'') AS nota_asal, rp.qty AS qty_retur,
       rp.kembalikan_ke_stok, COALESCE(rp.kondisibarang,'') AS kondisi,
       p.id AS produk_id, p.nama AS nama_produk, COALESCE(p.stok, 0) AS stok_master,
       p.toko AS toko_id
FROM koperasi.retur_penjualan rp
JOIN koperasi.produk p ON p.id = rp.produk
WHERE COALESCE(rp.kodetransaksiasal,'') ILIKE '%AB2612161032560VNQ%'
   OR p.nama ILIKE '%DEL MONTE SACHET EXTRA HOT%'
ORDER BY rp.id DESC LIMIT 20
"@

foreach ($ep in $Endpoints) {
    Write-Host "`n============================================================================" -ForegroundColor Cyan
    Write-Host "  REKONSILIASI STOK RETUR PENJUALAN (v3) -> $ep" -ForegroundColor Cyan
    Write-Host "============================================================================" -ForegroundColor Cyan
    try {
        $cekTbl = Invoke-DbApi -Url $ep -Sql @"
SELECT
  (EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'koperasi' AND table_name = 'mutasi_stok_produksi')) AS ada_produksi,
  (EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'koperasi' AND table_name = 'rak_produk_stok')) AS ada_rak,
  (EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'koperasi' AND table_name = 'produk' AND column_name = 'tanggal_dirubah')) AS produk_ada_tgl_dirubah
"@
        $adaProduksi     = ($cekTbl.rows -and "$($cekTbl.rows[0].ada_produksi)" -match '^(?i:true|t|1)$')
        $adaRak          = ($cekTbl.rows -and "$($cekTbl.rows[0].ada_rak)" -match '^(?i:true|t|1)$')
        $produkTglRubah  = ($cekTbl.rows -and "$($cekTbl.rows[0].produk_ada_tgl_dirubah)" -match '^(?i:true|t|1)$')

        $queryCek = if ($adaRak) { $sqlCekNota } else { $sqlCekNotaTanpaRak }
        $cekAwal = Invoke-DbApi -Url $ep -Sql $queryCek
        if ($cekAwal.rows -and $cekAwal.rows.Count -gt 0) {
            Write-Host ">> Data Retur Nota AB2612161032560VNQ / DEL MONTE (SEBELUM Sinkron Rak):" -ForegroundColor Yellow
            $cekAwal.rows | Format-Table -AutoSize | Out-Host
            foreach ($r in $cekAwal.rows) {
                $kondisiUpper = "$($r.kondisi)".Trim().ToUpper()
                $bukanRusak   = ($kondisiUpper -notmatch 'RUSAK|KEDALUWARSA|EXPIRED|BOCOR')
                $kembaliAktif = ("$($r.kembalikan_ke_stok)" -match '^(?i:true|t|1)$')
                if ("$($r.nota_asal)" -match 'AB2612161032560VNQ' -and (-not $kembaliAktif) -and $bukanRusak) {
                    Write-Host ">> Mengaktifkan kembalikan_ke_stok = true pada retur nota AB2612161032560VNQ (id=$($r.retur_id))..." -ForegroundColor Magenta
                    Invoke-DbApi -Url $ep -Write -Sql "UPDATE koperasi.retur_penjualan SET kembalikan_ke_stok = true WHERE id = $([long]$r.retur_id)" | Out-Null
                }
            }
        } else {
            Write-Host ">> Tidak ditemukan nota AB2612161032560VNQ pada endpoint ini; memeriksa seluruh produk ber-retur..." -ForegroundColor DarkGray
        }

        $unionProduksi = if ($adaProduksi) {
            "UNION ALL SELECT x.produk, COALESCE(x.qty_masuk,0) - COALESCE(x.qty_keluar,0) FROM koperasi.mutasi_stok_produksi x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)"
        } else { "" }

        $setTglProduk = if ($produkTglRubah) { ", tanggal_dirubah = NOW()" } else { "" }

        $sqlPerbaikiStok = @"
UPDATE koperasi.produk AS p
SET stok = l.stok_seharusnya $setTglProduk
FROM (
    SELECT pr.produk AS produk_id, COALESCE(SUM(m.qty), 0) AS stok_seharusnya
    FROM (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL) pr
    LEFT JOIN (
        SELECT x.produk AS produk_id, COALESCE(x.qty, 0) AS qty FROM koperasi.pengadaan_produk x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        UNION ALL
        SELECT x.produk, COALESCE(x.selisih, 0) FROM koperasi.stok_opname x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        UNION ALL
        SELECT x.produk, -COALESCE(x.qty, 0) FROM koperasi.pembelian x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        UNION ALL
        SELECT x.produk, -COALESCE(x.qty, 0) FROM koperasi.pemakaian_bahan_baku x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        UNION ALL
        SELECT x.produk, COALESCE(x.qty, 0) FROM koperasi.retur_penjualan x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL) AND COALESCE(x.kembalikan_ke_stok, true) = true
        UNION ALL
        SELECT x.produk_tujuan, COALESCE(x.qty, 0) FROM koperasi.mutasi_stok_toko x WHERE x.produk_tujuan IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        UNION ALL
        SELECT x.produk_asal, -COALESCE(x.qty, 0) FROM koperasi.mutasi_stok_toko x WHERE x.produk_asal IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        UNION ALL
        SELECT x.produk, -COALESCE(x.qty, 0) FROM koperasi.retur_pembelian x WHERE x.produk IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
        $unionProduksi
    ) m ON m.produk_id = pr.produk
    GROUP BY pr.produk
) AS l
WHERE p.id = l.produk_id
  AND ABS(COALESCE(p.stok, 0) - l.stok_seharusnya) > 0.0001
"@

        $updProd = Invoke-DbApi -Url $ep -Write -Sql $sqlPerbaikiStok
        Write-Host "[OK] Master stok produk ber-retur diselaraskan: $($updProd.affectedRows) produk diperbarui." -ForegroundColor Green

        if ($adaRak) {
            # koperasi.rak_produk_stok tidak memiliki kolom tanggal_dirubah; cukup perbarui kolom stok
            $sqlSinkronRak = @"
UPDATE koperasi.rak_produk_stok AS rps
SET stok = p.stok - COALESCE((
        SELECT SUM(r2.stok) FROM koperasi.rak_produk_stok r2
        WHERE r2.produk = p.id AND r2.toko = p.toko AND r2.id <> rps.id
    ), 0)
FROM koperasi.produk p
WHERE rps.produk = p.id
  AND rps.toko = p.toko
  AND COALESCE(rps.utama, false) = true
  AND p.id IN (SELECT DISTINCT produk FROM koperasi.retur_penjualan WHERE produk IS NOT NULL)
  AND ABS(COALESCE(rps.stok, 0) - (p.stok - COALESCE((
        SELECT SUM(r2.stok) FROM koperasi.rak_produk_stok r2
        WHERE r2.produk = p.id AND r2.toko = p.toko AND r2.id <> rps.id
    ), 0))) > 0.0001
"@
            $updRak = Invoke-DbApi -Url $ep -Write -Sql $sqlSinkronRak
            Write-Host "[OK] Stok Rak Utama diselaraskan: $($updRak.affectedRows) baris rak diperbarui." -ForegroundColor Green
        }

        if ($cekAwal.rows -and $cekAwal.rows.Count -gt 0) {
            $cekAkhir = Invoke-DbApi -Url $ep -Sql $queryCek
            Write-Host ">> Data Retur Nota AB2612161032560VNQ / DEL MONTE (SESUDAH Rekonsiliasi Penuh):" -ForegroundColor Green
            $cekAkhir.rows | Format-Table -AutoSize | Out-Host
        }
    } catch {
        Write-Host "[PERINGATAN] Gagal memproses $ep : $_" -ForegroundColor Red
    }
}
