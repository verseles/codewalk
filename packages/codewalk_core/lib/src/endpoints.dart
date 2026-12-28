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

  /// The harness is installed on the server and needs its own sign-in there.
  harnessSignedOut,
}

/// Why a server cannot be used, when the status alone cannot say.
enum EndpointDetail {
  /// The server's operating system is not one the harness runs on.
  unsupportedSystem,

  /// The server would end the harness's processes when the user disconnects.
  cannotKeepRunning,

  /// The harness's service is installed and not running. Opening the server
  /// starts it; a passive check does not.
  notStarted,

  /// The user turned the harness's service off in its own settings.
  serviceDisabled,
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
    this.detail,
    this.message,
    this.fromHarness = false,
  });
  final EndpointStatus status;

  /// With [EndpointStatus.authenticationRequired]: the refusal is worded as the
  /// harness words it, not just one any other service could give.
  final bool fromHarness;

  /// Set with [EndpointStatus.identityUnconfirmed] and
  /// [EndpointStatus.identityChanged].
  final EndpointIdentity? identity;

  /// More of why the server cannot be used: with
  /// [EndpointStatus.unsupportedPlatform] or [EndpointStatus.serviceUnavailable].
  final EndpointDetail? detail;

  /// What the harness's own program said when it could not start, short and
  /// without credentials.
  final String? message;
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

  /// This computer, reached without a network. The one address of its kind:
  /// what tells its servers apart is their harness.
  static final localEndpoint = Uri.parse('local://computer/');

  /// Whether the harness runs on the computer the app is on.
  bool get isLocal => endpoint.scheme == localEndpoint.scheme;

  /// [validateEndpoint] for an address of the same transport as [saved], or a
  /// web address without one: what a server speaks never changes, and older
  /// builds read every OpenCode server they find as a web address.
  static Uri validateLike(Uri uri, [Uri? saved]) {
    final valid = validateEndpoint(uri);
    if (_transport(valid) != _transport(saved)) {
      throw const FormatException('Another transport.');
    }
    return valid;
  }

  static String _transport(Uri? uri) => switch (uri?.scheme) {
    final scheme? when scheme == 'ssh' || scheme == 'local' => scheme,
    _ => 'web',
  };

  static Uri validateEndpoint(Uri uri) {
    if (uri.scheme == localEndpoint.scheme) {
      if (uri != localEndpoint && '$uri/' != '$localEndpoint') {
        throw const FormatException('Invalid endpoint.');
      }
      return localEndpoint;
    }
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
  /// [harnessKind] is the chosen harness of a new server, or the saved kind
  /// of an existing one; null follows the transport's default.
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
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
