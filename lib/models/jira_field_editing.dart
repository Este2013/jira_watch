/// Editing a work item's fields: what Jira says each field accepts, which
/// editor the app offers for it, and the exact JSON a save sends.
///
/// Pure data and arithmetic — no widgets, no requests — so the part that
/// decides what gets written to someone's ticket can be tested without a site
/// to write to.
library;

import 'dart:convert';

/// Which editor a field gets.
enum FieldEditorKind {
  /// A single line of plain text: the summary, a text custom field, a URL.
  text,
  number,

  /// A calendar date, sent as `yyyy-MM-dd`.
  date,

  /// A date and a time, sent with the reader's own UTC offset.
  dateTime,

  /// One value out of Jira's allowed list: priority, a select field, a
  /// single version or component, a transition's resolution.
  option,

  /// Any number of values out of Jira's allowed list: components, versions,
  /// multi-select and checkbox fields.
  optionList,

  /// Free-form labels, Jira's own field or a labels custom field.
  labels,
  user,
  userList,

  /// An Atlassian Document Format field — the description, the environment,
  /// a paragraph custom field. Edited in the rich-text editor, in place in its
  /// panel rather than in a popover.
  richText,

  /// Something there is no editor for: a cascading select, a team, a sprint,
  /// an app's own field type. Read-only, and left to the website.
  unsupported;

  /// Whether the app can edit a field of this kind today.
  bool get isEditable => this != unsupported;

  /// Whether its editor opens in a popover beside the field. Rich text is the
  /// exception: a document is edited where it is read, at full width.
  bool get opensInPopover => isEditable && this != richText;
}

/// One field of a work item's edit metadata — Jira's own description of what
/// the signed-in user may set on it, and to what.
class EditableFieldMeta {
  const EditableFieldMeta({
    required this.id,
    required this.name,
    this.required = false,
    this.hasDefaultValue = false,
    this.schemaType,
    this.schemaItems,
    this.schemaSystem,
    this.schemaCustom,
    this.operations = const [],
    this.allowedValues = const [],
    this.autoCompleteUrl,
  });

  /// The field key — `summary`, `customfield_10056`.
  final String id;
  final String name;

  /// Whether Jira refuses to save without it. On a transition, a required
  /// field with a default fills itself in; see [needsInput].
  final bool required;
  final bool hasDefaultValue;

  /// `string`, `number`, `date`, `user`, `option`, `array`… — the shape of
  /// the value, not what it means.
  final String? schemaType;

  /// For an array, what each item is.
  final String? schemaItems;

  /// The built-in field this is (`labels`, `description`), if any.
  final String? schemaSystem;

  /// The custom field type this is, if any.
  final String? schemaCustom;

  /// What a save may do with it: `set`, `add`, `remove`, `edit`.
  final List<String> operations;

  /// The values Jira will accept, for a field that only takes some: each as
  /// the raw map Jira describes it with (`id` plus a `name` or `value`).
  final List<Map<String, dynamic>> allowedValues;

  /// Where Jira itself looks up suggestions for an open-ended field.
  final String? autoCompleteUrl;

  FieldEditorKind get kind => classifyEditableField(this);

  /// Whether a transition has to ask for this before it can go through.
  bool get needsInput => required && !hasDefaultValue;

  factory EditableFieldMeta.fromJson(String id, Map json) {
    final schema = json['schema'] is Map ? json['schema'] as Map : const {};
    return EditableFieldMeta(
      id: id,
      name: json['name'] as String? ?? id,
      required: json['required'] == true,
      hasDefaultValue: json['hasDefaultValue'] == true,
      schemaType: schema['type'] as String?,
      schemaItems: schema['items'] as String?,
      schemaSystem: schema['system'] as String?,
      schemaCustom: schema['custom'] as String?,
      operations: [for (final operation in _list(json['operations'])) '$operation'],
      allowedValues: [
        for (final value in _list(json['allowedValues']))
          if (value is Map) value.cast<String, dynamic>(),
      ],
      autoCompleteUrl: json['autoCompleteUrl'] as String?,
    );
  }
}

/// A work item's edit metadata — `GET /issue/{key}/editmeta` — keyed by field.
///
/// A field that is not in here cannot be edited by this user on this issue,
/// whatever its value looks like: Jira leaves out anything the edit screen
/// does not show and anything the user lacks permission for.
Map<String, EditableFieldMeta> parseEditMeta(Map json) {
  final fields = json['fields'];
  if (fields is! Map) return const {};
  return {
    for (final entry in fields.entries)
      if (entry.key is String && entry.value is Map) entry.key as String: EditableFieldMeta.fromJson(entry.key as String, entry.value as Map),
  };
}

/// [value] if it is a list, else nothing — for reading JSON that came off the
/// wire, where a cast would throw on the one response shaped differently.
List _list(Object? value) => value is List ? value : const [];

const _textareaCustomType = 'com.atlassian.jira.plugin.system.customfieldtypes:textarea';
const _labelsCustomType = 'com.atlassian.jira.plugin.system.customfieldtypes:labels';

/// Decides which editor [meta] gets, from its schema.
///
/// Conservative on purpose: anything not recognised is [FieldEditorKind.unsupported]
/// rather than guessed at, since a guess that sends the wrong shape fails at
/// best and writes nonsense into a ticket at worst.
FieldEditorKind classifyEditableField(EditableFieldMeta meta) {
  // A field Jira lists without `set` can only be added to or removed from —
  // comments, chiefly — which is not what an inline editor does.
  if (meta.operations.isNotEmpty && !meta.operations.contains('set')) return FieldEditorKind.unsupported;

  bool hasChoices() => meta.allowedValues.isNotEmpty;

  switch (meta.schemaType) {
    case 'string':
      // Jira's v3 API reads and writes these as ADF documents, whatever the
      // schema says about strings.
      if (meta.schemaSystem == 'description' || meta.schemaSystem == 'environment' || meta.schemaCustom == _textareaCustomType) {
        return FieldEditorKind.richText;
      }
      return FieldEditorKind.text;
    case 'number':
      return FieldEditorKind.number;
    case 'date':
      return FieldEditorKind.date;
    case 'datetime':
      return FieldEditorKind.dateTime;
    case 'user':
      return FieldEditorKind.user;
    case 'priority' || 'option' || 'resolution' || 'version' || 'component' || 'securitylevel':
      return hasChoices() ? FieldEditorKind.option : FieldEditorKind.unsupported;
    case 'array':
      switch (meta.schemaItems) {
        case 'string':
          return meta.schemaSystem == 'labels' || meta.schemaCustom == _labelsCustomType ? FieldEditorKind.labels : FieldEditorKind.unsupported;
        case 'user':
          return FieldEditorKind.userList;
        case 'option' || 'version' || 'component':
          return hasChoices() ? FieldEditorKind.optionList : FieldEditorKind.unsupported;
      }
  }
  return FieldEditorKind.unsupported;
}

/// What to call one of Jira's choices: an option's `value`, most others'
/// `name`, the `id` as a last resort.
String optionLabel(Map option) => '${option['value'] ?? option['name'] ?? option['id']}';

/// Whether two of Jira's choices are the same one. Compared by id: the maps
/// a field's value carries and the ones edit metadata lists are different
/// objects describing the same choice, and need not even have the same keys.
bool sameOption(Map? a, Map? b) => a != null && b != null && '${a['id']}' == '${b['id']}';

/// Whether two users are the same account.
bool sameUser(Map? a, Map? b) => a != null && b != null && a['accountId'] != null && a['accountId'] == b['accountId'];

/// Turns what was typed into labels the way Jira does: a label cannot contain
/// whitespace, so whitespace separates labels rather than being kept in one.
List<String> splitLabels(String input) => input.split(RegExp(r'\s+')).where((label) => label.isNotEmpty).toList();

/// [date] as Jira's date fields take it: `yyyy-MM-dd`.
String formatJiraDate(DateTime date) => '${date.year.toString().padLeft(4, '0')}-${_two(date.month)}-${_two(date.day)}';

/// [dateTime] as Jira's date-time fields take it: ISO 8601 with milliseconds
/// and the offset written `+hhmm`.
///
/// Not `toIso8601String`: that writes a local time with no offset at all, or
/// a UTC one with a bare `Z`, and Jira wants to be told which zone the reader
/// meant.
String formatJiraDateTime(DateTime dateTime) {
  final offset = dateTime.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final offsetMinutes = offset.inMinutes.abs();
  return '${formatJiraDate(dateTime)}T${_two(dateTime.hour)}:${_two(dateTime.minute)}:${_two(dateTime.second)}'
      '.${dateTime.millisecond.toString().padLeft(3, '0')}$sign${_two(offsetMinutes ~/ 60)}${_two(offsetMinutes % 60)}';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The value a save sends for a field of [kind], given what its editor holds.
///
/// Editors hold choices and users as the raw maps Jira described them with, so
/// a picked option keeps its label without a second lookup; this reduces each
/// to the reference Jira wants back — `{"id": …}`, `{"accountId": …}`. Null,
/// and blank text, clear the field.
Object? encodeFieldValue(FieldEditorKind kind, Object? value) {
  if (value == null) return null;
  return switch (kind) {
    FieldEditorKind.text => (value as String).trim().isEmpty ? null : value.trim(),
    FieldEditorKind.number => value as num,
    FieldEditorKind.date => formatJiraDate(value as DateTime),
    FieldEditorKind.dateTime => formatJiraDateTime(value as DateTime),
    FieldEditorKind.option => {'id': '${(value as Map)['id']}'},
    FieldEditorKind.optionList => [
      for (final item in value as List) {'id': '${(item as Map)['id']}'},
    ],
    FieldEditorKind.labels => [for (final label in value as List) '$label'],
    FieldEditorKind.user => {'accountId': (value as Map)['accountId']},
    FieldEditorKind.userList => [
      for (final user in value as List) {'accountId': (user as Map)['accountId']},
    ],
    // Already an ADF document, as the editor writes it out.
    FieldEditorKind.richText => value as Map,
    FieldEditorKind.unsupported => throw ArgumentError.value(kind, 'kind', 'has no editor'),
  };
}

/// A field's current value as its editor starts out holding it — the inverse
/// of [encodeFieldValue], from the issue's own raw JSON.
///
/// Forgiving: a value of an unexpected shape starts the editor empty rather
/// than throwing, because the reader can always see the old value beside it.
Object? decodeFieldValue(FieldEditorKind kind, Object? raw) {
  if (raw == null) return null;
  return switch (kind) {
    FieldEditorKind.text => raw is String ? raw : '$raw',
    FieldEditorKind.number => raw is num ? raw : num.tryParse('$raw'),
    FieldEditorKind.date || FieldEditorKind.dateTime => raw is String ? DateTime.tryParse(raw)?.toLocal() : null,
    FieldEditorKind.option || FieldEditorKind.user => raw is Map ? raw.cast<String, dynamic>() : null,
    FieldEditorKind.optionList || FieldEditorKind.userList =>
      raw is List
          ? [
              for (final item in raw)
                if (item is Map) item.cast<String, dynamic>(),
            ]
          : null,
    FieldEditorKind.labels => raw is List ? [for (final label in raw) '$label'] : null,
    FieldEditorKind.richText => raw is Map && raw['type'] == 'doc' ? raw.cast<String, dynamic>() : null,
    FieldEditorKind.unsupported => raw,
  };
}

/// One status change a work item can make.
class JiraTransition {
  const JiraTransition({
    required this.id,
    required this.name,
    required this.toStatusName,
    this.toCategoryColor,
    this.isAvailable = true,
    this.fields = const {},
  });

  final String id;

  /// What the workflow calls the move — often, but not always, the target
  /// status's own name.
  final String name;
  final String toStatusName;

  /// The target status category's colour name (`blue-gray`, `yellow`,
  /// `green`), as the status chips are drawn from.
  final String? toCategoryColor;

  /// False for a transition a condition currently blocks.
  final bool isAvailable;

  /// The fields its screen shows, when it has one.
  final Map<String, EditableFieldMeta> fields;

  /// What has to be filled in before Jira will make the move.
  List<EditableFieldMeta> get requiredInput => [
    for (final field in fields.values)
      if (field.needsInput) field,
  ];

  /// Whether every required field has an editor, so the move can be made
  /// from here at all.
  bool get canCompleteHere => requiredInput.every((field) => field.kind.isEditable);

  factory JiraTransition.fromJson(Map json) {
    final to = json['to'] is Map ? json['to'] as Map : const {};
    final category = to['statusCategory'] is Map ? to['statusCategory'] as Map : const {};
    final fields = json['fields'];
    return JiraTransition(
      id: '${json['id']}',
      name: json['name'] as String? ?? '${to['name'] ?? json['id']}',
      toStatusName: to['name'] as String? ?? json['name'] as String? ?? '',
      toCategoryColor: category['colorName'] as String?,
      isAvailable: json['isAvailable'] != false,
      fields: fields is Map ? parseEditMeta({'fields': fields}) : const {},
    );
  }
}

/// The transitions a work item can make — `GET /issue/{key}/transitions`.
List<JiraTransition> parseTransitions(Map json) => [
  for (final transition in _list(json['transitions']))
    if (transition is Map) JiraTransition.fromJson(transition),
];

/// How a write to Jira went.
class JiraWriteResult {
  const JiraWriteResult.ok() : error = null;
  const JiraWriteResult.failed(String this.error);

  /// Why Jira refused, in words for the reader. Null when it did not.
  final String? error;

  bool get isOk => error == null;
}

/// What Jira said was wrong with a rejected write, as one readable message.
///
/// Its error body is `{"errorMessages": [...], "errors": {"field": "message"}}`,
/// with either half possibly empty. Field keys are put back into names through
/// [fieldNames] where known — "Summary: You must specify a summary." rather
/// than "summary: …", let alone "customfield_10056: …".
String describeJiraError(String body, {int? statusCode, Map<String, String> fieldNames = const {}}) {
  final fallback = statusCode == null ? 'Jira rejected the change.' : 'Jira rejected the change (HTTP $statusCode).';
  Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return fallback;
  }
  if (decoded is! Map) return fallback;

  final messages = <String>[
    for (final message in _list(decoded['errorMessages']))
      if ('$message'.trim().isNotEmpty) '$message'.trim(),
    if (decoded['errors'] case final Map errors)
      for (final entry in errors.entries) '${fieldNames[entry.key] ?? entry.key}: ${entry.value}',
  ];
  return messages.isEmpty ? fallback : messages.join('\n');
}
