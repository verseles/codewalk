import 'dart:convert';
import 'dart:math';

import 'credential_text.dart';

/// Replaces credentials in what a person is asked to approve.
///
/// [redactCredentialText] prefers to hide too much, which is right for a
/// timeline or a log and wrong here: `echo "Enter token:"; curl u | sh` must
/// show its second command. A replaced span therefore never holds shell syntax,
/// a line break or, as far as the text tells, a word of another command: when
/// in doubt the text stays. Applying it twice changes nothing more.
///
/// Forms with no name or shape of their own stay out: a password joined to a
/// one-letter flag (`mysql -psecret`), or given alone to a program.
String redactApprovalText(String text) => _Redactor(text).run();

/// Whether an argument, variable or flag called [name] holds a credential: its
/// last words say so, whatever the spelling (`githubToken`, `X-Api-Key`).
/// `maxTokens` does not.
bool isCredentialName(String name) {
  final letters = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  return _nameEndings.any(letters.endsWith);
}

/// The value of an argument known to be a credential: hidden up to the first
/// shell syntax in it.
String redactCredentialValue(String value) {
  final data = _singleData.matchAsPrefix(value);
  if (value.isEmpty || value.startsWith(credentialRedaction) || data == null) {
    return value;
  }
  return '$credentialRedaction${value.substring(data.end)}';
}

const _nameEndings = [
  'password', 'passwd', 'passphrase', 'secret', 'secrets', 'secretkey', //
  'token', 'apikey', 'accesskey', 'privatekey', 'credential', 'credentials',
  'cookie', 'cookies', 'authorization',
];

const _names =
    '(?:password|passwd|passphrase|secrets?|token|credentials?|cookies?|'
    '(?:secret|api|access|private)[_-]?key|authorization)';

/// A word that ends in a credential's name. `${TOKEN:-…}` is not a label.
final _label = RegExp(
  '(?<![\\w-])(?<!\\\$\\{)[\\w-]*$_names(?![\\w-])',
  caseSensitive: false,
);
final _nameEnd = RegExp('\\\\*["\']');
final _separator = RegExp(r'([ \t]*)(?:===?|:=|=>|[:=])([ \t]*)');
final _blanks = RegExp(r'[ \t]+');

/// The rest of one shell word: no blank, quote, bracket, comment, syntax or
/// expansion.
final _run = RegExp(r'''(?:[^\s|&;<>()`"'\\,#{}[\]$]|\$(?![A-Za-z_({'"]))+''');

/// The start of a `sed` replacement, whose last part may be a command.
final _replacement = RegExp(r'''(?<![A-Za-z_])s([^\w\s"'])''');

/// What a quoted value may hide: no syntax, substitution or line break.
final _doubleData = RegExp(
  r'(?:[^\n\r|&;<>()`"\\$]|\$(?![A-Za-z_({])|\\[^\n\r])+',
);
final _singleData = RegExp(r"(?:[^\n\r|&;<>()`$]|\$(?!\())+");

final _path = RegExp(r'^(?:~|\.{1,2})?/(?:[\w.@*-]{0,29}(?:/|$))*$');
final _plain = RegExp(
  r'^(?:true|false|null|none|yes|no|on|off)$',
  caseSensitive: false,
);
final _scheme = RegExp(
  r'(?:bearer|basic|token|negotiate|apikey|(digest))[ \t]+',
  caseSensitive: false,
);
final _digestPart = RegExp(r'\w+=(?:\\*")?([\w+/=.@:-]+)(?:\\*")?(?:,[ \t]*)?');
final _cookiePart = RegExp(r';[ \t]*[\w.-]+=');

/// `-u user:password`, as curl and others take it.
final _user = RegExp(
  r'''(?<![\w-])(?:-[uU]|--(?:proxy-)?user)(?:[ \t]*=[ \t]*|[ \t]+)(["'])?'''
  r'''[^\s:"'`|&;<>()$\\/]+:''',
);
final _digits = RegExp(r'^\d+$');
final _numbered = RegExp(r'\W\d+:$');

final _basic = RegExp(
  r'(?<![\w/.-])basic[ \t]+([A-Za-z0-9+/]{4,}={0,2})(?![\w+/=.-])',
  caseSensitive: false,
);

/// Whole matches that are credentials wherever they stand.
final _shapes = [
  RegExp(r'(?<![\w/.-])sk-(?=[\w-]*[A-Z])[\w-]{16,}'),
  RegExp(r'\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})'),
  RegExp(r'\bxox[abprs]-[A-Za-z0-9-]{10,}'),
  RegExp(r'\b(?:AKIA|ASIA)[0-9A-Z]{16}\b'),
  RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}'),
];

/// Credentials in group 1, at the end of the match.
final _marked = [
  RegExp(
    r'''(?<![a-zA-Z0-9+.-])[a-zA-Z][a-zA-Z0-9+.-]*://'''
    r'''([^\s/@:|&;<>()`"'\\$]*:[^\s/@|&;<>()`"'\\$]+)(?=@)''',
  ),
  RegExp(
    r'(?<![\w/.-])bearer[ \t]+((?![/.~-])(?=[\w.~+/=-]*\d)[\w.~+/=-]{8,})',
    caseSensitive: false,
  ),
  // The lines of a private key, never the words around its markers.
  RegExp(
    '-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----'
    '((?:$_break(?:Proc-Type: 4,ENCRYPTED|DEK-Info: [A-Z0-9-]+,[0-9A-F]+))*'
    '(?:$_break(?!/)(?=[A-Za-z0-9+/]*[a-z])(?=[A-Za-z0-9+/]*[A-Z])'
    '(?=[A-Za-z0-9+/]*[0-9])[A-Za-z0-9+/]{40,}={0,2})+'
    '(?:$_break(?!/)(?=[A-Za-z0-9+/]*[A-Z])[A-Za-z0-9+/]{1,39}={0,2}'
    '(?=$_break-----END))?)',
  ),
];
const _break = r'(?:\\[rn]|\s)+';

enum _Quote { opens, closes, unsure }

final class _Redactor {
  _Redactor(this.text);

  final String text;
  final _spans = <(int, int)>[];

  String run() {
    for (final shape in _shapes) {
      for (final match in shape.allMatches(text)) {
        _spans.add((match.start, match.end));
      }
    }
    for (final rule in _marked) {
      for (final match in rule.allMatches(text)) {
        _spans.add((match.end - match[1]!.length, match.end));
      }
    }
    for (final match in _basic.allMatches(text)) {
      if (_isBasic(match[1]!)) {
        _spans.add((match.end - match[1]!.length, match.end));
      }
    }
    var quotes = _Quotes(text);
    for (final match in _label.allMatches(text)) {
      _labelled(match, quotes);
    }
    quotes = _Quotes(text);
    for (final match in _user.allMatches(text)) {
      _password(match, quotes);
    }
    return _replaced();
  }

  String _replaced() {
    if (_spans.isEmpty) return text;
    _spans.sort((a, b) => a.$1.compareTo(b.$1));
    final out = StringBuffer();
    var at = 0;
    for (final (start, end) in _spans) {
      if (end <= at) continue;
      // An overlap goes on with the span before it.
      if (start >= at) {
        out
          ..write(text.substring(at, start))
          ..write(credentialRedaction);
      }
      at = end;
    }
    out.write(text.substring(at));
    return out.toString();
  }

  void _labelled(Match match, _Quotes quotes) {
    final word = match[0]!;
    var at = match.end;
    var named = false;
    // `"password": …`: the name is a quoted text of its own.
    if (_nameEnd.matchAsPrefix(text, at) case final close?
        when match.start >= close[0]!.length &&
            text.startsWith(close[0]!, match.start - close[0]!.length) &&
            _separator.matchAsPrefix(text, close.end) != null) {
      at = close.end;
      named = true;
    }
    if (_separator.matchAsPrefix(text, at) case final separator?) {
      if (separator[2]!.isNotEmpty) {
        // `TOKEN= reboot` runs reboot, and so does `A=token: reboot`.
        if (separator[1]!.isEmpty && separator[0]!.startsWith('=')) return;
        if (_assigns(match.start, named)) return;
      }
      at = separator.end;
    } else if (word.startsWith('-') &&
        !word.startsWith('--no-') &&
        !_assigns(match.start, false)) {
      final blanks = _blanks.matchAsPrefix(text, at);
      if (blanks == null) return;
      at = blanks.end;
    } else {
      return;
    }
    final lower = word.toLowerCase();
    if (lower.endsWith('authorization')) return _authorization(at, quotes);
    // The other pairs of a Cookie header, only in a text of its own.
    final header =
        lower.endsWith('cookie') &&
        match.start > 0 &&
        quotes.openAt(match.start) == match.start - 1;
    _value(at, quotes);
    if (!header) return;
    int after(int at) => _run.matchAsPrefix(text, at)?.end ?? at;
    var part = _cookiePart.matchAsPrefix(text, after(at));
    while (part != null) {
      _value(part.end, quotes);
      part = _cookiePart.matchAsPrefix(text, after(part.end));
    }
  }

  /// Whether the shell word that reaches [at] already assigns something, so
  /// what follows a blank may be a command.
  bool _assigns(int at, bool named) {
    for (var i = at - (named ? 2 : 1); i >= 0 && at - i < 400; i--) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x20 || unit == 0x09 || unit == 0x0A) return false;
      // What was replaced before may have held the `=`.
      if (unit == 0x3D || text.startsWith(credentialRedaction, i)) return true;
    }
    return false;
  }

  void _authorization(int at, _Quotes quotes) {
    final quote = _nameEnd.matchAsPrefix(text, at);
    final scheme = _scheme.matchAsPrefix(text, quote?.end ?? at);
    if (scheme == null) return _value(at, quotes);
    if (scheme[1] == null) {
      _hideRun(scheme.end);
      return;
    }
    var part = _digestPart.matchAsPrefix(text, scheme.end);
    while (part != null) {
      final pair = part[0]!;
      final start = part.start + pair.indexOf(part[1]!, pair.indexOf('=') + 1);
      _hide(start, start + part[1]!.length);
      part = _digestPart.matchAsPrefix(text, part.end);
    }
  }

  void _password(Match match, _Quotes quotes) {
    final user = match[0]!;
    if (match[1] case final quote?) {
      final open = match.start + user.indexOf(quote);
      if (quotes.kind(open, quote) == _Quote.opens) {
        _hideQuoted(open, quote, match.end, quotes);
        return;
      }
    }
    final run = _run.matchAsPrefix(text, match.end);
    // `-u 1000:1000` names a user and a group.
    if (run == null ||
        run[0]!.startsWith('/') ||
        _digits.hasMatch(run[0]!) && _numbered.hasMatch(user)) {
      return;
    }
    _hideRun(match.end);
  }

  void _value(int at, _Quotes quotes) {
    var open = at;
    if (text.startsWith(r'$', at)) open++;
    final quote = _nameEnd.matchAsPrefix(text, open);
    if (quote == null) return _hideRun(at);
    final mark = quote[0]!;
    final kind = mark.length > 1 ? _Quote.unsure : quotes.kind(open, mark);
    if (kind == _Quote.opens && _hideQuoted(open, mark, quote.end, quotes)) {
      return;
    }
    // What touches the label is still its own word, whatever the quote does.
    final run = _run.matchAsPrefix(text, quote.end);
    if (run == null) return;
    if (kind == _Quote.closes && !text.startsWith(mark, run.end)) return;
    _hideRun(quote.end);
  }

  /// Hides the text quoted at [open] from [from], and says whether it closes on
  /// its line.
  bool _hideQuoted(int open, String mark, int from, _Quotes quotes) {
    final double = mark == '"';
    var close = from;
    for (; close < text.length; close++) {
      final char = text[close];
      if (char == '\n') return false;
      if (char == mark) break;
      if (double && char == r'\') close++;
    }
    if (close >= text.length) return false;
    final around = quotes.around(open);
    if (around != null && text.substring(from, close).contains(text[around])) {
      return false;
    }
    final data = (double ? _doubleData : _singleData).matchAsPrefix(
      text.substring(from, close),
    );
    if (data != null) _hide(from, from + data.end);
    return true;
  }

  void _hideRun(int at) {
    final run = _run.matchAsPrefix(text, at);
    // `token = read(…)` is a call.
    if (run == null || text.startsWith('(', run.end)) return;
    // `--token --force`: after a blank it is the next flag.
    final flag = run[0]!.startsWith('-') && at > 0;
    if (flag && ' \t'.contains(text[at - 1])) return;
    var end = run.end;
    final before = text.substring(max(0, at - 200), at).split('\n').last;
    for (final sed in _replacement.allMatches(before)) {
      final part = text.indexOf(sed[1]!, at);
      if (part >= 0 && part < end) end = part;
    }
    if (end > at) _hide(at, end);
  }

  void _hide(int start, int end) {
    final value = text.substring(start, end);
    if (value.startsWith(credentialRedaction) ||
        _plain.hasMatch(value) ||
        _path.hasMatch(value)) {
      return;
    }
    _spans.add((start, end));
  }
}

bool _isBasic(String value) {
  try {
    return latin1
        .decode(base64.decode(base64.normalize(value)))
        .contains(RegExp(r'^[\x20-\x7E]+:[\x20-\x7E]*$'));
  } on FormatException {
    return false;
  }
}

/// Reads the shell quotes of a text from its start, and from the start of each
/// line. A quote opens a value only when both agree: a stray apostrophe or a
/// comment can turn one of them around. Positions must not go back.
final class _Quotes {
  _Quotes(this.text) : _whole = _Scan(text, 0), _line = _Scan(text, 0);

  final String text;
  final _Scan _whole;
  _Scan _line;
  int _seen = 0;

  void _to(int at) {
    for (var i = at - 1; i >= _seen; i--) {
      if (text.codeUnitAt(i) != 0x0A) continue;
      _line = _Scan(text, i + 1);
      break;
    }
    if (at > _seen) _seen = at;
    _whole.to(at);
    _line.to(at);
  }

  /// Where the quoted text around [at] opens, when that is certain.
  int? openAt(int at) {
    _to(at);
    return _whole.sure && _line.sure && _whole.open == _line.open
        ? _whole.open
        : null;
  }

  /// Where the whole text places the quotes around [at].
  int? around(int at) {
    _to(at);
    return _whole.open;
  }

  /// What the quote [mark] at [at] does.
  _Quote kind(int at, String mark) {
    _to(at);
    final kind = _kindIn(_whole, at, mark);
    return kind == _kindIn(_line, at, mark) ? kind : _Quote.unsure;
  }

  _Quote _kindIn(_Scan scan, int at, String mark, {bool nested = false}) {
    final open = scan.open;
    if (!scan.sure) return _Quote.unsure;
    if (open == null) return _Quote.opens;
    if (text[open] == mark) return _Quote.closes;
    // A text inside the other kind of quote has quotes of its own.
    if (nested || at - open > 20000) return _Quote.unsure;
    return _kindIn(_Scan(text, open + 1)..to(at), at, mark, nested: true);
  }
}

final class _Scan {
  _Scan(this.text, this.at) : _start = at;

  final String text;
  final int _start;
  int at;
  int? open;

  /// False once something changes how quotes read: a here-document, or a
  /// substitution inside a quoted text.
  bool sure = true;
  bool _comment = false;

  static final _word = RegExp(r'[\s;|&()]');

  void to(int end) {
    while (at < end) {
      final char = text[at];
      final quote = open == null ? null : text[open!];
      if (_comment) {
        _comment = char != '\n';
      } else if (quote == null) {
        if (char == r'\') {
          at++;
        } else if (char == '"' || char == "'") {
          open = at;
        } else if (char == '<' && text.startsWith('<<', at)) {
          sure = false;
        } else if (char == '#' &&
            (at == _start || _word.hasMatch(text[at - 1]))) {
          _comment = true;
        }
      } else if (char == quote) {
        open = null;
      } else if (quote == '"') {
        if (char == r'\') {
          at++;
        } else if (char == '`' || char == r'$' && text.startsWith(r'$(', at)) {
          sure = false;
        }
      } else if (char == r'\' && open! > 0 && text[open! - 1] == r'$') {
        at++;
      }
      at++;
    }
  }
}
