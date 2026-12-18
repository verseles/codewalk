import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/project_trust.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import 'claude_files.dart';
import 'claude_servers.dart';

/// The consent ledger on this device. A changed binding needs fresh consent
/// even if the new machine has a directory with the same name.
final class ClaudeProjectTrust {
  ClaudeProjectTrust(this._payloads);

  static const _key = 'cw2.projectTrust.v1';
  final PayloadStore? _payloads;
  final _queue = KeySerialExecutor();
  Map<String, Object?>? _memory;

  static String _binding(EndpointProfile profile) =>
      '${profile.bindingRevision}|${profile.endpoint}';

  Future<Map<String, Object?>> _read() async {
    if (_payloads == null) return Map.of(_memory ?? const {});
    final value = await _payloads.readJson(_key);
    return value is Map<String, Object?> ? value : {};
  }

  Iterable<Object?> _paths(
    Map<String, Object?> ledger,
    EndpointProfile profile,
  ) {
    final entry = ledger[profile.id];
    if (entry is List<Object?> &&
        entry.isNotEmpty &&
        entry.first == _binding(profile)) {
      return entry.skip(1);
    }
    return const [];
  }

  Future<bool> _save(Map<String, Object?> ledger) async {
    final payloads = _payloads;
    if (payloads == null) {
      _memory = ledger;
      return true;
    }
    return await payloads.writeJson(_key, ledger) !=
        PayloadWriteResult.refusedOversized;
  }

  Future<void> retain(Set<String> profiles) => _queue.run(_key, () async {
    final ledger = await _read();
    final length = ledger.length;
    ledger.removeWhere((id, _) => !profiles.contains(id));
    if (ledger.length != length) await _save(ledger);
  });

  Future<bool> _has(EndpointProfile profile, String path) => _queue.run(
    _key,
    () async => _paths(await _read(), profile).contains(path),
  );

  Future<String?> _canonical(
    ClaudeServer server,
    ClaudeFilesOpener files,
    String path,
  ) async {
    if (!path.startsWith('/')) return null;
    final remote = await files(server);
    try {
      final canonical = await remote.canonical(path);
      return canonical != null &&
              canonical.startsWith('/') &&
              await remote.isDirectory(canonical) == true
          ? canonical
          : null;
    } finally {
      await remote.close();
    }
  }

  Future<ProjectTrustGate?> gate(
    EndpointProfile profile,
    ClaudeServer server,
    ClaudeFilesOpener files,
    String path,
    bool Function() current,
  ) async {
    final directory = await _canonical(server, files, path);
    if (directory == null || !current()) {
      throw const FormatException('Project directory is unavailable');
    }
    if (await _has(profile, directory)) return null;
    return ProjectTrustGate(
      directory: directory,
      approve: () async {
        if (!current() || await _canonical(server, files, path) != directory) {
          return false;
        }
        return _queue.run(_key, () async {
          final ledger = await _read();
          if (!current()) return false;
          ledger[profile.id] = [
            _binding(profile),
            ...{..._paths(ledger, profile), directory},
          ];
          return _save(ledger);
        });
      },
    );
  }

  Future<String?> authorize(
    EndpointProfile profile,
    ClaudeServer server,
    ClaudeFilesOpener files,
    String path,
    bool Function() current,
  ) async {
    if (!current()) return null;
    final directory = await _canonical(server, files, path);
    if (directory == null || !await _has(profile, directory)) return null;
    return current() ? directory : null;
  }
}
