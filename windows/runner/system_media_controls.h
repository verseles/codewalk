#ifndef RUNNER_SYSTEM_MEDIA_CONTROLS_H_
#define RUNNER_SYSTEM_MEDIA_CONTROLS_H_

#include <windows.h>

#include <cstdint>

// Posted to the window for each press: the action in the low byte of WPARAM,
// the token it was made for above it, and where a seek goes, in milliseconds,
// in LPARAM. The system tells of them on threads of its own.
constexpr UINT kSystemMediaPressMessage = WM_APP + 0x43D;

enum class SystemMediaAction : uint8_t { kPlay, kPause, kStop, kSeek };

struct SystemMediaNow {
  uint32_t token;
  const wchar_t* title;
  bool video;
  bool playing;
  bool can_play;
  int64_t position_ms;
  int64_t duration_ms;  // Zero while unknown.
};

// Windows' media controls of one window (#750). It is C++/WinRT, which needs
// exceptions, so it is built apart from the runner, and nothing of either's
// standard library crosses this header. Nothing here fails: without the
// controls, what plays goes on.
class SystemMediaControls {
 public:
  explicit SystemMediaControls(HWND window);
  ~SystemMediaControls();

  SystemMediaControls(const SystemMediaControls&) = delete;
  SystemMediaControls& operator=(const SystemMediaControls&) = delete;

  void Show(const SystemMediaNow& now) noexcept;
  void Clear() noexcept;

 private:
  struct State;
  State* state_;
};

#endif  // RUNNER_SYSTEM_MEDIA_CONTROLS_H_
