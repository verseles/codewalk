import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_navigation_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/modal_primary_action_shortcuts.dart';
import '../pairing/pairing_controller.dart';
import 'endpoint_status_view.dart';
import 'harness_install_dialog.dart';
import 'hosts_controller.dart';
import 'ssh_access_fields.dart';

/// Asks the `/pair` route to open on the link instead of this computer.
const addServerByLink = 'link';

/// Opens the one add-server screen (#506), the `/pair` page on every width.
/// [prepare] sets up pairing for an existing server (Pair again, Renew);
/// without it a new server is added, with a link first when [byLink].
Future<void> showAddServer(
  BuildContext context, {
  bool byLink = false,
  void Function(PairingController pairing)? prepare,
}) async {
  final pairing = context.read<PairingController>();
  if (prepare == null) {
    pairing.empty();
  } else {
    prepare(pairing);
  }
  await context.push('/pair', extra: byLink ? addServerByLink : null);
}

/// The harness, then a pairing link or QR, or a manual URL and password
/// (#504, #506). Opens on this computer where a harness runs on it (#763),
/// else on the pairing link, as it does for a link that arrives; a server
/// already saved (Pair again, Renew) only pairs. It never shows the server version.
class AddServerPanel extends StatefulWidget {
  const AddServerPanel({
    super.key,
    required this.onDone,
    this.linkRevision,
    this.byLink = false,
  });

  /// Opens on the pairing link where this computer would come first.
  final bool byLink;

  /// Called once the server is saved while this screen is current.
  final VoidCallback onDone;

  /// Changes when a pairing link arrives for this screen, which then drops
  /// any manual attempt and shows the link mode again.
  final int? linkRevision;

  @override
  State<AddServerPanel> createState() => _AddServerPanelState();
}

class _AddServerPanelState extends State<AddServerPanel> {
  final _form = GlobalKey<FormState>();
  final _harnessField = GlobalKey<FormFieldState<String>>();
  final _link = TextEditingController();
  final _label = TextEditingController();
  final _url = TextEditingController();
  final _secret = TextEditingController();
  final _ssh = SshAccessInput();
  HostsController? _hosts;
  PairingController? _pairing;
  AppNavigationController? _navigation;
  int? _ownedRevision;
  String? _kind;
  HarnessConnectMethod? _method;
  EndpointAssessment? _failure;
  // The server's Retry-After for the checked input; it outlives a failed save.
  EndpointAssessment? _fence;
  // Only a check this screen has in flight is cancelled when it is dropped.
  bool _ownsProbe = false;
  // The generation of this screen's last completed check, whose save
  // authorization (and password) the hosts controller holds until then.
  int? _checkedGeneration;
  bool _setupChecked = false;
  // Each manual attempt; a link or leaving the screen drops older ones.
  int _attempt = 0;
  // The pairing link revision when the current attempt started.
  int? _attemptRevision;
  bool _saving = false;
  bool _saveFailed = false;
  bool _labelInvalid = false;
  // Saved while another screen covered this one; close once it is back.
  bool _pendingDone = false;
  Timer? _retryTimer;
  Set<String> _installed = const {};
  int _detection = 0;
  bool _hadCandidate = false;

  @override
  void initState() {
    super.initState();
    unawaited(_detect());
  }

  /// Marks the harnesses found on this computer. A hint that nothing waits for.
  Future<void> _detect() async {
    final attempt = ++_detection;
    final found = await context.read<HostsController>().localHarnesses?.call();
    if (mounted && attempt == _detection && found != null) {
      setState(() => _installed = found);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hosts = context.read<HostsController>();
    final pairing = context.read<PairingController>();
    if (!identical(_pairing, pairing)) {
      _pairing?.removeListener(_onPairingChanged);
      _pairing = pairing..addListener(_onPairingChanged);
    }
    _navigation = context.read<AppNavigationController?>();
    final hasCandidate = pairing.candidate != null;
    if (_ownedRevision == null &&
        (hasCandidate || widget.byLink) &&
        pairing.target == null) {
      // Opened by a link, or for one, not to choose a way.
      _showLink(_hosts!);
    }
    _hadCandidate = hasCandidate;
    _ownedRevision ??= _navigation?.pairingRevision;
  }

  void _onPairingChanged() {
    final pairing = _pairing;
    final hosts = _hosts;
    final hasCandidate = pairing?.candidate != null;
    final arrived = hasCandidate && !_hadCandidate;
    _hadCandidate = hasCandidate;
    if (!arrived || !mounted || hosts == null || pairing?.target != null) {
      return;
    }
    if (_method != HarnessConnectMethod.pairingLink ||
        !_methods(hosts).contains(HarnessConnectMethod.pairingLink)) {
      setState(() {
        _drop();
        _showLink(hosts);
        _pendingDone = false;
      });
    }
  }

  void _showLink(HostsController hosts) {
    final options = hosts.harnesses;
    if (options != null &&
        !_methods(hosts).contains(HarnessConnectMethod.pairingLink)) {
      final linkOption = options.options
          .where(
            (option) =>
                option.selectable &&
                option.methods.contains(HarnessConnectMethod.pairingLink),
          )
          .firstOrNull;
      if (linkOption != null) {
        _kind = linkOption.kind;
        _harnessField.currentState?.didChange(linkOption.kind);
      }
    }
    _method = HarnessConnectMethod.pairingLink;
  }

  @override
  void didUpdateWidget(AddServerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.linkRevision != oldWidget.linkRevision) {
      // This screen now owns the newer link, even mid-attempt.
      _ownedRevision = _navigation?.pairingRevision;
      _drop();
      if (_hosts case final hosts?) {
        _showLink(hosts);
      } else {
        _method = HarnessConnectMethod.pairingLink;
      }
      // A save that ended under another page no longer closes this one.
      _pendingDone = false;
    }
  }

  Set<HarnessConnectMethod> _methods(HostsController hosts) =>
      hosts.harnesses?.resolve(_kind)?.methods ??
      const {
        HarnessConnectMethod.pairingLink,
        HarnessConnectMethod.manualPassword,
      };

  HarnessConnectMethod _currentMethod(
    HostsController hosts,
    PairingController pairing,
  ) {
    if (pairing.target != null) return HarnessConnectMethod.pairingLink;
    final methods = _methods(hosts);
    final chosen = _method;
    if (chosen != null && methods.contains(chosen)) return chosen;
    if (methods.contains(HarnessConnectMethod.local)) {
      return HarnessConnectMethod.local;
    }
    return methods.contains(HarnessConnectMethod.pairingLink)
        ? HarnessConnectMethod.pairingLink
        : methods.first;
  }

  bool _retryFenced(EndpointAssessment? assessment) =>
      assessment?.retryDeferred == true ||
      (assessment?.retryAt?.isAfter(DateTime.now().toUtc()) ?? false);

  // Current among its own navigator's routes; a dialog over the whole app
  // does not stop this screen from closing under it.
  bool get _current => ModalRoute.isCurrentOf(context) ?? true;

  // False once this screen is popped and animating away.
  bool get _active => ModalRoute.of(context)?.isActive ?? true;

  // Drops any manual attempt: its check is cancelled and a late result can
  // neither save nor navigate.
  void _drop() {
    _attempt++;
    _retryTimer?.cancel();
    if (_ownsProbe) _hosts?.cancelProbe();
    _ownsProbe = false;
    if (_checkedGeneration case final generation?) {
      _hosts?.forgetVerification(generation);
    }
    _checkedGeneration = null;
    _setupChecked = false;
    _saving = false;
    _failure = null;
    _fence = null;
    _saveFailed = false;
    _ssh.identity = null;
  }

  void _invalidate() => setState(_drop);

  /// The saved servers whose SSH access a new one can use: each machine and
  /// sign-in once, but those this harness is already saved for.
  List<SavedSshAccess> _savedAccess(HostsController hosts) {
    final kind = _kind ?? hosts.harnesses?.defaultKind;
    final found = <String, SavedSshAccess>{};
    final taken = <String>{};
    for (final profile in hosts.profiles) {
      final credential = hosts.credentialFor(profile);
      if (credential?.kind != EndpointAuthKind.sshLogin) continue;
      final SshAccess access;
      try {
        access = SshAccess.decode(credential!.secret);
      } on FormatException {
        continue;
      }
      if (access.identity == null) continue;
      final key = '${profile.endpoint} ${credential.secret}';
      // One saved before the choice of harness has none named.
      if ((hosts.harnesses?.resolveProfile(profile)?.kind ??
              profile.harnessKind) ==
          kind) {
        taken.add(key);
      }
      found.putIfAbsent(
        key,
        () => SavedSshAccess(
          id: profile.id,
          name: profile.label,
          endpoint: profile.endpoint,
          access: access,
        ),
      );
    }
    return [
      for (final MapEntry(:key, :value) in found.entries)
        if (!taken.contains(key)) value,
    ];
  }

  bool get _overSsh =>
      _currentMethod(_hosts!, _pairing!) == HarnessConnectMethod.ssh;

  bool get _local =>
      _currentMethod(_hosts!, _pairing!) == HarnessConnectMethod.local;

  /// Nothing of a server over SSH is kept before its identity was confirmed.
  bool get _unconfirmed => _overSsh && !_ssh.confirmed;

  /// What the form holds now, as it is checked and saved. Only after it was
  /// validated.
  (Uri, EndpointCredential) get _typed => _local
      ? (
          EndpointProfile.localEndpoint,
          // Every saved server has a sign-in; here there is nothing to sign
          // in to, and nothing of this is ever sent.
          EndpointCredential(
            kind: EndpointAuthKind.password,
            secret: HostsController.localSecret,
          ),
        )
      : _overSsh
      ? (_ssh.endpoint, _ssh.credential)
      : (
          Uri.parse(_url.text.trim()),
          EndpointCredential(
            kind: EndpointAuthKind.password,
            secret: _secret.text,
          ),
        );

  // The revision this screen shows, not the live one: a link prepared before
  // the rebuild already supersedes an attempt started from the old form.
  int _startAttempt() {
    _attemptRevision = _ownedRevision;
    return ++_attempt;
  }

  // A link counts from the moment it is prepared, before this screen
  // rebuilds with it.
  bool _superseded(int attempt) =>
      attempt != _attempt || _navigation?.pairingRevision != _attemptRevision;

  static bool _validLabel(String text) =>
      text.trim().isEmpty ||
      (text.length <= 160 && !text.runes.any((c) => c < 32 || c == 127));

  Future<bool> _add(
    HostsController hosts,
    Uri endpoint,
    EndpointCredential credential,
    EndpointAssessment assessment, {
    bool acceptFailure = false,
  }) async {
    try {
      return await hosts.addCredential(
        endpoint,
        _label.text.trim().isEmpty && endpoint == EndpointProfile.localEndpoint
            ? hosts.harnessDisplayName(_kind)
            : _label.text,
        credential,
        assessment,
        harnessKind: _kind,
        acceptFailure: acceptFailure,
      );
    } on Object {
      return false;
    }
  }

  Future<void> _saveManual(
    HostsController hosts, {
    bool checkSetup = false,
  }) async {
    if (_saving || !_form.currentState!.validate()) return;
    final attempt = _startAttempt();
    if (_superseded(attempt)) return;
    final (endpoint, credential) = _typed;
    setState(() {
      _saving = true;
      _failure = null;
      _saveFailed = false;
      _checkedGeneration = null;
    });
    _ownsProbe = true;
    final kind = _kind ?? hosts.harnesses?.defaultKind;
    final result = checkSetup
        ? await hosts.probeLocalSetup(credential.secret, harnessKind: kind)
        : await hosts.probe(endpoint, credential.secret, harnessKind: kind);
    if (!mounted || attempt != _attempt) return;
    _ownsProbe = false;
    if (result != null) _checkedGeneration = hosts.checkGeneration;
    // The newer link's rebuild drops this attempt and settles its state.
    if (_superseded(attempt)) return;
    if (result == null || !_active) {
      // Superseded, or the screen is closing: nothing is saved or opened.
      setState(() => _saving = false);
      return;
    }
    if (result.canUse && !checkSetup) {
      _finish(attempt, await _add(hosts, endpoint, credential, result));
      return;
    }
    setState(() {
      _saving = false;
      _failure = result;
      _fence = _retryFenced(result) ? result : null;
      _setupChecked = checkSetup;
    });
    if (checkSetup) unawaited(_detect());
    final retryAt = result.retryAt;
    if (retryAt != null) {
      _retryTimer?.cancel();
      final delay = retryAt.difference(DateTime.now().toUtc());
      if (!delay.isNegative) {
        _retryTimer = Timer(delay, () {
          if (mounted) setState(() {});
        });
      }
    }
    if (!checkSetup && result.status == EndpointStatus.legacyServer) {
      await _showLegacyHelp();
    }
  }

  /// The installation asks for its own consent. Afterwards the form only looks
  /// for the harness; saving stays with the user.
  Future<void> _install(
    HostsController hosts,
    HarnessInstaller installer,
    HarnessOption option,
  ) async {
    final attempt = _attempt;
    final installed = await showHarnessInstall(
      context,
      installer: installer,
      option: option,
    );
    if (!installed || !mounted || attempt != _attempt) return;
    await _saveManual(hosts, checkSetup: true);
  }

  Future<void> _showLegacyHelp() => Navigator.of(
    context,
    rootNavigator: true,
  ).push<void>(MaterialPageRoute(builder: (_) => const LegacyEndpointPage()));

  Future<void> _saveAnyway(HostsController hosts) async {
    final failure = _failure;
    if (_saving || failure == null || !_form.currentState!.validate()) return;
    final attempt = _startAttempt();
    if (_superseded(attempt)) return;
    setState(() => _saving = true);
    final (endpoint, credential) = _typed;
    _finish(
      attempt,
      await _add(hosts, endpoint, credential, failure, acceptFailure: true),
    );
  }

  Future<void> _savePairing(PairingController pairing) async {
    if (!_validLabel(_label.text)) {
      setState(() => _labelInvalid = true);
      return;
    }
    setState(() => _labelInvalid = false);
    final saved = await pairing.save(_label.text, harnessKind: _kind);
    if (saved) _complete();
  }

  void _finish(int attempt, bool saved) {
    if (!mounted) return;
    // A newer link took over this screen and its own attempt owns the state.
    if (_superseded(attempt)) return;
    if (saved) {
      _complete();
      return;
    }
    setState(() {
      _saving = false;
      _saveFailed = true;
      _failure = null;
    });
  }

  // Navigates only while this screen is its navigator's current route; a
  // save that ends under another page closes this one when it is back.
  void _complete() {
    if (!mounted || !_active) return;
    if (_current) {
      widget.onDone();
      return;
    }
    setState(() {
      _saving = false;
      _pendingDone = true;
    });
  }

  @override
  void dispose() {
    _attempt++;
    _retryTimer?.cancel();
    if (_ownsProbe) _hosts?.cancelProbe();
    if (_checkedGeneration case final generation?) {
      _hosts?.forgetVerification(generation);
    }
    // A newer pairing link owns the controller now; leave it to its page.
    _pairing?.removeListener(_onPairingChanged);
    if (_navigation?.pairingRevision == _ownedRevision) _pairing?.close();
    _secret.clear();
    _ssh.dispose();
    for (final controller in [_link, _label, _url, _secret]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final hosts = context.watch<HostsController>();
    final pairing = context.watch<PairingController>();
    final options = hosts.harnesses;
    final repairing = pairing.target != null;
    final methods = _methods(hosts);
    final method = _currentMethod(hosts, pairing);
    final locked = _saving || pairing.busy;
    if (_pendingDone && _current) {
      _pendingDone = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onDone();
      });
    }
    return PopScope(
      canPop: !locked,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!repairing && options != null) ...[
            KeyedSubtree(
              key: const ValueKey('add-harness'),
              child: DropdownButtonFormField<String>(
                key: _harnessField,
                isExpanded: true,
                initialValue: _kind ?? options.defaultKind,
                decoration: InputDecoration(labelText: l.serversHarness),
                items: [
                  for (final option in options.options)
                    DropdownMenuItem(
                      value: option.kind,
                      enabled: option.selectable,
                      child: Text(switch (option.availability) {
                        HarnessAvailability.available =>
                          option.methods.contains(HarnessConnectMethod.local) &&
                                  _installed.contains(option.kind)
                              ? '${option.displayName} · ${l.hostsLocalInstalled}'
                              : option.displayName,
                        HarnessAvailability.comingSoon =>
                          '${option.displayName} · ${l.serversComingSoon}',
                        HarnessAvailability.notInBrowser =>
                          '${option.displayName} · ${l.serversNotInBrowser}',
                      }, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: locked
                    ? null
                    : (kind) => setState(() {
                        _kind = kind;
                        _drop();
                      }),
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (!repairing && methods.length > 1) ...[
            SegmentedButton<HarnessConnectMethod>(
              key: const ValueKey('add-method'),
              showSelectedIcon: false,
              segments: [
                if (methods.contains(HarnessConnectMethod.local))
                  ButtonSegment(
                    value: HarnessConnectMethod.local,
                    icon: const Icon(Symbols.computer),
                    label: Text(
                      l.hostsThisComputer,
                      key: const ValueKey('add-method-local'),
                    ),
                  ),
                if (methods.contains(HarnessConnectMethod.pairingLink))
                  ButtonSegment(
                    value: HarnessConnectMethod.pairingLink,
                    icon: const Icon(Symbols.qr_code),
                    label: Text(
                      l.pairingLink,
                      key: const ValueKey('add-method-link'),
                    ),
                  ),
                if (methods.contains(HarnessConnectMethod.manualPassword))
                  ButtonSegment(
                    value: HarnessConnectMethod.manualPassword,
                    icon: const Icon(Symbols.edit),
                    label: Text(
                      l.serversMethodManual,
                      key: const ValueKey('add-method-manual'),
                    ),
                  ),
                if (methods.contains(HarnessConnectMethod.ssh))
                  const ButtonSegment(
                    value: HarnessConnectMethod.ssh,
                    icon: Icon(Symbols.terminal),
                    label: Text('SSH', key: ValueKey('add-method-ssh')),
                  ),
              ],
              selected: {method},
              onSelectionChanged: locked
                  ? null
                  : (selection) => setState(() {
                      _method = selection.single;
                      // What was found of one way says nothing of another.
                      if (methods.contains(HarnessConnectMethod.local)) _drop();
                    }),
            ),
            if (methods.contains(HarnessConnectMethod.local)) ...[
              const SizedBox(height: 8),
              Text(
                method == HarnessConnectMethod.local
                    ? l.hostsMethodLocalHint
                    : l.hostsMethodRemoteHint,
                key: const ValueKey('add-method-hint'),
              ),
            ],
            const SizedBox(height: 16),
          ],
          if (method == HarnessConnectMethod.pairingLink)
            _linkForm(context, pairing, hosts)
          else
            _manualForm(context, hosts),
        ],
      ),
    );
  }

  Widget _linkForm(
    BuildContext context,
    PairingController pairing,
    HostsController hosts,
  ) {
    final l = context.v2L10n;
    final candidate = pairing.candidate;
    final profile = pairing.target;
    final option = profile == null
        ? hosts.harnesses?.resolve(_kind)
        : hosts.harnesses?.resolveProfile(profile);
    final addresses = profile == null
        ? candidate?.endpoints ?? const <Uri>[]
        : [profile.endpoint];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Until a link was read: then the address to confirm matters.
        if (option?.pairingCommand case final command?
            when candidate == null) ...[
          _commandHint(context, command),
          const SizedBox(height: 8),
        ],
        TextField(
          controller: _link,
          key: const ValueKey('pairing-link'),
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(labelText: l.pairingLink),
          onChanged: (value) => pairing.input(value, profile: profile),
        ),
        if (profile == null)
          TextField(
            controller: _label,
            key: const ValueKey('pairing-label'),
            maxLength: 160,
            decoration: InputDecoration(
              labelText: l.onboardingLabel,
              errorText: _labelInvalid ? l.hostsEditInvalidLabel : null,
            ),
            onChanged: (_) {
              if (_labelInvalid) setState(() => _labelInvalid = false);
            },
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            if (pairing.qr.cameraAvailable)
              OutlinedButton.icon(
                onPressed: pairing.busy
                    ? null
                    : () => pairing.capture(camera: true),
                icon: const Icon(Symbols.qr_code_scanner),
                label: Text(l.pairingScanQr),
              ),
            OutlinedButton.icon(
              onPressed: pairing.busy
                  ? null
                  : () => pairing.capture(camera: false),
              icon: const Icon(Symbols.image),
              label: Text(l.pairingImageQr),
            ),
          ],
        ),
        if (addresses.isNotEmpty) ...[
          const SizedBox(height: 16),
          if (addresses.length > 1) ...[
            Text(l.pairingAddresses),
            const SizedBox(height: 4),
          ],
          SelectableText(addresses.join('\n')),
        ],
        if (pairing.busy) const AppIndeterminateBar(),
        if (pairing.captureError != null) Text(l.pairingCaptureError),
        if (pairing.storageError) Text(l.hostsProfileStorageError),
        if (pairing.receipt case final receipt?) ...[
          if (receipt.assessment case final assessment?)
            EndpointStatusView(
              assessment: assessment,
              showVersion: false,
              harnessName: profile == null
                  ? hosts.harnessDisplayName(
                      _kind ?? hosts.harnesses?.defaultKind,
                    )
                  : hosts.harnessDisplayNameOf(profile),
              option: option,
            ),
          if (receipt.credential?.expiresAt case final expiry?)
            Text('${l.pairingExpires}: ${expiry.toLocal()}'),
          // A browser refusal or a failed reach check already says why
          // above, and the link is still good.
          if (!receipt.canSave &&
              receipt.credential == null &&
              !(receipt.assessment != null &&
                  {
                    PairingStatus.unsupportedPlatform,
                    PairingStatus.unreachable,
                  }.contains(receipt.status)))
            Text(
              receipt.status == PairingStatus.uncertain
                  ? l.pairingUncertain
                  : l.pairingRejected,
            ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton(
              key: const ValueKey('confirm-pairing'),
              onPressed:
                  !pairing.busy &&
                      candidate != null &&
                      (pairing.receipt == null || pairing.codeUnspent)
                  ? pairing.confirm
                  : null,
              child: Text(l.pairingConfirm),
            ),
            if (pairing.receipt?.credential != null)
              FilledButton(
                key: const ValueKey('save-pairing'),
                onPressed: pairing.busy ? null : () => _savePairing(pairing),
                child: Text(l.commonSave),
              ),
          ],
        ),
      ],
    );
  }

  /// How to get a link: the sentence with [command] set apart as code.
  Widget _commandHint(BuildContext context, String command) {
    final text = context.v2L10n.pairingCommandHint(command);
    final start = text.indexOf(command);
    final theme = Theme.of(context).textTheme;
    return SelectableText.rich(
      key: const ValueKey('pairing-command'),
      TextSpan(
        children: [
          TextSpan(text: text.substring(0, start)),
          TextSpan(
            text: command,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(text: text.substring(start + command.length)),
        ],
      ),
      style: theme.bodyMedium,
    );
  }

  Widget _manualForm(BuildContext context, HostsController hosts) {
    final l = context.v2L10n;
    final overSsh = _overSsh;
    final local = _local;
    final kind = _kind ?? hosts.harnesses?.defaultKind;
    final option = hosts.harnesses?.resolve(kind);
    // While it is being saved, the one it became is not another.
    final taken = local && !_saving && hosts.localServer(kind) != null;
    final savedAccess = overSsh
        ? _savedAccess(hosts)
        : const <SavedSshAccess>[];
    // One removed or changed meanwhile, or taken by the harness chosen now, is
    // not used as it was: what was found with it goes too.
    if (_ssh.saved case final chosen? when overSsh && !_saving) {
      final now = savedAccess.where((s) => s.id == chosen.id).firstOrNull;
      if (now == null || !now.sameAs(chosen)) {
        _drop();
        _ssh.saved = now;
      }
    }
    final failure = _failure;
    final saveAnyway =
        failure != null &&
        HostsController.canSaveDespite(failure) &&
        !_setupChecked &&
        !_unconfirmed;
    final canRecheckSetup =
        local &&
        switch (failure?.status) {
          EndpointStatus.harnessMissing ||
          EndpointStatus.belowMinimum ||
          EndpointStatus.harnessSignedOut => true,
          _ => false,
        };
    final installer = hosts.installer;
    final canInstall =
        local &&
        installer != null &&
        option != null &&
        failure?.status == EndpointStatus.harnessMissing &&
        installer.installs(option.kind);
    final fenced = _retryFenced(_fence);
    // A failure, or the Retry-After that still holds Save after one.
    final shown = failure ?? (fenced ? _fence : null);
    return ModalPrimaryActionShortcuts(
      enabled: !_saving && !fenced && !taken,
      onPrimaryAction: () => _saveManual(hosts),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (taken)
              Text(
                l.hostsLocalAdded(hosts.harnessDisplayName(kind)),
                key: const ValueKey('local-added'),
              ),
            if (!overSsh && !local)
              TextFormField(
                key: const ValueKey('endpoint-url'),
                controller: _url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enabled: !_saving,
                decoration: InputDecoration(labelText: l.onboardingServerUrl),
                onChanged: (_) => _invalidate(),
                validator: (text) {
                  try {
                    EndpointProfile.validateLike(Uri.parse(text!.trim()));
                    return null;
                  } on Object {
                    return l.onboardingInvalidUrl;
                  }
                },
              ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('endpoint-label'),
              controller: _label,
              enabled: !_saving,
              maxLength: 160,
              decoration: InputDecoration(labelText: l.onboardingLabel),
              validator: (text) =>
                  _validLabel(text ?? '') ? null : l.hostsEditInvalidLabel,
            ),
            if (overSsh)
              SshAccessFields(
                input: _ssh,
                // Kept while it is being saved, when it leaves the choices.
                saved: [
                  if (_ssh.saved case final chosen?
                      when !savedAccess.any((s) => s.id == chosen.id))
                    chosen,
                  ...savedAccess,
                ],
                enabled: !_saving,
                onChanged: _invalidate,
              )
            else if (!local)
              TextFormField(
                key: const ValueKey('endpoint-secret'),
                controller: _secret,
                enabled: !_saving,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: l.onboardingPassword),
                onChanged: (_) => _invalidate(),
                validator: (text) {
                  if (text == null || text.isEmpty) {
                    return l.onboardingPasswordRequired;
                  }
                  if (text.length > 16384 ||
                      text.runes.any((c) => c < 32 || c == 127)) {
                    return l.hostsAuthRequired;
                  }
                  return null;
                },
              ),
            if (_saving)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: AppIndeterminateBar(),
              ),
            if (failure case EndpointAssessment(
              status: EndpointStatus.identityUnconfirmed,
              :final identity?,
            ))
              SshIdentityCard(
                identity: identity,
                onConfirm: _saving
                    ? null
                    : () {
                        _ssh.identity = identity.proof;
                        unawaited(_saveManual(hosts));
                      },
              )
            else if (shown != null) ...[
              if (_setupChecked && shown.canUse)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(l.hostsLocalSetupFound),
                )
              else
                EndpointStatusView(
                  assessment: shown,
                  showVersion: false,
                  harnessName: hosts.harnessDisplayName(kind),
                  option: option,
                  local: local,
                ),
              if (local && shown.status == EndpointStatus.legacyServer)
                TextButton(
                  key: const ValueKey('local-legacy-help'),
                  onPressed: _showLegacyHelp,
                  child: Text(l.hostsUpgradeRequired),
                ),
              // A server that asked to wait over a day is not checked
              // again automatically, so it gets no such promise.
              if (saveAnyway && !failure.retryDeferred)
                Text(l.hostsSaveAnywayHint),
            ],
            if (_saveFailed) Text(l.hostsProfileStorageError),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                // The question about the server has its own answer.
                if (failure?.status != EndpointStatus.identityUnconfirmed)
                  FilledButton(
                    key: const ValueKey('save-endpoint'),
                    onPressed: _saving || fenced || taken
                        ? null
                        : () => _saveManual(hosts),
                    child: Text(l.commonSave),
                  ),
                if (canInstall)
                  FilledButton.tonal(
                    key: const ValueKey('install-harness'),
                    onPressed: _saving || taken
                        ? null
                        : () => _install(hosts, installer, option),
                    child: Text(l.updatesInstall),
                  ),
                if (canRecheckSetup)
                  OutlinedButton(
                    key: const ValueKey('check-local-setup'),
                    onPressed: _saving || fenced || taken
                        ? null
                        : () => _saveManual(hosts, checkSetup: true),
                    child: Text(l.hostsCheckAgain),
                  ),
                if (saveAnyway)
                  OutlinedButton(
                    key: const ValueKey('save-endpoint-anyway'),
                    onPressed: _saving ? null : () => _saveAnyway(hosts),
                    child: Text(l.hostsSaveAnyway),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
