import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import 'message_forward.dart';

/// The messages picked to forward together (#555), WhatsApp Web style:
/// Forward on a message starts the selection with it, and the checkboxes
/// shown on the others add or remove them.
final class MessageSelectionController extends ChangeNotifier {
  final Set<ItemId> _ids = <ItemId>{};

  /// Whether the selection mode is on; off whenever nothing is selected.
  bool get active => _ids.isNotEmpty;

  int get count => _ids.length;

  bool contains(ItemId id) => _ids.contains(id);

  /// Starts (or extends) the selection with [item].
  void start(TimelineItem item) {
    if (forwardableText(item) == null) return;
    if (_ids.add(item.id)) notifyListeners();
  }

  /// Adds [item] when it is not selected, removes it when it is; the mode
  /// ends with the last one removed.
  void toggle(TimelineItem item) {
    if (!_ids.remove(item.id)) {
      if (forwardableText(item) == null) return;
      _ids.add(item.id);
    }
    notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
  }

  /// The selected messages of [timeline], in its order, that still have
  /// something to forward.
  List<TimelineItem> pick(List<TimelineItem> timeline) => [
    for (final item in timeline)
      if (_ids.contains(item.id) && forwardableText(item) != null) item,
  ];
}

/// The body of the one prompt a forward of several messages sends (#555):
/// each message in order under the label of who spoke ([user] or [agent]),
/// separated by blank lines; [forwardedText] puts the origin line first.
/// One prompt, so the target runs the agent once.
String forwardedBlock({
  required List<TimelineItem> items,
  required String user,
  required String agent,
}) {
  final parts = <String>[
    for (final item in items)
      if (forwardableText(item) case final text?)
        '${item is UserInput ? user : agent}:\n${text.trim()}',
  ];
  return parts.join('\n\n');
}
