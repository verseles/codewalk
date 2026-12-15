import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/sessions/quick_reply_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/quick_reply.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'composer_attach_button.dart';
import 'composer_attachments_controller.dart';
import 'composer_completion_controller.dart';
import 'composer_extras.dart';
import 'composer_extras_panel.dart';
import 'quick_reply_editor.dart';
import 'quick_reply_runner.dart';
import 'session_selection_host.dart';

/// The + panel and the quick replies of one composer (#620), shared by the
/// live one and New Chat's. Its page owns it and says what it works on.
final class ComposerQuickReplies {
  ComposerQuickReplies({
    required this.context,
    required this.host,
    required this.text,
    required this.completion,
    required this.project,
    required this.server,
    required this.canSend,
    required this.send,
    required this.endDictation,
    this.insertOnly = _never,
  });

  static bool _never() => false;

  /// The page's context, or null once it is gone.
  final BuildContext? Function() context;
  final SessionSelectionHost Function() host;
  final TextEditingController Function() text;
  final ComposerCompletionController Function() completion;
  final QuickReplyProject? Function() project;
  final String? Function() server;
  final bool Function() canSend;
  final Future<void> Function(bool Function() isCurrent) send;

  /// Ends a dictation, so nothing it hears lands on the reply's text.
  final VoidCallback endDictation;
  final bool Function() insertOnly;

  final extras = ComposerExtrasController();

  QuickReplyStore? get _store => context()?.read<QuickReplyStore?>();

  late final runner = QuickReplyRunner(
    host: host,
    server: server,
    text: text,
    insert: _insert,
    insertOnly: insertOnly,
    canSend: canSend,
    send: send,
    choose: (wanted) async {
      final context = this.context();
      return context == null
          ? null
          : showQuickReplyChooser(context, wanted: wanted, host: host());
    },
    remember: (reply, server, choice) async =>
        await _store?.remember(reply.id, server, choice) ?? false,
  );

  /// The composer shows another conversation or draft now.
  void reset() {
    extras.close();
    runner.cancel();
  }

  void dispose() {
    runner.dispose();
    extras.dispose();
  }

  void _insert(QuickReply reply) {
    endDictation();
    final field = text();
    field.value = insertQuickReply(field.value, reply);
    if (reply.insert == QuickReplyInsert.replace) {
      completion().clearMentions();
    }
  }

  Future<void> _use(QuickReply reply) async {
    extras.close();
    final field = text();
    final before = field.value;
    final mentions = List.of(completion().mentions);
    final outcome = await runner.run(reply);
    final context = this.context();
    if (context == null || !context.mounted || !identical(field, text())) {
      return;
    }
    final l10n = context.v2L10n;
    final message = switch (outcome) {
      QuickReplyOutcome.cancelled || QuickReplyOutcome.busy => null,
      QuickReplyOutcome.inserted || QuickReplyOutcome.sent => '',
      QuickReplyOutcome.selectionLocked => l10n.quickReplySelectionLocked,
      QuickReplyOutcome.selectionUnavailable =>
        l10n.quickReplySelectionUnavailable,
      QuickReplyOutcome.switchFailed => l10n.quickReplySwitchFailed,
      QuickReplyOutcome.notSent => l10n.quickReplyNotSent,
    };
    if (message == null) return;
    // What a reply replaced comes back while the field is as it left it:
    // holding the reply, or empty once it was sent.
    final left = field.text;
    final replaced =
        reply.insert == QuickReplyInsert.replace &&
        before.text.trim().isNotEmpty &&
        before.text != reply.text &&
        (left == reply.text || left.isEmpty);
    if (message.isEmpty && !replaced) return;
    showAppSnackBar(
      ScaffoldMessenger.maybeOf(context),
      message.isEmpty ? l10n.quickReplyReplaced : message,
      action: !replaced
          ? null
          : SnackBarAction(
              label: l10n.sessionTabUndo,
              onPressed: () {
                if (this.context() == null ||
                    !identical(field, text()) ||
                    field.text != left) {
                  return;
                }
                field.value = before;
                completion()
                  ..replaceMentions(mentions)
                  ..onMentionsChanged?.call();
              },
            ),
    );
  }

  void _edit(QuickReply? reply) {
    final context = this.context();
    final store = _store;
    if (context == null || store == null) return;
    extras.close();
    unawaited(
      showQuickReplyEditor(
        context,
        reply: reply,
        project: project(),
        host: host(),
        onSave: store.save,
        onDelete: (reply) async {
          final saved = store.byId(reply.id) ?? reply;
          final at = await store.delete(reply.id);
          if (at == null) return false;
          if (context.mounted) {
            showAppSnackBar(
              ScaffoldMessenger.maybeOf(context),
              context.v2L10n.quickReplyDeleted,
              action: SnackBarAction(
                label: context.v2L10n.sessionTabUndo,
                onPressed: () => unawaited(store.save(saved, at: at)),
              ),
            );
          }
          return true;
        },
      ),
    );
  }

  /// Puts the panel over the composer's [bubble].
  Widget anchor(
    Widget bubble, {
    required ComposerAttachmentsController attachments,
    required FocusNode fieldFocus,
    bool supportsAudio = true,
  }) => ComposerExtras(
    controller: extras,
    field: text(),
    fieldFocus: fieldFocus,
    panel: (context, room) {
      final store = context.watch<QuickReplyStore?>();
      final host = this.host();
      return ListenableBuilder(
        listenable: Listenable.merge([host, runner]),
        builder: (context, _) => ComposerExtrasPanel(
          controller: extras,
          room: room,
          supportsAudio: supportsAudio,
          onAttach: (choice) {
            extras.close();
            final page = this.context();
            if (page != null) {
              unawaited(attachToComposer(page, attachments, choice));
            }
          },
          replies: store == null
              ? null
              : QuickRepliesView(
                  replies: store.visibleIn(project()),
                  shown: store.listShown,
                  unreadable: store.unreadable,
                  full: store.full,
                  busy: runner.running,
                  canSwitch:
                      host.supportsSelection && !host.isChild && !insertOnly(),
                  onShown: (shown) {
                    extras.hover(null);
                    unawaited(store.setListShown(shown));
                  },
                  onUse: (reply) => unawaited(_use(reply)),
                  onEdit: _edit,
                  onNew: () => _edit(null),
                ),
        ),
      );
    },
    child: bubble,
  );
}
