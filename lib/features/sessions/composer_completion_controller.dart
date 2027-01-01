import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../shared/sessions/composer_mentions.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../../shared/sessions/session_project_files.dart';
import 'composer_text_controller.dart';
import 'session_builtin_commands.dart';

/// One selectable item in the `@` mention picker (#292).
final class ComposerMentionSuggestion {
  const ComposerMentionSuggestion({
    required this.kind,
    required this.label,
    required this.target,
    this.description,
  });

  final MentionKind kind;
  final String label;
  final String target;
  final String? description;

  String get key => '${kind.name}:$target';
}

/// Shared composer completion and mention-tracking controller used by both live
/// sessions and New Chat drafts (#292).
///
/// Tracks selected `@` mentions by UTF-16 editor span, realigns them on every
/// edit, loads directory-scoped commands/skills/subagents from the active
/// [SessionComposerCatalog] behind [ComposerCapabilities], and runs bounded,
/// latest-query-wins project file search via [ProjectFiles.find].
class ComposerCompletionController extends ChangeNotifier
    implements ComposerFileMentions {
  ComposerCompletionController(
    this.text, {
    this.fileSearchDebounce = const Duration(milliseconds: 120),
    this.onMentionsChanged,
    bool Function()? held,
  }) : _held = held,
       _lastText = text.text {
    text.addListener(_textChanged);
    // A field painted by an earlier composer shows nothing this one did not
    // pick.
    _mentions = const [];
    if (text case final ComposerTextController field) field.fileMentions = this;
  }

  static const int maxFilesShown = 12;
  static const int maxAgentsShown = 8;
  static const int maxSkillsShown = 12;

  static final Set<String> _builtinNames = {
    for (final c in SessionBuiltinCommand.values) ...[c.name, ...c.aliases],
  };

  final TextEditingController text;
  final Duration fileSearchDebounce;
  final VoidCallback? onMentionsChanged;
  final bool Function()? _held;

  SessionComposerCatalog? _catalog;
  ProjectFiles? _projectFiles;
  String? _directory;
  String? _connectedVersion;
  bool _shellMode = false;

  String _lastText;
  List<MentionRef> _mentionsValue = const [];
  List<MentionRef> get _mentions => _mentionsValue;

  // The field paints exactly the mentions tracked here (#603).
  set _mentions(List<MentionRef> value) {
    _mentionsValue = value;
    if (text case final ComposerTextController field) field.mentions = value;
  }

  int _mentionSeq = 0;

  List<CatalogEntry> _serverCommands = const [];
  List<CatalogEntry> _skills = const [];
  List<CatalogEntry> _mentionAgents = const [];
  bool _commandsLoaded = false;
  bool _commandsFailed = false;
  bool _skillsLoaded = false;
  bool _agentsLoaded = false;
  int _catalogGeneration = 0;
  Future<void>? _commandsInFlight;
  Future<void>? _skillsInFlight;
  Future<void>? _agentsInFlight;

  ComposerMentionTrigger? _mentionTrigger;
  String? _closedMentionFor;
  int _activeMention = 0;
  List<String> _filePaths = const [];
  bool _searchingFiles = false;
  Timer? _fileDebounce;
  ProjectFileRead<List<FileEntry>>? _activeFileRead;
  int _fileQueryGeneration = 0;
  bool _disposed = false;

  List<MentionRef> get mentions => _mentions;
  List<CatalogEntry> get serverCommands => _serverCommands;
  bool get commandsLoaded => _commandsLoaded;
  bool get commandsFailed => _commandsFailed;
  ComposerMentionTrigger? get mentionTrigger => _mentionTrigger;
  int get activeMention => _activeMention;
  bool get searchingFiles => _searchingFiles;

  Map<String, Capability> get _capabilities =>
      _catalog?.composerCapabilities(connectedVersion: _connectedVersion) ??
      const {};

  bool get supportsCommands =>
      _capabilities[ComposerCapabilities.commands]?.isAvailable == true;
  bool get supportsSkills =>
      _capabilities[ComposerCapabilities.skills]?.isAvailable == true;
  bool get supportsMentionFiles =>
      (_projectFiles != null || (_catalog != null && _directory != null)) &&
      _capabilities[ComposerCapabilities.mentionFiles]?.isAvailable == true;
  bool get supportsMentionAgents =>
      _capabilities[ComposerCapabilities.mentionAgents]?.isAvailable == true;

  /// Updates the bound catalog, file reader, directory, version, or shell mode.
  void bind({
    SessionComposerCatalog? catalog,
    ProjectFiles? projectFiles,
    String? directory,
    String? connectedVersion,
    bool shellMode = false,
    bool notify = true,
  }) {
    if (_disposed) return;
    final previousDirectory = _directory;
    final dirChanged =
        directory != _directory ||
        !identical(catalog, _catalog) ||
        connectedVersion != _connectedVersion;
    final switchedRealDirectory =
        previousDirectory != null &&
        directory != null &&
        previousDirectory != directory;
    final shellChanged = shellMode != _shellMode;
    _catalog = catalog;
    _projectFiles = projectFiles;
    _directory = directory;
    _connectedVersion = connectedVersion;
    _shellMode = shellMode;

    if (dirChanged) {
      _catalogGeneration++;
      _fileQueryGeneration++;
      _fileDebounce?.cancel();
      _fileDebounce = null;
      _activeFileRead?.cancel();
      _activeFileRead = null;
      _commandsInFlight = null;
      _skillsInFlight = null;
      _agentsInFlight = null;
      _serverCommands = const [];
      _skills = const [];
      _mentionAgents = const [];
      _commandsLoaded = false;
      _commandsFailed = false;
      _skillsLoaded = false;
      _agentsLoaded = false;
      _filePaths = const [];
      _searchingFiles = false;
      _mentionTrigger = null;
      _closedMentionFor = null;
      _activeMention = 0;
      if (switchedRealDirectory) {
        _mentions = const [];
      }
      _lastText = text.text;
    }
    if (shellChanged && _shellMode) {
      _mentionTrigger = null;
      _fileDebounce?.cancel();
      _fileDebounce = null;
      _activeFileRead?.cancel();
      _activeFileRead = null;
      _searchingFiles = false;
    }
    if (dirChanged || shellChanged) {
      _refreshTrigger(notify: notify);
      if (notify) notifyListeners();
    }
  }

  /// Replaces tracked mentions when restoring a saved draft or take-back entry.
  void replaceMentions(List<MentionRef> restored, {bool notify = true}) {
    if (_disposed) return;
    final valid = realignComposerMentions(text.text, text.text, restored);
    _lastText = text.text;
    if (_mentionsEqual(_mentions, valid)) return;
    _mentions = valid;
    if (notify) notifyListeners();
  }

  /// Merges [restored] mentions into the current validated mentions without
  /// overwriting pre-existing non-overlapping spans.
  void mergeMentions(List<MentionRef> restored, {bool notify = true}) {
    if (_disposed || restored.isEmpty) return;
    final current = realignComposerMentions(text.text, text.text, _mentions);
    final incoming = realignComposerMentions(text.text, text.text, restored);
    final merged = <MentionRef>[...current];
    for (final ref in incoming) {
      final overlaps = merged.any(
        (m) =>
            m.start != null &&
            m.end != null &&
            ref.start != null &&
            ref.end != null &&
            m.start! < ref.end! &&
            m.end! > ref.start!,
      );
      if (!overlaps) merged.add(ref);
    }
    merged.sort((a, b) => (a.start ?? 0).compareTo(b.start ?? 0));
    _lastText = text.text;
    if (_mentionsEqual(_mentions, merged)) return;
    _mentions = List<MentionRef>.unmodifiable(merged);
    if (notify) notifyListeners();
  }

  /// Clears tracked mentions (for example after sending a prompt).
  void clearMentions() {
    if (_disposed) return;
    _lastText = text.text;
    if (_mentions.isEmpty) return;
    _mentions = const [];
    onMentionsChanged?.call();
    notifyListeners();
  }

  /// Classifies [input] as a verified harness slash command.
  ///
  /// Builtins always win (returning null here). If the catalog failed to load
  /// and [input] looks like a non-builtin `/name`, callers should check
  /// [isAmbiguousSlashCommand] to preserve the input and surface an error.
  ParsedServerSlashCommand? parseServerCommand(String input) {
    if (!supportsCommands || !_commandsLoaded) return null;
    return parseServerSlashCommand(
      input,
      builtinNames: _builtinNames,
      serverCommandNames: {for (final c in _serverCommands) c.id},
    );
  }

  /// True when [input] starts with a non-builtin `/name` while the server
  /// command catalog has not loaded (still pending or failed), so the app must
  /// not silently send it as plain text.
  bool isAmbiguousSlashCommand(String input) {
    if (!supportsCommands || _commandsLoaded) return false;
    final match = RegExp(r'^\s*/(\S+)').firstMatch(input);
    if (match == null) return false;
    return !_builtinNames.contains(match.group(1)!.toLowerCase());
  }

  /// Ensures the server command catalog has been read for the active directory.
  /// Set [retryOnFailure] to retry after a transient failure.
  Future<void> ensureCommandsLoaded({bool retryOnFailure = false}) =>
      _ensureCommandsLoaded(retryOnFailure: retryOnFailure);

  /// Inserts `/<command.id> ` into the composer field and places the caret at
  /// the end so the user can type optional arguments or send immediately.
  void insertServerCommand(CatalogEntry command) {
    final inserted = '/${command.id} ';
    _mentions = const [];
    _lastText = inserted;
    text.value = TextEditingValue(
      text: inserted,
      selection: TextSelection.collapsed(offset: inserted.length),
    );
    onMentionsChanged?.call();
    notifyListeners();
  }

  /// Filtered `@` mention suggestions for the active trigger.
  List<ComposerMentionSuggestion> get mentionSuggestions {
    final trigger = _mentionTrigger;
    if (trigger == null) return const [];
    final q = trigger.query.toLowerCase();
    final out = <ComposerMentionSuggestion>[];

    if (supportsMentionFiles) {
      for (final path in _filePaths.take(maxFilesShown)) {
        out.add(
          ComposerMentionSuggestion(
            kind: MentionKind.file,
            label: path,
            target: path,
          ),
        );
      }
    }
    if (supportsMentionAgents) {
      var count = 0;
      for (final agent in _mentionAgents) {
        final match =
            q.isEmpty ||
            agent.id.toLowerCase().contains(q) ||
            agent.label.toLowerCase().contains(q) ||
            (agent.description?.toLowerCase().contains(q) ?? false);
        if (!match) continue;
        out.add(
          ComposerMentionSuggestion(
            kind: MentionKind.agent,
            label: agent.id,
            target: agent.id,
            description: agent.description,
          ),
        );
        if (++count >= maxAgentsShown) break;
      }
    }
    if (supportsSkills) {
      var count = 0;
      for (final skill in _skills) {
        final match =
            q.isEmpty ||
            skill.label.toLowerCase().contains(q) ||
            skill.id.toLowerCase().contains(q) ||
            (skill.description?.toLowerCase().contains(q) ?? false);
        if (!match) continue;
        out.add(
          ComposerMentionSuggestion(
            kind: MentionKind.skill,
            label: skill.label,
            target: skill.id,
            description: skill.description,
          ),
        );
        if (++count >= maxSkillsShown) break;
      }
    }
    return List.unmodifiable(out);
  }

  /// Inserts [suggestion] in place of the active `@<query>` trigger and
  /// records its structured [MentionRef].
  void selectMention(ComposerMentionSuggestion suggestion) {
    final trigger = _mentionTrigger;
    if (trigger == null) return;
    final ref = MentionRef(
      id: 'm_${++_mentionSeq}',
      kind: OpenValue.known(suggestion.kind),
      label: suggestion.label,
      target: suggestion.target,
    );
    var replaceEnd = trigger.end;
    final composing = text.value.composing;
    if (composing.isValid &&
        !composing.isCollapsed &&
        composing.start <= trigger.end &&
        composing.end > trigger.end) {
      final limit = min(composing.end, text.text.length);
      while (replaceEnd < limit &&
          !RegExp(r'\s').hasMatch(text.text[replaceEnd])) {
        replaceEnd++;
      }
    }
    final result = insertComposerMention(
      text: text.text,
      triggerStart: trigger.start,
      triggerEnd: replaceEnd,
      mention: ref,
      existing: _mentions,
    );
    _place(result.text, result.caretOffset, result.mentions);
  }

  void _place(String next, int caret, List<MentionRef> mentions) {
    _mentions = mentions;
    _lastText = next;
    _mentionTrigger = null;
    _closedMentionFor = null;
    _activeMention = 0;
    text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: caret),
    );
    onMentionsChanged?.call();
    notifyListeners();
  }

  @override
  bool get takesFiles => !_disposed && !_shellMode && supportsMentionFiles;

  @override
  bool get held => _held?.call() ?? false;

  /// Adds the project file at [path] at the caret, as picking it from the `@`
  /// list does, apart from the words around it.
  @override
  bool mentionFile(String path) {
    if (!takesFiles || held) return false;
    final current = text.text;
    final selection = text.selection;
    var at = selection.isValid ? selection.end : current.length;
    for (final ref in _mentions) {
      if (ref.start! < at && at < ref.end!) at = ref.end!;
    }
    final space = RegExp(r'\s');
    final lead = at > 0 && !space.hasMatch(current[at - 1]) ? ' ' : '';
    final trail = at < current.length && space.hasMatch(current[at]) ? '' : ' ';
    final inserted = '$lead@$path$trail';
    final start = at + lead.length;
    _place(
      current.replaceRange(at, at, inserted),
      at + inserted.length,
      List.unmodifiable([
        for (final ref in _mentions)
          if (ref.end! <= at) ref,
        MentionRef(
          id: 'm_${++_mentionSeq}',
          kind: const OpenValue.known(MentionKind.file),
          label: path,
          target: path,
          start: start,
          end: start + path.length + 1,
        ),
        for (final ref in _mentions)
          if (ref.start! >= at)
            ref.withRange(
              ref.start! + inserted.length,
              ref.end! + inserted.length,
            ),
      ]),
    );
    return true;
  }

  /// Closes the `@` mention picker until the text changes.
  void closeMentionPicker() {
    if (_mentionTrigger == null) return;
    _closedMentionFor = text.text;
    _mentionTrigger = null;
    notifyListeners();
  }

  /// Handles keyboard navigation (Up/Down/Enter/Tab/Escape) while the `@`
  /// mention picker is [shown].
  KeyEventResult handleMentionKey(KeyEvent event, {required bool shown}) {
    final items = mentionSuggestions;
    final keyboard = HardwareKeyboard.instance;
    if (!shown ||
        items.isEmpty ||
        event is KeyUpEvent ||
        !text.value.composing.isCollapsed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      _activeMention =
          (min(_activeMention, items.length - 1) + step) % items.length;
      notifyListeners();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      selectMention(items[min(_activeMention, items.length - 1)]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      closeMentionPicker();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _textChanged() {
    if (_disposed) return;
    final current = text.text;
    if (current != _lastText) {
      final realigned = realignComposerMentions(_lastText, current, _mentions);
      _lastText = current;
      if (!_mentionsEqual(_mentions, realigned)) {
        _mentions = realigned;
        onMentionsChanged?.call();
      }
      if (_closedMentionFor != null && _closedMentionFor != current) {
        _closedMentionFor = null;
      }
    }
    _refreshTrigger();
  }

  void _refreshTrigger({bool notify = true}) {
    final value = text.value;
    final sel = value.selection;
    final trigger = detectComposerTrigger(
      value.text,
      caretOffset: sel.isValid ? sel.extentOffset : value.text.length,
      hasSelection: sel.isValid && !sel.isCollapsed,
      shellMode: _shellMode,
    );

    if (trigger is ComposerSlashTrigger && supportsCommands) {
      unawaited(_ensureCommandsLoaded(retryOnFailure: true));
    }

    final rawMention =
        _closedMentionFor == null && trigger is ComposerMentionTrigger
        ? trigger
        : null;
    final nextMention =
        rawMention != null &&
            _mentions.any(
              (m) => m.start == rawMention.start && m.end == rawMention.end,
            )
        ? null
        : rawMention;
    final sameTrigger =
        _mentionTrigger?.start == nextMention?.start &&
        _mentionTrigger?.end == nextMention?.end &&
        _mentionTrigger?.query == nextMention?.query;
    if (sameTrigger) return;

    _mentionTrigger = nextMention;
    _activeMention = 0;
    if (nextMention != null) {
      if (supportsSkills) unawaited(_ensureSkillsLoaded());
      if (supportsMentionAgents) unawaited(_ensureAgentsLoaded());
      if (supportsMentionFiles) {
        _scheduleFileSearch(nextMention.query);
      }
    } else {
      _fileDebounce?.cancel();
      _fileDebounce = null;
      _activeFileRead?.cancel();
      _activeFileRead = null;
      _fileQueryGeneration++;
      _searchingFiles = false;
    }
    if (notify) notifyListeners();
  }

  Future<void> _ensureCommandsLoaded({bool retryOnFailure = false}) {
    if (_commandsLoaded) return Future.value();
    if (_commandsFailed && !retryOnFailure) return Future.value();
    if (_commandsInFlight case final existing?) return existing;
    final catalog = _catalog;
    final dir = _directory;
    if (catalog == null || dir == null || !supportsCommands) {
      return Future.value();
    }
    _commandsFailed = false;
    final gen = _catalogGeneration;
    return _commandsInFlight = () async {
      try {
        final raw = await catalog.readCommands(dir);
        if (_disposed || gen != _catalogGeneration) return;
        _serverCommands = List.unmodifiable([
          for (final entry in raw)
            if (!_builtinNames.contains(entry.id.toLowerCase())) entry,
        ]);
        _commandsLoaded = true;
        _commandsFailed = false;
      } on Object {
        if (_disposed || gen != _catalogGeneration) return;
        _commandsFailed = true;
      } finally {
        if (gen == _catalogGeneration) {
          _commandsInFlight = null;
          if (!_disposed) notifyListeners();
        }
      }
    }();
  }

  Future<void> _ensureSkillsLoaded() {
    if (_skillsLoaded) return Future.value();
    if (_skillsInFlight case final existing?) return existing;
    final catalog = _catalog;
    final dir = _directory;
    if (catalog == null || dir == null || !supportsSkills) {
      return Future.value();
    }
    final gen = _catalogGeneration;
    return _skillsInFlight = () async {
      try {
        final raw = await catalog.readSkills(dir);
        if (_disposed || gen != _catalogGeneration) return;
        _skills = List.unmodifiable(raw);
        _skillsLoaded = true;
      } on Object {
        // Leave skills unavailable on read failure; never crash the picker.
      } finally {
        if (gen == _catalogGeneration) {
          _skillsInFlight = null;
          if (!_disposed) notifyListeners();
        }
      }
    }();
  }

  Future<void> _ensureAgentsLoaded() {
    if (_agentsLoaded) return Future.value();
    if (_agentsInFlight case final existing?) return existing;
    final catalog = _catalog;
    final dir = _directory;
    if (catalog == null || dir == null || !supportsMentionAgents) {
      return Future.value();
    }
    final gen = _catalogGeneration;
    return _agentsInFlight = () async {
      try {
        final raw = await catalog.readMentionAgents(dir);
        if (_disposed || gen != _catalogGeneration) return;
        _mentionAgents = List.unmodifiable(raw);
        _agentsLoaded = true;
      } on Object {
        // Leave agents unavailable on read failure.
      } finally {
        if (gen == _catalogGeneration) {
          _agentsInFlight = null;
          if (!_disposed) notifyListeners();
        }
      }
    }();
  }

  void _scheduleFileSearch(String query) {
    _fileDebounce?.cancel();
    _activeFileRead?.cancel();
    _activeFileRead = null;
    final files = _projectFiles;
    final catalog = _catalog;
    final directory = _directory;
    if (!supportsMentionFiles ||
        (files == null && (catalog == null || directory == null))) {
      return;
    }
    final gen = ++_fileQueryGeneration;
    _filePaths = const [];
    _searchingFiles = true;
    _fileDebounce = Timer(fileSearchDebounce, () {
      _fileDebounce = null;
      unawaited(
        _runFileSearch(
          query,
          gen,
          files: files,
          catalog: catalog,
          directory: directory,
        ),
      );
    });
  }

  Future<void> _runFileSearch(
    String query,
    int gen, {
    ProjectFiles? files,
    SessionComposerCatalog? catalog,
    String? directory,
  }) async {
    try {
      final List<String> results;
      if (files != null) {
        final read = _activeFileRead = query.isEmpty
            ? files.list()
            : files.find(query);
        final entries = await read.result;
        if (identical(_activeFileRead, read)) _activeFileRead = null;
        results = [
          for (final entry in entries.take(maxFilesShown)) entry.ref.path,
        ];
      } else {
        results = await catalog!.findFiles(
          directory!,
          query,
          limit: maxFilesShown,
        );
      }
      if (_disposed || gen != _fileQueryGeneration) return;
      _filePaths = List.unmodifiable(results);
    } on Object {
      if (_disposed || gen != _fileQueryGeneration) return;
      _filePaths = const [];
    } finally {
      if (!_disposed && gen == _fileQueryGeneration) {
        _searchingFiles = false;
        notifyListeners();
      }
    }
  }

  static bool _mentionsEqual(List<MentionRef> a, List<MentionRef> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _fileDebounce?.cancel();
    _activeFileRead?.cancel();
    text.removeListener(_textChanged);
    if (text case final ComposerTextController field
        when identical(field.fileMentions, this)) {
      field.fileMentions = null;
    }
    super.dispose();
  }
}
