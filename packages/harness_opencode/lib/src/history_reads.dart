import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'attachment_projection.dart';
import 'history_cursor.dart';
import 'history_projection.dart';
import 'json_reads.dart';
import 'media_client.dart';
import 'session_reader.dart';

/// The reads of one endpoint's conversation messages: bounded, with their
/// media apart and their page halved when it is too large.
final class OpenCodeHistoryReads {
  OpenCodeHistoryReads(
    this._reads, {
    required this.cursorScope,
    required this.maxBodyBytes,
    required this.maxItems,
    this.onInlineMedia,
  });

  final OpenCodeJsonReads _reads;
  final String cursorScope;
  final int maxBodyBytes;
  final int maxItems;
  final OpenCodeInlineMediaSink? onInlineMedia;
  bool _mediaUriRefused = false;

  /// The request for one page, only of messages of [type] when given.
  String path(
    SessionRef ref,
    int limit,
    String order,
    String? native, {
    String? type,
  }) => Uri(
    pathSegments: ['api', 'session', ref.nativeId, 'message'],
    // The native API rejects an order next to a continuation cursor; the
    // cursor already encodes its direction.
    queryParameters: {
      'type': ?type,
      'limit': '$limit',
      if (native == null) 'order': order else 'cursor': native,
    },
  ).toString();

  Future<Page<TimelineItem>> page(
    SessionRef ref, {
    required int limit,
    required String order,
    required String? native,
    required String sourceVersion,
    required RequestCancellation? cancellation,
    void Function(SessionRef ref, Object? page)? keep,
  }) => rows(
    ref,
    limit: limit,
    order: order,
    native: native,
    cancellation: cancellation,
    project: (value, effective) {
      final page = _historyPage(
        value,
        ref,
        effective,
        sourceVersion,
        order,
        native,
        cursorLimit: limit,
      );
      keep?.call(ref, value);
      return page;
    },
  );

  /// Reads one page of messages, only of [type] when given, and gives it to
  /// [project] with the limit it was read with: half of [limit], and half of
  /// that, while the answer is too large.
  Future<T> rows<T>(
    SessionRef ref, {
    required int limit,
    required String order,
    required String? native,
    required RequestCancellation? cancellation,
    required T Function(Object? page, int limit) project,
    String? type,
  }) async {
    var effective = limit;
    while (true) {
      try {
        return await read(
          path(ref, effective, order, native, type: type),
          (value) => project(value, effective),
          cancellation,
        );
      } on OpenCodeSessionReadException catch (error) {
        final shrinkable =
            error.failure == OpenCodeSessionReadFailure.bodyTooLarge ||
            error.failure == OpenCodeSessionReadFailure.projectionBudget;
        if (!shrinkable || effective <= 1) {
          rethrow;
        }
        effective = effective ~/ 2;
      }
    }
  }

  /// One page in chronological order. A descending page is reversed by native
  /// message, before projection, so one message's items stay contiguous.
  Page<TimelineItem> _historyPage(
    Object? value,
    SessionRef ref,
    int limit,
    String sourceVersion,
    String order,
    String? native, {
    int? cursorLimit,
  }) {
    if (value is! Map<String, Object?> ||
        value['data'] is! List ||
        value['cursor'] is! Map<String, Object?>) {
      throw const FormatException('Malformed history page.');
    }
    final rows = value['data'] as List;
    if (rows.length > limit) {
      throw const FormatException('History row limit.');
    }
    final cursors = value['cursor'] as Map<String, Object?>;
    parseOpenCodeNativeCursor(cursors['previous']);
    final next = parseOpenCodeNativeCursor(cursors['next']);
    if (next != null && next == native) {
      throw const FormatException('History cursor did not advance.');
    }
    final List<TimelineItem> items;
    try {
      items = projectOpenCodeHistory(
        order == 'desc' ? rows.reversed.toList() : rows.cast<Object?>(),
        ref,
        sourceVersion: sourceVersion,
        maxItems: maxItems,
        onInlineMedia: onInlineMedia,
      );
    } on OpenCodeHistoryBudgetException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.projectionBudget,
      );
    }
    return Page<TimelineItem>(
      items: items,
      nextCursor: next == null
          ? null
          : encodeOpenCodeHistoryCursor(
              next,
              scope: cursorScope,
              ref: ref,
              limit: cursorLimit ?? limit,
              sourceVersion: sourceVersion,
              order: order,
            ),
    );
  }

  /// History and inbox read that negotiates `experimental-media-uri` (retrying
  /// once without the header on HTTP 400) and extracts any inline base64 media
  /// into [onInlineMedia] before the bounded string projector runs.
  Future<T> read<T>(
    String path,
    T Function(Object?) project,
    RequestCancellation? parent,
  ) async {
    T run(Object? value) =>
        project(extractOpenCodeInlineMedia(value, onMedia: onInlineMedia));
    if (_mediaUriRefused) {
      return _reads.read(path, run, parent, maxBytes: maxBodyBytes);
    }
    try {
      return await _reads.read(
        path,
        run,
        parent,
        maxBytes: maxBodyBytes,
        headers: const {openCodeCapabilitiesHeader: openCodeMediaUriCapability},
      );
    } on OpenCodeSessionReadException catch (error) {
      if (error.failure != OpenCodeSessionReadFailure.invalidRequest) rethrow;
      final result = await _reads.read(
        path,
        run,
        parent,
        maxBytes: maxBodyBytes,
      );
      // Latch refusal only when the headerless retry actually succeeded so an
      // unrelated HTTP 400 (e.g. stale cursor) cannot downgrade negotiation.
      _mediaUriRefused = true;
      return result;
    }
  }
}
