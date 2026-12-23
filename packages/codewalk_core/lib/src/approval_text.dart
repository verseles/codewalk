import 'dart:convert';
import 'dart:math';

import 'credential_text.dart';

/// Replaces the credentials in what a person is asked to approve.
///
/// The value decides, not the name before it: a replaced part looks like
/// nothing a person could read as a command, a host or a target, except for the
/// value of a password assignment and the password of a URL, whose place says
/// what they are. It never holds shell syntax or a wildcard. In doubt the text
/// shows, unlike in [redactCredentialText], which serves the timeline and logs.
String redactApprovalText(String text) {
  final out = StringBuffer();
  var at = 0;
  for (final (start, end) in approvalSecrets(text)) {
    out
      ..write(text.substring(at, start))
      ..write(credentialRedaction);
    at = end;
  }
  return at == 0 ? text : (out..write(text.substring(at))).toString();
}

/// Where the credentials of [text] are, in order and apart.
List<(int, int)> approvalSecrets(String text) {
  int order((int, int) a, (int, int) b) => a.$1.compareTo(b.$1);
  final uses = _Uses(text);
  final found = [
    for (final match in _shape.allMatches(text))
      if (_isShape(match)) (match.start, match.end),
    ..._keyLines(text),
    ..._assigned(text, uses),
    ..._named(text, uses),
  ]..sort(order);
  final urls = _urls(text);
  var url = 0;
  final spans = <(int, int)>[
    for (final match in _urlPassword.allMatches(text))
      (match.end - match[1]!.length, match.end),
    // A token may be the user itself.
    for (final match in _urlUser.allMatches(text))
      if (_shape.matchAsPrefix(match[1]!) case final shape?
          when shape.end == match[1]!.length && _isShape(shape))
        (match.end - shape.end, match.end),
  ];
  for (final span in found) {
    while (url < urls.length && urls[url].$2 <= span.$1) {
      url++;
    }
    // Inside a URL's authority and path only its user info holds one.
    if (url == urls.length || urls[url].$1 >= span.$2) spans.add(span);
  }
  spans.sort(order);
  var last = 0;
  return [
    for (final (start, end) in spans)
      if (start >= last) (start, last = end),
  ];
}

/// [value] of the argument [name]: a text of its own and no shell line, so it
/// goes whole or is read as any other text.
String redactApprovalArgument(String name, String value) {
  final secret = switch (_kindOf(name)) {
    null => false,
    _Kind.password => value.isNotEmpty,
    _Kind.other =>
      value.trim().contains('\n') ||
          _shape.allMatches(value).any(_isShape) ||
          value.split(_blank).any((word) => _isOpaque(word, quoted: true)) ||
          _authorized(value, 0, quoted: true).isNotEmpty,
  };
  return secret ? credentialRedaction : redactApprovalText(value);
}

/// Whether [value], the word of a list after [flag], is that flag's credential.
bool isFlagCredential(String flag, String value) =>
    flag.startsWith('-') &&
    _kindOf(flag) != null &&
    _isOpaque(value, quoted: true);

enum _Kind { password, other }

/// Longer names and words are not read: every repetition of a pattern has a
/// limit, since a long text can exhaust the engine's stack.
const _longestName = 200;
const _longestWord = 9999;

final _passwordName = RegExp(
  r'(?:password|passwd|passphrase|(?:^|_)pass|._pwd)$',
);
final _otherName = RegExp(
  r'(?:token|secrets?|credentials?|cookies?|api_?key|authorization|'
  r'(?:secret|access|private)key|._(?:key|auth))$',
);

/// What the last word of [name] says its value is.
_Kind? _kindOf(String name) {
  final words = name
      .substring(max(0, name.length - _longestName))
      .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
      .replaceAll(RegExp('[^A-Za-z0-9]+'), '_')
      .replaceFirst(RegExp('^_'), '')
      .toLowerCase();
  if (_passwordName.hasMatch(words)) return _Kind.password;
  return _otherName.hasMatch(words) ? _Kind.other : null;
}

final _blank = RegExp(r'\s');
final _word = RegExp(r'^[\w+~][\w+~-]*=*$');

/// A word in quotes may hold other punctuation, as long as it does not read as
/// a path, a URL or a host.
final _quotedWord = RegExp(
  r'''^(?![-/.~]|[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?:[:/]|$))'''
  r'''(?!.*:/)[^\s"'\\`|&;<>()$*?]+$''',
);
final _letterDigit = RegExp('[A-Za-z][^A-Za-z0-9]*(?=[0-9])');
final _digitLetter = RegExp('[0-9][^A-Za-z0-9]*(?=[A-Za-z])');

/// Whether [word] is long and mixed as no readable name is.
bool _isOpaque(String word, {bool quoted = false}) {
  if (word.length < 8 ||
      word.length > _longestWord ||
      !(quoted ? _quotedWord : _word).hasMatch(word)) {
    return false;
  }
  final changes = _changes(word);
  if (!word.contains('/')) {
    if (changes >= 4) return true;
  } else if ((word.length < 24 || word.contains('.')) &&
      changes * 2 < word.length) {
    // It may be a path, whose names do not change at every other character.
    return false;
  }
  return changes >= 3 &&
      word.length >= 16 &&
      !word.contains('-') &&
      !word.contains('_') &&
      _isMixed(word);
}

int _changes(String word) =>
    _letterDigit.allMatches(word).length + _digitLetter.allMatches(word).length;

bool _isMixed(String word) =>
    word.contains(RegExp('[A-Z]')) &&
    word.contains(RegExp('[a-z]')) &&
    word.contains(RegExp('[0-9]'));

/// Tokens known by their own prefix. No part of a path, a host or a longer word.
final _shape = RegExp(
  r'(?<![\w./~+-])(?:(sk-[\w-]{20,9999})|gh[pousr]_[A-Za-z0-9]{20,9999}|'
  r'github_pat_\w{20,9999}|glpat-[\w-]{20,9999}|xox[a-z]-[A-Za-z0-9-]{10,9999}|'
  r'AIza[\w-]{35}|[sr]k_live_[A-Za-z0-9]{16,9999}|npm_[A-Za-z0-9]{36}|'
  r'hf_[A-Za-z0-9]{30,9999}|eyJ[\w-]{8,9999}\.[\w-]{8,9999}\.[\w-]{8,9999})(?![\w./@*?$(+-])',
);

/// `sk-` alone also starts readable names.
bool _isShape(Match match) =>
    match[1] == null || _isMixed(match[1]!) && _changes(match[1]!) >= 4;

final _urlEnd = RegExp(r'''[\s"'\\`|&;<>()$?#]''');
final _urlPassword = RegExp(
  r'''://[^\s"'\\`|&;<>()$*/?#:@]{0,999}:'''
  r'''([^\s"'\\`|&;<>()$*/?#@{}[\]]{1,999})(?=@)''',
);

final _urlUser = RegExp(
  r'''://([\w.-]{1,999})(?=(?::[^\s"'\\`|&;<>()$*/?#@]{0,999})?@)''',
);

/// The authority and the path of each URL.
List<(int, int)> _urls(String text) {
  final urls = <(int, int)>[];
  var at = text.indexOf('://');
  while (at >= 0) {
    final end = text.indexOf(_urlEnd, at);
    urls.add((at, end < 0 ? text.length : end));
    at = text.indexOf('://', urls.last.$2);
  }
  return urls;
}

final _keyBegin = RegExp(
  '-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY(?: BLOCK)?-----',
);

/// Also one escaped once or more, as in a string inside a string.
const _lineBreak = r'[ \t]{0,999}(?:\r?\n|(?:\\{1,9}r)?\\{1,9}n)[ \t]{0,999}';
final _keyHeaders = RegExp(
  '(?:$_lineBreak(?:Proc-Type|DEK-Info|Version|Comment|Hash|Charset|MessageID)'
  r': [^\r\n\\]{1,999}){1,9}',
);
final _keyLine = RegExp(
  '$_lineBreak([A-Za-z0-9+/]{0,9999}={0,2})(?![\\w./*?\$(+=-])',
);

/// PGP writes a checksum before it.
final _keyEnd = RegExp('(?:$_lineBreak=[A-Za-z0-9+/]{4})?$_lineBreak-----END ');

/// The lines of private keys that no program or path looks like.
Iterable<(int, int)> _keyLines(String text) sync* {
  for (final begin in _keyBegin.allMatches(text)) {
    var at = begin.end;
    var length = 0;
    while (true) {
      at = _keyHeaders.matchAsPrefix(text, at)?.end ?? at;
      final line = _keyLine.matchAsPrefix(text, at);
      if (line == null) break;
      at = line.end;
      final body = line[1]!;
      if (body.isEmpty) continue;
      // The last line completes the base64 of the ones before it.
      final last =
          length > 0 &&
          (length + body.length) % 4 == 0 &&
          _keyEnd.matchAsPrefix(text, at) != null;
      if (body.length < 40 && !last) break;
      length += body.length;
      if (!body.startsWith('/') &&
          (last
              ? body.contains(RegExp('[A-Z0-9=]'))
              // A random line has few digits at times, so it asks no more.
              : _isMixed(body) && _changes(body) >= 4)) {
        yield (at - body.length, at);
      }
    }
  }
}

/// Where a shell reads assignments.
final _command = RegExp(
  r'''(?:(?<![\w-])(?:(?:env|export|-e)[ \t]|--env[ \t=])'''
  r'''(?:[ \t]{0,999}(["']))?|[;|&(`\n]|^)[ \t]{0,999}''',
);
final _assignment = RegExp(r'([A-Za-z_]\w{0,999})=');
final _whole = RegExp(
  r'''(["'])([^\s"'\\$`/*?{}[\]|&;<>()]{1,9999})\1|([^\s"'\\$`/*?{}[\]|&;<>()]{1,9999})''',
);
final _quotedValue = RegExp(r'''(["'])([^\s"'\\`|&;<>()$*?]{1,9999})\1''');
final _wordEnd = RegExp(r'[\s|&;<>()`]|$');

/// A word before a parenthesis is called, so it is no value.
const _noCall = r'(?![ \t]{0,999}\()';
final _valueEnd = RegExp('$_noCall(?:[\\s|&;<>)`]|\$)');
final _expansion = RegExp(r'\$(?:env:)?\{?[!#]?([A-Za-z_]\w{0,999})');
final _plain = RegExp(r'^(?:true|false|yes|no|on|off|none|[\d.]+)$');

final _passwordWord = RegExp(
  r'(?<!\w)\w{0,999}(?:pass(?:word|wd|phrase)?|pwd)(?!\w)',
  caseSensitive: false,
);

/// The names [text] itself uses, read when first asked for.
final class _Uses {
  _Uses(this.text);

  final String text;

  late final expanded = {
    for (final use in _expansion.allMatches(text)) use[1]!,
  };

  /// The names for a password that stand in it more than once: a program may
  /// read its environment without a `$`.
  late final repeated = () {
    final seen = <String>{};
    return {
      for (final word in _passwordWord.allMatches(text))
        if (!seen.add(word[0]!)) word[0]!,
    };
  }();
}

/// `NAME=value` before a command: a password whole, any other when opaque. One
/// the text itself uses may be a part of the command, so it shows.
Iterable<(int, int)> _assigned(String text, _Uses uses) sync* {
  if (!text.contains('=') || !_credential.hasMatch(text)) return;
  var done = 0;
  for (final command in _command.allMatches(text)) {
    if (command.start < done) continue;
    var at = command.end;
    while (true) {
      final name = _assignment.matchAsPrefix(text, at);
      if (name == null) break;
      at = name.end;
      final kind = _kindOf(name[1]!);
      final value = switch (kind) {
        _Kind.password => _whole.matchAsPrefix(text, at),
        _ =>
          _quotedValue.matchAsPrefix(text, at) ??
              _whole.matchAsPrefix(text, at),
      };
      final open = command[1];
      if (kind != null && value != null) {
        final quoted = value[1] != null;
        final word = quoted ? value[2]! : value[0]!;
        final start = value.start + (quoted ? 1 : 0);
        if ((open == null
                ? _valueEnd.matchAsPrefix(text, value.end) != null
                : text.startsWith(open, value.end)) &&
            !_plain.hasMatch(word.toLowerCase()) &&
            !uses.expanded.contains(name[1]) &&
            (_isOpaque(word, quoted: quoted) ||
                kind == _Kind.password && !uses.repeated.contains(name[1]))) {
          yield (start, start + word.length);
        }
      }
      if (open != null) break;
      at = _afterWord(text, at);
      final blank = _blanks.matchAsPrefix(text, at);
      if (blank == null) break;
      at = blank.end;
    }
    done = at;
  }
}

final _blanks = RegExp(r'[ \t]{1,999}');

/// Where the shell word at [at] ends, quoted parts included. A quote that never
/// closes is an apostrophe.
int _afterWord(String text, int at) {
  for (; at < text.length; at++) {
    final char = text[at];
    if (char == r'\') {
      at++;
    } else if (char == '"' || char == "'") {
      at = _closing(text, at) ?? at;
    } else if (_wordEnd.matchAsPrefix(text, at) != null) {
      break;
    }
  }
  return min(at, text.length);
}

/// Where the quote at [open] closes. Only the last of its kind does not, so
/// the text is read to its end in vain once.
int? _closing(String text, int open) {
  final quote = text[open];
  for (var at = open + 1; at < text.length; at++) {
    if (text[at] == quote) return at;
    if (text[at] == r'\' && quote == '"') at++;
  }
  return null;
}

/// The last word of a name that may be a credential's.
final _credential = RegExp(
  '(?:pass(?:word|wd|phrase)?|pwd|token|secrets?|credentials?|cookies?|key|'
  r'auth(?:orization)?)(?![\w-])',
  caseSensitive: false,
);
final _nameUnit = RegExp(r'[\w.-]');
final _nameQuote = RegExp(r'''\\{0,9}["']''');

/// What stands before the name of a `name=value`.
final _pairStart = RegExp(r'''[\s=;|&(`?"']''');
final _spacedPair = RegExp(r'''[ \t]{1,999}=[ \t]{1,999}(?=\\{0,9}["'])''');
final _user = RegExp(
  r'''(?<![\w-])(?:-[uU]|--(?:proxy-)?user)(?:[ \t]{1,999}|=)["']?'''
  r'''[^\s"'\\`|&;<>()$*/@:]{1,999}:''',
);
final _next = RegExp(
  r'''(\\{0,9}["'])([^\s"'\\`|&;<>()$*?]{1,9999})\1|'''
  // Up to a `=` inside it, or each name of `token=token=` reads all the others.
  r'''([^\s"'\\`|&;<>()$*?=]{1,9999}={0,9})'''
  '$_end',
);
const _end = _noCall + r'''(?=[\s"'`|&;<>)]|\\{1,9}["']|$)''';
final _cookie = RegExp(r'''[\w.-]{1,999}=([^\s"'\\;=]{0,9999}={0,9})''');
final _cookieEnd = RegExp(_end);
final _nextCookie = RegExp(r'''[^"';\r\n]{0,9999};[ \t]{0,999}''');
final _scheme = RegExp(
  r'''(?:\\{0,9}["'])?(?:([A-Za-z][\w-]{0,99})[ \t]{1,999})?'''
  r'''([^\s"'\\`|&;<>()$*?]{1,9999})'''
  '$_end',
);

/// The next whole word after the name of a credential, when it is opaque. A
/// flag, a header, a JSON key, a cookie, a query parameter and the name of a
/// `name=value` are such names; a bare word is not.
Iterable<(int, int)> _named(String text, _Uses uses) sync* {
  for (final word in _credential.allMatches(text)) {
    var from = word.start;
    while (from > 0 &&
        word.start - from < _longestName &&
        _nameUnit.hasMatch(text[from - 1])) {
      from--;
    }
    final name = text.substring(from, word.end);
    if (_kindOf(name) == null) continue;
    final before = from == 0 ? '' : text[from - 1];
    if (before == r'$') continue;
    final quoted = before == '"' || before == "'";
    var at = word.end;
    final close = quoted ? _nameQuote.matchAsPrefix(text, at) : null;
    if (close != null) {
      at = _blanks.matchAsPrefix(text, close.end)?.end ?? close.end;
    }
    final flag = close == null && name.startsWith('-');
    final pair =
        close == null &&
        (before == '' || _pairStart.hasMatch(before)) &&
        !uses.expanded.contains(name);
    final mark = at < text.length ? text[at] : '';
    final blanks = _blanks.matchAsPrefix(text, mark == ':' ? at + 1 : at)?.end;
    final value = switch (mark) {
      ':' => blanks ?? (quoted ? at + 1 : null),
      '=' when flag || pair => at + 1,
      _ when flag => blanks,
      _ when pair => _spacedPair.matchAsPrefix(text, at)?.end,
      _ => null,
    };
    if (value == null) continue;
    final lower = name.toLowerCase();
    final open = _nameQuote.matchAsPrefix(text, value)?.end;
    final inQuotes = quoted && close == null || open != null;
    if (mark == ':' && lower.endsWith('authorization')) {
      yield* _authorized(text, value, quoted: inQuotes);
    } else if (lower.endsWith('cookie') &&
        _cookie.matchAsPrefix(text, open ?? value) != null) {
      yield* _cookies(text, open ?? value, quoted: inQuotes);
    } else {
      yield* _opaqueAt(text, value, quoted: inQuotes);
    }
  }
  for (final user in _user.allMatches(text)) {
    yield* _opaqueAt(text, user.end);
  }
}

/// The word at [at]; [quoted] says it stands inside a pair of quotes.
Iterable<(int, int)> _opaqueAt(
  String text,
  int at, {
  bool quoted = false,
}) sync* {
  final value = _next.matchAsPrefix(text, at);
  if (value == null) return;
  final word = value[2] ?? value[3]!;
  if (!_isOpaque(word, quoted: quoted || value[2] != null)) return;
  final start = value.start + (value[1]?.length ?? 0);
  yield (start, start + word.length);
}

/// The pairs of a Cookie header, up to the end of its quoted text. Out of
/// quotes the first `;` ends the command.
Iterable<(int, int)> _cookies(
  String text,
  int at, {
  required bool quoted,
}) sync* {
  var pair = _cookie.matchAsPrefix(text, at);
  while (pair != null) {
    if (_isOpaque(pair[1]!, quoted: quoted) &&
        _cookieEnd.matchAsPrefix(text, pair.end) != null) {
      yield (pair.end - pair[1]!.length, pair.end);
    }
    final next = quoted ? _nextCookie.matchAsPrefix(text, pair.end) : null;
    pair = next == null ? null : _cookie.matchAsPrefix(text, next.end);
  }
}

/// The word after the scheme of an Authorization header, or its only word.
Iterable<(int, int)> _authorized(
  String text,
  int at, {
  required bool quoted,
}) sync* {
  final value = _scheme.matchAsPrefix(text, at);
  if (value == null) return;
  final word = value[2]!;
  if (_isOpaque(word, quoted: quoted) ||
      value[1]?.toLowerCase() == 'basic' && _isBasic(word)) {
    yield (value.end - word.length, value.end);
  }
}

/// Whether [word] is the base64 of `user:password`.
bool _isBasic(String word) {
  try {
    return RegExp(
      r'^[\x20-\x7E]+:[\x20-\x7E]*$',
    ).hasMatch(latin1.decode(base64.decode(base64.normalize(word))));
  } on FormatException {
    return false;
  }
}
