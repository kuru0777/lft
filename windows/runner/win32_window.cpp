#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <algorithm>

#include "resource.h"
#include "shell.h"

namespace {

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// Başlık çubuğu arayüzle tek parça görünsün. lib/ui/theme.dart'taki
// surfaceContainer ve onSurface renkleri.
struct Colors {
  COLORREF background;
  COLORREF text;
};
constexpr Colors kLight = {RGB(0xEE, 0xEC, 0xFB), RGB(0x1A, 0x1B, 0x25)};
constexpr Colors kDark = {RGB(0x1E, 0x1F, 0x29), RGB(0xE3, 0xE1, 0xEF)};

// Pencerenin son yeri burada durur. Anahtarı kaldırıcı siler (lft.iss).
constexpr wchar_t kPlaceKey[] = L"Software\\LFT";
constexpr wchar_t kPlaceValue[] = L"Window";
struct Place {
  // Büyütülmemiş hali, ekran koordinatıyla.
  RECT frame;
  UINT dpi;
  BOOL maximized;
};

bool LoadPlace(Place* place) {
  DWORD size = sizeof(*place);
  return RegGetValue(HKEY_CURRENT_USER, kPlaceKey, kPlaceValue,
                     RRF_RT_REG_BINARY, nullptr, place,
                     &size) == ERROR_SUCCESS &&
         size == sizeof(*place) && place->dpi != 0;
}

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

// Menüler de temaya uysun. Bunun belgelenmiş bir yolu yok; Explorer da
// uxtheme'in adsız işlevlerini kullanır: 135 SetPreferredAppMode (1, sisteme
// uy), 136 FlushMenuThemes. Eski Windows'ta bunlar bulunmaz.
void ThemeMenus() {
  const HMODULE uxtheme =
      LoadLibraryEx(L"uxtheme.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  const auto set_mode = reinterpret_cast<int(WINAPI*)(int)>(
      GetProcAddress(uxtheme, MAKEINTRESOURCEA(135)));
  const auto flush = reinterpret_cast<void(WINAPI*)()>(
      GetProcAddress(uxtheme, MAKEINTRESOURCEA(136)));
  if (set_mode != nullptr && flush != nullptr) {
    set_mode(1);
    flush();
  }
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClass;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClass;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClass, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title, const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  Place place;
  const bool known = LoadPlace(&place);
  if (!known) {
    place = {{0, 0, static_cast<LONG>(size.width),
              static_cast<LONG>(size.height)}, 96, FALSE};
  }
  const HMONITOR monitor =
      MonitorFromRect(&place.frame, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info = {sizeof(info)};
  GetMonitorInfo(monitor, &info);
  // Saklandığından beri ekran çıkarılmış ya da ölçeği değişmiş olabilir.
  const RECT& area = info.rcWork;
  const int dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const LONG width =
      std::min<LONG>(MulDiv(place.frame.right - place.frame.left, dpi,
                            place.dpi),
                     area.right - area.left);
  const LONG height =
      std::min<LONG>(MulDiv(place.frame.bottom - place.frame.top, dpi,
                            place.dpi),
                     area.bottom - area.top);
  const LONG left =
      known ? std::clamp(place.frame.left, area.left, area.right - width)
            : (area.left + area.right - width) / 2;
  const LONG top =
      known ? std::clamp(place.frame.top, area.top, area.bottom - height)
            : (area.top + area.bottom - height) / 2;

  // WS_CLIPCHILDREN: boyut değişirken zemin, Flutter'ın çizdiğini silmesin.
  HWND window = CreateWindow(
      window_class, title.c_str(),
      WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN |
          (place.maximized ? WS_MAXIMIZE : 0),
      left, top, width, height, nullptr, nullptr, GetModuleHandle(nullptr),
      this);

  if (!window) {
    return false;
  }

  UpdateTheme();

  return OnCreate();
}

void Win32Window::SavePlace() {
  WINDOWPLACEMENT placement = {sizeof(placement)};
  GetWindowPlacement(window_handle_, &placement);
  Place place = {
      placement.rcNormalPosition, GetDpiForWindow(window_handle_),
      placement.showCmd == SW_SHOWMAXIMIZED ||
          (placement.showCmd == SW_SHOWMINIMIZED &&
           (placement.flags & WPF_RESTORETOMAXIMIZED) != 0)};
  // rcNormalPosition görev çubuğunun bıraktığı alana göredir.
  MONITORINFO info = {sizeof(info)};
  GetMonitorInfo(MonitorFromRect(&place.frame, MONITOR_DEFAULTTONEAREST),
                 &info);
  OffsetRect(&place.frame, info.rcWork.left - info.rcMonitor.left,
             info.rcWork.top - info.rcMonitor.top);
  RegSetKeyValue(HKEY_CURRENT_USER, kPlaceKey, kPlaceValue, REG_BINARY, &place,
                 sizeof(place));
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ERASEBKGND: {
      const auto dc = reinterpret_cast<HDC>(wparam);
      const RECT rect = GetClientArea();
      SetDCBrushColor(dc, background_);
      FillRect(dc, &rect, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
      return 1;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme();
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme() {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  const BOOL dark = result == ERROR_SUCCESS && light_mode == 0;
  const Colors& colors = dark ? kDark : kLight;
  background_ = colors.background;
  DwmSetWindowAttribute(window_handle_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                        sizeof(dark));
  // Windows 10 bu ikisini tanımaz; başlık orada kendi renginde kalır.
  DwmSetWindowAttribute(window_handle_, DWMWA_CAPTION_COLOR,
                        &colors.background, sizeof(colors.background));
  DwmSetWindowAttribute(window_handle_, DWMWA_TEXT_COLOR, &colors.text,
                        sizeof(colors.text));
  ThemeMenus();
}
