import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'ssh_connection.dart' show SshRunResult;

/// A process of this computer, as far as Windows tells.
///
/// [known] is false when Windows does not tell. Without [image], the path or
/// at least the name of its program, there is none; without [started] it
/// belongs to somebody else.
typedef WindowsProcess = ({bool known, String? image, String? started});

/// Programs and processes of this computer on Windows, where there is no
/// POSIX shell to ask.
final class WindowsHost {
  WindowsHost({Map<String, String>? environment, List<String>? searchPath})
    : variables = Map.unmodifiable({
        for (final MapEntry(:key, :value)
            in (environment ?? Platform.environment).entries)
          if (!key.toUpperCase().startsWith('CODEWALK_') &&
              (!key.toUpperCase().startsWith('SSH_') ||
                  key.toUpperCase() == 'SSH_AUTH_SOCK') &&
              key.toUpperCase() != 'PATH')
            key: value,
      }),
      _own = (environment ?? Platform.environment).entries
          .where((entry) => entry.key.toUpperCase() == 'PATH')
          .map((entry) => entry.value)
          .firstOrNull,
      _searchPath = searchPath;

  /// What the app was started with, apart from the path and what only
  /// concerns the app.
  final Map<String, String> variables;
  final String? _own;
  final List<String>? _searchPath;

  /// [name] as Windows compares it, without letter case. Empty is unset.
  String? variable(String name) {
    for (final MapEntry(:key, :value) in variables.entries) {
      if (key.toUpperCase() == name.toUpperCase()) {
        return value.isEmpty ? null : value;
      }
    }
    return null;
  }

  String? get home => variable('USERPROFILE');

  /// The folders with programs. An app keeps the path it was started with, so
  /// the registry tells what was installed since; installers that wait for a
  /// new sign-in are found by where they put programs.
  List<String> get searchPath {
    if (_searchPath case final given?) return given;
    final home = this.home;
    final local = variable('LOCALAPPDATA');
    final roaming = variable('APPDATA');
    final seen = <String>{};
    return [
      for (final list in [
        _own,
        _registryPath(
          _localMachine,
          r'SYSTEM\CurrentControlSet\Control\Session Manager\Environment',
        ),
        _registryPath(_currentUser, 'Environment'),
      ])
        ...?list?.split(';'),
      if (home != null) ...[
        '$home\\.opencode\\bin',
        '$home\\.local\\bin',
        '$home\\.bun\\bin',
        '$home\\scoop\\shims',
      ],
      if (local != null) ...[
        '$local\\Microsoft\\WinGet\\Links',
        '$local\\pnpm',
      ],
      if (roaming != null) '$roaming\\npm',
    ].map((folder) => folder.replaceAll('"', '').trim()).where((folder) {
      // Relative to nothing the user chose.
      return RegExp(r'^([A-Za-z]:[\\/]|\\\\)').hasMatch(folder) &&
          seen.add(folder.toLowerCase());
    }).toList();
  }

  /// How long all folders together may take to tell what they have.
  static const _patience = Duration(seconds: 2);

  /// The program that `[name]` starts in a terminal: a real one, or the script
  /// that a package manager puts in its place. All folders are asked at once,
  /// so one on a network that does not answer only costs its own turn. Of two
  /// [extensions], the first wins within a folder. A path with [except] in it
  /// does not count.
  Future<String?> find(
    String name, {
    List<String> extensions = const ['.exe', '.cmd'],
    Pattern? except,
  }) async {
    final late = Completer<bool>();
    final timer = Timer(_patience, () => late.complete(false));
    final asked =
        [
              for (final folder in searchPath)
                for (final extension in extensions)
                  '${folder.endsWith(r'\') ? folder : '$folder\\'}$name$extension',
            ]
            .where((path) => except == null || !path.contains(except))
            .map(
              (path) => (
                path,
                FileSystemEntity.isFile(path).onError((Object _, _) => false),
              ),
            )
            .toList();
    String? found;
    for (final (path, answer) in asked) {
      if (found == null && await Future.any([answer, late.future])) {
        found = path;
      }
    }
    timer.cancel();
    return found;
  }

  /// Runs [program] in the user's folder, without a window, and beside the
  /// interface: Windows may take long to start one from a slow disk. It gets
  /// [stdin] and its end, and [environment] in place of the usual one. Without
  /// a [timeout] it may take as long as it needs; after one it is ended, with
  /// all it started when [whole].
  Future<SshRunResult> run(
    String program,
    List<String> arguments, {
    Duration? timeout = const Duration(seconds: 15),
    List<int>? stdin,
    Map<String, String>? environment,
    bool whole = false,
  }) {
    final variables = environment ?? _environment;
    final home = this.home;
    return Isolate.run(
      () => _run(program, arguments, variables, home, timeout, stdin, whole),
    );
  }

  /// Starts [program] as [run] does, and leaves it to the caller.
  Future<Process> start(
    String program,
    List<String> arguments, {
    Map<String, String>? environment,
  }) => _start(program, arguments, environment ?? _environment, home);

  Map<String, String> get _environment => {
    ...variables,
    'Path': searchPath.join(';'),
  };

  static Future<Process> _start(
    String program,
    List<String> arguments,
    Map<String, String> environment,
    String? home,
  ) async {
    final there =
        home != null &&
        await FileSystemEntity.isDirectory(
          home,
        ).timeout(_patience, onTimeout: () => false);
    return Process.start(
      program,
      arguments,
      environment: environment,
      includeParentEnvironment: false,
      // Never the app's own folder, which an update could then not rename.
      workingDirectory: there
          ? home
          : Platform.isWindows
          ? Platform.environment['SystemRoot']
          : null,
    );
  }

  static Future<SshRunResult> _run(
    String program,
    List<String> arguments,
    Map<String, String> environment,
    String? home,
    Duration? timeout,
    List<int>? stdin,
    bool whole,
  ) async {
    final process = await _start(program, arguments, environment, home);
    // The program may end without reading its input.
    unawaited(process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
    if (stdin != null) process.stdin.add(stdin);
    unawaited(process.stdin.close().then<void>((_) {}, onError: (Object _) {}));
    final out = BytesBuilder(copy: false), err = BytesBuilder(copy: false);
    final outDone = Completer<void>(), errDone = Completer<void>();
    final reads = [
      process.stdout.listen(
        out.add,
        onError: (Object _) {},
        onDone: outDone.complete,
      ),
      process.stderr.listen(
        err.add,
        onError: (Object _) {},
        onDone: errDone.complete,
      ),
    ];
    try {
      final code = timeout == null
          ? await process.exitCode
          : await process.exitCode.timeout(
              timeout,
              onTimeout: () {
                whole ? endTree(process.pid) : process.kill();
                throw TimeoutException('Local command timed out', timeout);
              },
            );
      // A service that it left running may hold the other end open.
      await Future.wait([outDone.future, errDone.future]).timeout(
        const Duration(milliseconds: 500),
        onTimeout: () => const <void>[],
      );
      return SshRunResult(
        stdout: out.takeBytes(),
        stderr: err.takeBytes(),
        exitCode: code,
      );
    } finally {
      for (final read in reads) {
        unawaited(read.cancel());
      }
    }
  }

  /// Process [pid] now. [WindowsProcess.started] tells it from another that
  /// gets the same number later.
  static WindowsProcess process(int pid) {
    const none = (known: true, image: null, started: null);
    const unknown = (known: false, image: null, started: null);
    if (pid <= 4 || pid > 0xFFFFFFFF) return none;
    // PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE
    final handle = _openProcess(0x1000 | 0x00100000, 0, pid);
    // Somebody else's, as a system service: its name is still told.
    if (handle == 0) return _listed(pid);
    return using((arena) {
      try {
        // WAIT_OBJECT_0: it ended, and only somebody's handle keeps it.
        final wait = _waitForSingleObject(handle, 0);
        if (wait == 0) return none;
        final size = arena<Uint32>()..value = 32768;
        final image = arena<Uint16>(32768);
        final times = arena<Uint64>(4);
        if (_queryFullProcessImageName(handle, 0, image, size) == 0 ||
            _getProcessTimes(handle, times, times + 1, times + 2, times + 3) ==
                0) {
          return unknown;
        }
        return (
          known: true,
          image: image.cast<Utf16>().toDartString(length: size.value),
          started: '${times.value}',
        );
      } finally {
        _closeHandle(handle);
      }
    });
  }

  /// What everyone may know of [pid]: the name of its program, also of one
  /// that belongs to somebody else. A list without this app is not whole, and
  /// proves nothing of the others.
  static WindowsProcess _listed(int pid) {
    final list = _list();
    if (list == null) return (known: false, image: null, started: null);
    return (known: true, image: list[pid]?.name, started: null);
  }

  /// The running processes by number, or null when Windows does not give the
  /// whole list.
  static Map<int, ({int parent, String name})>? _list() {
    // TH32CS_SNAPPROCESS
    final list = _createSnapshot(0x2, 0);
    if (list == -1) return null;
    return using((arena) {
      try {
        // PROCESSENTRY32W: its size at 0, the process at 8, its parent at 32
        // (24 on 32 bits) and the name at 44 (36), 568 bytes in all (556).
        final wide = sizeOf<IntPtr>() == 8;
        final size = wide ? 568 : 556;
        final entry = arena<Uint8>(size);
        entry.cast<Uint32>().value = size;
        final found = <int, ({int parent, String name})>{};
        for (
          var more = _firstProcess(list, entry);
          more != 0;
          more = _nextProcess(list, entry)
        ) {
          found[(entry + 8).cast<Uint32>().value] = (
            parent: (entry + (wide ? 32 : 24)).cast<Uint32>().value,
            name: (entry + (wide ? 44 : 36)).cast<Utf16>().toDartString(),
          );
        }
        return found.containsKey(_ownPid) ? found : null;
      } finally {
        _closeHandle(list);
      }
    });
  }

  /// Ends process [root], which the caller started, and all it started.
  ///
  /// Windows keeps the number of a parent that ended, and gives it to another
  /// process later: only what is not older than its parent is its child.
  static void endTree(int root) {
    final list = _list() ?? const {};
    final first = int.tryParse(process(root).started ?? '');
    // It ended, or is not the caller's.
    if (first == null) return;
    final tree = {root: first};
    // The list is not in the order of the births.
    for (var before = 0; before < tree.length;) {
      before = tree.length;
      for (final MapEntry(key: pid, :value) in list.entries) {
        final parent = tree[value.parent];
        if (parent == null || tree.containsKey(pid)) continue;
        final born = int.tryParse(process(pid).started ?? '');
        if (born != null && born >= parent) tree[pid] = born;
      }
    }
    // The parents first, so that they start nothing more.
    for (final pid in tree.keys) {
      Process.killPid(pid, ProcessSignal.sigkill);
    }
  }

  /// Whether process [pid] is at the other end of [socket], a connection to
  /// this computer. False when Windows does not tell.
  static Future<bool> isPeer(Socket socket, int pid) async {
    // The server's side may be listed a moment after the client's.
    for (var tries = 0; tries < 3; tries++) {
      if (_peer(socket) case final owner?) return owner == pid;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return false;
  }

  static int? _peer(Socket socket) {
    final client = socket.address.rawAddress;
    final server = socket.remoteAddress.rawAddress;
    final v6 = server.length == 16;
    // MIB_TCP6ROW_OWNER_PID and MIB_TCPROW_OWNER_PID, as the server sees it.
    final row = v6 ? 56 : 24;
    return using((arena) {
      final size = arena<Uint32>()..value = 64 * 1024;
      for (var tries = 0; tries < 5; tries++) {
        // Connections come and go between two questions.
        size.value += 16 * 1024;
        final table = arena<Uint8>(size.value);
        // AF_INET6 or AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS
        final result = _tcpTable(table, size, 0, v6 ? 23 : 2, 4, 0);
        if (result == 122) continue; // ERROR_INSUFFICIENT_BUFFER
        if (result != 0) return null;
        int port(Pointer<Uint8> at) => at[0] << 8 | at[1];
        final count = table.cast<Uint32>().value;
        for (var i = 0; i < count; i++) {
          final at = table + 4 + i * row;
          final (state, address, local, from, remote, owner) = v6
              ? (at + 48, at, at + 20, at + 24, at + 44, at + 52)
              : (at, at + 4, at + 8, at + 12, at + 16, at + 20);
          // MIB_TCP_STATE_ESTAB
          if (state.cast<Uint32>().value != 5 ||
              port(local) != socket.remotePort ||
              port(remote) != socket.port) {
            continue;
          }
          var same = true;
          for (var byte = 0; byte < server.length; byte++) {
            same =
                same &&
                address[byte] == server[byte] &&
                from[byte] == client[byte];
          }
          if (same) return owner.cast<Uint32>().value;
        }
        return null;
      }
      return null;
    });
  }

  static const _currentUser = 0x80000001;
  static const _localMachine = 0x80000002;

  static String? _registryPath(int root, String key) => using((arena) {
    final name = key.toNativeUtf16(allocator: arena);
    final value = 'Path'.toNativeUtf16(allocator: arena);
    final size = arena<Uint32>();
    // RRF_RT_REG_SZ, which also takes an expandable one, expanded.
    const kind = 0x00000002;
    // Predefined keys are 32-bit numbers with their sign extended.
    final hive = root.toSigned(32);
    if (_regGetValue(hive, name, value, kind, nullptr, nullptr, size) != 0 ||
        size.value == 0) {
      return null;
    }
    // Expanding can take more than was told.
    for (var bytes = size.value * 2; bytes <= 1 << 20; bytes *= 2) {
      size.value = bytes;
      final data = arena<Uint8>(bytes);
      final result = _regGetValue(hive, name, value, kind, nullptr, data, size);
      if (result == 0) return data.cast<Utf16>().toDartString();
      if (result != 234) return null; // ERROR_MORE_DATA
    }
    return null;
  });
}

final _ownPid = pid;

final _kernel = DynamicLibrary.open('kernel32.dll');
final _registry = DynamicLibrary.open('advapi32.dll');

final _openProcess = _kernel
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)
    >('OpenProcess');
final _closeHandle = _kernel
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _waitForSingleObject = _kernel
    .lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>(
      'WaitForSingleObject',
    );
final _queryFullProcessImageName = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, Uint32, Pointer<Uint16>, Pointer<Uint32>),
      int Function(int, int, Pointer<Uint16>, Pointer<Uint32>)
    >('QueryFullProcessImageNameW');
final _getProcessTimes = _kernel
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Uint64>,
        Pointer<Uint64>,
        Pointer<Uint64>,
        Pointer<Uint64>,
      ),
      int Function(
        int,
        Pointer<Uint64>,
        Pointer<Uint64>,
        Pointer<Uint64>,
        Pointer<Uint64>,
      )
    >('GetProcessTimes');
final _createSnapshot = _kernel
    .lookupFunction<IntPtr Function(Uint32, Uint32), int Function(int, int)>(
      'CreateToolhelp32Snapshot',
    );
final _firstProcess = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>),
      int Function(int, Pointer<Uint8>)
    >('Process32FirstW');
final _nextProcess = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>),
      int Function(int, Pointer<Uint8>)
    >('Process32NextW');
final _tcpTable = DynamicLibrary.open('iphlpapi.dll')
    .lookupFunction<
      Uint32 Function(
        Pointer<Uint8>,
        Pointer<Uint32>,
        Int32,
        Uint32,
        Int32,
        Uint32,
      ),
      int Function(Pointer<Uint8>, Pointer<Uint32>, int, int, int, int)
    >('GetExtendedTcpTable');
final _regGetValue = _registry
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Uint32,
        Pointer<Uint32>,
        Pointer<Uint8>,
        Pointer<Uint32>,
      ),
      int Function(
        int,
        Pointer<Utf16>,
        Pointer<Utf16>,
        int,
        Pointer<Uint32>,
        Pointer<Uint8>,
        Pointer<Uint32>,
      )
    >('RegGetValueW');
