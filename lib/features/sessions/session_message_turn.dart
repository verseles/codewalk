import 'package:codewalk_core/codewalk_core.dart';

import 'session_timeline_window.dart';

/// The confirmed user turn a message belongs to (#539).
final class MessageTurn {
  const MessageTurn({this.owner, this.latest = false, this.next});

  /// The confirmed user turn the message belongs to: the message itself for
  /// a user turn, the last one before it for an answer. Null for none.
  final UserInput? owner;

  /// Whether [owner] is the latest confirmed turn shown.
  final bool latest;

  /// The confirmed user turn after [owner], where a fork that keeps the
  /// message's turn cuts. Null when [owner] is the latest.
  final UserInput? next;
}

/// The turn of each item of [items], in order.
Map<ItemId, MessageTurn> messageTurns(List<TimelineItem> items) {
  final turns = [
    for (final item in items)
      if (opensTimelineTurn(item)) item as UserInput,
  ];
  final result = <ItemId, MessageTurn>{};
  var index = -1;
  for (final item in items) {
    if (opensTimelineTurn(item)) index++;
    if (index < 0) continue;
    result[item.id] = MessageTurn(
      owner: turns[index],
      latest: index == turns.length - 1,
      next: index + 1 < turns.length ? turns[index + 1] : null,
    );
  }
  return result;
}
