import 'dart:convert';

typedef ProjectIconRun =
    Future<String> Function(List<String> roots, Duration timeout);

/// A folder on a drive of Windows.
final _ofDrive = RegExp(r'^[A-Za-z]:[\\/]');

/// Read conventional PNG favicons
/// in one bounded trip, without following links or executing project code.
Future<Map<String, Uri>> readProjectIcons(
  ProjectIconRun? run,
  Iterable<String> projects,
) async {
  final roots = projects
      .where(
        (root) =>
            (root.startsWith('/') || _ofDrive.hasMatch(root)) &&
            !root.contains('\x00') &&
            !root
                .split(_ofDrive.hasMatch(root) ? RegExp(r'[\\/]') : '/')
                .contains('..') &&
            root.length <= 1024,
      )
      .take(64)
      .toList();
  final icons = <String, Uri>{};
  if (roots.isEmpty || run == null) return icons;
  try {
    final output = await run(roots, const Duration(seconds: 4));
    for (final line in const LineSplitter().convert(output)) {
      final fields = line.split(' ');
      if (fields.length != 2) continue;
      final index = int.tryParse(fields.first);
      final png = fields.last;
      if (index == null ||
          index < 1 ||
          index > roots.length ||
          png.length > 64000 ||
          !png.startsWith('iVBORw0KGgo')) {
        continue;
      }
      icons[roots[index - 1]] = Uri.dataFromBytes(
        base64Decode(png),
        mimeType: 'image/png',
      );
    }
  } on Object {
    // Optional artwork must never hide the project list.
  }
  return icons;
}

const projectIconsScript = r'''
i=0
total=0
limit=262144
stop=0
physical() {
  real=$(cd -- "$1" 2>/dev/null && pwd -P && printf x) || return 1
  real=${real%x}
  [ "${real%?}" = "$1" ]
}
for root do
  i=$((i+1))
  while case "$root" in */) true ;; *) false ;; esac; do root=${root%/}; done
  [ -n "$root" ] || root=/
  physical "$root" || continue
  for dir in "$root" "${root%/}/public" "${root%/}/web"; do
    file="$dir/favicon.png"
    physical "$dir" && [ ! -L "$file" ] && [ -f "$file" ] && [ -r "$file" ] || continue
    size=$(wc -c < "$file") || continue
    [ "$size" -gt 0 ] && [ "$size" -le 48000 ] || continue
    encoded=$(dd if="$file" bs=48000 count=1 2>/dev/null | base64 | tr -d '\n')
    line="$i $encoded"
    if [ $((total + ${#line} + 1)) -gt "$limit" ]; then
      stop=1
      break
    fi
    printf '%s\n' "$line"
    total=$((total + ${#line} + 1))
    break
  done
  [ "$stop" -eq 0 ] || break
done
''';
