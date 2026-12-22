import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../platform/sessions/quick_reply_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/sessions/quick_reply.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/widgets/searchable_picker.dart';
import 'session_selection_host.dart';
import 'session_selection_memory.dart';
import 'session_variant_menu.dart';

/// Writes a new quick reply or changes [reply] (#620): the whole screen on a
/// compact window, a dialog elsewhere. [project] is the conversation's, null
/// while it has none.
Future<void> showQuickReplyEditor(
  BuildContext context, {
  required QuickReply? reply,
  required QuickReplyProject? project,
  required SessionSelectionHost host,
  required Future<QuickReplySave> Function(QuickReply reply) onSave,
  required Future<bool> Function(QuickReply reply) onDelete,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) {
    final compact = context.windowSizeClass.isCompact;
    final editor = _QuickReplyEditor(
      fills: compact,
      reply: reply,
      project: project,
      host: host,
      onSave: onSave,
      onDelete: onDelete,
    );
    return compact
        ? Dialog.fullscreen(child: SafeArea(child: editor))
        : Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: editor,
            ),
          );
  },
);

/// Asks what to use here for the parts of [wanted] this server does not
/// offer; null when the user gives up.
Future<QuickReplySelection?> showQuickReplyChooser(
  BuildContext context, {
  required QuickReplySelection wanted,
  required SessionSelectionHost host,
}) => showDialog<QuickReplySelection>(
  context: context,
  builder: (context) => _QuickReplyChooser(wanted: wanted, host: host),
);

class _QuickReplyEditor extends StatefulWidget {
  const _QuickReplyEditor({
    required this.fills,
    required this.reply,
    required this.project,
    required this.host,
    required this.onSave,
    required this.onDelete,
  });

  /// It has the whole screen: its buttons stay at the bottom, however long
  /// the fields are.
  final bool fills;
  final QuickReply? reply;
  final QuickReplyProject? project;
  final SessionSelectionHost host;
  final Future<QuickReplySave> Function(QuickReply reply) onSave;
  final Future<bool> Function(QuickReply reply) onDelete;

  @override
  State<_QuickReplyEditor> createState() => _QuickReplyEditorState();
}

class _QuickReplyEditorState extends State<_QuickReplyEditor> {
  late final _name = TextEditingController(text: widget.reply?.name);
  late final _text = TextEditingController(text: widget.reply?.text)
    ..addListener(() => setState(() {}));
  late QuickReplyInsert _insert =
      widget.reply?.insert ?? QuickReplyInsert.cursor;
  late bool _sends = widget.reply?.sendsItself ?? false;
  late QuickReplySelection? _selection = widget.reply?.selection;

  /// A reply of another project cannot be listed here, so its project is
  /// always this one.
  late bool _everywhere = widget.reply == null
      ? widget.project == null
      : widget.reply!.project == null;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final state = widget.host.selectionState;
    if (widget.host.supportsSelection &&
        !(state.phase == SessionSelectionPhase.unconfirmed &&
            state.awaitingReport)) {
      // What the server offers may have changed since it was last read. A
      // change that it took and may never report is only checked when the user
      // asks for it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(widget.host.refreshSelection());
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = context.v2L10n;
    final name = _name.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.onSave(
      QuickReply(
        id: widget.reply?.id ?? QuickReplyStore.newId(),
        name: name.isEmpty ? null : name,
        text: _text.text,
        insert: _insert,
        project: _everywhere ? null : widget.project,
        sendsItself: _sends,
        selection: _selection,
      ),
    );
    if (!mounted) return;
    if (result == QuickReplySave.saved) return Navigator.of(context).pop();
    setState(() {
      _saving = false;
      _error = result == QuickReplySave.full
          ? l10n.quickRepliesFull
          : l10n.quickRepliesNotSaved;
    });
  }

  Future<void> _delete() async {
    final l10n = context.v2L10n;
    setState(() => _saving = true);
    final deleted = await widget.onDelete(widget.reply!);
    if (!mounted) return;
    if (deleted) return Navigator.of(context).pop();
    setState(() {
      _saving = false;
      _error = l10n.quickRepliesNotSaved;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    const gap = SizedBox(height: 16);
    final insert = SegmentedButton<QuickReplyInsert>(
      key: const ValueKey('quick-reply-insert'),
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: QuickReplyInsert.cursor,
          label: Text(l10n.quickReplyAtCursor),
        ),
        ButtonSegment(
          value: QuickReplyInsert.replace,
          label: Text(l10n.quickReplyReplace),
        ),
      ],
      selected: {_insert},
      onSelectionChanged: (value) => setState(() => _insert = value.single),
    );
    final scope = SegmentedButton<bool>(
      key: const ValueKey('quick-reply-scope'),
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: false,
          enabled: widget.project != null,
          label: Text(l10n.quickReplyThisProject),
        ),
        ButtonSegment(value: true, label: Text(l10n.quickReplyAllProjects)),
      ],
      selected: {_everywhere},
      onSelectionChanged: (value) => setState(() => _everywhere = value.single),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          child: Text(
            widget.reply == null ? l10n.quickRepliesNew : l10n.quickReplyEdit,
            style: theme.textTheme.titleLarge,
          ),
        ),
        Flexible(
          fit: widget.fills ? FlexFit.tight : FlexFit.loose,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('quick-reply-name'),
                  controller: _name,
                  maxLength: QuickReplyStore.maxName,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: l10n.quickReplyName,
                    border: const OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
                gap,
                TextField(
                  key: const ValueKey('quick-reply-text'),
                  controller: _text,
                  maxLength: QuickReplyStore.maxText,
                  minLines: 3,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: l10n.quickReplyText,
                    alignLabelWithHint: true,
                    border: const OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
                gap,
                insert,
                const SizedBox(height: 12),
                scope,
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('quick-reply-sends'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.quickReplySendsItself),
                  value: _sends,
                  onChanged: (value) => setState(() => _sends = value),
                ),
                if (widget.host.supportsSelection)
                  ExpansionTile(
                    key: const ValueKey('quick-reply-advanced'),
                    leading: const Icon(Symbols.tune),
                    title: Text(l10n.quickReplyAdvanced),
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
                    shape: const Border(),
                    initiallyExpanded: _selection != null,
                    children: [
                      _SelectionFields(
                        host: widget.host,
                        value: _selection,
                        keep: l10n.quickReplyKeepCurrent,
                        onChanged: (value) =>
                            setState(() => _selection = value),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                key: const ValueKey('quick-reply-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 24, 16),
          child: Row(
            children: [
              if (widget.reply != null)
                TextButton(
                  key: const ValueKey('quick-reply-delete'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: _saving ? null : _delete,
                  child: Text(l10n.commonDelete),
                ),
              Expanded(
                child: OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      key: const ValueKey('quick-reply-cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(l10n.commonCancel),
                    ),
                    FilledButton(
                      key: const ValueKey('quick-reply-save'),
                      onPressed: _saving || _text.text.trim().isEmpty
                          ? null
                          : _save,
                      child: Text(l10n.commonSave),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The agent, model and variant of a reply, from what the server lists. A
/// saved one it lacks is named as such and stays until another is chosen.
class _SelectionFields extends StatelessWidget {
  const _SelectionFields({
    required this.host,
    required this.value,
    required this.onChanged,
    this.keep,
    this.agent = true,
    this.model = true,
  });

  final SessionSelectionHost host;
  final QuickReplySelection? value;
  final ValueChanged<QuickReplySelection?> onChanged;

  /// Names the choice of no agent or no model; null when one is needed.
  final String? keep;
  final bool agent;
  final bool model;

  static const _none = '';

  void _change({
    required String? agentId,
    required String? providerId,
    required String? modelId,
    required String? variant,
  }) {
    final next = QuickReplySelection(
      agentId: agentId,
      providerId: providerId,
      modelId: modelId,
      variant: variant,
    );
    onChanged(next.isEmpty ? null : next);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: host,
    builder: (context, _) {
      final l10n = context.v2L10n;
      final state = host.selectionState;
      final value = this.value;
      final absent = l10n.liveSelectionNotOffered;
      final chosen = value?.modelIn(state);
      final modelKey = value != null && value.hasModel
          ? modelPreferenceKey(value.providerId!, value.modelId!)
          : _none;
      final models = {
        for (final model in state.models)
          if (!model.deprecated || identical(model, chosen))
            modelPreferenceKey(model.providerId, model.id): model,
      };
      final variants = chosen?.variants ?? const <String>[];
      const gap = SizedBox(height: 12);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (agent && state.agentsSupported)
            SearchablePickerField<String>(
              key: const ValueKey('quick-reply-agent'),
              label: l10n.liveSelectionAgent,
              value: value?.agentId ?? _none,
              options: {
                _none: ?keep,
                if (value?.agentId case final id?
                    when value!.agentMissing(state))
                  id: '$id · $absent',
                for (final entry in state.agents) entry.id: entry.label,
              },
              onChanged: (id) => _change(
                agentId: id == _none ? null : id,
                providerId: value?.providerId,
                modelId: value?.modelId,
                variant: value?.variant,
              ),
            ),
          if (agent && state.agentsSupported && model) gap,
          if (model)
            SearchablePickerField<String>(
              key: const ValueKey('quick-reply-model'),
              label: l10n.liveSelectionModel,
              value: modelKey,
              options: {
                _none: ?keep,
                if (modelKey != _none && chosen == null)
                  modelKey: '${value!.modelId} · $absent',
                for (final MapEntry(:key, value: model) in models.entries)
                  key:
                      '${model.label} · '
                      '${state.providers[model.providerId] ?? model.providerId}',
              },
              onChanged: (key) => _change(
                agentId: value?.agentId,
                providerId: models[key]?.providerId,
                modelId: models[key]?.id,
                variant: null,
              ),
            ),
          if (model && modelKey != _none) ...[
            gap,
            SearchablePickerField<String>(
              key: const ValueKey('quick-reply-variant'),
              label: l10n.quickReplyVariant,
              value: value!.variant ?? _none,
              options: {
                _none: sessionAutoVariantLabel,
                if (value.variant case final variant?
                    when !variants.contains(variant))
                  variant: '$variant · $absent',
                for (final variant in variants) variant: variant,
              },
              onChanged: (variant) => _change(
                agentId: value.agentId,
                providerId: value.providerId,
                modelId: value.modelId,
                variant: variant == _none ? null : variant,
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _QuickReplyChooser extends StatefulWidget {
  const _QuickReplyChooser({required this.wanted, required this.host});

  final QuickReplySelection wanted;
  final SessionSelectionHost host;

  @override
  State<_QuickReplyChooser> createState() => _QuickReplyChooserState();
}

class _QuickReplyChooserState extends State<_QuickReplyChooser> {
  late final bool _agent = widget.wanted.agentMissing(
    widget.host.selectionState,
  );
  late final bool _model = widget.wanted.modelMissing(
    widget.host.selectionState,
  );
  late QuickReplySelection _choice = widget.wanted;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return AlertDialog(
      key: const ValueKey('quick-reply-chooser'),
      scrollable: true,
      title: Text(l10n.quickReplyMissingTitle),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.quickReplyMissingBody),
            const SizedBox(height: 20),
            _SelectionFields(
              host: widget.host,
              value: _choice,
              agent: _agent,
              model: _model,
              onChanged: (value) => setState(() => _choice = value ?? _choice),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        ListenableBuilder(
          listenable: widget.host,
          builder: (context, _) => FilledButton(
            key: const ValueKey('quick-reply-use'),
            onPressed: _choice.missing(widget.host.selectionState)
                ? null
                : () => Navigator.of(context).pop(_choice),
            child: Text(l10n.quickReplyUse),
          ),
        ),
      ],
    );
  }
}
