import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:test/test.dart';

void main() {
  const confirmed = SshAccess.password(
    user: 'alice',
    password: 'super-secret-password',
    identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIkeyblob',
  );

  test('normalizes host case and default port 22', () {
    final a = SshPoolKey.tryFrom(host: 'Desk.Local', port: 0, login: confirmed);
    final b = SshPoolKey.tryFrom(
      host: 'desk.local',
      port: 22,
      login: confirmed,
    );
    expect(a, isNotNull);
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
  });

  test('returns null for unconfirmed or malformed host keys', () {
    expect(
      SshPoolKey.tryFrom(
        host: 'desk.local',
        port: 22,
        login: const SshAccess.password(user: 'alice', password: 'pw'),
      ),
      isNull,
    );
    expect(
      SshPoolKey.tryFrom(
        host: 'desk.local',
        port: 22,
        login: const SshAccess.password(
          user: 'alice',
          password: 'pw',
          identity: 'broken',
        ),
      ),
      isNull,
    );
  });

  test('isolates every credential and identity field', () {
    final base = SshPoolKey.tryFrom(
      host: 'desk.local',
      port: 22,
      login: confirmed,
    )!;
    final variants = <SshPoolKey>[
      SshPoolKey.tryFrom(host: 'other.local', port: 22, login: confirmed)!,
      SshPoolKey.tryFrom(host: 'desk.local', port: 2222, login: confirmed)!,
      SshPoolKey.tryFrom(
        host: 'desk.local',
        port: 22,
        login: const SshAccess.password(
          user: 'bob',
          password: 'super-secret-password',
          identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIkeyblob',
        ),
      )!,
      SshPoolKey.tryFrom(
        host: 'desk.local',
        port: 22,
        login: const SshAccess.password(
          user: 'alice',
          password: 'different-password',
          identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIkeyblob',
        ),
      )!,
      SshPoolKey.tryFrom(
        host: 'desk.local',
        port: 22,
        login: const SshAccess.password(
          user: 'alice',
          password: 'super-secret-password',
          identity: 'ssh-rsa AAAAC3NzaC1lZDI1NTE5AAAAIkeyblob',
        ),
      )!,
      SshPoolKey.tryFrom(
        host: 'desk.local',
        port: 22,
        login: const SshAccess.password(
          user: 'alice',
          password: 'super-secret-password',
          identity: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIother',
        ),
      )!,
    ];
    for (final variant in variants) {
      expect(variant, isNot(equals(base)));
    }
  });

  test('toString redacts host, port, user, and secret material', () {
    final key = SshPoolKey.tryFrom(
      host: 'desk.internal',
      port: 2201,
      login: confirmed,
    )!;
    final text = key.toString();
    expect(text, 'SshPoolKey(redacted)');
    expect(text, isNot(contains('desk.internal')));
    expect(text, isNot(contains('2201')));
    expect(text, isNot(contains('alice')));
    expect(text, isNot(contains('super-secret-password')));
    expect(text, isNot(contains('AAAAC3')));
  });
}
