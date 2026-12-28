#include "media_controls.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <string>
#include <variant>

namespace {

const flutter::EncodableValue* Find(const flutter::EncodableMap& map,
                                    const char* key) {
  const auto found = map.find(flutter::EncodableValue(std::string(key)));
  return found == map.end() ? nullptr : &found->second;
}

int64_t Integer(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  if (!value) return 0;
  if (const auto* small_one = std::get_if<int32_t>(value)) return *small_one;
  if (const auto* large_one = std::get_if<int64_t>(value)) return *large_one;
  return 0;
}

bool Flag(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* flag = value ? std::get_if<bool>(value) : nullptr;
  return flag && *flag;
}

std::wstring Wide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int length = static_cast<int>(text.size());
  const int needed =
      MultiByteToWideChar(CP_UTF8, 0, text.data(), length, nullptr, 0);
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), length, wide.data(), needed);
  return wide;
}

}  // namespace

MediaControls::MediaControls(flutter::BinaryMessenger* messenger, HWND window)
    : system_(window),
      channel_(
          std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
              messenger, "com.verseles.codewalk/v2-media-controls",
              &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "show") {
      if (const auto* now =
              std::get_if<flutter::EncodableMap>(call.arguments())) {
        Show(*now);
      }
      result->Success();
    } else if (call.method_name() == "start" ||
               call.method_name() == "clear") {
      system_.Clear();
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

MediaControls::~MediaControls() { channel_->SetMethodCallHandler(nullptr); }

void MediaControls::Show(const flutter::EncodableMap& now) {
  const auto* title = Find(now, "title");
  const auto* text = title ? std::get_if<std::string>(title) : nullptr;
  if (!text) return;
  const std::wstring wide = Wide(*text);
  SystemMediaNow shown{};
  shown.token = static_cast<uint32_t>(Integer(now, "token"));
  shown.title = wide.c_str();
  shown.video = Flag(now, "video");
  shown.playing = Flag(now, "playing");
  shown.can_play = Flag(now, "canPlay");
  shown.position_ms = Integer(now, "positionMs");
  shown.duration_ms = Integer(now, "durationMs");
  system_.Show(shown);
}

bool MediaControls::HandleWindowMessage(UINT message, WPARAM wparam,
                                        LPARAM lparam) {
  if (message != kSystemMediaPressMessage) return false;
  const char* action = nullptr;
  switch (static_cast<SystemMediaAction>(wparam & 0xFF)) {
    case SystemMediaAction::kPlay:
      action = "play";
      break;
    case SystemMediaAction::kPause:
      action = "pause";
      break;
    case SystemMediaAction::kStop:
      action = "stop";
      break;
    case SystemMediaAction::kSeek:
      action = "seek";
      break;
  }
  if (!action) return true;
  flutter::EncodableMap press;
  press[flutter::EncodableValue("token")] =
      flutter::EncodableValue(static_cast<int32_t>(wparam >> 8));
  press[flutter::EncodableValue("action")] =
      flutter::EncodableValue(std::string(action));
  press[flutter::EncodableValue("positionMs")] =
      flutter::EncodableValue(static_cast<int64_t>(lparam));
  channel_->InvokeMethod("command",
                         std::make_unique<flutter::EncodableValue>(press));
  return true;
}
