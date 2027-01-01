import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextEditingController, TextRange;

import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/rendering/markdown_image_source.dart';
import '../../shared/sessions/session_project_files.dart';
import '../sessions/composer_text_controller.dart';
import 'project_file_media.dart';
import 'project_file_text.dart';
import 'project_files_controller.dart';

/// Why an open file tab is currently read-only (#290, ADR-067).
enum ProjectFileReadOnlyReason {
  none,
  writesDisabled,
  unsupported,
  tooLarge,
  truncated,
  binary,
  unknownEncoding,
}

/// Mutable state of one open file tab in [ProjectFileEditorController].
final class ProjectFileTab {
  ProjectFileTab({
    required this.path,
    this.media,
    this.loading = true,
    this.initialLine,
    this.initialColumn,
  });

  final String path;

  /// What its name says it shows as (#690); null for text and the rest.
  final ProjectFileMediaKind? media;

  /// The picture shown, only while this tab is the active one.
  MarkdownImageData? picture;
  MarkdownImageFailure? pictureFailure;

  bool loading;

  /// A tab brought back (#786), read when it is first shown.
  bool unread = false;
  ProjectFileText? text;
  ProjectFileFailure? readFailure;

  Uint8List? baselineBytes;
  bool hasBom = false;
  ProjectFileLineEnding lineEnding = ProjectFileLineEnding.lf;
  String savedText = '';
  String draftText = '';
  int editRevision = 0;

  bool saving = false;
  ProjectFileWriteFailure? saveFailure;
  bool lastSaveReconciled = false;

  int? initialLine;
  int? initialColumn;

  /// The open file whose link opened this one, where Back returns (#786).
  String? openedFrom;

  /// The file had nothing to format when it was read: it stays in its source
  /// while it is written (#689).
  bool openedBlank = false;

  int? _cachedDraftByteLength;

  void invalidateDraftByteLength() => _cachedDraftByteLength = null;

  /// A picture whose bytes were let go of while another tab was shown.
  bool get _needsPicture =>
      media == ProjectFileMediaKind.image &&
      !loading &&
      picture == null &&
      pictureFailure == null &&
      readFailure == null &&
      text == null;

  bool get hasLoadedText => !loading && readFailure == null && text != null;
  bool get isDirty => hasLoadedText && draftText != savedText;

  Uint8List encodeDraftBytes() =>
      encodeProjectFileBytes(draftText, lineEnding: lineEnding, hasBom: hasBom);

  int get draftByteLength =>
      _cachedDraftByteLength ??= encodeDraftBytes().length;

  bool get draftExceedsLimit =>
      draftByteLength > ProjectFileText.maxEditableBytes;

  ProjectFileReadOnlyReason readOnlyReason({
    required bool writerAvailable,
    required bool writesEnabled,
  }) {
    final loaded = text;
    if (loaded == null) return ProjectFileReadOnlyReason.none;
    switch (loaded.kind) {
      case ProjectFileTextKind.binary:
        return ProjectFileReadOnlyReason.binary;
      case ProjectFileTextKind.unknownEncoding:
        return ProjectFileReadOnlyReason.unknownEncoding;
      case ProjectFileTextKind.empty:
      case ProjectFileTextKind.text:
        break;
    }
    if (loaded.originalByteLength > ProjectFileText.maxEditableBytes) {
      return ProjectFileReadOnlyReason.tooLarge;
    }
    if (!writerAvailable) return ProjectFileReadOnlyReason.unsupported;
    if (!writesEnabled) return ProjectFileReadOnlyReason.writesDisabled;
    return ProjectFileReadOnlyReason.none;
  }

  bool isEditable({
    required bool writerAvailable,
    required bool writesEnabled,
  }) =>
      hasLoadedText &&
      readOnlyReason(
            writerAvailable: writerAvailable,
            writesEnabled: writesEnabled,
          ) ==
          ProjectFileReadOnlyReason.none;

  bool canSave({required bool writerAvailable, required bool writesEnabled}) =>
      isEditable(
        writerAvailable: writerAvailable,
        writesEnabled: writesEnabled,
      ) &&
      isDirty &&
      !saving &&
      !draftExceedsLimit;
}

/// Manages open file tabs, dirty drafts, serialized guarded saves, and optional
/// 30-second debounced autosave (#290, ADR-067).
class ProjectFileEditorController extends ChangeNotifier {
  ProjectFileEditorController({
    required this.files,
    ProjectFileWriter? writer,
    bool writesEnabled = false,
    bool autosave = false,
    this.playsAudio = false,
    this.videos = const {},
    this.autosaveDelay = const Duration(seconds: 30),
  }) : _writer = writer,
       _writesEnabled = writesEnabled,
       _autosave = autosave;

  final ProjectFiles files;
  final Duration autosaveDelay;

  /// Whether this platform plays audio; without it one is a binary file.
  final bool playsAudio;

  /// The videos the app or the device's own player plays, by extension.
  final Set<String> videos;
  late final bool windows = !files.root.startsWith('/');

  ProjectFileWriter? _writer;
  bool _writesEnabled;
  bool _autosave;
  bool _stale = false;
  bool _disposed = false;

  final _tabs = <ProjectFileTab>[];
  String? _activePath;

  final _reads = <String, ProjectFileRead<ProjectFileBytes>>{};
  final _writeOps = <String, ProjectFileWriteOperation>{};
  final _inFlightSaves = <String, Future<bool>>{};
  final _inFlightWireSaves = <String, Future<bool>>{};
  final _autosaveTimers = <String, Timer>{};

  bool get writerAvailable => _writer != null && !_stale;
  bool get writesEnabled => _writesEnabled;
  bool get autosave => _autosave;
  bool get stale => _stale;

  List<ProjectFileTab> get tabs => List.unmodifiable(_tabs);
  String? get activePath => _activePath;
  ProjectFileTab? get activeTab =>
      _activePath == null ? null : tabOf(_activePath!);

  bool get hasDirtyTabs => _tabs.any((tab) => tab.isDirty);
  bool get hasSavingTabs => _tabs.any((tab) => tab.saving);

  ProjectFileTab? tabOf(String path) {
    final key = _canonical(path);
    for (final tab in _tabs) {
      if (_canonical(tab.path) == key) return tab;
    }
    return null;
  }

  /// Updates live Settings/writer availability without discarding user drafts.
  void updateConfig({
    ProjectFileWriter? writer,
    required bool writesEnabled,
    required bool autosave,
  }) {
    if (_disposed) return;
    final changed =
        !identical(_writer, writer) ||
        _writesEnabled != writesEnabled ||
        _autosave != autosave;
    _writer = writer;
    _writesEnabled = writesEnabled;
    _autosave = autosave;
    if (!autosave || !writesEnabled || _writer == null || _stale) {
      _cancelAllAutosaveTimers();
    } else {
      for (final tab in _tabs) {
        if (tab.canSave(
          writerAvailable: writerAvailable,
          writesEnabled: _writesEnabled,
        )) {
          _armAutosave(tab);
        }
      }
    }
    if (changed) _notify();
  }

  /// Opens [path] in a tab (focusing the existing tab if already open without
  /// overwriting unsaved edits).
  void open(String path, {int? line, int? column, String? from}) {
    if (_disposed) return;
    final existing = tabOf(path);
    if (existing != null) {
      _show(existing.path);
      existing.openedFrom = from;
      if (line != null) {
        existing.initialLine = line;
        existing.initialColumn = column;
      }
      _notify();
      return;
    }
    final tab = _newTab(path, line: line, column: column)..openedFrom = from;
    _tabs.add(tab);
    _show(tab.path);
    _loadTab(tab);
  }

  ProjectFileTab _newTab(String path, {int? line, int? column}) =>
      ProjectFileTab(
        path: path,
        media: projectFileMediaKind(
          projectFileName(path, windows: windows),
          audio: playsAudio,
          videos: videos,
        ),
        loading: true,
        initialLine: line,
        initialColumn: column,
      );

  /// Brings back the tabs Files was left with (#786); only the [active] one
  /// is read now.
  void restore(List<String> paths, {String? active}) {
    for (final path in paths) {
      if (tabOf(path) == null) _tabs.add(_newTab(path)..unread = true);
    }
    if (active != null && tabOf(active) != null) _show(active);
  }

  /// Moves to the tab at [path]. Only the active one keeps the bytes of its
  /// picture, so open pictures do not pile up in memory.
  void _show(String? path) {
    _activePath = path;
    for (final tab in _tabs) {
      if (tab.path != path) tab.picture = null;
    }
    final active = activeTab;
    if (active != null && (active.unread || active._needsPicture)) {
      _loadTab(active);
    }
  }

  /// Lets [path] show formatted again after a link to a line, or its blank
  /// start, kept it in its source (#689).
  void leaveSource(String path) {
    final tab = tabOf(path);
    if (_disposed || tab == null) return;
    tab
      ..initialLine = null
      ..initialColumn = null
      ..openedBlank = false;
    _notify();
  }

  /// Shows no file, for the tree that takes its place on a compact window;
  /// every tab stays open.
  void showTree() {
    if (_disposed || _activePath == null) return;
    _show(null);
    _notify();
  }

  /// Activates an already-open tab.
  void activate(String path) {
    if (_disposed) return;
    final existing = tabOf(path);
    if (existing == null || _activePath == existing.path) return;
    _show(existing.path);
    _notify();
  }

  /// Explicitly reloads [path] from the server, clearing any local draft on
  /// success. Callers must confirm before discarding a dirty draft.
  void reload(String path) {
    if (_disposed) return;
    final tab = tabOf(path);
    if (tab == null || tab.saving) return;
    _cancelAutosave(tab.path);
    _loadTab(tab);
  }

  void _loadTab(ProjectFileTab tab) {
    final key = _canonical(tab.path);
    _reads.remove(key)?.cancel();
    tab.unread = false;
    // Audio is read when it is played.
    if (tab.media == ProjectFileMediaKind.audio ||
        tab.media == ProjectFileMediaKind.video) {
      tab.loading = false;
      _notify();
      return;
    }
    final picture = tab.media == ProjectFileMediaKind.image;
    final read = files.read(
      tab.path,
      maxBytes: picture ? maxMarkdownImageBytes : ProjectFileText.maxBytes,
    );
    _reads[key] = read;
    tab
      ..loading = true
      ..picture = null
      ..pictureFailure = null
      ..readFailure = null
      ..saveFailure = null;
    _notify();
    unawaited(
      read.result.then(
        (bytes) {
          if (!identical(_reads[key], read) || _disposed) return;
          _reads.remove(key);
          if (picture && _takePicture(tab, bytes.bytes)) {
            _notify();
            return;
          }
          final decoded = ProjectFileText.decode(
            projectFileName(tab.path, windows: windows),
            bytes.bytes,
          );
          tab
            ..loading = false
            ..readFailure = null
            ..text = decoded
            ..openedBlank = decoded.editableText.trim().isEmpty
            ..baselineBytes = decoded.rawBytes
            ..hasBom = decoded.hasBom
            ..lineEnding = decoded.lineEnding
            ..savedText = decoded.editableText
            ..draftText = decoded.editableText
            ..invalidateDraftByteLength()
            ..editRevision = 0
            ..saveFailure = null;
          _notify();
        },
        onError: (Object error) {
          if (!identical(_reads[key], read) || _disposed) return;
          _reads.remove(key);
          final failure = error is ProjectFileException
              ? error.failure
              : ProjectFileFailure.unavailable;
          tab.loading = false;
          if (picture && failure == ProjectFileFailure.tooLarge) {
            tab.pictureFailure = MarkdownImageFailure.tooLarge;
          } else {
            tab.readFailure = failure;
          }
          _notify();
        },
      ),
    );
  }

  /// Shows [bytes] as the picture their name says, or says why not. False
  /// when they are none, such as a Git LFS pointer: those read as any other
  /// file, within its own limit.
  bool _takePicture(ProjectFileTab tab, Uint8List bytes) {
    if (markdownImageMime(bytes) == null) {
      if (bytes.length <= ProjectFileText.maxBytes) return false;
      tab.readFailure = ProjectFileFailure.tooLarge;
    } else {
      try {
        final picture = validateMarkdownImageBytes(bytes);
        if (_activePath == tab.path) tab.picture = picture;
      } on MarkdownImageException catch (error) {
        tab.pictureFailure = error.failure;
      }
    }
    tab
      ..loading = false
      ..text = null;
    return true;
  }

  /// Applies a local editor text update to [path], marking it dirty and
  /// re-arming its 30-second autosave debounce timer when enabled.
  void updateDraft(String path, String nextText) {
    if (_disposed) return;
    final tab = tabOf(path);
    if (tab == null || !tab.hasLoadedText) return;
    if (tab.draftText == nextText) return;
    tab
      ..draftText = nextText
      ..invalidateDraftByteLength()
      ..editRevision += 1
      ..saveFailure = null
      ..lastSaveReconciled = false;
    if (_autosave &&
        tab.canSave(
          writerAvailable: writerAvailable,
          writesEnabled: _writesEnabled,
        )) {
      _armAutosave(tab);
    } else {
      _cancelAutosave(tab.path);
    }
    _notify();
  }

  /// Saves [path] through the bound [ProjectFileWriter]. Serializes saves per
  /// tab; returns true when the target revision settled cleanly.
  Future<bool> save(String path, {bool forceOverwrite = false}) async {
    if (_disposed) return false;
    final tab = tabOf(path);
    if (tab == null) return false;
    final key = _canonical(tab.path);
    if (tab.saving || _inFlightSaves.containsKey(key)) return false;
    final writer = _writer;
    if (writer == null ||
        _stale ||
        !_writesEnabled ||
        !tab.isEditable(
          writerAvailable: writerAvailable,
          writesEnabled: _writesEnabled,
        ) ||
        !tab.isDirty ||
        tab.draftExceedsLimit) {
      return false;
    }

    _cancelAutosave(tab.path);
    final revision = tab.editRevision;
    final textSnapshot = tab.draftText;
    final bytes = tab.encodeDraftBytes();
    final baseline = tab.baselineBytes;
    if (bytes.length > ProjectFileText.maxEditableBytes) {
      tab.saveFailure = ProjectFileWriteFailure.tooLarge;
      _notify();
      return false;
    }

    tab
      ..saving = true
      ..saveFailure = null
      ..lastSaveReconciled = false;
    _notify();

    final wireCompleter = Completer<bool>();
    _inFlightWireSaves[key] = wireCompleter.future;

    final future = () async {
      final op = writer.write(
        tab.path,
        bytes: bytes,
        expectedBaseline: baseline,
        forceOverwrite: forceOverwrite,
      );
      _writeOps[key] = op;
      try {
        final receipt = await op.result;
        tab
          ..saving = false
          ..baselineBytes = receipt.bytes
          ..savedText = textSnapshot
          ..saveFailure = null
          ..lastSaveReconciled = receipt.reconciled;
        if (!wireCompleter.isCompleted) wireCompleter.complete(true);
        if (_disposed) return !tab.isDirty;
        // If the user kept typing while this save was in flight, keep dirty,
        // re-arm autosave for the newer edits, and report false so callers
        // never close a tab whose newest draft has not been saved yet.
        final clean = tab.editRevision == revision && !tab.isDirty;
        if (!clean &&
            _autosave &&
            tab.canSave(
              writerAvailable: writerAvailable,
              writesEnabled: _writesEnabled,
            )) {
          _armAutosave(tab);
        }
        _notify();
        return clean;
      } on ProjectFileWriteException catch (error) {
        if (!wireCompleter.isCompleted) wireCompleter.complete(false);
        if (_disposed) return false;
        tab
          ..saving = false
          ..saveFailure = error.failure
          ..lastSaveReconciled = false;
        _notify();
        return false;
      } on Object {
        if (!wireCompleter.isCompleted) wireCompleter.complete(false);
        if (_disposed) return false;
        tab
          ..saving = false
          ..saveFailure = ProjectFileWriteFailure.unavailable
          ..lastSaveReconciled = false;
        _notify();
        return false;
      } finally {
        if (identical(_writeOps[key], op)) _writeOps.remove(key);
        unawaited(_inFlightSaves.remove(key));
        unawaited(_inFlightWireSaves.remove(key));
      }
    }();
    _inFlightSaves[key] = future;
    return future;
  }

  /// Waits for any in-flight save of [path] and saves remaining dirty changes
  /// (including edits typed mid-save) if writable; returns true only when the
  /// tab is clean.
  Future<bool> flushTab(String path) async {
    final tab = tabOf(path);
    if (tab == null) return true;
    final key = _canonical(tab.path);
    for (var attempt = 0; attempt < 6; attempt++) {
      final pendingWire = _inFlightWireSaves[key];
      if (pendingWire != null) {
        final wireOk = await pendingWire;
        if (!wireOk) return false;
      }
      if (_disposed) return !tab.isDirty;
      if (!tab.isDirty) return true;
      if (!tab.canSave(
        writerAvailable: writerAvailable,
        writesEnabled: _writesEnabled,
      )) {
        return false;
      }
      await save(tab.path);
      if (tab.saveFailure != null) return false;
    }
    return !tab.isDirty;
  }

  /// Flushes every eligible dirty tab concurrently (used on app pause / dialog
  /// close when autosave is ON). Returns true only if every dirty tab settled
  /// cleanly.
  Future<bool> flushAll() async {
    final targets = [
      for (final tab in [..._tabs])
        if (tab.isDirty || tab.saving) tab.path,
    ];
    if (targets.isEmpty) return true;
    final results = await Future.wait([
      for (final path in targets) flushTab(path),
    ]);
    return results.every((ok) => ok);
  }

  /// Starts fire-and-forget autosave writes for every dirty tab right before
  /// [dispose], including chaining a follow-up write when edits arrived during
  /// an already-in-flight save.
  void flushForDispose() {
    if (_disposed || !_autosave || !_writesEnabled || _stale) return;
    final writer = _writer;
    if (writer == null) return;
    for (final tab in [..._tabs]) {
      if (!tab.isDirty) continue;
      if (!tab.isEditable(
            writerAvailable: true,
            writesEnabled: _writesEnabled,
          ) ||
          tab.draftExceedsLimit) {
        continue;
      }
      final key = _canonical(tab.path);
      final path = tab.path;
      final latestText = tab.draftText;
      final bytes = tab.encodeDraftBytes();
      final baseline = tab.baselineBytes;
      final pendingWire = _inFlightWireSaves[key];
      if (pendingWire == null) {
        unawaited(
          writer
              .write(path, bytes: bytes, expectedBaseline: baseline)
              .result
              .then<void>((_) {}, onError: (_, _) {}),
        );
      } else {
        unawaited(
          pendingWire.then((wireOk) {
            if (!wireOk || tab.savedText == latestText) return;
            unawaited(
              writer
                  .write(
                    path,
                    bytes: bytes,
                    expectedBaseline: tab.baselineBytes,
                  )
                  .result
                  .then<void>((_) {}, onError: (_, _) {}),
            );
          }, onError: (_, _) {}),
        );
      }
    }
  }

  /// Removes [path] immediately without prompting (after confirmation, flush,
  /// or when clean). The next tab is shown in its place, or none when it goes
  /// [toTree]; going [back] shows the file whose link opened it, if still
  /// open, or none.
  void closeTabImmediate(
    String path, {
    bool toTree = false,
    bool back = false,
  }) {
    if (_disposed) return;
    final key = _canonical(path);
    final index = _tabs.indexWhere((tab) => _canonical(tab.path) == key);
    if (index < 0) return;
    final removed = _tabs.removeAt(index);
    _reads.remove(key)?.cancel();
    _cancelAutosave(removed.path);
    if (_activePath == removed.path) {
      if (removed.openedFrom case final from? when back) {
        _show(tabOf(from)?.path);
      } else if (_tabs.isEmpty || toTree || back) {
        _show(null);
      } else {
        final nextIndex = index >= _tabs.length ? _tabs.length - 1 : index;
        _show(_tabs[nextIndex].path);
      }
    }
    _notify();
  }

  /// Marks the owning session/project stale, stopping pending reads and
  /// autosave timers while keeping existing buffers visible.
  void markStale() {
    if (_disposed || _stale) return;
    _stale = true;
    halt();
    _notify();
  }

  void _armAutosave(ProjectFileTab tab) {
    final key = _canonical(tab.path);
    _autosaveTimers.remove(key)?.cancel();
    _autosaveTimers[key] = Timer(autosaveDelay, () {
      _autosaveTimers.remove(key);
      if (_disposed || !_autosave || !_writesEnabled || _stale) return;
      if (tab.canSave(
        writerAvailable: writerAvailable,
        writesEnabled: _writesEnabled,
      )) {
        unawaited(save(tab.path));
      }
    });
  }

  void _cancelAutosave(String path) {
    _autosaveTimers.remove(_canonical(path))?.cancel();
  }

  void _cancelAllAutosaveTimers() {
    for (final timer in _autosaveTimers.values) {
      timer.cancel();
    }
    _autosaveTimers.clear();
  }

  void halt() {
    _cancelAllAutosaveTimers();
    for (final read in _reads.values) {
      read.cancel();
    }
    _reads.clear();
  }

  String _canonical(String path) =>
      windows ? path.replaceAll(r'\', '/').toLowerCase() : path;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    halt();
    super.dispose();
  }
}

/// Inserts a selected code snippet into a session composer draft controller
/// cleanly at the current caret (or appended with newline separation); false
/// when the message box takes no writing now.
bool insertProjectFileSnippetIntoDraft(
  TextEditingController draftController,
  String snippet,
) {
  if (snippet.isEmpty) return false;
  if (draftController is ComposerTextController &&
      (draftController.fileMentions?.held ?? false)) {
    return false;
  }
  final value = draftController.value;
  final text = value.text;
  final selection = value.selection;
  final start = selection.isValid && selection.start >= 0
      ? selection.start
      : text.length;
  final end = selection.isValid && selection.end >= start
      ? selection.end
      : start;
  final before = text.substring(0, start);
  final after = text.substring(end);
  final lead = before.isNotEmpty && !before.endsWith('\n') ? '\n' : '';
  final trail = after.isNotEmpty && !after.startsWith('\n') ? '\n' : '';
  final inserted = '$lead$snippet$trail';
  final next = '$before$inserted$after';
  final caret = before.length + inserted.length;
  draftController.value = value.copyWith(
    text: next,
    selection: selection.copyWith(baseOffset: caret, extentOffset: caret),
    composing: TextRange.empty,
  );
  return true;
}
