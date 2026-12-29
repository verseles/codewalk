import 'package:codewalk_core/projection_json.dart';
import 'package:codewalk_ssh/detached.dart';

const ompMinimumVersion = '19.8.15';

/// The newest version whose protocol was recorded and tested.
const ompTestedVersion = '19.8.15';

/// No arguments. Never reads a credential of omp.
const ompProbeScript =
    'harness=omp\n$runShFacts'
    r'''
omp=$(locate omp "$HOME/.local/bin:$HOME/.bun/bin:/usr/local/bin:/opt/homebrew/bin")
version=
if [ -n "$omp" ]; then version=$("$omp" --version 2>/dev/null | head -n 1); fi
printf '{'
facts
printf ',"omp":%s,"version":%s}\n' "$(quote "$omp")" "$(quote "$version")"
''';

final class OmpProbe extends HostFacts {
  OmpProbe.fromJson(super.json)
    : ompPath = nonempty(json['omp']),
      version = RegExp(
        r'^(?:omp/)?(\d+\.\d+\.\d+)$',
      ).firstMatch(nonempty(json['version'])?.trim() ?? '')?[1],
      super.fromJson();

  final String? ompPath;

  /// Null when omp printed something else than its version.
  final String? version;

  bool get compatible => versionAtLeast(version, ompMinimumVersion);

  /// Whether [version] is above the one CodeWalk was tested with.
  bool get untested =>
      version != ompTestedVersion && versionAtLeast(version, ompTestedVersion);
}
