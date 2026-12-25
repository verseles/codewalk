import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../storage/metadata_store.dart';

/// What the user chose in one conversation on this device.
final class ClaudeChoice {
  const ClaudeChoice({
    this.model,
    this.effort,
    this.agent,
    this.seen,
    this.pending = false,
  });

  final String? model;
  final String? effort;
  final String? agent;

  /// The full id of the last model seen answering there. Another one found
  /// later was chosen elsewhere.
  final String? seen;

  /// Chosen for the next launch, while a run without it may still be alive.
  final bool pending;

  /// The permission mode is left out: a restore never widens it.
  Selection get selection =>
      Selection(modelId: model, effort: effort, agentId: agent);

  ClaudeChoice copyWith({String? seen, bool? pending}) => ClaudeChoice(
    model: model,
    effort: effort,
    agent: agent,
    seen: seen ?? this.seen,
    pending: pending ?? this.pending,
  );

  Map<String, Object?> toJson() => {
    'model': ?model,
    'effort': ?effort,
    'agent': ?agent,
    'seen': ?seen,
    if (pending) 'pending': true,
  };

  static ClaudeChoice? fromJson(Object? value) {
    if (value is! Map) return null;
    String? field(String name) => switch (value[name]) {
      final String text when text.isNotEmpty && text.length <= 200 => text,
      _ => null,
    };
    final choice = ClaudeChoice(
      model: field('model'),
      effort: field('effort'),
      agent: field('agent'),
      seen: field('seen'),
      pending: value['pending'] == true,
    );
    // One this version cannot launch with must not hold the conversation.
    return claudeValidateLaunchSelection(choice.selection) == null
        ? choice
        : null;
  }
}

/// The model, effort and agent last chosen here in each conversation of a
/// server (#717): Claude Code keeps no effort with a conversation, and names
/// the model by its full id only.
final class ClaudeChoices {
  ClaudeChoices({this.store, this.key});

  static const _max = 200;

  final V2MetadataStore? store;
  final String? key;
  final _values = <String, ClaudeChoice>{};
  Future<void>? _reading;
  bool _read = false;
  Future<void> _writing = Future.value();

  ClaudeChoice? operator [](String id) => _values[id];

  /// Reads what an earlier run of the app kept, until it once succeeds.
  Future<void> load() => _read
      ? Future.value()
      : _reading ??= _load().whenComplete(() => _reading = null);

  Future<void> _load() async {
    final (store, key) = (this.store, this.key);
    if (store == null || key == null) return;
    final Object? raw;
    try {
      raw = await store.read(key);
    } on Object {
      return; // Nothing is written over what could not be read.
    }
    _read = true;
    if (raw is! String) return;
    try {
      final kept = {
        for (final MapEntry(key: id, :value)
            in (jsonDecode(raw) as Map<String, Object?>).entries)
          // One changed or dropped before this read stays so.
          if (!_early.contains(id)) id: ?ClaudeChoice.fromJson(value),
      };
      // The newest last: the first ones go when there are too many.
      final chosen = Map.of(_values);
      _values
        ..clear()
        ..addAll(kept)
        ..addAll(chosen);
      _trim();
    } on Object {
      // Damaged: the next choice starts anew.
    }
  }

  /// The ids put before the saved ones were read.
  final _early = <String>{};

  void _trim() {
    while (_values.length > _max) {
      _values.remove(_values.keys.first);
    }
  }

  Future<void> put(String id, ClaudeChoice? choice) {
    if (!_read) _early.add(id);
    _values.remove(id);
    if (choice != null) _values[id] = choice;
    _trim();
    final (store, key) = (this.store, this.key);
    if (store == null || key == null) return Future.value();
    return _writing = _writing.then((_) async {
      await load();
      if (!_read) return;
      try {
        await store.write(key, jsonEncode(_values));
      } on Object {
        // This run of the app still has it.
      }
    });
  }
}
