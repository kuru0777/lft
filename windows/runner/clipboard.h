#ifndef RUNNER_CLIPBOARD_H_
#define RUNNER_CLIPBOARD_H_

#include <windows.h>

#include <functional>
#include <string>
#include <vector>

// Kullanıcının yapıştırmak istediği. Metni Flutter kendisi okur; o varken
// |image| false kalır, çünkü Excel gibi programlar metnin bir de resmini koyar.
struct ClipboardContent {
  std::vector<std::wstring> files;
  bool image = false;
};
ClipboardContent ReadClipboardContent(HWND window);

// Panodaki görseli hemen alır, |path|'e PNG olarak yazacak işi döner. İş yavaştır,
// COM ister ve başka bir iş parçacığında çalışabilir. Görsel yoksa boş döner.
std::function<bool()> TakeClipboardImage(HWND window, const std::wstring& path);

#endif  // RUNNER_CLIPBOARD_H_
