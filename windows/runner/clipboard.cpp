#include "clipboard.h"

#include <shellapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <memory>

namespace {

using Microsoft::WRL::ComPtr;

// Açık pano; kapsamdan çıkınca kapanır.
class OpenedClipboard {
 public:
  explicit OpenedClipboard(HWND window) {
    // Başka bir uygulama panoyu bir an tutuyor olabilir.
    for (int attempt = 0; attempt < 10; attempt++) {
      if (::OpenClipboard(window)) {
        opened_ = true;
        return;
      }
      ::Sleep(20);
    }
  }
  ~OpenedClipboard() {
    if (opened_) {
      ::CloseClipboard();
    }
  }
  OpenedClipboard(const OpenedClipboard&) = delete;
  OpenedClipboard& operator=(const OpenedClipboard&) = delete;

  explicit operator bool() const { return opened_; }

 private:
  bool opened_ = false;
};

// Tarayıcılar ve ekran alıntısı aracı görseli hazır PNG olarak da koyar;
// saydamlık yalnızca onda kalır.
UINT PngFormat() { return ::RegisterClipboardFormatW(L"PNG"); }

std::vector<BYTE> ReadPng() {
  static constexpr BYTE kSignature[] = {0x89, 'P', 'N', 'G'};
  HANDLE data = ::GetClipboardData(PngFormat());
  const auto* start = static_cast<const BYTE*>(
      data == nullptr ? nullptr : ::GlobalLock(data));
  std::vector<BYTE> bytes;
  if (start != nullptr) {
    const size_t size = ::GlobalSize(data);
    if (size > sizeof(kSignature) &&
        ::memcmp(start, kSignature, sizeof(kSignature)) == 0) {
      bytes.assign(start, start + size);
    }
    ::GlobalUnlock(data);
  }
  return bytes;
}

bool WriteBytes(const std::wstring& path, const std::vector<BYTE>& bytes) {
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  const DWORD size = static_cast<DWORD>(bytes.size());
  DWORD written = 0;
  const bool done = ::WriteFile(file, bytes.data(), size, &written, nullptr) &&
                    written == size;
  ::CloseHandle(file);
  return done;
}

bool WritePng(const std::wstring& path, HBITMAP source) {
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmap> bitmap;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  // Çoğu uygulama saydamlık baytını boş bırakır; ona uyulsa görsel görünmezdi.
  return SUCCEEDED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                      CLSCTX_INPROC_SERVER,
                                      IID_PPV_ARGS(&factory))) &&
         SUCCEEDED(factory->CreateBitmapFromHBITMAP(
             source, nullptr, WICBitmapIgnoreAlpha, &bitmap)) &&
         SUCCEEDED(factory->CreateStream(&stream)) &&
         SUCCEEDED(stream->InitializeFromFilename(path.c_str(),
                                                  GENERIC_WRITE)) &&
         SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                          &encoder)) &&
         SUCCEEDED(encoder->Initialize(stream.Get(),
                                       WICBitmapEncoderNoCache)) &&
         SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) &&
         SUCCEEDED(frame->Initialize(nullptr)) &&
         SUCCEEDED(frame->SetPixelFormat(&format)) &&
         SUCCEEDED(frame->WriteSource(bitmap.Get(), nullptr)) &&
         SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit());
}

}  // namespace

ClipboardContent ReadClipboardContent(HWND window) {
  ClipboardContent content;
  if (::IsClipboardFormatAvailable(CF_HDROP)) {
    const OpenedClipboard clipboard(window);
    const auto drop = static_cast<HDROP>(
        clipboard ? ::GetClipboardData(CF_HDROP) : nullptr);
    const UINT count =
        drop == nullptr ? 0 : ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT index = 0; index < count; index++) {
      std::wstring path(::DragQueryFileW(drop, index, nullptr, 0) + 1, L'\0');
      path.resize(::DragQueryFileW(drop, index, path.data(),
                                   static_cast<UINT>(path.size())));
      content.files.push_back(std::move(path));
    }
  }
  content.image = content.files.empty() &&
                  !::IsClipboardFormatAvailable(CF_UNICODETEXT) &&
                  (::IsClipboardFormatAvailable(PngFormat()) ||
                   ::IsClipboardFormatAvailable(CF_BITMAP));
  return content;
}

std::function<bool()> TakeClipboardImage(HWND window,
                                         const std::wstring& path) {
  const OpenedClipboard clipboard(window);
  if (!clipboard) {
    return nullptr;
  }
  if (std::vector<BYTE> png = ReadPng(); !png.empty()) {
    return [path, png = std::move(png)] { return WriteBytes(path, png); };
  }
  // Panodaki, pano kapanınca başkasınındır.
  HANDLE source = ::GetClipboardData(CF_BITMAP);
  HANDLE copy = source == nullptr
                    ? nullptr
                    : ::CopyImage(source, IMAGE_BITMAP, 0, 0,
                                  LR_CREATEDIBSECTION);
  if (copy == nullptr) {
    return nullptr;
  }
  const std::shared_ptr<void> bitmap(copy, ::DeleteObject);
  return [path, bitmap] {
    return WritePng(path, static_cast<HBITMAP>(bitmap.get()));
  };
}
