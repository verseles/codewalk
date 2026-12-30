import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'apk_update_controller.dart';
import 'desktop_update_controller.dart';
import 'release_announcements_controller.dart';
import 'update_check_controller.dart';
import 'update_news_dialog.dart';

class UpdateDiscoveryHost extends StatefulWidget {
  const UpdateDiscoveryHost({
    super.key,
    required this.enabled,
    required this.child,
  });
  final bool enabled;
  final Widget child;
  @override
  State<UpdateDiscoveryHost> createState() => _UpdateDiscoveryHostState();
}

class _UpdateDiscoveryHostState extends State<UpdateDiscoveryHost>
    with WidgetsBindingObserver {
  bool _scheduled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final checks = context.watch<UpdateCheckController?>();
    context.watch<ReleaseAnnouncementsController?>();
    context.watch<ApkUpdateController?>();
    context.watch<DesktopUpdateController?>();
    if (!_scheduled &&
        widget.enabled &&
        checks != null &&
        (checks.automaticUpdateNotice != null ||
            checks.automaticNewsNotice != null)) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) _present();
      });
    }
    return widget.child;
  }

  void _present() {
    if (!widget.enabled ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final apk = context.read<ApkUpdateController?>();
    final linux = context.read<DesktopUpdateController?>();
    final announcements = context.read<ReleaseAnnouncementsController?>();
    if (announcements != null && !announcements.initialized) return;
    if (apk?.blocksNotices == true ||
        (linux != null &&
            (linux.busy || linux.status == DesktopUpdateStatus.ready)) ||
        announcements?.pendingAnnouncements?.isNotEmpty == true) {
      return;
    }
    final checks = context.read<UpdateCheckController?>();
    final update = checks?.automaticUpdateNotice;
    var news = checks?.automaticNewsNotice;
    if (news != null &&
        announcements != null &&
        !announcements.shouldNotifyNews(news.tag)) {
      checks!.markNoticePresented(news.tag, news: true);
      news = null;
    }
    if (update == null && news == null) return;
    // The update has the place, and the news can wait for its answer.
    if (update == null && checks!.visibleCandidate != null) return;
    final l = context.v2L10n;
    final messages = appMessages.value;
    var answered = false;
    final shown = showAppSnackBar(
      ScaffoldMessenger.maybeOf(context),
      update != null
          ? l.settingsAboutUpdateAvailable('${update.version}')
          : '${l.settingsAboutWhatsNew('${news!.version}')}\n${news.announcement}',
      maxLines: 3,
      action: update != null
          ? null
          : SnackBarAction(
              label: l.settingsTitle,
              onPressed: () => context.push('/settings'),
            ),
      actions: [
        if (update != null) ...[
          SnackBarAction(
            label: l.updatesNews,
            onPressed: () {
              answered = true;
              if (mounted) unawaited(showUpdateNews(context, update));
            },
          ),
          SnackBarAction(
            label: l.updatesInstall,
            onPressed: () {
              answered = true;
              if (mounted) installUpdate(context, update);
            },
          ),
          _WhileCurrent(
            listenable: Listenable.merge([checks, apk, linux, appMessages]),
            current: () =>
                // Its own button closes it.
                answered ||
                // Another message takes the place, and this one comes back.
                appMessages.value == messages &&
                    checks!.visibleCandidate?.tag == update.tag &&
                    apk?.blocksNotices != true &&
                    linux?.busy != true,
          ),
        ],
      ],
    );
    if (shown != null) {
      checks!.markNoticePresented(
        update?.tag ?? news!.tag,
        news: update == null,
      );
      if (update == null) {
        unawaited(
          shown.closed.then((reason) {
            if (mounted &&
                !widget.enabled &&
                (reason == SnackBarClosedReason.hide ||
                    reason == SnackBarClosedReason.remove)) {
              checks.rearmNewsNotice(news!.tag);
            }
          }),
        );
        return;
      }
      unawaited(
        shown.closed.then((reason) {
          if (!answered) _rearm(reason, checks, apk, linux, update.tag);
        }),
      );
    }
  }

  /// The notice stays until it is answered: closing a tab, for one, clears
  /// every bar.
  void _rearm(
    SnackBarClosedReason reason,
    UpdateCheckController checks,
    ApkUpdateController? apk,
    DesktopUpdateController? linux,
    String tag,
  ) {
    if (!mounted || apk?.blocksNotices == true || linux?.busy == true) return;
    if (reason == SnackBarClosedReason.hide ||
        reason == SnackBarClosedReason.remove) {
      checks.rearmUpdateNotice(tag);
    }
  }
}

/// Closes the bar it is in once what the bar offers is no longer [current].
/// It is only built while that bar is the one on the screen.
class _WhileCurrent extends StatefulWidget {
  const _WhileCurrent({required this.listenable, required this.current});

  final Listenable listenable;
  final bool Function() current;

  @override
  State<_WhileCurrent> createState() => _WhileCurrentState();
}

class _WhileCurrentState extends State<_WhileCurrent> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
    // It may have waited behind another bar.
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  void _changed() {
    if (_closed || !mounted || widget.current()) return;
    // After the frame: a bar taken away at once is only gone by then, and
    // the one on the screen may be the next.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (_closed || !mounted || widget.current()) return;
        _closed = true;
        ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      })
      ..scheduleFrame();
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
