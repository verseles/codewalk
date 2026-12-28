#include "system_media_controls.h"

#include <unknwn.h>

#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>

#include <chrono>

namespace media = winrt::Windows::Media;
using Controls = media::SystemMediaTransportControls;
using Button = media::SystemMediaTransportControlsButton;

namespace {

// Tells the window of a press made while |token| showed.
void Tell(HWND window, uint32_t token, SystemMediaAction action,
          int64_t position_ms = 0) {
  PostMessageW(
      window, kSystemMediaPressMessage,
      (static_cast<WPARAM>(token) << 8) | static_cast<WPARAM>(action),
      static_cast<LPARAM>(position_ms));
}

winrt::Windows::Foundation::TimeSpan Span(int64_t ms) {
  return std::chrono::milliseconds(ms);
}

}  // namespace

struct SystemMediaControls::State {
  explicit State(HWND window) : window(window) {}

  // Made on the first showing.
  void Make() {
    if (controls) return;
    auto interop =
        winrt::get_activation_factory<Controls,
                                      ISystemMediaTransportControlsInterop>();
    Controls made{nullptr};
    winrt::check_hresult(interop->GetForWindow(
        window, winrt::guid_of<media::ISystemMediaTransportControls>(),
        winrt::put_abi(made)));
    controls = made;
  }

  // Each audio or video has handlers of its own, so a late press keeps the
  // token it was made for.
  void Listen(uint32_t next) {
    if (listening && next == token) return;
    Unlisten();
    token = next;
    pressed = controls.ButtonPressed(
        [window = window, next](
            const Controls&,
            const media::SystemMediaTransportControlsButtonPressedEventArgs&
                args) {
          switch (args.Button()) {
            case Button::Play:
              Tell(window, next, SystemMediaAction::kPlay);
              break;
            case Button::Pause:
              Tell(window, next, SystemMediaAction::kPause);
              break;
            case Button::Stop:
              Tell(window, next, SystemMediaAction::kStop);
              break;
            default:
              break;
          }
        });
    sought = controls.PlaybackPositionChangeRequested(
        [window = window, next](
            const Controls&,
            const media::PlaybackPositionChangeRequestedEventArgs& args) {
          Tell(window, next, SystemMediaAction::kSeek,
               std::chrono::duration_cast<std::chrono::milliseconds>(
                   args.RequestedPlaybackPosition())
                   .count());
        });
    listening = true;
  }

  void Unlisten() {
    if (!listening) return;
    listening = false;
    controls.ButtonPressed(pressed);
    controls.PlaybackPositionChangeRequested(sought);
  }

  const HWND window;
  Controls controls{nullptr};
  bool listening = false;
  uint32_t token = 0;
  winrt::event_token pressed{};
  winrt::event_token sought{};
};

SystemMediaControls::SystemMediaControls(HWND window)
    : state_(new State(window)) {}

SystemMediaControls::~SystemMediaControls() {
  Clear();
  try {
    state_->Unlisten();
  } catch (...) {
  }
  delete state_;
}

void SystemMediaControls::Show(const SystemMediaNow& now) noexcept {
  try {
    state_->Make();
    state_->Listen(now.token);
    auto& controls = state_->controls;
    controls.IsEnabled(true);
    controls.IsPlayEnabled(now.playing || now.can_play);
    controls.IsPauseEnabled(true);
    controls.IsStopEnabled(true);

    auto updater = controls.DisplayUpdater();
    if (now.video) {
      updater.Type(media::MediaPlaybackType::Video);
      updater.VideoProperties().Title(now.title);
      updater.VideoProperties().Subtitle(L"CodeWalk");
    } else {
      updater.Type(media::MediaPlaybackType::Music);
      updater.MusicProperties().Title(now.title);
      updater.MusicProperties().Artist(L"CodeWalk");
    }
    updater.Update();

    media::SystemMediaTransportControlsTimelineProperties timeline;
    if (now.duration_ms > 0) {
      timeline.EndTime(Span(now.duration_ms));
      timeline.MaxSeekTime(Span(now.duration_ms));
      timeline.Position(Span(now.position_ms));
    }
    controls.UpdateTimelineProperties(timeline);
    controls.PlaybackStatus(now.playing ? media::MediaPlaybackStatus::Playing
                                        : media::MediaPlaybackStatus::Paused);
  } catch (...) {
  }
}

void SystemMediaControls::Clear() noexcept {
  try {
    if (!state_->controls) return;
    state_->controls.PlaybackStatus(media::MediaPlaybackStatus::Closed);
    state_->controls.DisplayUpdater().ClearAll();
    state_->controls.DisplayUpdater().Update();
    state_->controls.IsEnabled(false);
  } catch (...) {
  }
}
