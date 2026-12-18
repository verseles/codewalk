import 'package:codewalk_core/codewalk_core.dart';

class MemoryProfiles implements EndpointProfileRepository {
  final profiles = <EndpointProfile>[];
  final secrets = <String, String>{};
  final credentials = <String, EndpointCredential>{};
  bool failSave = false;
  bool failLoad = false;
  final retired = <String>{};

  @override
  Future<EndpointProfile> updateProfile(
    EndpointProfile expected, {
    required String label,
    required Uri endpoint,
  }) async {
    final index = profiles.indexWhere((profile) => profile.id == expected.id);
    if (failSave ||
        index < 0 ||
        !profiles[index].sameBinding(expected) ||
        profiles[index].label != expected.label) {
      throw StateError('controlled stale profile edit');
    }
    final next = EndpointProfile(
      id: expected.id,
      label: label,
      endpoint: endpoint,
      bindingRevision:
          expected.bindingRevision +
          (EndpointProfile.validateEndpoint(endpoint) == expected.endpoint
              ? 0
              : 1),
      harnessKind: profiles[index].harnessKind,
    );
    profiles[index] = next;
    return next;
  }

  @override
  Future<List<EndpointProfile>> load() async {
    if (failLoad) throw StateError('controlled catalog read failure');
    return List.of(profiles);
  }

  @override
  Future<void> save(EndpointProfile profile, String secret) async {
    if (failSave || retired.contains(profile.id)) {
      throw StateError('controlled persistence failure');
    }
    profiles.add(profile);
    secrets[profile.id] = secret;
  }

  @override
  Future<String?> readSecret(EndpointProfile profile) async =>
      secrets[profile.id];
  @override
  Future<EndpointCredential?> readCredential(EndpointProfile profile) async =>
      credentials[profile.id] ??
      (secrets[profile.id] == null
          ? null
          : EndpointCredential(
              kind: EndpointAuthKind.password,
              secret: secrets[profile.id]!,
            ));
  @override
  Future<void> saveCredential(
    EndpointProfile profile,
    EndpointCredential credential,
  ) async {
    await save(profile, credential.secret);
    credentials[profile.id] = credential;
  }

  @override
  Future<void> replaceCredential(
    EndpointProfile profile,
    EndpointCredential credential, {
    required EndpointCredential? expected,
  }) async {
    final old = await readCredential(profile);
    if (failSave || !(old == null ? expected == null : old.matches(expected))) {
      throw StateError('controlled replacement failure');
    }
    credentials[profile.id] = credential;
    secrets[profile.id] = credential.secret;
  }

  @override
  Future<void> remove(EndpointProfile profile) async {
    retired.add(profile.id);
    profiles.removeWhere((p) => p.id == profile.id);
    secrets.remove(profile.id);
    credentials.remove(profile.id);
  }
}

class FakeProber implements EndpointProber {
  EndpointAssessment assessment = const EndpointAssessment(
    EndpointStatus.compatible,
    version: '2.0.22',
  );
  final tasks = <FakeProbeTask>[];
  final kinds = <String?>[];
  Future<EndpointAssessment>? pendingResult;
  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    kinds.add(harnessKind);
    final task = FakeProbeTask(pendingResult ?? Future.value(assessment));
    tasks.add(task);
    return task;
  }
}

class FakeProbeTask implements EndpointProbeTask {
  FakeProbeTask(this.result);
  @override
  final Future<EndpointAssessment> result;
  bool cancelled = false;
  @override
  void cancel() {
    cancelled = true;
  }
}
