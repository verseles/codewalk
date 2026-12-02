import 'dart:convert';

import 'package:codewalk_net/codewalk_net.dart';

/// Parsed wire event produced by [PtyCursorAssembler].
sealed class PtyFrameEvent {
  const PtyFrameEvent();
}

/// Terminal output text to feed into the emulator.
final class PtyOutputFrame extends PtyFrameEvent {
  const PtyOutputFrame(this.text);
  final String text;
}

/// Authoritative output cursor announced at the end of replay by the single
/// `0x00` + UTF-8 JSON `{"cursor": <int>}` control frame.
final class PtyCursorSynced extends PtyFrameEvent {
  const PtyCursorSynced(this.cursor);
  final int cursor;
}

/// Wire protocol violation (malformed control frame or duplicate `0x00` frame).
final class PtyProtocolError extends PtyFrameEvent {
  const PtyProtocolError();
}

/// Tracks the OpenCode PTY WebSocket replay/live cursor state machine (#291).
///
/// Upstream `packages/core/src/pty.ts` increments `session.cursor += chunk.length`
/// in JavaScript UTF-16 code units, matching Dart's [String.length]. Replay
/// chunks before the `0x00` control frame do not advance [cursor]; the control
/// frame establishes the authoritative post-replay cursor, and every live text
/// frame after it advances [cursor] by `text.length`.
final class PtyCursorAssembler {
  PtyCursorAssembler({int initialCursor = 0})
    : _cursor = initialCursor < 0 ? 0 : initialCursor;

  int _cursor;
  bool _replayComplete = false;

  int get cursor => _cursor;
  bool get replayComplete => _replayComplete;

  PtyFrameEvent handle(WebSocketMessage message) {
    switch (message) {
      case WebSocketText(:final text):
        if (_replayComplete) {
          _cursor += text.length;
        }
        return PtyOutputFrame(text);
      case WebSocketBinary(:final bytes):
        if (bytes.isNotEmpty && bytes[0] == 0) {
          if (_replayComplete) {
            return const PtyProtocolError();
          }
          try {
            final decoded = utf8.decode(bytes.sublist(1));
            final parsed = jsonDecode(decoded);
            if (parsed is! Map<String, Object?>) {
              return const PtyProtocolError();
            }
            final rawCursor = parsed['cursor'];
            if (rawCursor is! int || rawCursor < 0) {
              return const PtyProtocolError();
            }
            _cursor = rawCursor;
            _replayComplete = true;
            return PtyCursorSynced(rawCursor);
          } on Object {
            return const PtyProtocolError();
          }
        }
        return PtyOutputFrame(utf8.decode(bytes, allowMalformed: true));
    }
  }
}
