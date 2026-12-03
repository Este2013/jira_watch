import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:jira_watcher/models/adf_inserts.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/adf_emoji.dart';
import 'package:jira_watcher/ui/utils/widgets/anchored_popover.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'adf_editor.dart';

/// What a block is called in buttons and titles.
String adfBlockLabel(String type) => switch (type) {
  'panel' => 'panel',
  'expand' || 'nestedExpand' => 'expand',
  'blockquote' => 'quote',
  'table' => 'table',
  _ => type,
};

/// Opens [block] — a panel, an expand, a quote, a table — in a dialog of its
/// own to edit, and returns it edited, or null if the reader cancelled.
///
/// [isNew] for a block about to be inserted, which only changes the wording.
Future<Map<String, dynamic>?> showAdfBlockEditor(BuildContext context, Map<String, dynamic> block, {List? attachments, AdfMentionSearch? mentionSearch, bool isNew = false}) {
  final Widget dialog = block['type'] == 'table'
      ? AdfTableDialog(table: block, attachments: attachments, mentionSearch: mentionSearch, isNew: isNew)
      : AdfContainerDialog(block: block, attachments: attachments, mentionSearch: mentionSearch, isNew: isNew);
  return showDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopoverTapGroup.wrap(context, dialog),
  );
}

/// Asks whether to drop the changes made in a block's dialog.
Future<bool> _confirmDiscard(BuildContext context, String label) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Discard your changes to this $label?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Discard')),
        ],
      ),
    ) ??
    false;

/// Cancel and Apply (or Insert) at the foot of a block's dialog; Escape and
/// Cancel both ask first when something changed.
class _BlockDialogFrame extends StatelessWidget {
  const _BlockDialogFrame({required this.title, required this.isNew, required this.isChanged, required this.onApply, required this.content, this.label = 'block'});

  final Widget title;
  final bool isNew;
  final bool Function() isChanged;
  final VoidCallback onApply;
  final Widget content;
  final String label;

  Future<void> _cancel(BuildContext context) async {
    final navigator = Navigator.of(context);
    if (!isNew && isChanged() && !await _confirmDiscard(context, label)) return;
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _cancel(context);
    },
    child: AlertDialog(
      title: title,
      content: content,
      actions: [
        TextButton(onPressed: () => _cancel(context), child: const Text('Cancel')),
        FilledButton(onPressed: onApply, child: Text(isNew ? 'Insert' : 'Apply')),
      ],
    ),
  );
}

// PANELS, EXPANDS, QUOTES /////////////////////////////////////////////////////

/// A panel, an expand or a quote: a document inside a block, edited with a
/// second editor, plus the panel's type or the expand's title.
class AdfContainerDialog extends StatefulWidget {
  const AdfContainerDialog({super.key, required this.block, this.attachments, this.mentionSearch, this.isNew = false});

  final Map<String, dynamic> block;
  final List? attachments;
  final AdfMentionSearch? mentionSearch;
  final bool isNew;

  @override
  State<AdfContainerDialog> createState() => _AdfContainerDialogState();
}

class _AdfContainerDialogState extends State<AdfContainerDialog> {
  late final String _type = '${widget.block['type']}';
  late final Map<String, dynamic> _attrs = Map.of((widget.block['attrs'] as Map?)?.cast<String, dynamic>() ?? const {});
  late final _content = AdfEditorController(initial: adfContentAsDocument(widget.block['content']));
  late final _title = TextEditingController(text: '${_attrs['title'] ?? ''}');
  late String _panelType = '${_attrs['panelType'] ?? 'info'}';

  /// The block as it opened, taken before any change, to tell Cancel whether
  /// there is anything to lose.
  late final Map<String, dynamic> _original;

  @override
  void initState() {
    super.initState();
    _original = _result();
  }

  @override
  void dispose() {
    _content.dispose();
    _title.dispose();
    super.dispose();
  }

  Map<String, dynamic> _result() => {
    ...widget.block,
    if (_type == 'panel') 'attrs': {..._attrs, 'panelType': _panelType},
    if (_type == 'expand' || _type == 'nestedExpand') 'attrs': {..._attrs, 'title': _title.text},
    'content': adfDocumentAsContent(_content.toAdf()),
  };

  bool _isChanged() => !_deepEquals(_result(), _original);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = adfBlockLabel(_type);
    final panelColor = _type == 'panel' ? _panelColor(theme, _panelType) : null;
    return _BlockDialogFrame(
      title: Text('${widget.isNew ? 'Insert' : 'Edit'} $label'),
      label: label,
      isNew: widget.isNew,
      isChanged: _isChanged,
      onApply: () => Navigator.of(context).pop(_result()),
      content: SizedBox(
        width: min(720, MediaQuery.sizeOf(context).width * 0.8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (_type == 'panel')
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final MapEntry(key: type, value: name) in {...adfPanelTypes, if (!adfPanelTypes.containsKey(_panelType)) _panelType: 'Custom'}.entries)
                      ChoiceChip(
                        avatar: Icon(_panelIcon(type), size: 18, color: _panelColor(theme, type)),
                        label: Text(name),
                        selected: _panelType == type,
                        onSelected: (_) => setState(() => _panelType = type),
                      ),
                  ],
                ),
              if (_type == 'expand' || _type == 'nestedExpand')
                TextField(
                  controller: _title,
                  autofocus: widget.isNew,
                  decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Title', hintText: 'Shown while the expand is closed'),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: panelColor?.withAlpha(28),
                  border: panelColor == null ? null : Border(left: BorderSide(color: panelColor, width: 4)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: AdfEditor(
                  controller: _content,
                  attachments: widget.attachments,
                  mentionSearch: widget.mentionSearch,
                  container: AdfContainer.inside(_type) ?? AdfContainer.panel,
                  autofocus: !(widget.isNew && _type != 'panel' && _type != 'blockquote'),
                  minHeight: 120,
                  maxHeight: double.infinity,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

IconData _panelIcon(String type) => switch (type) {
  'info' => Symbols.info,
  'note' => Symbols.note,
  'success' => Symbols.check_circle,
  'warning' => Symbols.warning,
  'error' => Symbols.error,
  _ => Symbols.palette,
};

Color _panelColor(ThemeData theme, String type) => switch (type) {
  'info' => Colors.blue,
  'note' => Colors.purple,
  'success' => Colors.green,
  'warning' => Colors.amber.shade700,
  'error' => Colors.red,
  _ => theme.colorScheme.outline,
};

// TABLES //////////////////////////////////////////////////////////////////////

class _Cell {
  _Cell(Map<String, dynamic> cell)
    : type = '${cell['type'] ?? 'tableCell'}',
      attrs = Map.of((cell['attrs'] as Map?)?.cast<String, dynamic>() ?? const {}),
      controller = AdfEditorController(initial: adfContentAsDocument(cell['content']));

  String type;
  final Map<String, dynamic> attrs;
  final AdfEditorController controller;
  final focusNode = FocusNode(debugLabel: 'table cell');

  bool get isHeader => type == 'tableHeader';
  int get colspan => (attrs['colspan'] as num?)?.toInt() ?? 1;

  Map<String, dynamic> toAdf() => {'type': type, 'attrs': attrs, 'content': adfDocumentAsContent(controller.toAdf())};

  void dispose() {
    controller.dispose();
    focusNode.dispose();
  }
}

class _Row {
  _Row(Map<String, dynamic> row) : extra = {...row}..remove('content'), cells = [for (final cell in (row['content'] as List? ?? const [])) _Cell((cell as Map).cast<String, dynamic>())];

  final Map<String, dynamic> extra;
  final List<_Cell> cells;
}

/// A table, cell by cell: each cell its own small editor, with a shared
/// toolbar for whichever has the caret, and rows and columns to add, remove
/// and make headers.
class AdfTableDialog extends StatefulWidget {
  const AdfTableDialog({super.key, required this.table, this.attachments, this.mentionSearch, this.isNew = false});

  final Map<String, dynamic> table;
  final List? attachments;
  final AdfMentionSearch? mentionSearch;
  final bool isNew;

  @override
  State<AdfTableDialog> createState() => _AdfTableDialogState();
}

class _AdfTableDialogState extends State<AdfTableDialog> {
  late final List<_Row> _rows = [for (final row in (widget.table['content'] as List? ?? const [])) _Row((row as Map).cast<String, dynamic>())];

  /// Merged cells make rows of different lengths, which adding or removing a
  /// row or column one at a time would tear apart: such a table keeps its
  /// shape here, and only its text is edited.
  late final bool _merged = adfTableHasMergedCells(widget.table);
  late final Map<String, dynamic> _original;
  int _row = 0;
  int _column = 0;

  static const _columnWidth = 220.0;
  static const _gap = 4.0;

  @override
  void initState() {
    super.initState();
    for (final row in _rows) {
      row.cells.forEach(_watch);
    }
    _original = _result();
  }

  @override
  void dispose() {
    for (final row in _rows) {
      for (final cell in row.cells) {
        cell.dispose();
      }
    }
    super.dispose();
  }

  /// Keeps track of which cell has the caret: the toolbar and the row and
  /// column buttons act on it.
  void _watch(_Cell cell) => cell.focusNode.addListener(() {
    if (!cell.focusNode.hasFocus || !mounted) return;
    for (final (r, row) in _rows.indexed) {
      final c = row.cells.indexOf(cell);
      if (c >= 0) {
        return setState(() {
          _row = r;
          _column = c;
        });
      }
    }
  });

  _Cell? get _focused => _row < _rows.length && _column < _rows[_row].cells.length ? _rows[_row].cells[_column] : null;

  Map<String, dynamic> _result() => {
    ...widget.table,
    'content': [
      for (final row in _rows)
        {
          ...row.extra,
          'type': 'tableRow',
          'content': [for (final cell in row.cells) cell.toAdf()],
        },
    ],
  };

  bool _isChanged() => !_deepEquals(_result(), _original);

  int get _columnCount => _rows.isEmpty ? 0 : _rows.first.cells.length;
  bool get _headerRow => _rows.isNotEmpty && _rows.first.cells.every((cell) => cell.isHeader);
  bool get _headerColumn => _rows.isNotEmpty && _rows.every((row) => row.cells.isNotEmpty && row.cells.first.isHeader);

  _Cell _newCell({required bool header}) => _Cell(newAdfCell(header: header))..also(_watch);

  void _insertRow(int at) {
    final headerColumn = _headerColumn;
    setState(() {
      _rows.insert(
        at,
        _Row({'type': 'tableRow', 'content': const []})..cells.addAll([for (var c = 0; c < _columnCount; c++) _newCell(header: headerColumn && c == 0)]),
      );
      _row = at;
    });
    _focusLater();
  }

  void _insertColumn(int at) {
    final headerRow = _headerRow;
    setState(() {
      for (final (r, row) in _rows.indexed) {
        row.cells.insert(at, _newCell(header: headerRow && r == 0));
      }
      _column = at;
    });
    _focusLater();
  }

  void _deleteRow() {
    if (_rows.length <= 1) return;
    setState(() {
      for (final cell in _rows.removeAt(_row).cells) {
        _disposeLater(cell);
      }
      _row = min(_row, _rows.length - 1);
    });
    _focusLater();
  }

  void _deleteColumn() {
    if (_columnCount <= 1) return;
    setState(() {
      for (final row in _rows) {
        _disposeLater(row.cells.removeAt(_column));
      }
      _column = min(_column, _columnCount - 1);
    });
    _focusLater();
  }

  void _toggleHeaderRow() {
    final on = !_headerRow;
    final headerColumn = _headerColumn;
    setState(() {
      for (final (c, cell) in _rows.first.cells.indexed) {
        cell.type = on || (headerColumn && c == 0) ? 'tableHeader' : 'tableCell';
      }
    });
  }

  void _toggleHeaderColumn() {
    final on = !_headerColumn;
    final headerRow = _headerRow;
    setState(() {
      for (final (r, row) in _rows.indexed) {
        row.cells.first.type = on || (headerRow && r == 0) ? 'tableHeader' : 'tableCell';
      }
    });
  }

  /// A removed cell's editor is still on screen until the next frame.
  void _disposeLater(_Cell cell) => WidgetsBinding.instance.addPostFrameCallback((_) => cell.dispose());

  void _focusLater() => WidgetsBinding.instance.addPostFrameCallback((_) => _focused?.focusNode.requestFocus());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final focused = _focused;

    Widget action(String tooltip, IconData icon, VoidCallback? onPressed, {bool selected = false}) => IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      isSelected: selected,
      visualDensity: VisualDensity.compact,
      onPressed: _merged ? null : onPressed,
    );

    Widget cellEditor(_Cell cell) => DecoratedBox(
      decoration: BoxDecoration(color: cell.isHeader ? theme.colorScheme.surfaceContainerHigh : null, borderRadius: BorderRadius.circular(8)),
      child: AdfEditor(
        key: ObjectKey(cell),
        controller: cell.controller,
        focusNode: cell.focusNode,
        attachments: widget.attachments,
        mentionSearch: widget.mentionSearch,
        container: AdfContainer.tableCell,
        showToolbar: false,
        minHeight: 44,
        maxHeight: double.infinity,
      ),
    );

    // Rows of cells as wide as the columns they span, each row as tall as its
    // tallest cell. Not a Table: Flutter's trips over the editors' semantics
    // inside its cells. A merged table's row-spanning cells simply sit in
    // their first row here.
    final grid = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: _gap,
      children: [
        for (final row in _rows)
          _CellRow(
            widths: [for (final cell in row.cells) _columnWidth * cell.colspan + _gap * (cell.colspan - 1)],
            spacing: _gap,
            children: [for (final cell in row.cells) cellEditor(cell)],
          ),
      ],
    );

    return _BlockDialogFrame(
      title: Text(widget.isNew ? 'Insert table' : 'Edit table'),
      label: 'table',
      isNew: widget.isNew,
      isChanged: _isChanged,
      onApply: () => Navigator.of(context).pop(_result()),
      content: SizedBox(
        width: min(1100, MediaQuery.sizeOf(context).width * 0.9),
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (focused != null) ListenableBuilder(listenable: focused.controller, builder: (context, _) => AdfEditorToolbar(controller: focused.controller, onAfterAction: focused.focusNode.requestFocus)),
                const SizedBox(height: 24, child: VerticalDivider(width: 12)),
                action('Row above', Symbols.add_row_above, () => _insertRow(_row)),
                action('Row below', Symbols.add_row_below, () => _insertRow(_row + 1)),
                action('Delete row', Symbols.variable_remove, _rows.length > 1 ? _deleteRow : null),
                action('Column left', Symbols.add_column_left, () => _insertColumn(_column)),
                action('Column right', Symbols.add_column_right, () => _insertColumn(_column + 1)),
                action('Delete column', Symbols.tab_close_right, _columnCount > 1 ? _deleteColumn : null),
                action('Header row', Symbols.table_rows, _toggleHeaderRow, selected: _headerRow),
                action('Header column', Symbols.view_column, _toggleHeaderColumn, selected: _headerColumn),
              ],
            ),
            if (_merged)
              Text(
                'This table has merged cells, so rows and columns are left as they are here — change those on the website. The text in every cell can be edited.',
                style: TextStyle(color: theme.hintColor),
              ),
            Expanded(
              child: Scrollbar(
                child: SingleChildScrollView(
                  child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: grid),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Cells side by side at the given widths, all stretched to the height of the
/// tallest — what a table row looks like.
class _CellRow extends MultiChildRenderObjectWidget {
  const _CellRow({required this.widths, required this.spacing, required super.children});

  final List<double> widths;
  final double spacing;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCellRow(widths, spacing);

  @override
  void updateRenderObject(BuildContext context, _RenderCellRow renderObject) => renderObject
    ..widths = widths
    ..spacing = spacing;
}

class _CellRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderCellRow extends RenderBox with ContainerRenderObjectMixin<RenderBox, _CellRowParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _CellRowParentData> {
  _RenderCellRow(this._widths, this._spacing);

  List<double> _widths;
  set widths(List<double> value) {
    if (listEquals(value, _widths)) return;
    _widths = value;
    markNeedsLayout();
  }

  double _spacing;
  set spacing(double value) {
    if (value == _spacing) return;
    _spacing = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CellRowParentData) child.parentData = _CellRowParentData();
  }

  double _widthAt(int index) => index < _widths.length ? _widths[index] : (_widths.isEmpty ? 0 : _widths.last);

  @override
  void performLayout() {
    // Once at their own height, to find the tallest; again, all at that.
    var height = 0.0;
    var child = firstChild;
    var index = 0;
    while (child != null) {
      child.layout(BoxConstraints.tightFor(width: _widthAt(index)), parentUsesSize: true);
      height = max(height, child.size.height);
      child = childAfter(child);
      index++;
    }
    var x = 0.0;
    child = firstChild;
    index = 0;
    while (child != null) {
      child.layout(BoxConstraints.tightFor(width: _widthAt(index), height: height));
      (child.parentData! as _CellRowParentData).offset = Offset(x, 0);
      x += _widthAt(index) + _spacing;
      child = childAfter(child);
      index++;
    }
    size = constraints.constrain(Size(max(0, x - _spacing), height));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

extension<T> on T {
  T also(void Function(T) action) {
    action(this);
    return this;
  }
}

// INLINE NODES ////////////////////////////////////////////////////////////////

/// Asks for a status lozenge's text and colour.
Future<Map<String, dynamic>?> showAdfStatusDialog(BuildContext context) => showDialog<Map<String, dynamic>>(
  context: context,
  builder: (_) => PopoverTapGroup.wrap(context, const _StatusDialog()),
);

class _StatusDialog extends StatefulWidget {
  const _StatusDialog();

  @override
  State<_StatusDialog> createState() => _StatusDialogState();
}

class _StatusDialogState extends State<_StatusDialog> {
  final _text = TextEditingController();
  String _color = 'neutral';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _insert() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(adfStatus(text, _color));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Insert status'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Text', hintText: 'In progress'),
            onSubmitted: (_) => _insert(),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in adfStatusColors)
                ChoiceChip(
                  avatar: CircleAvatar(backgroundColor: adfStatusColor(color), radius: 6),
                  label: Text(color[0].toUpperCase() + color.substring(1)),
                  selected: _color == color,
                  onSelected: (_) => setState(() => _color = color),
                ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      ListenableBuilder(
        listenable: _text,
        builder: (context, _) => FilledButton(onPressed: _text.text.trim().isEmpty ? null : _insert, child: const Text('Insert')),
      ),
    ],
  );
}

/// The colour a status lozenge of [color] shows in.
Color adfStatusColor(String? color) => switch (color) {
  'purple' => Colors.purple,
  'blue' => Colors.blue,
  'red' => Colors.red,
  'yellow' => Colors.amber.shade700,
  'green' => Colors.green,
  _ => Colors.blueGrey,
};

/// Picks an emoji from the ones the app knows by shortname.
Future<(String, String)?> showAdfEmojiPicker(BuildContext context) => showDialog<(String, String)>(
  context: context,
  builder: (_) => PopoverTapGroup.wrap(context, const _EmojiDialog()),
);

class _EmojiDialog extends StatefulWidget {
  const _EmojiDialog();

  @override
  State<_EmojiDialog> createState() => _EmojiDialogState();
}

class _EmojiDialogState extends State<_EmojiDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final emoji = matchEmoji(adfEmojiShortNames, _query, limit: 1000);
    return AlertDialog(
      title: const Text('Insert emoji'),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          spacing: 8,
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(border: OutlineInputBorder(), prefixIcon: Icon(Symbols.search), hintText: 'Search by name'),
              onChanged: (value) => setState(() => _query = value.trim()),
              onSubmitted: (_) {
                if (emoji.isNotEmpty) Navigator.of(context).pop(emoji.first);
              },
            ),
            Expanded(
              child: GridView.extent(
                maxCrossAxisExtent: 44,
                children: [
                  for (final (name, character) in emoji)
                    Tooltip(
                      message: name,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => Navigator.of(context).pop((name, character)),
                        child: Center(child: Text(character, style: const TextStyle(fontSize: 24))),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
    );
  }
}

bool _deepEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
