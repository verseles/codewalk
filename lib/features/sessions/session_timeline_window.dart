import 'package:codewalk_core/codewalk_core.dart';

/// The part of the resident items the live timeline loads (#658).
///
/// The harness's items all stay resident: the timeline only stops projecting,
/// comparing and building the oldest ones while the reader follows the newest
/// content, and takes them back when the reader scrolls up.

/// The messages one load brings and an unload keeps.
const int timelineMessages = 20;

/// The items that count as [timelineMessages], for a run of tool calls with
/// few messages.
const int timelineItems = 120;

/// Whether [item] is a message: a prompt in the conversation or an answer
/// with text. What the harness sent by itself counts for its files only.
bool isTimelineMessage(TimelineItem item) => switch (item) {
  UserInput(:final automatic, :final attachments) =>
    !automatic || attachments.isNotEmpty,
  AssistantText(:final text) => text.trim().isNotEmpty,
  _ => false,
};

/// Whether [item] opens a turn. What the harness wrote by itself, as a goal's
/// first message (#641), belongs to the turn it continues.
bool opensTimelineTurn(TimelineItem item) =>
    item is UserInput && item.confirmed && !item.automatic;

/// The index of [id] in [items], looked up from the newest one; -1 for none.
int timelineIndexOf(List<TimelineItem> items, ItemId? id) =>
    id == null ? -1 : items.lastIndexWhere((item) => item.id == id);

/// The first item to load so that [units] loads end at [end]; null when that
/// is every item.
///
/// It is a message, so a work group stays whole, unless a single run of work
/// is longer than one more load: that run is cut in the middle.
ItemId? timelineLoadedFrom(
  List<TimelineItem> items, {
  required int end,
  int units = 1,
}) {
  var messages = 0;
  int? inRun;
  for (var i = end - 1; i >= 0; i--) {
    final behind = end - i;
    if (behind == units * timelineItems) inRun = i;
    if (inRun != null && behind > (units + 1) * timelineItems) {
      return items[inRun].id;
    }
    if (!isTimelineMessage(items[i])) continue;
    messages++;
    if (messages < units * timelineMessages && inRun == null) continue;
    // A little work that no message precedes would be left out alone.
    return i > timelineItems || items.take(i).any(isTimelineMessage)
        ? items[i].id
        : null;
  }
  return null;
}

/// Whether the items from [from] on, or all of them without it, pass what
/// [units] loads may grow to before the oldest are unloaded.
bool timelineOverloaded(
  List<TimelineItem> items,
  ItemId? from, {
  int units = 1,
}) {
  var messages = 0;
  for (var i = items.length - 1; i >= 0; i--) {
    if (items.length - i > (units + 1) * timelineItems) return true;
    if (isTimelineMessage(items[i]) &&
        ++messages > (units + 1) * timelineMessages) {
      return true;
    }
    if (items[i].id == from) return false;
  }
  return false;
}

/// Where the turn that holds [from] starts, so its owner, its speed and its
/// work groups are the same whether or not its start is loaded; 0 when its
/// prompt is not resident.
int timelineTurnStart(List<TimelineItem> items, ItemId? from) {
  for (var i = timelineIndexOf(items, from); i > 0; i--) {
    if (opensTimelineTurn(items[i])) return i;
  }
  return 0;
}
