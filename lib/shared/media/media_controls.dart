import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show Listenable;

/// Where a message's reading stands, shared without importing features.
enum ReadingPhase { idle, preparing, playing, paused }

/// Minimal control seam for read aloud in [MediaControlsCoordinator] (#756).
abstract interface class ReadingControls implements Listenable {
  String? get active;
  ReadingPhase get phase;
  bool get yielded;
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
}

/// Lifecycle state reported by Android's `mediaPlayback` foreground service.
enum MediaServiceState { foreground, failed, stopped }

/// One foreground-service transition reported by the platform bridge (#756).
final class MediaServiceEvent {
  const MediaServiceEvent(this.token, this.state, {this.reason});

  final int token;
  final MediaServiceState state;
  final String? reason;
}

/// What the system's media controls may ask.
enum MediaAction { play, pause, toggle, stop, seek }

/// One press of the system's media controls, a headset's button included.
final class MediaCommand {
  const MediaCommand(this.token, this.action, {this.position});

  /// The [NowPlaying.token] it was pressed for.
  final int token;
  final MediaAction action;

  /// Where a [MediaAction.seek] goes.
  final Duration? position;
}

/// What the system shows of the audio or video that plays (#750).
final class NowPlaying {
  const NowPlaying({
    required this.token,
    required this.title,
    required this.stopLabel,
    required this.video,
    required this.playing,
    required this.canPlay,
    required this.position,
    required this.duration,
    this.preparing = false,
    this.holdForeground = false,
  });

  /// Another one for each audio or video, so a late press does not reach the
  /// next one.
  final int token;
  final String title;

  /// The words of the Stop button, in the app's language.
  final String stopLabel;
  final bool video;
  final bool playing;

  /// Whether audio or speech is still loading/synthesizing before playing.
  final bool preparing;

  /// Whether Android should keep its `mediaPlayback` foreground service alive
  /// during a bounded pause or transient focus interruption.
  final bool holdForeground;

  /// Whether Play would be heard now.
  final bool canPlay;
  final Duration position;

  /// Zero while unknown; nothing is sought then.
  final Duration duration;

  bool get canSeek => duration > Duration.zero && !preparing;
}

/// The system's media controls: a lock screen, a notification, a media
/// overlay or keys. None of its methods fails: without the system's help
/// there are no controls, and what plays goes on.
abstract interface class MediaControlsPort {
  /// Whether this platform shows system controls for read aloud (#756).
  bool get controlsReadAloud;

  /// Foreground-service state events reported by Android; empty elsewhere.
  Stream<MediaServiceEvent> get serviceEvents;

  /// Readies them; Android answers its SDK.
  Future<int?> start();
  Stream<MediaCommand> get commands;
  Future<void> show(NowPlaying now);
  Future<void> clear();
  Future<void> dispose();
}

/// How long a title the system gets may be.
const _titleLimit = 120;

/// [name] as a lock screen may show it: on one line, without credentials, an
/// address or a folder; null when nothing is left.
String? mediaControlsTitle(String? name) {
  if (name == null) return null;
  var title = redactCredentialText(
    name,
  ).replaceAll(RegExp(r'[\s\p{Cc}\p{Cf}]+', unicode: true), ' ').trim();
  title = title.replaceFirstMapped(_query, (match) => match[1]!);
  // The first one: another may be in its query. Some leave the scheme out.
  final address = title.startsWith('//') ? -1 : title.indexOf('://');
  if (address >= 0 || title.startsWith('//')) {
    // The host is not a name to show.
    title = _last(
      title.substring(address + 3).split(RegExp('[?#]')).first,
      skip: 1,
    );
  } else if (!title.contains(' ') && title.contains(RegExp(r'[/\\]'))) {
    title = _last(title.split(RegExp('[?#]')).first);
  } else if (_path.hasMatch(title)) {
    title = _last(title);
  }
  final runes = title.runes;
  if (runes.length > _titleLimit) {
    title = '${String.fromCharCodes(runes.take(_titleLimit - 1))}…';
  }
  return title.isEmpty ? null : title;
}

/// What follows a file's name in an address.
final _query = RegExp(r'(\.[A-Za-z0-9]{2,4})[?#].*$');

/// A path with a space in it: from a root, a home or a drive, or to a file.
/// Another slash is of the name, as in "AC/DC live".
final _path = RegExp(
  r'^(~?[/\\]|\.{1,2}[/\\]|[A-Za-z]:[/\\])|[/\\][^/\\]*\.[A-Za-z0-9]{2,4}$',
);

String _last(String path, {int skip = 0}) => path
    .split(RegExp(r'[/\\]'))
    .skip(skip)
    .lastWhere((part) => part.isNotEmpty, orElse: () => '');
