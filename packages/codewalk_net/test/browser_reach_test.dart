import 'package:codewalk_net/src/browser_reach.dart';
import 'package:test/test.dart';

BrowserReach reach(
  String endpoint, {
  String page = 'https://codewalk.verseles.com/',
  bool lna = true,
}) => browserReachFor(
  page: Uri.parse(page),
  endpoint: Uri.parse(endpoint),
  localNetworkAccess: lna,
);

void main() {
  test('an HTTPS endpoint or an HTTP page is reached directly', () {
    expect(reach('https://example.com:4096'), BrowserReach.direct);
    expect(
      reach('http://192.168.1.5:4096', page: 'http://localhost:8080/'),
      BrowserReach.direct,
    );
  });

  test('plain HTTP on this machine is loopback from an HTTPS page', () {
    for (final host in [
      'localhost',
      'app.localhost',
      '127.0.0.1',
      '127.8.9.10',
      '[::1]',
      '[0:0:0:0:0:0:0:1]',
    ]) {
      expect(reach('http://$host:4096'), BrowserReach.loopback, reason: host);
    }
  });

  test('plain HTTP on a private address needs Local Network Access', () {
    for (final host in [
      '10.0.0.2',
      '172.16.0.1',
      '172.31.255.1',
      '192.168.0.9',
      '169.254.1.1',
      '100.64.0.1',
      '100.127.255.254',
      '[fd12::1]',
      '[FC00::1]',
      '[fe80::1]',
      '[febf::1]',
      '[::ffff:192.168.1.5]',
    ]) {
      expect(reach('http://$host:4096'), BrowserReach.local, reason: host);
      expect(
        reach('http://$host:4096', lna: false),
        BrowserReach.blocked,
        reason: host,
      );
    }
  });

  test('plain HTTP anywhere else is blocked as mixed content', () {
    for (final host in [
      'example.com',
      '172.32.0.1',
      '8.8.8.8',
      'my-pc',
      '[2001:db8::1]',
      // Hostnames are never assumed private.
      'nas.local',
      '100.128.0.1',
      '100.63.255.255',
      // Spellings a browser parses differently fail closed.
      '0127.0.0.1',
      '010.0.0.1',
      '127.1',
      '[fec0::1]',
      '[::ffff:8.8.8.8]',
      // Only 127/8 and ::1 are trustworthy loopback, not a mapped 127.x.
      '[::ffff:127.0.0.1]',
    ]) {
      expect(reach('http://$host:4096'), BrowserReach.blocked, reason: host);
    }
  });
}
