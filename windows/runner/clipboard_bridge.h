#ifndef RUNNER_CLIPBOARD_BRIDGE_H_
#define RUNNER_CLIPBOARD_BRIDGE_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <memory>
#include <string>
#include <thread>
#include <vector>

class ClipboardBridge {
 public:
  void Register(HWND window, flutter::BinaryMessenger* messenger);
  void Stop();
  bool Handle(UINT message, WPARAM id, LPARAM param);

 private:
  void Enable(int mode);
  bool Watch(bool active);
  void Read();
  bool Paste(const flutter::EncodableValue& data, bool user_action);
  void FinishImage();
  std::thread encoder_;
  std::vector<uint8_t> encoded_;
  DWORD encoding_sequence_ = 0;
  bool image_waiting_ = false;
  HWND window_ = nullptr;
  int mode_ = 0;
  bool watching_ = false;
  bool tray_ = false;
  unsigned int read_retries_ = 0;
  DWORD sequence_ = 0;
  std::unique_ptr<flutter::MethodChannel<>> channel_;
};
#endif
