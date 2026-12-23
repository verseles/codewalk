import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/manage/server_manage.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../sessions/session_request_details.dart';
import 'manage_list_controller.dart';

/// Opens a screen about what a server keeps, over the page: full screen on a
/// compact window, a dialog otherwise. It closes once the app goes elsewhere.
Future<void> showManageScreen(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final compact = WindowSizeClass.fromWidth(
    MediaQuery.sizeOf(context).width,
  ).isCompact;
  final openedAt = _location(GoRouter.maybeOf(context));
  return showDialog<void>(
    context: context,
    builder: (context) {
      final view = _ClosesOnRouteChange(
        openedAt: openedAt,
        child: builder(context),
      );
      return compact
          ? Dialog.fullscreen(child: view)
          : Dialog(
              insetPadding: const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 720,
                  maxHeight: 760,
                ),
                child: view,
              ),
            );
    },
  );
}

/// Shows a dialog over such a screen, which also closes once the app goes
/// elsewhere; it then answers null.
Future<T?> showManageDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final openedAt = _location(GoRouter.maybeOf(context));
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (context) =>
        _ClosesOnRouteChange(openedAt: openedAt, child: builder(context)),
  );
}

/// Asks before an action that cannot simply be undone. Enter never confirms
/// it (see "safe Enter in dialogs"), and it answers no once the app goes
/// elsewhere.
Future<bool> confirmManage(
  BuildContext context, {
  required String title,
  required Widget body,
  required String action,
}) async {
  final confirmed = await showManageDialog<bool>(
    context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: body,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.v2L10n.commonCancel),
        ),
        TextButton(
          key: const ValueKey('manage-confirm'),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

Uri? _location(GoRouter? router) {
  if (router == null) return null;
  final config = router.routerDelegate.currentConfiguration;
  if (config.isNotEmpty) return router.state.uri;
  if (config.isError) return config.uri;
  return router.routeInformationProvider.value.uri;
}

/// Removes its own dialog, and nothing above it, once the app is no longer
/// at [openedAt]: a notification or a link may lead to another server.
class _ClosesOnRouteChange extends StatefulWidget {
  const _ClosesOnRouteChange({required this.openedAt, required this.child});

  final Uri? openedAt;
  final Widget child;

  @override
  State<_ClosesOnRouteChange> createState() => _ClosesOnRouteChangeState();
}

class _ClosesOnRouteChangeState extends State<_ClosesOnRouteChange> {
  GoRouter? _router;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (identical(router, _router)) return;
    _router?.routerDelegate.removeListener(_routeChanged);
    _router = router?..routerDelegate.addListener(_routeChanged);
    _routeChanged();
  }

  void _routeChanged() {
    final router = _router;
    if (router == null || _location(router) == widget.openedAt) return;
    router.routerDelegate.removeListener(_routeChanged);
    _router = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final route = mounted ? ModalRoute.of(context) : null;
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_routeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The frame of a list a server keeps: whose it is, how its reading goes and
/// what the last action came to. The caller owns [controller].
class ManageScreen<T> extends StatefulWidget {
  const ManageScreen({
    super.key,
    required this.controller,
    required this.title,
    this.directory,
    this.note,
    required this.empty,
    this.failureText,
    required this.rows,
  });

  final ManageListController<T> controller;
  final String title;

  /// The project it is about; null when it is about the whole server.
  final String? directory;
  final String? note;
  final String empty;

  /// Words of its own for a failure; null keeps the common ones.
  final String? Function(ManageFailure failure)? failureText;
  final List<Widget> Function(BuildContext context, List<T> rows) rows;

  @override
  State<ManageScreen<T>> createState() => _ManageScreenState<T>();
}

class _ManageScreenState<T> extends State<ManageScreen<T>>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.controller.refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      // An inactive window is still on screen, as behind a system dialog.
      widget.controller.setVisible(
        state == AppLifecycleState.resumed ||
            state == AppLifecycleState.inactive,
      );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final l10n = context.v2L10n;
      final theme = Theme.of(context);
      final directory = widget.directory;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 4, 4),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('manage-close'),
                  icon: const Icon(Symbols.close),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(widget.title, style: theme.textTheme.titleMedium),
                      Text(
                        [
                          controller.profile.label,
                          if (directory != null) serverPathName(directory),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('manage-refresh'),
                  icon: const Icon(Symbols.refresh),
                  tooltip: l10n.chatRefresh,
                  onPressed: controller.refresh,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _body(context, controller),
                if (controller.loading &&
                    (controller.rows != null || controller.failure != null))
                  const Align(
                    alignment: Alignment.topCenter,
                    child: AppIndeterminateBar(
                      key: ValueKey('manage-reading'),
                      minHeight: 2,
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );

  String _failureText(V2Localizations l10n, ManageFailure failure) =>
      widget.failureText?.call(failure) ?? manageFailureText(l10n, failure);

  Widget _body(BuildContext context, ManageListController<T> controller) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final rows = controller.rows;
    final failure = controller.failure;
    if (rows == null && failure == null) {
      return const Center(child: AppIndeterminateRing());
    }
    final note = widget.note;
    return RefreshIndicator(
      onRefresh: controller.refresh,
      child: ListView(
        key: const ValueKey('manage-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (failure != null)
            _Notice(
              key: const ValueKey('manage-failure'),
              text: [
                _failureText(l10n, failure),
                if (rows != null) l10n.sessionsPreviousResults,
              ].join('\n'),
              onRetry: controller.loading ? null : controller.refresh,
            ),
          if (controller.problem case final problem?)
            _Notice(
              key: const ValueKey('manage-problem'),
              text: _problemText(l10n, problem),
            ),
          if (rows != null) ...[
            if (note != null && rows.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                  widget.empty,
                  key: const ValueKey('manage-empty'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              )
            else
              ...widget.rows(context, rows),
          ],
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer),
            ),
            if (onRetry case final retry?)
              TextButton(
                key: const ValueKey('manage-retry'),
                style: TextButton.styleFrom(
                  foregroundColor: scheme.onErrorContainer,
                ),
                onPressed: retry,
                child: Text(context.v2L10n.chatRetry),
              ),
          ],
        ),
      ),
    );
  }
}

String manageFailureText(V2Localizations l10n, ManageFailure failure) =>
    switch (failure) {
      ManageFailure.unsupported => l10n.manageUnsupported,
      ManageFailure.notAllowed => l10n.manageNotAllowed,
      ManageFailure.folderMissing => l10n.manageFolderMissing,
      ManageFailure.authenticationRequired => l10n.hostsAuthRequired,
      ManageFailure.offline => l10n.messageForwardOffline,
      ManageFailure.timeout => l10n.manageTimeout,
      ManageFailure.rateLimited => l10n.providerQuotaRateLimited,
      ManageFailure.unavailable => l10n.manageUnavailable,
      ManageFailure.unreadable => l10n.manageUnreadable,
    };

String _problemText(V2Localizations l10n, ManageProblem problem) => [
  switch (problem.kind) {
    ManageProblemKind.refused => l10n.manageRefused(problem.name),
    ManageProblemKind.uncertain => l10n.manageUncertain(problem.name),
    ManageProblemKind.notSent => l10n.manageNotSent(problem.name),
    ManageProblemKind.gone => l10n.manageGone(problem.name),
  },
  ?problem.detail,
].join('\n');

/// [text], written by a server, as sentences with nothing hidden in them.
String manageProse(String text) =>
    isolateRightToLeft(requestText(text, prose: true), prose: true);

/// [text], written by a server or a person, as a name inside a sentence: on
/// one line, with nothing hidden in it, and not long.
String manageName(String text) {
  final line = isolateRightToLeft(
    requestText(text, prose: true).replaceAll(RegExp(r'\s+'), ' ').trim(),
    prose: true,
  );
  final runes = line.runes;
  return runes.length <= 120
      ? line
      : '${String.fromCharCodes(runes.take(120))}…';
}

/// A button of a row, spoken with the row's [name]; while [busy] it waits for
/// the server.
class ManageAction extends StatelessWidget {
  const ManageAction({
    super.key,
    required this.label,
    required this.name,
    this.busy = false,
    this.destructive = false,
    required this.onPressed,
  });

  final String label;
  final String name;
  final bool busy;
  final bool destructive;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: destructive
        ? TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          )
        : null,
    onPressed: busy ? null : onPressed,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy) ...[
          const AppIndeterminateRing(size: 16),
          const SizedBox(width: 8),
        ],
        Flexible(child: Text(label, semanticsLabel: '$label: $name')),
      ],
    ),
  );
}

/// The moment on this device's clock: its time today, else its date too.
String manageMoment(DateTime value, Locale locale, {DateTime? now}) {
  final local = value.toLocal();
  final today = now ?? DateTime.now();
  String format(String name) {
    if (DateUtils.isSameDay(local, today)) {
      return DateFormat.Hm(name).format(local);
    }
    return (local.year == today.year
            ? DateFormat.MMMd(name)
            : DateFormat.yMMMd(name))
        .add_Hm()
        .format(local);
  }

  try {
    return format(locale.toLanguageTag());
  } on ArgumentError {
    return format('en');
  }
}
