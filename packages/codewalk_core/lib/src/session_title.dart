import 'attachment_notes.dart';
import 'credential_text.dart';

/// The successful replies after which a title may be renewed by itself (#670).
const sessionTitleMilestones = [1, 3, 8];

/// A renewal that did not happen in time is given up after this many replies.
const _lastTurn = 10;

/// What is known of where a session's title came from (#670), kept with the
/// session so every device agrees. A session without one was never eligible.
///
/// [automatic] and the title are compared as the harness stores them;
/// [previous] is ready to be shown.
final class SessionTitleMark {
  const SessionTitleMark({
    this.renews = false,
    this.automatic,
    this.previous,
    this.turns = 0,
    this.lastTurn,
    this.renewedAt = 0,
  });

  /// Whether nobody chose the title yet: it may still be renewed by itself.
  final bool renews;

  /// The last title known to come from the harness, not from a person.
  final String? automatic;

  /// The title the current one took the place of.
  final String? previous;

  /// The successful replies counted, and the user message counted last.
  final int turns;
  final String? lastTurn;

  /// The milestone the last renewal answered, 0 before the first.
  final int renewedAt;

  /// Whether a later reply may still renew the title.
  bool get open =>
      renews && renewedAt < sessionTitleMilestones.last && turns <= _lastTurn;

  /// The milestone a renewal would answer now, or null when none is due. One
  /// renewal answers every milestone passed before it.
  int? get due {
    if (!open) return null;
    for (final milestone in sessionTitleMilestones.reversed) {
      if (milestone <= turns) return milestone > renewedAt ? milestone : null;
    }
    return null;
  }

  /// The mark once the title is a person's choice.
  SessionTitleMark closed({String? previous}) => SessionTitleMark(
    previous: previous ?? this.previous,
    turns: turns,
    lastTurn: lastTurn,
    renewedAt: renewedAt,
  );

  SessionTitleMark copyWith({
    String? automatic,
    String? previous,
    int? turns,
    String? lastTurn,
    int? renewedAt,
  }) => SessionTitleMark(
    renews: renews,
    automatic: automatic ?? this.automatic,
    previous: previous ?? this.previous,
    turns: turns ?? this.turns,
    lastTurn: lastTurn ?? this.lastTurn,
    renewedAt: renewedAt ?? this.renewedAt,
  );

  @override
  bool operator ==(Object other) =>
      other is SessionTitleMark &&
      other.renews == renews &&
      other.automatic == automatic &&
      other.previous == previous &&
      other.turns == turns &&
      other.lastTurn == lastTurn &&
      other.renewedAt == renewedAt;

  @override
  int get hashCode =>
      Object.hash(renews, automatic, previous, turns, lastTurn, renewedAt);
}

final _microphone = RegExp(r'^\s*\u{1F399}\uFE0F?\s*', unicode: true);

/// A session title as it is shown: harnesses take it from the first message,
/// so it can start with the microphone of a dictated one (#659), which says
/// nothing in a list, name the files sent with it (#710), or hold a credential
/// the user pasted.
String sessionTitleText(String raw) => redactCredentialText(
  titleWithoutAttachmentNotes(raw.replaceFirst(_microphone, '')),
);
