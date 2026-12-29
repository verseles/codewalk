import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/projection_json.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

const _maxBytes = 256 * 1024;
const _maxNodes = 5000;
const _maxDepth = 64;
const _maxFields = 100;
const _maxOptions = 200;

const _text = {'text', 'email', 'url', 'tel', 'search', 'password'};
const _numbers = {'number', 'range'};
const _ignored = {'submit', 'button', 'reset', 'image'};

/// The HTML form of a question as canonical fields. Its markup is only read:
/// nothing in it runs or is fetched.
final class OmpForm {
  OmpForm._(this.title, this.spec, this._checked);
  final String title;
  final FormSpec spec;

  /// The value each lone checkbox sends.
  final Map<String, String> _checked;

  /// What omp receives. Every control is named, since omp takes a missing one
  /// as empty and not as its default.
  Json encode(FormAnswers answers) => {
    for (final field in spec.fields)
      field.key: ?_value(field, answers[field.key]),
  };

  Object? _value(FormField field, FormAnswer? answer) =>
      switch (field.kind.known) {
        FormFieldKind.boolean =>
          answer is BooleanAnswer && answer.value ? _checked[field.key] : null,
        FormFieldKind.multiSelect => answer?.toJson() ?? const <String>[],
        FormFieldKind.string || FormFieldKind.secret => answer?.toJson() ?? '',
        _ => answer?.toJson(),
      };

  /// The title of a form that may not be mappable.
  static String? titleOf(String source) =>
      utf8.encode(source).length > _maxBytes
      ? null
      : _title(html.parseFragment(source));

  /// Null when a control has no faithful counterpart.
  static OmpForm? parse(String source) {
    if (utf8.encode(source).length > _maxBytes) return null;
    final root = html.parseFragment(source).querySelector('form');
    if (root == null || !_bounded(root)) return null;
    if (root.querySelector('booldeck, card, object, iframe') != null) {
      return null;
    }
    final groups = <String, List<Element>>{};
    for (final control in root.querySelectorAll('input, select, textarea')) {
      final type = _type(control);
      if (type == 'hidden' || _ignored.contains(type)) continue;
      if (control.attributes.containsKey('disabled')) continue;
      final name = nonempty(control.attributes['name']);
      if (name == null) return null;
      (groups[name] ??= []).add(control);
    }
    if (groups.isEmpty || groups.length > _maxFields) return null;
    final checked = <String, String>{};
    final fields = <FormField>[];
    try {
      for (final MapEntry(key: name, value: controls) in groups.entries) {
        final field = _field(name, controls, checked);
        if (field == null) return null;
        fields.add(field);
      }
      return OmpForm._(_title(root) ?? '', FormSpec(fields: fields), checked);
    } on ArgumentError {
      // Two options with one value, or a default that is not an option.
      return null;
    }
  }

  static bool _bounded(Element root) {
    var nodes = 0;
    final open = <(Node, int)>[(root, 0)];
    while (open.isNotEmpty) {
      final (node, depth) = open.removeLast();
      if (++nodes > _maxNodes || depth > _maxDepth) return false;
      for (final child in node.nodes) {
        open.add((child, depth + 1));
      }
    }
    return true;
  }

  static String _type(Element control) => control.localName == 'input'
      ? (control.attributes['type'] ?? 'text').toLowerCase()
      : control.localName!;

  static FormField? _field(
    String name,
    List<Element> controls,
    Map<String, String> checked,
  ) {
    final first = controls.first, type = _type(first);
    final choice = type == 'radio' || type == 'checkbox';
    if (controls.length > _maxOptions ||
        controls.any((c) => _type(c) != type) ||
        (!choice && controls.length > 1)) {
      return null;
    }
    final required = controls.any((c) => c.attributes.containsKey('required'));
    if (type == 'checkbox' && controls.length == 1) {
      checked[name] = first.attributes['value'] ?? 'on';
      return FormField(
        key: name,
        kind: const OpenValue.known(FormFieldKind.boolean),
        title: _label(first) ?? name,
        required: required,
        defaultAnswer: BooleanAnswer(first.attributes.containsKey('checked')),
        constraints: required ? CanonicalValue({'const': true}) : null,
      );
    }
    if (choice || type == 'select') {
      final choices = choice ? controls : first.querySelectorAll('option');
      if (choices.isEmpty ||
          choices.length > _maxOptions ||
          choices.any((o) => o.attributes.containsKey('disabled'))) {
        return null;
      }
      final many =
          type == 'checkbox' || first.attributes.containsKey('multiple');
      // omp takes one value, not a list, from a list of a single option.
      if (many && choices.length < 2) return null;
      String value(Element o) => o.attributes['value'] ?? _clean(o) ?? 'on';
      final options = [
        for (final o in choices)
          FormOption(
            value: value(o),
            label: (choice ? _label(o) : _clean(o)) ?? value(o),
          ),
      ];
      final chosen = [
        for (final o in choices)
          if (o.attributes.containsKey(choice ? 'checked' : 'selected'))
            value(o),
      ];
      // A browser preselects the first option of a plain list.
      if (!choice && !many && chosen.isEmpty) chosen.add(value(choices.first));
      return FormField(
        key: name,
        kind: OpenValue.known(
          many ? FormFieldKind.multiSelect : FormFieldKind.singleSelect,
        ),
        title: (choice ? _legend(first) : _label(first)) ?? name,
        required: required,
        acceptsCustom:
            choice &&
            options.length > 1 &&
            !options.any((o) => o.label.toLowerCase() == 'other'),
        options: options,
        defaultAnswer: many
            ? MultiSelectAnswer(chosen)
            : chosen.isEmpty
            ? null
            : SingleSelectAnswer(chosen.last),
      );
    }
    final number = _numbers.contains(type);
    if (!number && type != 'textarea' && !_text.contains(type)) return null;
    final initial = type == 'textarea' ? first.text : first.attributes['value'];
    final parsed = num.tryParse(initial ?? '');
    num? limit(String key) => num.tryParse(first.attributes[key] ?? '');
    final secret = type == 'password';
    final rawPattern = nonempty(first.attributes['pattern']);
    if (rawPattern != null && !isSafeFormPattern(rawPattern)) return null;
    final rules = {
      if (number) ...{'minimum': ?limit('min'), 'maximum': ?limit('max')},
      if (!number) ...{
        'minLength': ?limit('minlength'),
        'maxLength': ?limit('maxlength'),
        'pattern': ?rawPattern,
        if (type == 'email' || type == 'url') 'format': type,
      },
    };
    return FormField(
      key: name,
      kind: OpenValue.known(
        number
            ? FormFieldKind.number
            : secret
            ? FormFieldKind.secret
            : FormFieldKind.string,
      ),
      title: _label(first) ?? name,
      description: nonempty(first.attributes['placeholder']),
      required: required,
      defaultAnswer: number
          ? (parsed == null || !parsed.isFinite ? null : NumberAnswer(parsed))
          : initial == null || initial.isEmpty
          ? null
          : secret
          ? SecretAnswer(initial)
          : StringAnswer(initial),
      constraints: rules.isEmpty ? null : CanonicalValue(rules),
    );
  }

  static String? _clean(Node node) {
    final text = (node.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? null : safeText(text, 400);
  }

  static String? _legend(Element control) {
    for (Element? at = control.parent; at != null; at = at.parent) {
      if (at.localName != 'fieldset') continue;
      final legend = at.querySelector('legend');
      return legend == null ? null : _clean(legend);
    }
    return null;
  }

  static String? _label(Element control) {
    for (Element? at = control.parent; at != null; at = at.parent) {
      if (at.localName != 'label') continue;
      final copy = at.clone(true);
      for (final inner in copy.querySelectorAll('select, textarea')) {
        inner.remove();
      }
      return _clean(copy);
    }
    final id = control.id;
    if (id.isEmpty) return null;
    Element root = control;
    while (root.parent != null) {
      root = root.parent!;
    }
    for (final label in root.querySelectorAll('label')) {
      if (label.attributes['for'] == id) return _clean(label);
    }
    return null;
  }

  static String? _title(Node root) {
    final nodes = root is Element
        ? root.querySelectorAll('h1, h2, h3, p, legend')
        : (root as DocumentFragment).querySelectorAll('h1, h2, h3, p, legend');
    for (final node in nodes) {
      if (node.querySelector('input, select, textarea') != null) continue;
      if (_clean(node) case final text?) return text;
    }
    return null;
  }
}
