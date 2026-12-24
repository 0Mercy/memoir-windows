#include "flutter_window.h"
#include "note_images.h"
#include "login_item.h"

#include <shlobj.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <optional>
#include <string>
#include <variant>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kExitForUpdate = WM_APP + 162;

// Retain Windows' Internet attachment checks and interactive installer UI.
// Never pass release notes, switches or command lines to a shell.
bool OpenInstaller(HWND owner, const std::string& path) {
  if (path.empty() || path.size() > 32767 || path.find('\0') != std::string::npos)
    return false;
  std::wstring local(path.size(), L'\0');
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      path.data(), static_cast<int>(path.size()), local.data(),
      static_cast<int>(local.size()));
  if (size <= 0) return false;
  local.resize(size);
  const auto name = local.substr(local.find_last_of(L"\\/") + 1);
  if (name.rfind(L"Memoir-Setup-", 0) != 0 || name.size() < 22 ||
      name.compare(name.size() - 8, 8, L"-x64.exe") != 0)
    return false;
  IAttachmentExecute* attachment = nullptr;
  if (FAILED(CoCreateInstance(CLSID_AttachmentServices, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&attachment))))
    return false;
  HANDLE process = nullptr;
  const bool started =
      SUCCEEDED(attachment->SetLocalPath(local.c_str())) &&
      SUCCEEDED(attachment->SetSource(L"https://github.com/0Mercy/memoir-windows/releases/")) &&
      attachment->Execute(owner, L"open", &process) == S_OK;
  if (process) CloseHandle(process);
  attachment->Release();
  return started;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterNoteImages(GetHandle(), flutter_controller_->engine()->messenger());
  RegisterLoginItem(flutter_controller_->engine()->messenger());
  flutter::MethodChannel<> updates(flutter_controller_->engine()->messenger(),
      "memoir/windows_updates", &flutter::StandardMethodCodec::GetInstance());
  updates.SetMethodCallHandler([this](const flutter::MethodCall<>& call,
      std::unique_ptr<flutter::MethodResult<>> result) {
    if (call.method_name() == "version") {
      const std::string version = std::to_string(FLUTTER_VERSION_MAJOR) + "." +
          std::to_string(FLUTTER_VERSION_MINOR) + "." +
          std::to_string(FLUTTER_VERSION_PATCH);
      return result->Success(flutter::EncodableValue(version));
    }
    if (call.method_name() != "launchInstaller") return result->NotImplemented();
    const auto path = std::get_if<std::string>(call.arguments());
    if (update_started_ || !path || !OpenInstaller(GetHandle(), *path)) {
      return result->Error("INSTALLER_NOT_OPENED");
    }
    update_started_ = true;
    result->Success();
    // Exit even when normal close is set to minimize to the system tray.
    PostMessageW(GetHandle(), kExitForUpdate, 0, 0);
  });
  vault_.Register(GetHandle(), flutter_controller_->engine()->messenger());
  clipboard_.Register(GetHandle(), flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  clipboard_.Stop();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  vault_.HandleMessage(message, wparam);
  if (clipboard_.Handle(message, wparam, lparam)) return 0;
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case kExitForUpdate:
      if (update_started_) DestroyWindow(hwnd);
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
