#include "vault_bridge.h"

#include <commdlg.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstring>
#include <memory>
#include <variant>
#include <vector>

namespace {
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Bytes = std::vector<uint8_t>;
constexpr DWORD kMaxBytes = 8 * 1024 * 1024;
constexpr UINT_PTR kClipboardTimer = 0x4d56;

bool Put(UINT format, const void* data, size_t count) {
  if (!format) return false;
  HGLOBAL block = GlobalAlloc(GMEM_MOVEABLE, count);
  if (!block) return false;
  void* target = GlobalLock(block);
  if (target) {
    std::memcpy(target, data, count);
    GlobalUnlock(block);
    if (SetClipboardData(format, block)) return true;
  }
  GlobalFree(block);
  return false;
}

void Backup(HWND owner, const Bytes* bytes, Result* result) {
  std::vector<wchar_t> path(32768);
  if (bytes) {
    wcscpy_s(path.data(), path.size(), L"Memoir.memoirvault");
  }
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.lpstrFilter = L"Memoir (*.memoirvault)\0*.memoirvault\0";
  dialog.lpstrDefExt = L"memoirvault";
  dialog.Flags = OFN_NOCHANGEDIR | OFN_PATHMUSTEXIST | OFN_DONTADDTORECENT |
                 OFN_EXPLORER | (bytes ? OFN_OVERWRITEPROMPT : OFN_FILEMUSTEXIST);
  if (!(bytes ? GetSaveFileNameW(&dialog) : GetOpenFileNameW(&dialog))) {
    if (CommDlgExtendedError()) return result->Error("VAULT_IO");
    return result->Success();
  }
  const std::wstring name(path.data());
  if (name.size() < 12 || _wcsicmp(name.c_str() + name.size() - 12, L".memoirvault")) {
    return result->Error("VAULT_IO");
  }
  if (bytes) {
    if (bytes->empty() || bytes->size() > kMaxBytes) return result->Error("VAULT_IO");
    // Write and flush a sibling first, then replace the selected backup.
    const std::wstring temp = name + L".part";
    HANDLE file = CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return result->Error("VAULT_IO");
    DWORD written = 0;
    const bool saved =
        WriteFile(file, bytes->data(), static_cast<DWORD>(bytes->size()), &written, nullptr) &&
        written == bytes->size() && FlushFileBuffers(file);
    CloseHandle(file);
    if (!saved || !MoveFileExW(temp.c_str(), path.data(),
                               MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
      DeleteFileW(temp.c_str());
      return result->Error("VAULT_IO");
    }
    return result->Success(Value(true));
  }

  HANDLE file = CreateFileW(path.data(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return result->Error("VAULT_IO");
  LARGE_INTEGER size{};
  if (GetFileType(file) != FILE_TYPE_DISK || !GetFileSizeEx(file, &size) ||
      size.QuadPart <= 0 || size.QuadPart > kMaxBytes) {
    CloseHandle(file);
    return result->Error("VAULT_IO");
  }
  Bytes data(static_cast<size_t>(size.QuadPart));
  DWORD read = 0;
  const bool ok = ReadFile(file, data.data(), static_cast<DWORD>(data.size()), &read, nullptr) &&
                  read == data.size();
  CloseHandle(file);
  if (!ok) return result->Error("VAULT_IO");
  result->Success(Value(data));
}
}  // namespace

void VaultBridge::Register(HWND owner, flutter::BinaryMessenger* messenger) {
  owner_ = owner;
  flutter::MethodChannel<> channel(messenger, "memoir/vault",
                                   &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [this](const flutter::MethodCall<>& call, std::unique_ptr<Result> result) {
        const auto& method = call.method_name();
        if (method == "protect") {
          const auto* active = std::get_if<bool>(call.arguments());
          enabled_ = active && *active;
          UpdateCover(enabled_ && GetForegroundWindow() != owner_);
          return result->Success();
        }
        if (!enabled_) return result->Error("VAULT_LOCKED");
        if (method == "copy") {
          const auto* text = std::get_if<std::string>(call.arguments());
          if (!text || !Copy(*text)) return result->Error("VAULT_CLIPBOARD");
          return result->Success();
        }
        if (method == "openBackup") return Backup(owner_, nullptr, result.get());
        if (method == "saveBackup") {
          const auto* data = std::get_if<Bytes>(call.arguments());
          if (!data) return result->Error("VAULT_IO");
          return Backup(owner_, data, result.get());
        }
        result->NotImplemented();
      });
}

bool VaultBridge::Copy(const std::string& value) {
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.c_str(), -1,
                                        nullptr, 0);
  if (count <= 1 || GetForegroundWindow() != owner_) return false;
  std::vector<wchar_t> text(count);
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.c_str(), -1, text.data(), count)) {
    return false;
  }
  bool ok = false;
  if (OpenClipboard(owner_)) {
    const DWORD no = 0;
    ok = EmptyClipboard() &&
         Put(RegisterClipboardFormatW(L"CanIncludeInClipboardHistory"), &no, sizeof(no)) &&
         Put(RegisterClipboardFormatW(L"CanUploadToCloudClipboard"), &no, sizeof(no)) &&
         Put(CF_UNICODETEXT, text.data(), text.size() * sizeof(wchar_t));
    CloseClipboard();
    if (ok) {
      sequence_ = GetClipboardSequenceNumber();
      if (!SetTimer(owner_, kClipboardTimer, 30000, nullptr)) ClearCopy();
    }
  }
  SecureZeroMemory(text.data(), text.size() * sizeof(wchar_t));
  return ok;
}

void VaultBridge::ClearCopy() {
  if (!sequence_) return;
  KillTimer(owner_, kClipboardTimer);
  if (OpenClipboard(owner_)) {
    if (GetClipboardSequenceNumber() == sequence_ && GetClipboardOwner() == owner_) {
      EmptyClipboard();
    }
    CloseClipboard();
  }
  sequence_ = 0;
}

void VaultBridge::UpdateCover(bool hidden) {
  if (!hidden) {
    if (cover_) ShowWindow(cover_, SW_HIDE);
    return;
  }
  if (!cover_) {
    cover_ = CreateWindowW(L"STATIC", L"Memoir", WS_CHILD | SS_CENTER | SS_CENTERIMAGE,
                           0, 0, 0, 0, owner_, nullptr, GetModuleHandle(nullptr), nullptr);
  }
  RECT rect{};
  GetClientRect(owner_, &rect);
  SetWindowPos(cover_, HWND_TOP, 0, 0, rect.right, rect.bottom, SWP_SHOWWINDOW | SWP_NOACTIVATE);
  UpdateWindow(cover_);
}

void VaultBridge::HandleMessage(UINT message, WPARAM wparam) {
  if (message == WM_TIMER && wparam == kClipboardTimer) ClearCopy();
  if (message == WM_DESTROY) ClearCopy();
  if (!enabled_) return;
  if (message == WM_ACTIVATE) UpdateCover(LOWORD(wparam) == WA_INACTIVE);
  if (message == WM_SIZE && cover_ && IsWindowVisible(cover_)) UpdateCover(true);
}
