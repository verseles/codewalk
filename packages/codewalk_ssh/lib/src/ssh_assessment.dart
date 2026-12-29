import 'package:codewalk_core/codewalk_core.dart';

import 'ssh_connection.dart';

/// What a failed connection says of the endpoint.
EndpointAssessment sshAssessment(SshException error) {
  final identity = switch (error) {
    SshException(:final hostKey?, :final fingerprint?) => EndpointIdentity(
      fingerprint: fingerprint,
      proof: '$hostKey',
    ),
    _ => null,
  };
  return EndpointAssessment(switch (error.failure) {
    SshFailure.unreachable ||
    SshFailure.disconnected => EndpointStatus.unreachable,
    SshFailure.unknownHostKey => EndpointStatus.identityUnconfirmed,
    SshFailure.changedHostKey => EndpointStatus.identityChanged,
    SshFailure.invalidPrivateKey ||
    SshFailure.passphraseNeeded => EndpointStatus.credentialUnusable,
    SshFailure.refusedLogin => EndpointStatus.authenticationRequired,
    SshFailure.channelRefused => EndpointStatus.serviceUnavailable,
  }, identity: identity);
}
