#include "note_images.h"

#include <commdlg.h>
#include <objidl.h>
#include <algorithm>
#include <memory>
#include <vector>
#include <variant>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

// Some Windows SDK versions use unqualified min/max with NOMINMAX.
namespace Gdiplus {
using std::max;
using std::min;
}
#include <gdiplus.h>

namespace {
using Bytes = std::vector<uint8_t>;
constexpr ULONG kLimit = 560 * 1024;
constexpr CLSID kJpeg = {0x557cf401, 0x1a04, 0x11d3,
                         {0x9a, 0x73, 0, 0, 0xf8, 0x1e, 0xf3, 0x2e}};
constexpr CLSID kPng = {0x557cf406, 0x1a04, 0x11d3,
                        {0x9a, 0x73, 0, 0, 0xf8, 0x1e, 0xf3, 0x2e}};

Bytes Encode(Gdiplus::Bitmap& image, const CLSID& format, ULONG limit) {
  IStream* stream = nullptr;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) return {};
  STATSTG info{};
  Bytes data;
  ULONG quality = 88;
  Gdiplus::EncoderParameters options{};
  options.Count = 1;
  options.Parameter[0].Guid = Gdiplus::EncoderQuality;
  options.Parameter[0].Type = Gdiplus::EncoderParameterValueTypeLong;
  options.Parameter[0].NumberOfValues = 1;
  options.Parameter[0].Value = &quality;
  const bool jpeg = limit == kClipboardImageLimit && IsEqualGUID(format, kJpeg);
  if (image.Save(stream, &format, jpeg ? &options : nullptr) == Gdiplus::Ok &&
      SUCCEEDED(stream->Stat(&info, STATFLAG_NONAME)) &&
      info.cbSize.QuadPart <= limit &&
      SUCCEEDED(stream->Seek({}, STREAM_SEEK_SET, nullptr))) {
    const ULONG size = info.cbSize.LowPart;
    data.resize(size);
    ULONG count = 0;
    if (FAILED(stream->Read(data.data(), size, &count)) || count != size)
      data.clear();
  }
  stream->Release();
  return data;
}

Bytes Resize(Gdiplus::Bitmap* source, bool clipboard = false) {
  if (!source || source->GetLastStatus() != Gdiplus::Ok) return {};
  const UINT w = source->GetWidth(), h = source->GetHeight();
  if (!w || !h || static_cast<uint64_t>(w) * h > 64000000) return {};
  const ULONG limit = clipboard ? kClipboardImageLimit : kLimit;
  const int bounds[] = {clipboard ? 4096 : 2048, clipboard ? 2560 : 1536,
                        clipboard ? 1600 : 1024, clipboard ? 1024 : 768};
  int last_jpeg_side = 0;
  for (int bound : bounds) {
    const double scale = std::min(1.0, static_cast<double>(bound) / std::max(w, h));
    const int width = std::max(1, static_cast<int>(w * scale));
    const int height = std::max(1, static_cast<int>(h * scale));
    if (clipboard && std::max(width, height) == last_jpeg_side) continue;
    const bool alpha = clipboard && bound == bounds[0] &&
                       (source->GetPixelFormat() & PixelFormatAlpha) != 0;
    Gdiplus::Bitmap frame(width, height, alpha ? PixelFormat32bppARGB : PixelFormat24bppRGB);
    {
      Gdiplus::Graphics g(&frame);
      if (!alpha) g.Clear(Gdiplus::Color(255, 255, 255));
      g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      if (g.DrawImage(source, 0, 0, width, height) != Gdiplus::Ok) return {};
    }
    if (bound == bounds[0]) {
      auto png = Encode(frame, kPng, limit);
      if (!png.empty()) return png;
    }
    if (alpha) continue;
    last_jpeg_side = std::max(width, height);
    auto jpeg = Encode(frame, kJpeg, limit);
    if (!jpeg.empty()) return jpeg;
  }
  return {};
}

// Keep the stream alive until GDI+ releases the image.
class StreamImage {
 public:
  explicit StreamImage(const Bytes& bytes) {
    if (bytes.empty() || bytes.size() > 64 * 1024 * 1024 ||
        FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream_))) return;
    const ULONG size = static_cast<ULONG>(bytes.size());
    ULONG written = 0;
    if (SUCCEEDED(stream_->Write(bytes.data(), size, &written)) && written == size &&
        SUCCEEDED(stream_->Seek({}, STREAM_SEEK_SET, nullptr))) {
      bitmap.reset(Gdiplus::Bitmap::FromStream(stream_));
    }
  }
  ~StreamImage() {
    bitmap.reset();
    if (stream_) stream_->Release();
  }
  std::unique_ptr<Gdiplus::Bitmap> bitmap;
 private:
  IStream* stream_ = nullptr;
};

HBITMAP DecodeImage(const Bytes& bytes) {
  StreamImage source(bytes);
  HBITMAP bitmap = nullptr;
  if (source.bitmap && source.bitmap->GetLastStatus() == Gdiplus::Ok &&
      source.bitmap->GetWidth() <= 4096 && source.bitmap->GetHeight() <= 4096) {
    source.bitmap->GetHBITMAP(Gdiplus::Color(255, 255, 255), &bitmap);
  }
  return bitmap;
}

bool CopyImage(HWND window, const Bytes& bytes) {
  if (bytes.empty() || bytes.size() > kLimit) return false;
  HBITMAP bitmap = DecodeImage(bytes);
  if (!bitmap) return false;
  bool copied = false;
  if (OpenClipboard(window)) {
    copied = EmptyClipboard() && SetClipboardData(CF_BITMAP, bitmap) != nullptr;
    CloseClipboard();
  }
  // Only a successful transfer gives Windows ownership of the bitmap.
  if (!copied) DeleteObject(bitmap);
  return copied;
}

Bytes Import(HWND window, bool paste, bool& cancelled) {
  std::unique_ptr<Gdiplus::Bitmap> source;
  if (paste) {
    if (!IsClipboardFormatAvailable(CF_BITMAP)) {
      cancelled = true;
      return {};
    }
    if (!OpenClipboard(window)) return {};
    auto handle = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
    if (handle) source.reset(Gdiplus::Bitmap::FromHBITMAP(handle, nullptr));
    CloseClipboard();
  } else {
    wchar_t path[32768]{};
    OPENFILENAMEW dialog{};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = window;
    dialog.lpstrFilter = L"Images\0*.jpg;*.jpeg;*.png;*.gif;*.bmp;*.tif;*.tiff\0";
    dialog.lpstrFile = path;
    dialog.nMaxFile = 32768;
    dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (!GetOpenFileNameW(&dialog)) {
      cancelled = CommDlgExtendedError() == 0;
      return {};
    }
    source.reset(Gdiplus::Bitmap::FromFile(path));
  }
  return Resize(source.get());
}
}  // namespace

// Called by the clipboard worker with an owned snapshot, never an OS handle
// borrowed past CloseClipboard. Each worker balances its own GDI+ session.
Bytes EncodeClipboardImage(HBITMAP snapshot, const Bytes& png) {
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  Bytes bytes;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) == Gdiplus::Ok) {
    if (snapshot) {
      std::unique_ptr<Gdiplus::Bitmap> image(Gdiplus::Bitmap::FromHBITMAP(snapshot, nullptr));
      bytes = Resize(image.get(), true);
    } else {
      StreamImage image(png);
      bytes = Resize(image.bitmap.get(), true);
    }
    Gdiplus::GdiplusShutdown(token);
  }
  if (snapshot) DeleteObject(snapshot);
  return bytes;
}

HBITMAP DecodeClipboardImage(const Bytes& bytes) {
  if (bytes.empty() || bytes.size() > kClipboardImageLimit) return nullptr;
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) return nullptr;
  HBITMAP bitmap = DecodeImage(bytes);
  Gdiplus::GdiplusShutdown(token);
  return bitmap;
}

void RegisterNoteImages(HWND window, flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<> channel(messenger, "memoir/images",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([window](const flutter::MethodCall<>& call,
      std::unique_ptr<flutter::MethodResult<>> result) {
    const bool paste = call.method_name() == "paste";
    const bool copy = call.method_name() == "copy";
    if (!copy && !paste && call.method_name() != "pick") return result->NotImplemented();
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok)
      return result->Error("IMAGE", "Image unavailable");
    if (copy) {
      const auto* bytes = std::get_if<Bytes>(call.arguments());
      const bool copied = bytes && CopyImage(window, *bytes);
      Gdiplus::GdiplusShutdown(token);
      return result->Success(flutter::EncodableValue(copied));
    }
    bool cancelled = false;
    auto data = Import(window, paste, cancelled);
    Gdiplus::GdiplusShutdown(token);
    if (cancelled) return result->Success();
    if (data.empty()) return result->Error("IMAGE", "Image unavailable");
    result->Success(flutter::EncodableValue(std::move(data)));
  });
}
