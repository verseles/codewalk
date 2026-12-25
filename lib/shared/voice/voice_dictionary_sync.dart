import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../platform/storage/metadata_store.dart';
import 'voice_dictionary.dart';
import 'voice_dictionary_doc.dart';

/// Where devices meet: one JSON document per key, which anyone who has the key
/// can read, replace and delete. Every call throws when it was not done.
abstract interface class VoiceDictionaryRemote {
  /// The document of [key], or null when there is none.
  Future<({Object? json})?> read(String key);
  Future<void> write(String key, Object json);
  Future<void> delete(String key);
}

enum VoiceDictionarySyncStatus {
  idle,
  working,

  /// The service did not answer, or refused.
  failed,

  /// The key holds something that is not a dictionary; it is left alone.
  foreign,

  /// Both together have more words than a dictionary keeps.
  full,

  /// This device could not save what came.
  notSaved,
}

/// Keeps the dictionary in step between the user's devices (#703, ADR-082),
/// where they turn it on: every device with the same key joins its copy with
/// the one online, when the app opens or comes back, when a word changes, and
/// when asked.
final class VoiceDictionarySync extends ChangeNotifier {
  VoiceDictionarySync({
    required this.dictionary,
    required this.remote,
    V2MetadataStore? metadata,
    DateTime Function()? now,
    Random? random,
  }) : _metadata = metadata,
       _now = now ?? DateTime.now,
       _random = random ?? Random.secure() {
    dictionary.addListener(_changed);
  }

  static const recordKey = 'cw2.settings.voiceDictionarySync';
  static const _changeWait = Duration(seconds: 2);

  /// After a write, one look at whether another device wrote over it.
  static const _proveWait = Duration(minutes: 1);

  /// Between two looks when the app comes back.
  static const _returnWait = Duration(minutes: 10);

  final VoiceDictionary dictionary;
  final VoiceDictionaryRemote remote;
  final V2MetadataStore? _metadata;
  final DateTime Function() _now;
  final Random _random;
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  Future<void>? _running;
  Future<void>? _loading;
  bool _again = false;
  bool _merging = false;
  bool _deleting = false;
  bool _disposed = false;
  bool _enabled = false;
  String? _key;
  DateTime? _lastAt;
  DateTime? _triedAt;
  VoiceDictionaryDoc? _synced;
  var _status = VoiceDictionarySyncStatus.idle;

  bool get enabled => _enabled;

  /// The key of this device's copy, kept while it is off.
  String? get key => _key;
  DateTime? get lastAt => _lastAt;
  VoiceDictionarySyncStatus get status => _status;

  /// While the copy online is being deleted nothing else is taken.
  bool get deleting => _deleting;

  /// What the service takes as a key.
  static bool validKey(String key) =>
      RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(key);

  /// Reads the choice, and looks online in the background where it is on.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _metadata?.read(recordKey);
      if (raw != null) {
        final record = jsonDecode(raw as String) as Map<String, Object?>;
        final key = record['key'];
        if (key is String && validKey(key)) {
          _key = key;
          _enabled = record['on'] == true;
        }
      }
    } on Object {
      // Off, as for one never turned on.
    }
    if (_disposed) return;
    _lifecycle = AppLifecycleListener(onResume: _returned);
    if (_enabled) unawaited(sync());
    notifyListeners();
  }

  /// False when the choice could not be kept.
  Future<bool> setEnabled(bool value) => _choose(value, _key ?? _newKey());

  /// Joins the devices that use [key], with a new one when null.
  Future<bool> useKey(String? key) async {
    final next = key?.trim() ?? _newKey();
    return validKey(next) && await _choose(true, next);
  }

  Future<bool> _choose(bool on, String key) async {
    if (_disposed || _deleting) return false;
    try {
      await _keep(on, key);
    } on Object {
      return false;
    }
    if (_disposed || _deleting) return false;
    if (key != _key) _synced = _lastAt = null;
    _enabled = on;
    _key = key;
    _status = VoiceDictionarySyncStatus.idle;
    _timer?.cancel();
    notifyListeners();
    if (on) unawaited(sync());
    return true;
  }

  /// Deletes the copy online and then turns it off here; false when the copy
  /// is still there, as something that is no dictionary always is. Another
  /// device that still uses the key puts its own copy back.
  Future<bool> deleteOnline() async {
    final key = _key;
    if (_disposed || _deleting || key == null) return false;
    _deleting = true;
    _timer?.cancel();
    notifyListeners();
    try {
      // One on its way would put it back.
      await _running;
      final found = await remote.read(key);
      if (found != null) {
        VoiceDictionaryDoc.fromJson(found.json);
        await remote.delete(key);
      }
      // Off before anything else may run, or it would be put back.
      _enabled = false;
      _synced = _lastAt = null;
      _status = VoiceDictionarySyncStatus.idle;
      await _keep(false, key);
      return true;
    } on Object {
      return !_enabled;
    } finally {
      _deleting = false;
      if (!_disposed) {
        // A word changed meanwhile still goes, when the copy stays.
        _changed();
        notifyListeners();
      }
    }
  }

  Future<void> _keep(bool on, String key) async =>
      _metadata?.write(recordKey, jsonEncode({'on': on, 'key': key}));

  /// 26 letters and digits of chance alone, 130 bits: the key is all that
  /// guards the document.
  String _newKey() {
    const letters = '0123456789abcdefghjkmnpqrstvwxyz';
    return [for (var i = 0; i < 26; i++) letters[_random.nextInt(32)]].join();
  }

  void _changed() {
    // What came from online is no change of the user.
    if (_merging ||
        _deleting ||
        !_enabled ||
        _synced?.sameAs(dictionary.document) == true) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(_changeWait, () => unawaited(sync()));
  }

  void _returned() {
    final tried = _triedAt;
    if (tried == null || _now().difference(tried).abs() >= _returnWait) {
      unawaited(sync());
    }
  }

  /// One at a time; asked for meanwhile, it runs once more.
  Future<void> sync() {
    if (_running case final running?) {
      _again = true;
      if (_enabled && !_deleting) _tell(VoiceDictionarySyncStatus.working);
      return running;
    }
    return _running = _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    do {
      _again = false;
      final key = _key;
      // The check of the last write stays due, even when asked for again.
      if (_disposed || _deleting || !_enabled || key == null) return;
      _triedAt = _now();
      _tell(VoiceDictionarySyncStatus.working);
      final status = await _once(key);
      if (_disposed) return;
      if (!_deleting && _enabled && key == _key) {
        if (status == VoiceDictionarySyncStatus.idle) _lastAt = _now();
        _tell(status);
      } else {
        _tell(VoiceDictionarySyncStatus.idle);
      }
    } while (_again);
  }

  Future<VoiceDictionarySyncStatus> _once(String key) async {
    bool current() => !_disposed && !_deleting && _enabled && key == _key;
    try {
      final found = await remote.read(key);
      if (!current()) return VoiceDictionarySyncStatus.idle;
      final theirs = found == null
          ? const VoiceDictionaryDoc()
          : VoiceDictionaryDoc.fromJson(found.json);
      _merging = true;
      final bool merged;
      try {
        merged = await dictionary.merge(theirs);
      } finally {
        _merging = false;
      }
      if (!merged) {
        return dictionary.document.merged(theirs).words.length >
                VoiceDictionary.maxEntries
            ? VoiceDictionarySyncStatus.full
            : VoiceDictionarySyncStatus.notSaved;
      }
      if (!current()) return VoiceDictionarySyncStatus.idle;
      final ours = dictionary.document;
      final writes = !ours.sameAs(theirs);
      if (writes) await remote.write(key, ours.toJson());
      if (!current()) return VoiceDictionarySyncStatus.idle;
      _synced = ours;
      // A word changed during the write has its own, nearer, turn.
      if (writes && ours.sameAs(dictionary.document)) {
        _timer?.cancel();
        _timer = Timer(_proveWait, () => unawaited(sync()));
      }
      return VoiceDictionarySyncStatus.idle;
    } on FormatException {
      return VoiceDictionarySyncStatus.foreign;
    } on Object {
      return VoiceDictionarySyncStatus.failed;
    }
  }

  void _tell(VoiceDictionarySyncStatus status) {
    if (_disposed || status == _status) return;
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    dictionary.removeListener(_changed);
    super.dispose();
  }
}
