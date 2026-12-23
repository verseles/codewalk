import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'tool_test_data.dart' show PrivateToolFields;

/// Contract-derived (`plan/12` §6): every 2.0.22 `Session.StructuredError`
/// type and its category; null is an interruption without a card. These are
/// schema-derived, not observed: only `provider.auth` and
/// `provider.invalid-output` are captured (B, C and E replays).
const _types = <String, ErrorKind?>{
  'provider.rate-limit': ErrorKind.rateLimit,
  'provider.quota': ErrorKind.quota,
  'provider.auth': ErrorKind.auth,
  'provider.content-filter': ErrorKind.contentFilter,
  'provider.transport': ErrorKind.network,
  'provider.timeout': ErrorKind.network,
  'provider.internal': ErrorKind.provider,
  'provider.invalid-output': ErrorKind.provider,
  'provider.invalid-request': ErrorKind.provider,
  'provider.unsupported-operation': ErrorKind.provider,
  'provider.no-route': ErrorKind.provider,
  'provider.unknown': ErrorKind.provider,
  'provider.error': ErrorKind.provider,
  'aborted': null,
  'permission.rejected': ErrorKind.permissionRejected,
  'tool.execution': ErrorKind.toolFailure,
  'tool.unknown': ErrorKind.toolFailure,
  'tool.input-json': ErrorKind.toolFailure,
  'tool.result-missing': ErrorKind.toolFailure,
  'compaction.failed': ErrorKind.contextOverflow,
  'compaction.interrupted': ErrorKind.contextOverflow,
  'compaction.unavailable': ErrorKind.contextOverflow,
  'unknown': ErrorKind.unknown,
};

void main() {
  test('every 2.0.22 type maps to one category and one action', () {
    expect(_types, hasLength(23));
    for (final MapEntry(key: type, value: kind) in _types.entries) {
      final error = openCodeErrorInfo(type, 'Reported.');
      expect(error.rawType, type);
      expect(error.rawMessage, 'Reported.');
      expect(error.retryable, isFalse, reason: type);
      expect(error.retryAt, isNull, reason: type);
      expect(error.details, isNull, reason: type);
      expect(openCodeErrorHasCard(type), kind != null, reason: type);
      if (kind == null) {
        expect(error.kind.known, ErrorKind.unknown);
        expect(error.action, isNull);
      } else {
        expect(error.kind.known, kind, reason: type);
        expect(error.action!.known, ErrorAction.changeModel, reason: type);
      }
    }
  });

  test('an unrecognized type is unknown, never guessed from its text', () {
    for (final type in [
      'provider.future',
      'Provider.Auth',
      ' provider.auth',
      'auth',
      'rate-limit',
    ]) {
      final error = openCodeErrorInfo(type, 'HTTP 429 quota exceeded');
      expect(error.kind.known, ErrorKind.unknown, reason: type);
      expect(error.action!.known, ErrorAction.changeModel);
      expect(openCodeErrorHasCard(type), isTrue);
    }
  });

  test('the message is bounded in UTF-8 bytes on a code point', () {
    const limit = openCodeErrorMessageLimit;
    expect(limit, 8 * 1024);
    final exact = openCodeErrorInfo('unknown', 'a' * limit);
    expect(exact.rawMessage, hasLength(limit));
    expect(exact.details, isNull);
    final over = openCodeErrorInfo('unknown', 'a' * (limit + 1));
    expect(over.rawMessage, hasLength(limit));
    expect(over.details!.value, {'messageTruncated': true});
    final emoji = openCodeErrorInfo('unknown', 'a${'😀' * 2048}');
    expect(utf8.encode(emoji.rawMessage), hasLength(limit - 3));
    expect(emoji.rawMessage.runes.last, '😀'.runes.single);
    final empty = openCodeErrorInfo('unknown', null);
    expect(empty.rawMessage, '');
    expect(empty.details, isNull);
  });

  test('a credential is redacted, also where the bound cuts it', () {
    final bearer = openCodeErrorInfo(
      'provider.auth',
      'Denied. Authorization: Bearer abc.def.ghi',
    );
    expect(bearer.rawMessage, 'Denied. Authorization: Bearer [redacted]');
    expect(bearer.details!.value, {'messageRedacted': true});
    final crossing = openCodeErrorInfo(
      'provider.auth',
      '${'x' * (openCodeErrorMessageLimit - 30)} '
          'Authorization: Bearer secret-token-value-123',
    );
    expect(crossing.rawMessage, isNot(contains('secret')));
    expect(crossing.rawMessage, isNot(contains('token-value')));
    expect(utf8.encode(crossing.rawMessage).length <= 8 * 1024, isTrue);
  });

  test('OpenCode 2.3+ provider limit error types map to quota', () {
    for (final type in [
      'provider.free-limit',
      'provider.go-limit',
      'provider.go-active',
      'provider.chatgpt-limit',
      'provider.chatgpt-workspace-limit',
      'provider.budget-limit',
      'provider.model-budget-limit',
    ]) {
      final error = openCodeErrorInfo(type, 'Limit reached.');
      expect(error.kind.known, ErrorKind.quota, reason: type);
      expect(error.action?.known, ErrorAction.changeModel, reason: type);
      expect(openCodeErrorHasCard(type), isTrue, reason: type);
    }
  });

  test('a Go subscription that ended reads as a refused plan', () {
    final error = openCodeErrorInfo('provider.go-access', 'Go has ended.');
    expect(error.kind.known, ErrorKind.auth);
    expect(error.action?.known, ErrorAction.changeModel);
  });

  group('when use is released (#683)', () {
    final recorded = DateTime.utc(2026, 10, 25, 14, 30);
    const reset = '2026-11-01T00:00:00.000Z';
    DateTime? at(
      String type, {
      Object? body,
      Object? wait,
      Map<String, Object?> extra = const {},
    }) => openCodeRetryAt(type, {
      'type': type,
      if (body != null)
        'response': {'body': body is String ? body : jsonEncode(body)},
      'retryAfterMs': ?wait,
      ...extra,
    }, recorded.millisecondsSinceEpoch);

    const consoleLimits = [
      'provider.go-limit',
      'provider.budget-limit',
      'provider.model-budget-limit',
    ];

    test('a Console limit takes the reset its body names, in any envelope', () {
      for (final type in consoleLimits) {
        for (final body in [
          {
            'type': 'error',
            'error': {'type': 'BudgetLimitError', 'message': 'Reached.'},
            'metadata': {'coverage': 'models', 'resetsAt': reset},
          },
          // Google clients get Google's envelope.
          {
            'error': {
              'code': 429,
              'details': [
                {
                  'reason': 'BudgetLimitError',
                  'metadata': {'coverage': 'all', 'resetsAt': reset},
                },
              ],
            },
          },
        ]) {
          expect(
            at(type, body: body, wait: 60000),
            DateTime.utc(2026, 11),
            reason: type,
          );
        }
        // An offset is a zone too.
        expect(
          at(type, body: {'resetsAt': '2026-11-01T02:00:00+02:00'}),
          DateTime.utc(2026, 11),
        );
      }
    });

    test('a real Go limit names no date: its wait counts from the record', () {
      // The body of upstream's Go refusal (`core/test/session-error.test.ts`).
      final body = {
        'type': 'error',
        'error': {
          'type': 'GoUsageLimitError',
          'message': 'Go usage limit exceeded',
        },
        'metadata': {'workspace': 'wrk_go_limit', 'limitName': '5 hour'},
      };
      expect(
        at('provider.go-limit', body: body, wait: 120000),
        DateTime.utc(2026, 10, 25, 14, 32),
      );
      expect(at('provider.go-limit', body: body), isNull);
    });

    test('a refused Go plan names its return only while it is paused', () {
      Object body(String reason) => {
        'metadata': {'reason': reason, 'resumesAt': reset},
      };
      expect(
        at('provider.go-access', body: body('paused')),
        DateTime.utc(2026, 11),
      );
      for (final reason in ['none', 'upcoming', 'lapsed', 'ended']) {
        expect(
          at('provider.go-access', body: body(reason), wait: 60000),
          isNull,
          reason: reason,
        );
      }
      // The two dates never stand in for each other.
      expect(
        at(
          'provider.go-access',
          body: {
            'metadata': {'reason': 'paused', 'resetsAt': reset},
          },
        ),
        isNull,
      );
      expect(at('provider.go-limit', body: body('paused')), isNull);
    });

    test('other providers\' limits take the wait and keep the body unread', () {
      for (final type in [
        'provider.rate-limit',
        'provider.quota',
        'provider.chatgpt-limit',
        'provider.chatgpt-workspace-limit',
      ]) {
        expect(
          openCodeRetryAt(
            type,
            PrivateToolFields(
              {
                'type': type,
                'retryAfterMs': 45000,
                'response': {'body': '{"resetsAt":"$reset"}'},
              },
              {'response'},
            ),
            recorded.millisecondsSinceEpoch,
          ),
          recorded.add(const Duration(seconds: 45)),
          reason: type,
        );
      }
    });

    test('the free tier and every other error tell no time', () {
      for (final type in [
        // Console jitters the free tier's wait on purpose.
        'provider.free-limit',
        'provider.go-active',
        'provider.internal',
        'provider.auth',
        'provider.future',
        'aborted',
      ]) {
        expect(
          at(
            type,
            body: {'resetsAt': reset, 'resumesAt': reset, 'reason': 'paused'},
            wait: 60000,
          ),
          isNull,
          reason: type,
        );
      }
    });

    test('an odd date falls back to the wait, and an odd wait to nothing', () {
      const type = 'provider.go-limit';
      for (final body in <Object>[
        {'resetsAt': '2026-11-01T00:00:00.000'}, // No zone.
        {'resetsAt': '2026-10-25T14:30:00.000Z'}, // Not after the record.
        {'resetsAt': '2027-10-27T14:30:00.000Z'}, // Over 366 days later.
        {'resetsAt': 1793491200000},
        {'resetsAt': 'soon, says the provider'},
        '{"resetsAt":"$reset"}${' ' * (64 * 1024)}', // Too large.
        'not json',
      ]) {
        expect(at(type, body: body), isNull, reason: '$body');
        expect(
          at(type, body: body, wait: 60000),
          recorded.add(const Duration(minutes: 1)),
        );
      }
      for (final response in [
        null,
        7,
        const {'body': 7},
        const <String, Object?>{},
      ]) {
        expect(at(type, extra: {'response': response}), isNull);
      }
      const day = Duration.millisecondsPerDay;
      for (final wait in <Object>[
        0,
        -1,
        '60000',
        45 * day + 1,
        double.infinity,
      ]) {
        expect(at(type, wait: wait), isNull, reason: '$wait');
      }
      // A monthly window can be weeks away.
      expect(at(type, wait: 25 * day), recorded.add(const Duration(days: 25)));
    });

    test('a record without a usable time tells nothing', () {
      for (final time in <num>[0, -1, 253402300800001, double.nan]) {
        expect(
          openCodeRetryAt('provider.quota', {'retryAfterMs': 1000}, time),
          isNull,
          reason: '$time',
        );
      }
    });
  });
}
