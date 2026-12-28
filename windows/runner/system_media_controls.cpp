#include "system_media_controls.h"

#include <unknwn.h>

#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>

#include <atomic>
#include <chrono>
#include <memory>

namespace media = winrt::Windows::Media;
using Controls = media::SystemMediaTransportControls;
using Button = media::SystemMediaTransportControlsButton;

namespace {

// Outlives the controls while a press is being told.
struct Presses {
  explicit Presses(HWND window) : window(window) {}

  void Tell(SystemMediaAction action, int64_t position_ms = 0) const {
    PostMessageW(window, kSystemMediaPressMessage,
                 (static_cast<WPARAM>(token.load()) << 8) |
                     static_cast<WPARAM>(action),
                 static_cast<LPARAM>(position_ms));
  }

  const HWND window;
  std::atomic<uint32_t> token{0};
};

winrt::Windows::Foundation::TimeSpan Span(int64_t ms) {
  return std::chrono::milliseconds(ms);
}

}  // namespace

struct SystemMediaControls::State {
  explicit State(HWND window) : presses(std::make_shared<Presses>(window)) {}

  // Made on the first showing.
  void Make() {
    if (controls) return;
    auto interop =
        winrt::get_activation_factory<Controls,
                                      ISystemMediaTransportControlsInterop>();
    Controls made{nullptr};
    winrt::check_hresult(interop->GetForWindow(
        presses->window,
        winrt::guid_of<media::ISystemMediaTransportControls>(),
        winrt::put_abi(made)));
    pressed = made.ButtonPressed(
        [presses = presses](
            const Controls&,
            const media::SystemMediaTransportControlsButtonPressedEventArgs&
                args) {
          switch (args.Button()) {
            case Button::Play:
              presses->Tell(SystemMediaAction::kPlay);
              break;
            case Button::Pause:
              presses->Tell(SystemMediaAction::kPause);
              break;
            case Button::Stop:
              presses->Tell(SystemMediaAction::kStop);
              break;
            default:
              break;
          }
        });
    sought = made.PlaybackPositionChangeRequested(
        [presses = presses](
            const Controls&,
            const media::PlaybackPositionChangeRequestedEventArgs& args) {
          presses->Tell(
              SystemMediaAction::kSeek,
              std::chrono::duration_cast<std::chrono::milliseconds>(
                  args.RequestedPlaybackPosition())
                  .count());
        });
    controls = made;
  }

  std::shared_ptr<Presses> presses;
  Controls controls{nullptr};
  winrt::event_token pressed{};
  winrt::event_token sought{};
};

SystemMediaControls::SystemMediaControls(HWND window)
    : state_(new State(window)) {}

SystemMediaControls::~SystemMediaControls() {
  Clear();
  try {
    if (state_->controls) {
      state_->controls.ButtonPressed(state_->pressed);
      state_->controls.PlaybackPositionChangeRequested(state_->sought);
    }
  } catch (...) {
  }
  delete state_;
}

void SystemMediaControls::Show(const SystemMediaNow& now) noexcept {
  try {
    state_->Make();
    state_->presses->token = now.token;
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
