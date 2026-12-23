import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

/// Where CodeWalk keeps its title mark in a session's metadata (#670):
/// `codewalk.title`, `{v, session, renews, auto, previous, turns, turn, at}`.
const _app = 'codewalk';
const _title = 'title';
const _version = 1;

/// A longer title is left out of the mark.
const _titleLimit = 1024;

/// The metadata CodeWalk is willing to send back.
const _metadataLimit = 256 * 1024;

/// What a session is created with when nobody titled it: from then on only its
/// own first title and the renewals of it are automatic. It cannot name the
/// session yet; see [openCodeTitleMark].
const openCodeTitleStamp = <String, Object?>{
  _app: {
    _title: {'v': _version, 'renews': true, 'turns': 0, 'at': 0},
  },
};

/// The title the server shows for a session that has none.
final _placeholder = RegExp(
  r'^New session - \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z$',
);

/// Whether the server has not titled the session yet.
bool openCodeUntitled(String raw) =>
    raw.trim().isEmpty || _placeholder.hasMatch(raw);

/// [raw] as the app shows it: empty while the session has no title.
String openCodeTitle(String raw) =>
    openCodeUntitled(raw) ? '' : sessionTitleText(raw);

/// The mark [metadata] holds for [sessionId], or null.
///
/// A fork and a child start with a copy of the metadata they came from, so a
/// mark counts only when it names its session; the stamp of a new session,
/// which could not, counts only on a [root] that is no fork.
SessionTitleMark? openCodeTitleMark(
  Object? metadata,
  String sessionId, {
  required bool root,
}) {
  if (metadata case {
    _app: {_title: final Map<Object?, Object?> mark},
  } when mark['v'] == _version) {
    final session = mark['session'];
    if (session == null ? !root : session != sessionId) return null;
    final previous = _text(mark['previous']);
    return SessionTitleMark(
      renews: mark['renews'] == true,
      automatic: _text(mark['auto']),
      previous: previous == null ? null : openCodeTitle(previous),
      turns: _count(mark['turns']),
      lastTurn: _text(mark['turn']),
      renewedAt: _count(mark['at']),
    );
  }
  return null;
}

/// The whole metadata map with [mark] in it and every other key as it was,
/// since the server replaces the map. Null when it cannot be written without
/// losing something: another shape, a newer version of the mark, or too big.
Map<String, Object?>? openCodeMergeTitleMark(
  Object? metadata,
  String sessionId,
  SessionTitleMark mark,
) {
  if (metadata is! Map<String, Object?>?) return null;
  final app = metadata?[_app];
  if (app is! Map<String, Object?>?) return null;
  final old = app?[_title];
  if (old is! Map<String, Object?>?) return null;
  if (old != null && old['v'] != _version) return null;
  final merged = <String, Object?>{
    ...?metadata,
    _app: <String, Object?>{
      ...?app,
      _title: <String, Object?>{
        'v': _version,
        'session': sessionId,
        'renews': mark.renews,
        'auto': ?_text(mark.automatic),
        'previous': ?_text(mark.previous),
        'turns': mark.turns,
        'turn': ?_text(mark.lastTurn),
        'at': mark.renewedAt,
      },
    },
  };
  return utf8.encode(jsonEncode(merged)).length > _metadataLimit
      ? null
      : merged;
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty && value.length <= _titleLimit
    ? value
    : null;

int _count(Object? value) => value is int && value > 0 ? value : 0;
