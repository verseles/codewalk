import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide FormField;
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_permission_reply.dart';
import 'session_form_options.dart';
import 'session_interaction_cards.dart';
import 'session_live_controller.dart';
import 'session_request_details.dart';

/// Form cards for interactive OpenCode forms resident in the live session.
/// Answers are preserved in controller draft state on failure and pruned
/// only when the interaction leaves resident state.
class SessionFormCards extends StatelessWidget {
  const SessionFormCards({super.key, required this.live, this.maxHeight = 300});

  final SessionLiveController live;

  /// Height the viewer budgeted for these cards; derived from the body
  /// so cards and composer never overrun a short viewport.
  final double maxHeight;

  @override
  Widget build(BuildContext context) => SessionInteractionCards(
    live: live,
    shows: isFormRequest,
    maxHeight: maxHeight,
    cardBuilder: (request, keyId) => SessionFormCard(
      key: ValueKey('live-form-$keyId'),
      live: live,
      request: request,
    ),
  );
}

/// Localized copy for a form reply state.
String? formNoticeText(
  V2Localizations l10n,
  SessionPermissionReplyState state,
) => switch (state.phase) {
  SessionPermissionReplyPhase.ready || SessionPermissionReplyPhase.idle => null,
  SessionPermissionReplyPhase.requesting => l10n.liveFormSending,
  SessionPermissionReplyPhase.requested => l10n.liveFormSent,
  SessionPermissionReplyPhase.unconfirmed => l10n.liveFormUnconfirmed,
  SessionPermissionReplyPhase.refused =>
    switch (state.receipt?.error?.rawType) {
      'UnauthorizedError' => l10n.hostsAuthRequired,
      'RateLimited' => l10n.sessionsRateLimited,
      'NotFoundError' => l10n.livePermissionAnsweredElsewhere,
      _ => l10n.liveFormRefused,
    },
};

/// An interactive form card rendered according to its [FormSpec].
class SessionFormCard extends StatefulWidget {
  const SessionFormCard({super.key, required this.live, required this.request});

  final SessionLiveController live;
  final InteractionRequest request;

  @override
  State<SessionFormCard> createState() => _SessionFormCardState();
}

class _SessionFormCardState extends State<SessionFormCard> {
  final _controllers = <String, TextEditingController>{};
  final _revealedSecrets = <String>{};
  final _errors = <String, String>{};
  bool _submitted = false;

  /// What an approval that arrives as a form without fields asks to run (an
  /// MCP tool on Codex). A form with fields says it in them.
  RequestDetails? _details;
  late String _title;

  SessionRef? get _child =>
      interactionChildOf(widget.live.session, widget.request);

  void _read() {
    final request = widget.request;
    final details = request.form?.fields.isEmpty ?? false
        ? RequestDetails.of(request)
        : null;
    _details = details != null && (details.hasBlocks || details.partial)
        ? details
        : null;
    _title = requestText(
      request.title,
      prose: true,
      redact: request.form?.fields.isEmpty ?? true,
    );
  }

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(covariant SessionFormCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.request, widget.request)) _read();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String key, String initialText) {
    return _controllers.putIfAbsent(key, () {
      final controller = TextEditingController(text: initialText);
      return controller;
    });
  }

  FormAnswers _buildAnswers(FormSpec spec, Map<String, dynamic> draft) {
    final rawAnswers = <String, FormAnswer>{};
    for (final field in spec.fields) {
      final val = field.kind.known == FormFieldKind.multiSelect
          ? _multiAnswer(field, draft)
          : draft[field.key] ??
                _defaultRaw(field) ??
                // The switch shows off, and that is an answer.
                (field.required && field.kind.known == FormFieldKind.boolean
                    ? false
                    : null);
      final emptied =
          draft[field.key] == '' && !field.options.any((o) => o.value == '');
      if (val != null && !emptied) {
        final answer = _rawToAnswer(field, val);
        if (answer != null) {
          rawAnswers[field.key] = answer;
        }
      }
    }
    final all = FormAnswers(rawAnswers);
    // Active answers only: inactive fields must not have answers in the payload.
    final activeMap = <String, FormAnswer>{};
    for (final field in spec.fields) {
      if (field.isActive(all)) {
        final ans = all[field.key];
        if (ans != null) {
          activeMap[field.key] = ans;
        }
      }
    }
    return FormAnswers(activeMap);
  }

  void _setDraft(String key, Object? value) => widget.live.setFormFieldDraft(
    widget.request.id,
    key,
    value,
    owner: _child,
  );

  /// The draft of a field emptied by hand: it no longer has what the form
  /// suggested.
  Object? _emptied(FormField field) => _defaultRaw(field) == null ? null : '';

  static String _shown(String text) =>
      requestText(text, prose: true, redact: false);

  /// [field] with nothing hidden in its words, as in the title.
  static FormField _legible(FormField field) {
    String? told(String? text) => text == null ? null : _shown(text);
    return FormField(
      key: field.key,
      kind: field.kind,
      title: field.kind.known == FormFieldKind.externalLink
          ? told(field.title)
          : _shown(field.title ?? field.key),
      description: told(field.description),
      required: field.required,
      hidden: field.hidden,
      acceptsCustom: field.acceptsCustom,
      options: [
        for (final option in field.options)
          FormOption(
            value: option.value,
            label: _shown(option.label),
            description: told(option.description),
          ),
      ],
      condition: field.condition,
      defaultAnswer: field.defaultAnswer,
      metadata: field.metadata,
      constraints: field.constraints,
      externalUrl: field.externalUrl,
    );
  }

  /// Draft key of the answer typed beside a multi select's options. Field
  /// keys are plain text, so none can be the same.
  static String _customKey(FormField field) => '${field.key}\u0000custom';

  /// The answer typed as [text]: the option it names, else the text itself;
  /// null when blank.
  static String? _typedAnswer(FormField field, String text) {
    final typed = text.trim();
    if (typed.isEmpty) return null;
    for (final option in field.options) {
      if (option.value == typed ||
          option.label.trim() == typed ||
          _shown(option.label).trim() == typed) {
        return option.value;
      }
    }
    return typed;
  }

  String? _typedBeside(FormField field, Map<String, dynamic> draft) =>
      _typedAnswer(field, draft[_customKey(field)]?.toString() ?? '');

  /// The options picked in a multi select, without the typed answer.
  List<String> _picked(FormField field, Map<String, dynamic> draft) =>
      switch (draft[field.key] ?? _defaultRaw(field)) {
        final Iterable<Object?> values => [for (final v in values) '$v'],
        _ => const [],
      };

  /// All a multi select answers with; null when it is left unanswered.
  List<String>? _multiAnswer(FormField field, Map<String, dynamic> draft) {
    final typed = _typedBeside(field, draft);
    final values = {..._picked(field, draft), ?typed}.toList();
    if (values.isNotEmpty) return values;
    // Emptied by hand: an answer only where the field takes none.
    return draft[field.key] == null ||
            field.required ||
            (_selectionBound(field, 'minItems') ?? 0) > 0
        ? null
        : values;
  }

  int? _selectionBound(FormField field, String name) =>
      switch (field.constraints?.value) {
        final Map<String, Object?> bounds => switch (bounds[name]) {
          final int bound => bound,
          _ => null,
        },
        _ => null,
      };

  String? _selectionError(
    V2Localizations l10n,
    FormField field,
    FormAnswer? answer,
  ) {
    if (answer is! MultiSelectAnswer || answer.values.isEmpty) return null;
    final count = answer.values.length;
    final min = _selectionBound(field, 'minItems');
    final max = _selectionBound(field, 'maxItems');
    if (min != null && count < min) return l10n.liveFormMinSelections(min);
    if (max != null && count > max) return l10n.liveFormMaxSelections(max);
    return null;
  }

  Object? _defaultRaw(FormField field) {
    final def = field.defaultAnswer;
    if (def == null) return null;
    return switch (def) {
      StringAnswer(:final value) => value,
      NumberAnswer(:final value) => value,
      IntegerAnswer(:final value) => value,
      BooleanAnswer(:final value) => value,
      SingleSelectAnswer(:final value) => value,
      MultiSelectAnswer(:final values) => List<String>.from(values),
      CustomAnswer(:final value) => value.value,
      SecretAnswer(:final value) => value,
      _ => null,
    };
  }

  FormAnswer? _rawToAnswer(FormField field, Object raw) {
    final kind = field.kind.known;
    if (kind == null) return null;
    return switch (kind) {
      FormFieldKind.string =>
        raw is String ? StringAnswer(raw) : StringAnswer(raw.toString()),
      FormFieldKind.number => switch (raw) {
        final num n when n.isFinite => NumberAnswer(n),
        final String s =>
          num.tryParse(s) != null && num.tryParse(s)!.isFinite
              ? NumberAnswer(num.tryParse(s)!)
              : null,
        _ => null,
      },
      FormFieldKind.integer => switch (raw) {
        final int i => IntegerAnswer(i),
        final num n when n.truncate() == n => IntegerAnswer(n.toInt()),
        final String s =>
          int.tryParse(s) != null ? IntegerAnswer(int.tryParse(s)!) : null,
        _ => null,
      },
      FormFieldKind.boolean => switch (raw) {
        final bool b => BooleanAnswer(b),
        final String s => BooleanAnswer(s.toLowerCase() == 'true'),
        _ => null,
      },
      FormFieldKind.singleSelect =>
        raw is String
            ? SingleSelectAnswer(raw)
            : SingleSelectAnswer(raw.toString()),
      FormFieldKind.multiSelect => switch (raw) {
        final List<String> list => MultiSelectAnswer(list),
        final Iterable list => MultiSelectAnswer(list.map((e) => e.toString())),
        _ => null,
      },
      FormFieldKind.custom => switch (raw) {
        final CanonicalValue cv => CustomAnswer(cv),
        final String s => _tryParseJson(s),
        _ => CustomAnswer(CanonicalValue(raw)),
      },
      FormFieldKind.secret =>
        raw is String ? SecretAnswer(raw) : SecretAnswer(raw.toString()),
      FormFieldKind.externalLink => null,
    };
  }

  CustomAnswer _tryParseJson(String s) {
    try {
      final decoded = jsonDecode(s);
      return CustomAnswer(CanonicalValue(decoded));
    } catch (_) {
      return CustomAnswer(CanonicalValue(s));
    }
  }

  void _validateAll(
    V2Localizations l10n,
    FormSpec spec,
    FormAnswers answers,
    Map<String, dynamic> draft,
  ) {
    _errors.clear();
    for (final field in spec.fields) {
      if (!field.isActive(answers)) continue;
      if (_selectionError(l10n, field, answers[field.key])
          case final message?) {
        _errors[field.key] = message;
      }
      final raw = draft[field.key];
      if (raw != null) {
        final s = raw.toString().trim();
        final kind = field.kind.known;
        if (kind == FormFieldKind.number) {
          if (s.isNotEmpty &&
              (num.tryParse(s) == null || !num.tryParse(s)!.isFinite)) {
            _errors[field.key] = l10n.liveFormInvalidNumber;
          }
        } else if (kind == FormFieldKind.integer) {
          if (s.isNotEmpty && int.tryParse(s) == null) {
            _errors[field.key] = l10n.liveFormInvalidInteger;
          }
        }
      }
      if (!_errors.containsKey(field.key)) {
        final rule = brokenFormRule(field, answers[field.key]);
        if (rule != null) {
          final rules = switch (field.constraints?.value) {
            final Map<String, Object?> map => map,
            _ => const <String, Object?>{},
          };
          _errors[field.key] = switch (rule) {
            'required' => l10n.liveFormRequiredField,
            'minimum' => l10n.liveFormMinValue('${rules['minimum']}'),
            'maximum' => l10n.liveFormMaxValue('${rules['maximum']}'),
            'minLength' => l10n.liveFormMinLength('${rules['minLength']}'),
            'maxLength' => l10n.liveFormMaxLength('${rules['maxLength']}'),
            _ => l10n.liveFormInvalidFormat,
          };
        }
      }
    }
    final issues = spec.validate(answers);
    for (final issue in issues) {
      if (_errors.containsKey(issue.key)) continue;
      final msg = switch (issue.kind) {
        FormValidationKind.missingRequired => l10n.liveFormRequiredField,
        FormValidationKind.invalidAnswer => switch (spec.fields
            .firstWhere(
              (f) => f.key == issue.key,
              orElse: () => spec.fields.first,
            )
            .kind
            .known) {
          FormFieldKind.number => l10n.liveFormInvalidNumber,
          FormFieldKind.integer => l10n.liveFormInvalidInteger,
          _ => l10n.liveFormRefused,
        },
        _ => l10n.liveFormRefused,
      };
      _errors[issue.key] = msg;
    }
  }

  Future<void> _submit(
    V2Localizations l10n,
    FormSpec spec,
    Map<String, dynamic> draft,
  ) async {
    setState(() => _submitted = true);
    final answers = _buildAnswers(spec, draft);
    _validateAll(l10n, spec, answers, draft);
    if (_errors.isNotEmpty) {
      setState(() {});
      return;
    }
    await widget.live.replyToForm(request: widget.request, answers: answers);
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final request = widget.request;
    final spec = request.form;
    final l10n = context.v2L10n;
    final child = _child;
    final state = live.replyState(request.id, owner: child);
    final busy = state.busy;
    final enabled = live.canReplyForm(request) && !busy;
    final notice = formNoticeText(l10n, state);
    final draft = live.formDraft(request.id, owner: child);
    final scheme = Theme.of(context).colorScheme;
    final details = _details;
    final keyId = interactionKeyOf(live.session, request);

    // Build intermediate answers to evaluate dynamic conditional visibility
    final activeAnswers = spec != null
        ? _buildAnswers(spec, draft)
        : FormAnswers(const {});

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: details != null
                      ? RequestTitle(details: details)
                      : Text(
                          _title,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                ),
                if (child != null)
                  Chip(
                    padding: EdgeInsets.zero,
                    label: Text(
                      l10n.livePermissionChildBadge,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
              ],
            ),
            if (details != null) RequestBlocks(details: details, keyId: keyId),
            if (notice != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  notice,
                  key: const ValueKey('live-form-notice'),
                  style: TextStyle(
                    color: state.phase == SessionPermissionReplyPhase.refused
                        ? scheme.error
                        : scheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            if (spec != null) ...[
              const SizedBox(height: 8),
              for (final field in spec.fields)
                if (field.isActive(activeAnswers) && !field.hidden)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildField(
                      context,
                      _legible(field),
                      draft,
                      enabled,
                      l10n,
                    ),
                  ),
            ],
            if (details != null)
              RequestNotices(
                partial: details.partial,
                redacted: details.redacted,
                keyId: keyId,
              ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  key: ValueKey('form-dismiss-$keyId'),
                  onPressed: enabled
                      ? () => live.dismissForm(request: request)
                      : null,
                  child: Text(l10n.liveFormDismiss),
                ),
                if (spec != null || request.choices.isNotEmpty)
                  FilledButton(
                    key: ValueKey('form-submit-$keyId'),
                    onPressed: enabled && spec != null
                        ? () => _submit(l10n, spec, draft)
                        : null,
                    child: Text(l10n.liveFormSubmit),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Picks [value] alone, or nothing, in place of any typed answer.
  void _pickOne(FormField field, String? value) {
    _controllers[_customKey(field)]?.clear();
    _setDraft(field.key, value ?? _emptied(field));
  }

  /// [input] below its title and description, which wrap there; as the field's
  /// own label and helper they would be cut to one line. A screen reader hears
  /// them with the field, not apart from it.
  Widget _titled(FormField field, String label, Widget input) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(
        child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
      ),
      if (field.description case final description?)
        ExcludeSemantics(
          child: Text(
            description,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: 4),
      Semantics(label: [label, ?field.description].join('\n'), child: input),
    ],
  );

  /// One option of [field], or a typed answer where it takes one.
  Widget _singleChoice(
    FormField field,
    String label,
    Map<String, dynamic> draft,
    bool enabled,
    String? errorText,
    V2Localizations l10n,
  ) {
    final current =
        draft[field.key]?.toString() ?? _defaultRaw(field)?.toString();
    final predefined = field.options.any((o) => o.value == current);
    // Explained options are read before choosing, so a few of them stay in
    // sight and a long list waits behind a menu. Options with labels only are
    // chips, or a menu where the harness asks for a selection.
    final explained = field.options.any(
      (o) => formOptionDescription(o) != null,
    );
    final open = explained
        ? field.options.length <= 8
        : field.kind.known == FormFieldKind.string;
    final theme = Theme.of(context);
    return Column(
      key: ValueKey('form-field-${open ? '' : 'container-'}${field.key}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (open) Text(label, style: theme.textTheme.bodyMedium),
        // Above the field, where it is not cut to one line as a helper.
        if (field.description case final description?)
          Text(description, style: theme.textTheme.bodySmall),
        SizedBox(height: open ? 4 : 8),
        if (open)
          FormOptionList(
            fieldKey: field.key,
            options: field.options,
            selected: {if (predefined) ?current},
            multiple: false,
            onToggle: enabled
                ? (value, selected) => _pickOne(field, selected ? value : null)
                : null,
          )
        else
          FormOptionDropdown(
            fieldKey: field.key,
            options: field.options,
            selected: predefined ? current : null,
            label: label,
            hint: l10n.liveFormSelectOption,
            onChanged: enabled ? (value) => _pickOne(field, value) : null,
          ),
        if (field.acceptsCustom)
          _customAnswer(
            field,
            predefined ? '' : current ?? '',
            enabled,
            l10n,
            (text) => _setDraft(
              field.key,
              _typedAnswer(field, text) ?? _emptied(field),
            ),
          ),
        if (errorText != null) ...[
          const SizedBox(height: 4),
          Text(
            errorText,
            style: TextStyle(color: theme.colorScheme.error, fontSize: 12),
          ),
        ],
      ],
    );
  }

  Widget _customAnswer(
    FormField field,
    String initial,
    bool enabled,
    V2Localizations l10n,
    ValueChanged<String> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: TextFormField(
      key: ValueKey('form-field-${field.key}-custom'),
      controller: _controllerFor(_customKey(field), initial),
      enabled: enabled,
      minLines: 1,
      maxLines: 4,
      decoration: InputDecoration(
        labelText: l10n.liveFormCustomAnswer,
        border: const OutlineInputBorder(),
      ),
      onChanged: onChanged,
    ),
  );

  Widget _buildField(
    BuildContext context,
    FormField field,
    Map<String, dynamic> draft,
    bool enabled,
    V2Localizations l10n,
  ) {
    final kind = field.kind.known;
    final errorText = _submitted ? _errors[field.key] : null;
    final label = '${field.title ?? field.key}${field.required ? ' *' : ''}';

    switch (kind) {
      case FormFieldKind.string:
        if (field.options.isNotEmpty) {
          return _singleChoice(field, label, draft, enabled, errorText, l10n);
        }
        final currentVal =
            draft[field.key]?.toString() ??
            _defaultRaw(field)?.toString() ??
            '';
        final controller = _controllerFor(field.key, currentVal);
        return _titled(
          field,
          label,
          TextFormField(
            key: ValueKey('form-field-${field.key}'),
            controller: controller,
            enabled: enabled,
            decoration: InputDecoration(
              errorText: errorText,
              border: const OutlineInputBorder(),
            ),
            onChanged: (val) {
              widget.live.setFormFieldDraft(
                widget.request.id,
                field.key,
                val.isEmpty ? _emptied(field) : val,
                owner: _child,
              );
            },
          ),
        );

      case FormFieldKind.custom:
        final currentVal =
            draft[field.key]?.toString() ??
            _defaultRaw(field)?.toString() ??
            '';
        final controller = _controllerFor(field.key, currentVal);
        return _titled(
          field,
          label,
          TextFormField(
            key: ValueKey('form-field-${field.key}'),
            controller: controller,
            enabled: enabled,
            maxLines: 3,
            decoration: InputDecoration(
              errorText: errorText,
              border: const OutlineInputBorder(),
            ),
            onChanged: (val) {
              widget.live.setFormFieldDraft(
                widget.request.id,
                field.key,
                val.isEmpty ? _emptied(field) : val,
                owner: _child,
              );
            },
          ),
        );

      case FormFieldKind.secret:
        final currentVal =
            draft[field.key]?.toString() ??
            _defaultRaw(field)?.toString() ??
            '';
        final controller = _controllerFor(field.key, currentVal);
        final revealed = _revealedSecrets.contains(field.key);
        return _titled(
          field,
          label,
          TextFormField(
            key: ValueKey('form-field-${field.key}'),
            controller: controller,
            enabled: enabled,
            obscureText: !revealed,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              errorText: errorText,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                key: ValueKey('form-secret-toggle-${field.key}'),
                icon: Icon(
                  revealed ? Symbols.visibility_off : Symbols.visibility,
                ),
                tooltip: l10n.liveFormSecretToggle,
                onPressed: () {
                  setState(() {
                    if (revealed) {
                      _revealedSecrets.remove(field.key);
                    } else {
                      _revealedSecrets.add(field.key);
                    }
                  });
                },
              ),
            ),
            onChanged: (val) {
              widget.live.setFormFieldDraft(
                widget.request.id,
                field.key,
                val.isEmpty ? _emptied(field) : val,
                owner: _child,
              );
            },
          ),
        );

      case FormFieldKind.number:
      case FormFieldKind.integer:
        final currentVal =
            draft[field.key]?.toString() ??
            _defaultRaw(field)?.toString() ??
            '';
        final controller = _controllerFor(field.key, currentVal);
        final isInt = kind == FormFieldKind.integer;
        return _titled(
          field,
          label,
          TextFormField(
            key: ValueKey('form-field-${field.key}'),
            controller: controller,
            enabled: enabled,
            keyboardType: TextInputType.numberWithOptions(
              decimal: !isInt,
              signed: true,
            ),
            decoration: InputDecoration(
              errorText: errorText,
              border: const OutlineInputBorder(),
            ),
            onChanged: (val) {
              if (val.isEmpty) {
                widget.live.setFormFieldDraft(
                  widget.request.id,
                  field.key,
                  _emptied(field),
                  owner: _child,
                );
                return;
              }
              final parsed = isInt ? int.tryParse(val) : num.tryParse(val);
              widget.live.setFormFieldDraft(
                widget.request.id,
                field.key,
                parsed ?? val,
                owner: _child,
              );
            },
          ),
        );

      case FormFieldKind.boolean:
        final currentVal = draft[field.key] is bool
            ? draft[field.key] as bool
            : (_defaultRaw(field) as bool? ?? false);
        return SwitchListTile(
          key: ValueKey('form-field-${field.key}'),
          title: Text(label),
          subtitle: field.description != null ? Text(field.description!) : null,
          value: currentVal,
          onChanged: enabled
              ? (val) {
                  widget.live.setFormFieldDraft(
                    widget.request.id,
                    field.key,
                    val,
                    owner: _child,
                  );
                }
              : null,
        );

      case FormFieldKind.singleSelect:
        return _singleChoice(field, label, draft, enabled, errorText, l10n);

      case FormFieldKind.multiSelect:
        final picked = _picked(field, draft);
        final typed = _typedBeside(field, draft);
        final options = [
          ...field.options,
          // An answer the form came with that is none of its options.
          for (final value in picked)
            if (!field.options.any((option) => option.value == value))
              FormOption(value: value, label: value),
        ];
        return Column(
          key: ValueKey('form-field-${field.key}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodyMedium),
            if (field.description != null)
              Text(
                field.description!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 4),
            FormOptionList(
              fieldKey: field.key,
              options: options,
              selected: {
                for (final option in options)
                  if (picked.contains(option.value) || option.value == typed)
                    option.value,
              },
              multiple: true,
              onToggle: enabled
                  ? (value, selected) {
                      if (!selected && value == typed) {
                        _controllers[_customKey(field)]?.clear();
                        _setDraft(_customKey(field), null);
                      }
                      _setDraft(field.key, [
                        for (final v in picked)
                          if (v != value) v,
                        if (selected) value,
                      ]);
                    }
                  : null,
            ),
            if (field.acceptsCustom)
              _customAnswer(
                field,
                draft[_customKey(field)]?.toString() ?? '',
                enabled,
                l10n,
                (text) => _setDraft(
                  _customKey(field),
                  text.trim().isEmpty ? null : text,
                ),
              ),
            if (errorText != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  errorText,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        );

      case FormFieldKind.externalLink:
        final url = field.externalUrl;
        final page = url == null ? null : Uri.tryParse(url);
        final open = OutlinedButton.icon(
          key: ValueKey('form-field-${field.key}'),
          icon: const Icon(Symbols.open_in_new),
          label: Text(field.title ?? l10n.liveFormOpenLink),
          onPressed:
              page != null &&
                  page.host.isNotEmpty &&
                  page.userInfo.isEmpty &&
                  (page.isScheme('https') || page.isScheme('http'))
              ? () => unawaited(launchUrl(page))
              : null,
        );
        // Where it leads is seen before it is opened.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            open,
            if (url != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _shown(url),
                  textDirection: TextDirection.ltr,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        );

      case null:
        return const SizedBox.shrink();
    }
  }
}
