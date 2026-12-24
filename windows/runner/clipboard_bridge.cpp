#include "clipboard_bridge.h"

#include <shellapi.h>
#include <algorithm>
#include <cstring>
#include <cwchar>
#include <variant>
#include "resource.h"
#include "note_images.h"

namespace {
using Value = flutter::EncodableValue;
constexpr UINT kTray = WM_APP + 161;
constexpr UINT kImageReady = WM_APP + 163;
constexpr int kLimit = 65536;
using Bytes = std::vector<uint8_t>;
constexpr UINT_PTR kRetry = 0x4d57;

// Consult exclusion formats before requesting any text. Unreadable markers
// are treated conservatively. The vault writes both DWORDs as zero.
bool Excluded() {
  static const UINT exclude = RegisterClipboardFormatW(
      L"ExcludeClipboardContentFromMonitorProcessing");
  static const UINT flags[] = {RegisterClipboardFormatW(L"CanIncludeInClipboardHistory"),
                               RegisterClipboardFormatW(L"CanUploadToCloudClipboard")};
  if (!exclude || IsClipboardFormatAvailable(CF_HDROP) ||
      IsClipboardFormatAvailable(exclude)) return true;
  for (const UINT format : flags) {
    if (!format) return true;
    if (!IsClipboardFormatAvailable(format)) continue;
    const HANDLE item = GetClipboardData(format);
    if (!item || GlobalSize(item) < sizeof(DWORD)) return true;
    auto data = static_cast<const DWORD*>(GlobalLock(item));
    if (!data) return true;
    const bool blocked = *data != 1;
    GlobalUnlock(item);
    if (blocked) return true;
  }
  return false;
}

std::string CopyText() {
  if (!IsClipboardFormatAvailable(CF_UNICODETEXT)) return {};
  const HANDLE data = GetClipboardData(CF_UNICODETEXT);
  if (!data) return {};
  const auto capacity = GlobalSize(data) / sizeof(wchar_t);
  const auto text = static_cast<const wchar_t*>(GlobalLock(data));
  if (!text) return {};
  std::string result;
  const size_t length = wcsnlen_s(text, (std::min)(capacity, static_cast<size_t>(kLimit + 1)));
  if (length && length < capacity && length <= kLimit) {
    const int count = static_cast<int>(length);
    const int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, count,
                                         nullptr, 0, nullptr, nullptr);
    if (bytes > 0 && bytes <= kLimit) {
      result.resize(bytes);
      if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, count,
                               result.data(), bytes, nullptr, nullptr)) result.clear();
    }
  }
  GlobalUnlock(data);
  return result;
}

bool Write(UINT format, const void* data, size_t size) {
  if (!format) return false;
  HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, size);
  if (!mem) return false;
  if (auto target = GlobalLock(mem)) {
    std::memcpy(target, data, size);
    GlobalUnlock(mem);
    if (SetClipboardData(format, mem)) return true;
  }
  GlobalFree(mem);
  return false;
}
// Prefer a registered PNG, including its alpha channel. CF_BITMAP is also
// synthesized by Windows for DIB/DIBV5 screenshots.
Bytes ReadPng(UINT format) {
  if (!format || !IsClipboardFormatAvailable(format)) return {};
  const HANDLE item = GetClipboardData(format);
  const SIZE_T size = item ? GlobalSize(item) : 0;
  if (size < 24 || size > 64 * 1024 * 1024) return {};
  auto data = static_cast<const uint8_t*>(GlobalLock(item));
  if (!data) return {};
  Bytes result;
  if (std::memcmp(data, "\x89PNG\r\n\x1a\n", 8) == 0) {
    const auto dimension = [](const uint8_t* p) -> uint32_t {
      return (static_cast<uint32_t>(p[0]) << 24) | (p[1] << 16) | (p[2] << 8) | p[3];
    };
    const uint64_t pixels = static_cast<uint64_t>(dimension(data + 16)) * dimension(data + 20);
    if (pixels && pixels <= 64000000) result.assign(data, data + size);
  }
  GlobalUnlock(item);
  return result;
}

HBITMAP Snapshot() {
  if (!IsClipboardFormatAvailable(CF_BITMAP)) return nullptr;
  auto image = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  BITMAP info{};
  if (!image || !GetObjectW(image, sizeof(info), &info) ||
      info.bmWidth <= 0 || info.bmHeight <= 0 ||
      static_cast<uint64_t>(info.bmWidth) * info.bmHeight > 64000000) return nullptr;
  return static_cast<HBITMAP>(CopyImage(image, IMAGE_BITMAP, 0, 0, LR_CREATEDIBSECTION));
}
}  // namespace

void ClipboardBridge::Register(HWND window, flutter::BinaryMessenger* messenger) {
  window_ = window;
  channel_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "memoir/clipboard", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const flutter::MethodCall<>& call,
      std::unique_ptr<flutter::MethodResult<>> result) {
    const auto active = std::get_if<bool>(call.arguments());
    if (call.method_name() == "enabled") {
      const auto mode = std::get_if<int32_t>(call.arguments());
      Enable(mode ? *mode : 0);
    } else if (call.method_name() == "watch") {
      if (!Watch(active && *active)) return result->Error("WATCH_FAILED");
    } else if (call.method_name() == "paste" || call.method_name() == "restore") {
      return result->Success(Value(call.arguments() &&
          Paste(*call.arguments(), call.method_name() == "restore")));
    } else {
      return result->NotImplemented();
    }
    result->Success();
  });
}

void ClipboardBridge::Stop() {
  Enable(0);
  channel_.reset();
}

void ClipboardBridge::Enable(int mode) {
  if (!mode) Watch(false);
  mode_ = mode;
  if (tray_ == (mode != 0)) return;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window_;
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTray;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"Memoir");
  tray_ = Shell_NotifyIconW(mode ? NIM_ADD : NIM_DELETE, &icon) && mode != 0;
}

bool ClipboardBridge::Watch(bool active) {
  if (watching_ == active) return true;
  if (active) {
    if (!mode_ || !AddClipboardFormatListener(window_)) return false;
    sequence_ = GetClipboardSequenceNumber();
  } else {
    KillTimer(window_, kRetry);
    RemoveClipboardFormatListener(window_);
    image_waiting_ = false;
    if (encoder_.joinable()) encoder_.join();
    encoded_.clear();
  }
  watching_ = active;
  return true;
}

void ClipboardBridge::Read() {
  KillTimer(window_, kRetry);
  if (sequence_ == GetClipboardSequenceNumber() &&
      (!image_waiting_ || encoder_.joinable())) return;
  // Another clipboard listener can briefly hold the lock during notification.
  if (!OpenClipboard(window_)) {
    if (read_retries_++ < 3 && SetTimer(window_, kRetry, 30, nullptr)) return;
    image_waiting_ = false;
    return;
  }
  const bool already_announced = image_waiting_ && sequence_ == GetClipboardSequenceNumber();
  image_waiting_ = false;
  std::string text;
  Bytes png;
  HBITMAP snapshot = nullptr;
  if (!Excluded()) {
    static const UINT png_format = RegisterClipboardFormatW(L"PNG");
    static const UINT mime_format = RegisterClipboardFormatW(L"image/png");
    // While a previous image is encoding, remember only the new revision.
    // Snapshot it once the worker is free, only if it is still the latest.
    if (encoder_.joinable() && (IsClipboardFormatAvailable(png_format) ||
                                IsClipboardFormatAvailable(mime_format) ||
                                IsClipboardFormatAvailable(CF_BITMAP))) {
      image_waiting_ = true;
    } else {
      png = ReadPng(png_format);
      if (png.empty()) png = ReadPng(mime_format);
      if (png.empty()) snapshot = Snapshot();
      if (png.empty() && !snapshot) text = CopyText();
    }
  }
  sequence_ = GetClipboardSequenceNumber();
  CloseClipboard();
  if (!already_announced) channel_->InvokeMethod("changed", nullptr);
  if (!text.empty()) {
    channel_->InvokeMethod("copy", std::make_unique<Value>(text));
  } else if (snapshot || !png.empty()) {
    encoding_sequence_ = sequence_;
    encoder_ = std::thread([this, snapshot, data = std::move(png)] {
      encoded_ = EncodeClipboardImage(snapshot, data);
      PostMessageW(window_, kImageReady, encoding_sequence_, 0);
    });
  }
}

void ClipboardBridge::FinishImage() {
  encoder_.join();
  Bytes image;
  image.swap(encoded_);
  if (image_waiting_ || sequence_ != GetClipboardSequenceNumber()) {
    Read();
  } else if (sequence_ == encoding_sequence_ && !image.empty()) {
    channel_->InvokeMethod("copy", std::make_unique<Value>(std::move(image)));
  }
}

bool ClipboardBridge::Paste(const Value& data, bool user_action) {
  if (!user_action && (!watching_ || encoder_.joinable() || image_waiting_)) return false;
  const auto* text = std::get_if<std::string>(&data);
  const auto* image = std::get_if<Bytes>(&data);
  HBITMAP bitmap = nullptr;
  std::wstring wide;
  if (text) {
    if (text->empty() || text->size() > kLimit) return false;
    const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(), -1, nullptr, 0);
    if (count <= 1) return false;
    wide.resize(count);
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(), -1, wide.data(), count))
      return false;
  } else if (image) {
    bitmap = DecodeClipboardImage(*image);
    if (!bitmap) return false;
  } else {
    return false;
  }
  bool ok = false;
  if (OpenClipboard(window_)) {
    if (user_action || sequence_ == GetClipboardSequenceNumber()) {
      const DWORD no = 0;
      image_waiting_ = false;
      if (EmptyClipboard() &&
          Write(RegisterClipboardFormatW(L"CanUploadToCloudClipboard"), &no, sizeof(no))) {
        if (bitmap) {
          ok = SetClipboardData(CF_BITMAP, bitmap) != nullptr;
          if (ok && image && image->front() == 0x89)
            Write(RegisterClipboardFormatW(L"PNG"), image->data(), image->size());
        } else {
          ok = Write(CF_UNICODETEXT, wide.data(), wide.size() * sizeof(wchar_t));
        }
      }
      sequence_ = GetClipboardSequenceNumber();
    }
    CloseClipboard();
  }
  if (bitmap && !ok) DeleteObject(bitmap);
  return ok;
}

bool ClipboardBridge::Handle(UINT message, WPARAM id, LPARAM param) {
  if (!mode_) return false;
  if (message == kImageReady && encoder_.joinable() && id == encoding_sequence_) {
    FinishImage();
    return true;
  }
  static const UINT taskbar = RegisterWindowMessageW(L"TaskbarCreated");
  if (taskbar && message == taskbar) {
    tray_ = false;
    Enable(mode_);
  }
  if (message == WM_CLIPBOARDUPDATE && watching_) {
    read_retries_ = 0;
    Read();
  }
  if (message == WM_TIMER && id == kRetry && watching_) Read();
  if (message == WM_CLOSE && tray_) {
    ShowWindow(window_, SW_MINIMIZE);
    return true;
  }
  if (message != kTray) return false;
  UINT command = 0;
  if (param == WM_LBUTTONUP) command = 1;
  if (param == WM_RBUTTONUP) {
    POINT point{};
    GetCursorPos(&point);
    HMENU menu = CreatePopupMenu();
    const bool chinese = PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_CHINESE;
    AppendMenuW(menu, MF_STRING, 1, chinese ? L"\u6253\u5f00 Memoir" : L"Open Memoir");
    if (mode_ & 1) AppendMenuW(menu, MF_STRING, 2, chinese ? L"\u5173\u95ed\u8de8\u8bbe\u5907\u526a\u8d34\u677f" : L"Turn Off Cross-Device Clipboard");
    if (mode_ & 2) AppendMenuW(menu, MF_STRING, 4, chinese ? L"\u6682\u505c\u8bb0\u5f55\u526a\u8d34\u677f\u5386\u53f2" : L"Pause Clipboard History");
    AppendMenuW(menu, MF_STRING, 3, chinese ? L"\u9000\u51fa Memoir" : L"Quit Memoir");
    SetForegroundWindow(window_);
    command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0, window_, nullptr);
    DestroyMenu(menu);
  }
  if (command == 1) {
    ShowWindow(window_, SW_RESTORE);
    SetForegroundWindow(window_);
  } else if (command == 2) {
    channel_->InvokeMethod("pause", nullptr);
  } else if (command == 4) {
    channel_->InvokeMethod("pauseHistory", nullptr);
  } else if (command == 3) {
    Enable(0);
    PostMessageW(window_, WM_CLOSE, 0, 0);
  }
  return true;
}
