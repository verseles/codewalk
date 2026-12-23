import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/sessions/session_catalog_actions.dart';
import 'package:codewalk/features/sessions/session_commands.dart';
import 'package:codewalk/features/sessions/session_title_actions.dart';
import 'package:codewalk/platform/sessions/opencode_session_titles.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_title.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'fakes.dart';

const titleHarness = HarnessRef(
  HostId('profile_a'),
  HarnessInstanceId('profile_a'),
);

/// One session of an OpenCode server, as far as its title goes. It does what
/// 2.0.20 and 2.6.7 were seen doing: an empty title is answered with success
/// after the model wrote one, also when none came or a rename took its place;
/// the metadata is replaced whole; a request let go stops the model.
final class TitleServer implements EndpointHttpTransport {
  TitleServer({
    this.title,
    Map<String, Object?>? metadata,
    this.fields = const {},
  }) : metadata = metadata ?? {...openCodeTitleStamp};

  String? title;
  Map<String, Object?>? metadata;

  /// The rest of the record, such as `parentID`.
  Map<String, Object?> fields;

  /// The titles the model writes next; none leaves the title as it is.
  final generated = <String>[];

  /// Holds the model until the test completes it.
  Completer<void>? model;

  /// Answers the request for a title instead of 204, before the model runs.
  int? refusal;

  /// The model runs and its answer is lost.
  bool loseAnswer = false;

  /// The reads that fail, counted down.
  int failReads = 0;

  /// The metadata writes answered with this instead.
  int? metadataStatus;

  /// The metadata writes land and their answers are lost.
  bool loseMarks = false;

  /// Runs once a metadata write landed, before it is answered.
  void Function()? onMark;

  /// Told each title the session gets, as the event stream does.
  void Function(String title)? onRenamed;

  /// What reached the server, in order.
  final log = <String>[];

  int get asked => log.where((entry) => entry == 'generate').length;

  SessionTitleMark? get mark => openCodeTitleMark(
    metadata,
    'ses_one',
    root: fields['parentID'] == null && fields['fork'] == null,
  );

  void rename(String value) {
    title = value;
    onRenamed?.call(value);
  }

  @override
  final Uri endpoint = Uri.parse('http://127.0.0.1/');
  @override
  bool isClosed = false;

  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    await null;
    if (request.method == 'GET') {
      log.add('read');
      if (failReads > 0) {
        failReads--;
        return _answer(503, const {});
      }
      return _answer(200, {
        'data': {
          'id': 'ses_one',
          'title': ?title,
          'metadata': ?metadata,
          'time': {'created': 1, 'updated': 1},
          ...fields,
        },
      });
    }
    final body = jsonDecode(utf8.decode(request.body!)) as Map<String, Object?>;
    if (body['title'] == '') {
      log.add('generate');
      if (refusal case final status?) return _answer(status, const {});
      final before = title;
      await Future.any([
        ?model?.future,
        if (model == null) Future<void>.value(),
        ?cancellation?.onCancel.first.then<void>(
          (_) {},
          onError: (Object _) {},
        ),
      ]);
      if (cancellation?.isCancelled ?? false) {
        throw const TransportException(TransportFailure.cancelled);
      }
      if (title == before && generated.isNotEmpty) {
        rename(generated.removeAt(0));
      }
      if (loseAnswer) {
        throw const TransportException(TransportFailure.connection);
      }
      return _answer(204, null);
    }
    final next = body['metadata'] as Map<String, Object?>?;
    if (next != null && body['title'] == null) {
      log.add('mark');
      if (metadataStatus case final status?) return _answer(status, const {});
    }
    if (body['title'] case final String value) {
      log.add('rename');
      rename(value);
    }
    if (next != null) metadata = next;
    if (next != null && body['title'] == null) {
      onMark?.call();
      if (loseMarks) {
        throw const TransportException(TransportFailure.connection);
      }
    }
    return _answer(204, null);
  }

  static TransportResponse _answer(int status, Object? body) =>
      TransportResponse(
        statusCode: status,
        headers: const {
          'content-type': ['application/json'],
        },
        body: body == null
            ? const Stream.empty()
            : Stream.value(utf8.encode(jsonEncode(body))),
        cancel: () {},
      );

  @override
  void close() => isClosed = true;
}

OpenCodeSessionTitles titlesOf(TitleServer server, {DateTime Function()? now}) {
  OpenCodeSessionLifecycleClient client() => OpenCodeSessionLifecycleClient(
    server,
    harness: titleHarness,
    connectedVersion: '2.0.22',
  );
  return OpenCodeSessionTitles(
    reader: OpenCodeSessionTitleClient(server, harness: titleHarness),
    client: client,
    generator: client,
    now: now,
  );
}

/// The list's title actions over [source] alone, with no list around them.
SessionTitleActions titleActionsOf(
  SessionTitleSource source, {
  Iterable<String> offers = SessionTitleCapabilities.keys,
  void Function()? notify,
}) {
  final commands = SessionCommands(notify: () {}, changed: () {})
    ..source = FakeActionSource(
      offers: offers,
      titleSource: source,
      harness: titleHarness,
    )
    ..support = const SessionActionSupport(SessionActionReason.none);
  return SessionTitleActions(
    actions: SessionCatalogActions(
      commands: commands,
      alive: () => true,
      listCurrent: () => true,
      createCurrent: () => true,
      runCurrent: (_) => true,
      outside: (_) => false,
      answered: (_, {required wasOutside}) {},
      notify: () {},
      supportChanged: () {},
    ),
    notify: notify ?? () {},
  );
}
