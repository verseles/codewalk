import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';

import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_prompt_index.dart';
import 'session_live_controller.dart';
import 'session_live_scroll.dart';
import 'session_pinned_prompt.dart';

/// What came of opening a prompt that was not loaded.
enum PromptJumpResult { opened, gone, failed, replaced }

/// Takes the reader to one of the person's prompts (#675): in the live
/// timeline when it is loaded, else in the stretch of the conversation around
/// it ([past]), while the session goes on underneath.
class SessionPromptJump extends ChangeNotifier {
  SessionPromptJump(this._live) {
    _live
      ..addListener(_liveChanged)
      ..scroll.addListener(_scrolled);
    _live.search.addListener(_searchChanged);
  }

  /// Older pages worth loading into the live timeline, where undo, rewind and
  /// fork stay, and about how many prompts they hold.
  static const _nearPages = 3;
  static const _nearPrompts = 10;

  final SessionLiveController _live;
  int _run = 0;
  bool _disposed = false;

  ItemId? _landing;
  int _reveals = 0;
  SessionPastWindow? _past;

  /// The prompt the live timeline lands on, outlined until it follows again.
  ItemId? get landing => _landing;

  /// Grows each time [landing] should be scrolled into view.
  int get reveals => _reveals;

  /// The stretch shown instead of the live timeline; null while that shows.
  SessionPastWindow? get past => _past;

  /// The prompts and what surrounds them, now; null while it cannot be read.
  SessionPromptIndexPort? get index => switch (_live.lease) {
    final SessionPromptIndexSource source
        when _live.phase == SessionLivePhase.live =>
      source.promptIndex,
    _ => null,
  };

  /// What the reader sees of the conversation, whose live items are [items].
  List<TimelineItem> shown(List<TimelineItem> items) =>
      _past?.over(items) ?? items;

  SessionListedPrompt? _newest;
  bool _newestAsked = false;
  int _newestRun = 0;
  bool _wasLive = false;

  /// Whether the person wrote [prompt] and it has something to show.
  static bool _sent(UserInput prompt) =>
      !prompt.automatic && promptLine(prompt).isNotEmpty;

  void _forgetNewest() {
    _newestRun++;
    _newest = null;
    _newestAsked = false;
  }

  /// The person's last message (#731): of [items] and the [waiting] ones, or,
  /// when the last turn is longer than what is loaded, the newest one the
  /// harness lists, asked once.
  UserInput? last(List<TimelineItem> items, List<UserInput> waiting) {
    for (final item in [...waiting.reversed, ...items.reversed]) {
      if (item is UserInput && _sent(item)) {
        // One listed before is older than this, or this very one.
        _forgetNewest();
        return item;
      }
    }
    if (items.isEmpty) return null;
    if (!_newestAsked && index != null) {
      _newestAsked = true;
      unawaited(_readNewest(_newestRun));
    }
    return _newest?.prompt;
  }

  Future<void> _readNewest(int run) async {
    try {
      final page = await index?.prompts();
      if (_disposed || run != _newestRun) return;
      final revert = _live.state?.revert;
      final cut = revert?.kind.known == RevertKind.staged
          ? revert?.anchor
          : null;
      _newest = page?.prompts.where((listed) {
        final anchor = listed.prompt.meta.anchor;
        // An undone message is out of the conversation.
        return _sent(listed.prompt) &&
            (cut == null || anchor == null || anchor.compareTo(cut) < 0);
      }).firstOrNull;
      _notify();
    } on SessionLiveException {
      // Shown once the message itself is loaded.
    }
  }

  /// Goes to [prompt], what [last] told.
  Future<PromptJumpResult> show(UserInput prompt) async {
    final listed = _newest;
    if (_loaded(prompt.id) || listed?.prompt.id != prompt.id) {
      land(prompt.id);
      return PromptJumpResult.opened;
    }
    return open(listed!, ahead: 0);
  }

  bool _loaded(ItemId id) =>
      _live.state?.timeline.any((item) => item.id == id) ?? false;

  /// Lands on the loaded prompt [id].
  void land(ItemId id) {
    _run++;
    _live
      ..search.close()
      ..scroll.holdFollow();
    _landing = id;
    final swapped = _past != null;
    _drop();
    if (!swapped) _reveals++;
    _notify();
    if (!swapped) return;
    // The live timeline is built first: only one on the screen can land.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (_disposed || _landing != id) return;
        _reveals++;
        _notify();
      })
      ..scheduleFrame();
  }

  /// Opens [listed], which is not loaded; [ahead] prompts lie between it and
  /// the loaded ones. A later choice replaces this one.
  Future<PromptJumpResult> open(
    SessionListedPrompt listed, {
    required int ahead,
  }) async {
    final run = ++_run;
    final id = listed.prompt.id;
    bool replaced() => _disposed || run != _run;
    if (_past == null && ahead < _nearPrompts) {
      for (var page = 0; page < _nearPages && !_loaded(id); page++) {
        if (!_live.canLoadOlderHistory) break;
        await _live.loadOlderHistory();
        if (replaced()) return PromptJumpResult.replaced;
        if (_live.olderHistory.failure != null) break;
      }
    }
    if (_loaded(id)) {
      land(id);
      return PromptJumpResult.opened;
    }
    final port = index;
    if (port == null) return PromptJumpResult.failed;
    final List<SessionStretch> stretches;
    try {
      stretches = await port.around(listed);
    } on SessionLiveException {
      return replaced() ? PromptJumpResult.replaced : PromptJumpResult.failed;
    }
    if (replaced()) return PromptJumpResult.replaced;
    if (stretches.isEmpty) return PromptJumpResult.gone;
    _live.search.close();
    _drop();
    _landing = null;
    _past = SessionPastWindow._(this, id, stretches);
    _notify();
    return PromptJumpResult.opened;
  }

  /// Forgets a choice still being read.
  void cancel() => _run++;

  /// Returns to the newest content.
  void leave() {
    if (_past == null) return;
    _run++;
    _landing = null;
    _drop();
    _live.scroll.jumpToLatest(move: false);
    _notify();
  }

  void _drop() {
    final past = _past;
    _past = null;
    if (past == null) return;
    // Its timeline still uses the scroll until the next frame.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => past._dispose())
      ..scheduleFrame();
  }

  TimelineItem? _tail;
  RevertState? _revert;

  void _liveChanged() {
    final state = _live.state;
    final tail = state?.timeline.lastOrNull;
    final revert = state?.revert;
    final undo = revert?.anchor != _revert?.anchor;
    final arrived = !identical(tail, _tail);
    _tail = tail;
    _revert = revert;
    final live = _live.phase == SessionLivePhase.live;
    // A read that failed is tried again once the session is back.
    if (undo || live && !_wasLive && _newest == null) _forgetNewest();
    _wasLive = live;
    final past = _past;
    if (past == null) return;
    if (undo) {
      // An undo is staged and shown at the end of the conversation.
      leave();
    } else if (arrived) {
      past.scroll.markUnread();
    }
  }

  void _scrolled() {
    if (_landing == null || !_live.scroll.following) return;
    _landing = null;
    _notify();
  }

  void _searchChanged() {
    if (_landing == null || !_live.search.open) return;
    _landing = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _live
      ..removeListener(_liveChanged)
      ..scroll.removeListener(_scrolled);
    _live.search.removeListener(_searchChanged);
    _past?._dispose();
    super.dispose();
  }
}

/// A stretch of the conversation away from its newest messages, read apart
/// from the live window, whose place it takes on the screen.
///
/// Where it reaches the live window it goes on into it, so the reader comes
/// back to the present by reading.
class SessionPastWindow {
  SessionPastWindow._(this._jump, this.target, List<SessionStretch> stretches)
    : _pages = [stretches.last],
      _before = stretches.length > 1 ? stretches.first : null;

  /// The items kept; whole pages leave at the end the reader moves away from.
  static const maxItems = 500;

  final SessionPromptJump _jump;

  /// The prompt it was opened at.
  final ItemId target;
  late final scroll = SessionLiveScroll.past(onLeave: _jump.leave);

  final List<SessionStretch> _pages;

  /// What comes right before [target], held until the timeline opened on it.
  SessionStretch? _before;
  bool _loadingOlder = false;
  bool _loadingNewer = false;
  bool _failedOlder = false;
  bool _failedNewer = false;
  bool _disposed = false;

  bool get loadingOlder => _loadingOlder;
  bool get loadingNewer => _loadingNewer;
  bool get failedOlder => _failedOlder;
  bool get failedNewer => _failedNewer;
  bool get hasOlder => _before == null && _pages.first.older != null;

  /// Adds the messages before [target], once the timeline shows it at the
  /// top.
  void settle() {
    final before = _before;
    if (before == null) return;
    _before = null;
    _pages.insert(0, before);
    _changed();
  }

  List<TimelineItem>? _own;
  List<TimelineItem>? _liveItems;
  List<TimelineItem>? _merged;
  bool _joined = false;

  /// Whether it goes on into the live window.
  bool get joined => _joined;

  List<TimelineItem> get _items {
    if (_own case final own?) return own;
    final seen = <ItemId>{};
    return _own = [
      for (final page in _pages)
        for (final item in page.items)
          if (seen.add(item.id)) item,
    ];
  }

  /// Its items, continued by those of the live window, [live], from the first
  /// one both hold.
  List<TimelineItem> over(List<TimelineItem> live) {
    final merged = _merged;
    if (merged != null && identical(live, _liveItems)) return merged;
    final at = {for (final (index, item) in live.indexed) item.id: index};
    final undo = _jump._live.turnActions?.state;
    final cut = undo?.staged == true ? undo?.revert?.anchor : null;
    final all = _items;
    // A staged undo ends the conversation there.
    final own = cut == null
        ? all
        : [
            for (final item in all)
              if (item.meta.anchor case final anchor?
                  when anchor.compareTo(cut) >= 0)
                ...const <TimelineItem>[]
              else
                item,
          ];
    final joint = own.indexWhere((item) => at.containsKey(item.id));
    _joined = joint >= 0 || own.length < all.length;
    _liveItems = live;
    return _merged = joint >= 0
        ? [...own.take(joint), ...live.skip(at[own[joint].id]!)]
        : own;
  }

  void _changed() {
    _own = null;
    _merged = null;
    // Whether it joined decides whether more is read, before the next build.
    if (_liveItems case final live?) over(live);
    _jump._notify();
  }

  Future<void> loadOlder() async {
    final from = _pages.first.older;
    final port = _jump.index;
    if (_before != null || _loadingOlder || from == null || port == null) {
      return;
    }
    _loadingOlder = true;
    _failedOlder = false;
    _jump._notify();
    try {
      final page = await port.more(from, older: true);
      if (_disposed) return;
      if (page.items.isEmpty) {
        _pages.first = (
          items: _pages.first.items,
          older: null,
          newer: _pages.first.newer,
        );
      } else {
        _pages.insert(0, page);
        // Joined, the newer pages are the live window's anyway.
        while (_count > maxItems && _pages.length > 2) {
          _pages.removeLast();
        }
      }
    } on SessionLiveException {
      _failedOlder = true;
    } finally {
      _loadingOlder = false;
      if (!_disposed) _changed();
    }
  }

  Future<void> loadNewer() async {
    final from = _pages.last.newer;
    final port = _jump.index;
    if (_joined || _loadingNewer || from == null || port == null) return;
    _loadingNewer = true;
    _failedNewer = false;
    _jump._notify();
    try {
      final page = await port.more(from, older: false);
      if (_disposed) return;
      if (page.items.isEmpty) {
        // Nothing follows, and yet it does not meet the live window: only the
        // way back is left.
        _pages.last = (
          items: _pages.last.items,
          older: _pages.last.older,
          newer: null,
        );
      } else {
        _pages.add(page);
        while (_count > maxItems && _pages.length > 2) {
          _pages.removeAt(0);
        }
      }
    } on SessionLiveException {
      _failedNewer = true;
    } finally {
      _loadingNewer = false;
      if (!_disposed) _changed();
    }
  }

  int get _count => _pages.fold(0, (sum, page) => sum + page.items.length);

  void _dispose() {
    if (_disposed) return;
    _disposed = true;
    scroll.dispose();
  }
}
