import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'history_cursor.dart';
import 'history_projection.dart';
import 'session_reader.dart';
import 'version_policy.dart';

/// What the adapter offers of a conversation's history (#675, ADR-079).
Map<String, Capability> openCodeHistoryCapabilities(String? connectedVersion) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  return {
    HistoryCapabilities.promptIndex: Capability(
      support: const OpenValue.known(Support.experimental),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
      semantics:
          'GET /api/session/:id/message?type=user, whose cursors are followed '
          'without the type to read around a prompt; every jump proves that '
          'its page starts at the prompt',
    ),
  };
}

/// Where a listed prompt is: the page that listed it and its place there.
final class OpenCodePromptPlace {
  const OpenCodePromptPlace._(this._page, this._index, this._next);

  /// The cursor of the page; null for the newest.
  final String? _page;
  final int _index;

  /// The cursor after the prompt, when it closes its page.
  final String? _next;
}

typedef OpenCodeListedPrompt = ({UserInput prompt, OpenCodePromptPlace at});
typedef OpenCodePromptPage = ({
  List<OpenCodeListedPrompt> prompts,

  /// Continues to older prompts; null at the first one.
  String? next,
});

/// Contiguous messages in chronological order, with the cursors that continue
/// them; null where nothing follows.
typedef OpenCodeHistoryStretch = ({
  List<TimelineItem> items,
  String? older,
  String? newer,
});

/// The server's answer did not start at the prompt: its cursors do not work
/// as [OpenCodePromptIndex] needs.
final class OpenCodePromptIndexUnproven implements Exception {
  const OpenCodePromptIndexUnproven();
}

/// The prompts of one conversation, and what surrounds them (#675).
///
/// A cursor names one message and a direction, whatever type its list had, so
/// the cursor of a list of prompts also continues the whole history from
/// there. The documentation asks to repeat the type; reading without it is
/// proven at each jump (ADR-079).
final class OpenCodePromptIndex {
  OpenCodePromptIndex(this._reader, this.session, {required this.version});

  final OpenCodeSessionReader _reader;
  final SessionRef session;
  final String version;

  static const listLimit = 50;
  static const olderLimit = 20;
  static const newerLimit = 50;
  static const _searchLimit = 200;

  /// One page of prompts, newest first.
  Future<OpenCodePromptPage> prompts({
    String? from,
    RequestCancellation? cancellation,
  }) async {
    final page = await _typed(from, listLimit, cancellation);
    return (
      prompts: [
        for (final (index, id) in page.ids.indexed)
          if (page.prompts[id] case final prompt?)
            (
              prompt: prompt,
              at: OpenCodePromptPlace._(
                from,
                index,
                index == page.ids.length - 1 ? page.next : null,
              ),
            ),
      ],
      next: page.next,
    );
  }

  /// The messages around [listed]: a few older ones, then those from it on.
  /// Empty when it is no longer in the conversation.
  Future<List<OpenCodeHistoryStretch>> around(
    OpenCodeListedPrompt listed, {
    RequestCancellation? cancellation,
  }) async {
    final target = listed.prompt.id;
    final after = await _after(listed, cancellation);
    if (after == null) return const [];
    final older = await _page(after, olderLimit, cancellation);
    if (older.items.isEmpty) {
      // Nothing precedes it: the conversation starts there.
      final first = await _page(null, newerLimit, cancellation, order: 'asc');
      if (first.items.firstOrNull?.id != target) {
        throw const OpenCodePromptIndexUnproven();
      }
      return [(items: first.items, older: null, newer: first.newer)];
    }
    final newer = older.newer == null
        ? null
        : await _page(older.newer!, newerLimit, cancellation);
    if (newer?.items.firstOrNull?.id != target) {
      throw const OpenCodePromptIndexUnproven();
    }
    return [older, newer!];
  }

  /// Continues a stretch from one of its cursors.
  Future<OpenCodeHistoryStretch> more(
    String cursor, {
    required bool older,
    RequestCancellation? cancellation,
  }) => _page(cursor, older ? olderLimit : newerLimit, cancellation);

  /// The cursor that names [listed] and leads to older messages; null when
  /// the prompt is gone.
  Future<String?> _after(
    OpenCodeListedPrompt listed,
    RequestCancellation? cancellation,
  ) async {
    final (:prompt, :at) = listed;
    if (at._next case final next?) return next;
    Future<String?> closing(int index) async {
      final page = await _typed(at._page, index + 1, cancellation);
      final last = page.ids.lastOrNull;
      return last != null && page.prompts[last]?.id == prompt.id
          ? page.last
          : null;
    }

    if (await closing(at._index) case final cursor?) return cursor;
    // Newer prompts, or an undo, moved it since it was listed.
    final page = await _typed(at._page, _searchLimit, cancellation);
    final index = page.ids.indexWhere(
      (id) => page.prompts[id]?.id == prompt.id,
    );
    return index < 0 ? null : closing(index);
  }

  /// A page of prompts by native id, newest first. [last] names its last row;
  /// [next] is the same while there can be more.
  Future<
    ({
      List<String> ids,
      Map<String, UserInput> prompts,
      String? last,
      String? next,
    })
  >
  _typed(String? native, int limit, RequestCancellation? cancellation) =>
      _reader.historyReads.rows(
        session,
        type: 'user',
        limit: limit,
        order: 'desc',
        native: native,
        cancellation: cancellation,
        project: (value, effective) {
          final (:rows, :cursors) = _rows(value, effective);
          final items = <ItemId, UserInput>{
            for (final item in _project([
              for (final row in rows.reversed)
                if (row['type'] == 'user') row,
            ]))
              if (item is UserInput) item.id: item,
          };
          final ids = [for (final row in rows) row['id']! as String];
          final last = parseOpenCodeNativeCursor(cursors['next']);
          return (
            ids: ids,
            prompts: {for (final id in ids) id: ?items[_promptId(id)]},
            last: last,
            next: rows.length < effective ? null : last,
          );
        },
      );

  /// A page of any messages, in chronological order.
  Future<OpenCodeHistoryStretch> _page(
    String? native,
    int limit,
    RequestCancellation? cancellation, {
    String order = 'desc',
  }) => _reader.historyReads.rows(
    session,
    limit: limit,
    order: order,
    native: native,
    cancellation: cancellation,
    project: (value, effective) {
      final (:rows, :cursors) = _rows(value, effective);
      final asc = order == 'asc';
      final next = parseOpenCodeNativeCursor(cursors['next']);
      final previous = parseOpenCodeNativeCursor(cursors['previous']);
      return (
        items: _project(asc ? rows : rows.reversed.toList()),
        older: rows.isEmpty || asc ? null : next,
        newer: rows.isEmpty
            ? null
            : asc
            ? next
            : previous,
      );
    },
  );

  ItemId _promptId(String messageId) =>
      ItemId(jsonEncode([session.storageKey, messageId, 'user', 0]));

  List<TimelineItem> _project(List<Map<String, Object?>> rows) {
    try {
      return projectOpenCodeHistory(
        rows,
        session,
        sourceVersion: version,
        maxItems: _reader.historyReads.maxItems,
        onInlineMedia: _reader.historyReads.onInlineMedia,
      );
    } on OpenCodeHistoryBudgetException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.projectionBudget,
      );
    }
  }

  static ({List<Map<String, Object?>> rows, Map<String, Object?> cursors})
  _rows(Object? value, int limit) {
    if (value case {
      'data': final List<Object?> data,
      'cursor': final Map<String, Object?> cursors,
    } when data.length <= limit) {
      return (
        rows: [
          for (final row in data)
            if (row case final Map<String, Object?> map
                when map['id'] is String)
              map
            else
              throw const FormatException('Malformed history row.'),
        ],
        cursors: cursors,
      );
    }
    throw const FormatException('Malformed history page.');
  }
}
