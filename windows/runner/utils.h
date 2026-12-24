#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <functional>
#include <string>
#include <vector>

// Creates a console for the process, and redirects stdout and stderr to
// it for both the runner and the Flutter library.
void CreateAndAttachConsole();

std::string ToUtf8(const std::wstring& text);
std::wstring ToWide(const std::string& text);

std::wstring SystemDirectory();

// Komut satırındakiler, UTF-8. Dosya yolları tam yola çevrilir.
std::vector<std::string> GetCommandLineArguments();

// Uzun sürebilen sistem çağrıları içindir: pencere de Dart da aynı iş
// parçacığında çalışır ve o beklerse ikisi de durur. |work| COM kullanabilir.
void RunInBackground(std::function<void()> work);

#endif  // RUNNER_UTILS_H_
