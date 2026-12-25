import 'identity.dart';

enum AttentionPushKind { approval, question, failed, finished }

/// What a harness told a phone while the app may be closed (#688). Pushes come
/// late, out of order or never, so [time] is the harness's own.
sealed class AttentionPush {
  const AttentionPush(this.time);

  final DateTime time;
}

final class AttentionPushNotice extends AttentionPush {
  const AttentionPushNotice({
    required DateTime time,
    required this.id,
    required this.kind,
    required this.session,
    required this.asker,
    this.request,
    this.title = '',
    this.detail,
  }) : super(time);

  /// Its name on that server: a newer one of the same name replaces it.
  final String id;
  final AttentionPushKind kind;

  /// The conversation to open.
  final SessionRef session;

  /// The session that asks or ended: [session] or a sub-agent of it.
  final SessionRef asker;

  /// The request that waits, of an approval or a question.
  final String? request;

  /// The conversation's own title.
  final String title;

  /// What is asked, answered or went wrong. It may hold secrets.
  final String? detail;
}

/// Takes back the notices named [ids] that are not newer.
final class AttentionPushClear extends AttentionPush {
  const AttentionPushClear({required DateTime time, required this.ids})
    : super(time);

  final List<String> ids;
}
