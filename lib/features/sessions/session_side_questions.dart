import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/markdown_content.dart';
import '../../shared/sessions/session_side_question.dart';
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

  static final _logs = Expando<SideQuestionLog>('side questions');

  /// The log of [live]'s conversation.
  static SideQuestionLog of(SessionLiveController live) =>
      _logs[live] ??= SideQuestionLog._();

  final entries = <SideQuestion>[];

  /// Asks [question] through [port] and keeps its answer.
  Future<void> ask(SessionSideQuestionPort port, String question) async {
    final entry = SideQuestion(question);
    entries.add(entry);
    notifyListeners();
    final answer = await port.ask(question);
    if (answer.outcome == SessionSideQuestionOutcome.answered) {
      entry.answer = answer.text ?? '';
    } else {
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
  final log = SideQuestionLog.of(live);
  if (question != null && question.trim().isNotEmpty) {
    unawaited(log.ask(port, question.trim()));
  }
  final panel = SideQuestionsPanel(log: log, port: port);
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
              child: SafeArea(child: panel),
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
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: panel,
        ),
      ),
    ),
  );
}

/// The conversation's side questions with their answers, and a field to ask
/// another.
class SideQuestionsPanel extends StatefulWidget {
  const SideQuestionsPanel({super.key, required this.log, required this.port});

  final SideQuestionLog log;
  final SessionSideQuestionPort port;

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
    unawaited(widget.log.ask(widget.port, question));
  }

  @override
  Widget build(BuildContext context) {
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
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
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
              child: MarkdownContent(
                source: answer!,
                enableCodeHighlight: true,
              ),
            ),
        ],
      ),
    );
  }
}
