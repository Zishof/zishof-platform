#include <d3d11.h>
#include <dxgi.h>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

#include <cwctype>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

bool g_force_d3d11_warp_active = false;
FARPROC g_orig_get_proc_address = nullptr;

using PFN_D3D11CreateDevice_t = HRESULT(WINAPI*)(
    IDXGIAdapter* pAdapter,
    D3D_DRIVER_TYPE DriverType,
    HMODULE Software,
    UINT Flags,
    const D3D_FEATURE_LEVEL* pFeatureLevels,
    UINT FeatureLevels,
    UINT SDKVersion,
    ID3D11Device** ppDevice,
    D3D_FEATURE_LEVEL* pFeatureLevel,
    ID3D11DeviceContext** ppImmediateContext);

PFN_D3D11CreateDevice_t g_real_d3d11_create_device = nullptr;

// Pengganti aman untuk `D3D11CreateDevice` yang dipanggil oleh ANGLE di dalam
// `flutter_windows.dll` pada laptop/PC generasi lawas (mis. Intel HD Graphics
// 2000/2500/3000/4000 pada Lenovo ThinkPad X220/X230/T420/T430 atau Microsoft
// Basic Display Adapter).
//
// Catatan arsitektur penting pada Flutter 3.27 Release (`flutter_windows.dll`):
// 1. `FLUTTER_ENGINE_SWITCHES` hanya dibaca pada build Debug/Profile, TIDAK
//    dibaca pada build Release.
// 2. `ANGLE_DEFAULT_PLATFORM` di dalam ANGLE bawaan Flutter 3.27 hanya menerima
//    `vulkan`, `vulkan-null`, `swiftshader`, atau `gl`, sedangkan `egl::Manager`
//    Flutter selalu mengunci `EGL_PLATFORM_ANGLE_TYPE_D3D11_ANGLE` secara
//    eksplisit dan baru jatuh ke WARP bila `eglInitialize` gagal di awal.
// 3. Pada Intel HD 4000 (ThinkPad X230, `igd10umd64.dll`), `eglInitialize`
//    BERHASIL di awal, lalu driver GPU crash 2-3 detik kemudian saat merender
//    shader frame berikutnya.
//
// Dengan mengalihkan `D3D11CreateDevice(HARDWARE)` langsung ke
// `D3D_DRIVER_TYPE_WARP` (`pAdapter = nullptr`), ANGLE tetap memakai jalur
// Direct3D 11 resmi Windows 10/11 (WARP bawaan Microsoft), 0% menyentuh
// `igd10umd64.dll`, sementara seluruh laptop/PC modern sama sekali tidak
// terpengaruh (tetap memakai akselerasi GPU perangkat keras penuh).
HRESULT WINAPI HookedD3D11CreateDevice(
    IDXGIAdapter* pAdapter,
    D3D_DRIVER_TYPE DriverType,
    HMODULE Software,
    UINT Flags,
    const D3D_FEATURE_LEVEL* pFeatureLevels,
    UINT FeatureLevels,
    UINT SDKVersion,
    ID3D11Device** ppDevice,
    D3D_FEATURE_LEVEL* pFeatureLevel,
    ID3D11DeviceContext** ppImmediateContext) {
  PFN_D3D11CreateDevice_t target_fn = g_real_d3d11_create_device;
  if (target_fn == nullptr) {
    target_fn = &D3D11CreateDevice;
  }
  if (g_force_d3d11_warp_active && DriverType != D3D_DRIVER_TYPE_WARP) {
    HRESULT hr_warp = target_fn(
        nullptr, D3D_DRIVER_TYPE_WARP, nullptr, Flags, pFeatureLevels,
        FeatureLevels, SDKVersion, ppDevice, pFeatureLevel, ppImmediateContext);
    if (SUCCEEDED(hr_warp)) {
      return hr_warp;
    }
  }
  return target_fn(pAdapter, DriverType, Software, Flags, pFeatureLevels,
                   FeatureLevels, SDKVersion, ppDevice, pFeatureLevel,
                   ppImmediateContext);
}

FARPROC WINAPI HookedGetProcAddress(HMODULE hModule, LPCSTR lpProcName) {
  using GetProcAddrFn = FARPROC(WINAPI*)(HMODULE, LPCSTR);
  GetProcAddrFn orig_fn =
      reinterpret_cast<GetProcAddrFn>(g_orig_get_proc_address);
  if (orig_fn == nullptr) {
    orig_fn = &::GetProcAddress;
  }
  FARPROC real_proc = orig_fn(hModule, lpProcName);
  if (g_force_d3d11_warp_active && lpProcName != nullptr &&
      HIWORD(lpProcName) != 0 &&
      ::lstrcmpA(lpProcName, "D3D11CreateDevice") == 0) {
    if (real_proc != nullptr && g_real_d3d11_create_device == nullptr) {
      g_real_d3d11_create_device =
          reinterpret_cast<PFN_D3D11CreateDevice_t>(real_proc);
    }
    return reinterpret_cast<FARPROC>(&HookedD3D11CreateDevice);
  }
  return real_proc;
}

// Menambal entri `GetProcAddress` di Import Address Table (IAT) milik
// `flutter_windows.dll` saja (tanpa mengubah memori kode atau DLL sistem),
// sehingga ketika ANGLE di dalam `flutter_windows.dll` me-resolve simbol
// `"D3D11CreateDevice"`, ia menerima `HookedD3D11CreateDevice` yang memaksa
// `D3D_DRIVER_TYPE_WARP`.
bool PasangPengalihWarpPadaFlutterDll() {
  HMODULE flutter_mod = ::GetModuleHandleW(L"flutter_windows.dll");
  if (flutter_mod == nullptr) {
    return false;
  }
  BYTE* base = reinterpret_cast<BYTE*>(flutter_mod);
  auto* dos = reinterpret_cast<IMAGE_DOS_HEADER*>(base);
  if (dos->e_magic != IMAGE_DOS_SIGNATURE) {
    return false;
  }
  auto* nt = reinterpret_cast<IMAGE_NT_HEADERS*>(base + dos->e_lfanew);
  if (nt->Signature != IMAGE_NT_SIGNATURE) {
    return false;
  }
  const IMAGE_DATA_DIRECTORY& imp_dir =
      nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
  if (imp_dir.VirtualAddress == 0 || imp_dir.Size == 0) {
    return false;
  }

  auto* import_desc =
      reinterpret_cast<IMAGE_IMPORT_DESCRIPTOR*>(base + imp_dir.VirtualAddress);
  for (; import_desc->Name != 0; ++import_desc) {
    const char* dll_name = reinterpret_cast<const char*>(base + import_desc->Name);
    if (::_stricmp(dll_name, "KERNEL32.dll") != 0 &&
        ::_stricmp(dll_name, "KERNELBASE.dll") != 0) {
      continue;
    }
    if (import_desc->OriginalFirstThunk == 0 || import_desc->FirstThunk == 0) {
      continue;
    }
    auto* orig_thunk = reinterpret_cast<IMAGE_THUNK_DATA*>(
        base + import_desc->OriginalFirstThunk);
    auto* iat_thunk =
        reinterpret_cast<IMAGE_THUNK_DATA*>(base + import_desc->FirstThunk);
    for (; orig_thunk->u1.AddressOfData != 0; ++orig_thunk, ++iat_thunk) {
      if (IMAGE_SNAP_BY_ORDINAL(orig_thunk->u1.Ordinal)) {
        continue;
      }
      auto* by_name = reinterpret_cast<IMAGE_IMPORT_BY_NAME*>(
          base + orig_thunk->u1.AddressOfData);
      if (::lstrcmpA(by_name->Name, "GetProcAddress") == 0) {
        DWORD old_protect = 0;
        if (::VirtualProtect(&iat_thunk->u1.Function, sizeof(ULONG_PTR),
                             PAGE_READWRITE, &old_protect)) {
          g_orig_get_proc_address =
              reinterpret_cast<FARPROC>(iat_thunk->u1.Function);
          iat_thunk->u1.Function =
              reinterpret_cast<ULONG_PTR>(&HookedGetProcAddress);
          DWORD dummy = 0;
          ::VirtualProtect(&iat_thunk->u1.Function, sizeof(ULONG_PTR),
                           old_protect, &dummy);
          return true;
        }
      }
    }
  }
  return false;
}

void TulisCatatanDiagnostikStartup(const wchar_t* baris) {
  wchar_t local_app_data[MAX_PATH] = {};
  if (::GetEnvironmentVariableW(L"LOCALAPPDATA", local_app_data, MAX_PATH) ==
      0) {
    return;
  }
  std::wstring path = std::wstring(local_app_data) + L"\\ZishofPos_gpu_diag.log";
  FILE* fp = nullptr;
  if (::_wfopen_s(&fp, path.c_str(), L"a, ccs=UTF-8") == 0 && fp != nullptr) {
    SYSTEMTIME st = {};
    ::GetLocalTime(&st);
    ::fwprintf(fp, L"[%04u-%02u-%02u %02u:%02u:%02u.%03u] %ls\n", st.wYear,
               st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
               st.wMilliseconds, baris);
    ::fclose(fp);
  }
}

LONG WINAPI PencatatCrashTakTertangani(EXCEPTION_POINTERS* info) {
  if (info != nullptr && info->ExceptionRecord != nullptr) {
    HMODULE fault_mod = nullptr;
    wchar_t mod_path[MAX_PATH] = L"(unknown)";
    void* addr = info->ExceptionRecord->ExceptionAddress;
    if (::GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                 GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                             reinterpret_cast<LPCWSTR>(addr), &fault_mod) &&
        fault_mod != nullptr) {
      ::GetModuleFileNameW(fault_mod, mod_path, MAX_PATH);
    }
    ULONG_PTR offset =
        fault_mod != nullptr
            ? (reinterpret_cast<ULONG_PTR>(addr) -
               reinterpret_cast<ULONG_PTR>(fault_mod))
            : 0;
    wchar_t buf[768] = {};
    ::swprintf_s(
        buf,
        L"UNHANDLED_EXCEPTION code=0x%08lX addr=0x%p module=%ls+0x%llX warp=%d",
        info->ExceptionRecord->ExceptionCode, addr, mod_path,
        static_cast<unsigned long long>(offset),
        g_force_d3d11_warp_active ? 1 : 0);
    TulisCatatanDiagnostikStartup(buf);

    // Bila suatu PC/laptop dengan GPU non-daftar-hitam tiba-tiba mengalami
    // crash di driver grafis pihak ketiga (`igd*`, `aticfx*`, `amdxn*`,
    // `nvwgf2*`), tulis penanda otomatis di `%LOCALAPPDATA%` agar peluncuran
    // berikutnya langsung beralih ke D3D11 WARP tanpa keluar sendiri lagi.
    std::wstring low_mod(mod_path);
    for (auto& ch : low_mod) {
      ch = static_cast<wchar_t>(std::towlower(ch));
    }
    if (low_mod.find(L"igd") != std::wstring::npos ||
        low_mod.find(L"igc") != std::wstring::npos ||
        low_mod.find(L"aticfx") != std::wstring::npos ||
        low_mod.find(L"amdxx") != std::wstring::npos ||
        low_mod.find(L"nvwgf") != std::wstring::npos ||
        low_mod.find(L"d3d11") != std::wstring::npos) {
      wchar_t local_app_data[MAX_PATH] = {};
      if (::GetEnvironmentVariableW(L"LOCALAPPDATA", local_app_data,
                                    MAX_PATH) > 0) {
        std::wstring auto_flag =
            std::wstring(local_app_data) + L"\\ZishofPos_force_warp.flag";
        HANDLE hf = ::CreateFileW(auto_flag.c_str(), GENERIC_WRITE,
                                  FILE_SHARE_READ, nullptr, CREATE_ALWAYS,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
        if (hf != INVALID_HANDLE_VALUE) {
          ::CloseHandle(hf);
        }
      }
    }
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

bool PerluFallbackD3D11Warp(const std::vector<std::string>& args) {
  wchar_t force_hw_env[32] = {};
  if (::GetEnvironmentVariableW(L"ZISHOF_FORCE_HARDWARE_GPU", force_hw_env,
                                32) > 0 &&
      force_hw_env[0] == L'1') {
    return false;
  }
  wchar_t force_warp_env[32] = {};
  if (::GetEnvironmentVariableW(L"ZISHOF_FORCE_WARP", force_warp_env, 32) > 0 &&
      force_warp_env[0] == L'1') {
    return true;
  }

  for (const auto& arg : args) {
    if (arg == "--hardware-gpu") {
      return false;
    }
    if (arg == "--warp" || arg == "--software-rendering") {
      return true;
    }
  }

  // Cek berkas penanda di sebelah `.exe` maupun penanda pemulihan otomatis
  // setelah crash driver GPU di `%LOCALAPPDATA%\ZishofPos_force_warp.flag`.
  wchar_t exe_path[MAX_PATH] = {};
  if (::GetModuleFileNameW(nullptr, exe_path, MAX_PATH) > 0) {
    std::wstring dir(exe_path);
    size_t sep = dir.find_last_of(L"\\/");
    if (sep != std::wstring::npos) {
      std::wstring flag_file = dir.substr(0, sep + 1) + L"force_warp.flag";
      if (::GetFileAttributesW(flag_file.c_str()) != INVALID_FILE_ATTRIBUTES) {
        return true;
      }
    }
  }
  wchar_t local_app_data[MAX_PATH] = {};
  if (::GetEnvironmentVariableW(L"LOCALAPPDATA", local_app_data, MAX_PATH) >
      0) {
    std::wstring auto_flag =
        std::wstring(local_app_data) + L"\\ZishofPos_force_warp.flag";
    if (::GetFileAttributesW(auto_flag.c_str()) != INVALID_FILE_ATTRIBUTES) {
      return true;
    }
  }

  IDXGIFactory* factory = nullptr;
  if (FAILED(::CreateDXGIFactory(__uuidof(IDXGIFactory),
                                 reinterpret_cast<void**>(&factory))) ||
      factory == nullptr) {
    return true;
  }

  bool fallback_warp = false;
  IDXGIAdapter* adapter = nullptr;
  if (SUCCEEDED(factory->EnumAdapters(0, &adapter)) && adapter != nullptr) {
    DXGI_ADAPTER_DESC desc = {};
    if (SUCCEEDED(adapter->GetDesc(&desc))) {
      std::wstring name(desc.Description);
      for (auto& ch : name) {
        ch = static_cast<wchar_t>(std::towlower(ch));
      }

      const UINT vid = desc.VendorId;
      const UINT did = desc.DeviceId;

      if (vid == 0x1414 ||
          name.find(L"microsoft basic") != std::wstring::npos ||
          name.find(L"standard vga") != std::wstring::npos) {
        fallback_warp = true;
      }

      // Intel Gen6 Sandy Bridge (HD 2000/3000: 0x0102..0x0126),
      // Intel Gen7 Ivy Bridge (HD 2500/4000: 0x0152..0x016A, termasuk Lenovo
      // ThinkPad X230 / T430), Intel Gen7.5 Haswell awal bila memakai driver
      // WDDM 1.x lawas, serta Bay Trail / Ironlake.
      if (vid == 0x8086) {
        const bool intel_legacy_id =
            (did >= 0x0042 && did <= 0x0046) ||
            (did >= 0x0102 && did <= 0x0126) ||
            (did >= 0x0152 && did <= 0x016A) ||
            (did >= 0x0F30 && did <= 0x0F33);
        const bool intel_legacy_name =
            name.find(L"hd graphics 4000") != std::wstring::npos ||
            name.find(L"hd graphics 3000") != std::wstring::npos ||
            name.find(L"hd graphics 2500") != std::wstring::npos ||
            name.find(L"hd graphics 2000") != std::wstring::npos ||
            (name.find(L"intel(r) hd graphics") == 0 && name.length() <= 22);
        if (intel_legacy_id || intel_legacy_name) {
          fallback_warp = true;
        }
      }

      if (fallback_warp) {
        wchar_t msg[512] = {};
        ::swprintf_s(
            msg,
            L"GPU lawas terdeteksi (VID=0x%04X DID=0x%04X '%ls') -> aktifkan "
            L"D3D11 WARP software rasterizer.",
            vid, did, desc.Description);
        TulisCatatanDiagnostikStartup(msg);
      }
    }
    adapter->Release();
  } else {
    fallback_warp = true;
  }

  factory->Release();
  return fallback_warp;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  ::SetUnhandledExceptionFilter(&PencatatCrashTakTertangani);

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  if (PerluFallbackD3D11Warp(command_line_arguments)) {
    g_force_d3d11_warp_active = true;
    const bool hooked = PasangPengalihWarpPadaFlutterDll();
    TulisCatatanDiagnostikStartup(
        hooked ? L"Pengalih IAT D3D11CreateDevice -> WARP aktif."
               : L"PERINGATAN: IAT GetProcAddress flutter_windows.dll tidak ditemukan.");
  }

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
#ifdef EBISNIS_VARIANT_ALBAHJAH
  const wchar_t* window_title = L"Al-Bahjah POS";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_AlBahjah";
#elif defined(EBISNIS_VARIANT_NAHL)
  const wchar_t* window_title = L"TokoQu Al-Bahjah An Nahl";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Nahl";
#elif defined(EBISNIS_VARIANT_MABDA)
  const wchar_t* window_title = L"Unit Pelayanan Al-Bahjah Bogor";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Mabda";
#elif defined(EBISNIS_VARIANT_INVENTORY_SALES)
  const wchar_t* window_title = L"eBisnis Inventory & Sales";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_InventorySales";
#elif defined(EBISNIS_VARIANT_ABCHICKEN)
  const wchar_t* window_title = L"dkb";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Dkb";
#elif defined(EBISNIS_VARIANT_APOTIK)
  const wchar_t* window_title = L"eBisnis POS Apotik";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Apotik";
#elif defined(EBISNIS_VARIANT_EMEDIK)
  const wchar_t* window_title = L"eBisnis POS eMedik";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Emedik";
#elif defined(EBISNIS_VARIANT_PETRA)
  const wchar_t* window_title = L"eKantin Petra";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Petra";
#elif defined(EBISNIS_VARIANT_MITRAINAP)
  const wchar_t* window_title = L"MitraInap";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_MitraInap";
#elif defined(EBISNIS_VARIANT_FROZENFOOD)
  const wchar_t* window_title = L"Sarimpi Jaya Frozen POS";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_FrozenFood";
#else
  const wchar_t* window_title = L"ebisnis";
  const wchar_t* app_mutex_name = L"Local\\ZishofPosAppMutex_Ebisnis";
#endif
  HANDLE app_mutex = ::CreateMutexW(nullptr, FALSE, app_mutex_name);
  if (!window.Create(window_title, origin, size)) {
    if (app_mutex != nullptr) {
      ::CloseHandle(app_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (app_mutex != nullptr) {
    ::CloseHandle(app_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
