import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

/// The tool that runs a program which calls other tools (Code Mode), through
/// which the server offers its MCP tools by default.
const openCodeScriptTool = 'execute';

const _language = 'typescript';

/// The most calls of one script that are kept.
const openCodeScriptCallLimit = 64;

/// The most arguments kept of one call, of one script and of one history page.
const openCodeScriptCallInputLimit = 2 * 1024;
const openCodeScriptInputLimit = 32 * 1024;
const openCodeScriptPageInputLimit = 256 * 1024;

const _nameLimit = 200;
const _depthLimit = 16;

/// The calls a script reports in its tool's [metadata], and how many bytes of
/// arguments were kept; null when it reports none.
///
/// Every failed call is kept first, then the earliest ones, and all stay in
/// the order they were made. The rows are display data: a malformed one is
/// skipped and never rejects the event or the page.
///
/// Only a [settled] part brings arguments. While it runs, the server resends
/// every row up to ten times a second and may still rewrite the arguments of
/// a call that ended.
({NestedCalls calls, int inputBytes})? openCodeScriptCalls(
  Map<String, Object?> metadata, {
  bool settled = false,
  int inputBudget = openCodeScriptInputLimit,
}) {
  final rows = metadata['toolCalls'];
  if (rows is! List<Object?>) return null;
  final all =
      <({int index, String name, ItemStatus status, Map<String, Object?> row})>[
        for (final (index, row) in rows.indexed)
          if (row is Map<String, Object?>)
            if ((row['tool'], _status(row['status'], settled)) case (
              final String name,
              final ItemStatus status,
            ) when name.trim().isNotEmpty)
              (index: index, name: name, status: status, row: row),
      ];
  if (all.isEmpty) return null;
  bool failed(ItemStatus status) => status == ItemStatus.failed;
  final kept = [
    ...all.where((call) => failed(call.status)),
    ...all.where((call) => !failed(call.status)),
  ].take(openCodeScriptCallLimit).toList();
  var left = inputBudget < openCodeScriptInputLimit
      ? inputBudget
      : openCodeScriptInputLimit;
  final budget = left;
  final calls = <NestedCall>[];
  for (final call in kept) {
    CanonicalValue? input;
    if (call.row['input'] case final Map<String, Object?> raw
        when settled && raw.isNotEmpty && left > 0) {
      final value = approvalInput(
        _wellFormed(raw, 0),
        limit: openCodeScriptCallInputLimit,
      ).value;
      final size = utf8.encode(jsonEncode(value)).length;
      if (size <= left) {
        left -= size;
        input = CanonicalValue(value);
      }
    }
    calls.add(
      NestedCall(
        index: call.index,
        name: _name(call.name),
        status: call.status,
        input: input,
      ),
    );
  }
  calls.sort((a, b) => a.index.compareTo(b.index));
  return (
    calls: NestedCalls(
      calls: calls,
      total: all.length,
      failed: all.where((call) => failed(call.status)).length,
      language: _language,
    ),
    inputBytes: budget - left,
  );
}

/// [calls] once their script ended without reporting them again: one that was
/// still running was cut off.
NestedCalls? settledOpenCodeScriptCalls(NestedCalls? calls) => calls == null
    ? null
    : NestedCalls(
        calls: [
          for (final call in calls.calls)
            call.status == ItemStatus.streaming
                ? NestedCall(
                    index: call.index,
                    name: call.name,
                    status: ItemStatus.interrupted,
                    input: call.input,
                  )
                : call,
        ],
        total: calls.total,
        failed: calls.failed,
        language: calls.language,
      );

ItemStatus? _status(Object? value, bool settled) => switch (value) {
  'running' => settled ? ItemStatus.interrupted : ItemStatus.streaming,
  'completed' => ItemStatus.completed,
  'error' => ItemStatus.failed,
  'interrupted' => ItemStatus.interrupted,
  _ => null,
};

String _name(String name) => approvalText(
  _paired(name).replaceAll(RegExp(r'\s+'), ' ').trim(),
  limit: _nameLimit,
).text;

/// The server cuts the strings of a row by code unit, which may leave half of
/// a surrogate pair, and a text with one cannot be drawn.
Object? _wellFormed(Object? value, int depth) => switch (value) {
  final String text => _paired(text),
  final List<Object?> list when depth < _depthLimit => [
    for (final entry in list) _wellFormed(entry, depth + 1),
  ],
  final Map<String, Object?> map when depth < _depthLimit => {
    for (final MapEntry(:key, :value) in map.entries)
      _paired(key): _wellFormed(value, depth + 1),
  },
  _ => value,
};

final _surrogate = RegExp(r'[\uD800-\uDFFF]', unicode: true);

String _paired(String text) =>
    text.contains(_surrogate) ? text.replaceAll(_surrogate, '\uFFFD') : text;
