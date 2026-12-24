#include "login_item.h"

#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <string>
#include <variant>

namespace {
using Microsoft::WRL::ComPtr;

// Use the current user's visible Startup folder. Only the settings switch may
// create an item. Never replace/remove a shortcut pointing at another program.
bool LoginItem(const bool* change, bool* enabled) {
  wchar_t program[MAX_PATH]{};
  const DWORD length = GetModuleFileNameW(nullptr, program, MAX_PATH);
  if (!length || length >= MAX_PATH) return false;
  PWSTR folder = nullptr;
  const DWORD flags = change && *change ? KF_FLAG_CREATE : KF_FLAG_DONT_VERIFY;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Startup, flags, nullptr, &folder)) || !folder) {
    CoTaskMemFree(folder);
    return false;
  }
  const std::wstring path = std::wstring(folder) + L"\\Memoir Desktop.lnk";
  CoTaskMemFree(folder);
  ComPtr<IShellLinkW> link;
  ComPtr<IPersistFile> file;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&link))) ||
      FAILED(link.As(&file))) return false;

  const DWORD attributes = GetFileAttributesW(path.c_str());
  *enabled = attributes != INVALID_FILE_ATTRIBUTES;
  if (*enabled) {
    wchar_t target[MAX_PATH]{};
    if ((attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) ||
        FAILED(file->Load(path.c_str(), STGM_READ)) ||
        link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH) != S_OK ||
        _wcsicmp(target, program) != 0) return false;
  } else {
    const auto error = GetLastError();
    if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND) return false;
  }
  if (!change || *change == *enabled) return true;
  if (*change) {
    const std::wstring executable(program);
    const auto parent = executable.substr(0, executable.find_last_of(L"\\"));
    if (FAILED(link->SetPath(program)) ||
        FAILED(link->SetWorkingDirectory(parent.c_str())) ||
        FAILED(link->SetDescription(L"Memoir")) ||
        FAILED(file->Save(path.c_str(), TRUE))) return false;
  } else if (!DeleteFileW(path.c_str())) {
    return false;
  }
  *enabled = *change;
  return true;
}
}  // namespace

void RegisterLoginItem(flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<> channel(messenger, "memoir/login",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([](const flutter::MethodCall<>& call,
      std::unique_ptr<flutter::MethodResult<>> result) {
    const bool* change = nullptr;
    if (call.method_name() == "set") {
      change = std::get_if<bool>(call.arguments());
      if (!change) return result->Error("LOGIN_ARGUMENT");
    } else if (call.method_name() != "status") {
      return result->NotImplemented();
    }
    bool enabled = false;
    if (!LoginItem(change, &enabled)) return result->Error("LOGIN_FAILED");
    result->Success(flutter::EncodableValue(enabled ? "enabled" : "disabled"));
  });
}
