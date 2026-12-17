import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

/// What answers over SSH today is Codex (ADR-072).
EndpointProber? createSshProber() => CodexEndpointProber(clientVersion: '2');
