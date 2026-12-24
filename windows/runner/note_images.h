#pragma once
#include <windows.h>
#include <cstdint>
#include <vector>
#include <flutter/binary_messenger.h>

void RegisterNoteImages(HWND window, flutter::BinaryMessenger* messenger);

constexpr ULONG kClipboardImageLimit = 2 * 1024 * 1024;
std::vector<uint8_t> EncodeClipboardImage(HBITMAP snapshot, const std::vector<uint8_t>& png);
HBITMAP DecodeClipboardImage(const std::vector<uint8_t>& bytes);
