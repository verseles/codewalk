import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_prompt_index.dart';

/// Reads the prompts of one conversation and what surrounds them (#675).
final class OpenCodePromptIndexPort implements SessionPromptIndexPort {
  OpenCodePromptIndexPort._(this._reader, this._index);

  /// The port of [session] on the connection of [reader]; null once a jump on
  /// that connection could not be proven (ADR-079).
  static OpenCodePromptIndexPort? of(
    OpenCodeSessionReader reader,
    SessionRef session, {
    required String version,
  }) => _unproven[reader] ?? false
      ? null
      : OpenCodePromptIndexPort._(
          reader,
          OpenCodePromptIndex(reader, session, version: version),
        );

  static final _unproven = Expando<bool>();

  final OpenCodeSessionReader _reader;
  final OpenCodePromptIndex _index;

  Future<T> _read<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on OpenCodePromptIndexUnproven {
      _unproven[_reader] = true;
      throw const SessionLiveException(SessionLiveFailure.incompatibleResponse);
    } on OpenCodeSessionReadException catch (error) {
      throw SessionLiveException(switch (error.failure) {
        OpenCodeSessionReadFailure.notFound => SessionLiveFailure.notFound,
        OpenCodeSessionReadFailure.authenticationRequired =>
          SessionLiveFailure.authenticationRequired,
        OpenCodeSessionReadFailure.rateLimited =>
          SessionLiveFailure.rateLimited,
        OpenCodeSessionReadFailure.timeout => SessionLiveFailure.timeout,
        OpenCodeSessionReadFailure.connection => SessionLiveFailure.connection,
        OpenCodeSessionReadFailure.unavailable =>
          SessionLiveFailure.unavailable,
        OpenCodeSessionReadFailure.cancelled ||
        OpenCodeSessionReadFailure.closed => SessionLiveFailure.cancelled,
        _ => SessionLiveFailure.incompatibleResponse,
      });
    }
  }

  @override
  Future<SessionPromptPage> prompts({Object? from}) => _read(() async {
    final page = await _index.prompts(from: from as String?);
    return (
      prompts: [
        for (final (:prompt, :at) in page.prompts) (prompt: prompt, at: at),
      ],
      next: page.next,
    );
  });

  @override
  Future<List<SessionStretch>> around(SessionListedPrompt prompt) =>
      _read(() async {
        final stretches = await _index.around((
          prompt: prompt.prompt,
          at: prompt.at as OpenCodePromptPlace,
        ));
        return [for (final stretch in stretches) _stretch(stretch)];
      });

  @override
  Future<SessionStretch> more(Object from, {required bool older}) => _read(
    () async => _stretch(await _index.more(from as String, older: older)),
  );

  static SessionStretch _stretch(OpenCodeHistoryStretch stretch) =>
      (items: stretch.items, older: stretch.older, newer: stretch.newer);
}
