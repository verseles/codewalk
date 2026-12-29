import 'dart:convert';

import 'package:codewalk_ssh/detached.dart';

import 'omp_scripts.dart';
import 'omp_scripts_runs.dart';

/// Maximum bytes for a single RPC JSON line written to `omp`.
const ompMaxLineBytes = 16 * 1024 * 1024;

final _safeSinceId = RegExp(r'^[A-Za-z0-9_.:-]{1,128}$');

/// Delivers one JSON RPC line (without trailing LF) to a live detached run.
///
/// When [answerId] is set, the writer performs a compare-and-swap against
/// `answers.log` (exit 3 on duplicate). When [checkSinceId] is set, the writer
/// checks `get_entries` `since` while holding the lock and exits 10 on
/// `unknown_since` without writing [line]; an invalid nonempty cursor returns
/// exit 12 (`checkUnverifiable`) immediately without sending.
/// On exit 0, stdout contains the exact byte count written to `in.jsonl`
/// (including any `get_entries` probe line).
Future<HostShellResult> ompWrite(
  HostShell shell,
  String session,
  String run,
  String line, {
  bool urgent = false,
  String? answerId,
  String? checkSinceId,
  bool requireAlwaysAsk = false,
}) async {
  final bytes = utf8.encode(line);
  if (bytes.length > ompMaxLineBytes ||
      bytes.contains(10) ||
      bytes.contains(13)) {
    throw ArgumentError('Invalid omp RPC line');
  }
  String? safeCheck;
  if (checkSinceId != null && checkSinceId.isNotEmpty) {
    if (!_safeSinceId.hasMatch(checkSinceId)) {
      return const HostShellResult(exitCode: 12, stdout: [], stderr: []);
    }
    safeCheck = checkSinceId;
  }
  final mode = urgent
      ? 'urgent'
      : safeCheck != null
      ? 'check'
      : '';
  return shell.run(
    ompWriteScript,
    [
      session,
      run,
      '${bytes.length}',
      mode,
      answerId ?? '',
      safeCheck ?? '',
      requireAlwaysAsk ? 'always-ask' : '',
    ],
    stdin: bytes,
    timeout: const Duration(seconds: 65),
  );
}

/// Arguments: session, run, byteCount, mode (`''`|`urgent`|`check`),
/// answerId (or empty), checkSinceId (or empty), optional requireMode (`always-ask`).
/// Exit 2 invalid input, 3 duplicate answer, 4 dead run, 6 lock timeout,
/// 8 unowned/unready session, 10 stale (`unknown_since`),
/// 11 approval mismatch (`ever_yolo`/yolo), 12 unverifiable cursor check.
const ompWriteScript =
    ompShState +
    r'''
[ "$#" = 6 ] || [ "$#" = 7 ] || exit 64
run_dir "$1" "$2"
case "$3" in ''|*[!0-9]*) exit 64 ;; esac
case "$4" in ''|urgent|check) ;; *) exit 64 ;; esac
req_mode=${7:-}
case "$req_mode" in ''|always-ask) ;; *) exit 64 ;; esac
[ -d "$rd" ] || exit 4
[ "$3" -le 16777216 ] || exit 2
stage=$(mktemp -d "$rd/.write.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
part="$stage/line"
head -c 16777217 > "$part"
[ "$(wc -c < "$part")" = "$3" ] && [ "$(wc -l < "$part")" = 0 ] || exit 2
printf '\n' >> "$part"
if [ -n "$5" ]; then
  printf '%s\n' "$5" > "$stage/id"
fi
''' +
    ompShDetach +
    r'''
writer=$(cat <<'OMP_WRITE'
''' +
    ompShState +
    runShLiveness +
    runShLock +
    runShDeliver +
    r'''
[ "$4" != urgent ] || urgent=true
acquire
[ -f "$rd/ready" ] && [ ! -L "$rd/ready" ] || exit 8
if [ "$6" = always-ask ]; then
  if [ -f "$rd/ever_yolo" ] && [ ! -L "$rd/ever_yolo" ]; then exit 11; fi
  if [ -f "$rd/approval.yml" ] && grep -q 'approvalMode: yolo' "$rd/approval.yml" 2>/dev/null; then exit 11; fi
fi
chk_bytes=0
if [ "$4" = check ] && [ -n "$5" ]; then
  case "$5" in
    *[!A-Za-z0-9_.:-]*) exit 64 ;;
  esac
  [ "${#5}" -le 128 ] || exit 64
  alive && [ -p "$rd/in" ] && [ ! -L "$rd/in" ] || exit 4
  cid="cw.chk.$$"
  from_bytes=$(wc -c < "$rd/out.jsonl" 2>/dev/null || printf 0)
  chk=$(printf '{"id":"%s","type":"get_entries","since":"%s"}' "$cid" "$5")
  printf '%s\n' "$chk" > "$stage/chk"
  chk_bytes=$(wc -c < "$stage/chk")
  deliver "$stage/chk"
  has_b64=0
  if command -v base64 >/dev/null 2>&1; then has_b64=1; fi
  : > "$stage/buf"
  end=$(($(date +%s)+5))
  verified=0
  while [ "$(date +%s)" -lt "$end" ] && alive; do
    cur_bytes=$(wc -c < "$rd/out.jsonl" 2>/dev/null || printf 0)
    if [ "$cur_bytes" -gt "$from_bytes" ]; then
      tail -c "+$((from_bytes+1))" "$rd/out.jsonl" 2>/dev/null > "$stage/chunk" || :
      chunk_bytes=$(wc -c < "$stage/chunk")
      if [ "$chunk_bytes" -gt 0 ]; then
        cat "$stage/chunk" >> "$stage/buf"
        from_bytes=$((from_bytes + chunk_bytes))
      fi
      if [ -s "$stage/buf" ]; then
        last_byte=$(tail -c 1 "$stage/buf" | od -An -tx1 | tr -d ' \n')
        if [ "$last_byte" = 0a ]; then
          cp "$stage/buf" "$stage/lines"
          : > "$stage/buf"
        else
          sed '$d' "$stage/buf" > "$stage/lines"
          sed -n '$p' "$stage/buf" > "$stage/rem"
          mv -f "$stage/rem" "$stage/buf"
        fi
        while IFS= read -r l; do
          [ -n "$l" ] || continue
          candidate=
          if printf '%s' "$l" | grep -Eq "\"id\"[[:space:]]*:[[:space:]]*\"$cid\""; then
            candidate=$l
          elif [ "$has_b64" = 1 ] &&
               printf '%s' "$l" | grep -Eq '"type"[[:space:]]*:[[:space:]]*"rpc_chunk"' &&
               printf '%s' "$l" | grep -Eq '"index"[[:space:]]*:[[:space:]]*0([^0-9]|$)'; then
            b64=$(printf '%s' "$l" | sed -n 's/.*"data"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
            prefix=$(printf '%s' "$b64" | base64 -d 2>/dev/null | head -c 256 || :)
            if printf '%s' "$prefix" | grep -Eq "\"id\"[[:space:]]*:[[:space:]]*\"$cid\""; then
              candidate=$prefix
            fi
          fi
          if [ -n "$candidate" ]; then
            case "$candidate" in
              *'"success":true'*|*'"success": true'*) verified=1; break 2 ;;
              *'"success":false'*|*'"success": false'*)
                case "$candidate" in
                  *'"code":"unknown_since"'*|*'"code": "unknown_since"'*) exit 10 ;;
                  *) exit 12 ;;
                esac ;;
            esac
          fi
        done < "$stage/lines"
      fi
    fi
    sleep 0.05
  done
  [ "$verified" = 1 ] || exit 12
fi
line_bytes=$(wc -c < "$stage/line")
deliver "$stage/line"
printf '%s\n' "$((chk_bytes + line_bytes))" > "$stage/bytes"
OMP_WRITE
)
writer_only=true
detach sh -c "$writer" sh "$1" "$2" "$stage" "$4" "$6" "$req_mode"
trap - EXIT
end=$(($(date +%s)+55))
while [ ! -s "$stage/status" ]; do
  if [ -f "$stage/exchange" ] && ! running "$stage/exchange" && [ ! -s "$stage/status" ]; then
    rm -rf "$stage"
    exit 1
  fi
  if [ "$(date +%s)" -ge "$end" ]; then
    : > "$stage/abandoned"
    [ ! -s "$stage/status" ] || rm -rf "$stage"
    exit 1
  fi
  sleep 0.05
done
code=$(cat "$stage/status")
if [ "$code" = 0 ] && [ -s "$stage/bytes" ]; then cat "$stage/bytes"; fi
rm -rf "$stage"
exit "$code"
''';
