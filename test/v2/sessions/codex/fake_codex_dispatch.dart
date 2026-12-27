part of 'fake_codex.dart';

extension _FakeCodexDispatch on FakeCodex {
  void _dispatchRpc(
    _FakeConn conn,
    Object? id,
    String method,
    Map<String, Object?> params,
  ) {
    switch (method) {
      case 'initialize':
        _reply(conn, id, {
          'userAgent':
              'codewalk/$version (Ubuntu 26.4.0; aarch64) '
              'xterm-256color (codewalk; 0.0.0)',
          'codexHome': '/fake/home',
          'platformFamily': 'unix',
          'platformOs': 'linux',
        });
        return;
      case 'thread/start':
        _threadStart(conn, id, params);
        return;
      case 'thread/list':
        _threadList(conn, id, params);
        return;
      case 'thread/search':
        _threadSearch(conn, id, params);
        return;
      case 'thread/read':
        _threadRead(conn, id, params);
        return;
      case 'thread/resume':
        _threadResume(conn, id, params);
        return;
      case 'thread/unsubscribe':
        _threadUnsubscribe(conn, id, params);
        return;
      case 'thread/turns/list':
        _turnsList(conn, id, params);
        return;
      case 'thread/items/list':
        if (_find(params) == null) {
          _noThread(conn, id);
        } else {
          _reply(conn, id, {'data': const <Object?>[], 'nextCursor': null});
        }
        return;
      case 'thread/loaded/list':
        _reply(conn, id, {'data': const <Object?>[]});
        return;
      case 'thread/fork':
        _threadFork(conn, id, params);
        return;
      case 'thread/delete':
        _threadDelete(conn, id, params);
        return;
      case 'thread/archive':
        _threadArchive(conn, id, params, archived: true);
        return;
      case 'thread/unarchive':
        _threadArchive(conn, id, params, archived: false);
        return;
      case 'thread/name/set':
        _threadName(conn, id, params);
        return;
      case 'thread/settings/update':
        _threadSettingsUpdate(conn, id, params);
        return;
      case 'configRequirements/read':
        _reply(conn, id, {'requirements': configRequirements});
        return;
      case 'config/read':
        _reply(conn, id, {
          'config': configsByDirectory[params['cwd']] ?? const {},
        });
        return;
      case 'thread/readState/update':
        _threadReadState(conn, id, params);
        return;
      case 'thread/revert':
        _threadRevert(this, conn, id, params);
        return;
      case 'thread/compact/start':
        _threadCompactStart(this, conn, id, params);
        return;
      case 'thread/shellCommand':
        _threadShellCommand(this, conn, id, params);
        return;
      case 'thread/backgroundTerminals/list':
        _backgroundList(this, conn, id, params);
        return;
      case 'thread/backgroundTerminals/terminate':
        _backgroundTerminate(this, conn, id, params);
        return;
      case 'thread/backgroundTerminals/clean':
        _backgroundClean(this, conn, id, params);
        return;
      case 'turn/start':
        _turnStart(conn, id, params);
        return;
      case 'turn/steer':
        _turnSteer(conn, id, params);
        return;
      case 'turn/interrupt':
        _turnInterrupt(conn, id, params);
        return;
      case 'thread/queue/add':
        _queueAdd(conn, id, params);
        return;
      case 'thread/queue/list':
        _queueList(conn, id, params);
        return;
      case 'thread/queue/delete':
        _queueDelete(conn, id, params);
        return;
      case 'thread/goal/get':
        _goalGet(conn, id, params);
        return;
      case 'thread/goal/set':
        _goalSet(conn, id, params);
        return;
      case 'thread/goal/clear':
        _goalClear(conn, id, params);
        return;
      case 'thread/sample':
        _threadSample(conn, id, params);
        return;
      case 'model/list':
        _reply(conn, id, {'data': _modelList(), 'nextCursor': null});
        return;
      case 'collaborationMode/list' when modeRows != null:
        _reply(conn, id, {'data': modeRows!.$1});
        return;
      case 'collaborationMode/list' when !noModes:
        _reply(conn, id, {
          'data': [
            {
              'name': 'Plan',
              'mode': 'plan',
              'model': null,
              'reasoning_effort': 'medium',
            },
            {
              'name': 'Default',
              'mode': 'default',
              'model': null,
              'reasoning_effort': null,
            },
          ],
        });
        return;
      case 'skills/list':
        _skillsList(this, conn, id, params);
        return;
      case 'account/read':
        _accountRead(this, conn, id, params);
        return;
      case 'account/rateLimits/read':
        _accountRateLimitsRead(this, conn, id, params);
        return;
      case 'fs/getMetadata':
        _fsGetMetadata(this, conn, id, params);
        return;
      case 'fs/readFile':
        _fsReadFile(this, conn, id, params);
        return;
      case 'fs/writeFile':
        _fsWriteFile(this, conn, id, params);
        return;
      case 'fs/createDirectory':
        _fsCreateDirectory(this, conn, id, params);
        return;
      case 'fs/readDirectory':
        _fsReadDirectory(this, conn, id, params);
        return;
      case 'fuzzyFileSearch':
        _fuzzyFileSearch(this, conn, id, params);
        return;
      case 'process/spawn':
        _processSpawn(this, conn, id, params);
        return;
      case 'process/writeStdin':
        _processWriteStdin(this, conn, id, params);
        return;
      case 'process/resizePty':
        _processResizePty(this, conn, id, params);
        return;
      case 'process/kill':
        _processKill(this, conn, id, params);
        return;
      default:
        conn.error(
          id,
          -32600,
          'Invalid request: unknown variant `$method`, expected one of '
          '`initialize`, `thread/start`',
        );
        return;
    }
  }
}
