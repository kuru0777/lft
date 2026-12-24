#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "shell.h"
#include "win32_window.h"

// Flutter görünümünü taşıyan pencere. Dart'ın "lft/native" kanalından istediği
// Windows işleri de buradan geçer.
class FlutterWindow : public Win32Window {
 public:
  // |hidden| ise pencere, kullanıcı isteyene dek görünmez.
  FlutterWindow(const flutter::DartProject& project, bool hidden);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void OnNativeCall(const flutter::MethodCall<>& call,
                    std::unique_ptr<flutter::MethodResult<>> result);
  // |work|'ü arka planda çalıştırır, sonucunu Dart'a iletir.
  void AnswerLater(std::unique_ptr<flutter::MethodResult<>> result,
                   std::function<bool()> work);
  // Gizli, küçültülmüş ya da başka pencerenin arkasında da olsa öne getirir.
  void Reveal();
  // Kapatılan pencere yalnızca gizleniyor olsa da uygulamayı kapatır.
  void Exit();
  // Dart'a pencerenin görünüp görünmediğini bildirir.
  void TellVisible();
  void DeliverArguments();
  void AddTrayIcon();
  // Başka uygulamada metin kopyalandıkça Dart'a haber verir.
  void WatchClipboard(bool on);
  void OnCopied();
  // Süren aktarımın yüzdesi; aktarım yoksa -1.
  void SetProgress(int percent);
  void ShowProgress();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<>> native_channel_;
  // Arka planda sonucu beklenen çağrılar.
  std::map<WPARAM, std::unique_ptr<flutter::MethodResult<>>> waiting_;
  WPARAM last_waiting_ = 0;

  TrayIcon tray_;
  bool hidden_;
  // Flutter ilk karesini çizdi; daha önce gösterilen pencere boş görünür.
  bool painted_ = false;
  bool exiting_ = false;

  // Dart dinlemeye başlayana dek bekletilen dosyalar.
  std::vector<std::string> arguments_;
  bool dart_ready_ = false;

  bool watching_clipboard_ = false;
  int clipboard_attempts_ = 0;

  // Görev çubuğunda düğmemiz varken doludur.
  Microsoft::WRL::ComPtr<ITaskbarList3> taskbar_;
  int progress_ = -1;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
