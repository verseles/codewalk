import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/conversation_fonts.dart';

/// Everything a request's card says, ready to be read by the person who
/// approves it: redacted, and with every character that cannot be seen, or
/// that moves the ones around it, written out. Pure; made once per request.
class RequestDetails {
  factory RequestDetails.of(InteractionRequest request) {
    final subject = switch (request.subject?.value) {
      final Map<String, Object?> subject => subject,
      _ => const <String, Object?>{},
    };
    String? text(String key, {bool prose = false}) => switch (subject[key]) {
      final String text when text.trim().isNotEmpty => requestText(
        text,
        prose: prose,
      ),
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
    final title = plain(requestText(request.title, prose: true));
    final tool = switch (text('tool', prose: true)) {
      final tool? => tool.replaceAll(RegExp(r'\s+'), ' ').trim(),
      null => null,
    };
    final reason = switch (text('reason', prose: true)) {
      final reason? => plain(reason.trim()),
      null => null,
    };
    return RequestDetails._(
      title: title,
      tool: tool == title ? null : tool,
      command: command == null ? null : RequestPart(command),
      input: arguments == null ? null : RequestPart(arguments, code: false),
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

/// [text] of a request as a card shows it. In [prose], a title or a reason, a
/// Windows line break and a typographic space are only that. A question asks
/// nothing to run, so its title is not redacted.
String requestText(String text, {bool prose = false, bool redact = true}) {
  final redacted = redact ? redactApprovalText(text) : text;
  return _visible(
    prose
        ? redacted.replaceAll('\r\n', '\n').replaceAll(_space, ' ')
        : redacted,
  );
}

String _visible(String text) => text.replaceAllMapped(_hidden, (match) {
  final code = match[0]!.runes.single;
  return '⟨U+${code.toRadixString(16).toUpperCase().padLeft(4, '0')}⟩';
});

final _space = RegExp(r'(?! )\p{Zs}', unicode: true);

/// What cannot be seen, reorders its neighbors or passes for a space: controls,
/// bidirectional overrides, zero widths, tags, private, unassigned and
/// ignorable characters, and every space but the common one. A joiner or a
/// variation selector stays only where writing needs it: a single one beside
/// characters that are not ASCII.
final _hidden = RegExp(
  r'(?![\n\t ])'
  r'(?!(?<=[^\x00-\x7F\u200C\u200D\uFE00-\uFE0F])[\uFE00-\uFE0F])'
  r'(?!(?<=[^\x00-\x7F\u200C\u200D])[\u200C\u200D]'
  r'(?=[^\x00-\x7F\u200C\u200D\uFE00-\uFE0F]))'
  r'[\p{C}\p{Z}\p{Default_Ignorable_Code_Point}\u2800]',
  unicode: true,
);

/// [value], redacted already, as indented JSON: each argument has a line of its
/// own. Written here so that two names that read the same both stay. Text
/// under a name in [_sentences] keeps the order of a sentence, any other the
/// order of a command.
String _json(Object? value, {String indent = '', bool prose = false}) {
  final inner = '$indent  ';
  String text(String text, {bool prose = false}) =>
      jsonEncode(isolateRightToLeft(_visible(text), prose: prose));
  switch (value) {
    case final String string:
      return text(string, prose: prose);
    case final List<Object?> list when list.isNotEmpty:
      final entries = [
        for (final entry in list)
          '$inner${_json(entry, indent: inner, prose: prose)}',
      ];
      return '[\n${entries.join(',\n')}\n$indent]';
    case final Map<String, Object?> map when map.isNotEmpty:
      final entries = [
        for (final MapEntry(:key, :value) in map.entries)
          '$inner${text(key)}: '
              '${_json(value, indent: inner, prose: _sentences.hasMatch(key))}',
      ];
      return '{\n${entries.join(',\n')}\n$indent}';
    default:
      return jsonEncode(value);
  }
}

/// Names of arguments that hold sentences for a person to read.
final _sentences = RegExp(
  '(?:text|body|message|content|description|title|prompt|comment|summary|'
  r'notes?|subject|question|reason)$',
  caseSensitive: false,
);

/// One block of a request: whole when short, otherwise its start and its end,
/// so what comes last is never hidden behind what comes first.
class RequestPart {
  RequestPart(this._text, {this.code = true});

  static const _lines = 40;
  static const _runes = 4000;
  static const _tailLines = 10;
  static const _tailRunes = 1000;

  final String _text;

  /// Whether it is a command or a list of targets, read word by word; the
  /// arguments are ready as they come.
  final bool code;

  late final String text = _isolated(_text);

  String _isolated(String text) => code ? isolateRightToLeft(text) : text;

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
    return _isolated('$head\n$approvalCut\n$tail');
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

/// A request's title. Beside its details it never pushes them away, unless it is
/// the only text that names the tool.
class RequestTitle extends StatelessWidget {
  const RequestTitle({super.key, required this.details});

  final RequestDetails details;

  @override
  Widget build(BuildContext context) => Text(
    details.title,
    maxLines: details.hasBlocks && details.tool != null ? 3 : null,
    overflow: details.hasBlocks && details.tool != null
        ? TextOverflow.ellipsis
        : null,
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
            RequestBlock(
              key: ValueKey('live-request-$name-$keyId'),
              label: label,
              part: part,
              moreKey: ValueKey('live-request-more-$name-$keyId'),
              codeFont: ConversationCodeFont.of(context),
            ),
      ],
    );
  }
}

/// One labelled part of a request, with the rest of a long one behind a button.
class RequestBlock extends StatefulWidget {
  const RequestBlock({
    super.key,
    required this.label,
    required this.part,
    required this.moreKey,
    this.codeFont = ConversationCodeFont.system,
  });

  final String label;
  final RequestPart part;
  final Key moreKey;

  /// The conversation's code font there; the platform's elsewhere (#714).
  final ConversationCodeFont codeFont;

  @override
  State<RequestBlock> createState() => _RequestBlockState();
}

class _RequestBlockState extends State<RequestBlock> {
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
                    style: widget.codeFont.apply(theme.textTheme.bodySmall!),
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
