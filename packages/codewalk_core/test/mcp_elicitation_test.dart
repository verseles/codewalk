import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('every simple field of an MCP form is shown, in its order', () {
    final form = mcpFormSpec(
      {
        'type': 'object',
        'required': ['name'],
        'properties': {
          'size': {
            'type': 'string',
            'oneOf': [
              {'const': 's', 'title': 'Small'},
              {'const': 'l', 'title': 'Large'},
            ],
          },
          'name': {'type': 'string', 'title': 'Name', 'description': 'Yours'},
          'age': {'type': 'integer', 'default': 30},
          'ok': {'type': 'boolean', 'default': 'yes'},
          'color': {
            'type': 'string',
            'enum': ['r', 'g'],
            'enumNames': ['Red', 'Green'],
            'default': 'g',
          },
          'tags': {
            'type': 'array',
            'minItems': 1,
            'items': {
              'type': 'string',
              'enum': ['a', 'b'],
            },
          },
        },
      },
      order: ['name', 'age', 'gone'],
    )!;
    expect(
      [for (final field in form.fields) (field.key, field.kind.known)],
      [
        ('name', FormFieldKind.string),
        ('age', FormFieldKind.integer),
        ('size', FormFieldKind.singleSelect),
        ('ok', FormFieldKind.boolean),
        ('color', FormFieldKind.singleSelect),
        ('tags', FormFieldKind.multiSelect),
      ],
    );
    FormField field(String key) =>
        form.fields.singleWhere((field) => field.key == key);
    expect(field('name').required, isTrue);
    expect(field('size').options.last.label, 'Large');
    expect(field('color').options.first.label, 'Red');
    expect(field('color').defaultAnswer?.toJson(), 'g');
    expect(field('age').defaultAnswer?.toJson(), 30);
    // A suggestion that does not fit is left out.
    expect(field('ok').defaultAnswer, isNull);
    expect(field('tags').constraints?.value, {'minItems': 1});
    expect(
      mcpFormContent(
        form,
        FormAnswers({
          'name': const StringAnswer('Ann'),
          'tags': MultiSelectAnswer(const ['a']),
        }),
      ),
      {
        'name': 'Ann',
        'tags': ['a'],
      },
    );
  });

  test('what no field can show is not half shown', () {
    for (final value in [
      {'type': 'object'},
      {'type': 'array'},
      'text',
    ]) {
      expect(
        mcpFormSpec({
          'properties': {'deep': value},
        }),
        isNull,
      );
    }
    expect(mcpFormSpec('text'), isNull);
    expect(mcpFormSpec({'properties': 1}), isNull);
    for (final url in [
      'javascript:alert(1)',
      'file:///etc/passwd',
      'https://ok.example@evil.example/',
      '',
      3,
    ]) {
      expect(mcpLinkSpec(url), isNull);
    }
    final link = mcpLinkSpec('https://example.com/auth')!;
    expect(link.fields.single.externalUrl, 'https://example.com/auth');
    expect(mcpFormContent(link, FormAnswers(const {})), isEmpty);
  });
}
