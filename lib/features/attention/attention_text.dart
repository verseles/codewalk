import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/attention/attention.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import 'attention_actions.dart';

/// The most characters of a title and of a detail a notification carries.
const attentionTitleLimit = 120;
const attentionDetailLimit = 200;

/// The notification of [item] in the words of [l], leading to [target], with
/// [detail] after what happened. A [hidden] one says only which kind it is,
/// and never offers an answer: nobody decides without seeing (#700).
AttentionNotice attentionNotice(
  V2Localizations l,
  AttentionItem item, {
  required SessionRef target,
  bool sound = true,
  bool alerted = false,
  String? detail,
  bool hidden = false,
  AttentionAskRef? ask,
}) {
  // Nobody answers what the notification does not show.
  final offered = hidden || ask == null ? null : attentionActions(l, item);
  final title = attentionLine(item.title, attentionTitleLimit);
  final text = attentionLine(detail ?? '', attentionDetailLimit);
  return AttentionNotice(
    id: item.id,
    kind: item.kind,
    title: hidden
        ? 'CodeWalk'
        : title.isEmpty
        ? l.sessionExportUntitled
        : title,
    body: hidden
        ? _hidden(l, item)
        // One tap decides on it, so it is all there is to read.
        : offered?.body != null
        ? offered!.body!
        : text.isEmpty
        ? _said(l, item)
        : l.attentionWithDetail(_said(l, item), text),
    route: attentionRoute(target),
    sound: sound,
    alerted: alerted,
    actions: offered?.actions ?? const [],
    ask: ask,
  );
}

/// What happened, without any content.
String _said(V2Localizations l, AttentionItem item) => switch (item.kind) {
  AttentionKind.approval => l.attentionNeedsApproval,
  AttentionKind.question => l.attentionHasQuestion,
  AttentionKind.failed => l.attentionStoppedWithError,
  AttentionKind.finished when item.outcomeKnown => l.attentionFinished,
  AttentionKind.finished => l.attentionTurnEnded,
};

/// The same without naming the conversation.
String _hidden(V2Localizations l, AttentionItem item) => switch (item.kind) {
  AttentionKind.approval => l.attentionHiddenApproval,
  AttentionKind.question => l.attentionHiddenQuestion,
  AttentionKind.failed => l.attentionHiddenFailed,
  AttentionKind.finished when item.outcomeKnown => l.attentionHiddenFinished,
  AttentionKind.finished => l.attentionHiddenEnded,
};

/// [text] on one line and cut after [limit], with its secrets removed from
/// the whole of it before the cut.
String attentionLine(String text, int limit) {
  text = text.trim();
  var end = text.length;
  if (end > limit) {
    // Half of a character outside the basic plane is none.
    end = text.codeUnitAt(limit - 1) & 0xfc00 == 0xd800 ? limit - 1 : limit;
  }
  final clean = redactCredentialSlice(text, 0, end);
  final line = clean.trim().replaceAll(RegExp(r'\s+'), ' ');
  return end < text.length ? '$line…' : line;
}

/// The words the system shows of the app's notifications.
AttentionLabels attentionLabels(V2Localizations l) => AttentionLabels(
  open: l.attentionOpen,
  silent: l.attentionModeSilent,
  kinds: {
    for (final kind in AttentionKind.values) kind: attentionKind(l, kind),
  },
);

String attentionKind(V2Localizations l, AttentionKind kind) => switch (kind) {
  AttentionKind.approval => l.attentionKindApproval,
  AttentionKind.question => l.attentionKindQuestion,
  AttentionKind.failed => l.attentionKindFailed,
  AttentionKind.finished => l.attentionKindFinished,
};
