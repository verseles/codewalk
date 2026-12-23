import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';

/// Everything a request's card says, ready to be read by the person who
/// approves it: redacted, and with every character that cannot be seen, or
/// that moves the ones around it, written out. Pure; made once per request.
class RequestDetails {
  factory RequestDetails.of(InteractionRequest request) {
    final subject = switch (request.subject?.value) {
      final Map<String, Object?> subject => subject,
      _ => const <String, Object?>{},
    };
    String? text(String key) => switch (subject[key]) {
      final String text when text.trim().isNotEmpty => requestText(text),
      _ => null,
    };
    // Redacted by the adapter already; done again so that no other origin of
    // a request can show a credential.
    final input = approvalInput(
      subject['input'],
      limit: 2 * approvalInputLimit,
    );
    final arguments = switch (input.value) {
      null || '' || <Object?>[] => null,
      final Map<String, Object?> map when map.isEmpty => null,
      final value => _json(value),
    };
    final resources = switch (subject['resources']) {
      final List<Object?> list => [
        for (final entry in list)
          if (entry is String && entry.isNotEmpty) requestText(entry),
      ],
      _ => const <String>[],
    };
    final command = text('command');
    final blocks = command != null || arguments != null || resources.isNotEmpty;
    // Beside the details, a line break or a run of spaces in the title or the
    // reason could only imitate them or push them away.
    String plain(String text) =>
        blocks ? text.replaceAll(RegExp(r'\s+'), ' ').trim() : text;
    final title = plain(requestText(request.title));
    final tool = switch (text('tool')) {
      final tool? => tool.replaceAll(RegExp(r'\s+'), ' ').trim(),
      null => null,
    };
    final reason = switch (text('reason')) {
      final reason? => plain(reason.trim()),
      null => null,
    };
    return RequestDetails._(
      title: title,
      tool: tool == title ? null : tool,
      command: command == null ? null : RequestPart(command),
      input: arguments == null ? null : RequestPart(arguments, prose: true),
      resources: resources.isEmpty
          ? null
          : RequestPart(
              resources.length == 1
                  ? resources.single
                  // One entry a line: a line break inside one is indented, so
                  // it never passes for another entry.
                  : resources
                        .map((r) => r.replaceAll('\n', '\n    '))
                        .join('\n'),
            ),
      reason: reason,
      partial: subject['partial'] == true || input.cut,
      redacted: [
        title,
        tool,
        command,
        arguments,
        reason,
        ...resources,
      ].any((text) => text?.contains(credentialRedaction) ?? false),
    );
  }

  const RequestDetails._({
    required this.title,
    required this.tool,
    required this.command,
    required this.input,
    required this.resources,
    required this.reason,
    required this.partial,
    required this.redacted,
  });

  final String title;

  /// The tool that asks, when the title is not already its name.
  final String? tool;
  final RequestPart? command;
  final RequestPart? input;
  final RequestPart? resources;
  final String? reason;

  /// Whether something of the request may be missing here.
  final bool partial;

  /// Whether a credential was replaced in what is shown.
  final bool redacted;

  bool get hasBlocks => command != null || input != null || resources != null;
}

/// [text] of a request as a card shows it.
String requestText(String text) => redactCredentialText(text)
    .replaceAll('\r\n', '\n')
    .replaceAllMapped(_hidden, (match) {
      final code = match[0]!.runes.single;
      return '⟨U+${code.toRadixString(16).toUpperCase().padLeft(4, '0')}⟩';
    });

/// What cannot be seen or reorders its neighbors: controls, bidirectional
/// overrides, zero widths, tags, private, unassigned and ignorable characters.
/// Joiners and variation selectors stay only where writing needs them, beside
/// characters that are not ASCII.
final _hidden = RegExp(
  r'(?![\n\t])(?!(?<=[^\x00-\x7F])'
  r'(?:[\uFE00-\uFE0F]|[\u200C\u200D](?=[^\x00-\x7F])))'
  r'[\p{C}\p{Zl}\p{Zp}\p{Default_Ignorable_Code_Point}\u2800]',
  unicode: true,
);

/// Indented, so each argument has a line of its own, and redacted line by line:
/// a credential rule that takes the rest of its text takes only that argument.
String _json(Object? value) => const JsonEncoder.withIndent(
  '  ',
).convert(value).split('\n').map(requestText).join('\n');

/// One block of a request: whole when short, otherwise its start and its end,
/// so what comes last is never hidden behind what comes first.
class RequestPart {
  RequestPart(this._text, {this.prose = false});

  static const _lines = 40;
  static const _runes = 4000;
  static const _tailLines = 10;
  static const _tailRunes = 1000;

  final String _text;

  /// Whether it holds sentences, whose right-to-left words keep their order.
  final bool prose;

  late final String text = isolateRightToLeft(_text, prose: prose);

  /// The part shown until the reader asks for the rest; null when [text] is
  /// shown whole.
  late final String? preview = _preview();

  String? _preview() {
    final lines = _text.split('\n');
    final runes = _text.runes;
    if (lines.length <= _lines && runes.length <= _runes) return null;
    final head = String.fromCharCodes(
      lines
          .take(_lines - _tailLines)
          .join('\n')
          .runes
          .take(_runes - _tailRunes),
    );
    final end = lines.skip(max(0, lines.length - _tailLines)).join('\n').runes;
    final tail = String.fromCharCodes(
      end.skip(max(0, end.length - _tailRunes)),
    );
    return isolateRightToLeft('$head\n$approvalCut\n$tail', prose: prose);
  }
}

/// Letters of the scripts written from right to left.
const _rtl =
    r'\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFE'
    r'\u{10800}-\u{10FFF}\u{1E800}-\u{1EFFF}';
final _rtlWord = RegExp('[$_rtl][$_rtl\\p{M}\\u200C\\u200D]*', unicode: true);
final _rtlPhrase = RegExp(
  '[$_rtl](?:[$_rtl\\p{M}\\u200C\\u200D]| +(?=[$_rtl]))*',
  unicode: true,
);

/// Keeps the parts of a line in the order they are written: without isolation
/// `mv א ב` shows its two names swapped, and so does a path. In [prose], the
/// words of one phrase keep their own order.
String isolateRightToLeft(String text, {bool prose = false}) =>
    text.replaceAllMapped(
      prose ? _rtlPhrase : _rtlWord,
      (match) => '\u2066${match[0]}\u2069',
    );

/// A request's title, short enough beside its details never to push them away.
class RequestTitle extends StatelessWidget {
  const RequestTitle({super.key, required this.details});

  final RequestDetails details;

  @override
  Widget build(BuildContext context) => Text(
    details.title,
    maxLines: details.hasBlocks ? 3 : null,
    overflow: details.hasBlocks ? TextOverflow.ellipsis : null,
    style: Theme.of(context).textTheme.titleSmall,
  );
}

/// The tool, the command, the arguments and the targets of a request.
class RequestBlocks extends StatelessWidget {
  const RequestBlocks({super.key, required this.details, required this.keyId});

  final RequestDetails details;
  final String keyId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (details.tool case final tool?)
          Text(
            tool,
            key: ValueKey('live-request-tool-$keyId'),
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        for (final (name, label, part) in [
          ('command', l10n.chatMessageToolCommand, details.command),
          ('input', l10n.chatMessageToolInput, details.input),
          ('resources', l10n.livePermissionResources, details.resources),
        ])
          if (part != null)
            _RequestBlock(
              key: ValueKey('live-request-$name-$keyId'),
              label: label,
              part: part,
              moreKey: ValueKey('live-request-more-$name-$keyId'),
            ),
      ],
    );
  }
}

class _RequestBlock extends StatefulWidget {
  const _RequestBlock({
    super.key,
    required this.label,
    required this.part,
    required this.moreKey,
  });

  final String label;
  final RequestPart part;
  final Key moreKey;

  @override
  State<_RequestBlock> createState() => _RequestBlockState();
}

class _RequestBlockState extends State<_RequestBlock> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final preview = widget.part.preview;
    final shown = _all || preview == null ? widget.part.text : preview;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.label, style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SelectionArea(
                  child: Text(
                    shown,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (preview != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: widget.moreKey,
                onPressed: () => setState(() => _all = !_all),
                child: Text(
                  _all ? l10n.chatMessageShowLess : l10n.chatMessageShowMore,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What the person must know before answering: that something of the request
/// may be missing, or that a credential in it is not shown.
class RequestNotices extends StatelessWidget {
  const RequestNotices({
    super.key,
    required this.partial,
    required this.redacted,
    required this.keyId,
  });

  final bool partial;
  final bool redacted;
  final String keyId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (name, text) in [
          if (partial) ('partial', l10n.livePermissionPartial),
          if (redacted) ('redacted', l10n.livePermissionRedacted),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              text,
              key: ValueKey('live-request-$name-$keyId'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }
}
