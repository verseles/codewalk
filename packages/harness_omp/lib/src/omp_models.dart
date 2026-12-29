import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/projection_json.dart';
import 'package:codewalk_ssh/detached.dart';

import 'omp_probe.dart';
import 'omp_protocol.dart';

/// One-shot RPC discovery of models without opening or creating a session.
/// Exits on EOF once `get_available_models` responds.
const ompModelsScript = r'''
set -eu
[ "$#" = 1 ] || exit 64
case "$1" in /*) [ -x "$1" ] || exit 127 ;; *) exit 64 ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/cw-omp-models.XXXXXXXX")
trap 'kill -TERM "${pid:-}" 2>/dev/null || :; rm -rf "$tmp"' EXIT
mkfifo "$tmp/in"
: > "$tmp/out"
unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE
timeout -k 2 20 "$1" --mode rpc-ui --no-session <"$tmp/in" >"$tmp/out" 2>/dev/null &
pid=$!
exec 3>"$tmp/in"
printf '{"id":"m1","type":"negotiate_protocol","protocolVersion":2}\n' >&3
printf '{"id":"m2","type":"get_available_models"}\n' >&3
end=$(($(date +%s)+20))
done_m2=0
seen=0
m2_chunk=
m2_last=
has_b64=0
if command -v base64 >/dev/null 2>&1; then has_b64=1; fi
while [ "$(date +%s)" -lt "$end" ]; do
  lines=$(wc -l < "$tmp/out" 2>/dev/null || printf 0)
  if [ "$lines" -gt "$seen" ]; then
    batch=$(sed -n "$((seen+1)),${lines}p" "$tmp/out" 2>/dev/null || :)
    seen=$lines
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      if printf '%s' "$l" | grep -Eq '"id"[[:space:]]*:[[:space:]]*"m2"'; then
        done_m2=1
        break 2
      fi
      if [ "$has_b64" = 1 ] && printf '%s' "$l" | grep -Eq '"type"[[:space:]]*:[[:space:]]*"rpc_chunk"'; then
        cid=$(printf '%s' "$l" | sed -n 's/.*"chunkId"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
        idx=$(printf '%s' "$l" | sed -n 's/.*"index"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')
        cnt=$(printf '%s' "$l" | sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')
        if [ -n "$cid" ] && [ "$idx" = 0 ] && [ -n "$cnt" ] && [ "$cnt" -gt 0 ]; then
          b64=$(printf '%s' "$l" | sed -n 's/.*"data"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
          prefix=$(printf '%s' "$b64" | base64 -d 2>/dev/null | head -c 256 || :)
          if printf '%s' "$prefix" | grep -Eq '"id"[[:space:]]*:[[:space:]]*"m2"'; then
            m2_chunk=$cid
            m2_last=$((cnt-1))
          fi
        fi
        if [ -n "$m2_chunk" ] && [ "$cid" = "$m2_chunk" ] && [ "$idx" = "$m2_last" ]; then
          done_m2=1
          break 2
        fi
      fi
    done <<EOF_BATCH
$batch
EOF_BATCH
  fi
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.1
done
exec 3>&-
kill -TERM "$pid" 2>/dev/null || :
wait "$pid" 2>/dev/null || :
lines=$(wc -l < "$tmp/out" 2>/dev/null || printf 0)
if [ "$lines" -gt 0 ]; then
  head -n "$lines" "$tmp/out" 2>/dev/null | grep -E '"id"[[:space:]]*:[[:space:]]*"m2"|"type"[[:space:]]*:[[:space:]]*"rpc_chunk"' || :
fi
[ "$done_m2" = 1 ] || [ -s "$tmp/out" ]
''';

/// Models and thinking levels advertised by `omp`.
final class OmpModels {
  OmpModels._(this.models, this.efforts, this.contextWindows);

  final List<ModelEntry> models;
  final List<CatalogEntry> efforts;

  /// Context window sizes keyed by `provider/id`.
  final Map<String, int> contextWindows;

  int? contextWindowFor(Selection selection) {
    final provider = selection.modelProviderId;
    final id = selection.modelId;
    if (provider == null || id == null) return null;
    return contextWindows['$provider/$id'];
  }

  /// Splits `provider/modelId`, keeping `/` inside the model id intact.
  static ({String provider, String id})? parseModelKey(String? raw) {
    if (raw == null) return null;
    final slash = raw.indexOf('/');
    if (slash <= 0 || slash + 1 >= raw.length) return null;
    return (provider: raw.substring(0, slash), id: raw.substring(slash + 1));
  }

  static Future<OmpModels?> discover(HostShell shell, String ompPath) async {
    final result = await shell.run(ompModelsScript, [
      ompPath,
    ], timeout: const Duration(seconds: 25));
    if (result.exitCode != 0) return null;
    final reader = OmpFrameReader();
    for (final line in const LineSplitter().convert(result.stdoutText)) {
      final Json? frame;
      try {
        frame = reader.add(line);
      } on FormatException {
        return null;
      }
      if (frame == null) continue;
      if (frame['type'] == 'response' &&
          frame['id'] == 'm2' &&
          frame['success'] == true) {
        return OmpModels.fromData(object(frame['data']));
      }
    }
    return null;
  }

  factory OmpModels.fromEntries(Iterable<ModelEntry> entries) {
    final effortIds = <String>{'off'};
    final windows = <String, int>{};
    for (final entry in entries) {
      effortIds.addAll(entry.variants);
      if (entry.contextLimit case final limit? when limit > 0) {
        windows['${entry.providerId}/${entry.id}'] = limit;
      }
    }
    return OmpModels._(
      List.unmodifiable(entries),
      List.unmodifiable([
        for (final id in effortIds)
          CatalogEntry(
            id: id,
            kind: const OpenValue.known(CatalogKind.effort),
            label: id,
          ),
      ]),
      Map.unmodifiable(windows),
    );
  }

  factory OmpModels.fromData(Json data) {
    final entries = <ModelEntry>[];
    final effortIds = <String>{'off'};
    final windows = <String, int>{};
    for (final row in objects(data['models'])) {
      final id = nonempty(row['id']);
      final provider = nonempty(row['provider']);
      if (id == null || provider == null) continue;
      final label = safeText(nonempty(row['name']) ?? id, 200);
      final thinking = object(row['thinking']);
      final rawEfforts = thinking['efforts'];
      final variants = <String>[
        if (row['reasoning'] == true && rawEfforts is List)
          for (final item in rawEfforts) ?nonempty(item),
      ];
      effortIds.addAll(variants);
      final window = count(row['contextWindow']);
      if (window != null && window > 0) windows['$provider/$id'] = window;
      final input = row['input'];
      final modalities = <String, bool?>{
        if (input is List)
          for (final item in input) ?nonempty(item): true,
      };
      entries.add(
        ModelEntry(
          id: id,
          providerId: provider,
          label: label,
          contextLimit: window,
          variants: variants,
          inputModalities: modalities,
        ),
      );
    }
    return OmpModels._(
      List.unmodifiable(entries),
      List.unmodifiable([
        for (final id in effortIds)
          CatalogEntry(
            id: id,
            kind: const OpenValue.known(CatalogKind.effort),
            label: id,
          ),
      ]),
      Map.unmodifiable(windows),
    );
  }

  /// CLI arguments for launching `omp` with a validated saved [selection].
  /// Returns an empty list when nothing valid was picked.
  List<String> launchArgs(Selection? selection) {
    final args = <String>[];
    if (selection == null) return args;
    final provider = selection.modelProviderId;
    final id = selection.modelId;
    final model = provider != null && id != null
        ? models
              .where((m) => m.providerId == provider && m.id == id)
              .firstOrNull
        : null;
    if (model != null) {
      args.addAll(['--model', '${model.providerId}/${model.id}']);
      final level = selection.effort ?? selection.modelVariant;
      if (level != null &&
          (level == 'off' ||
              level == 'auto' ||
              model.variants.contains(level))) {
        args.addAll(['--thinking', level]);
      }
    }
    return args;
  }

  /// Validates that [chosen] fits this catalog before applying or persisting.
  void validate(Selection chosen) {
    if (chosen.modelId != null) {
      final provider = chosen.modelProviderId;
      final found = models.any(
        (m) => m.id == chosen.modelId && m.providerId == provider,
      );
      if (!found) throw ArgumentError('Unsupported omp model');
    }
    final level = chosen.effort ?? chosen.modelVariant;
    if (level != null &&
        level != 'off' &&
        level != 'auto' &&
        !efforts.any((e) => e.id == level)) {
      throw ArgumentError('Unsupported omp thinking level');
    }
  }
}

/// Checks [ompProbeScript] version output without starting RPC.
bool ompVersionSupported(String? raw) =>
    OmpProbe.fromJson({'version': raw}).compatible;
