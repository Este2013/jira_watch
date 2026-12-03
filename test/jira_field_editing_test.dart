import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';

EditableFieldMeta meta({
  String id = 'f',
  String? type,
  String? items,
  String? system,
  String? custom,
  List<String> operations = const ['set'],
  List<Map<String, dynamic>> allowedValues = const [],
  bool required = false,
  bool hasDefaultValue = false,
}) => EditableFieldMeta(
  id: id,
  name: id,
  schemaType: type,
  schemaItems: items,
  schemaSystem: system,
  schemaCustom: custom,
  operations: operations,
  allowedValues: allowedValues,
  required: required,
  hasDefaultValue: hasDefaultValue,
);

const _choices = [
  {'id': '1', 'name': 'High'},
  {'id': '2', 'name': 'Low'},
];

void main() {
  group('parseEditMeta', () {
    test('reads every field with its schema, operations and allowed values', () {
      final parsed = parseEditMeta({
        'fields': {
          'summary': {
            'required': true,
            'schema': {'type': 'string', 'system': 'summary'},
            'name': 'Summary',
            'operations': ['set'],
          },
          'priority': {
            'required': false,
            'schema': {'type': 'priority', 'system': 'priority'},
            'name': 'Priority',
            'operations': ['set'],
            'allowedValues': _choices,
          },
        },
      });

      expect(parsed.keys, {'summary', 'priority'});
      expect(parsed['summary']!.name, 'Summary');
      expect(parsed['summary']!.required, isTrue);
      expect(parsed['summary']!.kind, FieldEditorKind.text);
      expect(parsed['priority']!.allowedValues, hasLength(2));
      expect(parsed['priority']!.kind, FieldEditorKind.option);
    });

    test('degrades to nothing rather than throwing on junk', () {
      expect(parseEditMeta({}), isEmpty);
      expect(parseEditMeta({'fields': 'nope'}), isEmpty);
      expect(
        parseEditMeta({
          'fields': {'x': 'not a map'},
        }),
        isEmpty,
      );
    });

    test('a field without a name falls back to its key', () {
      final parsed = parseEditMeta({
        'fields': {
          'customfield_1': {
            'schema': {'type': 'string'},
          },
        },
      });
      expect(parsed['customfield_1']!.name, 'customfield_1');
    });
  });

  group('classifyEditableField', () {
    test('plain strings are single-line text', () {
      expect(meta(type: 'string', system: 'summary').kind, FieldEditorKind.text);
      expect(meta(type: 'string', custom: 'com.atlassian.jira.plugin.system.customfieldtypes:textfield').kind, FieldEditorKind.text);
      expect(meta(type: 'string', custom: 'com.atlassian.jira.plugin.system.customfieldtypes:url').kind, FieldEditorKind.text);
    });

    test('documents are rich text, whatever the schema says about strings', () {
      expect(meta(type: 'string', system: 'description').kind, FieldEditorKind.richText);
      expect(meta(type: 'string', system: 'environment').kind, FieldEditorKind.richText);
      expect(meta(type: 'string', custom: 'com.atlassian.jira.plugin.system.customfieldtypes:textarea').kind, FieldEditorKind.richText);
      expect(FieldEditorKind.richText.isEditable, isTrue);
      expect(FieldEditorKind.richText.opensInPopover, isFalse, reason: 'a document is edited in place, at full width');
      expect(FieldEditorKind.text.opensInPopover, isTrue);
      expect(FieldEditorKind.unsupported.opensInPopover, isFalse);
    });

    test('numbers, dates and users', () {
      expect(meta(type: 'number').kind, FieldEditorKind.number);
      expect(meta(type: 'date').kind, FieldEditorKind.date);
      expect(meta(type: 'datetime').kind, FieldEditorKind.dateTime);
      expect(meta(type: 'user', system: 'assignee').kind, FieldEditorKind.user);
      expect(meta(type: 'array', items: 'user').kind, FieldEditorKind.userList);
    });

    test('a single choice needs something to choose from', () {
      for (final type in ['priority', 'option', 'resolution', 'version', 'component', 'securitylevel']) {
        expect(
          meta(type: type, allowedValues: _choices).kind,
          FieldEditorKind.option,
          reason: type,
        );
        expect(meta(type: type).kind, FieldEditorKind.unsupported, reason: '$type with no allowed values');
      }
    });

    test('a list of choices needs something to choose from', () {
      for (final items in ['option', 'version', 'component']) {
        expect(
          meta(type: 'array', items: items, allowedValues: _choices).kind,
          FieldEditorKind.optionList,
          reason: items,
        );
        expect(
          meta(type: 'array', items: items).kind,
          FieldEditorKind.unsupported,
          reason: '$items with no allowed values',
        );
      }
    });

    test('labels are told apart from other string arrays', () {
      expect(meta(type: 'array', items: 'string', system: 'labels', operations: ['add', 'set', 'remove']).kind, FieldEditorKind.labels);
      expect(meta(type: 'array', items: 'string', custom: 'com.atlassian.jira.plugin.system.customfieldtypes:labels').kind, FieldEditorKind.labels);
      expect(
        meta(type: 'array', items: 'string').kind,
        FieldEditorKind.unsupported,
        reason: 'an unknown string array could mean anything',
      );
    });

    test('anything unrecognised is left alone rather than guessed at', () {
      expect(
        meta(type: 'option-with-child', allowedValues: _choices).kind,
        FieldEditorKind.unsupported,
        reason: 'cascading select',
      );
      expect(meta(type: 'team').kind, FieldEditorKind.unsupported);
      expect(meta(type: 'array', items: 'json', custom: 'com.pyxis.greenhopper.jira:gh-sprint').kind, FieldEditorKind.unsupported);
      expect(
        meta(type: 'issuetype', allowedValues: _choices).kind,
        FieldEditorKind.unsupported,
        reason: 'changing type is not a field edit',
      );
      expect(meta(type: 'project').kind, FieldEditorKind.unsupported);
      expect(meta().kind, FieldEditorKind.unsupported, reason: 'no schema at all');
    });

    test('a field that cannot be set, only added to, is not inline-editable', () {
      expect(meta(type: 'comments-page', operations: ['add', 'edit', 'remove']).kind, FieldEditorKind.unsupported);
      expect(meta(type: 'string', operations: ['add']).kind, FieldEditorKind.unsupported);
    });

    test('a field listed without any operations is taken as settable', () {
      // Transition screens list their fields without operations.
      expect(meta(type: 'number', operations: const []).kind, FieldEditorKind.number);
    });
  });

  group('encodeFieldValue', () {
    test('text is trimmed, and blank text clears the field', () {
      expect(encodeFieldValue(FieldEditorKind.text, '  Fix the thing  '), 'Fix the thing');
      expect(encodeFieldValue(FieldEditorKind.text, '   '), isNull);
    });

    test('null clears any field', () {
      for (final kind in FieldEditorKind.values.where((k) => k.isEditable)) {
        expect(encodeFieldValue(kind, null), isNull, reason: '$kind');
      }
    });

    test('choices and users are sent back as references, not their whole maps', () {
      expect(encodeFieldValue(FieldEditorKind.option, {'id': '3', 'name': 'Major', 'iconUrl': 'x'}), {'id': '3'});
      expect(encodeFieldValue(FieldEditorKind.option, {'id': 3, 'value': 'Yes'}), {'id': '3'}, reason: 'ids always go out as strings');
      expect(
        encodeFieldValue(FieldEditorKind.optionList, [
          {'id': '1', 'name': 'UI'},
          {'id': '2', 'name': 'API'},
        ]),
        [
          {'id': '1'},
          {'id': '2'},
        ],
      );
      expect(encodeFieldValue(FieldEditorKind.user, {'accountId': 'abc', 'displayName': 'Someone', 'emailAddress': 'x@y.z'}), {'accountId': 'abc'});
      expect(
        encodeFieldValue(FieldEditorKind.userList, [
          {'accountId': 'a'},
          {'accountId': 'b', 'displayName': 'B'},
        ]),
        [
          {'accountId': 'a'},
          {'accountId': 'b'},
        ],
      );
    });

    test('an empty list clears a list field rather than being dropped', () {
      expect(encodeFieldValue(FieldEditorKind.optionList, []), isEmpty);
      expect(encodeFieldValue(FieldEditorKind.labels, []), isEmpty);
    });

    test('labels, numbers and dates', () {
      expect(encodeFieldValue(FieldEditorKind.labels, ['bug', 'ui']), ['bug', 'ui']);
      expect(encodeFieldValue(FieldEditorKind.number, 3.5), 3.5);
      expect(encodeFieldValue(FieldEditorKind.date, DateTime(2026, 3, 7)), '2026-03-07');
    });

    test('rich text is sent as the document itself', () {
      final document = {'type': 'doc', 'version': 1, 'content': <Object>[]};
      expect(encodeFieldValue(FieldEditorKind.richText, document), same(document));
    });

    test('a kind with no editor refuses rather than sending something wrong', () {
      expect(() => encodeFieldValue(FieldEditorKind.unsupported, 'x'), throwsArgumentError);
    });
  });

  group('decodeFieldValue', () {
    test('round-trips through encodeFieldValue for every editable kind', () {
      final samples = <FieldEditorKind, Object>{
        FieldEditorKind.text: 'Hello',
        FieldEditorKind.number: 7,
        FieldEditorKind.option: {'id': '1', 'name': 'High'},
        FieldEditorKind.optionList: [
          {'id': '1', 'name': 'UI'},
        ],
        FieldEditorKind.labels: ['a', 'b'],
        FieldEditorKind.user: {'accountId': 'abc', 'displayName': 'A'},
        FieldEditorKind.userList: [
          {'accountId': 'abc'},
        ],
      };
      samples.forEach((kind, raw) {
        expect(encodeFieldValue(kind, decodeFieldValue(kind, raw)), encodeFieldValue(kind, raw), reason: '$kind');
      });
    });

    test('dates come back as dates', () {
      expect(decodeFieldValue(FieldEditorKind.date, '2026-03-07'), DateTime(2026, 3, 7));
      final dateTime = decodeFieldValue(FieldEditorKind.dateTime, '2026-03-07T10:30:00.000+0000') as DateTime;
      expect(dateTime.toUtc(), DateTime.utc(2026, 3, 7, 10, 30));
    });

    test('rich text starts from the document, and from nothing when it is not one', () {
      final document = {'type': 'doc', 'version': 1, 'content': <Object>[]};
      expect(decodeFieldValue(FieldEditorKind.richText, document), document);
      expect(decodeFieldValue(FieldEditorKind.richText, 'plain text from an old API'), isNull);
    });

    test('an unexpected shape starts the editor empty instead of throwing', () {
      expect(decodeFieldValue(FieldEditorKind.option, 'not a map'), isNull);
      expect(decodeFieldValue(FieldEditorKind.optionList, 'not a list'), isNull);
      expect(decodeFieldValue(FieldEditorKind.date, 'not a date'), isNull);
      expect(decodeFieldValue(FieldEditorKind.number, 'abc'), isNull);
    });
  });

  group('helpers', () {
    test('optionLabel prefers value, then name, then id', () {
      expect(optionLabel({'id': '1', 'value': 'Yes', 'name': 'ignored'}), 'Yes');
      expect(optionLabel({'id': '1', 'name': 'High'}), 'High');
      expect(optionLabel({'id': '1'}), '1');
    });

    test('sameOption compares by id across differently shaped maps', () {
      expect(sameOption({'id': '1', 'name': 'High', 'iconUrl': 'x'}, {'id': 1}), isTrue);
      expect(sameOption({'id': '1'}, {'id': '2'}), isFalse);
      expect(sameOption(null, {'id': '1'}), isFalse);
    });

    test('sameUser needs an accountId on both sides', () {
      expect(sameUser({'accountId': 'a'}, {'accountId': 'a', 'displayName': 'A'}), isTrue);
      expect(sameUser({'displayName': 'A'}, {'displayName': 'A'}), isFalse);
    });

    test('splitLabels separates on whitespace, as Jira does', () {
      expect(splitLabels('  bug   ui\tregression '), ['bug', 'ui', 'regression']);
      expect(splitLabels('   '), isEmpty);
    });

    test('formatJiraDateTime writes the offset as +hhmm', () {
      final utc = DateTime.utc(2026, 3, 7, 9, 5, 2, 30);
      expect(formatJiraDateTime(utc), '2026-03-07T09:05:02.030+0000');

      final local = DateTime(2026, 3, 7, 9, 5);
      final formatted = formatJiraDateTime(local);
      expect(formatted, startsWith('2026-03-07T09:05:00.000'));
      expect(formatted, matches(RegExp(r'[+-]\d{4}$')));
      expect(DateTime.parse(formatted).isAtSameMomentAs(local), isTrue, reason: 'reads back as the same instant');
    });
  });

  group('transitions', () {
    final json = {
      'transitions': [
        {
          'id': '11',
          'name': 'Start progress',
          'to': {
            'name': 'In Progress',
            'statusCategory': {'colorName': 'yellow'},
          },
          'isAvailable': true,
        },
        {
          'id': '31',
          'name': 'Resolve',
          'to': {
            'name': 'Done',
            'statusCategory': {'colorName': 'green'},
          },
          'fields': {
            'resolution': {
              'required': true,
              'schema': {'type': 'resolution', 'system': 'resolution'},
              'name': 'Resolution',
              'allowedValues': [
                {'id': '1', 'name': 'Fixed'},
              ],
            },
            'customfield_1': {
              'required': true,
              'hasDefaultValue': true,
              'schema': {'type': 'string'},
              'name': 'Has a default',
            },
            'customfield_2': {
              'required': false,
              'schema': {'type': 'number'},
              'name': 'Optional',
            },
          },
        },
        {
          'id': '41',
          'name': 'Escalate',
          'to': {'name': 'Escalated'},
          'fields': {
            'customfield_3': {
              'required': true,
              'schema': {'type': 'option-with-child'},
              'name': 'Cascading',
            },
          },
        },
      ],
    };

    test('parse their target status and colour', () {
      final transitions = parseTransitions(json);
      expect(transitions.map((t) => t.id), ['11', '31', '41']);
      expect(transitions.first.toStatusName, 'In Progress');
      expect(transitions.first.toCategoryColor, 'yellow');
      expect(transitions.first.requiredInput, isEmpty);
      expect(transitions.first.canCompleteHere, isTrue);
    });

    test('only ask for required fields that have no default', () {
      final resolve = parseTransitions(json)[1];
      expect(resolve.requiredInput.map((f) => f.id), ['resolution']);
      expect(resolve.requiredInput.single.kind, FieldEditorKind.option);
      expect(resolve.canCompleteHere, isTrue);
    });

    test('a transition needing a field with no editor cannot be completed here', () {
      expect(parseTransitions(json)[2].canCompleteHere, isFalse);
    });

    test('junk degrades to no transitions', () {
      expect(parseTransitions({}), isEmpty);
      expect(parseTransitions({'transitions': 'x'}), isEmpty);
    });
  });

  group('describeJiraError', () {
    test('joins error messages and field errors, naming the fields', () {
      final message = describeJiraError(
        '{"errorMessages":["Something went wrong."],"errors":{"summary":"You must specify a summary.","customfield_10056":"Not a number."}}',
        fieldNames: {'summary': 'Summary', 'customfield_10056': 'Story points'},
      );
      expect(message, 'Something went wrong.\nSummary: You must specify a summary.\nStory points: Not a number.');
    });

    test('an unnamed field keeps its key', () {
      expect(describeJiraError('{"errors":{"customfield_1":"Bad."}}'), 'customfield_1: Bad.');
    });

    test('falls back to the status when the body says nothing useful', () {
      expect(describeJiraError('<html>gateway timeout</html>', statusCode: 504), 'Jira rejected the change (HTTP 504).');
      expect(describeJiraError('{"errorMessages":[],"errors":{}}', statusCode: 400), 'Jira rejected the change (HTTP 400).');
      expect(describeJiraError('[]'), 'Jira rejected the change.');
    });
  });
}
