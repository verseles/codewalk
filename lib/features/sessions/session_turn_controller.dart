import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_turn_actions.dart' as shared;
import '../../shared/sessions/voice_instruction.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'session_builtin_commands.dart' as builtin;
import 'session_live_controller.dart';

/// Shows the confirmation dialog before replacing unsent draft text with an undone turn.
Future<bool> confirmReplaceDraftDialog(BuildContext context) async {
  final l = context.v2L10n;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l.turnReplaceDraftTitle),
      content: Text(l.turnReplaceDraftMessage),
      actions: [
        TextButton(
          key: const ValueKey('turn-replace-draft-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l.commonCancel),
        ),
        TextButton(
          key: const ValueKey('turn-replace-draft-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l.turnReplaceDraftConfirm),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Shows the confirmation dialog before restoring files with the conversation left as it is.
Future<bool> confirmRewindFilesDialog(
  BuildContext context, {
  bool conversation = false,
}) async {
  final l = context.v2L10n;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        conversation ? l.turnRewindBothTitle : l.turnRewindFilesTitle,
      ),
      content: Text(
        conversation ? l.turnRewindBothMessage : l.turnRewindFilesMessage,
      ),
      actions: [
        TextButton(
          key: const ValueKey('turn-rewind-files-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l.commonCancel),
        ),
        TextButton(
          key: const ValueKey('turn-rewind-files-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            conversation ? l.turnRewindBothConfirm : l.turnRewindFilesConfirm,
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Tracks draft revisions and provenance, coordinating undo/redo/compact actions.
class SessionTurnController extends ChangeNotifier
    implements builtin.SessionTurnActions {
  SessionTurnController({required this.live, CommandId Function()? commandIds})
    : _commandIds = commandIds ?? mintCommandId {
    _lastDraftText = live.draft.text;
    live.draft.addListener(_onDraftChanged);
  }

  final SessionLiveController live;
  final CommandId Function() _commandIds;

  String _lastDraftText = '';
  int _revision = 0;
  String? _restoredText;
  int? _restoredRevision;
  bool _disposed = false;

  /// Optional confirmation callback for testing or programmatic overrides.
  Future<bool> Function()? confirmReplaceDraft;

  bool get disposed => _disposed;
  int get revision => _revision;
  String? get restoredText => _restoredText;
  int? get restoredRevision => _restoredRevision;

  shared.SessionTurnActionPort? get port => live.turnActions;
  SessionRef get session => live.session;

  bool get hasUntouchedRestoredText =>
      _restoredText != null &&
      live.draft.text == _restoredText &&
      _revision == _restoredRevision;

  // A session without the turn port cannot revert: no port is no undo.
  bool get canUndo =>
      !_disposed &&
      port != null &&
      port!.unavailable(shared.SessionTurnAction.undo) == null &&
      visibleConfirmedTurns().isNotEmpty;

  bool get canRedoNext =>
      !_disposed &&
      port != null &&
      port!.unavailable(shared.SessionTurnAction.redoNext) == null;

  bool get canRedoAll =>
      !_disposed &&
      port != null &&
      port!.unavailable(shared.SessionTurnAction.redoAll) == null;

  bool get canCompact =>
      !_disposed &&
      port != null &&
      port!.unavailable(shared.SessionTurnAction.compact) == null;

  bool get compacting => !_disposed && port?.state.compacting == true;

  void _onDraftChanged() {
    if (_disposed) return;
    final text = live.draft.text;
    if (text == _lastDraftText) return;
    _lastDraftText = text;
    _revision++;
    notifyListeners();
  }

  /// The attachments that came back with [_restoredText] (#682): they leave
  /// with it.
  List<StagedAttachment> _restoredFiles = const [];

  /// Takes the draft, which a stop wrote with [text] and [files] and whose
  /// message is now a staged cut, for a restored one: Redo takes it away.
  void adoptRestored(String text, List<StagedAttachment> files) {
    if (_disposed) return;
    _restoredText = text;
    _restoredRevision = _revision;
    _restoredFiles = files;
    notifyListeners();
  }

  void _dropRestoredFiles() {
    final files = _restoredFiles;
    _restoredFiles = const [];
    if (files.isNotEmpty) unawaited(live.attachments.clearSent(files));
  }

  void _setRestoredDraft(String restored) {
    if (_disposed) return;
    // The files of an edited draft are the user's now.
    if (hasUntouchedRestoredText) _dropRestoredFiles();
    _restoredFiles = const [];
    final (:dictated, :text, mentions: _) = splitDictated(restored);
    _restoredText = text;
    _lastDraftText = text;
    _revision++;
    _restoredRevision = _revision;
    live.draft.dictated = dictated;
    live.draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    notifyListeners();
  }

  /// What the agent was told about the voice mode (#667) in the messages cut
  /// from [target] on is told again with the next one.
  void _forgetInstruction(UserInput target) {
    final timeline = live.state?.timeline ?? const <TimelineItem>[];
    final from = timeline.indexWhere((item) => item.id == target.id);
    for (final item in from < 0 ? [target] : timeline.skip(from)) {
      if (item is! UserInput) continue;
      final told = splitVoiceInstruction(item.text).instruction;
      if (told == null) continue;
      live.voiceMode?.note(live.session, told, delivered: false);
      return;
    }
  }

  void _clearRestoredDraft() {
    if (_disposed) return;
    _dropRestoredFiles();
    _restoredText = null;
    _restoredRevision = null;
    _lastDraftText = '';
    _revision++;
    live.draft.clear();
    notifyListeners();
  }

  /// The confirmed user turns visible before any staged cut.
  List<UserInput> visibleConfirmedTurns() {
    final allTurns = shared.confirmedSessionTurns(live.state);
    final cut = port?.state.staged == true ? port?.state.revert?.anchor : null;
    if (cut == null) return allTurns;
    return allTurns
        .where(
          (turn) =>
              turn.meta.anchor != null && turn.meta.anchor!.compareTo(cut) < 0,
        )
        .toList();
  }

  void _showRefusalSnackBar(
    BuildContext context,
    shared.SessionTurnUnavailable refusal,
  ) {
    if (!context.mounted) return;
    final l = context.v2L10n;
    final isCompacting = port?.state.compacting == true;
    final msg = switch (refusal) {
      shared.SessionTurnUnavailable.busy =>
        isCompacting ? l.turnUnavailableCompacting : l.turnUnavailableBusy,
      shared.SessionTurnUnavailable.revertStaged =>
        l.turnUnavailableRevertStaged,
      shared.SessionTurnUnavailable.targetUnknown ||
      shared.SessionTurnUnavailable.noRevert ||
      shared.SessionTurnUnavailable.historyIncomplete => l.chatUndoNothing,
      _ => l.turnUnavailableBusy,
    };
    showAppSnackBar(ScaffoldMessenger.maybeOf(context), msg);
  }

  /// Stages an undo/rewind to [target].
  Future<shared.SessionTurnResult> stageUndo({
    required UserInput target,
    BuildContext? context,
    Future<bool> Function()? confirm,
  }) async {
    if (_disposed) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final port = this.port;
    if (port == null) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final refusal = port.unavailable(shared.SessionTurnAction.undo);
    if (refusal != null) {
      if (context != null) {
        _showRefusalSnackBar(context, refusal);
      }
      return shared.SessionTurnResult(unavailable: refusal);
    }

    final initialRevision = _revision;
    final currentDraft = live.draft.text;
    final filesOnly = port.state.filesOnly;
    final cuts =
        !filesOnly ||
        port is shared.SessionFilesUndo &&
            (port as shared.SessionFilesUndo).cutsConversation(target.id);
    if (filesOnly) {
      final confirmFn = confirm;
      final bool confirmed;
      if (confirmFn != null) {
        confirmed = await confirmFn();
      } else if (context != null && context.mounted) {
        confirmed = await confirmRewindFilesDialog(context, conversation: cuts);
      } else {
        // Restoring files needs explicit consent; without UI or callback,
        // fail closed and send no rewind.
        return const shared.SessionTurnResult();
      }
      if (!confirmed || _disposed) {
        return const shared.SessionTurnResult();
      }
    }
    if (cuts) {
      final isUntouched = hasUntouchedRestoredText;
      final needsConfirm =
          currentDraft.trim().isNotEmpty &&
          !isUntouched &&
          currentDraft != splitDictated(target.text).text;

      if (needsConfirm) {
        final confirmFn = confirm ?? confirmReplaceDraft;
        final bool confirmed;
        if (confirmFn != null) {
          confirmed = await confirmFn();
        } else if (context != null && context.mounted) {
          confirmed = await confirmReplaceDraftDialog(context);
        } else {
          return const shared.SessionTurnResult();
        }
        if (!confirmed || _disposed) {
          return const shared.SessionTurnResult();
        }
      }
    }

    final result = await port.stage(target.id, id: _commandIds());
    if (result.applied && !_disposed) {
      final cut =
          !filesOnly || cuts && port.state.revert?.boundary == target.id;
      if (cut) _forgetInstruction(target);
      if (cut && _revision == initialRevision) {
        // A harness may cut more than the message: all of it comes back.
        _setRestoredDraft(result.restored?.text ?? target.text);
      }
    } else if (result.unavailable != null &&
        context != null &&
        context.mounted) {
      _showRefusalSnackBar(context, result.unavailable!);
    }
    return result;
  }

  /// Undoes the latest visible confirmed user turn.
  Future<shared.SessionTurnResult> undoLast({
    BuildContext? context,
    Future<bool> Function()? confirm,
  }) async {
    final turns = visibleConfirmedTurns();
    if (turns.isEmpty) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.targetUnknown,
      );
    }
    return stageUndo(target: turns.last, context: context, confirm: confirm);
  }

  /// Redoes the next cut turn.
  Future<shared.SessionTurnResult> redoNext({BuildContext? context}) async {
    if (_disposed) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final port = this.port;
    if (port == null) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final result = await port.redoNext(id: _commandIds());
    if (result.applied && !_disposed) {
      if (hasUntouchedRestoredText) {
        final restoredText = result.restored?.text;
        if (restoredText != null) {
          _setRestoredDraft(restoredText);
        } else {
          _clearRestoredDraft();
        }
      }
    } else if (result.unavailable != null &&
        context != null &&
        context.mounted) {
      _showRefusalSnackBar(context, result.unavailable!);
    }
    return result;
  }

  /// Clears all staged cuts. If draft holds untouched restored text, it is cleared.
  Future<shared.SessionTurnResult> redoAll({BuildContext? context}) async {
    if (_disposed) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final port = this.port;
    if (port == null) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final result = await port.redoAll(id: _commandIds());
    if ((result.applied || result.cleared) && !_disposed) {
      if (hasUntouchedRestoredText) {
        _clearRestoredDraft();
      }
    } else if (result.unavailable != null &&
        context != null &&
        context.mounted) {
      _showRefusalSnackBar(context, result.unavailable!);
    }
    return result;
  }

  /// Compacts context in the active session.
  Future<shared.SessionTurnResult> compact({BuildContext? context}) async {
    if (_disposed) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final port = this.port;
    if (port == null) {
      return const shared.SessionTurnResult(
        unavailable: shared.SessionTurnUnavailable.offline,
      );
    }
    final result = await port.compact(id: _commandIds());
    if (result.unavailable != null && context != null && context.mounted) {
      _showRefusalSnackBar(context, result.unavailable!);
    }
    return result;
  }

  @override
  builtin.SessionTurnActionUnavailable? unavailable(
    builtin.SessionTurnAction action,
  ) {
    if (_disposed) return builtin.SessionTurnActionUnavailable.unavailable;
    final port = this.port;
    if (port == null) return builtin.SessionTurnActionUnavailable.unavailable;
    final sharedAction = switch (action) {
      builtin.SessionTurnAction.undo => shared.SessionTurnAction.undo,
      builtin.SessionTurnAction.redo => shared.SessionTurnAction.redoNext,
      builtin.SessionTurnAction.compact => shared.SessionTurnAction.compact,
    };
    final reason = port.unavailable(sharedAction);
    if (reason != null) {
      return switch (reason) {
        shared.SessionTurnUnavailable.busy =>
          port.state.compacting
              ? builtin.SessionTurnActionUnavailable.compacting
              : builtin.SessionTurnActionUnavailable.busy,
        shared.SessionTurnUnavailable.revertStaged =>
          builtin.SessionTurnActionUnavailable.revertStaged,
        shared.SessionTurnUnavailable.targetUnknown =>
          action == builtin.SessionTurnAction.undo
              ? builtin.SessionTurnActionUnavailable.nothingToUndo
              : builtin.SessionTurnActionUnavailable.nothingToRedo,
        shared.SessionTurnUnavailable.noRevert
            when action == builtin.SessionTurnAction.undo =>
          builtin.SessionTurnActionUnavailable.unavailable,
        shared.SessionTurnUnavailable.noRevert ||
        shared.SessionTurnUnavailable.historyIncomplete =>
          builtin.SessionTurnActionUnavailable.nothingToRedo,
        _ => builtin.SessionTurnActionUnavailable.busy,
      };
    }
    if (action == builtin.SessionTurnAction.undo &&
        visibleConfirmedTurns().isEmpty) {
      return builtin.SessionTurnActionUnavailable.nothingToUndo;
    }
    return null;
  }

  @override
  Future<void> run(
    builtin.SessionTurnAction action, {
    BuildContext? context,
  }) async {
    switch (action) {
      case builtin.SessionTurnAction.undo:
        await undoLast(context: context);
      case builtin.SessionTurnAction.redo:
        await redoNext(context: context);
      case builtin.SessionTurnAction.compact:
        await compact(context: context);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    live.draft.removeListener(_onDraftChanged);
    super.dispose();
  }
}
