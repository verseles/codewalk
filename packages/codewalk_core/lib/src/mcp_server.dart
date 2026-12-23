import 'values.dart';

enum McpServerStatus {
  connected,
  starting,

  /// Off, by the configuration or because someone disconnected it.
  disabled,
  failed,
  needsSignIn,
}

/// How a person can sign in to an MCP server.
enum McpSignInSupport {
  /// It has no sign-in of its own.
  none,

  /// In a browser, from this app.
  browser,

  /// Only on the server's computer: it asks for more than a browser, or signs
  /// in an identity that other services share.
  elsewhere,
}

/// A stored sign-in of an MCP server; it holds no secret.
final class McpAccount {
  McpAccount({required this.id, Iterable<String> sharedWith = const []})
    : sharedWith = List.unmodifiable(sharedWith);

  final String id;

  /// What else is known to use this same sign-in, by name. The harness may
  /// not tell all of it.
  final List<String> sharedWith;
}

/// An MCP server configured for a project (#698).
final class McpServer {
  McpServer({
    required this.name,
    this.title,
    required this.status,
    this.problem,
    this.signIn = McpSignInSupport.none,
    Iterable<McpAccount> accounts = const [],
  }) : accounts = List.unmodifiable(accounts);

  /// Its key in the configuration.
  final String name;

  /// The name it gives itself while connected.
  final String? title;
  final OpenValue<McpServerStatus> status;

  /// Why it failed or needs a sign-in, redacted.
  final String? problem;
  final McpSignInSupport signIn;
  final List<McpAccount> accounts;
}

/// One sign-in in progress on the server. The browser returns to an address
/// of the server's own computer, which a browser elsewhere cannot load.
final class McpSignInAttempt {
  const McpSignInAttempt({
    required this.id,
    required this.service,
    required this.authorization,
    required this.lifetime,
    required this.takesReturnAddress,
    this.notice,
  });

  final String id;

  /// What the sign-in belongs to, in the harness's own terms.
  final String service;

  /// The page to open in a browser.
  final Uri authorization;

  /// How long the server waits for it.
  final Duration lifetime;

  /// Whether the address the browser ended at can be handed over instead.
  final bool takesReturnAddress;

  /// Words the service wants shown before signing in.
  final String? notice;

  static const _longestAddress = 8 * 1024;

  /// Whether [address] looks like the one the browser returns to at the end
  /// of this sign-in. It may hold a one-time code: it is only read here, and
  /// no error tells of it.
  bool accepts(String address) {
    if (!takesReturnAddress || address.length > _longestAddress) return false;
    try {
      final uri = Uri.tryParse(address.trim());
      if (uri == null ||
          !{'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty) {
        return false;
      }
      final query = uri.queryParameters;
      final state = authorization.queryParameters['state'];
      return (query.containsKey('code') || query.containsKey('error')) &&
          (state == null || query['state'] == state);
    } on Object {
      return false;
    }
  }

  /// Without the address, whose query identifies the sign-in.
  @override
  String toString() => 'McpSignInAttempt(redacted)';
}

enum McpSignInState {
  pending,
  complete,
  failed,
  expired,

  /// The server no longer knows it.
  gone,
}
