import 'package:codewalk/features/sessions/message_forward_search.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _host = HostId('h');
SessionRef _ref(String id) =>
    SessionRef(_host, const HarnessInstanceId('native'), 'ses_$id');

SessionSummary _row(String id, String directory, {String? parent}) =>
    SessionSummary(
      info: SessionInfo(
        ref: _ref(id),
        title: 'Needle $id',
        ownership: const OwnershipInfo.unknown(reason: 'test'),
        lineage: SessionLineage(parent: parent == null ? null : _ref(parent)),
        project: ProjectRef(_host, directory),
      ),
    );

final class _Task implements SessionCatalogTask {
  _Task(this.page, [this.error]);
  final Page<SessionSummary> page;
  final Object? error;
  bool cancelled = false;
  @override
  Future<Page<SessionSummary>> get result async {
    if (error != null) throw error!;
    return page;
  }

  @override
  void cancel() => cancelled = true;
}

final class _Source
    implements SessionCatalogSource, SessionListCapabilitySource {
  _Source(this.rows);
  final List<SessionSummary> rows;
  bool verified = true;
  bool failNext = false;
  SessionQuery? query;
  _Task? task;

  @override
  HarnessRef get harness =>
      const HarnessRef(_host, HarnessInstanceId('native'));

  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
    ),
  };

  @override
  SessionCatalogTask list(SessionQuery query) {
    this.query = query;
    final error = failNext ? StateError('rejected') : null;
    failNext = false;
    return task = _Task(Page(items: rows), error);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('typed search is native, bounded and outside open projects', () async {
    final source = _Source([
      _row('other', '/closed'),
      _row('open', '/open'),
      _row('child', '/closed', parent: 'other'),
    ]);
    final search = ForwardServerSearch(
      source: () => source,
      from: _ref('source'),
      delay: Duration.zero,
    );
    expect(sessionSearchSupported(source), isTrue);
    search.update('needle');
    await pumpEventQueue();
    expect(source.query?.search, 'needle');
    expect(source.query?.limit, 30);
    expect(search.others([_row('open', '/open')]).map((row) => row.info.ref), [
      _ref('other'),
    ]);
    source.failNext = true;
    search.update('retry');
    await pumpEventQueue();
    expect(search.failed, isTrue);
    search.retry();
    await pumpEventQueue();
    expect(search.failed, isFalse);
    source.verified = false;
    expect(sessionSearchSupported(source), isFalse);
    search.dispose();
  });
}
