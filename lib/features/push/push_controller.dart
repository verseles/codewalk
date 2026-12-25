import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../app/app_preferences_controller.dart';
import '../../platform/push/push_store.dart';
import '../../shared/attention/attention.dart';
import '../../shared/push/push_ports.dart';
import '../hosts/hosts_controller.dart';
import 'push_receiver.dart';

/// Where a server stands with notifying this phone (#688).
enum PushStatus {
  working,
  on,

  /// The server paused its notifications to this phone, or to all.
  paused,
  needsSignIn,
  unsupported,

  /// The server did not answer: it is asked again on the next return.
  unreachable,
  noDistributor,

  /// The distributor carries only the browsers' own kind of push.
  distributorUnfit,

  /// The distributor gave no address, or lost the test message.
  testFailed,
  refused,
}

/// Registers this phone with the saved servers that can push, while the user
/// wants it, and hands on what arrives.
final class PushController extends ChangeNotifier {
  PushController({
    required this.distributor,
    required this.servers,
    required this.opener,
    required this.post,
    required this.store,
    required this.receiver,
    required this.hosts,
    required this.preferences,
    this.permit,
    DateTime Function()? now,
    this.addressWait = const Duration(seconds: 30),
    this.testWait = const Duration(seconds: 15),
  }) : _now = now ?? DateTime.now;

  final PushDistributor distributor;
  final PushServerFactory servers;
  final PushOpener opener;
  final PushPost post;
  final PushStore store;
  final PushReceiver receiver;
  final HostsController hosts;
  final AppPreferencesController preferences;

  /// Asks the system for the permission to notify.
  final Future<void> Function()? permit;
  final DateTime Function() _now;

  /// How long the distributor has to give an address, and to bring back the
  /// test message.
  final Duration addressWait;
  final Duration testWait;

  /// A registration ends by itself after [life] and is renewed at [renewal].
  static const life = Duration(days: 30);
  static const renewal = Duration(days: 15);

  StreamSubscription<PushEvent>? _events;
  final _statuses = <String, PushStatus>{};
  final _lastAt = <String, DateTime>{};

  /// The servers saved at the last look.
  Set<String> _ids = const {};

  /// The bindings already looked at since the last start or return.
  final _seen = <String, int>{};
  final _dropped = <String>{};
  final _addresses = <String, Completer<PushEvent>>{};
  final _tests = <String, (Uint8List, Completer<void>)>{};
  Future<void> _queue = Future.value();
  bool? _wanted;
  bool? _attentionOnly;
  bool _choosing = false;
  late bool _hidden = preferences.attentionHideContent;
  bool _started = false;
  bool _looked = false;
  bool _disposed = false;

  bool get enabled => preferences.attentionPush;

  /// The servers that could notify, in their saved order.
  List<({EndpointProfile profile, PushStatus status, DateTime? lastAt})>
  get entries => [
    for (final profile in hosts.profiles)
      if (_statuses[profile.id] case final status?)
        (profile: profile, status: status, lastAt: _lastAt[profile.id]),
  ];

  void start() {
    if (_started || _disposed) return;
    _started = true;
    hosts.addListener(_changed);
    preferences.addListener(_changed);
    if (enabled) _listen();
    _changed();
  }

  void _listen() => _events ??= distributor.events.listen(_arrived);

  /// Turns it on or off. On, the distributor in use or picked now carries it.
  Future<void> setEnabled(bool value) async {
    if (_disposed || _choosing || value == enabled) return;
    if (value) {
      _choosing = true;
      _picked = false;
      notifyListeners();
      try {
        await permit?.call().timeout(const Duration(minutes: 2));
        // The system's choice may be left without an answer.
        _picked = await distributor.choose().timeout(
          const Duration(minutes: 2),
        );
      } on Object {
        // Said for each server, as for a phone without a distributor.
      }
      _choosing = false;
      if (_disposed) return;
    }
    preferences.setAttentionPush(value);
    if (!value) _stopWaiting();
    notifyListeners();
  }

  bool get choosing => _choosing;

  /// One was picked in this run; the system tells of it only once it answers.
  bool _picked = false;

  /// Whether every server was looked at since it was turned on.
  bool get checked => _checked;
  bool _checked = false;

  /// Looks at every server again, as when the app is returned to.
  void refresh() {
    _seen.clear();
    _changed();
  }

  bool get _onlyAttention => const [
    AttentionKind.failed,
    AttentionKind.finished,
  ].every((kind) => preferences.attentionMode(kind) == AttentionMode.off);

  void _changed() {
    if (_disposed || !_started) return;
    if (enabled) _listen();
    if (_hidden != preferences.attentionHideContent) {
      _hidden = preferences.attentionHideContent;
      // What is up shows content still.
      if (_hidden) unawaited(receiver.clear().catchError((Object _) {}));
    }
    if (_wanted != enabled || _attentionOnly != _onlyAttention) {
      _wanted = enabled;
      _attentionOnly = _onlyAttention;
      _seen.clear();
      _looked = false;
    }
    if (!hosts.complete) return;
    final wanted = {
      for (final profile in hosts.profiles)
        if (hosts.pendingBindingChange != profile.id)
          // A sign-in lost or repaired is looked at too.
          profile.id: Object.hash(
            profile.bindingRevision,
            enabled,
            hosts.credentialFor(profile)?.secret,
          ),
    };
    final due = [
      for (final MapEntry(:key, :value) in wanted.entries)
        if (_seen[key] != value) key,
    ];
    final ids = {for (final profile in hosts.profiles) profile.id};
    final gone = !ids.containsAll(_ids);
    _ids = ids;
    // A run that ended early may have left the registration of a server that
    // is gone by now.
    if (due.isEmpty && !gone && _looked) return;
    _looked = true;
    _seen
      ..clear()
      ..addAll(wanted);
    _queue = _queue.then((_) => _reconcile(due)).catchError((Object _) {});
  }

  Future<void> _reconcile(List<String> due) async {
    if (_disposed) return;
    final saved = await store.profiles();
    for (final id in saved) {
      final profile = hosts.profiles.where((p) => p.id == id).firstOrNull;
      final registration = await store.read(id);
      if (!enabled ||
          profile == null ||
          registration?.origin != profile.endpoint.toString()) {
        await _drop(id, registration, profile);
      }
    }
    for (final id in due) {
      final profile = hosts.profiles.where((p) => p.id == id).firstOrNull;
      if (_disposed || !enabled || profile == null) continue;
      await _sync(profile);
    }
    if (!enabled) _statuses.clear();
    _checked = enabled;
    _statuses.removeWhere((id, _) => hosts.profiles.every((p) => p.id != id));
    _notify();
  }

  /// The address dies with the distributor's registration, so a server that
  /// cannot be told forgets the phone at its next push.
  Future<void> _drop(
    String id,
    PushRegistration? registration,
    EndpointProfile? profile,
  ) async {
    _dropped.add(id);
    await store.remove(id);
    await receiver.clear(HostId(id));
    _statuses.remove(id);
    _lastAt.remove(id);
    try {
      await distributor.unregister(id, keepChoice: enabled);
    } on Object {
      _dropped.remove(id);
      // Nothing opens what it still brings.
    }
    if (registration == null ||
        profile == null ||
        registration.origin != profile.endpoint.toString()) {
      return;
    }
    final credential = hosts.credentialFor(profile);
    final server = credential == null ? null : servers(profile, credential);
    if (server == null) return;
    try {
      await server.remove(await _device());
    } on Object {
      // As above.
    } finally {
      server.close();
    }
  }

  Future<void> _sync(EndpointProfile profile) async {
    final id = profile.id;
    final credential = hosts.credentialFor(profile);
    final server = credential == null ? null : servers(profile, credential);
    if (server == null) {
      // One whose harness never pushes is not listed.
      if (credential == null && _statuses.containsKey(id)) {
        _set(id, PushStatus.needsSignIn);
      }
      return;
    }
    _set(id, PushStatus.working);
    try {
      final status = await _register(profile, server);
      if (_over) return;
      _set(id, status);
    } on Object {
      _set(id, PushStatus.unreachable);
    } finally {
      server.close();
    }
  }

  bool get _over => _disposed || !enabled;

  Future<PushStatus> _register(
    EndpointProfile profile,
    PushServer server,
  ) async {
    final id = profile.id;
    final device = await _device();
    final read = await server.read(device);
    switch (read.support) {
      case PushSupport.missing:
        return PushStatus.unsupported;
      case PushSupport.unauthorized:
        return PushStatus.needsSignIn;
      case PushSupport.unreachable:
        return PushStatus.unreachable;
      case PushSupport.offered:
    }
    var saved = await store.read(id);
    if (saved?.lastAt case final at?) _lastAt[id] = at;
    if (_over) return PushStatus.working;
    if (saved == null) {
      final keys = opener.newKeys();
      saved = PushRegistration(
        profileId: id,
        origin: profile.endpoint.toString(),
        private: keys.private,
        public: keys.public,
      );
      await store.write(saved);
    }
    if (!(await distributor.state()).any) return PushStatus.noDistributor;
    if (_over) return PushStatus.working;
    final address = await _address(id);
    if (address is PushEnded) {
      return address.needsVapid
          ? PushStatus.distributorUnfit
          : PushStatus.noDistributor;
    }
    final url = address is PushAddressed ? address.url : null;
    if (url == null) {
      // Several are installed and none was picked.
      return _picked || (await distributor.state()).inUse
          ? PushStatus.testFailed
          : PushStatus.noDistributor;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return PushStatus.distributorUnfit;
    }
    final now = _now().toUtc();
    if (_over) return PushStatus.working;
    final current = saved.endpoint == url && saved.liveAt(now);
    if (!current && !await _test(id, url)) return PushStatus.testFailed;
    if (_over) return PushStatus.working;
    final level = _onlyAttention;
    if (!current ||
        !read.registered ||
        level != saved.attentionOnly ||
        saved.expiresAt!.difference(now) < renewal) {
      final until = now.add(life);
      final (:secret, :refused) = await server.register(
        device: device,
        url: url,
        keys: (private: saved.private, public: saved.public),
        until: until,
        attentionOnly: level,
      );
      if (secret == null) {
        return refused ? PushStatus.refused : PushStatus.unreachable;
      }
      if (_over) return PushStatus.working;
      await store.update(
        id,
        (saved) => saved.copyWith(
          secret: secret,
          endpoint: url,
          expiresAt: until,
          attentionOnly: level,
        ),
      );
    }
    return read.paused ? PushStatus.paused : PushStatus.on;
  }

  /// Turned off or gone, nobody waits any longer.
  void _stopWaiting() {
    for (final MapEntry(:key, :value) in _addresses.entries) {
      if (!value.isCompleted) value.complete(PushEnded(key));
    }
    for (final (_, back) in _tests.values) {
      if (!back.isCompleted) back.complete();
    }
  }

  /// Asks the distributor for the address of [id]; null when none came.
  Future<PushEvent?> _address(String id) async {
    final waiting = _addresses[id] = Completer<PushEvent>();
    try {
      await distributor.register(id).timeout(addressWait);
      return await waiting.future.timeout(addressWait);
    } on TimeoutException {
      _dropped.remove(id);
      return null;
    } on Object {
      return PushEnded(id);
    } finally {
      _addresses.remove(id);
    }
  }

  /// Whether a message as large as the server's comes back whole.
  Future<bool> _test(String id, String url) async {
    final content = opener.sample();
    final back = Completer<void>();
    _tests[id] = (content, back);
    try {
      if (!await post(url, content)) return false;
      await back.future.timeout(testWait);
      return true;
    } on TimeoutException {
      return false;
    } finally {
      _tests.remove(id);
    }
  }

  void _arrived(PushEvent event) {
    if (_disposed) return;
    final id = event.profileId;
    switch (event) {
      case PushAddressed() || PushEnded():
        // The end of a registration dropped here may come during the next.
        final dropped = _dropped.remove(id);
        if (dropped && event is PushEnded && event.unregistered) return;
        final waiting = _addresses[id];
        if (waiting != null) {
          if (!waiting.isCompleted) waiting.complete(event);
          return;
        }
        // Changed by the distributor itself.
        unawaited(_moved(event));
      case PushReceived(:final content):
        if (_tests[id] case (
          final sent,
          final back,
        ) when listEquals(sent, content)) {
          if (!back.isCompleted) back.complete();
          return;
        }
        unawaited(_receive(id, content));
    }
  }

  Future<void> _moved(PushEvent event) async {
    final saved = await store.read(event.profileId);
    if (saved == null ||
        event is PushAddressed && saved.endpoint == event.url) {
      return;
    }
    _seen.remove(event.profileId);
    _changed();
  }

  Future<void> _receive(String id, Uint8List content) async {
    try {
      if (!await receiver.receive(id, content)) return;
      _lastAt[id] = _now().toUtc();
      _notify();
    } on Object {
      // The next one may show.
    }
  }

  Future<String> _device() => store.device(() {
    final random = Random.secure();
    final bytes = [for (var i = 0; i < 16; i++) random.nextInt(256)];
    bytes[6] = bytes[6] & 0x0f | 0x40;
    bytes[8] = bytes[8] & 0x3f | 0x80;
    final hex = [
      for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    return [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
  });

  void _set(String id, PushStatus status) {
    if (_statuses[id] == status) return;
    _statuses[id] = status;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopWaiting();
    if (_started) {
      hosts.removeListener(_changed);
      preferences.removeListener(_changed);
    }
    unawaited(_events?.cancel());
    super.dispose();
  }
}
