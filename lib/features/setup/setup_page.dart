import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_keyboard_shortcuts.dart';
import '../../app/workspace_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/shortcuts/shortcut_action.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/modal_primary_action_shortcuts.dart';
import '../../shared/widgets/route_covered.dart';
import '../hosts/add_server_panel.dart';
import '../hosts/endpoint_status_view.dart';
import '../hosts/harness_install_dialog.dart';
import '../hosts/hosts_controller.dart';
import '../hosts/saved_ssh_access.dart';
import '../hosts/ssh_access_fields.dart';
import '../sessions/sessions_controller.dart';
import '../sessions/workspace_draft_page.dart';
import 'agent_row.dart';
import 'agent_search.dart';
import 'setup_assistant_controller.dart';
import 'tour.dart';

enum _Step { where, how, ssh, found, ready }

/// The first-run assistant (#766): where the agents are, what was found there
/// and the first chat. Nothing is saved, installed or started without a tap,
/// and nothing typed outlives the page. Add server opens it too (#778).
class SetupPage extends StatefulWidget {
  const SetupPage({this.forServers = false, super.key});

  /// Opened from the server list, which it returns to with what was added: it
  /// introduces nothing, and is not the first run's to skip.
  final bool forServers;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  late final HostsController _hosts = context.read<HostsController>();
  late final SetupAssistantController? _setup = context
      .read<SetupAssistantController?>();
  late final AgentSearch _search = AgentSearch(_hosts)..addListener(_changed);
  final _ssh = SshAccessInput();
  final _form = GlobalKey<FormState>();
  final _title = FocusNode(skipTraversal: true);
  late final List<_Step> _steps;

  /// The agent being saved, which holds the page until it is done.
  String? _using;
  bool _saveFailed = false;

  /// Its connection check is under way, and only this page may cancel it.
  bool _checking = false;
  bool _starting = false;

  /// The agent whose help is open.
  String? _open;

  /// The server the first chat opens on.
  String? _profile;

  _Step get _step => _steps.last;
  bool get _held => _using != null || _starting;

  /// Another page came over this one, as Settings by its shortcut: what was
  /// under way neither saves nor moves the user.
  /// Coming back does not take it up again.
  bool get _stopped => _interrupted || routeCovered(context);
  bool _interrupted = false;

  List<HarnessOption> _by(Set<HarnessConnectMethod> methods) => [
    for (final option in _hosts.harnesses?.options ?? const <HarnessOption>[])
      if (option.selectable && option.methods.any(methods.contains)) option,
  ];

  List<HarnessOption> get _here => _by(const {HarnessConnectMethod.local});
  List<HarnessOption> get _overSsh => _by(const {HarnessConnectMethod.ssh});
  List<HarnessOption> get _byLink => _by(const {
    HarnessConnectMethod.pairingLink,
    HarnessConnectMethod.manualPassword,
  });

  @override
  void initState() {
    super.initState();
    // Where no agent runs beside the app there is nothing to choose first.
    _steps = [if (_here.isEmpty) _Step.how else _Step.where];
    // A pairing link saved the first server before the assistant showed.
    if (!widget.forServers &&
        (_setup?.pending ?? false) &&
        _hosts.profiles.isNotEmpty) {
      _profile = _hosts.profiles.last.id;
      _steps.add(_Step.ready);
    }
    _setup?.enter();
    _hosts.addListener(_followSaved);
    // A notice that came just before would cover it; one still unanswered
    // comes back to the workspace.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Told of each page that comes over this one.
    if (ModalRoute.isCurrentOf(context) == false && _held) _interrupt();
  }

  void _interrupt() {
    if (_interrupted) return;
    _interrupted = true;
    if (_checking) scheduleMicrotask(_hosts.cancelProbe);
  }

  /// A dialog over the whole app tells this page nothing, but it draws frames:
  /// each one is looked at while something is under way.
  void _watchCover() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_held || _interrupted) return;
    if (routeCovered(context)) return _interrupt();
    _watchCover();
  });

  @override
  void dispose() {
    _hosts.removeListener(_followSaved);
    if (_checking) _hosts.cancelProbe();
    _search
      ..removeListener(_changed)
      ..dispose();
    _ssh.dispose();
    _title.dispose();
    _setup?.leave();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      // The server let us in: what is there shows as it is found.
      if (_step == _Step.ssh &&
          _search.endpoint != null &&
          _search.refusal == null &&
          _search.options.any((o) => _search.found(o.kind) != null)) {
        _steps.add(_Step.found);
        _focusTitle();
      } else if (_step == _Step.found && _search.refusal != null) {
        // Looking again was refused, which is told where the access is typed.
        _steps.removeLast();
        _focusTitle();
      }
    });
  }

  /// The saved server whose access is used here was changed or removed, as in
  /// Settings over this page: what was found with it goes too.
  void _followSaved() {
    if (!mounted || _held) return;
    // While the list is read its sign-ins are missing, but not its servers.
    if (!_hosts.complete &&
        _hosts.profiles.any((saved) => saved.id == _ssh.saved?.id)) {
      return;
    }
    if (!_ssh.followSaved(savedSshAccess(_hosts)) || _search.local) return;
    if (_steps.remove(_Step.found)) _focusTitle();
    _open = null;
    _saveFailed = false;
    _search.clear();
  }

  void _focusTitle() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _title.requestFocus();
  });

  void _go(_Step step) {
    setState(() => _steps.add(step));
    _focusTitle();
  }

  void _back() {
    if (_held) return;
    if (_steps.length == 1) return _close();
    final left = _steps.removeLast();
    if (left == _Step.found || left == _Step.ssh) {
      _search.clear();
      _open = null;
      _saveFailed = false;
    }
    setState(() {});
    _focusTitle();
  }

  void _close() {
    // This page's own navigator: a dialog over the whole app stays open.
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go('/');
    }
  }

  void _skip() {
    _setup?.skip();
    _close();
  }

  /// Opens the whole form, and goes on once a server was saved there.
  Future<void> _addServer({bool byLink = false}) async {
    final before = {for (final profile in _hosts.profiles) profile.id};
    final saved = await showAddServer(context, byLink: byLink);
    if (!mounted) return;
    // The list also tells when it could not be read after the save.
    if (widget.forServers) return saved ? _close() : null;
    final added = _hosts.profiles
        .where((profile) => !before.contains(profile.id))
        .firstOrNull;
    if (added != null) _ready(added.id);
  }

  void _ready(String id) {
    if (widget.forServers) return _close();
    _profile = id;
    if (_step == _Step.ready) {
      setState(() {});
    } else {
      _go(_Step.ready);
    }
  }

  void _lookHere() {
    _go(_Step.found);
    unawaited(
      _search.start(
        EndpointProfile.localEndpoint,
        HostsController.localSecret,
        _here,
      ),
    );
  }

  void _lookOverSsh() {
    if (_search.searching || !(_form.currentState?.validate() ?? false)) return;
    unawaited(_search.start(_ssh.endpoint, _ssh.credential.secret, _overSsh));
  }

  void _lookAgain() => unawaited(
    _search.start(_search.endpoint!, _search.secret!, [
      for (final option in _search.local ? _here : _overSsh) option,
    ]),
  );

  /// The saved server that is [kind] on the computer looked at.
  EndpointProfile? _saved(String kind) => _search.local
      ? _hosts.localServer(kind)
      : _hosts.profiles
            .where(
              (profile) =>
                  profile.endpoint == _search.endpoint &&
                  _hosts.harnesses?.resolveProfile(profile)?.kind == kind &&
                  _hosts.credentialFor(profile)?.secret == _search.secret,
            )
            .firstOrNull;

  /// Checks the connection, which may start the agent's service, and saves it.
  Future<void> _use(HarnessOption option) async {
    if (_held || !_hosts.complete || _saved(option.kind) != null) return;
    final endpoint = _search.endpoint!;
    final secret = _search.secret!;
    final local = _search.local;
    setState(() {
      _interrupted = false;
      _using = option.kind;
      _saveFailed = false;
      _checking = true;
    });
    _watchCover();
    final found = await _hosts.probe(
      endpoint,
      secret,
      harnessKind: option.kind,
    );
    if (!mounted) return;
    _checking = false;
    final check = _hosts.checkGeneration;
    if (_stopped) {
      _hosts.forgetVerification(check);
      setState(() => _using = null);
      return _followSaved();
    }
    var saved = _saved(option.kind) != null;
    if (!saved && _hosts.complete && (found?.canUse ?? false)) {
      try {
        saved = await _hosts.addCredential(
          endpoint,
          local
              ? option.displayName
              : '${option.displayName} · ${endpoint.host}',
          EndpointCredential(
            kind: local ? EndpointAuthKind.password : EndpointAuthKind.sshLogin,
            secret: secret,
          ),
          found!,
          harnessKind: option.kind,
        );
      } on Object {
        // Told below, as any save that failed.
      }
      if (!mounted) return;
    } else {
      // Nothing is saved from this check, so its sign-in is not kept.
      _hosts.forgetVerification(check);
      if (!saved && found != null && !found.canUse) {
        _search.put(option.kind, found);
        _open = option.kind;
      }
    }
    setState(() {
      _using = null;
      _saveFailed = !saved && (found?.canUse ?? false);
      if (saved) _profile = _saved(option.kind)?.id ?? _profile;
    });
    _followSaved();
  }

  Future<void> _install(HarnessOption option) async {
    if (_held || _search.searching) return;
    final installed = await showHarnessInstall(
      context,
      installer: _hosts.installer!,
      option: option,
    );
    if (installed && mounted) await _search.again(option.kind);
  }

  Future<void> _setUp(HarnessOption option) async {
    if (_search.found(option.kind)?.status == EndpointStatus.legacyServer) {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(builder: (_) => const LegacyEndpointPage()),
      );
      return;
    }
    setState(() => _open = _open == option.kind ? null : option.kind);
  }

  /// Makes [id] the server of the workspace. Its first list may take long, or
  /// never come, and the first chat does not wait for it.
  Future<bool> _select(String id) async {
    final catalog = context.read<SessionsController?>();
    final workspace = context.read<WorkspaceController?>();
    if (catalog == null || workspace == null) return false;
    bool there() => catalog.selectedProfile?.id == id;
    var asking = false;
    ServerSwitchResult? answer;
    for (var i = 0; i < 300 && mounted && !_stopped && !there(); i++) {
      if (!asking) {
        // Something else is being chosen while it says busy.
        if (answer != null && answer != ServerSwitchResult.busy) break;
        asking = true;
        unawaited(
          workspace
              .selectServer(id)
              .onError((_, _) => ServerSwitchResult.unavailable)
              .then((result) {
                answer = result;
                asking = false;
              }),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return there();
  }

  Future<void> _start({bool tour = false}) async {
    final id = _profile;
    if (_held || id == null) return;
    setState(() {
      _interrupted = false;
      _starting = true;
    });
    _watchCover();
    final selected = await _select(id);
    if (!mounted) return;
    if (_stopped) {
      setState(() => _starting = false);
      return _followSaved();
    }
    _setup?.done();
    if (selected) {
      if (tour) context.read<TourController?>()?.request();
      openWorkspaceDraft(context);
    } else {
      // The home tells what keeps the server from opening, and the way out.
      context.go('/sessions');
    }
  }

  static String _names(List<HarnessOption> options) =>
      options.map((option) => option.displayName).join(', ');

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    context.watch<HostsController>();
    final pending =
        !widget.forServers &&
        (context.watch<SetupAssistantController?>()?.pending ?? false);
    final theme = Theme.of(context);
    final compact = context.windowSizeClass.isCompact;
    final (title, body, primary) = switch (_step) {
      _Step.where => (l.setupWhere, _where(context), _lookHere),
      _Step.how => (l.setupHow, _how(context), null),
      _Step.ssh => ('SSH', _sshAccess(context), _lookOverSsh),
      _Step.found => (l.setupFound, _found(context), null),
      _Step.ready => (l.setupReadyTitle, _done(context), _start),
    };
    final content = Column(
      key: ValueKey('setup-${_step.name}'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_steps.length == 1 && !widget.forServers) ...[
          Text(l.setupIntro, style: theme.textTheme.bodyLarge),
          const SizedBox(height: 16),
        ],
        Focus(
          focusNode: _title,
          child: Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.headlineSmall),
          ),
        ),
        const SizedBox(height: 16),
        ...body,
        const SizedBox(height: 16),
        const Divider(),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(
              key: const ValueKey('setup-advanced'),
              onPressed: _held ? null : _addServer,
              child: Text(l.setupAdvanced),
            ),
            if (pending && _step != _Step.ready)
              TextButton(
                key: const ValueKey('setup-skip'),
                onPressed: _held ? null : _skip,
                child: Text(l.setupSkip),
              ),
          ],
        ),
      ],
    );
    return KeyboardActionScope(
      handlers: {ShortcutAction.escape: _back},
      child: PopScope(
        canPop: _steps.length == 1 && !_held,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: Scaffold(
          appBar: AppBar(
            leading: BackButton(
              key: const ValueKey('setup-back'),
              onPressed: _held ? null : _back,
            ),
            title: Text(l.setupTitle),
          ),
          body: ModalPrimaryActionShortcuts(
            enabled: primary != null && !_held,
            onPrimaryAction: () => primary?.call(),
            child: SafeArea(
              child: Align(
                alignment: compact ? Alignment.topCenter : Alignment.center,
                child: SingleChildScrollView(
                  // Each step starts at its top.
                  key: ValueKey(_steps.length),
                  padding: EdgeInsets.all(compact ? 16 : 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: compact
                        ? content
                        : Card.outlined(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: content,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _where(BuildContext context) {
    final l = context.v2L10n;
    return [
      _Choice(
        key: const ValueKey('setup-local'),
        icon: Symbols.computer,
        title: l.hostsThisComputer,
        body: l.setupLocalBody,
        first: true,
        onTap: _lookHere,
      ),
      const SizedBox(height: 12),
      _Choice(
        key: const ValueKey('setup-remote'),
        icon: Symbols.dns,
        title: l.setupRemote,
        body: l.setupRemoteBody,
        onTap: () => _go(_Step.how),
      ),
    ];
  }

  List<Widget> _how(BuildContext context) {
    final l = context.v2L10n;
    return [
      if (_byLink.isNotEmpty)
        _Choice(
          key: const ValueKey('setup-link'),
          icon: Symbols.qr_code,
          title: l.setupLink,
          body: l.setupWorksWith(_names(_byLink)),
          first: true,
          onTap: () => _addServer(byLink: true),
        ),
      if (_overSsh.isNotEmpty) ...[
        const SizedBox(height: 12),
        _Choice(
          key: const ValueKey('setup-ssh'),
          icon: Symbols.terminal,
          title: 'SSH',
          body: l.setupWorksWith(_names(_overSsh)),
          onTap: () => _go(_Step.ssh),
        ),
      ],
      const SizedBox(height: 8),
      const _ConnectionHelp(),
    ];
  }

  List<Widget> _sshAccess(BuildContext context) {
    final l = context.v2L10n;
    final refusal = _search.refusal;
    final searching = _search.searching;
    return [
      Form(
        key: _form,
        child: SshAccessFields(
          input: _ssh,
          enabled: !searching,
          saved: savedSshAccess(_hosts),
          onChanged: () {
            _ssh.identity = null;
            _search.clear();
          },
        ),
      ),
      if (searching)
        const Padding(
          padding: EdgeInsets.only(top: 16),
          child: AppIndeterminateBar(),
        ),
      if (refusal case EndpointAssessment(
        status: EndpointStatus.identityUnconfirmed,
        :final identity?,
      ))
        SshIdentityCard(
          identity: identity,
          onConfirm: () {
            _ssh.identity = identity.proof;
            _lookOverSsh();
          },
        )
      else if (refusal != null)
        Semantics(
          liveRegion: true,
          child: EndpointStatusView(assessment: refusal, showVersion: false),
        ),
      const SizedBox(height: 16),
      if (searching)
        OutlinedButton(
          key: const ValueKey('setup-cancel'),
          onPressed: _search.clear,
          child: Text(l.commonCancel),
        )
      else if (refusal?.status != EndpointStatus.identityUnconfirmed)
        FilledButton(
          key: const ValueKey('setup-search'),
          onPressed: _lookOverSsh,
          child: Text(l.setupSearch),
        ),
      const SizedBox(height: 8),
      const _ConnectionHelp(),
    ];
  }

  List<Widget> _found(BuildContext context) {
    final l = context.v2L10n;
    final searching = _search.searching;
    final ready = _search.readyCount;
    final here = [
      for (final option in _search.options) ?_saved(option.kind)?.id,
    ];
    // The one just used, when it is one of these.
    final next = here.contains(_profile) ? _profile : here.firstOrNull;
    final unread = !_hosts.complete;
    final installer = _hosts.installer;
    return [
      Semantics(
        liveRegion: true,
        child: Text(
          searching
              ? l.setupSearching
              : ready == 0
              ? l.setupNoneReady
              : l.setupSomeReady(ready),
          key: const ValueKey('setup-summary'),
        ),
      ),
      if (searching)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: AppIndeterminateBar(),
        ),
      const SizedBox(height: 12),
      for (final option in _search.options)
        AgentRow(
          key: ValueKey('setup-agent-${option.kind}'),
          option: option,
          found: _search.found(option.kind),
          local: _search.local,
          added: _using != option.kind && _saved(option.kind) != null,
          using: _using == option.kind,
          open: _open == option.kind,
          onUse: _held || unread ? null : () => _use(option),
          onSetUp: _held ? null : () => _setUp(option),
          onAgain: _held || searching ? null : () => _search.again(option.kind),
          installs:
              _search.local && (installer?.installs(option.kind) ?? false),
          onInstall: _held || searching ? null : () => _install(option),
        ),
      // A save may be there although the list could not be read after it, so
      // the list is read again before another one.
      if (_saveFailed || unread) ...[
        if (!_hosts.loading) Text(l.hostsProfileStorageError),
        if (unread)
          TextButton(
            key: const ValueKey('setup-reload'),
            onPressed: _held || _hosts.loading
                ? null
                : () {
                    _saveFailed = false;
                    unawaited(_hosts.load());
                  },
            child: Text(l.chatRetry),
          ),
      ],
      const SizedBox(height: 12),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          if (next != null)
            FilledButton(
              key: const ValueKey('setup-continue'),
              onPressed: _held ? null : () => _ready(next),
              child: Text(l.setupContinue),
            ),
          if (searching)
            OutlinedButton(
              key: const ValueKey('setup-cancel'),
              onPressed: _search.cancel,
              child: Text(l.commonCancel),
            )
          else
            OutlinedButton(
              key: const ValueKey('setup-again'),
              onPressed: _held ? null : _lookAgain,
              child: Text(l.hostsCheckAgain),
            ),
          if (_search.local && !searching && ready == 0)
            OutlinedButton(
              key: const ValueKey('setup-elsewhere'),
              onPressed: _held
                  ? null
                  : () {
                      // These results go with their search.
                      _search.clear();
                      _open = null;
                      _steps.removeLast();
                      _go(_Step.how);
                    },
              child: Text(l.setupRemote),
            ),
        ],
      ),
    ];
  }

  List<Widget> _done(BuildContext context) {
    final l = context.v2L10n;
    final name =
        _hosts.profiles
            .where((profile) => profile.id == _profile)
            .firstOrNull
            ?.label ??
        'CodeWalk';
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Symbols.check_circle,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(l.setupReadyBody(name))),
        ],
      ),
      const SizedBox(height: 16),
      if (_starting) const AppIndeterminateBar(),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          FilledButton(
            key: const ValueKey('setup-start'),
            onPressed: _held ? null : _start,
            child: Text(l.setupStart),
          ),
          OutlinedButton(
            key: const ValueKey('setup-tour'),
            onPressed: _held ? null : () => _start(tour: true),
            child: Text(l.setupTour),
          ),
          TextButton(
            key: const ValueKey('setup-another'),
            onPressed: _held
                ? null
                : () {
                    _search.clear();
                    setState(() {
                      _open = null;
                      _steps.removeRange(1, _steps.length);
                    });
                    _focusTitle();
                  },
            child: Text(l.setupAnother),
          ),
        ],
      ),
    ];
  }
}

/// One of the ways to go on, with what it means under it.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
    this.first = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  /// The one most people want.
  final bool first;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: first ? scheme.secondaryContainer : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: first
            ? BorderSide.none
            : BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Icon(icon),
        iconColor: first ? scheme.onSecondaryContainer : null,
        textColor: first ? scheme.onSecondaryContainer : null,
        title: Text(title),
        subtitle: Text(body),
        onTap: onTap,
      ),
    );
  }
}

/// What to look at when a computer does not answer, apart from the app's own
/// technical logs.
class _ConnectionHelp extends StatelessWidget {
  const _ConnectionHelp();

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    return ExpansionTile(
      key: const ValueKey('setup-help'),
      leading: const Icon(Symbols.help),
      title: Text(l.setupHelpTitle),
      shape: const Border(),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(l.setupHelpBody)],
    );
  }
}
