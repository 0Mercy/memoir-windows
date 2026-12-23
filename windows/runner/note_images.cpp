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

Bytes Encode(Gdiplus::Bitmap& image, const CLSID& format) {
  IStream* stream = nullptr;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) return {};
  STATSTG info{};
  Bytes data;
  if (image.Save(stream, &format) == Gdiplus::Ok &&
      SUCCEEDED(stream->Stat(&info, STATFLAG_NONAME)) &&
      info.cbSize.QuadPart <= kLimit &&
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

Bytes Resize(Gdiplus::Bitmap* source) {
  if (!source || source->GetLastStatus() != Gdiplus::Ok) return {};
  const UINT w = source->GetWidth(), h = source->GetHeight();
  if (!w || !h || static_cast<uint64_t>(w) * h > 64000000) return {};
  for (int bound : {2048, 1536, 1024, 768}) {
    const double scale = std::min(1.0, static_cast<double>(bound) / std::max(w, h));
    const int width = std::max(1, static_cast<int>(w * scale));
    const int height = std::max(1, static_cast<int>(h * scale));
    Gdiplus::Bitmap frame(width, height, PixelFormat24bppRGB);
    {
      Gdiplus::Graphics g(&frame);
      g.Clear(Gdiplus::Color(255, 255, 255));
      g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      if (g.DrawImage(source, 0, 0, width, height) != Gdiplus::Ok) return {};
    }
    if (bound == 2048) {
      auto png = Encode(frame, kPng);
      if (!png.empty()) return png;
    }
    auto jpeg = Encode(frame, kJpeg);
    if (!jpeg.empty()) return jpeg;
  }
  return {};
}

bool CopyImage(HWND window, const Bytes& bytes) {
  if (bytes.empty() || bytes.size() > kLimit) return false;
  IStream* stream = nullptr;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) return false;
  HBITMAP bitmap = nullptr;
  const ULONG size = static_cast<ULONG>(bytes.size());
  ULONG written = 0;
  if (SUCCEEDED(stream->Write(bytes.data(), size, &written)) && written == size &&
      SUCCEEDED(stream->Seek({}, STREAM_SEEK_SET, nullptr))) {
    Gdiplus::Bitmap image(stream);
    if (image.GetLastStatus() == Gdiplus::Ok)
      image.GetHBITMAP(Gdiplus::Color(255, 255, 255), &bitmap);
  }
  stream->Release();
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
