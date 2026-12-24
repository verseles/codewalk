import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_prompt_index.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'session_input_history.dart';
import 'session_live_controller.dart';
import 'session_prompt_jump.dart';
import 'session_timeline_projection.dart' show sessionWaitingPrompts;

/// Lists what the person sent in [live]'s conversation, to go to one of the
/// messages (#675): a sheet on a phone, a dialog on a wide window.
Future<void> showMyMessages(BuildContext context, SessionLiveController live) {
  final size = MediaQuery.sizeOf(context);
  if (size.width >= 600) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
          child: SessionPromptList(live: live),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SizedBox(
          height: ((size.height - keyboard) * 0.8).clamp(160, size.height),
          child: SessionPromptList(live: live),
        ),
      );
    },
  );
}

/// The person's messages, newest first: those loaded here at once, then every
/// older one, page by page, where the harness lists them.
class SessionPromptList extends StatefulWidget {
  const SessionPromptList({super.key, required this.live});

  final SessionLiveController live;

  @override
  State<SessionPromptList> createState() => _SessionPromptListState();
}

/// One row; [listed] is null for a prompt known only from the timeline.
typedef _Row = ({UserInput prompt, String text, SessionListedPrompt? listed});

class _SessionPromptListState extends State<SessionPromptList> {
  final _filter = TextEditingController();
  final _indexed = <SessionListedPrompt>[];
  final _gone = <ItemId>{};
  late final SessionPromptIndexPort? _index = widget.live.jump.index;
  Object? _next;
  late bool _more = _index != null;
  bool _reading = false;
  bool _readFailed = false;
  ItemId? _opening;
  String? _notice;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final index = _index;
    if (index == null || _reading || !_more) return;
    setState(() {
      _reading = true;
      _readFailed = false;
    });
    try {
      final page = await index.prompts(from: _next);
      _indexed.addAll(page.prompts);
      _next = page.next;
      _more = page.next != null;
    } on SessionLiveException {
      _readFailed = true;
    }
    if (mounted) setState(() => _reading = false);
  }

  /// The person's own messages that can be read, newest first, each once.
  List<_Row> _rows() {
    final live = widget.live;
    final undo = live.turnActions?.state;
    final cut = undo?.staged == true ? undo?.revert?.anchor : null;
    final seen = <ItemId>{..._gone};
    final listed = {for (final entry in _indexed) entry.prompt.id: entry};
    // Prompts the harness still holds are not in the conversation yet.
    final waiting = {
      for (final prompt in sessionWaitingPrompts(
        live.state?.timeline ?? const [],
        live.state?.pending ?? const [],
        harness: live.session.harnessRef,
        sentHere: live.composer.sentHere,
      ).waiting)
        prompt.id,
    };
    _Row? row(UserInput prompt) {
      final anchor = prompt.meta.anchor;
      if (prompt.automatic ||
          waiting.contains(prompt.id) ||
          cut != null && anchor != null && anchor.compareTo(cut) >= 0 ||
          !seen.add(prompt.id)) {
        return null;
      }
      var text = splitDictated(prompt.text).text.trim();
      if (text.isEmpty) {
        text = [
          for (final file in prompt.attachments) file.name ?? file.mimeType,
        ].join(', ');
      }
      return text.isEmpty
          ? null
          : (prompt: prompt, text: text, listed: listed[prompt.id]);
    }

    return [
      for (final item in (live.state?.timeline ?? const []).reversed)
        if (item is UserInput) ?row(item),
      for (final entry in _indexed) ?row(entry.prompt),
    ];
  }

  Future<void> _open(_Row chosen, int ahead) async {
    final jump = widget.live.jump;
    final id = chosen.prompt.id;
    final navigator = Navigator.of(context);
    if (widget.live.state?.timeline.any((item) => item.id == id) ?? false) {
      _opening = null;
      navigator.pop();
      jump.land(id);
      return;
    }
    final listed = chosen.listed;
    if (listed == null) return;
    setState(() {
      _opening = id;
      _notice = null;
    });
    final result = await jump.open(listed, ahead: ahead);
    if (!mounted || _opening != id || result == PromptJumpResult.replaced) {
      return;
    }
    _opening = null;
    if (result == PromptJumpResult.opened) return navigator.pop();
    setState(() {
      if (result == PromptJumpResult.gone) _gone.add(id);
      _notice = result == PromptJumpResult.gone
          ? context.v2L10n.myMessagesGone
          : context.v2L10n.historyUnavailable;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final all = _rows();
    final query = _filter.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final wanted = query.toLowerCase();
    final rows = [
      for (final row in all)
        if (row.text
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase()
            .contains(wanted))
          row,
    ];
    // How many lie between a row and the loaded messages.
    final loaded = {
      for (final item in widget.live.state?.timeline ?? const <TimelineItem>[])
        item.id,
    };
    final older = [
      for (final row in all)
        if (!loaded.contains(row.prompt.id)) row.prompt.id,
    ];
    final partial =
        _index == null && (widget.live.state?.hasMoreHistory ?? false);
    return PopScope(
      // Closed by the person, even while it still slides away, the choice
      // being read is dropped and closes nothing else.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop || _opening == null) return;
        _opening = null;
        widget.live.jump.cancel();
      },
      child: Column(
        key: const ValueKey('my-messages'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.myMessages,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const ValueKey('my-messages-close'),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Symbols.close),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              key: const ValueKey('my-messages-filter'),
              controller: _filter,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Symbols.search),
                hintText: l10n.liveSearch,
              ),
            ),
          ),
          if (_notice case final notice?)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  notice,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length + 1,
              itemBuilder: (context, i) {
                if (i == rows.length) return _end(rows, all, partial: partial);
                final row = rows[i];
                return _PromptTile(
                  row: row,
                  query: query,
                  opening: _opening == row.prompt.id,
                  onTap: () =>
                      unawaited(_open(row, older.indexOf(row.prompt.id))),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// What closes the list: the next page while it is on the screen, Retry, or
  /// why there is nothing more.
  Widget _end(List<_Row> rows, List<_Row> all, {required bool partial}) {
    final l10n = context.v2L10n;
    if (_readFailed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            Expanded(child: Text(l10n.historyUnavailable)),
            TextButton(
              key: const ValueKey('my-messages-retry'),
              onPressed: _read,
              child: Text(l10n.chatRetry),
            ),
          ],
        ),
      );
    }
    if (_more) {
      if (!_reading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_read());
        });
      }
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: AppIndeterminateRing(size: 20, strokeWidth: 2)),
      );
    }
    final text = partial
        ? l10n.earlierPromptsLoadedOnly
        : rows.isNotEmpty
        ? null
        : all.isEmpty
        ? l10n.myMessagesEmpty
        : l10n.liveSearchNone;
    return text == null
        ? const SizedBox(height: 16)
        : Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );
  }
}

class _PromptTile extends StatelessWidget {
  const _PromptTile({
    required this.row,
    required this.query,
    required this.opening,
    required this.onTap,
  });

  final _Row row;
  final String query;
  final bool opening;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey('my-message-${row.prompt.id.value}'),
    title: Text(
      promptExcerpt(row.text, query),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: switch (row.prompt.createdAt) {
      null => null,
      final at => Text(_when(context, at)),
    },
    trailing: opening
        ? const AppIndeterminateRing(size: 20, strokeWidth: 2)
        : null,
    onTap: onTap,
  );
}

/// The time, with its day when that is not today.
String _when(BuildContext context, DateTime at) {
  final local = at.toLocal();
  final now = DateTime.now();
  final material = MaterialLocalizations.of(context);
  final time = material.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  if (DateUtils.isSameDay(local, now)) return time;
  final day = local.year == now.year
      ? material.formatShortMonthDay(local)
      : material.formatShortDate(local);
  return '$day $time';
}
