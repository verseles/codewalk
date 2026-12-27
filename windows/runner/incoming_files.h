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

#include <objidl.h>
#include <wrl/client.h>

// Lets files dragged from other apps be dropped on the Flutter view (#738), and
// tells what the clipboard holds for a paste (#739).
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
  // The one place that lets go of what a drop or a paste holds.
  void Release(int32_t drop);
  flutter::EncodableMap Position(POINTL point) const;
  // Finds what the clipboard holds besides text, or null. False when this
  // object is gone by then.
  bool LookAtClipboard(flutter::EncodableValue* found);
  // Sends Dart the files of the paste |id|.
  void Attach(int32_t id);

  HWND view_ = nullptr;
  // Expires with this object, which may go while another app's files are read.
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  // OLE, while it is ready; it ends with the last holder.
  std::shared_ptr<void> ole_;
  // Dart's last word on whether a drop here would go in.
  bool accepted_ = false;
  // Also counts the pastes.
  int32_t last_drop_ = 0;
  // The folder of each drop's copies, from the end of its reading until
  // Release, which Dart asks for and the destructor makes up for.
  std::map<int32_t, std::wstring> folders_;
  // What each paste looked at, by its number, until it is released, and the
  // clipboard's sequence number then.
  struct Paste {
    Microsoft::WRL::ComPtr<IDataObject> data;
    DWORD sequence;
  };
  std::map<int32_t, Paste> pastes_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  // Holds one reference; OLE holds its own until the revocation.
  DropTarget* target_ = nullptr;
};

#endif  // RUNNER_INCOMING_FILES_H_
