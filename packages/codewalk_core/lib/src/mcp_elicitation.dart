import 'credential_text.dart';
import 'forms.dart';
import 'values.dart';

/// The form an MCP server asks the person to fill in, in the part of JSON
/// Schema that MCP allows: a flat object of simple values. Null when it holds
/// something no field can show, so that it is refused instead of half shown.
///
/// [order] names the properties in the order the server wrote them, where the
/// harness tells it apart.
FormSpec? mcpFormSpec(Object? schema, {Object? order}) {
  final root = _object(schema);
  if (schema != null && schema is! Map<String, Object?>) return null;
  if (root['type'] != null && root['type'] != 'object') return null;
  final listed = root['properties'];
  if (listed != null && listed is! Map<String, Object?>) return null;
  final properties = _object(listed);
  final required = _list(root['required']);
  final keys = {
    for (final key in _list(order))
      if (key is String && properties.containsKey(key)) key,
    ...properties.keys,
  };
  final fields = <FormField>[];
  for (final key in keys) {
    final field = _field(key, properties[key], required.contains(key));
    if (field == null) return null;
    fields.add(field);
  }
  return FormSpec(fields: fields);
}

/// The page an MCP server asks the person to visit; null when [url] is not a
/// web address, or names an account before its host, which would hide it.
FormSpec? mcpLinkSpec(Object? url) {
  final uri = url is String ? Uri.tryParse(url) : null;
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  return FormSpec(
    fields: [
      FormField(
        key: 'url',
        kind: const OpenValue.known(FormFieldKind.externalLink),
        externalUrl: uri.toString(),
      ),
    ],
  );
}

/// What the server gets of [answers]. A page that was visited has no answer.
Map<String, Object?> mcpFormContent(FormSpec form, FormAnswers answers) => {
  for (final field in form.fields)
    if (field.kind.known != FormFieldKind.externalLink)
      field.key: ?answers[field.key]?.toJson(),
};

FormField? _field(String key, Object? value, bool required) {
  if (value is! Map<String, Object?>) return null;
  final items = _object(value['items']);
  final many = value['type'] == 'array';
  final options = _options(many ? items : value);
  final kind = switch (value['type']) {
    'array' when options.isNotEmpty => FormFieldKind.multiSelect,
    'string' || null when options.isNotEmpty => FormFieldKind.singleSelect,
    'string' => FormFieldKind.string,
    'number' => FormFieldKind.number,
    'integer' => FormFieldKind.integer,
    'boolean' => FormFieldKind.boolean,
    _ => null,
  };
  if (kind == null) return null;
  final bounds = {
    for (final name in const ['minItems', 'maxItems'])
      if (value[name] case final int bound when many) name: bound,
  };
  return FormField(
    key: key,
    kind: OpenValue.known(kind),
    title: _safe(_text(value['title']) ?? key, 500),
    description: switch (_text(value['description'])) {
      final text? => _safe(text, 2000),
      null => null,
    },
    required: required,
    options: [
      for (final MapEntry(:key, :value) in options.entries)
        FormOption(value: key, label: _safe(value, 500)),
    ],
    defaultAnswer: _default(kind, value['default'], options.keys.toSet()),
    constraints: bounds.isEmpty ? null : CanonicalValue(bounds),
  );
}

/// The choices of [schema], as value and label, in either of the ways MCP
/// writes them.
Map<String, String> _options(Map<String, Object?> schema) {
  final titled = {
    for (final one in [..._list(schema['oneOf']), ..._list(schema['anyOf'])])
      if (one case {'const': final String value} when value.isNotEmpty)
        value: _text(_object(one)['title']) ?? value,
  };
  if (titled.isNotEmpty) return titled;
  final names = _list(schema['enumNames']);
  return {
    for (final (i, value) in _list(schema['enum']).indexed)
      if (value is String)
        value: (i < names.length ? _text(names[i]) : null) ?? value,
  };
}

/// What the server suggests, when it fits the field.
FormAnswer? _default(FormFieldKind kind, Object? value, Set<String> options) =>
    switch ((kind, value)) {
      (FormFieldKind.string, final String text) => StringAnswer(text),
      (FormFieldKind.boolean, final bool on) => BooleanAnswer(on),
      (FormFieldKind.integer, final int number) => IntegerAnswer(number),
      (FormFieldKind.number, final num number) when number.isFinite =>
        NumberAnswer(number),
      (FormFieldKind.singleSelect, final String one)
          when options.contains(one) =>
        SingleSelectAnswer(one),
      (FormFieldKind.multiSelect, final List<Object?> some)
          when some.every(options.contains) =>
        MultiSelectAnswer(some.cast<String>()),
      _ => null,
    };

Map<String, Object?> _object(Object? value) =>
    value is Map<String, Object?> ? value : const {};

List<Object?> _list(Object? value) => value is List<Object?> ? value : const [];

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

String _safe(String text, int limit) {
  if (text.length <= limit) return redactCredentialText(text);
  var end = limit;
  if ((text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return redactCredentialSlice(text, 0, end);
}
