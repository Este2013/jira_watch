/// What the rich-text editor can insert into a document — panels, expands,
/// tables, mentions, emoji, dates, status lozenges — as the ADF Jira expects,
/// and where in a document each is allowed.
///
/// Also how a typed "/", "@" or ":" is recognised as the start of a menu.
///
/// Pure: no widgets, no requests, so what gets written can be tested.
library;

import 'dart:math';

/// Where a document being edited lives, which decides what may go in it: ADF
/// refuses a table inside a panel, an expand inside an expand, and so on, and
/// Jira rejects the whole save over one misplaced block.
enum AdfContainer {
  /// A description, a comment, a paragraph field.
  document(panels: true, tables: true, expandType: 'expand'),
  expand(panels: true, tables: true),
  nestedExpand(panels: true),
  tableCell(panels: true, expandType: 'nestedExpand'),
  panel(),
  quote();

  const AdfContainer({this.panels = false, this.tables = false, this.expandType});

  final bool panels;
  final bool tables;

  /// The ADF type an expand inserted here takes — `nestedExpand` inside a
  /// table cell — or null where none may go.
  final String? expandType;

  bool get expands => expandType != null;

  /// What the document inside a block of [type] may hold.
  static AdfContainer? inside(String type) => switch (type) {
    'panel' => panel,
    'expand' => expand,
    'nestedExpand' => nestedExpand,
    'tableCell' || 'tableHeader' => tableCell,
    'blockquote' => quote,
    _ => null,
  };
}

/// The block types the editor opens in a dialog of its own: everything else
/// it does not edit stays read-only.
bool isEditableAdfBlock(Map<String, dynamic> block) => switch (block['type']) {
  'panel' || 'expand' || 'nestedExpand' || 'blockquote' => true,
  'table' => true,
  _ => false,
};

/// The panel types Jira offers, with how each is named in its menu.
const adfPanelTypes = {'info': 'Info', 'note': 'Note', 'success': 'Success', 'warning': 'Warning', 'error': 'Error'};

/// The colours a status lozenge can take.
const adfStatusColors = ['neutral', 'purple', 'blue', 'red', 'yellow', 'green'];

/// A paragraph with nothing in it — the least a container may hold.
Map<String, dynamic> emptyAdfParagraph() => {'type': 'paragraph'};

Map<String, dynamic> newAdfPanel({String panelType = 'info'}) => {
  'type': 'panel',
  'attrs': {'panelType': panelType},
  'content': [emptyAdfParagraph()],
};

Map<String, dynamic> newAdfExpand({String type = 'expand', String title = ''}) => {
  'type': type,
  'attrs': {'title': title},
  'content': [emptyAdfParagraph()],
};

/// A table of [rows] by [columns], the first row headers when [headerRow].
Map<String, dynamic> newAdfTable({int rows = 3, int columns = 3, bool headerRow = true}) => {
  'type': 'table',
  'attrs': {'isNumberColumnEnabled': false, 'layout': 'default', 'localId': newAdfLocalId()},
  'content': [
    for (var row = 0; row < rows; row++)
      {
        'type': 'tableRow',
        'content': [for (var column = 0; column < columns; column++) newAdfCell(header: headerRow && row == 0)],
      },
  ],
};

Map<String, dynamic> newAdfCell({bool header = false}) => {
  'type': header ? 'tableHeader' : 'tableCell',
  'attrs': <String, dynamic>{},
  'content': [emptyAdfParagraph()],
};

/// A mention of a Jira user, from a user search result.
Map<String, dynamic> adfMention(Map user) => {
  'type': 'mention',
  'attrs': {'id': '${user['accountId']}', 'text': '@${user['displayName'] ?? 'someone'}', 'accessLevel': ''},
};

/// A standard emoji: its shortname, its codepoints as the id, and the
/// character itself as the text, which is what every client falls back on.
Map<String, dynamic> adfEmoji(String shortName, String character) => {
  'type': 'emoji',
  'attrs': {
    'shortName': shortName,
    'id': character.runes.where((rune) => rune != 0xfe0f).map((rune) => rune.toRadixString(16)).join('-'),
    'text': character,
  },
};

/// A date, which ADF holds as UTC midnight of the day, in milliseconds, as a
/// string.
Map<String, dynamic> adfDate(DateTime day) => {
  'type': 'date',
  'attrs': {'timestamp': '${DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch}'},
};

Map<String, dynamic> adfStatus(String text, String color) => {
  'type': 'status',
  'attrs': {'text': text, 'color': color, 'localId': newAdfLocalId(), 'style': ''},
};

/// A container's blocks as the document an editor opens, and back: a
/// container may not be empty, so an empty one gets an empty paragraph.
Map<String, dynamic> adfContentAsDocument(Object? content) => {
  'type': 'doc',
  'version': 1,
  'content': [
    if (content is List)
      for (final block in content)
        if (block is Map) block.cast<String, dynamic>(),
  ],
};

List<Map<String, dynamic>> adfDocumentAsContent(Map<String, dynamic> document) {
  final content = [
    for (final block in (document['content'] as List? ?? const []))
      if (block is Map) block.cast<String, dynamic>(),
  ];
  return content.isEmpty ? [emptyAdfParagraph()] : content;
}

// TABLES //////////////////////////////////////////////////////////////////////

/// Whether any cell of [table] spans more than one row or column — a table
/// whose rows and columns can then not be added or removed one at a time
/// without redrawing the merges, which the editor leaves to the website.
bool adfTableHasMergedCells(Map<String, dynamic> table) {
  for (final row in (table['content'] as List? ?? const [])) {
    for (final cell in ((row as Map)['content'] as List? ?? const [])) {
      final attrs = (cell as Map)['attrs'] as Map? ?? const {};
      if ((attrs['colspan'] ?? 1) != 1 || (attrs['rowspan'] ?? 1) != 1) return true;
    }
  }
  return false;
}

// TRIGGERS ////////////////////////////////////////////////////////////////////

enum AdfTriggerKind {
  /// "/": insert a block, or turn the paragraph into one.
  command('/'),

  /// "@": mention someone.
  mention('@'),

  /// ":": an emoji, by its shortname.
  emoji(':');

  const AdfTriggerKind(this.character);
  final String character;
}

/// A menu-opening character typed into the text, and what has been typed
/// after it so far.
class AdfTrigger {
  const AdfTrigger(this.kind, this.start, this.query);

  final AdfTriggerKind kind;

  /// Where the trigger character sits in the text.
  final int start;

  /// What follows it, up to the caret.
  final String query;

  /// Where the caret is: the end of the query.
  int get end => start + 1 + query.length;

  @override
  bool operator ==(Object other) => other is AdfTrigger && other.kind == kind && other.start == start && other.query == query;

  @override
  int get hashCode => Object.hash(kind, start, query);

  @override
  String toString() => 'AdfTrigger(${kind.character}$query @$start)';
}

/// The trigger the caret at [caret] is typing after in [text], if any.
///
/// A trigger counts at the start of the text or after a space — so a path
/// like a/b, an address like a@b.com or a time like 10:30 opens nothing. A
/// command or emoji ends at the first space; a mention may hold one or two,
/// as names do. Typing well past what any menu matches closes it again.
AdfTrigger? findAdfTrigger(String text, int caret) {
  if (caret <= 0 || caret > text.length) return null;
  const maxQuery = 32;
  for (var i = caret - 1; i >= 0 && caret - i <= maxQuery + 1; i--) {
    final char = text[i];
    if (char == '\n') return null;
    final kind = AdfTriggerKind.values.where((kind) => kind.character == char).firstOrNull;
    if (kind != null && (i == 0 || _isSpace(text[i - 1]))) {
      final query = text.substring(i + 1, caret);
      if (query.startsWith(' ')) return null;
      final spaces = ' '.allMatches(query).length;
      if (kind == AdfTriggerKind.mention ? spaces > 2 : spaces > 0) return null;
      // ":" alone, or followed by one character, is too often just
      // punctuation to open a menu over.
      if (kind == AdfTriggerKind.emoji && query.length < 2) return null;
      return AdfTrigger(kind, i, query);
    }
  }
  return null;
}

bool _isSpace(String char) => char == ' ' || char == ' ' || char == '\n';

/// Emoji whose shortname contains [query], best matches first: a shortname
/// starting with it before one merely containing it. One entry per
/// character, under its first shortname.
List<(String, String)> matchEmoji(Map<String, String> table, String query, {int limit = 8}) {
  final q = query.toLowerCase();
  final seen = <String>{};
  final starts = <(String, String)>[];
  final contains = <(String, String)>[];
  for (final MapEntry(key: name, value: character) in table.entries) {
    final bare = name.substring(1, name.length - 1);
    if (!bare.contains(q) || !seen.add(character)) continue;
    (bare.startsWith(q) ? starts : contains).add((name, character));
  }
  return [...starts, ...contains].take(limit).toList();
}

final _random = Random.secure();

/// A fresh id in the UUID shape ADF uses for its local ids.
String newAdfLocalId() {
  String hex(int length) => List.generate(length, (_) => _random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-${(8 + _random.nextInt(4)).toRadixString(16)}${hex(3)}-${hex(12)}';
}
