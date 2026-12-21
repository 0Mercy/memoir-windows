#ifndef RUNNER_CLIPBOARD_BRIDGE_H_
#define RUNNER_CLIPBOARD_BRIDGE_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <memory>
#include <string>

class ClipboardBridge {
 public:
  void Register(HWND window, flutter::BinaryMessenger* messenger);
  void Stop();
  bool Handle(UINT message, WPARAM id, LPARAM param);

 private:
  void Enable(bool enabled);
  bool Watch(bool active);
  void Read();
  bool Paste(const std::string& text);
  HWND window_ = nullptr;
  bool enabled_ = false;
  bool watching_ = false;
  bool tray_ = false;
  unsigned int read_retries_ = 0;
  DWORD sequence_ = 0;
  std::unique_ptr<flutter::MethodChannel<>> channel_;
};
#endif
