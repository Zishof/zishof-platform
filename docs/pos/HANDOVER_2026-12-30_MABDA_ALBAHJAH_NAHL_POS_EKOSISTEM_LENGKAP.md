# INDEKS HANDOVER EKOSISTEM POS (DIPISAHKAN PER TENANT: `albahjah`, `nahl`, `mabda`, DAN `dkb`)

**Tanggal Pembaruan:** 31 Desember 2026  
**Sesi Asal:** Conversation `7f3c24f6-e8b1-4f8a-880b-e5f9950e02ca`  
**Status Codebase Bersama:** Backend AIS SVN **`r124173+`** | Flutter POS (`C:\opt\CodeBaseDesktopDanMobile`, branch `main`) **`v1.34.199+365`** (`Git 119f5d9+`).

---

## Dokumen Handover Terpisah per Tenant / Varian

Agar setiap sesi pengembangan fokus pada satu tenant tanpa tercampur konteks, dokumentasi handover telah **dipisahkan secara tegas menjadi 4 dokumen mandiri**:

| # | Tenant / Varian | Cakupan Unit & Lokasi | URL & Database Produksi | Dokumen Handover Khusus |
|---|---|---|---|---|
| **1** | **`albahjah`** | **Al-Bahjah POS** — Cirebon Pusat, 6 Gerai Baru `TokoQu CC1` (1 Gudang + 5 Toko), & `TokoQu Pancalang` | `https://siraj.albahjah.or.id/albahjah` (`https://ecampus.staialbahjah.ac.id/albahjah`) — DB **`albahjah`** (`BSK_Server_Baru.tlp:5432`) | **`HANDOVER_2026-12-30_ALBAHJAH_POS_CIREBON_CC1_PANCALANG.md`** |
| **2** | **`nahl`** | **TokoQu Al-Bahjah An-Nahl** | `https://an-nahl.santri.info/nahl` — DB **`nahl`** (`BSK_Server_Baru.tlp:5432`) | **`HANDOVER_2026-12-30_NAHL_TOKOQU_ANNAHL.md`** |
| **3** | **`mabda`** | **Unit Pelayanan Al-Bahjah Bogor** — `TokoQu`, `KantinQu`, `Laundry`, `Jahitan`, `Poskestren & Apotik`, `Dapur & Catering`, & `Fingerprint Sync MAGIC` | `https://mabda-bogor.albahjah.or.id/mabda` — DB **`mabda`** + **`streaming_mabda`** (`BSK_Server_Baru.tlp:5432`) | **`HANDOVER_2026-12-30_MABDA_BOGOR_UNIT_PELAYANAN.md`** |
| **4** | **`dkb`** (`abchicken`) | **DKB (PT Dua Karya Berkah / AB Chicken) POS & Operations** — Multi-Outlet F&B (`DR Semplak`, `AB Bojong`, Gudang & RPA, 267 Resep BOM) | `https://dkb.ebisnis.id/dkb` — DB **`dkb`** (`BSK_Server_Baru.tlp:5432`, skema `abchiken.*` + `koperasi.*`) | **`HANDOVER_2026-12-31_DKB_ABCHICKEN_POS_OPERATIONS.md`** |

---

## Ringkasan Cepat Perbedaan Perintah Deploy & Build Keempat Varian

| Aksi | `albahjah` | `nahl` | `mabda` | `dkb` (`abchicken`) |
|---|---|---|---|---|
| **Deploy Server (WAJIB 1 Context Path via `/Api`, DILARANG `/opt/build.sh`)** | POST `https://siraj.albahjah.or.id/albahjah/Api` -> `contextPath: "albahjah"` | POST `https://an-nahl.santri.info/nahl/Api` -> `contextPath: "nahl"` | POST `https://mabda-bogor.albahjah.or.id/mabda/Api` -> `contextPath: "mabda"` | POST `https://dkb.ebisnis.id/dkb/Api` -> `contextPath: "dkb"` |
| **Build & Publish Flutter (`.exe` + `.apk`)** | `build_albahjah_nahl.bat -Hanya albahjah -Versi X.Y.Z+BUILD -ForceBump -SkipTests` | `build_albahjah_nahl.bat -Hanya nahl -Versi X.Y.Z+BUILD -ForceBump -SkipTests` | `mabda.bat -Versi X.Y.Z+BUILD -ForceBump -SkipTests` | `build_dkb.bat -Versi X.Y.Z+BUILD -ForceBump -SkipTests` |
| **Tag GitHub Release Terakhir** | `albahjah-v1.34.176-build342` | `nahl-v1.34.176-build342` | **`mabda-v1.34.199-build365`** | **`dkb-v1.34.187-build353`** |

> **Catatan Aturan Mutlak Lintas Keempat Tenant (`C:\opt\AIS\ais\src\main\docs\AGENTS.md`):**
> 1. **0% Toleransi Perubahan Konfigurasi Jaringan Server** (dilarang menyentuh netplan, ip, firewall, sshd di seluruh host/VM).
> 2. **Wajib Deploy 1 Context Path Saja** (`/opt/update_aplikasi.sh <contextPath>`), dilarang memanggil `/opt/build.sh` atau `/opt/build_demo.sh`.
> 3. **Kompatibilitas Java `-source 1.6`** di `C:\opt\AIS\ais\src\main\src`, verifikasi `javac` JDK 8 ke `%TEMP%`, `JspC` 0 error, `flutter analyze` 0 issues, dan commit hanya berkas yang disentuh sesi terkait.
