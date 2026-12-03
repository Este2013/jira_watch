/// Converting between Atlassian Document Format — what Jira stores comments
/// and descriptions as — and super_editor's document model, which is what the
/// rich-text editor edits.
///
/// The rule throughout: nothing is lost. What the editor can edit (paragraphs,
/// headings, lists, quotes, code blocks, task lists, rules, the common text
/// marks) becomes editable nodes; everything else is carried through as is —
/// a table or panel as an [AdfBlockNode] the editor shows but cannot open, a
/// mention or emoji as an [AdfInlineNode] placeholder inside the text, an
/// unusual mark (a text colour) as an [AdfMarkAttribution]. Converting back
/// writes those out exactly as they came in.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:super_editor/super_editor.dart';

/// Metadata key: the code block's language, kept so a round trip does not
/// lose it.
const _codeLanguageKey = 'adfCodeLanguage';

/// Metadata key: a paragraph or heading's own ADF marks (alignment,
/// indentation), which have no equivalent in the editor and ride along.
const _blockMarksKey = 'adfBlockMarks';

/// Metadata key: an ordered list's starting number, on its first item.
const _orderKey = 'adfOrder';

/// Metadata keys: the ids ADF requires on task lists and their items.
const _localIdKey = 'adfLocalId';
const _listLocalIdKey = 'adfListLocalId';

/// Metadata key: marks a paragraph the conversion added itself, after a block
/// the caret could not otherwise get past. Dropped again if still empty.
const _syntheticKey = 'adfSynthetic';

/// An ADF block the editor cannot edit — a table, a panel, an image, an
/// expand, a list item holding more than text — shown read-only and written
/// back exactly as it arrived.
class AdfBlockNode extends BlockNode {
  AdfBlockNode({required this.id, required this.adf, super.metadata}) {
    initAddToMetadata({NodeMetadata.blockType: const NamedAttribution('adfBlock')});
  }

  @override
  final String id;

  /// The block's ADF, untouched.
  final Map<String, dynamic> adf;

  String get adfType => '${adf['type']}';

  @override
  String? copyContent(dynamic selection) => '[$adfType]';

  @override
  bool hasEquivalentContent(DocumentNode other) => other is AdfBlockNode && jsonEncode(other.adf) == jsonEncode(adf);

  @override
  DocumentNode copyWithAddedMetadata(Map<String, dynamic> newProperties) => AdfBlockNode(id: id, adf: adf, metadata: {...metadata, ...newProperties});

  @override
  DocumentNode copyAndReplaceMetadata(Map<String, dynamic> newMetadata) => AdfBlockNode(id: id, adf: adf, metadata: newMetadata);

  AdfBlockNode copy() => AdfBlockNode(id: id, adf: adf, metadata: Map.of(metadata));

  @override
  bool operator ==(Object other) => identical(this, other) || other is AdfBlockNode && other.id == id && hasEquivalentContent(other);

  @override
  int get hashCode => id.hashCode;
}

/// An inline ADF node the editor cannot edit — a mention, an emoji, a status
/// lozenge, a smart link, a date — held as a placeholder inside the text and
/// written back exactly as it arrived.
@immutable
class AdfInlineNode {
  const AdfInlineNode(this.adf);

  final Map<String, dynamic> adf;

  String get type => '${adf['type']}';

  @override
  bool operator ==(Object other) => other is AdfInlineNode && jsonEncode(other.adf) == jsonEncode(adf);

  @override
  int get hashCode => jsonEncode(adf).hashCode;
}

/// An ADF text mark the editor has no button for — a text colour, a
/// subscript, a link with more to it than an address — carried on the text it
/// covers and written back unchanged.
class AdfMarkAttribution implements Attribution {
  AdfMarkAttribution(this.mark) : id = 'adf-mark:${jsonEncode(mark)}';

  final Map<String, dynamic> mark;

  @override
  final String id;

  @override
  bool canMergeWith(Attribution other) => other is AdfMarkAttribution && other.id == id;

  @override
  bool operator ==(Object other) => other is AdfMarkAttribution && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => id;
}

const _headings = [header1Attribution, header2Attribution, header3Attribution, header4Attribution, header5Attribution, header6Attribution];

// ADF TO DOCUMENT /////////////////////////////////////////////////////////////

/// [adf] as an editable document. An empty or missing document becomes one
/// empty paragraph, ready to type into.
MutableDocument adfToDocument(Map<String, dynamic>? adf) {
  final nodes = <DocumentNode>[];
  for (final block in _maps(adf?['content'])) {
    nodes.addAll(_blockToNodes(block));
  }
  // The caret cannot get past a block it cannot enter, so a document ending in
  // one gets somewhere to type after it.
  if (nodes.isEmpty || nodes.last is BlockNode) {
    nodes.add(ParagraphNode(id: Editor.createNodeId(), text: AttributedText(), metadata: nodes.isEmpty ? null : {_syntheticKey: true}));
  }
  return MutableDocument(nodes: nodes);
}

List<DocumentNode> _blockToNodes(Map<String, dynamic> block) {
  DocumentNode opaque() => AdfBlockNode(id: Editor.createNodeId(), adf: block);

  switch (block['type']) {
    case 'paragraph':
      return [ParagraphNode(id: Editor.createNodeId(), text: _inlineToText(block['content']), metadata: _blockMarks(block))];

    case 'heading':
      final level = (block['attrs'] as Map?)?['level'];
      if (level is! int || level < 1 || level > 6) return [opaque()];
      return [
        ParagraphNode(
          id: Editor.createNodeId(),
          text: _inlineToText(block['content']),
          metadata: {NodeMetadata.blockType: _headings[level - 1], ...?_blockMarks(block)},
        ),
      ];

    case 'codeBlock':
      final content = _maps(block['content']);
      // Plain text only, per the schema; anything else means the editor would
      // not be showing what is there.
      if (content.any((node) => node['type'] != 'text' || node['marks'] != null)) return [opaque()];
      final language = (block['attrs'] as Map?)?['language'];
      return [
        ParagraphNode(
          id: Editor.createNodeId(),
          text: AttributedText(content.map((node) => '${node['text'] ?? ''}').join()),
          metadata: {NodeMetadata.blockType: codeAttribution, _codeLanguageKey: ?language},
        ),
      ];

    case 'blockquote':
      final children = _maps(block['content']);
      // The editor's quote is one paragraph at a time; a quote holding a list
      // or a code block stays as it is.
      if (children.isEmpty || children.any((child) => child['type'] != 'paragraph')) return [opaque()];
      return [
        for (final child in children) ParagraphNode(id: Editor.createNodeId(), text: _inlineToText(child['content']), metadata: {NodeMetadata.blockType: blockquoteAttribution}),
      ];

    case 'bulletList' || 'orderedList':
      return _listToNodes(block, 0) ?? [opaque()];

    case 'taskList':
      return _taskListToNodes(block, 0) ?? [opaque()];

    case 'rule':
      return [HorizontalRuleNode(id: Editor.createNodeId())];

    default:
      return [opaque()];
  }
}

Map<String, dynamic>? _blockMarks(Map<String, dynamic> block) {
  final marks = block['marks'];
  return marks is List && marks.isNotEmpty ? {_blockMarksKey: marks} : null;
}

/// A list as flat list items, nesting carried as indent — which is how the
/// editor represents it. Null when a list item holds anything but text and
/// lists below it, which the editor cannot show faithfully.
List<DocumentNode>? _listToNodes(Map<String, dynamic> list, int indent) {
  final type = list['type'] == 'orderedList' ? ListItemType.ordered : ListItemType.unordered;
  final order = (list['attrs'] as Map?)?['order'];
  final nodes = <DocumentNode>[];
  for (final (index, item) in _maps(list['content']).indexed) {
    if (item['type'] != 'listItem') return null;
    final children = _maps(item['content']);
    if (children.isEmpty || children.first['type'] != 'paragraph') return null;
    nodes.add(
      ListItemNode(
        id: Editor.createNodeId(),
        itemType: type,
        text: _inlineToText(children.first['content']),
        indent: indent,
        metadata: index == 0 && type == ListItemType.ordered && order is int && order != 1 ? {_orderKey: order} : null,
      ),
    );
    for (final child in children.skip(1)) {
      if (child['type'] != 'bulletList' && child['type'] != 'orderedList') return null;
      final nested = _listToNodes(child, indent + 1);
      if (nested == null) return null;
      nodes.addAll(nested);
    }
  }
  return nodes.isEmpty ? null : nodes;
}

/// A task list as flat tasks, nesting carried as indent. In ADF a nested task
/// list sits beside the item it belongs under rather than inside it.
List<DocumentNode>? _taskListToNodes(Map<String, dynamic> list, int indent) {
  final listLocalId = (list['attrs'] as Map?)?['localId'];
  final nodes = <DocumentNode>[];
  for (final child in _maps(list['content'])) {
    switch (child['type']) {
      case 'taskItem':
        final attrs = child['attrs'] as Map? ?? const {};
        nodes.add(
          TaskNode(
            id: Editor.createNodeId(),
            text: _inlineToText(child['content']),
            isComplete: attrs['state'] == 'DONE',
            indent: indent,
            metadata: {
              _localIdKey: ?attrs['localId'],
              if (nodes.isEmpty) _listLocalIdKey: ?listLocalId,
            },
          ),
        );
      case 'taskList':
        // Nothing to hang it under.
        if (nodes.isEmpty) return null;
        final nested = _taskListToNodes(child, indent + 1);
        if (nested == null) return null;
        nodes.addAll(nested);
      default:
        return null;
    }
  }
  return nodes.isEmpty ? null : nodes;
}

/// Inline ADF as attributed text: text with its marks as attributions, a hard
/// break as a newline, and every other inline node as a placeholder.
AttributedText _inlineToText(Object? content) {
  final buffer = StringBuffer();
  final placeholders = <int, Object>{};
  final spans = <(Attribution, int, int)>[];
  // Counts placeholders too: those are the coordinates attributions and
  // placeholders are both given in.
  var offset = 0;
  for (final node in _maps(content)) {
    switch (node['type']) {
      case 'text':
        final text = '${node['text'] ?? ''}';
        if (text.isEmpty) continue;
        buffer.write(text);
        for (final mark in _maps(node['marks'])) {
          spans.add((_markToAttribution(mark), offset, offset + text.length));
        }
        offset += text.length;
      case 'hardBreak':
        buffer.write('\n');
        offset += 1;
      default:
        placeholders[offset] = AdfInlineNode(node);
        offset += 1;
    }
  }
  final text = AttributedText(buffer.toString(), null, placeholders);
  for (final (attribution, start, end) in spans) {
    // Inclusive at both ends here, whatever SpanRange's own documentation
    // says about its end — the spans underneath take it as the last covered
    // character, and an exclusive end would bleed every mark one character on.
    text.addAttribution(attribution, SpanRange(start, end - 1));
  }
  return text;
}

Attribution _markToAttribution(Map<String, dynamic> mark) => switch (mark['type']) {
  'strong' => boldAttribution,
  'em' => italicsAttribution,
  'underline' => underlineAttribution,
  'strike' => strikethroughAttribution,
  'code' => codeAttribution,
  // Editable as a link only when the address is all there is to it; a link
  // carrying more (a title, app metadata) keeps that by staying opaque.
  'link' when mark['attrs'] is Map && (mark['attrs'] as Map).keys.every((key) => key == 'href') => LinkAttribution('${(mark['attrs'] as Map)['href']}'),
  _ => AdfMarkAttribution(mark),
};

// DOCUMENT TO ADF /////////////////////////////////////////////////////////////

/// [document] as an ADF document, ready to send to Jira.
Map<String, dynamic> documentToAdf(Document document) {
  final nodes = document.toList();
  final content = <Map<String, dynamic>>[];
  var i = 0;
  while (i < nodes.length) {
    final node = nodes[i];
    switch (node) {
      case ListItemNode():
        final (list, next) = _buildList(nodes, i, node.indent);
        content.add(list);
        i = next;
        continue;
      case TaskNode():
        final (list, next) = _buildTaskList(nodes, i, node.indent);
        content.add(list);
        i = next;
        continue;
      case ParagraphNode() when node.metadata[NodeMetadata.blockType] == blockquoteAttribution:
        final paragraphs = <Map<String, dynamic>>[];
        while (i < nodes.length && nodes[i] is ParagraphNode && nodes[i].metadata[NodeMetadata.blockType] == blockquoteAttribution) {
          paragraphs.add(_paragraph((nodes[i] as ParagraphNode).text));
          i++;
        }
        content.add({'type': 'blockquote', 'content': paragraphs});
        continue;
      case ParagraphNode():
        final block = _paragraphToAdf(node);
        if (block != null) content.add(block);
      case HorizontalRuleNode():
        content.add({'type': 'rule'});
      case AdfBlockNode():
        content.add(node.adf);
      default:
        // Nothing the editor offers produces anything else; something pasted
        // in that the conversion does not know is dropped rather than sent
        // wrong.
        break;
    }
    i++;
  }
  return {'type': 'doc', 'version': 1, 'content': content};
}

Map<String, dynamic>? _paragraphToAdf(ParagraphNode node) {
  final blockType = node.metadata[NodeMetadata.blockType];
  if (node.metadata[_syntheticKey] == true && _isBlankText(node.text)) return null;

  if (blockType == codeAttribution) {
    final text = node.text.toPlainText(includePlaceholders: false);
    return {
      'type': 'codeBlock',
      if (node.metadata[_codeLanguageKey] case final language?) 'attrs': {'language': language},
      if (text.isNotEmpty)
        'content': [
          {'type': 'text', 'text': text},
        ],
    };
  }

  final marks = node.metadata[_blockMarksKey];
  final level = _headings.indexWhere((heading) => heading == blockType) + 1;
  final inline = _textToInline(node.text);
  return {
    'type': level > 0 ? 'heading' : 'paragraph',
    if (level > 0) 'attrs': {'level': level},
    if (marks is List && marks.isNotEmpty) 'marks': marks,
    if (inline.isNotEmpty) 'content': inline,
  };
}

Map<String, dynamic> _paragraph(AttributedText text) {
  final inline = _textToInline(text);
  return {'type': 'paragraph', if (inline.isNotEmpty) 'content': inline};
}

(Map<String, dynamic>, int) _buildList(List<DocumentNode> nodes, int start, int indent) {
  final first = nodes[start] as ListItemNode;
  final type = first.type;
  final items = <Map<String, dynamic>>[];
  var i = start;
  while (i < nodes.length) {
    final node = nodes[i];
    if (node is! ListItemNode || node.indent < indent) break;
    if (node.indent == indent) {
      // A different kind of list at the same level starts a list of its own.
      if (node.type != type) break;
      items.add({
        'type': 'listItem',
        'content': [_paragraph(node.text)],
      });
      i++;
    } else {
      // Always after an item at this level: the first node of every list built
      // here is at [indent] itself. A list the reader starts indented, with no
      // item above it, is therefore simply a list of its own at the top.
      final (nested, next) = _buildList(nodes, i, node.indent);
      (items.last['content'] as List).add(nested);
      i = next;
    }
  }
  return (
    {
      'type': type == ListItemType.ordered ? 'orderedList' : 'bulletList',
      if (type == ListItemType.ordered) 'attrs': {'order': first.metadata[_orderKey] ?? 1},
      'content': items,
    },
    i,
  );
}

(Map<String, dynamic>, int) _buildTaskList(List<DocumentNode> nodes, int start, int indent) {
  final first = nodes[start] as TaskNode;
  final content = <Map<String, dynamic>>[];
  var i = start;
  while (i < nodes.length) {
    final node = nodes[i];
    if (node is! TaskNode || node.indent < indent) break;
    if (node.indent == indent) {
      final inline = _textToInline(node.text);
      content.add({
        'type': 'taskItem',
        'attrs': {'localId': node.metadata[_localIdKey] ?? _newLocalId(), 'state': node.isComplete ? 'DONE' : 'TODO'},
        if (inline.isNotEmpty) 'content': inline,
      });
      i++;
    } else {
      final (nested, next) = _buildTaskList(nodes, i, node.indent);
      content.add(nested);
      i = next;
    }
  }
  return (
    {
      'type': 'taskList',
      'attrs': {'localId': first.metadata[_listLocalIdKey] ?? _newLocalId()},
      'content': content,
    },
    i,
  );
}

/// Attributed text as inline ADF: runs of identically marked text as text
/// nodes, newlines as hard breaks, placeholders as the nodes they hold.
List<Map<String, dynamic>> _textToInline(AttributedText text) {
  final out = <Map<String, dynamic>>[];
  final plain = text.toPlainText(includePlaceholders: false);
  final run = StringBuffer();
  Set<Attribution> runAttributions = const {};

  void flush() {
    if (run.isEmpty) return;
    final marks = _marksFor(runAttributions);
    out.add({'type': 'text', 'text': run.toString(), if (marks.isNotEmpty) 'marks': marks});
    run.clear();
  }

  var plainIndex = 0;
  for (var offset = 0; offset < text.length; offset++) {
    final placeholder = text.placeholders[offset];
    if (placeholder != null) {
      flush();
      if (placeholder is AdfInlineNode) out.add(placeholder.adf);
      continue;
    }
    final char = plain[plainIndex++];
    if (char == '\n') {
      flush();
      out.add({'type': 'hardBreak'});
      continue;
    }
    final attributions = text.getAllAttributionsAt(offset).where(_isSerializable).toSet();
    if (!setEquals(attributions, runAttributions)) {
      flush();
      runAttributions = attributions;
    }
    run.write(char);
  }
  flush();
  return out;
}

bool _isSerializable(Attribution attribution) =>
    attribution is LinkAttribution ||
    attribution is AdfMarkAttribution ||
    attribution == boldAttribution ||
    attribution == italicsAttribution ||
    attribution == underlineAttribution ||
    attribution == strikethroughAttribution ||
    attribution == codeAttribution;

/// The ADF marks for a run's attributions, in a fixed order.
///
/// ADF lets inline code combine with a link and nothing else, and Jira refuses
/// a document that breaks that rule — so code wins, and other formatting on
/// the same text is dropped rather than failing the whole save.
List<Map<String, dynamic>> _marksFor(Set<Attribution> attributions) {
  final hasCode = attributions.contains(codeAttribution);
  final ordered = <(int, Map<String, dynamic>)>[];
  for (final attribution in attributions) {
    switch (attribution) {
      case LinkAttribution():
        ordered.add((
          0,
          {
            'type': 'link',
            'attrs': {'href': attribution.plainTextUri},
          },
        ));
      case _ when attribution == codeAttribution:
        ordered.add((5, {'type': 'code'}));
      case _ when hasCode:
        continue;
      case _ when attribution == boldAttribution:
        ordered.add((1, {'type': 'strong'}));
      case _ when attribution == italicsAttribution:
        ordered.add((2, {'type': 'em'}));
      case _ when attribution == underlineAttribution:
        ordered.add((3, {'type': 'underline'}));
      case _ when attribution == strikethroughAttribution:
        ordered.add((4, {'type': 'strike'}));
      case AdfMarkAttribution():
        ordered.add((6, attribution.mark));
    }
  }
  ordered.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : jsonEncode(a.$2).compareTo(jsonEncode(b.$2)));
  return [for (final (_, mark) in ordered) mark];
}

/// Whether [document] has nothing worth sending — Jira refuses an empty
/// comment, and an editor holding only blank lines is one.
bool isAdfDocumentBlank(Document document) => document.every((node) => node is TextNode ? _isBlankText(node.text) : false);

bool _isBlankText(AttributedText text) => text.placeholders.isEmpty && text.toPlainText(includePlaceholders: false).trim().isEmpty;

final _random = Random.secure();

/// A fresh id in the UUID shape ADF uses for its local ids.
String _newLocalId() {
  String hex(int length) => List.generate(length, (_) => _random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-${(8 + _random.nextInt(4)).toRadixString(16)}${hex(3)}-${hex(12)}';
}

List<Map<String, dynamic>> _maps(Object? list) => [
  if (list is List)
    for (final item in list)
      if (item is Map) item.cast<String, dynamic>(),
];
