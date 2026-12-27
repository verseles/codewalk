#ifndef RUNNER_INCOMING_FILES_H_
#define RUNNER_INCOMING_FILES_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <cstdint>
#include <map>
#include <memory>
#include <string>

#include <windows.h>

// Lets files dragged from other apps be dropped on the Flutter view (#738).
// Must be destroyed before the view.
class IncomingFiles {
 public:
  IncomingFiles(flutter::BinaryMessenger* messenger, HWND view);
  ~IncomingFiles();

  IncomingFiles(const IncomingFiles&) = delete;
  IncomingFiles& operator=(const IncomingFiles&) = delete;

 private:
  class DropTarget;

  void Tell(const char* method, flutter::EncodableMap arguments);
  // The one place that lets go of what a drop holds.
  void Release(int32_t drop);
  flutter::EncodableMap Position(POINTL point) const;

  HWND view_ = nullptr;
  bool ole_ready_ = false;
  // Dart's last word on whether a drop here would go in.
  bool accepted_ = false;
  int32_t last_drop_ = 0;
  // The folder of each drop's copies, from the end of its reading until
  // Release, which Dart asks for and the destructor makes up for.
  std::map<int32_t, std::wstring> folders_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  // Holds one reference; OLE holds its own until the revocation.
  DropTarget* target_ = nullptr;
};

#endif  // RUNNER_INCOMING_FILES_H_
