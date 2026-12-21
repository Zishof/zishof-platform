#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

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

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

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
