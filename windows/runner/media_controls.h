#ifndef RUNNER_MEDIA_CONTROLS_H_
#define RUNNER_MEDIA_CONTROLS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

#include <windows.h>

#include "system_media_controls.h"

// Dart's side of the system's media controls (#750).
class MediaControls {
 public:
  MediaControls(flutter::BinaryMessenger* messenger, HWND window);
  ~MediaControls();

  MediaControls(const MediaControls&) = delete;
  MediaControls& operator=(const MediaControls&) = delete;

  // Whether the message was a press of the controls, told to Dart then.
  bool HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void Show(const flutter::EncodableMap& now);

  SystemMediaControls system_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_MEDIA_CONTROLS_H_
