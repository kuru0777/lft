#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <objbase.h>
#include <shellapi.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>
#include <thread>

namespace {

// app_controller.dart'taki reportFlag ile aynı.
constexpr wchar_t kReportFlag[] = L"--report=";

// Yolu açacak olan kopyanın çalışma klasörü bizimkinden başkadır.
std::wstring FullPath(const std::wstring& path) {
  std::wstring full(32768, L'\0');
  const DWORD length = ::GetFullPathNameW(
      path.c_str(), static_cast<DWORD>(full.size()), full.data(), nullptr);
  if (length == 0 || length >= full.size()) {
    return path;
  }
  full.resize(length);
  return full;
}

}  // namespace

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::string ToUtf8(const std::wstring& text) {
  const int length = ::WideCharToMultiByte(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0,
      nullptr, nullptr);
  std::string narrow(length, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        narrow.data(), length, nullptr, nullptr);
  return narrow;
}

std::wstring ToWide(const std::string& text) {
  const int length = ::MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        wide.data(), length);
  return wide;
}

std::wstring SystemDirectory() {
  wchar_t path[MAX_PATH] = {};
  ::GetSystemDirectoryW(path, MAX_PATH);
  return path;
}

std::vector<std::string> GetCommandLineArguments() {
  int count = 0;
  wchar_t** list = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (list == nullptr) {
    return {};
  }
  std::vector<std::string> arguments;
  // İlki programın kendi adıdır.
  for (int i = 1; i < count; i++) {
    std::wstring argument = list[i];
    if (argument.rfind(kReportFlag, 0) == 0) {
      argument = kReportFlag + FullPath(argument.substr(wcslen(kReportFlag)));
    } else if (argument.rfind(L"--", 0) != 0) {
      argument = FullPath(argument);
    }
    arguments.push_back(ToUtf8(argument));
  }
  ::LocalFree(list);
  return arguments;
}

void RunInBackground(std::function<void()> work) {
  std::thread([work = std::move(work)] {
    const HRESULT ready = ::CoInitializeEx(
        nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    work();
    if (SUCCEEDED(ready)) {
      ::CoUninitialize();
    }
  }).detach();
}
