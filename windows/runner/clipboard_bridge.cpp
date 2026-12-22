#include "clipboard_bridge.h"

#include <shellapi.h>
#include <algorithm>
#include <cstring>
#include <cwchar>
#include <variant>
#include "resource.h"

namespace {
using Value = flutter::EncodableValue;
constexpr UINT kTray = WM_APP + 161;
constexpr int kLimit = 65536;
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
  if (Excluded() || !IsClipboardFormatAvailable(CF_UNICODETEXT)) return {};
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
}  // namespace

void ClipboardBridge::Register(HWND window, flutter::BinaryMessenger* messenger) {
  window_ = window;
  channel_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "memoir/clipboard", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const flutter::MethodCall<>& call,
      std::unique_ptr<flutter::MethodResult<>> result) {
    const auto active = std::get_if<bool>(call.arguments());
    if (call.method_name() == "enabled") {
      Enable(active && *active);
    } else if (call.method_name() == "watch") {
      if (!Watch(active && *active)) return result->Error("WATCH_FAILED");
    } else if (call.method_name() == "paste") {
      const auto text = std::get_if<std::string>(call.arguments());
      if (watching_ && text) Paste(*text);
    } else {
      return result->NotImplemented();
    }
    result->Success();
  });
}

void ClipboardBridge::Stop() {
  if (enabled_) Enable(false);
  channel_.reset();
}

void ClipboardBridge::Enable(bool enabled) {
  if (!enabled) Watch(false);
  enabled_ = enabled;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window_;
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTray;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"Memoir");
  tray_ = Shell_NotifyIconW(enabled ? NIM_ADD : NIM_DELETE, &icon) && enabled;
}

bool ClipboardBridge::Watch(bool active) {
  if (watching_ == active) return true;
  if (active) {
    if (!enabled_ || !AddClipboardFormatListener(window_)) return false;
    sequence_ = GetClipboardSequenceNumber();
  } else {
    KillTimer(window_, kRetry);
    RemoveClipboardFormatListener(window_);
  }
  watching_ = active;
  return true;
}

void ClipboardBridge::Read() {
  KillTimer(window_, kRetry);
  if (sequence_ == GetClipboardSequenceNumber()) return;
  // Another clipboard listener can briefly hold the lock during notification.
  if (!OpenClipboard(window_)) {
    if (read_retries_++ < 3) SetTimer(window_, kRetry, 30, nullptr);
    return;
  }
  auto text = CopyText();
  sequence_ = GetClipboardSequenceNumber();
  CloseClipboard();
  if (!text.empty()) channel_->InvokeMethod("copy", std::make_unique<Value>(text));
}

bool ClipboardBridge::Paste(const std::string& text) {
  if (text.empty() || text.size() > kLimit) return false;
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), -1, nullptr, 0);
  if (count <= 1) return false;
  std::wstring wide(count, L'\0');
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), -1, wide.data(), count)
      || !OpenClipboard(window_)) return false;
  const DWORD no = 0;
  const bool ok = EmptyClipboard() &&
      Write(RegisterClipboardFormatW(L"CanUploadToCloudClipboard"), &no, sizeof(no)) &&
      Write(CF_UNICODETEXT, wide.data(), wide.size() * sizeof(wchar_t));
  sequence_ = GetClipboardSequenceNumber();
  CloseClipboard();
  return ok;
}

bool ClipboardBridge::Handle(UINT message, WPARAM id, LPARAM param) {
  if (!enabled_) return false;
  static const UINT taskbar = RegisterWindowMessageW(L"TaskbarCreated");
  if (taskbar && message == taskbar) Enable(true);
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
    AppendMenuW(menu, MF_STRING, 2, chinese ? L"\u5173\u95ed\u8de8\u8bbe\u5907\u526a\u8d34\u677f" : L"Turn Off Cross-Device Clipboard");
    AppendMenuW(menu, MF_STRING, 3, chinese ? L"\u9000\u51fa Memoir" : L"Quit Memoir");
    SetForegroundWindow(window_);
    command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0, window_, nullptr);
    DestroyMenu(menu);
  }
  if (command == 1) {
    ShowWindow(window_, SW_RESTORE);
    SetForegroundWindow(window_);
  } else if (command == 2) {
    Watch(false);
    channel_->InvokeMethod("pause", nullptr);
  } else if (command == 3) {
    Enable(false);
    PostMessageW(window_, WM_CLOSE, 0, 0);
  }
  return true;
}
