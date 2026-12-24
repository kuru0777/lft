#include "shell.h"

#include <shlobj.h>

#include "resource.h"

namespace {

constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
// Görev Yöneticisi'nin açılış listesindeki aç/kapa düğmesi burada durur.
constexpr wchar_t kApprovedKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\"
    L"StartupApproved\\Run";
constexpr wchar_t kValueName[] = L"LFT";

constexpr const wchar_t* kMenuKeys[] = {
    L"Software\\Classes\\*\\shell\\LFT",
    L"Software\\Classes\\Directory\\shell\\LFT",
};

constexpr const wchar_t* kQuickMenuKeys[] = {
    L"Software\\Classes\\*\\shell\\LFTQuick",
    L"Software\\Classes\\Directory\\shell\\LFTQuick",
};

// WM_COPYDATA iletilerimizi tanıtır.
constexpr ULONG_PTR kPathsTag = 0x4c465431;

// Dart da bundan uzununu göndermez (SharedClipboard.maxLength).
constexpr size_t kMaxCopiedText = 200000;

std::wstring ReadString(const std::wstring& key, const wchar_t* name) {
  std::wstring value(32768, L'\0');
  DWORD bytes = static_cast<DWORD>(value.size() * sizeof(wchar_t));
  if (::RegGetValueW(HKEY_CURRENT_USER, key.c_str(), name, RRF_RT_REG_SZ,
                     nullptr, value.data(), &bytes) != ERROR_SUCCESS) {
    return L"";
  }
  value.resize(bytes / sizeof(wchar_t) - 1);
  return value;
}

// Değer zaten böyleyse false döner.
bool WriteString(const std::wstring& key, const wchar_t* name,
                 const std::wstring& value) {
  if (ReadString(key, name) == value) {
    return false;
  }
  ::RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ, value.c_str(),
                    static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
  return true;
}

std::wstring AutostartCommand() {
  return L"\"" + ExecutablePath() + L"\" --background";
}

// |metric|, SM_CXSMICON gibi kullanılacağı yerin boyudur. Simgeler ana ekranda
// görünür; onun ölçeği penceremizin bulunduğu ekranınkinden başka olabilir.
HICON LoadAppIcon(int metric) {
  const UINT taskbar =
      ::GetDpiForWindow(::FindWindowW(L"Shell_TrayWnd", nullptr));
  const int size = ::GetSystemMetricsForDpi(
      metric, taskbar != 0 ? taskbar : ::GetDpiForSystem());
  return static_cast<HICON>(::LoadImageW(::GetModuleHandleW(nullptr),
                                         MAKEINTRESOURCEW(IDI_APP_ICON),
                                         IMAGE_ICON, size, size, 0));
}

std::wstring MenuCommand() { return L"\"" + ExecutablePath() + L"\" \"%1\""; }

// Bir şey değiştiyse true döner.
bool WriteMenuEntry(const std::wstring& key, const std::wstring& label,
                    const std::wstring& command) {
  bool changed = WriteString(key, nullptr, label);
  changed |= WriteString(key, L"Icon", L"\"" + ExecutablePath() + L"\"");
  // Yoksa 15'ten çok dosya seçilince satır kaybolur.
  changed |= WriteString(key, L"MultiSelectModel", L"Player");
  changed |= WriteString(key + L"\\command", nullptr, command);
  return changed;
}

bool DeleteMenuEntry(const wchar_t* key) {
  return ::RegDeleteTreeW(HKEY_CURRENT_USER, key) == ERROR_SUCCESS;
}

// Panodaki bu adlı biçimde duran DWORD sıfır mı?
bool IsZero(const wchar_t* format) {
  HANDLE data = ::GetClipboardData(::RegisterClipboardFormatW(format));
  if (data == nullptr || ::GlobalSize(data) < sizeof(DWORD)) {
    return false;
  }
  const auto* value = static_cast<const DWORD*>(::GlobalLock(data));
  const bool zero = value != nullptr && *value == 0;
  ::GlobalUnlock(data);
  return zero;
}

// Parola yöneticileri gizli metni pano geçmişinden böyle uzak tutar.
bool IsPrivate() {
  for (const wchar_t* format :
       {L"ExcludeClipboardContentFromMonitorProcessing",
        L"Clipboard Viewer Ignore"}) {
    if (::IsClipboardFormatAvailable(::RegisterClipboardFormatW(format))) {
      return true;
    }
  }
  return IsZero(L"CanIncludeInClipboardHistory") ||
         IsZero(L"CanUploadToCloudClipboard");
}

}  // namespace

std::wstring ExecutablePath() {
  std::wstring path(32768, L'\0');
  path.resize(::GetModuleFileNameW(nullptr, path.data(),
                                   static_cast<DWORD>(path.size())));
  return path;
}

const wchar_t* Tr(const wchar_t* turkish, const wchar_t* english) {
  return PRIMARYLANGID(::GetUserDefaultUILanguage()) == LANG_TURKISH ? turkish
                                                                     : english;
}

bool AutostartEnabled() {
  if (ReadString(kRunKey, kValueName) != AutostartCommand()) {
    return false;
  }
  BYTE state[12] = {};
  DWORD size = sizeof(state);
  const bool known =
      ::RegGetValueW(HKEY_CURRENT_USER, kApprovedKey, kValueName,
                     RRF_RT_REG_BINARY, nullptr, state,
                     &size) == ERROR_SUCCESS;
  // İlk bayt tekse kullanıcı Görev Yöneticisi'nden kapatmıştır.
  return !known || (state[0] & 1) == 0;
}

void SetAutostart(bool enabled) {
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kApprovedKey, kValueName);
  if (enabled) {
    WriteString(kRunKey, kValueName, AutostartCommand());
  } else {
    ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kValueName);
  }
}

bool ShellMenuEnabled() {
  for (const wchar_t* key : kMenuKeys) {
    if (ReadString(std::wstring(key) + L"\\command", nullptr) !=
        MenuCommand()) {
      return false;
    }
  }
  return true;
}

void SetShellMenu(bool enabled, const std::wstring& target_id,
                  const std::wstring& target_name) {
  const std::wstring label = Tr(L"LFT ile gönder", L"Send with LFT");
  bool changed = false;
  for (const wchar_t* key : kMenuKeys) {
    changed |= enabled ? WriteMenuEntry(key, label, MenuCommand())
                       : DeleteMenuEntry(key);
  }
  // Numara komut satırına yazılır; onaltılık rakamdan başkası geçmesin.
  const bool quick =
      enabled && !target_id.empty() &&
      target_id.find_first_not_of(L"0123456789abcdef") == std::wstring::npos;
  std::wstring name;
  for (const wchar_t letter : target_name) {
    // Tek & görünmez, sonraki harfin altını çizerdi.
    name += letter == L'&' ? L"&&" : std::wstring(1, letter);
  }
  for (const wchar_t* key : kQuickMenuKeys) {
    changed |= quick ? WriteMenuEntry(key, label + L": " + name,
                                      L"\"" + ExecutablePath() + L"\" --to=" +
                                          target_id + L" \"%1\"")
                     : DeleteMenuEntry(key);
  }
  // Explorer bunu duyunca bütün simgelerini yeniler. Dart ise her açılışta
  // çağırır.
  if (changed) {
    ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  }
}

void ShowInExplorer(const std::wstring& path) {
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  PIDLIST_ABSOLUTE item = nullptr;
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      FAILED(::SHParseDisplayName(path.c_str(), nullptr, &item, 0, nullptr))) {
    return;
  }
  if ((attributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    SHELLEXECUTEINFOW info = {sizeof(info)};
    info.fMask = SEE_MASK_IDLIST | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
    info.lpIDList = item;
    info.nShow = SW_SHOWNORMAL;
    ::ShellExecuteExW(&info);
  } else {
    ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
  }
  ::ILFree(item);
}

bool ForwardToRunningInstance(const std::vector<std::string>& arguments) {
  HWND window = ::FindWindowW(kWindowClass, nullptr);
  if (window == nullptr) {
    return false;
  }
  // Öne geçme hakkı yalnızca kullanıcının az önce başlattığı programda, yani
  // bizdedir.
  DWORD process = 0;
  ::GetWindowThreadProcessId(window, &process);
  ::AllowSetForegroundWindow(process);

  std::string joined;
  for (const std::string& argument : arguments) {
    joined += argument + '\n';
  }
  COPYDATASTRUCT data = {};
  data.dwData = kPathsTag;
  data.cbData = static_cast<DWORD>(joined.size());
  data.lpData = joined.data();
  DWORD_PTR accepted = FALSE;
  return ::SendMessageTimeoutW(window, WM_COPYDATA, 0,
                               reinterpret_cast<LPARAM>(&data), SMTO_NORMAL,
                               10000, &accepted) != 0 &&
         accepted != FALSE;
}

bool ReadForwardedArguments(LPARAM lparam, std::vector<std::string>* arguments,
                            bool* wants_window) {
  const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
  if (data == nullptr || data->dwData != kPathsTag) {
    return false;
  }
  const std::string joined(static_cast<const char*>(data->lpData),
                           data->cbData);
  for (size_t start = 0, end;
       (end = joined.find('\n', start)) != std::string::npos;
       start = end + 1) {
    arguments->push_back(joined.substr(start, end - start));
  }
  *wants_window = joined.rfind(kTargetFlag, 0) != 0;
  return true;
}

bool ReadCopiedText(HWND window, std::wstring* text) {
  text->clear();
  // Bizim koyduğumuz, zaten başka cihazdan gelmiştir.
  if (::GetClipboardOwner() == window ||
      !::IsClipboardFormatAvailable(CF_UNICODETEXT)) {
    return true;
  }
  if (!::OpenClipboard(window)) {
    return false;
  }
  if (!IsPrivate()) {
    HANDLE data = ::GetClipboardData(CF_UNICODETEXT);
    const auto* start = static_cast<const wchar_t*>(
        data == nullptr ? nullptr : ::GlobalLock(data));
    if (start != nullptr) {
      const size_t length =
          ::wcsnlen(start, ::GlobalSize(data) / sizeof(wchar_t));
      if (length <= kMaxCopiedText) {
        text->assign(start, length);
      }
      ::GlobalUnlock(data);
    }
  }
  ::CloseClipboard();
  return true;
}

bool WriteClipboardText(HWND window, const std::wstring& text) {
  // Başka bir uygulama panoyu bir an tutuyor olabilir.
  for (int attempt = 0; !::OpenClipboard(window); attempt++) {
    if (attempt == 10) {
      return false;
    }
    ::Sleep(20);
  }
  bool written = false;
  const size_t bytes = (text.size() + 1) * sizeof(wchar_t);
  HGLOBAL data = ::GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (data != nullptr) {
    ::memcpy(::GlobalLock(data), text.c_str(), bytes);
    ::GlobalUnlock(data);
    ::EmptyClipboard();
    written = ::SetClipboardData(CF_UNICODETEXT, data) != nullptr;
    if (!written) {
      ::GlobalFree(data);
    }
  }
  ::CloseClipboard();
  return written;
}

NOTIFYICONDATAW TrayIcon::Data() const {
  NOTIFYICONDATAW data = {sizeof(data)};
  data.hWnd = owner_;
  data.uID = 1;
  return data;
}

bool TrayIcon::Add(HWND owner) {
  owner_ = owner;
  if (icon_ == nullptr) {
    icon_ = LoadAppIcon(SM_CXSMICON);
  }
  NOTIFYICONDATAW data = Data();
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kMessage;
  data.hIcon = icon_;
  ::wcscpy_s(data.szTip, L"LFT");
  // Meşgul Explorer simgeyi eklediği halde yanıtı geciktirebilir; o zaman
  // ikincisi başarılı olur.
  if (!::Shell_NotifyIconW(NIM_ADD, &data) &&
      !::Shell_NotifyIconW(NIM_MODIFY, &data)) {
    return false;
  }
  data.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &data);
  return true;
}

void TrayIcon::Remove() {
  if (owner_ != nullptr) {
    NOTIFYICONDATAW data = Data();
    ::Shell_NotifyIconW(NIM_DELETE, &data);
    owner_ = nullptr;
  }
  if (icon_ != nullptr) {
    ::DestroyIcon(icon_);
    icon_ = nullptr;
  }
}

void TrayIcon::Notify(const std::wstring& title, const std::wstring& text) {
  NOTIFYICONDATAW data = Data();
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON | NIIF_RESPECT_QUIET_TIME;
  ::wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
  // Boş metin bildirimi göstermez, kaldırır.
  ::wcsncpy_s(data.szInfo, text.empty() ? L" " : text.c_str(), _TRUNCATE);
  HICON large = LoadAppIcon(SM_CXICON);
  data.hBalloonIcon = large;
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
  if (large != nullptr) {
    ::DestroyIcon(large);
  }
}

TrayIcon::Choice TrayIcon::ShowMenu(POINT at) {
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING, 1, Tr(L"LFT'yi aç", L"Open LFT"));
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, 2, Tr(L"Çıkış", L"Exit"));
  ::SetMenuDefaultItem(menu, 1, FALSE);
  // Öne geçmezsek başka yere tıklanınca menü açık kalır.
  ::SetForegroundWindow(owner_);
  const int choice = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, at.x, at.y, 0,
      owner_, nullptr);
  ::DestroyMenu(menu);
  return choice == 1   ? Choice::kOpen
         : choice == 2 ? Choice::kExit
                       : Choice::kNone;
}
