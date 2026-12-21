#ifndef RUNNER_VAULT_BRIDGE_H_
#define RUNNER_VAULT_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>
#include <string>

// Native file dialogs receive ciphertext only. Clipboard cleanup is tied
// to the sequence number, never to reading an unrelated clipboard value.
class VaultBridge {
 public:
  void Register(HWND owner, flutter::BinaryMessenger* messenger);
  void HandleMessage(UINT message, WPARAM wparam);

 private:
  void UpdateCover(bool hidden);
  void ClearCopy();
  bool Copy(const std::string& value);

  HWND owner_ = nullptr;
  HWND cover_ = nullptr;
  DWORD sequence_ = 0;
  bool enabled_ = false;
};

#endif  // RUNNER_VAULT_BRIDGE_H_
