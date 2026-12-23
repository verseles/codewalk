import 'dart:async';

import 'package:codewalk/shared/sessions/session_title.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'fakes.dart';
import 'title_fakes.dart';

void main() {
  final row = CatalogSource(profile('a')).row('one');
  final ref = row.info.ref;
  final never = Completer<void>().future;

  Map<String, Object?> marked(SessionTitleMark mark) =>
      openCodeMergeTitleMark({'plugin': 1}, 'ses_one', mark)!;

  /// Ends a turn: the reply to the message `msg_<n>`.
  Future<SessionTitleOutcome> turn(
    TitleServer server,
    int n, {
    int replies = 1,
    bool proven = true,
    Future<void>? cancelled,
  }) => titlesOf(server).renew(
    ref,
    turn: 'msg_$n',
    repliesSince: (counted) => counted == 'msg_$n' ? 0 : replies,
    proof: (_, _) async => proven,
    cancelled: cancelled ?? never,
  );

  group('a rename', () {
    test('ends the renewals and keeps the old title in one request', () async {
      final server = TitleServer(
        title: '\u{1F399}\uFE0F Sourdough',
        metadata: marked(
          const SessionTitleMark(renews: true, automatic: 'x', turns: 2),
        ),
      );
      final receipt = await titlesOf(server).rename(ref, 'Mine');
      expect(receipt!.state.known, ReceiptState.accepted);
      expect(server.log, ['read', 'rename']);
      expect(server.title, 'Mine');
      expect(server.metadata!['plugin'], 1);
      expect(server.mark!.open, isFalse);
      expect(server.mark!.automatic, isNull);
      expect(server.mark!.previous, 'Sourdough');
    });

    test('of a session without a mark never makes it eligible', () async {
      final server = TitleServer(title: 'Old')..metadata = null;
      await titlesOf(server).rename(ref, 'Mine');
      expect(server.mark!.renews, isFalse);
      expect(server.mark!.previous, 'Old');
      expect(await turn(server, 1), SessionTitleOutcome.closed);
      expect(server.asked, 0);
    });

    test('whose mark could not be written is still nobody else\'s', () async {
      final server = TitleServer()..failReads = 1;
      final titles = titlesOf(server);
      await titles.rename(ref, 'Mine');
      expect(server.mark!.open, isTrue);
      expect(
        await titles.adopt(ref, 'Mine', cancelled: never),
        SessionTitleOutcome.closed,
      );
      expect(server.mark!.open, isFalse);
      expect(server.mark!.automatic, isNull);

      // Also while the server still cannot be read.
      final later = TitleServer()..failReads = 2;
      final others = titlesOf(later);
      await others.rename(ref, 'Mine');
      expect(
        await others.adopt(ref, 'Mine', cancelled: never),
        SessionTitleOutcome.closed,
      );
      expect(later.mark!.open, isTrue);
      expect(
        await others.renew(
          ref,
          turn: 'msg_1',
          repliesSince: (_) => 1,
          proof: (_, _) async => true,
          cancelled: never,
        ),
        SessionTitleOutcome.closed,
      );
      expect(later.mark!.open, isFalse);
      expect(later.title, 'Mine');
    });

    test('to the title it has only marks it as chosen', () async {
      final server = TitleServer(
        title: '\u{1F399}\uFE0F Sourdough',
        metadata: marked(
          const SessionTitleMark(
            renews: true,
            automatic: '\u{1F399}\uFE0F Sourdough',
            previous: 'Greeting',
          ),
        ),
      );
      final receipt = await titlesOf(server).rename(ref, 'Sourdough');
      expect(receipt!.state.known, ReceiptState.accepted);
      expect(server.log, ['read', 'mark']);
      expect(server.title, '\u{1F399}\uFE0F Sourdough');
      expect(server.mark, const SessionTitleMark(previous: 'Greeting'));
    });

    test('that only marks and is not answered is still a choice', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(const SessionTitleMark(renews: true, automatic: 'T0')),
      )..metadataStatus = 502;
      final titles = titlesOf(server);
      final receipt = await titles.rename(ref, 'T0');
      expect(receipt!.state.known, ReceiptState.uncertain);
      expect(server.mark!.open, isTrue);
      server
        ..metadataStatus = null
        ..generated.add('T1');
      expect(
        await titles.renew(
          ref,
          turn: 'msg_1',
          repliesSince: (_) => 1,
          proof: (_, _) async => true,
          cancelled: never,
        ),
        SessionTitleOutcome.closed,
      );
      expect((server.title, server.asked), ('T0', 0));
      expect(server.mark!.renews, isFalse);
    });

    test('goes alone when the metadata cannot be read or kept', () async {
      final unread = TitleServer(title: 'Old')..failReads = 1;
      final before = unread.metadata;
      await titlesOf(unread).rename(ref, 'Mine');
      expect(unread.title, 'Mine');
      expect(unread.metadata, same(before));

      final foreign = TitleServer(title: 'Old')
        ..metadata = {
          'codewalk': {
            'title': {'v': 9},
          },
        };
      await titlesOf(foreign).rename(ref, 'Mine');
      expect(foreign.title, 'Mine');
      expect(foreign.metadata, {
        'codewalk': {
          'title': {'v': 9},
        },
      });
    });
  });

  group('a suggestion', () {
    test('changes the title and remembers the one before', () async {
      final server = TitleServer(title: 'Old', metadata: {'plugin': 1})
        ..generated.add('Better');
      expect(await titlesOf(server).suggest(row), SessionTitleOutcome.changed);
      expect(server.log, ['read', 'generate', 'read', 'mark']);
      expect(server.title, 'Better');
      expect(server.mark!.previous, 'Old');
      expect(server.metadata!['plugin'], 1);
    });

    test('ends the renewals before it asks', () async {
      final server = TitleServer(
        title: 'Auto',
        metadata: marked(
          const SessionTitleMark(renews: true, automatic: 'Auto', turns: 1),
        ),
      )..model = Completer();
      final asked = titlesOf(server).suggest(row);
      await pumpEventQueue();
      expect(server.log, ['read', 'mark', 'generate']);
      expect(server.mark!.renews, isFalse);
      server.model!.complete();
      // 2.0.20 answers so whenever its model repeats the title.
      expect(await asked, SessionTitleOutcome.unchanged);
      expect(server.mark!.previous, isNull);
      expect(await turn(server, 3, replies: 2), SessionTitleOutcome.closed);
      expect(server.asked, 1);
    });

    test('sends nothing when the renewals could not be ended', () async {
      final server = TitleServer()..metadataStatus = 401;
      expect(await titlesOf(server).suggest(row), SessionTitleOutcome.rejected);
      expect(server.asked, 0);
      // Unanswered, it is no doubt about the title either.
      server.metadataStatus = 502;
      expect(
        await titlesOf(server).suggest(row),
        SessionTitleOutcome.unavailable,
      );
      expect(server.asked, 0);
    });

    test('is not repeated when its answer is lost', () async {
      final same = TitleServer(title: 'Old', metadata: {})..loseAnswer = true;
      expect(await titlesOf(same).suggest(row), SessionTitleOutcome.uncertain);
      expect(same.log, ['read', 'generate', 'read']);

      final changed = TitleServer(title: 'Old', metadata: {})
        ..loseAnswer = true
        ..generated.add('Better');
      expect(await titlesOf(changed).suggest(row), SessionTitleOutcome.changed);
      expect(changed.asked, 1);
    });

    test('says when it was refused, unread or unconfirmed', () async {
      final refused = TitleServer(title: 'Old', metadata: {})..refusal = 429;
      expect(
        await titlesOf(refused).suggest(row),
        SessionTitleOutcome.rejected,
      );
      final unread = TitleServer(title: 'Old')..failReads = 1;
      expect(
        await titlesOf(unread).suggest(row),
        SessionTitleOutcome.unavailable,
      );
      expect(unread.asked, 0);
      final blind = TitleServer(title: 'Old', metadata: {})
        ..model = Completer();
      final asked = titlesOf(blind).suggest(row);
      await pumpEventQueue();
      blind.failReads = 1;
      blind.model!.complete();
      expect(await asked, SessionTitleOutcome.uncertain);
    });

    test('takes the place of a renewal under way', () async {
      final server = TitleServer(
        title: 'Auto',
        metadata: marked(
          const SessionTitleMark(renews: true, automatic: 'Auto'),
        ),
      )..model = Completer();
      final titles = titlesOf(server);
      final renewal = titles.renew(
        ref,
        turn: 'msg_1',
        repliesSince: (_) => 1,
        proof: (_, _) async => true,
        cancelled: never,
      );
      await pumpEventQueue();
      expect(server.asked, 1);
      final suggestion = titles.suggest(row);
      expect(await renewal, SessionTitleOutcome.closed);
      await pumpEventQueue();
      server
        ..generated.add('Better')
        ..model!.complete();
      expect(await suggestion, SessionTitleOutcome.changed);
      expect(server.mark!.renews, isFalse);
    });
  });

  group('the first title', () {
    test('is recorded as the harness own, naming the session', () async {
      final server = TitleServer(title: '\u{1F399} Bread');
      expect(
        await titlesOf(server).adopt(ref, 'Bread', cancelled: never),
        SessionTitleOutcome.changed,
      );
      expect(server.mark!.automatic, '\u{1F399} Bread');
      expect(server.mark!.open, isTrue);
      // Recorded from another device meanwhile: the same.
      expect(
        await titlesOf(server).adopt(ref, 'Bread', cancelled: never),
        SessionTitleOutcome.changed,
      );
      expect(server.log.where((entry) => entry == 'mark'), hasLength(1));
    });

    test('is not, whenever it may be a person that wrote it', () async {
      Future<SessionTitleOutcome> adopt(TitleServer server) =>
          titlesOf(server).adopt(ref, 'Bread', cancelled: never);
      for (final server in [
        // Renamed again before it could be recorded.
        TitleServer(title: 'Typed'),
        // A rename from CodeWalk ends the renewals in the same request.
        TitleServer(title: 'Bread', metadata: marked(const SessionTitleMark())),
        // Older, or created elsewhere.
        TitleServer(title: 'Bread', metadata: {}),
        TitleServer(title: 'Bread', fields: {'parentID': 'ses_p'}),
        TitleServer(
          title: 'Bread',
          fields: {
            'time': {'created': 1, 'updated': 1, 'archived': 2},
          },
        ),
      ]) {
        expect(await adopt(server), SessionTitleOutcome.closed);
        expect(server.log, ['read']);
      }
      expect(
        await adopt(TitleServer(title: 'Bread')..failReads = 1),
        SessionTitleOutcome.unavailable,
      );
    });
  });

  group('the renewals', () {
    test('come after the 1st, the 3rd and the 8th reply, then stop', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(const SessionTitleMark(renews: true, automatic: 'T0')),
      )..generated.addAll(['T1', 'T2', 'T3', 'T4']);
      final asked = <int>[];
      for (var n = 1; n <= 12; n++) {
        final before = server.asked;
        await turn(server, n);
        if (server.asked > before) asked.add(n);
      }
      expect(asked, [1, 3, 8]);
      expect(server.title, 'T3');
      expect(server.mark!.automatic, 'T3');
      expect(server.mark!.previous, 'T2');
      expect(server.mark!.renewedAt, 8);
      expect(server.metadata!['plugin'], 1);
    });

    test('a milestone is spent by one request, whatever it brings', () async {
      for (final lost in [false, true]) {
        final server = TitleServer(
          title: 'T0',
          metadata: marked(
            const SessionTitleMark(renews: true, automatic: 'T0'),
          ),
        )..loseAnswer = lost;
        for (var n = 1; n <= 8; n++) {
          expect(await turn(server, n), SessionTitleOutcome.unchanged);
        }
        expect(await turn(server, 9), SessionTitleOutcome.closed);
        expect(server.asked, 3);
        expect((server.mark!.turns, server.mark!.renewedAt), (8, 8));
      }
    });

    test('one interrupted is never paid for again', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(const SessionTitleMark(renews: true, automatic: 'T0')),
      )..model = Completer();
      final closed = Completer<void>();
      final renewal = turn(server, 1, cancelled: closed.future);
      await pumpEventQueue();
      expect(server.asked, 1);
      closed.complete();
      await renewal;
      server.model = null;
      await turn(server, 1);
      await turn(server, 2);
      expect(server.asked, 1);
    });

    test('nothing is asked unless the reply could be counted', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(const SessionTitleMark(renews: true, automatic: 'T0')),
      )..metadataStatus = 429;
      expect(await turn(server, 1), SessionTitleOutcome.rejected);
      expect(server.asked, 0);
    });

    test('a title typed while the reply was counted is kept', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(const SessionTitleMark(renews: true, automatic: 'T0')),
      )..generated.add('T1');
      server.onMark = () {
        server
          ..onMark = null
          ..title = 'Typed';
      };
      expect(await turn(server, 1), SessionTitleOutcome.closed);
      expect((server.title, server.asked), ('Typed', 0));
      expect(server.mark!.renews, isFalse);
      expect(server.mark!.previous, 'T0');
    });

    test('a count that was not answered is read before asking', () async {
      const auto = SessionTitleMark(renews: true, automatic: 'T0');
      final landed = TitleServer(title: 'T0', metadata: marked(auto))
        ..loseMarks = true
        ..generated.add('T1');
      await turn(landed, 1);
      expect((landed.title, landed.asked), ('T1', 1));

      final lost = TitleServer(title: 'T0', metadata: marked(auto))
        ..metadataStatus = 502
        ..generated.add('T1');
      expect(await turn(lost, 1), SessionTitleOutcome.unavailable);
      expect((lost.asked, lost.mark!.due), (0, null));
      expect(lost.mark!.renewedAt, 0);
      lost.metadataStatus = null;
      expect(await turn(lost, 2, replies: 2), SessionTitleOutcome.changed);
      expect(lost.mark!.renewedAt, 1);
    });

    test('a reply another device counted meanwhile is kept', () async {
      for (final refused in [false, true]) {
        final server = TitleServer(
          title: 'T0',
          metadata: marked(
            const SessionTitleMark(renews: true, automatic: 'T0'),
          ),
        );
        if (refused) {
          server.refusal = 429;
        } else {
          server.generated.add('T1');
        }
        server.onMark = () {
          server
            ..onMark = null
            ..metadata = marked(
              server.mark!.copyWith(turns: 2, lastTurn: 'msg_other'),
            );
        };
        expect(
          await turn(server, 1),
          refused ? SessionTitleOutcome.rejected : SessionTitleOutcome.changed,
        );
        expect(
          (server.mark!.turns, server.mark!.lastTurn, server.mark!.renews),
          (2, 'msg_other', true),
        );
        expect(server.mark!.renewedAt, refused ? 0 : 1);
        expect(server.mark!.automatic, refused ? 'T0' : 'T1');
      }
    });

    test('end for good after the 10th reply', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(
          const SessionTitleMark(
            renews: true,
            automatic: 'T0',
            previous: 'Before',
            turns: 10,
            lastTurn: 'msg_10',
            renewedAt: 3,
          ),
        ),
      );
      expect(await turn(server, 11), SessionTitleOutcome.closed);
      expect(server.mark!.renews, isFalse);
      expect(server.mark!.previous, 'Before');
      expect(server.asked, 0);
    });

    test('a refused or unreadable one keeps its milestone', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(const SessionTitleMark(renews: true, automatic: 'T0')),
      )..refusal = 429;
      expect(await turn(server, 1), SessionTitleOutcome.rejected);
      expect(await turn(server, 2), SessionTitleOutcome.rejected);
      expect((server.mark!.turns, server.mark!.renewedAt), (2, 0));
      server.failReads = 1;
      expect(await turn(server, 3), SessionTitleOutcome.unavailable);
      server
        ..refusal = null
        ..generated.add('T1');
      expect(await turn(server, 4, replies: 2), SessionTitleOutcome.changed);
      expect((server.mark!.turns, server.mark!.renewedAt), (4, 3));
    });

    test('a queue that passes a milestone does not lose it', () async {
      final server = TitleServer(
        title: 'T0',
        metadata: marked(
          const SessionTitleMark(
            renews: true,
            automatic: 'T0',
            turns: 2,
            lastTurn: 'msg_2',
            renewedAt: 1,
          ),
        ),
      )..generated.add('T1');
      expect(await turn(server, 5, replies: 3), SessionTitleOutcome.changed);
      expect((server.mark!.turns, server.mark!.lastTurn), (5, 'msg_5'));
      expect(server.mark!.renewedAt, 3);
      // The same reply counted again, after a restart say, is nothing.
      expect(await turn(server, 5), SessionTitleOutcome.unchanged);
      expect(server.asked, 1);
      expect(server.mark!.turns, 5);
    });

    test('write the first title when the harness could not', () async {
      final server = TitleServer()..generated.add('T1');
      expect(await turn(server, 1), SessionTitleOutcome.changed);
      expect(server.mark!.automatic, 'T1');
      expect(server.mark!.previous, isNull);
    });

    test('never touch a title that is, or may be, a person\'s', () async {
      const auto = SessionTitleMark(renews: true, automatic: 'T0');
      for (final server in [
        TitleServer(title: 'Typed elsewhere', metadata: marked(auto)),
        // Titled, but nobody saw where the title came from.
        TitleServer(title: 'T0'),
        TitleServer(title: 'T0', metadata: {}),
        TitleServer(
          title: 'T0',
          metadata: marked(auto),
          fields: {'parentID': 'ses_p'},
        ),
        TitleServer(
          title: 'T0 (fork #1)',
          metadata: marked(auto),
          fields: {
            'fork': {
              'sessionID': 'ses_p',
              'boundary': {'type': 'through', 'messageID': 'msg_1'},
            },
          },
        ),
      ]) {
        server.generated.add('T1');
        // A fork and a child are left alone, not written to.
        final ends = (server.mark?.open ?? false) && server.fields.isEmpty;
        expect(await turn(server, 1), SessionTitleOutcome.closed);
        // The end is kept with the session, for every device.
        expect(server.log, ['read', if (ends) 'mark']);
        if (ends) expect(server.mark!.open, isFalse);
        if (server.title == 'Typed elsewhere') {
          expect(server.mark!.previous, 'T0');
        }
      }
    });

    test(
      'a rename during the generation is never taken as automatic',
      () async {
        // The server drops its own title then, and still answers success.
        for (final proven in [true, false]) {
          final server = TitleServer(
            title: 'T0',
            metadata: marked(
              const SessionTitleMark(renews: true, automatic: 'T0'),
            ),
          )..model = Completer();
          final titles = titlesOf(server);
          final renewal = titles.renew(
            ref,
            turn: 'msg_1',
            repliesSince: (_) => 1,
            proof: (_, _) async => proven,
            cancelled: never,
          );
          await pumpEventQueue();
          if (proven) {
            // From this device: the renewal is let go, and the rename does not
            // wait for the model.
            await titles.rename(ref, 'Typed');
            expect(server.title, 'Typed');
          } else {
            server.rename('Typed');
          }
          server.model!.complete();
          expect(await renewal, SessionTitleOutcome.closed);
          expect(server.title, 'Typed');
          expect(server.mark!.automatic, isNot('Typed'));
          expect(await turn(server, 3), SessionTitleOutcome.closed);
          expect(server.asked, 1);
        }
      },
    );

    test('an unproven or unanswered change ends them', () async {
      for (final lost in [true, false]) {
        final server =
            TitleServer(
                title: 'T0',
                metadata: marked(
                  const SessionTitleMark(renews: true, automatic: 'T0'),
                ),
              )
              ..loseAnswer = lost
              ..generated.add('T1');
        expect(await turn(server, 1, proven: lost), SessionTitleOutcome.closed);
        expect(server.mark!.open, isFalse);
        expect(server.mark!.previous, 'T0');
        expect(await turn(server, 3), SessionTitleOutcome.closed);
      }
    });

    test('write nothing once the conversation was closed', () async {
      final server =
          TitleServer(
              title: 'T0',
              metadata: marked(
                const SessionTitleMark(renews: true, automatic: 'T0'),
              ),
            )
            ..model = Completer()
            ..generated.add('T1');
      final closed = Completer<void>();
      final renewal = turn(server, 1, cancelled: closed.future);
      await pumpEventQueue();
      closed.complete();
      await renewal;
      server.model!.complete();
      await pumpEventQueue();
      expect(server.log, ['read', 'mark', 'read', 'generate']);
      expect(server.title, 'T0');
    });
  });
}
