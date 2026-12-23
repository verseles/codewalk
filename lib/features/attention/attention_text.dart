import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/attention/attention.dart';
import '../../shared/l10n/generated/v2_localizations.dart';

/// The most characters of a title a notification carries.
const attentionTitleLimit = 120;

/// The notification of [item] in the words of [l], leading to [target].
AttentionNotice attentionNotice(
  V2Localizations l,
  AttentionItem item, {
  required SessionRef target,
  bool sound = true,
}) {
  final title = _line(item.title, attentionTitleLimit);
  return AttentionNotice(
    id: item.id,
    kind: item.kind,
    title: title.isEmpty ? l.sessionExportUntitled : title,
    body: _said(l, item),
    route: attentionRoute(target),
    sound: sound,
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

/// [text] on one line and at most [limit] long, with its secrets removed
/// from the whole of it before the cut.
String _line(String text, int limit) {
  final clean = redactCredentialSlice(text, 0, limit).trim();
  return clean.replaceAll(RegExp(r'\s+'), ' ');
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
