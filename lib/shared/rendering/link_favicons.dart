import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'markdown_image_loader.dart';
import 'markdown_link_opener.dart';
import 'render_basic_html.dart';

/// Custom inline element placed at the start of an external link for its icon (#748).
const linkFaviconTag = 'cwLinkFavicon';

/// Upper bound on downloaded favicon payload bytes (64 KiB).
const maxLinkFaviconBytes = 64 * 1024;

/// Upper bound on decoded favicon pixel area (512×512).
const maxLinkFaviconPixels = 512 * 512;

final _dnsHost = RegExp(
  r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$',
);
final _numericLabel = RegExp(r'^(?:\d+|0x[0-9a-f]+)$');
const _privateSuffixes = [
  '.local',
  '.localhost',
  '.internal',
  '.home.arpa',
  '.lan',
  '.ts.net',
];

/// Returns the normalized public host name for an external `http`/`https` link
/// eligible for a favicon lookup, or `null` for non-HTTP links, credentials,
/// explicit ports, IP literals, single-label names, or local/private suffixes.
String? linkFaviconHost(String href) {
  final uri = parseExternalMarkdownLink(href);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
  // Dart's Uri strips default ports (:80/:443), so inspect the raw authority.
  final trimmed = href.trim();
  final raw = trimmed.startsWith('//')
      ? 'https:$trimmed'
      : trimmed.toLowerCase().startsWith('www.')
      ? 'https://$trimmed'
      : trimmed;
  final schemeEnd = raw.indexOf('://');
  if (schemeEnd >= 0) {
    final rest = raw.substring(schemeEnd + 3);
    final end = rest.indexOf(RegExp('[/?#]'));
    final authority = end < 0 ? rest : rest.substring(0, end);
    if (authority.contains(':') || authority.contains('@')) return null;
  }
  final host = uri.host.trim().toLowerCase();
  if (host.isEmpty || host.length > 253 || host.contains(':')) return null;
  if (host == 'localhost' || _privateSuffixes.any(host.endsWith)) return null;
  if (!_dnsHost.hasMatch(host)) return null;
  final labels = host.split('.');
  // Reject IPv4 and numeric/hex shorthand forms (e.g. 127.1, 0x7f.0.0.1).
  if (labels.every(_numericLabel.hasMatch)) return null;
  return host;
}

/// Builds the Google favicon endpoint URL carrying only `https://<host>`.
Uri linkFaviconUri(String host) => Uri.https('t2.gstatic.com', '/faviconV2', {
  'client': 'SOCIAL',
  'type': 'FAVICON',
  'fallback_opts': 'TYPE,SIZE,URL',
  'url': 'https://$host',
  'size': '32',
});

/// Bounded in-memory cache, failure TTL tracker, in-flight deduplicator, and
/// concurrency limiter for external link favicons (#748).
final class LinkFavicons {
  LinkFavicons({
    required this.fetcher,
    this.maxEntries = 200,
    this.maxFailed = 200,
    this.maxConcurrent = 4,
    this.failureTtl = const Duration(minutes: 30),
    this.delay = const Duration(milliseconds: 400),
    DateTime Function()? clock,
  }) : assert(maxEntries > 0 && maxFailed > 0 && maxConcurrent > 0),
       _clock = clock ?? DateTime.now;

  final ExternalImageFetcher fetcher;
  final int maxEntries;
  final int maxFailed;
  final int maxConcurrent;
  final Duration failureTtl;

  /// Wait before requesting a host so streaming text avoids partial host names.
  final Duration delay;
  final DateTime Function() _clock;

  final _entries = <String, Uint8List>{};
  final _failed = <String, DateTime>{};
  final _inFlight = <String, Completer<Uint8List?>>{};
  final _activeReads = <String, MarkdownImageRead<Uint8List>>{};
  final _queue = Queue<String>();
  int _active = 0;
  bool _disposed = false;

  /// Cancels active favicon reads and clears cached state and queued lookups.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _queue.clear();
    _entries.clear();
    _failed.clear();
    for (final read in _activeReads.values.toList()) {
      read.cancel();
    }
    _activeReads.clear();
    for (final completer in _inFlight.values.toList()) {
      if (!completer.isCompleted) completer.complete(null);
    }
    _inFlight.clear();
  }

  /// Cached PNG/raster bytes for [host], updating LRU recency when present.
  Uint8List? cached(String host) {
    if (_disposed) return null;
    final bytes = _entries.remove(host);
    if (bytes == null) return null;
    _entries[host] = bytes;
    return bytes;
  }

  /// Whether [host] recently failed and is still inside [failureTtl].
  bool isFailed(String host) {
    if (_disposed) return true;
    final at = _failed[host];
    if (at == null) return false;
    if (_clock().difference(at) >= failureTtl) {
      _failed.remove(host);
      return false;
    }
    return true;
  }

  /// Loads validated favicon bytes for [host], returning `null` on failure.
  Future<Uint8List?> load(String host) {
    if (_disposed) return Future.value(null);
    final hit = cached(host);
    if (hit != null) return Future.value(hit);
    if (isFailed(host)) return Future.value(null);
    final pending = _inFlight[host];
    if (pending != null) return pending.future;
    final completer = Completer<Uint8List?>();
    _inFlight[host] = completer;
    _queue.add(host);
    _pump();
    return completer.future;
  }

  void _pump() {
    while (!_disposed && _active < maxConcurrent && _queue.isNotEmpty) {
      final host = _queue.removeFirst();
      _active++;
      unawaited(_run(host));
    }
  }

  Future<void> _run(String host) async {
    Uint8List? result;
    try {
      final read = fetcher.fetch(
        linkFaviconUri(host),
        maxBytes: maxLinkFaviconBytes,
      );
      _activeReads[host] = read;
      final bytes = await read.result;
      if (_disposed) return;
      final validated = validateMarkdownImageBytes(
        bytes,
        maxBytes: maxLinkFaviconBytes,
        maxPixels: maxLinkFaviconPixels,
      );
      result = validated.bytes;
      _failed.remove(host);
      _entries.remove(host);
      while (_entries.length >= maxEntries) {
        _entries.remove(_entries.keys.first);
      }
      _entries[host] = result;
    } on Object {
      if (_disposed) return;
      _failed.remove(host);
      while (_failed.length >= maxFailed) {
        _failed.remove(_failed.keys.first);
      }
      _failed[host] = _clock();
    } finally {
      _activeReads.remove(host);
      _active--;
      final completer = _inFlight.remove(host);
      if (completer != null && !completer.isCompleted) {
        completer.complete(result);
      }
      _pump();
    }
  }
}

/// Inserts a [linkFaviconTag] child at the start of eligible external links
/// without replacing the `a` element itself, keeping `flutter_markdown_plus`
/// link recognizers intact.
class LinkFaviconPaddingBuilder extends MarkdownPaddingBuilder {
  LinkFaviconPaddingBuilder({this.basicHtml = false});

  final bool basicHtml;
  static final _html = BasicHtmlLinkPaddingBuilder();

  @override
  void visitElementBefore(md.Element element) {
    if (basicHtml) _html.visitElementBefore(element);
    final children = element.children;
    if (children == null || children.isEmpty) return;
    final first = children.first;
    if (first is md.Element && first.tag == linkFaviconTag) return;
    if (!_hasNonImageLabel(children)) return;
    final href = element.attributes['href'];
    if (href == null) return;
    final host = linkFaviconHost(href);
    if (host == null) return;
    children.insert(
      0,
      md.Element.empty(linkFaviconTag)
        // Keep `extractTextFromElement` from appending "null" to the link text.
        ..attributes['alt'] = ''
        ..attributes['host'] = host
        ..attributes['label'] = _plainText(children)
        ..attributes['href'] = href
        ..attributes['title'] = element.attributes['title'] ?? '',
    );
  }

  static String _plainText(List<md.Node> nodes) {
    final buffer = StringBuffer();
    for (final node in nodes) {
      if (node is md.Text) {
        buffer.write(node.text);
      } else if (node is md.Element && node.tag != 'img') {
        if (node.children case final children?) {
          buffer.write(_plainText(children));
        }
      }
    }
    return buffer.toString();
  }

  static bool _hasNonImageLabel(List<md.Node> nodes) {
    for (final node in nodes) {
      if (node is md.Text && node.text.trim().isNotEmpty) return true;
      if (node is md.Element && node.tag != 'img' && node.tag != 'br') {
        if (node.children case final children?) {
          if (_hasNonImageLabel(children)) return true;
        }
      }
    }
    return false;
  }
}

/// Builds the decorative favicon inline span inside an external link.
class LinkFaviconBuilder extends MarkdownElementBuilder {
  LinkFaviconBuilder({required this.favicons, this.onTap});

  final LinkFavicons favicons;
  final void Function(String text, String href, String title)? onTap;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final host = element.attributes['host'];
    if (host == null || host.isEmpty) return null;
    final label = element.attributes['label'] ?? host;
    final href = element.attributes['href'] ?? '';
    final title = element.attributes['title'] ?? '';
    final tap = onTap;
    final style = parentStyle?.merge(preferredStyle) ?? preferredStyle;
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SelectionContainer.disabled(
              child: ExcludeSemantics(
                child: _LinkFavicon(
                  favicons: favicons,
                  host: host,
                  size: style?.fontSize,
                  onTap: tap == null || href.isEmpty
                      ? null
                      : () => tap(label, href, title),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkFavicon extends StatefulWidget {
  const _LinkFavicon({
    required this.favicons,
    required this.host,
    this.size,
    this.onTap,
  });

  final LinkFavicons favicons;
  final String host;
  final double? size;
  final VoidCallback? onTap;

  @override
  State<_LinkFavicon> createState() => _LinkFaviconState();
}

class _LinkFaviconState extends State<_LinkFavicon> {
  Uint8List? _bytes;
  Timer? _timer;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_LinkFavicon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.host != widget.host ||
        !identical(oldWidget.favicons, widget.favicons)) {
      _sync();
    }
  }

  @override
  void dispose() {
    _gen++;
    _timer?.cancel();
    super.dispose();
  }

  void _sync() {
    final gen = ++_gen;
    _timer?.cancel();
    _timer = null;
    final hit = widget.favicons.cached(widget.host);
    if (hit != null) {
      _bytes = hit;
      return;
    }
    _bytes = null;
    if (widget.favicons.isFailed(widget.host)) return;
    _timer = Timer(widget.favicons.delay, () {
      _timer = null;
      unawaited(_load(gen, widget.host, widget.favicons));
    });
  }

  Future<void> _load(int gen, String host, LinkFavicons favicons) async {
    final bytes = await favicons.load(host);
    if (!mounted || gen != _gen || bytes == null) return;
    setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return const SizedBox.shrink();
    final fontSize =
        widget.size ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    final iconSize = fontSize.clamp(12.0, 20.0);
    final cachePx = (iconSize * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(16, 128);
    Widget icon = Padding(
      padding: EdgeInsetsDirectional.only(end: fontSize * 0.25),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Image(
          key: ValueKey('link-favicon-${widget.host}'),
          image: ResizeImage(
            MemoryImage(bytes),
            width: cachePx,
            height: cachePx,
            policy: ResizeImagePolicy.fit,
          ),
          width: iconSize,
          height: iconSize,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
    final onTap = widget.onTap;
    if (onTap != null) {
      icon = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: icon,
        ),
      );
    }
    return icon;
  }
}
