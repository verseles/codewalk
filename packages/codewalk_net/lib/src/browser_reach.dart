/// How a browser page can reach an endpoint before any request is sent.
enum BrowserReach {
  /// Same scheme rules as any request: an HTTPS endpoint, or an HTTP page.
  direct,

  /// Plain HTTP on this machine (`localhost`, `127.0.0.0/8`, `::1`), which
  /// browsers treat as potentially trustworthy from an HTTPS page; Chromium
  /// may ask for loopback network access.
  loopback,

  /// Plain HTTP on a private address literal from an HTTPS page, the
  /// 100.64.0.0/10 shared space included. Only Chromium's
  /// Local Network Access lets it through, with `targetAddressSpace: local`
  /// and the user's permission.
  local,

  /// Plain HTTP that the browser would block as mixed content: no request is
  /// sent, so nothing about the server is learnt.
  blocked,
}

/// Classifies [endpoint] for a page at [page]. [localNetworkAccess] says
/// whether the browser supports Chromium's Local Network Access request
/// option. Only `localhost` names and IP literals are classified; any other
/// hostname, `.local` included, is never assumed private, and a literal is
/// read strictly so that a spelling a browser would parse differently
/// (`0127.0.0.1` is octal there) fails closed as blocked.
BrowserReach browserReachFor({
  required Uri page,
  required Uri endpoint,
  required bool localNetworkAccess,
}) {
  if (page.scheme != 'https' || endpoint.scheme == 'https') {
    return BrowserReach.direct;
  }
  final host = endpoint.host.toLowerCase();
  if (host == 'localhost' || host.endsWith('.localhost')) {
    return BrowserReach.loopback;
  }
  final address = _ipv4(host) ?? _ipv6(host);
  return switch (address) {
    _Address.loopback => BrowserReach.loopback,
    _Address.private when localNetworkAccess => BrowserReach.local,
    _ => BrowserReach.blocked,
  };
}

enum _Address { loopback, private, other }

final _octet = RegExp(r'^(0|[1-9][0-9]{0,2})$');

_Address? _ipv4(String host) {
  final parts = host.split('.');
  if (parts.length != 4 || !parts.every(_octet.hasMatch)) return null;
  final octets = parts.map(int.parse).toList();
  if (octets.any((octet) => octet > 255)) return null;
  return _classifyIpv4(octets);
}

_Address _classifyIpv4(List<int> octets) {
  final [a, b, _, _] = octets;
  if (a == 127) return _Address.loopback;
  final private =
      a == 10 ||
      (a == 100 && b >= 64 && b <= 127) || // shared space, as Tailscale uses
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254);
  return private ? _Address.private : _Address.other;
}

_Address? _ipv6(String host) {
  final bare = host.startsWith('[') && host.endsWith(']')
      ? host.substring(1, host.length - 1)
      : host;
  if (!bare.contains(':')) return null;
  final List<int> bytes;
  try {
    bytes = Uri.parseIPv6Address(bare);
  } on FormatException {
    return _Address.other;
  }
  if (bytes.take(15).every((byte) => byte == 0) && bytes[15] == 1) {
    return _Address.loopback;
  }
  // An IPv4-mapped address (::ffff:a.b.c.d) is in its IPv4 address's
  // space, but only 127/8 and ::1 count as trustworthy loopback, so a
  // mapped loopback address is blocked like any other plain HTTP.
  if (bytes.take(10).every((byte) => byte == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff) {
    final mapped = _classifyIpv4(bytes.sublist(12));
    return mapped == _Address.loopback ? _Address.other : mapped;
  }
  final uniqueLocal = bytes[0] & 0xfe == 0xfc; // fc00::/7
  final linkLocal = bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80; // fe80::/10
  return uniqueLocal || linkLocal ? _Address.private : _Address.other;
}
