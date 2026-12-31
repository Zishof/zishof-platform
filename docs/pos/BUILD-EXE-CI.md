# Build Installer Windows (`*.exe`) via GitHub Actions — Tanpa PC Windows

Panduan ini untuk **semua sesi AI Agent** dan developer: cara menghasilkan installer Windows POS
(`*.exe`) dari repo ini **tanpa** menjalankan Flutter di Windows lokal.

## 1. Batasan yang wajib dipahami (jangan coba jalur lain)

- `flutter build windows` **hanya** bisa di host Windows (butuh MSVC/Visual Studio + Windows SDK).
  Flutter **tidak** mendukung cross-compile Windows dari Linux.
- **Docker di Linux tidak bisa** menghasilkan `.exe`: Windows container (`windows/servercore`)
  hanya berjalan di kernel Windows (Docker Desktop/Hyper-V), bukan Linux.
- **Wine + MinGW** bukan alternatif: Flutter memanggil `cl.exe` (MSVC) + CMake generator Visual
  Studio, bukan cross-compiler mingw.
- Yang **bisa** dilakukan di Linux/Docker: `flutter build apk` (Android) dan tooling Dart/analisis —
  bukan `.exe`.

Konsekuensi: jalur resmi `.exe` adalah **runner GitHub Actions `windows-2022`** (lihat §3) atau
`build.bat` di PC Windows developer (§6).

## 2. Workflow yang tersedia

| Workflow | Trigger | Varian | Hasil |
| --- | --- | --- | --- |
| `.github/workflows/build-windows-variant.yml` (**BARU**) | `workflow_dispatch` | pilih: `albahjah, nahl, mabda, petra, ebisnis, abchicken, frozenfood, apotik, emedik, inventory_sales` | artifact `<variant>-<version>-exe` (opsional langsung ke GitHub Release) |
| `publish-pos-variants.yml` | `workflow_dispatch` / push yang mengubah file workflow itu | `apotik`, `emedik` | APK + installer `.exe` + publish Release |
| `release-inventory-sales.yml` | push tag `inventory-sales-v*` | `inventory_sales` | APK + installer `.exe` |

Setiap varian wajib punya pasangan:
`apps/ebisnis/lib/main_<variant>.dart` + `apps/ebisnis/installer/<variant>.iss`.
Workflow baru **memverifikasi keduanya ada** sebelum build, jadi gagal cepat bila nama varian salah.

## 3. Cara mengeksekusi (3 jalur, pilih salah satu)

### a. UI GitHub
`Actions` → **Build Windows POS Variant (.exe)** → `Run workflow` → isi `variant`, `version`,
`build_number`, `upload_release` → `Run workflow`.

### b. `gh` CLI (paling praktis untuk AI Agent yang punya akses repo)
```bash
gh workflow run build-windows-variant.yml \
  --repo Zishof/zishof-platform \
  -f variant=nahl \
  -f version=1.34.200 \
  -f build_number=367
# pantau:
gh run list --repo Zishof/zishof-platform --workflow build-windows-variant.yml -L 3
gh run watch <run-id> --repo Zishof/zishof-platform
# unduh artifact:
gh run download <run-id> --repo Zishof/zishof-platform -n nahl-1.34.200-exe
```

### c. REST API (tanpa `gh`, cukup PAT)
```bash
curl -sS -X POST \
  -H "Authorization: Bearer $GH_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/Zishof/zishof-platform/actions/workflows/build-windows-variant.yml/dispatches \
  -d '{"ref":"main","inputs":{"variant":"nahl","version":"1.34.200","build_number":"367","upload_release":"false"}}'
```

## 4. Prasyarat & kendala yang sudah terbukti

- **PAT wajib punya scope `workflow`.** Push file `*.github/workflows/*` dengan token tanpa scope
  `workflow` ditolak GitHub:
  `refusing to allow a Personal Access Token to create or update workflow ... without 'workflow' scope`.
  Solusi: perbarui PAT (Settings → Developer settings → Tokens) dengan scope `repo` + `workflow`,
  lalu push dari PC/Windows atau dari server dengan kredensial baru.
- Runner memakai `Flutter 3.27.4` (pin `windows-2022` karena `windows-latest` bergeser ke VS 2019 —
  Flutter 3.27 hanya mengenali VS major 17).
- Inno Setup dipasang otomatis via `choco install innosetup` bila belum ada di runner.
- Tidak ada secrets khusus; `GH_TOKEN` memakai `${{ github.token }}` bawaan.
- Actions gratis untuk repo ini (runner Windows resmi GitHub).

## 5. Keluaran & verifikasi

1. Artifact `installer-dist` berisi `*.exe` (mis. `TokoQu-Al-Bahjah-An-Nahl-Setup-1.34.200.exe`).
   `.iss` memakai `OutputDir=dist` relatif terhadap `apps/ebisnis/installer/` → hasilnya
   `apps/ebisnis/installer/dist/*.exe`.
2. Cek pada run log: langkah **Collect artifacts** mencetak `Name` + `Length` file `.exe`.
3. Jika `upload_release=true`, tag `v<version>-<variant>` dibuat/diperbarui di GitHub Release.
4. Uji install di Windows sekali (hash SHA-256 dicatat di release notes bila perlu).

## 6. Fallback (PC Windows developer)

`build.bat` (varian default `albahjah, nahl, ebisnis`) melakukan: `flutter build windows`,
`ISCC installer/<varian>.iss`, publikasi GitHub Release, dan menyimpan draf WA di `.tmp-wa-reply.txt`.
Gunakan bila butuh build lokal/offline atau varian yang belum ada di workflow.

## 7. Checklist untuk AI Agent sebelum menyatakan tugas build `.exe` selesai

- [ ] Varian punya `lib/main_<variant>.dart` **dan** `installer/<variant>.iss`.
- [ ] Workflow sudah ada di GitHub (bukan hanya di working copy) — cek
      `gh workflow list --repo Zishof/zishof-platform`.
- [ ] Run sukses (`gh run list` → `success`), artifact terunduh, ukuran `.exe` > 0.
- [ ] Tidak mengubah `publish-pos-variants.yml` / `release-inventory-sales.yml` tanpa perlu.
- [ ] Dilarang memakai `/opt/build.sh` atau restart Tomcat untuk urusan build installer POS.

## 8. Bukti verifikasi (run pertama, 31-12-2026)

Workflow baru diuji nyata dari server (REST `dispatches`, tanpa PC Windows):

| Item | Nilai |
| --- | --- |
| Run | `#1` — id `52962690330`, event `workflow_dispatch`, **conclusion `success`** |
| Input | `variant=nahl`, `version=1.34.200`, `build_number=366`, `upload_release=false` |
| Langkah 1–8 | checkout, setup-java, flutter-action, `flutter pub get`, Inno Setup, **verifikasi entrypoint+iss** → semua `success` |
| Langkah 9–12 | `Flutter build windows`, `Inno Setup compile installer`, `Collect artifacts`, `Upload installer artifact` → semua `success` |
| Langkah 13 | `Publish to GitHub Release` → `skipped` (karena `upload_release=false`) |
| Artifact | **`nahl-1.34.200-exe` = 56.553.429 byte (≈54 MB)** |

Syarat tambahan yang terbukti: dispatch lewat REST cukup dengan PAT yang punya akses tulis repo
(`POST /actions/workflows/<file>/dispatches` → HTTP **204**), sedangkan **push file workflow**
butuh scope `workflow` (dipenuhi dari PC developer).

## 9. Resep cepat dari server VM (`/opt/CodeBaseDesktopDanMobile`)

```bash
cd /opt/CodeBaseDesktopDanMobile
TOK=$(sed -nE 's#https://[^:]+:([^@]+)@github.com#\1#p' ~/.git-credentials | head -1)   # scope: repo
REPO=Zishof/zishof-platform

# (a) bangun + unduh installer .exe
curl -s -o /dev/null -w "%{http_code}\n" -X POST -H "Authorization: Bearer $TOK" \
  https://api.github.com/repos/$REPO/actions/workflows/build-windows-variant.yml/dispatches \
  -d '{"ref":"main","inputs":{"variant":"nahl","version":"1.34.200","build_number":"367","upload_release":"false"}}'
# tunggu ~8-12 menit, lalu:
RUN=$(curl -s -H "Authorization: Bearer $TOK" \
  "https://api.github.com/repos/$REPO/actions/workflows/build-windows-variant.yml/runs?per_page=1" \
  | python3 -c 'import json,sys;print(json.load(sys.stdin)["workflow_runs"][0]["id"])')
ART=$(curl -s -H "Authorization: Bearer $TOK" "https://api.github.com/repos/$REPO/actions/runs/$RUN/artifacts" \
  | python3 -c 'import json,sys;print(json.load(sys.stdin)["artifacts"][0]["id"])')
curl -sL -H "Authorization: Bearer $TOK" -o installer.zip \
  "https://api.github.com/repos/$REPO/actions/artifacts/$ART/zip"   # berisi *.exe

# (b) bangun .apk langsung di VM ini (tanpa CI)
cd apps/ebisnis && ANDROID_HOME=/opt/android-sdk flutter build apk --release \
  --flavor nahl -t lib/main_nahl.dart --dart-define=EBISNIS_VARIANT=nahl

# (c) publish ke GitHub Release (PAT scope repo bisa create release + upload asset)
curl -s -X POST -H "Authorization: Bearer $TOK" https://api.github.com/repos/$REPO/releases \
  -d '{"tag_name":"v1.34.200-nahl","name":"POS nahl 1.34.200","body":"Installer Windows + APK"}'
# lalu: PUT https://uploads.github.com/repos/$REPO/releases/<id>/assets?name=<file> --data-binary @<file>
```

Untuk `.exe`, cara (c) tidak perlu manual: set `upload_release=true` saat dispatch — workflow
membuat tag `v<version>-<variant>` dan mengunggah `.exe` sendiri.


