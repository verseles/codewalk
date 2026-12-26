import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/releases/play_build.dart';
import 'hosts_controller.dart';

String endpointStatusText(
  V2Localizations l,
  EndpointStatus status, {
  EndpointDetail? detail,
  String harnessName = unknownHarnessName,
}) => switch (status) {
  EndpointStatus.compatible => l.onboardingReady,
  EndpointStatus.belowMinimum => l.hostsUpgradeRequired,
  EndpointStatus.legacyServer => l.hostsLegacyExplanation,
  EndpointStatus.authenticationRequired => l.hostsAuthRequired,
  EndpointStatus.serviceStarting => l.onboardingStarting,
  EndpointStatus.serviceStopping => l.onboardingStopping,
  EndpointStatus.serviceFailed => l.onboardingFailed,
  EndpointStatus.serviceUnavailable => l.onboardingNotAvailable,
  EndpointStatus.unrecognized => l.onboardingCouldNotVerify,
  EndpointStatus.unreachable => l.hostsTransportHelp,
  EndpointStatus.cancelled => l.commonCancel,
  EndpointStatus.unsupportedPlatform => switch (detail) {
    EndpointDetail.unsupportedSystem => l.sshUnsupportedServer(harnessName),
    EndpointDetail.cannotKeepRunning => l.sshCannotDetach(harnessName),
    null => l.hostsBrowserNeedsHttps,
  },
  EndpointStatus.sshUnsupported => l.sshNotInBrowser,
  EndpointStatus.identityUnconfirmed => l.sshConfirmTitle,
  EndpointStatus.identityChanged => l.sshChanged,
  EndpointStatus.credentialUnusable => l.sshKeyUnusable,
  EndpointStatus.harnessMissing => l.sshHarnessMissing,
  EndpointStatus.harnessSignedOut => l.sshHarnessSignedOut(harnessName),
};

/// The origin a server must allow (CORS) for this page to reach it; null
/// outside a browser, where no such permission exists.
String? browserPageOrigin() => kIsWeb ? Uri.base.origin : null;

/// Null in the Google Play build, which may not send its user to an APK.
const String? legacyDownloadUrl = kPlayBuild
    ? null
    : 'https://github.com/verseles/codewalk/releases/tag/v1.265.1';

class EndpointStatusView extends StatelessWidget {
  const EndpointStatusView({
    super.key,
    required this.assessment,
    this.showVersion = true,
    this.pageOrigin = browserPageOrigin,
    this.harnessName = unknownHarnessName,
  });
  final EndpointAssessment assessment;

  /// The product name of the server's harness, shown in its messages.
  final String harnessName;

  /// Replaceable so tests can stand in for a browser page.
  final String? Function() pageOrigin;

  /// The add flow never shows the server version (#504).
  final bool showVersion;
  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final origin = assessment.status == EndpointStatus.unreachable
        ? pageOrigin()
        : null;
    // A chip shows one line, so the browser's sentences wrap as selectable
    // text: the CORS command is meant to be copied.
    final sentence = switch (assessment.status) {
      EndpointStatus.unsupportedPlatform
          when assessment.detail == EndpointDetail.unsupportedSystem =>
        l.sshUnsupportedServer(harnessName),
      EndpointStatus.unsupportedPlatform
          when assessment.detail == EndpointDetail.cannotKeepRunning =>
        l.sshCannotDetach(harnessName),
      EndpointStatus.unsupportedPlatform => l.hostsBrowserNeedsHttps,
      EndpointStatus.sshUnsupported => l.sshNotInBrowser,
      EndpointStatus.identityChanged => l.sshChanged,
      EndpointStatus.credentialUnusable => l.sshKeyUnusable,
      EndpointStatus.harnessMissing => l.sshHarnessMissing,
      EndpointStatus.harnessSignedOut => l.sshHarnessSignedOut(harnessName),
      EndpointStatus.unreachable when origin != null => l.hostsWebUnreachable(
        origin,
      ),
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sentence != null)
            SelectableText(sentence)
          else
            Chip(
              label: Text(
                '${endpointStatusText(l, assessment.status, detail: assessment.detail, harnessName: harnessName)}${!showVersion || assessment.version == null ? '' : ' · ${assessment.version}'}',
              ),
            ),
          if (assessment.status == EndpointStatus.belowMinimum)
            Text(l.hostsUpgradeInstructions),
          if (assessment.retryDeferred || assessment.retryAt != null) ...[
            Text(l.hostsRetryLater),
            if (assessment.retryAt != null)
              Text(assessment.retryAt!.toLocal().toString()),
          ],
        ],
      ),
    );
  }
}

class LegacyEndpointPage extends StatefulWidget {
  const LegacyEndpointPage({super.key, this.downloadUrl = legacyDownloadUrl});
  final String? downloadUrl;

  @override
  State<LegacyEndpointPage> createState() => _LegacyEndpointPageState();
}

class _LegacyEndpointPageState extends State<LegacyEndpointPage> {
  bool _instructions = false;
  Future<void> _download(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Object {
      // The selectable URL remains available when no external app opens it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    return Scaffold(
      appBar: AppBar(title: const Text('OpenCode 1')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                l.hostsLegacyExplanation,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => setState(() {
                  _instructions = !_instructions;
                }),
                child: Text(l.hostsUpgradeRequired),
              ),
              if (_instructions)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: SelectableText(l.hostsUpgradeInstructions),
                ),
              if (widget.downloadUrl case final url?) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const ValueKey('legacy-download'),
                  onPressed: () => _download(url),
                  child: Text(l.hostsLegacyDownload),
                ),
                SelectableText(url),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
