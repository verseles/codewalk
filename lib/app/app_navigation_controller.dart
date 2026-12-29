import 'package:flutter/foundation.dart';

/// A link requests navigation; it does not establish a connection or session.
sealed class PendingNavigationIntent {
  const PendingNavigationIntent();
}

final class PairingNavigationIntent extends PendingNavigationIntent {
  const PairingNavigationIntent();

  @override
  String toString() => 'PairingNavigationIntent';
}

/// Native identifiers remain opaque until a profile supplies harness identity.
final class SessionNavigationIntent extends PendingNavigationIntent {
  const SessionNavigationIntent({required this.host, required this.session});

  final String host;
  final String session;

  @override
  String toString() => 'SessionNavigationIntent';
}

final class UnsupportedNavigationIntent extends PendingNavigationIntent {
  const UnsupportedNavigationIntent();

  @override
  String toString() => 'UnsupportedNavigationIntent';
}

class AppNavigationController extends ChangeNotifier {
  PendingNavigationIntent? _pending;
  Uri? _pairingLink;
  bool _disposed = false;
  int _pairingRevision = 0;
  int get pairingRevision => _pairingRevision;

  PendingNavigationIntent? get pendingIntent => _pending;
  bool get isDisposed => _disposed;

  /// Produces a credential-free route while keeping pairing data only in memory.
  String prepareLink(Uri link) {
    _pairingLink = null;
    final List<String> segments;
    try {
      segments = link.pathSegments;
    } on FormatException {
      return _unsupportedLink();
    }
    final custom = link.scheme == 'codewalk';
    final local = link.scheme.isEmpty && !link.hasAuthority;
    final pairing =
        (custom && link.host == 'pair' && segments.isEmpty) ||
        (local && link.path == '/pair');
    if (pairing &&
        !link.hasFragment &&
        link.userInfo.isEmpty &&
        !link.hasPort) {
      _pairingLink = link;
      _pairingRevision++;
      _pending = const PairingNavigationIntent();
      notifyListeners();
      return '/pair';
    }

    final sessionSegments = custom && link.host == 's'
        ? segments
        : local && segments.length == 3 && segments.first == 's'
        ? segments.skip(1).toList()
        : const <String>[];
    if ((custom || local) &&
        sessionSegments.length == 2 &&
        sessionSegments.every(_validIdentifier) &&
        !link.hasQuery &&
        !link.hasFragment &&
        link.userInfo.isEmpty &&
        !link.hasPort) {
      _pending = SessionNavigationIntent(
        host: sessionSegments[0],
        session: sessionSegments[1],
      );
      notifyListeners();
      return Uri(pathSegments: ['', 's', ...sessionSegments]).toString();
    }

    // A Settings section, as a read-aloud failure's Settings button opens:
    // its one name, the tab a link inside the app names (#667), and nothing
    // else. A query that cannot be decoded is no link of the app.
    final List<String>? section;
    final List<String>? tab;
    final Map<String, List<String>> query;
    try {
      query = link.queryParametersAll;
      section = query['section'];
      tab = query['tab'];
    } on FormatException {
      return _unsupportedLink();
    }
    if (local &&
        link.path == '/settings' &&
        section != null &&
        section.length == 1 &&
        RegExp(r'^[a-zA-Z]{1,40}$').hasMatch(section.single) &&
        (query.length == 1 || (query.length == 2 && tab?.length == 1)) &&
        RegExp(r'^[a-z-]{0,40}$').hasMatch(tab?.single ?? '') &&
        !link.hasFragment) {
      if (_pending is! SessionNavigationIntent) _pending = null;
      notifyListeners();
      return Uri(
        path: '/settings',
        queryParameters: {'section': section.single, 'tab': ?tab?.single},
      ).toString();
    }

    if (local &&
        const [
          '/',
          '/hosts',
          '/sessions',
          '/settings',
          '/setup',
        ].contains(link.path) &&
        !link.hasQuery &&
        !link.hasFragment) {
      if (_pending is! SessionNavigationIntent) _pending = null;
      notifyListeners();
      return link.path;
    }

    return _unsupportedLink();
  }

  String _unsupportedLink() {
    _pending = const UnsupportedNavigationIntent();
    notifyListeners();
    return '/unsupported';
  }

  /// Future pairing consumers take the original link once, without persisting it.
  Uri? consumePairingLink() {
    final link = _pairingLink;
    _pairingLink = null;
    return link;
  }

  static bool _validIdentifier(String value) =>
      value.isNotEmpty && !value.runes.any((c) => c < 0x20 || c == 0x7f);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pairingLink = null;
    _pending = null;
    super.dispose();
  }
}
