#include "firewall.h"

#include <netfw.h>
#include <shellapi.h>
#include <wrl/client.h>

#include <atomic>
#include <memory>
#include <string>
#include <type_traits>

#include "shell.h"
#include "utils.h"

namespace {

using Microsoft::WRL::ComPtr;

struct KeyCloser {
  void operator()(HKEY key) const { ::RegCloseKey(key); }
};
using RegistryKey = std::unique_ptr<std::remove_pointer_t<HKEY>, KeyCloser>;

bool SamePath(const std::wstring& a, const std::wstring& b) {
  return ::CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) ==
         CSTR_EQUAL;
}

// Bağlı olunan ağların, güvenlik duvarı açık olan türleri
// (NET_FW_PROFILE_TYPE2). Hiçbir şey süzülmüyorsa sıfır.
long FilteredProfiles() {
  ComPtr<INetFwPolicy2> policy;
  if (FAILED(::CoCreateInstance(__uuidof(NetFwPolicy2), nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&policy)))) {
    return 0;
  }
  long active = 0;
  long filtered = 0;
  policy->get_CurrentProfileTypes(&active);
  for (long profile : {NET_FW_PROFILE2_DOMAIN, NET_FW_PROFILE2_PRIVATE,
                       NET_FW_PROFILE2_PUBLIC}) {
    VARIANT_BOOL enabled = VARIANT_FALSE;
    if ((active & profile) != 0 &&
        SUCCEEDED(policy->get_FirewallEnabled(
            static_cast<NET_FW_PROFILE_TYPE2>(profile), &enabled)) &&
        enabled != VARIANT_FALSE) {
      filtered |= profile;
    }
  }
  return filtered;
}

}  // namespace

// Kurallar kayıt defterinden okunur: yönetici izni istemez ve COM'la tek tek
// gezmekten çok daha hızlıdır.
bool FirewallAllows() {
  const long needed = FilteredProfiles();
  if (needed == 0) {
    return true;
  }
  HKEY opened = nullptr;
  if (::RegOpenKeyExW(HKEY_LOCAL_MACHINE,
                      L"SYSTEM\\CurrentControlSet\\Services\\SharedAccess\\"
                      L"Parameters\\FirewallPolicy\\FirewallRules",
                      0, KEY_READ, &opened) != ERROR_SUCCESS) {
    return true;
  }
  const RegistryKey key(opened);
  const std::wstring self = ExecutablePath();
  long tcp = 0;
  long udp = 0;
  long blocked = 0;
  std::wstring name(16384, L'\0');
  std::wstring data(32768, L'\0');
  for (DWORD index = 0;; index++) {
    DWORD name_length = static_cast<DWORD>(name.size());
    DWORD data_bytes = static_cast<DWORD>((data.size() - 1) * sizeof(wchar_t));
    DWORD type = 0;
    const LSTATUS status = ::RegEnumValueW(
        key.get(), index, name.data(), &name_length, nullptr, &type,
        reinterpret_cast<BYTE*>(data.data()), &data_bytes);
    if (status == ERROR_MORE_DATA) {
      continue;
    }
    if (status != ERROR_SUCCESS) {
      break;
    }
    if (type != REG_SZ) {
      continue;
    }
    // v2.31|Action=Allow|Active=TRUE|Dir=In|Protocol=6|Profile=Public|App=...|
    std::wstring rule(data.data(), data_bytes / sizeof(wchar_t));
    bool active = false, inbound = false, allow = false, mine = false;
    long profiles = 0;
    std::wstring protocol;
    for (size_t start = 0; start < rule.size();) {
      size_t end = rule.find(L'|', start);
      if (end == std::wstring::npos) {
        end = rule.size();
      }
      const std::wstring field = rule.substr(start, end - start);
      start = end + 1;
      if (field == L"Active=TRUE") {
        active = true;
      } else if (field == L"Dir=In") {
        inbound = true;
      } else if (field == L"Action=Allow") {
        allow = true;
      } else if (field == L"Profile=Domain") {
        profiles |= NET_FW_PROFILE2_DOMAIN;
      } else if (field == L"Profile=Private") {
        profiles |= NET_FW_PROFILE2_PRIVATE;
      } else if (field == L"Profile=Public") {
        profiles |= NET_FW_PROFILE2_PUBLIC;
      } else if (field.rfind(L"Protocol=", 0) == 0) {
        protocol = field.substr(9);
      } else if (field.rfind(L"App=", 0) == 0) {
        std::wstring app(32768, L'\0');
        const DWORD length = ::ExpandEnvironmentStringsW(
            field.c_str() + 4, app.data(), static_cast<DWORD>(app.size()));
        app.resize(length > 0 ? length - 1 : 0);
        mine = SamePath(app, self);
      }
    }
    if (!active || !inbound || !mine) {
      continue;
    }
    if (profiles == 0) {
      profiles = needed;
    }
    if (!allow) {
      blocked |= profiles;
      continue;
    }
    if (protocol.empty() || protocol == L"6") {
      tcp |= profiles;
    }
    if (protocol.empty() || protocol == L"17") {
      udp |= profiles;
    }
  }
  return (needed & blocked) == 0 && (needed & ~tcp) == 0 &&
         (needed & ~udp) == 0;
}

bool AllowThroughFirewall(HWND owner) {
  // Onay penceresi açıkken düğmeye yeniden basılırsa ikincisi açılmasın.
  static std::atomic_flag asking = ATOMIC_FLAG_INIT;
  if (asking.test_and_set()) {
    return false;
  }
  const std::wstring system = SystemDirectory();
  const std::wstring netsh = system + L"\\netsh.exe advfirewall firewall ";
  const std::wstring program = L"program=\"" + ExecutablePath() + L"\"";
  // Eski bir engelleme kuralı, eklenen izin kuralından üstün olurdu. /d,
  // cmd'nin AutoRun ayarındaki komutu yönetici izniyle çalıştırmasını önler.
  const std::wstring arguments =
      L"/d /s /c \"" + netsh + L"delete rule name=all dir=in " + program +
      L" & " + netsh + L"add rule name=LFT dir=in action=allow profile=any " +
      L"remoteip=localsubnet " + program + L"\"";
  const std::wstring shell = system + L"\\cmd.exe";

  SHELLEXECUTEINFOW info = {sizeof(info)};
  // Bu iş parçacığı birazdan biter; başlatma işi ona kalmasın.
  info.fMask = SEE_MASK_NOASYNC;
  info.hwnd = owner;
  info.lpVerb = L"runas";
  info.lpFile = shell.c_str();
  info.lpParameters = arguments.c_str();
  info.lpDirectory = system.c_str();
  info.nShow = SW_HIDE;
  const bool allowed = ::ShellExecuteExW(&info) != FALSE;
  asking.clear();
  return allowed;
}
