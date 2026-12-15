import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../shared/sessions/quick_reply.dart';
import '../storage/metadata_store.dart';
import '../storage/origin_lock.dart';
import '../storage/storage_support.dart';

enum QuickReplySave { saved, full, failed }

/// The user's quick replies (#620), kept on this device only and in the order
/// they were made. Their texts are private: nothing here logs them.
///
/// A record that could not be read is never overwritten, because dropping it
/// would lose what the user wrote.
final class QuickReplyStore extends ChangeNotifier {
  QuickReplyStore({required V2MetadataStore store}) : _store = store;

  /// `{"version": 1, "replies": [{id, name?, text, insert, project?, send,
  /// selection?, substitutes?}]}`.
  static const key = 'cw2.composer.quickReplies';

  /// Whether the + menu opens with the list, as the user last left it.
  static const shownKey = 'cw2.settings.quickRepliesShown';

  static const maxReplies = 200;

  /// In characters as the user sees them, like the editor's fields.
  static const maxName = 80;
  static const maxText = 8000;
  static const maxSubstitutes = 32;
  static const _maxId = 4096;

  final V2MetadataStore _store;
  final _executor = KeySerialExecutor();
  List<QuickReply> _replies = const [];
  bool _loaded = false;
  bool _unreadable = false;
  bool _shown = false;
  bool _disposed = false;

  /// The record could not be read or parsed: nothing is listed or saved.
  bool get unreadable => _unreadable;
  bool get writable => _loaded && !_unreadable;
  bool get full => _replies.length >= maxReplies;
  bool get listShown => _shown;

  List<QuickReply> visibleIn(QuickReplyProject? project) => [
    for (final reply in _replies)
      if (reply.visibleIn(project)) reply,
  ];

  QuickReply? byId(String id) =>
      _replies.where((reply) => reply.id == id).firstOrNull;

  static String newId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  Future<void> initialize() => _executor.run(key, () async {
    if (_loaded) return;
    try {
      _shown = await _store.read(shownKey) == true;
    } on Object {
      _shown = false;
    }
    await _read();
    _loaded = true;
    _notify();
  });

  Future<void> _read() async {
    List<QuickReply>? parsed;
    try {
      parsed = _parse(await _store.read(key));
    } on Object {
      parsed = null;
    }
    _unreadable = parsed == null;
    _replies = parsed ?? const [];
  }

  /// A view setting: one that cannot be saved still holds for this run.
  Future<void> setListShown(bool shown) async {
    if (_shown == shown) return;
    _shown = shown;
    _notify();
    try {
      await _store.write(shownKey, shown);
    } on Object {
      // The next launch opens as it was last saved.
    }
  }

  /// Adds [reply], or changes the one with its id where it stands. A new one
  /// goes to [at], as an undone deletion does, or to the end. Another
  /// selection forgets the choices made for the old one.
  Future<QuickReplySave> save(QuickReply reply, {int? at}) => _change((
    replies,
  ) {
    final index = replies.indexWhere((r) => r.id == reply.id);
    if (index < 0) {
      if (replies.length >= maxReplies) return QuickReplySave.full;
      replies.insert((at ?? replies.length).clamp(0, replies.length), reply);
    } else {
      replies[index] = replies[index].selection == reply.selection
          ? reply.withSubstitutes(replies[index].substitutes)
          : reply.withSubstitutes(const {});
    }
    return null;
  });

  /// Deletes the reply and answers where it stood, or null when it was not
  /// deleted.
  Future<int?> delete(String id) async {
    var index = -1;
    final saved = await _change((replies) {
      index = replies.indexWhere((r) => r.id == id);
      if (index >= 0) replies.removeAt(index);
      return null;
    });
    return saved == QuickReplySave.saved && index >= 0 ? index : null;
  }

  /// Remembers what the user chose on [server] for what [reply] asks and it
  /// lacks. A reply that asks for something else by now keeps its own.
  Future<bool> remember(
    QuickReply reply,
    String server,
    QuickReplySelection choice,
  ) async =>
      await _change((replies) {
        final index = replies.indexWhere((r) => r.id == reply.id);
        if (index < 0 || replies[index].selection != reply.selection) {
          return QuickReplySave.failed;
        }
        final next = {...replies[index].substitutes}..remove(server);
        while (next.length >= maxSubstitutes) {
          next.remove(next.keys.first);
        }
        next[server] = choice;
        replies[index] = replies[index].withSubstitutes(next);
        return null;
      }) ==
      QuickReplySave.saved;

  /// Reads the record again before each change, so another tab's replies are
  /// kept, and applies the change only once it is saved.
  Future<QuickReplySave> _change(
    QuickReplySave? Function(List<QuickReply> replies) change,
  ) => _executor.run(
    key,
    () => runExclusive(key, () async {
      if (!_loaded || _disposed) return QuickReplySave.failed;
      await _read();
      if (_unreadable) {
        _notify();
        return QuickReplySave.failed;
      }
      final next = [..._replies];
      final refused = change(next);
      if (refused != null) {
        _notify();
        return refused;
      }
      final raw = _encode(next);
      if (_parse(raw) == null) return QuickReplySave.failed;
      if (raw.length > V2MetadataStore.maxPreferenceChars) {
        return QuickReplySave.full;
      }
      try {
        await _store.write(key, raw);
      } on Object {
        return QuickReplySave.failed;
      }
      _replies = List.unmodifiable(next);
      _notify();
      return QuickReplySave.saved;
    }),
  );

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static String _encode(List<QuickReply> replies) => jsonEncode({
    'version': 1,
    'replies': [
      for (final reply in replies)
        {
          'id': reply.id,
          'name': ?reply.name,
          'text': reply.text,
          'insert': reply.insert.name,
          if (reply.project case final project?)
            'project': [project.server, project.directory],
          'send': reply.sendsItself,
          if (reply.selection case final selection?)
            'selection': _encodeSelection(selection),
          if (reply.substitutes.isNotEmpty)
            'substitutes': {
              for (final MapEntry(:key, :value) in reply.substitutes.entries)
                key: _encodeSelection(value),
            },
        },
    ],
  });

  static List<String?> _encodeSelection(QuickReplySelection selection) => [
    selection.agentId,
    selection.providerId,
    selection.modelId,
    selection.variant,
  ];

  /// Null for anything this version does not fully understand.
  static List<QuickReply>? _parse(Object? raw) {
    if (raw == null) return const [];
    if (raw is! String) return null;
    final Object? root;
    try {
      root = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (root is! Map || root['version'] != 1) return null;
    final rows = root['replies'];
    if (rows is! List || rows.length > maxReplies) return null;
    final ids = <String>{};
    final replies = <QuickReply>[];
    for (final row in rows) {
      final reply = _parseReply(row);
      if (reply == null || !ids.add(reply.id)) return null;
      replies.add(reply);
    }
    return List.unmodifiable(replies);
  }

  static QuickReply? _parseReply(Object? row) {
    if (row is! Map) return null;
    final name = row['name'];
    final text = row['text'];
    final project = row['project'];
    final send = row['send'];
    final insert = QuickReplyInsert.values
        .where((value) => value.name == row['insert'])
        .firstOrNull;
    if (!_id(row['id']) ||
        (name != null &&
            (name is! String || name.characters.length > maxName)) ||
        text is! String ||
        text.trim().isEmpty ||
        text.characters.length > maxText ||
        insert == null ||
        send is! bool ||
        (project != null &&
            (project is! List || project.length != 2 || !project.every(_id)))) {
      return null;
    }
    QuickReplySelection? selection;
    if (row['selection'] case final raw?) {
      selection = _parseSelection(raw);
      if (selection == null) return null;
    }
    final substitutes = <String, QuickReplySelection>{};
    if (row['substitutes'] case final raw?) {
      if (raw is! Map || raw.length > maxSubstitutes) return null;
      for (final MapEntry(:key, :value) in raw.entries) {
        final choice = _parseSelection(value);
        if (!_id(key) || choice == null) return null;
        substitutes[key as String] = choice;
      }
    }
    return QuickReply(
      id: row['id'] as String,
      name: name as String?,
      text: text,
      insert: insert,
      project: project == null
          ? null
          : (
              server: (project as List)[0] as String,
              directory: project[1] as String,
            ),
      sendsItself: send,
      selection: selection,
      substitutes: Map.unmodifiable(substitutes),
    );
  }

  static QuickReplySelection? _parseSelection(Object? raw) {
    if (raw is! List ||
        raw.length != 4 ||
        raw.any((value) => value != null && !_id(value))) {
      return null;
    }
    final selection = QuickReplySelection(
      agentId: raw[0] as String?,
      providerId: raw[1] as String?,
      modelId: raw[2] as String?,
      variant: raw[3] as String?,
    );
    return selection.valid ? selection : null;
  }

  static bool _id(Object? value) =>
      value is String && value.isNotEmpty && value.length <= _maxId;
}
