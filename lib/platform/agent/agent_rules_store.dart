import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

import '../storage/metadata_store.dart';
import '../storage/origin_lock.dart';
import '../storage/storage_support.dart';

/// What this device knows of the CodeWalk rules in the agent of one server
/// (#744). Only what CodeWalk itself asked for: the app never reads the
/// agent's file.
final class AgentRulesEntry {
  const AgentRulesEntry({
    this.asked = 0,
    this.confirmed = 0,
    this.closedInstall = false,
    this.closedUpdate = 0,
    this.always = false,
    this.attempt,
  });

  /// The last revision the user took to the agent, sent or not.
  final int asked;

  /// The last revision the agent reported as in place.
  final int confirmed;

  /// The first invite was closed, for good.
  final bool closedInstall;

  /// The revision whose update invite was closed.
  final int closedUpdate;

  /// The user agreed to updates without a tap.
  final bool always;

  /// The last run, recorded before it creates anything.
  final AgentRulesAttempt? attempt;

  int get known => max(asked, confirmed);

  AgentRulesEntry copyWith({
    int? asked,
    int? confirmed,
    bool? closedInstall,
    int? closedUpdate,
    bool? always,
    AgentRulesAttempt? attempt,
  }) => AgentRulesEntry(
    asked: asked ?? this.asked,
    confirmed: confirmed ?? this.confirmed,
    closedInstall: closedInstall ?? this.closedInstall,
    closedUpdate: closedUpdate ?? this.closedUpdate,
    always: always ?? this.always,
    attempt: attempt ?? this.attempt,
  );
}

/// One run for [revision]; [open] while its result is not known.
final class AgentRulesAttempt {
  const AgentRulesAttempt(this.revision, {this.session, this.open = true});
  final int revision;
  final String? session;
  final bool open;
}

/// The entries by [EndpointProfile.id], in one record. One written for
/// another address of the server counts as absent. A record that cannot be
/// read is never written over.
final class AgentRulesStore {
  AgentRulesStore(this._metadata);

  static const key = 'cw2.agentRules';
  final V2MetadataStore _metadata;
  final _queue = KeySerialExecutor();

  /// The entry of [profile]; null when the record cannot be read.
  Future<AgentRulesEntry?> read(EndpointProfile profile) async {
    final all = await _load();
    return all == null ? null : _of(all, profile);
  }

  /// Saves what [change] makes of the entry as it is now, in any tab, and
  /// answers it; null when nothing was saved, also because [change] gave
  /// null. [servers], when known, are the only ones kept.
  Future<AgentRulesEntry?> change(
    EndpointProfile profile,
    AgentRulesEntry? Function(AgentRulesEntry entry) change, {
    Set<String>? servers,
  }) => _queue.run(
    key,
    () => runExclusive(key, () async {
      final all = await _load();
      final next = all == null ? null : change(_of(all, profile));
      if (next == null) return null;
      if (servers != null) all!.removeWhere((id, _) => !servers.contains(id));
      all![profile.id] = (profile.bindingRevision, next);
      try {
        await _metadata.write(key, _encode(all));
      } on Object {
        return null;
      }
      return next;
    }),
  );

  static AgentRulesEntry _of(
    Map<String, (int, AgentRulesEntry)> all,
    EndpointProfile profile,
  ) => switch (all[profile.id]) {
    (final binding, final entry) when binding == profile.bindingRevision =>
      entry,
    _ => const AgentRulesEntry(),
  };

  Future<Map<String, (int, AgentRulesEntry)>?> _load() async {
    try {
      final raw = await _metadata.read(key);
      if (raw == null) return {};
      final json = jsonDecode(raw as String) as Map<String, Object?>;
      if (json['version'] != 1) return null;
      return {
        for (final MapEntry(:key, :value)
            in (json['servers']! as Map<String, Object?>).entries)
          key: _decode(value! as Map<String, Object?>),
      };
    } on Object {
      return null;
    }
  }

  static (int, AgentRulesEntry) _decode(Map<String, Object?> json) => (
    json['binding']! as int,
    AgentRulesEntry(
      asked: json['asked']! as int,
      confirmed: json['confirmed']! as int,
      closedInstall: json['closedInstall']! as bool,
      closedUpdate: json['closedUpdate']! as int,
      always: json['always']! as bool,
      attempt: switch (json['attempt']) {
        final Map<String, Object?> attempt => AgentRulesAttempt(
          attempt['revision']! as int,
          session: attempt['session'] as String?,
          open: attempt['open']! as bool,
        ),
        _ => null,
      },
    ),
  );

  static String _encode(Map<String, (int, AgentRulesEntry)> all) => jsonEncode({
    'version': 1,
    'servers': {
      for (final MapEntry(:key, value: (binding, entry)) in all.entries)
        key: {
          'binding': binding,
          'asked': entry.asked,
          'confirmed': entry.confirmed,
          'closedInstall': entry.closedInstall,
          'closedUpdate': entry.closedUpdate,
          'always': entry.always,
          if (entry.attempt case final attempt?)
            'attempt': {
              'revision': attempt.revision,
              'session': ?attempt.session,
              'open': attempt.open,
            },
        },
    },
  });
}
