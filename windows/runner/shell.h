#ifndef RUNNER_SHELL_H_
#define RUNNER_SHELL_H_

#include <windows.h>
#include <shellapi.h>

#include <string>
#include <vector>

// Uygulamaya kendi penceresi dışından ulaşılan yerler: saatin yanındaki simge,
// oturumla açılma, sağ tık menüsü ve ikinci kez çalıştırma. Flutter kullanmaz;
// Paylaş penceresinin programı da (../share/main.cpp) bununla derlenir.

// lft.iss de pencereyi bu adla arar.
inline constexpr wchar_t kWindowClass[] = L"LFT_WINDOW";

// Oturum açılırken verilir: pencere görünmeden başla.
inline constexpr char kHiddenFlag[] = "--background";

// Ardından gelen dosya doğrudan numarası verilen cihaza gider.
// app_controller.dart'taki targetFlag ile aynı.
inline constexpr char kTargetFlag[] = "--to=";

// Paylaş penceresinden gelenler seçili olanların yerine geçer; ikincisi yüzde
// kodlu metni taşır. app_controller.dart ile aynı.
inline constexpr char kSharedFlag[] = "--shared";
inline constexpr char kTextFlag[] = "--text=";

std::wstring ExecutablePath();

// Windows'un görüntüleme dili Türkçeyse ilki. Dart'taki karşılığı:
// lib/core/language.dart
const wchar_t* Tr(const wchar_t* turkish, const wchar_t* english);

// Kullanıcının kayıt defterindeki ayarlar. Kayıt, uygulamanın başka klasördeki
// bir kopyasınınsa kapalı sayılır.
bool AutostartEnabled();
void SetAutostart(bool enabled);
bool ShellMenuEnabled();
// |target_id| boş değilse menüde o cihaza doğrudan gönderen ikinci bir satır
// daha olur.
void SetShellMenu(bool enabled, const std::wstring& target_id = L"",
                  const std::wstring& target_name = L"");

// Klasörü açar, dosyayı ise klasöründe seçili gösterir. Yerinde yoksa bir şey
// yapmaz. COM ister ve yavaş olabilir.
void ShowInExplorer(const std::wstring& path);

// |arguments|'ı (UTF-8) çalışan kopyaya verir ve öne geçmesine izin verir.
// Kopya henüz pencere açmadıysa ya da kapanıyorsa false döner; az sonra yeniden
// denenebilir.
bool ForwardToRunningInstance(const std::vector<std::string>& arguments);

// Yukarıdakinin gönderdiği WM_COPYDATA'yı |arguments|'a ekler; ileti başka bir
// şeyse false döner. |wants_window|, gelenleri kullanıcının görmesi gerektiğini
// söyler.
bool ReadForwardedArguments(LPARAM lparam, std::vector<std::string>* arguments,
                            bool* wants_window);

// Başka bir uygulamada kopyalanan metin. Pano meşgulse false döner, sonra
// yeniden denenmeli. Paylaşılacak bir şey yoksa |text| boş kalır; parola
// yöneticisinin gizli işaretledikleri de buna girer.
bool ReadCopiedText(HWND window, std::wstring* text);
bool WriteClipboardText(HWND window, const std::wstring& text);

// Saatin yanındaki simge.
class TrayIcon {
 public:
  // Pencereye gönderilir; olay LOWORD(lparam), yeri wparam'dadır.
  static constexpr UINT kMessage = WM_APP + 1;

  ~TrayIcon() { Remove(); }

  // Görev çubuğu henüz hazır değilse false döner; yeniden çağrılmalı.
  bool Add(HWND owner);
  void Remove();
  bool active() const { return owner_ != nullptr; }

  void Notify(const std::wstring& title, const std::wstring& text);

  enum class Choice { kNone, kOpen, kExit };
  // Menüyü |at| noktasında açar ve seçimi bekler.
  Choice ShowMenu(POINT at);

 private:
  NOTIFYICONDATAW Data() const;

  HWND owner_ = nullptr;
  HICON icon_ = nullptr;
};

#endif  // RUNNER_SHELL_H_
