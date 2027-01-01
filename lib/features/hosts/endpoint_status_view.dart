import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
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
  bool local = false,
}) =>
    (local ? _localStatusText(l, status, detail, harnessName) : null) ??
    switch (status) {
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
        _ => l.hostsBrowserNeedsHttps,
      },
      EndpointStatus.sshUnsupported => l.sshNotInBrowser,
      EndpointStatus.identityUnconfirmed => l.sshConfirmTitle,
      EndpointStatus.identityChanged => l.sshChanged,
      EndpointStatus.credentialUnusable => l.sshKeyUnusable,
      EndpointStatus.harnessMissing => l.sshHarnessMissing,
      EndpointStatus.harnessSignedOut => l.sshHarnessSignedOut(harnessName),
    };

/// What differs on this computer, which has no address, network or remote
/// terminal to speak of.
String? _localStatusText(
  V2Localizations l,
  EndpointStatus status,
  EndpointDetail? detail,
  String harnessName,
) => switch (status) {
  EndpointStatus.harnessMissing => l.hostsLocalMissing(harnessName),
  EndpointStatus.harnessSignedOut => l.hostsLocalSignedOut(harnessName),
  EndpointStatus.unreachable ||
  EndpointStatus.unrecognized => l.hostsLocalNoAnswer(harnessName),
  EndpointStatus.serviceFailed => l.hostsLocalStartFailed(harnessName),
  EndpointStatus.serviceUnavailable => switch (detail) {
    EndpointDetail.notStarted => l.hostsLocalStopped(harnessName),
    EndpointDetail.serviceDisabled => l.hostsLocalDisabled(harnessName),
    _ => l.hostsLocalNoAnswer(harnessName),
  },
  _ => null,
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
    this.option,
    this.local = false,
  });
  final EndpointAssessment assessment;

  /// The harness that was asked, for how to install or update it.
  final HarnessOption? option;

  /// Whether it runs on this computer.
  final bool local;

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
    final here = local
        ? _localStatusText(l, assessment.status, assessment.detail, harnessName)
        : null;
    final sentence =
        here ??
        switch (assessment.status) {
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
          EndpointStatus.unreachable when origin != null =>
            l.hostsWebUnreachable(origin),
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
          if (assessment.message case final message?) ...[
            const SizedBox(height: 8),
            SelectableText(
              message,
              key: const ValueKey('endpoint-message'),
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
          HarnessHelp(status: assessment.status, option: option, local: local),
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

/// Manual vendor guidance for a harness that needs installation, update or
/// sign-in. The commands are for the terminal of the computer that runs it.
class HarnessHelp extends StatelessWidget {
  const HarnessHelp({
    required this.status,
    required this.option,
    this.local = false,
    super.key,
  });
  final EndpointStatus? status;
  final HarnessOption? option;

  /// Whether it runs on this computer.
  final bool local;

  static Future<void> _openHelp(BuildContext context, String url) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Object {
      // Keep the link available to copy when the system cannot open it.
    }
    if (!context.mounted) return;
    final l = context.v2L10n;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.settingsGroupHelp),
        content: SelectableText(url, textDirection: TextDirection.ltr),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.chatClose),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final option = this.option;
    if (option == null) return const SizedBox.shrink();
    final (text, command) = switch (status) {
      EndpointStatus.harnessMissing => (
        l.hostsInstallHarness(option.displayName),
        (local ? option.localInstallCommand : null) ?? option.installCommand,
      ),
      EndpointStatus.belowMinimum => (
        switch (option.minimumVersion) {
          final version? => l.hostsUpdateHarness(option.displayName, version),
          null => null,
        },
        (local ? option.localUpdateCommand : null) ?? option.updateCommand,
      ),
      EndpointStatus.harnessSignedOut => (null, option.loginCommand),
      _ => (null, null),
    };
    final url = switch (status) {
      EndpointStatus.harnessMissing ||
      EndpointStatus.belowMinimum ||
      EndpointStatus.harnessSignedOut => option.setupHelpUrl,
      _ => null,
    };
    if (command == null && url == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text != null) Text(text),
          if (command != null)
            Row(
              children: [
                Flexible(
                  child: SelectableText(
                    command,
                    key: const ValueKey('harness-command'),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('harness-command-copy'),
                  tooltip: l.serversCopy,
                  icon: const Icon(Symbols.content_copy, size: 20),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: command)),
                ),
              ],
            ),
          if (url != null)
            TextButton(
              key: const ValueKey('harness-setup-help'),
              onPressed: () => _openHelp(context, url),
              child: Text(l.settingsGroupHelp),
            ),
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
