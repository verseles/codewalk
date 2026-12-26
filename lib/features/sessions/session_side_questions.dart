import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart' show SessionRef;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/markdown_content.dart';
import '../../shared/sessions/session_side_question.dart';
import '../../shared/theme/conversation_fonts.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'session_live_controller.dart';

/// One side question and what came of it (#617).
final class SideQuestion {
  SideQuestion(this.question);

  final String question;
  String? answer;
  bool failed = false;
  bool get pending => answer == null && !failed;
}

/// The side questions asked in one conversation, kept in memory only: they
/// never enter its history and go with the app (#617).
final class SideQuestionLog extends ChangeNotifier {
  SideQuestionLog._();

  /// A log of its own, for tests.
  @visibleForTesting
  factory SideQuestionLog.forTest() => SideQuestionLog._();

  /// Per conversation and server binding, for as long as the app runs,
  /// whatever happens to the conversation's live view meanwhile; the 20
  /// used last are kept.
  static final _logs = <(SessionRef, Object), SideQuestionLog>{};
  static const _maxLogs = 20;

  /// The most side questions one log keeps; older ones leave first.
  static const maxEntries = 30;

  /// The log of [session]'s side questions asked through [scope].
  static SideQuestionLog of(SessionRef session, Object scope) {
    final key = (session, scope);
    final log = _logs.remove(key) ?? SideQuestionLog._();
    _logs[key] = log;
    if (_logs.length > _maxLogs) _logs.remove(_logs.keys.first);
    return log;
  }

  final entries = <SideQuestion>[];

  /// Asks [question] through [port] and keeps its answer; no port, an empty
  /// answer or any failure is "no answer".
  Future<void> ask(SessionSideQuestionPort? port, String question) async {
    final entry = SideQuestion(question);
    entries.add(entry);
    if (entries.length > maxEntries) entries.removeAt(0);
    notifyListeners();
    try {
      final answer = await port?.ask(question);
      final text = answer?.text?.trim() ?? '';
      if (answer?.outcome == SessionSideQuestionOutcome.answered &&
          text.isNotEmpty) {
        entry.answer = text;
      } else {
        entry.failed = true;
      }
    } on Object {
      entry.failed = true;
    }
    notifyListeners();
  }
}

/// Asks [question] about [live]'s conversation and shows the side questions:
/// a sheet from the bottom on a phone, a panel on the right of a wide window
/// (#617).
void showSideQuestions(
  BuildContext context,
  SessionLiveController live, {
  String? question,
}) {
  final port = live.sideQuestions;
  if (port == null) return;
  final log = SideQuestionLog.of(live.session, port.scope);
  if (question != null && question.trim().isNotEmpty) {
    unawaited(log.ask(live.sideQuestions, question.trim()));
  }
  // The port is read at each question: a reconnection replaces it.
  final panel = SideQuestionsPanel(log: log, port: () => live.sideQuestions);
  if (MediaQuery.sizeOf(context).width >= 1100) {
    unawaited(
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        barrierColor: Colors.black26,
        pageBuilder: (context, _, _) => Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Material(
            elevation: 6,
            child: SizedBox(
              width: 420,
              height: double.infinity,
              // A keyboard on a large tablet leaves the field above it.
              child: Builder(
                builder: (context) => Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: SafeArea(child: panel),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  unawaited(
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      // The keyboard takes its room first; the panel fits what is left.
      builder: (context) {
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final height = MediaQuery.sizeOf(context).height;
        return Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: SizedBox(
            // Never so short the field cannot show; the panel scrolls.
            height: math.max(
              120,
              math.min(height * 0.7, height - keyboard - 64),
            ),
            child: panel,
          ),
        );
      },
    ),
  );
}

/// The conversation's side questions with their answers, and a field to ask
/// another.
class SideQuestionsPanel extends StatefulWidget {
  const SideQuestionsPanel({super.key, required this.log, required this.port});

  final SideQuestionLog log;

  /// The conversation's side questions as they are now.
  final SessionSideQuestionPort? Function() port;

  @override
  State<SideQuestionsPanel> createState() => _SideQuestionsPanelState();
}

class _SideQuestionsPanelState extends State<SideQuestionsPanel> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _ask() {
    final question = _field.text.trim();
    if (question.isEmpty) return;
    _field.clear();
    unawaited(widget.log.ask(widget.port(), question));
  }

  @override
  Widget build(BuildContext context) {
    // Too short for the header, the list and the field together, it
    // scrolls as a whole instead.
    // One tree at any height, so the field keeps its focus (and the
    // keyboard stays) as the room changes.
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxHeight;
        final short = !room.isFinite || room < 240;
        return SingleChildScrollView(
          physics: short ? null : const NeverScrollableScrollPhysics(),
          child: SizedBox(height: short ? 240 : room, child: _content(context)),
        );
      },
    );
  }

  Widget _content(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('side-questions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 8),
          child: Row(
            children: [
              Icon(
                Symbols.chat_bubble,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.sideQuestionTitle,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                key: const ValueKey('side-questions-close'),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const Icon(Symbols.close),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: widget.log,
            builder: (context, _) => ListView(
              reverse: true,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                for (final entry in widget.log.entries.reversed)
                  _SideQuestionTile(entry: entry),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: TextField(
            key: const ValueKey('side-questions-field'),
            controller: _field,
            autofocus: widget.log.entries.isEmpty,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _ask(),
            decoration: InputDecoration(
              hintText: l10n.sideQuestionHint,
              suffixIcon: IconButton(
                key: const ValueKey('side-questions-send'),
                tooltip: l10n.sideQuestionHint,
                icon: const Icon(Symbols.send),
                onPressed: _ask,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SideQuestionTile extends StatelessWidget {
  const _SideQuestionTile({required this.entry});

  final SideQuestion entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final answer = entry.answer;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.question,
            style: conversationTextStyle(
              context,
              theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 6),
          if (entry.pending)
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppIndeterminateRing(size: 18, strokeWidth: 2),
            )
          else if (entry.failed)
            Text(
              context.v2L10n.sideQuestionFailed,
              style: TextStyle(color: theme.colorScheme.error),
            )
          else
            SelectionArea(
              child: ConversationFonts(
                child: MarkdownContent(
                  source: answer!,
                  codeFont: ConversationCodeFont.of(context),
                  enableCodeHighlight: true,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
