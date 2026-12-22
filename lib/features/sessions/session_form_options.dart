import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide FormField;

/// What [option] says beyond its label; null when that is nothing.
String? formOptionDescription(FormOption option) {
  final text = option.description?.trim() ?? '';
  return text.isEmpty || text == option.label.trim() ? null : text;
}

TextStyle? _secondary(BuildContext context) => Theme.of(context)
    .textTheme
    .bodySmall
    ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

/// The options of a field shown all at once: chips when labels are all there
/// is, else rows with each description whole under its label.
class FormOptionList extends StatelessWidget {
  const FormOptionList({
    super.key,
    required this.fieldKey,
    required this.options,
    required this.selected,
    required this.multiple,
    required this.onToggle,
  });

  final String fieldKey;
  final List<FormOption> options;
  final Set<String> selected;

  /// Whether several options can be selected together.
  final bool multiple;

  /// Null while the form cannot be answered.
  final void Function(String value, bool selected)? onToggle;

  Key _key(FormOption option) =>
      ValueKey('form-option-$fieldKey-${option.value}');

  @override
  Widget build(BuildContext context) {
    final onToggle = this.onToggle;
    if (options.every((option) => formOptionDescription(option) == null)) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final option in options)
            if (multiple)
              FilterChip(
                key: _key(option),
                label: Text(option.label),
                selected: selected.contains(option.value),
                onSelected: onToggle == null
                    ? null
                    : (on) => onToggle(option.value, on),
              )
            else
              ChoiceChip(
                key: _key(option),
                label: Text(option.label),
                selected: selected.contains(option.value),
                onSelected: onToggle == null
                    ? null
                    : (on) => onToggle(option.value, on),
              ),
        ],
      );
    }
    Widget? subtitle(FormOption option) =>
        switch (formOptionDescription(option)) {
          final text? => Text(text, style: _secondary(context)),
          null => null,
        };
    if (multiple) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            CheckboxListTile(
              key: _key(option),
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(option.label),
              subtitle: subtitle(option),
              value: selected.contains(option.value),
              onChanged: onToggle == null
                  ? null
                  : (on) => onToggle(option.value, on ?? false),
            ),
        ],
      );
    }
    final current = selected.firstOrNull;
    return RadioGroup<String>(
      groupValue: current,
      onChanged: (value) {
        // A second tap on the selected option takes it back.
        final option = value ?? current;
        if (option != null) onToggle?.call(option, value != null);
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            RadioListTile<String>(
              key: _key(option),
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              toggleable: true,
              enabled: onToggle != null,
              value: option.value,
              title: Text(option.label),
              subtitle: subtitle(option),
            ),
        ],
      ),
    );
  }
}

/// The options of a field behind a menu: each description shows whole in the
/// open menu, and the chosen one's below the closed field.
class FormOptionDropdown extends StatelessWidget {
  const FormOptionDropdown({
    super.key,
    required this.fieldKey,
    required this.options,
    required this.selected,
    required this.label,
    required this.hint,
    required this.onChanged,
  });

  final String fieldKey;
  final List<FormOption> options;

  /// The chosen option's value; null when none of [options] is chosen.
  final String? selected;
  final String label;
  final String hint;

  /// Null while the form cannot be answered.
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final chosen = options
        .where((option) => option.value == selected)
        .firstOrNull;
    final description = chosen == null ? null : formOptionDescription(chosen);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('form-field-$fieldKey'),
          initialValue: chosen?.value,
          isExpanded: true,
          // Each entry of the menu is as tall as its text.
          itemHeight: null,
          hint: Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis),
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
          selectedItemBuilder: (_) => [
            for (final option in options)
              Text(option.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
          items: [
            for (final option in options)
              DropdownMenuItem(
                value: option.value,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(option.label),
                      if (formOptionDescription(option) case final text?)
                        Text(text, style: _secondary(context)),
                    ],
                  ),
                ),
              ),
          ],
          onChanged: onChanged,
        ),
        if (description != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 4, start: 12),
            child: Text(
              description,
              key: ValueKey('form-field-$fieldKey-description'),
              style: _secondary(context),
            ),
          ),
      ],
    );
  }
}
