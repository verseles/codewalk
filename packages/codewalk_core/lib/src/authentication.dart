import 'endpoints.dart';

enum EndpointAuthKind {
  password,
  paired,

  /// An SSH sign-in with the server identity the user confirmed; the adapter
  /// that connects over SSH writes and reads it.
  sshLogin,
}

/// Secret-bearing values never stringify their credential material.
final class EndpointCredential {
  EndpointCredential({
    required this.kind,
    required this.secret,
    DateTime? expiresAt,
  }) : expiresAt = expiresAt?.toUtc() {
    if (secret.isEmpty ||
        secret.length > 16384 ||
        secret.runes.any((c) => c < 32 || c == 127) ||
        (kind == EndpointAuthKind.password && expiresAt != null)) {
      throw const FormatException('Invalid endpoint credential.');
    }
  }
  final EndpointAuthKind kind;
  final String secret;
  final DateTime? expiresAt;
  bool matches(EndpointCredential? other) =>
      other != null &&
      kind == other.kind &&
      secret == other.secret &&
      expiresAt == other.expiresAt;
  @override
  String toString() => 'EndpointCredential(${kind.name}, redacted)';
}

/// The challenge is opaque here; its wire syntax belongs to the adapter.
final class PairingCandidate {
  PairingCandidate({
    required Uri endpoint,
    required this.challenge,
    Iterable<Uri> alternatives = const [],
  }) : endpoints = List.unmodifiable({
         for (final address in [endpoint, ...alternatives])
           EndpointProfile.validateEndpoint(address),
       }) {
    if (challenge.isEmpty || challenge.length > 128) {
      throw const FormatException('Invalid pairing challenge.');
    }
  }

  /// Every address the same server was offered at, the preferred one first.
  final List<Uri> endpoints;
  Uri get endpoint => endpoints.first;
  final String challenge;

  /// The same challenge at one of [endpoints].
  PairingCandidate at(Uri endpoint) {
    if (!endpoints.contains(endpoint)) {
      throw ArgumentError('Not an address of this candidate.');
    }
    return PairingCandidate(endpoint: endpoint, challenge: challenge);
  }

  @override
  String toString() => 'PairingCandidate(redacted)';
}

enum PairingStatus {
  ready,
  rejected,
  invalidInput,
  verificationFailed,
  renewalUnavailable,
  unreachable,
  uncertain,
  cancelled,
  unsupportedPlatform,
}

final class PairingResult {
  const PairingResult(
    this.status, {
    this.credential,
    this.assessment,
    this.endpoint,
  });
  final PairingStatus status;

  /// The address that was used, when the candidate had to be checked first.
  final Uri? endpoint;
  // A received credential can be rechecked without consuming a challenge twice.
  final EndpointCredential? credential;
  final EndpointAssessment? assessment;
  bool get canSave =>
      status == PairingStatus.ready &&
      credential != null &&
      assessment?.canUse == true;
  @override
  String toString() => 'PairingResult(${status.name})';
}

abstract interface class PairingTask {
  Future<PairingResult> get result;
  void cancel();
}

abstract interface class EndpointPairing {
  PairingCandidate? parse(String input);
  PairingTask redeem(PairingCandidate candidate);
  PairingTask renew(Uri endpoint, EndpointCredential credential);
}

enum QrInputFailure { unavailable, unreadable, tooLarge, noCode, timedOut }

final class QrInputException implements Exception {
  const QrInputException(this.failure);
  final QrInputFailure failure;
  @override
  String toString() => 'QrInputException(${failure.name})';
}

abstract interface class QrInputTask {
  Future<String?> get result;
  void cancel();
}

abstract interface class QrInput {
  bool get cameraAvailable;
  QrInputTask image();
  QrInputTask camera();
}
