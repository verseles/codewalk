import 'authentication.dart';

enum EndpointStatus {
  compatible,
  belowMinimum,
  legacyServer,
  authenticationRequired,
  serviceStarting,
  serviceStopping,
  serviceFailed,
  serviceUnavailable,
  unrecognized,
  unreachable,
  cancelled,
  unsupportedPlatform,

  /// Reached over SSH, which a browser cannot open.
  sshUnsupported,

  /// Nobody confirmed yet that this is the user's server:
  /// [EndpointAssessment.identity] is what to compare.
  identityUnconfirmed,

  /// Not the server the user confirmed.
  identityChanged,

  /// The sign-in itself cannot be used, such as a key that does not open.
  credentialUnusable,

  /// The machine answers, and the harness is not installed there.
  harnessMissing,
}

/// What a server proves to be, for the user to confirm once.
final class EndpointIdentity {
  const EndpointIdentity({required this.fingerprint, required this.proof});

  /// Short, as the user can read it on the server.
  final String fingerprint;

  /// What the adapter compares from then on.
  final String proof;
}

final class EndpointAssessment {
  const EndpointAssessment(
    this.status, {
    this.version,
    this.retryAt,
    this.retryDeferred = false,
    this.identity,
  });
  final EndpointStatus status;

  /// Set with [EndpointStatus.identityUnconfirmed] and
  /// [EndpointStatus.identityChanged].
  final EndpointIdentity? identity;
  final String? version;
  final DateTime? retryAt;
  final bool retryDeferred;
  bool get canUse => status == EndpointStatus.compatible;
}

/// No credential, native DTO, server-published URL, or port rewrite is stored.
final class EndpointProfile {
  EndpointProfile({
    required this.id,
    required this.label,
    required Uri endpoint,
    this.bindingRevision = 0,
    this.harnessKind,
  }) : endpoint = validateEndpoint(endpoint) {
    if (!RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(id) ||
        label.trim().isEmpty ||
        label.length > 160 ||
        label.runes.any((c) => c < 32 || c == 127) ||
        bindingRevision < 0 ||
        bindingRevision > maxBindingRevision ||
        (harnessKind != null && !isHarnessKind(harnessKind!))) {
      throw const FormatException('Invalid profile identity or label.');
    }
  }

  /// A stable harness key such as the adapter id; never a display name.
  static bool isHarnessKind(String value) =>
      RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(value);
  final String id;
  final String label;
  final Uri endpoint;
  static const maxBindingRevision = 0x7fffffff;

  /// Changes only when the saved endpoint URL changes, including A–B–A.
  final int bindingRevision;

  /// The harness chosen when the server was added, fixed for its lifetime
  /// and so not part of [sameBinding]. Null marks a profile saved before that
  /// choice existed; the app's
  /// `HarnessOptions.defaultKind` resolves it (#504).
  final String? harnessKind;

  bool sameBinding(EndpointProfile other) =>
      id == other.id &&
      endpoint == other.endpoint &&
      bindingRevision == other.bindingRevision;

  /// [validateEndpoint] for an address of the same transport as [saved], or a
  /// web address without one: what a server speaks never changes, and older
  /// builds read every OpenCode server they find as a web address.
  static Uri validateLike(Uri uri, [Uri? saved]) {
    final valid = validateEndpoint(uri);
    if ((valid.scheme == 'ssh') != (saved?.scheme == 'ssh')) {
      throw const FormatException('Another transport.');
    }
    return valid;
  }

  static Uri validateEndpoint(Uri uri) {
    final ssh = uri.scheme == 'ssh';
    if (ssh && !uri.hasPort) uri = uri.replace(port: 22);
    if (!(ssh || {'http', 'https'}.contains(uri.scheme)) ||
        (ssh && !{'', '/'}.contains(uri.path)) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port <= 0 ||
        uri.port > 65535 ||
        uri.toString().length > 2048) {
      throw const FormatException('Invalid endpoint.');
    }
    for (final part in uri.pathSegments) {
      var value = part;
      for (var depth = 0; depth < 16; depth++) {
        if (value.split(RegExp(r'[/\\]')).any((p) => p == '.' || p == '..')) {
          throw const FormatException('Invalid endpoint path.');
        }
        if (!RegExp(r'%[0-9a-fA-F]{2}').hasMatch(value)) break;
        value = Uri.decodeComponent(value);
        if (depth == 15) throw const FormatException('Invalid endpoint path.');
      }
    }
    return uri.replace(
      path: uri.path.endsWith('/') ? uri.path : '${uri.path}/',
    );
  }
}

abstract interface class EndpointProbeTask {
  Future<EndpointAssessment> get result;
  void cancel();
}

abstract interface class EndpointProber {
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
  });
}

/// A repository that may answer without some servers it could not read.
abstract interface class PartialProfileRepository {
  /// Whether the last load left any out.
  bool get partial;
}

abstract interface class EndpointProfileRepository {
  Future<List<EndpointProfile>> load();
  Future<EndpointProfile> updateProfile(
    EndpointProfile expected, {
    required String label,
    required Uri endpoint,
  });
  Future<void> save(EndpointProfile profile, String secret);
  Future<String?> readSecret(EndpointProfile profile);
  Future<EndpointCredential?> readCredential(EndpointProfile profile);
  Future<void> saveCredential(
    EndpointProfile profile,
    EndpointCredential credential,
  );
  Future<void> replaceCredential(
    EndpointProfile profile,
    EndpointCredential credential, {
    required EndpointCredential? expected,
  });
  Future<void> remove(EndpointProfile profile);
}
