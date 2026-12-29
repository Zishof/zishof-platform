#include <dxgi.h>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

#include <cwctype>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Mendeteksi GPU terintegrasi generasi lawas yang driver Direct3D 11-nya pada
// Windows 10/11 sering memutus paksa proses (TDR / Access Violation di
// igd10umd64.dll) tepat setelah 1-2 detik frame pertama Flutter/ANGLE dirender,
// misalnya Intel HD Graphics 2000/2500/3000/4000 (Sandy Bridge / Ivy Bridge
// seperti Lenovo ThinkPad X220/X230/T420/T430) atau Microsoft Basic Display.
//
// Bila terdeteksi (atau bila pengguna memasang berkas penanda `force_warp.flag`
// di sebelah executable / argumen `--software-rendering`), kita mengarahkan
// ANGLE ke renderer Direct3D 11 WARP resmi Microsoft (`ANGLE_DEFAULT_PLATFORM=warp`)
// SEBELUM engine Flutter dimuat, sehingga aplikasi 100% stabil dan tidak
// pernah force-close sendiri, sementara laptop modern tetap memakai GPU penuh.
bool PerluFallbackAngleWarp(const std::vector<std::string>& args) {
  wchar_t existing_env[64] = {};
  if (::GetEnvironmentVariableW(L"ANGLE_DEFAULT_PLATFORM", existing_env,
                                64) > 0) {
    return false;  // Hormati konfigurasi eksplisit bila sudah disetel.
  }

  for (const auto& arg : args) {
    if (arg == "--warp" || arg == "--software-rendering") {
      return true;
    }
  }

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

      // Microsoft Basic Display Adapter / tanpa VRAM dedicated & shared layak
      if (vid == 0x1414 ||
          name.find(L"microsoft basic") != std::wstring::npos ||
          name.find(L"standard vga") != std::wstring::npos) {
        fallback_warp = true;
      }

      // Intel Gen6 Sandy Bridge (HD 2000/3000: 0x0102..0x0126) &
      // Intel Gen7 Ivy Bridge (HD 2500/4000: 0x0152..0x016A, dipakai di
      // Lenovo ThinkPad X230 / T430) serta Bay Trail / GMA lawas.
      if (vid == 0x8086) {
        const bool intel_gen6_gen7_id =
            (did >= 0x0102 && did <= 0x0126) ||
            (did >= 0x0152 && did <= 0x016A) ||
            (did >= 0x0F30 && did <= 0x0F33) ||
            (did >= 0x0042 && did <= 0x0046);
        const bool intel_legacy_name =
            name.find(L"hd graphics 4000") != std::wstring::npos ||
            name.find(L"hd graphics 3000") != std::wstring::npos ||
            name.find(L"hd graphics 2500") != std::wstring::npos ||
            name.find(L"hd graphics 2000") != std::wstring::npos ||
            name.find(L"intel(r) hd graphics") == 0 &&
                name.length() <= 22;  // Gen1/SandyBridge/BayTrail generik
        if (intel_gen6_gen7_id || intel_legacy_name) {
          fallback_warp = true;
        }
      }
    }
    adapter->Release();
  } else {
    fallback_warp = true;
  }

  factory->Release();
  return fallback_warp;
}

void AktifkanAngleWarp() {
  ::SetEnvironmentVariableW(L"ANGLE_DEFAULT_PLATFORM", L"warp");
  ::_wputenv_s(L"ANGLE_DEFAULT_PLATFORM", L"warp");
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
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

  if (PerluFallbackAngleWarp(command_line_arguments)) {
    AktifkanAngleWarp();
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
