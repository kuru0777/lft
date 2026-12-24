// lft_share.exe: Paylaş penceresinde LFT seçilince Windows bunu çalıştırır.
// Paylaşılanı uygulamaya verip çıkar.
//
// Windows'un paylaşım hedefleri için istediği pakette (AppxManifest.xml) yalnız
// bu program vardır. lft.exe sıradan bir program olarak kalır; ayarları ve
// açılışı pakete bağlı olmaz.

#include <windows.h>

#include <winrt/Windows.ApplicationModel.Activation.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.ShareTarget.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>

#include <chrono>
#include <filesystem>
#include <string>
#include <vector>

#include "../runner/shell.h"

namespace fs = std::filesystem;
using namespace winrt::Windows::ApplicationModel;
using namespace winrt::Windows::ApplicationModel::Activation;
using namespace winrt::Windows::ApplicationModel::DataTransfer;
using namespace winrt::Windows::Storage;

namespace {

// Yalnızca paylaşan uygulamanın içinde duran dosyalar buraya kopyalanır. LFT
// onları paylaşım bittikten sonra da okuyor olabilir; bir gün sonra silinirler.
// Klasörü kaldırıcı da siler (lft.iss).
fs::path CopyFolder() {
  const fs::path folder = fs::temp_directory_path() / L"LFT-Paylas";
  std::error_code error;
  fs::create_directories(folder, error);
  const auto old = fs::file_time_type::clock::now() - std::chrono::hours(24);
  for (const auto& entry : fs::directory_iterator(folder, error)) {
    std::error_code ignored;
    if (fs::last_write_time(entry.path(), ignored) < old) {
      fs::remove_all(entry.path(), ignored);
    }
  }
  return folder;
}

winrt::hstring CopyOut(const StorageFile& file) {
  const StorageFolder folder =
      StorageFolder::GetFolderFromPathAsync(CopyFolder().c_str()).get();
  return file
      .CopyAsync(folder, file.Name(), NameCollisionOption::GenerateUniqueName)
      .get()
      .Path();
}

std::vector<std::string> ReadFiles(const DataPackageView& data) {
  std::vector<std::string> paths;
  if (!data.Contains(StandardDataFormats::StorageItems())) {
    return paths;
  }
  for (const IStorageItem& item : data.GetStorageItemsAsync().get()) {
    winrt::hstring path = item.Path();
    if (path.empty()) {
      if (const auto file = item.try_as<StorageFile>()) {
        path = CopyOut(file);
      }
    }
    if (!path.empty()) {
      paths.push_back(winrt::to_string(path));
    }
  }
  return paths;
}

std::wstring ReadText(const DataPackageView& data) {
  std::wstring text;
  if (data.Contains(StandardDataFormats::Text())) {
    text = data.GetTextAsync().get();
  }
  if (data.Contains(StandardDataFormats::WebLink())) {
    const std::wstring link{data.GetWebLinkAsync().get().RawUri()};
    if (text.find(link) == std::wstring::npos) {
      text += (text.empty() ? L"" : L"\n") + link;
    }
  }
  return text;
}

void StartApp() {
  const fs::path program = fs::path(ExecutablePath()).parent_path() / L"lft.exe";
  std::wstring command = L"\"" + program.wstring() + L"\"";
  STARTUPINFOW startup = {sizeof(startup)};
  PROCESS_INFORMATION process = {};
  winrt::check_bool(::CreateProcessW(program.c_str(), command.data(), nullptr,
                                     nullptr, FALSE, 0, nullptr, nullptr,
                                     &startup, &process));
  // Kullanıcı kendisi başlatmış gibi yeni pencere öne gelebilsin.
  ::AllowSetForegroundWindow(process.dwProcessId);
  ::CloseHandle(process.hThread);
  ::CloseHandle(process.hProcess);
}

// LFT kapalıysa açar. Kapanmakta olan kopya da yeni açılan da dosyaları hemen
// almaz, bu yüzden bir süre yeniden denenir.
bool SendToApp(const std::vector<std::string>& arguments) {
  bool started = false;
  const ULONGLONG deadline = ::GetTickCount64() + 10000;
  while (!ForwardToRunningInstance(arguments)) {
    if (::GetTickCount64() > deadline) {
      return false;
    }
    if (!started && ::FindWindowW(kWindowClass, nullptr) == nullptr) {
      StartApp();
      started = true;
    }
    ::Sleep(100);
  }
  return true;
}

void Deliver(const ShareTarget::ShareOperation& operation) {
  std::vector<std::string> arguments = ReadFiles(operation.Data());
  if (arguments.empty()) {
    const std::wstring text = ReadText(operation.Data());
    if (text.empty()) {
      operation.ReportError(Tr(L"Bu içerik LFT ile gönderilemiyor.",
                               L"LFT cannot send this kind of content."));
      return;
    }
    // Kodlanır, çünkü her argüman tek satırda taşınır.
    arguments.push_back(
        kTextFlag + winrt::to_string(
                        winrt::Windows::Foundation::Uri::EscapeComponent(text)));
  }
  arguments.insert(arguments.begin(), kSharedFlag);
  operation.ReportDataRetrieved();
  if (SendToApp(arguments)) {
    operation.ReportCompleted();
  } else {
    operation.ReportError(Tr(L"LFT açılamadı. Yeniden dene.",
                             L"Could not open LFT. Try again."));
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE, _In_ wchar_t*,
                      _In_ int) {
  winrt::init_apartment();
  try {
    const auto activation =
        AppInstance::GetActivatedEventArgs().try_as<ShareTargetActivatedEventArgs>();
    if (activation == nullptr) {
      return EXIT_FAILURE;
    }
    const auto operation = activation.ShareOperation();
    try {
      Deliver(operation);
      return EXIT_SUCCESS;
    } catch (const winrt::hresult_error& error) {
      operation.ReportError(Tr(L"LFT paylaşılanı okuyamadı. ",
                               L"LFT could not read what was shared. ") +
                            error.message());
    }
  } catch (const std::exception&) {
  } catch (const winrt::hresult_error&) {
    // Paket olmadan, elle çalıştırılmış.
  }
  return EXIT_FAILURE;
}
