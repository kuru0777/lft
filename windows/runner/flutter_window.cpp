#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <optional>
#include <string>

#include "clipboard.h"
#include "firewall.h"
#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

// Kurulum, güncellemeden önce kapanmamızı bununla ister: uygulama yalnızca
// saatin yanında bir simge olarak duruyor olabilir (lft.iss).
const UINT kQuitMessage = ::RegisterWindowMessageW(L"LFT_QUIT");

// Explorer yeniden başlayınca ya da ana ekranın ölçeği değişince gelir;
// simgeler yeniden konmalıdır.
const UINT kTaskbarCreatedMessage =
    ::RegisterWindowMessageW(L"TaskbarCreated");

// Görev çubuğunda düğmemiz her belirdiğinde gelir.
const UINT kTaskbarButtonMessage =
    ::RegisterWindowMessageW(L"TaskbarButtonCreated");

// Arka plandaki iş bitti: wparam çağrının numarası, lparam sonuç.
constexpr UINT kAnswerMessage = WM_APP + 2;

// Son pano değişikliğinden biraz sonra çalar, çünkü bazı uygulamalar art arda
// birkaç kez yazar.
constexpr UINT_PTR kClipboardTimer = 1;
constexpr UINT_PTR kTrayTimer = 2;

// Argümandaki |key| değeri; yoksa ya da başka türdeyse |fallback|.
template <typename T>
T Argument(const flutter::MethodCall<>& call, const char* key,
           T fallback = T()) {
  const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
  if (map != nullptr) {
    const auto entry = map->find(flutter::EncodableValue(key));
    if (entry != map->end()) {
      if (const T* value = std::get_if<T>(&entry->second)) {
        return *value;
      }
    }
  }
  return fallback;
}

bool IsTrue(const flutter::MethodCall<>& call) {
  const bool* value = std::get_if<bool>(call.arguments());
  return value != nullptr && *value;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool hidden)
    : project_(project), hidden_(hidden) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  native_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "lft/native",
      &flutter::StandardMethodCodec::GetInstance());
  native_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<>& call,
             std::unique_ptr<flutter::MethodResult<>> result) {
        OnNativeCall(call, std::move(result));
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    painted_ = true;
    if (!hidden_) {
      Reveal();
      return;
    }
    // Windows ilk ShowWindow'da, programı başlatanın istediği görünümü uygular.
    // Burada harcansın ki simgeden açılan pencere küçük ya da gizli kalmasın.
    ::ShowWindow(GetHandle(), SW_HIDE);
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnNativeCall(
    const flutter::MethodCall<>& call,
    std::unique_ptr<flutter::MethodResult<>> result) {
  const std::string& method = call.method_name();
  if (method == "firewallAllows") {
    AnswerLater(std::move(result), FirewallAllows);
  } else if (method == "allowThroughFirewall") {
    AnswerLater(std::move(result),
                [window = GetHandle()] { return AllowThroughFirewall(window); });
  } else if (method == "ready") {
    dart_ready_ = true;
    TellVisible();
    DeliverArguments();
    result->Success();
  } else if (method == "setBackground") {
    if (!Argument<bool>(call, "on")) {
      tray_.Remove();
    } else if (!tray_.active()) {
      AddTrayIcon();
    }
    result->Success();
  } else if (method == "showWindow") {
    Reveal();
    result->Success();
  } else if (method == "notify") {
    HWND window = GetHandle();
    if (tray_.active() && (!::IsWindowVisible(window) || ::IsIconic(window))) {
      tray_.Notify(ToWide(Argument<std::string>(call, "title")),
                   ToWide(Argument<std::string>(call, "text")));
    } else {
      // Pencere öne gelene dek görev çubuğundaki düğme yanıp söner.
      FLASHWINFO info = {sizeof(info), window, FLASHW_TRAY | FLASHW_TIMERNOFG,
                         0, 0};
      ::FlashWindowEx(&info);
    }
    result->Success();
  } else if (method == "keepAwake") {
    ::SetThreadExecutionState(ES_CONTINUOUS |
                              (IsTrue(call) ? ES_SYSTEM_REQUIRED : 0));
    result->Success();
  } else if (method == "setWork") {
    SetProgress(Argument<int>(call, "progress", -1));
    result->Success();
  } else if (method == "reveal") {
    if (const auto* path = std::get_if<std::string>(call.arguments())) {
      RunInBackground([path = ToWide(*path)] { ShowInExplorer(path); });
    }
    result->Success();
  } else if (method == "shellOptions") {
    result->Success(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("autostart"),
         flutter::EncodableValue(AutostartEnabled())},
        {flutter::EncodableValue("menu"),
         flutter::EncodableValue(ShellMenuEnabled())},
    }));
  } else if (method == "setAutostart") {
    SetAutostart(IsTrue(call));
    result->Success();
  } else if (method == "setShellMenu") {
    SetShellMenu(Argument<bool>(call, "on"),
                 ToWide(Argument<std::string>(call, "id")),
                 ToWide(Argument<std::string>(call, "name")));
    result->Success();
  } else if (method == "setClipboardShared") {
    WatchClipboard(IsTrue(call));
    result->Success();
  } else if (method == "readClip") {
    const ClipboardContent content = ReadClipboardContent(GetHandle());
    flutter::EncodableMap answer;
    if (!content.files.empty()) {
      flutter::EncodableList files;
      for (const std::wstring& file : content.files) {
        files.push_back(flutter::EncodableValue(ToUtf8(file)));
      }
      answer[flutter::EncodableValue("files")] =
          flutter::EncodableValue(std::move(files));
    }
    answer[flutter::EncodableValue("image")] =
        flutter::EncodableValue(content.image);
    result->Success(flutter::EncodableValue(std::move(answer)));
  } else if (method == "saveClipImage") {
    const auto* path = std::get_if<std::string>(call.arguments());
    std::function<bool()> save =
        path == nullptr ? nullptr
                        : TakeClipboardImage(GetHandle(), ToWide(*path));
    if (save) {
      AnswerLater(std::move(result), std::move(save));
    } else {
      result->Success(flutter::EncodableValue(false));
    }
  } else if (method == "writeClip") {
    result->Success(flutter::EncodableValue(WriteClipboardText(
        GetHandle(), ToWide(Argument<std::string>(call, "text")))));
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::AnswerLater(
    std::unique_ptr<flutter::MethodResult<>> result,
    std::function<bool()> work) {
  const WPARAM id = ++last_waiting_;
  waiting_[id] = std::move(result);
  // Pencere bu arada kapandıysa ileti hiçbir yere gitmez; OnDestroy bekleyenleri
  // yanıtlamış olur.
  RunInBackground([window = GetHandle(), id, work = std::move(work)] {
    ::PostMessageW(window, kAnswerMessage, id, work());
  });
}

void FlutterWindow::Reveal() {
  hidden_ = false;
  if (!painted_) {
    return;
  }
  HWND window = GetHandle();
  // Büyütülmüş pencereyi SW_SHOW, Explorer'dan başlatılınca küçültür.
  ::ShowWindow(window, ::IsIconic(window)   ? SW_RESTORE
                       : ::IsZoomed(window) ? SW_SHOWMAXIMIZED
                                            : SW_SHOW);
  ::SetForegroundWindow(window);
}

void FlutterWindow::Exit() {
  exiting_ = true;
  ::PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
}

void FlutterWindow::TellVisible() {
  if (dart_ready_ && native_channel_) {
    native_channel_->InvokeMethod(
        "visible", std::make_unique<flutter::EncodableValue>(
                       ::IsWindowVisible(GetHandle()) != FALSE));
  }
}

void FlutterWindow::DeliverArguments() {
  if (!dart_ready_ || arguments_.empty()) {
    return;
  }
  flutter::EncodableList list;
  for (const std::string& argument : arguments_) {
    list.push_back(flutter::EncodableValue(argument));
  }
  arguments_.clear();
  native_channel_->InvokeMethod(
      "paths", std::make_unique<flutter::EncodableValue>(std::move(list)));
}

void FlutterWindow::AddTrayIcon() {
  if (!tray_.Add(GetHandle())) {
    ::SetTimer(GetHandle(), kTrayTimer, 2000, nullptr);
  }
}

void FlutterWindow::WatchClipboard(bool on) {
  if (on == watching_clipboard_) {
    return;
  }
  watching_clipboard_ = on;
  if (on) {
    ::AddClipboardFormatListener(GetHandle());
  } else {
    ::RemoveClipboardFormatListener(GetHandle());
    ::KillTimer(GetHandle(), kClipboardTimer);
  }
}

void FlutterWindow::OnCopied() {
  std::wstring text;
  if (!ReadCopiedText(GetHandle(), &text)) {
    if (++clipboard_attempts_ < 10) {
      ::SetTimer(GetHandle(), kClipboardTimer, 100, nullptr);
    }
    return;
  }
  if (!text.empty()) {
    native_channel_->InvokeMethod(
        "copied", std::make_unique<flutter::EncodableValue>(ToUtf8(text)));
  }
}

void FlutterWindow::SetProgress(int percent) {
  if (percent >= 0 && progress_ < 0) {
    ::ShutdownBlockReasonCreate(GetHandle(), Tr(L"Dosya aktarımı sürüyor", L"A file transfer is running"));
  } else if (percent < 0 && progress_ >= 0) {
    ::ShutdownBlockReasonDestroy(GetHandle());
  }
  progress_ = percent;
  ShowProgress();
}

void FlutterWindow::ShowProgress() {
  if (taskbar_ == nullptr) {
    return;
  }
  if (progress_ < 0) {
    taskbar_->SetProgressState(GetHandle(), TBPF_NOPROGRESS);
  } else {
    taskbar_->SetProgressValue(GetHandle(), progress_, 100);
  }
}

void FlutterWindow::OnDestroy() {
  tray_.Remove();
  WatchClipboard(false);
  for (auto& [id, result] : waiting_) {
    result->Success();
  }
  waiting_.clear();
  native_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE) {
    SavePlace();
    if (tray_.active() && !exiting_) {
      ::ShowWindow(hwnd, SW_HIDE);
      return 0;
    }
    exiting_ = true;
  }
  if (message == kQuitMessage) {
    Exit();
    return 0;
  }
  if (message == kTaskbarCreatedMessage && tray_.active()) {
    tray_.Remove();
    AddTrayIcon();
    return 0;
  }
  if (message == kTaskbarButtonMessage) {
    // Yeni düğme ilerlemeyi bilmez.
    if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                     CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(&taskbar_))) &&
        SUCCEEDED(taskbar_->HrInit())) {
      ShowProgress();
    }
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case kAnswerMessage:
      if (const auto call = waiting_.find(wparam); call != waiting_.end()) {
        call->second->Success(flutter::EncodableValue(lparam != 0));
        waiting_.erase(call);
      }
      return 0;
    case TrayIcon::kMessage:
      switch (LOWORD(lparam)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
        case NIN_BALLOONUSERCLICK:
          Reveal();
          break;
        case WM_CONTEXTMENU:
          // Klavyeyle açılınca imleç başka yerdedir; wparam simgeyi gösterir.
          switch (tray_.ShowMenu(
              {GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)})) {
            case TrayIcon::Choice::kOpen:
              Reveal();
              break;
            case TrayIcon::Choice::kExit:
              Exit();
              break;
            case TrayIcon::Choice::kNone:
              break;
          }
          break;
      }
      return 0;
    case WM_WINDOWPOSCHANGED:
      // WM_SHOWWINDOW, küçültülmüş ya da büyütülmüş pencere gösterilince gelmez.
      if ((reinterpret_cast<const WINDOWPOS*>(lparam)->flags &
           (SWP_SHOWWINDOW | SWP_HIDEWINDOW)) != 0) {
        TellVisible();
      }
      break;
    case WM_COPYDATA:
      // Kapanırken gelen dosyalar kaybolurdu; gönderen bizim yerimize geçer.
      if (exiting_) {
        return FALSE;
      }
      if (bool wants_window = false;
          ReadForwardedArguments(lparam, &arguments_, &wants_window)) {
        if (wants_window) {
          Reveal();
        }
        DeliverArguments();
        return TRUE;
      }
      break;
    case WM_CLIPBOARDUPDATE:
      clipboard_attempts_ = 0;
      ::SetTimer(hwnd, kClipboardTimer, 150, nullptr);
      return 0;
    case WM_TIMER:
      if (wparam == kClipboardTimer) {
        ::KillTimer(hwnd, kClipboardTimer);
        OnCopied();
        return 0;
      }
      if (wparam == kTrayTimer) {
        ::KillTimer(hwnd, kTrayTimer);
        if (tray_.active()) {
          AddTrayIcon();
        }
        return 0;
      }
      break;
    case WM_QUERYENDSESSION:
      // Windows kapanış ekranında SetProgress'teki nedeni gösterir, kararı
      // kullanıcıya bırakır.
      return progress_ < 0;
    case WM_ENDSESSION:
      if (wparam) {
        SavePlace();
      }
      break;
    case WM_GETMINMAXINFO: {
      const double scale = ::GetDpiForWindow(hwnd) / 96.0;
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = static_cast<LONG>(400 * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(480 * scale);
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
