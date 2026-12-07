import 'package:codewalk_core/codewalk_core.dart';

import 'project_file_reader.dart';

/// Maximum number of structured mentions accepted in a single prompt/command.
const int openCodeMaxMentionsPerPrompt = 64;

/// Encoded structured mention arrays ready for `POST /api/session/:id/prompt`
/// or `POST /api/session/:id/command`.
final class OpenCodeEncodedMentions {
  const OpenCodeEncodedMentions({
    required this.files,
    required this.agents,
    required this.skills,
  });

  final List<Map<String, Object?>> files;
  final List<Map<String, Object?>> agents;
  final List<Map<String, Object?>> skills;

  bool get isEmpty => files.isEmpty && agents.isEmpty && skills.isEmpty;
}

final _controlChars = RegExp(r'[\x00-\x1F\x7F]');

/// Validates and converts canonical [mentions] into OpenCode `PromptInput`
/// `files`, `agents`, and `skills` entries.
///
/// File mentions require [projectDirectory] and a safe project-relative
/// `target` (never absolute, never escaping `..`, never containing control
/// characters). Returns a finite refusal string on any invalid mention so
/// unsafe references are never sent.
({OpenCodeEncodedMentions? encoded, String? refusal}) encodeOpenCodeMentions({
  required String text,
  required List<MentionRef> mentions,
  String? projectDirectory,
}) {
  if (mentions.isEmpty) {
    return (
      encoded: const OpenCodeEncodedMentions(files: [], agents: [], skills: []),
      refusal: null,
    );
  }
  if (mentions.length > openCodeMaxMentionsPerPrompt) {
    return (encoded: null, refusal: 'tooManyMentions');
  }

  final files = <Map<String, Object?>>[];
  final agents = <Map<String, Object?>>[];
  final skills = <Map<String, Object?>>[];

  for (final ref in mentions) {
    Map<String, Object?>? mentionSpan;
    if (ref.start != null && ref.end != null) {
      final start = ref.start!;
      final end = ref.end!;
      if (start < 0 || end < start || end > text.length) {
        return (encoded: null, refusal: 'invalidMentionRange');
      }
      mentionSpan = {
        'start': start,
        'end': end,
        'text': text.substring(start, end),
      };
    }

    switch (ref.kind.known) {
      case MentionKind.file:
        final root = projectDirectory;
        if (root == null ||
            root.isEmpty ||
            root.trim().isEmpty ||
            _controlChars.hasMatch(root)) {
          return (encoded: null, refusal: 'missingProjectDirectory');
        }
        final isWindows = openCodeWindowsRoot(root);
        final segments = openCodeRelativeSegments(
          ref.target,
          windows: isWindows,
        );
        if (segments == null || _controlChars.hasMatch(ref.target)) {
          return (encoded: null, refusal: 'unsafeMention');
        }
        final relative = segments.join('/');
        final uri = _buildProjectFileUri(root, relative, windows: isWindows);
        if (uri == null) {
          return (encoded: null, refusal: 'unsafeMention');
        }
        files.add({'uri': uri, 'name': relative, 'mention': ?mentionSpan});

      case MentionKind.agent:
        final name = ref.target;
        if (name.isEmpty ||
            name.trim().isEmpty ||
            name.length > 256 ||
            _controlChars.hasMatch(name)) {
          return (encoded: null, refusal: 'unsafeMention');
        }
        agents.add({'name': name, 'mention': ?mentionSpan});

      case MentionKind.skill:
        final id = ref.target;
        if (id.isEmpty ||
            id.trim().isEmpty ||
            id.length > 512 ||
            _controlChars.hasMatch(id)) {
          return (encoded: null, refusal: 'unsafeMention');
        }
        skills.add({'id': id, 'mention': ?mentionSpan});

      case MentionKind.session:
      case MentionKind.item:
      case null:
        return (encoded: null, refusal: 'unsupportedMention');
    }
  }

  return (
    encoded: OpenCodeEncodedMentions(
      files: List.unmodifiable(files),
      agents: List.unmodifiable(agents),
      skills: List.unmodifiable(skills),
    ),
    refusal: null,
  );
}

String? _buildProjectFileUri(
  String root,
  String relativePosix, {
  required bool windows,
}) {
  if (windows) {
    final cleanRoot = root
        .replaceAll('/', r'\')
        .replaceAll(RegExp(r'\\+$'), '');
    if (cleanRoot.isEmpty) return null;
    final joined = '$cleanRoot\\${relativePosix.replaceAll('/', r'\')}';
    return Uri.file(joined, windows: true).toString();
  }
  if (!root.startsWith('/')) return null;
  final cleanRoot = root.length > 1
      ? root.replaceAll(RegExp(r'/+$'), '')
      : root;
  final joined = cleanRoot == '/'
      ? '/$relativePosix'
      : '$cleanRoot/$relativePosix';
  return Uri.file(joined, windows: false).toString();
}
