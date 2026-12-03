import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:jira_watcher/models/adf_editor_document.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/adf_emoji.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_doc_renderer.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:super_editor/super_editor.dart';

/// An ADF editor's document, readable back out as ADF.
///
/// Owned by whoever shows the editor, so the document outlives rebuilds and
/// can be read when the reader presses Send.
class AdfEditorController extends ChangeNotifier {
  AdfEditorController({Map<String, dynamic>? initial}) {
    _load(initial);
  }

  late MutableDocument _document;
  late MutableDocumentComposer _composer;
  late Editor _editor;

  /// Bumped whenever the document is replaced wholesale, so the editor widget
  /// rebuilds around the new one rather than editing a disposed document.
  int _generation = 0;

  MutableDocument get document => _document;
  MutableDocumentComposer get composer => _composer;
  Editor get editor => _editor;
  int get generation => _generation;

  void _load(Map<String, dynamic>? adf) {
    _document = adfToDocument(adf);
    _composer = MutableDocumentComposer();
    // History on: an editor without undo is a trap the first time a paste goes
    // wrong.
    _editor = createDefaultDocumentEditor(document: _document, composer: _composer, isHistoryEnabled: true);
    _document.addListener(_onDocumentChanged);
    _composer.selectionNotifier.addListener(notifyListeners);
  }

  void _unload() {
    _document.removeListener(_onDocumentChanged);
    _composer.selectionNotifier.removeListener(notifyListeners);
    // Disposed a frame late, not now: the SuperEditor showing them is only
    // unmounted on the next build, and as it goes its focus policy still
    // executes a request against this editor — which a disposed composer
    // answers with "Cannot add new events after calling close".
    final composer = _composer;
    final editor = _editor;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      composer.dispose();
      editor.dispose();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _onDocumentChanged(DocumentChangeLog _) => notifyListeners();

  /// The document as ADF, ready to send.
  Map<String, dynamic> toAdf() => documentToAdf(_document);

  /// Whether there is nothing worth sending.
  bool get isBlank => isAdfDocumentBlank(_document);

  /// Starts over with [adf] — or empty, after a comment was sent.
  void reset([Map<String, dynamic>? adf]) {
    _unload();
    _load(adf);
    _generation++;
    notifyListeners();
  }

  @override
  void dispose() {
    _unload();
    super.dispose();
  }
}

/// A rich-text editor for Atlassian Document Format: what Jira comments and
/// descriptions are written in.
///
/// Edits paragraphs, headings, lists, task lists, quotes, code blocks, rules
/// and the common text formatting. Anything else in the document — a table, a
/// panel, an image, a mention — is shown as it is and kept exactly as it is.
class AdfEditor extends StatefulWidget {
  const AdfEditor({super.key, required this.controller, this.attachments, this.autofocus = false, this.hintText, this.onSubmit, this.minHeight = 96, this.maxHeight = 420});

  final AdfEditorController controller;

  /// The issue's attachments, so an image in the document can be shown.
  final List? attachments;
  final bool autofocus;

  /// Shown over an empty document.
  final String? hintText;

  /// Called on Ctrl+Enter — "send", for a comment.
  final VoidCallback? onSubmit;
  final double minHeight;

  /// Where the editor stops growing and scrolls instead. Pass infinity inside
  /// a scroll view, so the editor grows with its document and the scroll view
  /// around it does the scrolling, rather than a box scrolling inside a
  /// scrolling list.
  final double maxHeight;

  @override
  State<AdfEditor> createState() => _AdfEditorState();
}

class _AdfEditorState extends State<AdfEditor> {
  final _focusNode = FocusNode(debugLabel: 'ADF editor');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// Ahead of the editor's own Enter handling, which would otherwise take
  /// Ctrl+Enter as a new paragraph before any shortcut above it saw the key.
  ExecutionInstruction _submitOnCtrlEnter({required SuperEditorContext editContext, required KeyEvent keyEvent}) {
    if (keyEvent is! KeyDownEvent || keyEvent.logicalKey != LogicalKeyboardKey.enter || !HardwareKeyboard.instance.isControlPressed) {
      return ExecutionInstruction.continueExecution;
    }
    widget.onSubmit?.call();
    return ExecutionInstruction.haltExecution;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: _focusNode.hasFocus ? theme.colorScheme.primary : theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AdfEditorToolbar(controller: controller, onAfterAction: _focusNode.requestFocus),
            const Divider(height: 1),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: widget.minHeight, maxHeight: widget.maxHeight),
              child: Stack(
                children: [
                  Focus(
                    onFocusChange: (_) => setState(() {}),
                    // Clicking the empty space under the text still means
                    // "type here": the editor's own gestures only cover the
                    // document, not the rest of the minimum height.
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _focusNode.requestFocus,
                      // A scroll view of the editor's own, always. SuperEditor
                      // under any vertical scroll view stops being a box and
                      // becomes a sliver for that scroll view to hold — so in
                      // the comment list it latched onto the list and landed,
                      // as a sliver, inside this widget's box layout, which
                      // Flutter refuses outright. Here the nearest scroll view
                      // is always this one, where a sliver belongs.
                      child: CustomScrollView(
                        shrinkWrap: true,
                        // Uncapped, there is nothing to scroll here, and a
                        // scrollable that cannot scroll still swallows the
                        // mouse wheel the scroll view around it should get.
                        physics: widget.maxHeight.isFinite ? null : const NeverScrollableScrollPhysics(),
                        slivers: [
                          SuperEditor(
                            // Rebuilt around a replaced document rather than
                            // kept pointing at the disposed one.
                            key: ValueKey(controller.generation),
                            editor: controller.editor,
                            focusNode: _focusNode,
                            autofocus: widget.autofocus,
                            stylesheet: adfEditorStylesheet(theme),
                            selectionStyle: SelectionStyles(selectionColor: theme.colorScheme.primary.withAlpha(70)),
                            // Tasks are not among super_editor's defaults (their
                            // checkbox needs the editor to tick itself), and
                            // without a builder of their own they fell through
                            // to its "unknown component" placeholder.
                            componentBuilders: [AdfBlockComponentBuilder(attachments: widget.attachments), TaskComponentBuilder(controller.editor), ...defaultComponentBuilders],
                            keyboardActions: [if (widget.onSubmit != null) _submitOnCtrlEnter, ...defaultKeyboardActions],
                            documentOverlayBuilders: [
                              DefaultCaretOverlayBuilder(caretStyle: CaretStyle(color: theme.colorScheme.primary, width: 2)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.hintText != null && controller.isBlank && controller.document.nodeCount == 1)
                    IgnorePointer(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                        child: Text(widget.hintText!, style: TextStyle(color: theme.hintColor)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The editor's look, taken from the app's theme — super_editor's own default
/// is dark text on an assumed white page, which vanishes in dark mode.
Stylesheet adfEditorStylesheet(ThemeData theme) {
  final base = (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(color: theme.colorScheme.onSurface, height: 1.45);
  TextStyle heading(TextStyle? style) => (style ?? base).copyWith(color: theme.colorScheme.onSurface, fontWeight: FontWeight.w600);
  const monospace = ['Cascadia Mono', 'Consolas', 'Menlo', 'monospace'];

  return Stylesheet(
    rules: [
      StyleRule(
        BlockSelector.all,
        (doc, node) => {
          Styles.maxWidth: double.infinity,
          Styles.padding: const CascadingPadding.symmetric(horizontal: 14, vertical: 3),
          Styles.textStyle: base,
        },
      ),
      for (final (index, style) in [theme.textTheme.headlineSmall, theme.textTheme.titleLarge, theme.textTheme.titleMedium, theme.textTheme.titleSmall, theme.textTheme.bodyLarge, theme.textTheme.bodyMedium].indexed)
        StyleRule(BlockSelector('header${index + 1}'), (doc, node) => {Styles.textStyle: heading(style), Styles.padding: const CascadingPadding.only(top: 8)}),
      StyleRule(
        const BlockSelector('blockquote'),
        (doc, node) => {
          Styles.textStyle: base.copyWith(color: theme.colorScheme.onSurfaceVariant, fontStyle: FontStyle.italic),
          Styles.backgroundColor: theme.colorScheme.surfaceContainerHighest,
          Styles.borderRadius: BorderRadius.circular(4),
        },
      ),
      StyleRule(const BlockSelector('code'), (doc, node) => {Styles.textStyle: base.copyWith(fontFamily: monospace.first, fontFamilyFallback: monospace.skip(1).toList(), fontSize: (base.fontSize ?? 14) * 0.95)}),
      StyleRule(BlockSelector.all.first(), (doc, node) => {Styles.padding: const CascadingPadding.only(top: 10)}),
      StyleRule(BlockSelector.all.last(), (doc, node) => {Styles.padding: const CascadingPadding.only(bottom: 10)}),
    ],
    inlineTextStyler: (attributions, existingStyle) => _adfInlineStyler(theme, attributions, existingStyle),
    inlineWidgetBuilders: [(context, textStyle, placeholder) => placeholder is AdfInlineNode ? AdfInlinePlaceholderView(node: placeholder, textStyle: textStyle) : null],
  );
}

TextStyle _adfInlineStyler(ThemeData theme, Set<Attribution> attributions, TextStyle existingStyle) {
  var style = defaultInlineTextStyler(attributions, existingStyle);
  for (final attribution in attributions) {
    if (attribution is LinkAttribution) {
      style = style.copyWith(color: theme.colorScheme.primary, decoration: TextDecoration.underline, decorationColor: theme.colorScheme.primary);
    }
    // A colour the reader cannot set here, but should still see.
    if (attribution is AdfMarkAttribution && attribution.mark['type'] == 'textColor') {
      final hex = '${(attribution.mark['attrs'] as Map?)?['color'] ?? ''}'.replaceFirst('#', '');
      final value = int.tryParse(hex, radix: 16);
      if (value != null && hex.length == 6) style = style.copyWith(color: Color(0xFF000000 | value));
    }
  }
  if (attributions.contains(codeAttribution)) {
    style = style.copyWith(backgroundColor: theme.colorScheme.surfaceContainerHighest, color: theme.colorScheme.onSurface);
  }
  return style;
}

/// How a mention, emoji, status or other inline node reads inside the editor:
/// close to how the renderer shows it, and plainly not ordinary text.
class AdfInlinePlaceholderView extends StatelessWidget {
  const AdfInlinePlaceholderView({super.key, required this.node, required this.textStyle});

  final AdfInlineNode node;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final attrs = node.adf['attrs'] is Map ? node.adf['attrs'] as Map : const {};

    Widget lozenge(String text, {Color? background, Color? foreground, IconData? icon}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: background ?? scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(4)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          if (icon != null) Icon(icon, size: (textStyle.fontSize ?? 14) * 0.95, color: foreground ?? scheme.onSurfaceVariant),
          Text(text, style: textStyle.copyWith(color: foreground ?? scheme.onSurfaceVariant)),
        ],
      ),
    );

    return switch (node.type) {
      'mention' => lozenge('${attrs['text'] ?? '@someone'}', background: scheme.primaryContainer, foreground: scheme.onPrimaryContainer),
      'emoji' => Text(adfEmojiCharacter(attrs) ?? '${attrs['shortName'] ?? ''}', style: textStyle),
      'status' => lozenge('${attrs['text'] ?? ''}'.toUpperCase(), background: scheme.secondaryContainer, foreground: scheme.onSecondaryContainer),
      'inlineCard' => lozenge(_shortUrl('${attrs['url'] ?? ''}'), icon: Symbols.link),
      'date' => lozenge(_date(attrs['timestamp']), icon: Symbols.calendar_today),
      _ => lozenge(node.type, icon: Symbols.lock),
    };
  }

  static String _shortUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final last = uri.pathSegments.where((segment) => segment.isNotEmpty).lastOrNull;
    return last == null ? uri.host : '${uri.host} › $last';
  }

  static String _date(Object? timestamp) {
    final millis = int.tryParse('$timestamp');
    if (millis == null) return '$timestamp';
    return DateFormat.yMMMd().format(DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true));
  }
}

// READ-ONLY BLOCKS ////////////////////////////////////////////////////////////

/// Shows an [AdfBlockNode] — a table, a panel, an image — through the same
/// renderer the rest of the app reads ADF with, marked as read-only.
class AdfBlockComponentBuilder implements ComponentBuilder {
  const AdfBlockComponentBuilder({this.attachments});

  final List? attachments;

  @override
  SingleColumnLayoutComponentViewModel? createViewModel(Document document, DocumentNode node) {
    if (node is! AdfBlockNode) return null;
    return _AdfBlockViewModel(nodeId: node.id, createdAt: node.metadata[NodeMetadata.createdAt], adf: node.adf, caretColor: const Color(0x00000000));
  }

  @override
  Widget? createComponent(SingleColumnDocumentComponentContext componentContext, SingleColumnLayoutComponentViewModel componentViewModel) {
    if (componentViewModel is! _AdfBlockViewModel) return null;
    return _AdfBlockComponent(
      componentKey: componentContext.componentKey,
      adf: componentViewModel.adf,
      attachments: attachments,
      selection: componentViewModel.selection?.nodeSelection as UpstreamDownstreamNodeSelection?,
      selectionColor: componentViewModel.selectionColor,
    );
  }
}

class _AdfBlockViewModel extends SingleColumnLayoutComponentViewModel with SelectionAwareViewModelMixin {
  _AdfBlockViewModel({
    required super.nodeId,
    required super.createdAt,
    required this.adf,
    super.maxWidth,
    super.padding = EdgeInsets.zero,
    super.opacity = 1.0,
    DocumentNodeSelection? selection,
    Color selectionColor = Colors.transparent,
    required this.caretColor,
  }) {
    super.selection = selection;
    super.selectionColor = selectionColor;
  }

  final Map<String, dynamic> adf;
  Color caretColor;

  @override
  _AdfBlockViewModel copy() => _AdfBlockViewModel(
    nodeId: nodeId,
    createdAt: createdAt,
    adf: adf,
    maxWidth: maxWidth,
    padding: padding,
    opacity: opacity,
    selection: selection,
    selectionColor: selectionColor,
    caretColor: caretColor,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) || super == other && other is _AdfBlockViewModel && nodeId == other.nodeId && identical(adf, other.adf) && selection == other.selection && selectionColor == other.selectionColor;

  @override
  int get hashCode => Object.hash(super.hashCode, nodeId, selection, selectionColor);
}

class _AdfBlockComponent extends StatelessWidget {
  const _AdfBlockComponent({required this.componentKey, required this.adf, required this.attachments, required this.selection, required this.selectionColor});

  final GlobalKey componentKey;
  final Map<String, dynamic> adf;
  final List? attachments;
  final UpstreamDownstreamNodeSelection? selection;
  final Color selectionColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SelectableBox(
      selection: selection,
      selectionColor: selectionColor,
      child: BoxComponent(
        key: componentKey,
        // Shown, not interacted with: clicks select the block as a whole,
        // which is what lets it be deleted or moved past.
        child: IgnorePointer(
          child: Tooltip(
            message: 'Edit this on the website',
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Stack(
                children: [
                  AdfRenderer(
                    adf: {
                      'type': 'doc',
                      'version': 1,
                      'content': [adf],
                    },
                    attachments: attachments,
                  ),
                  Positioned(top: 0, right: 0, child: Icon(Symbols.lock, size: 14, color: scheme.outline)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// TOOLBAR /////////////////////////////////////////////////////////////////////

/// Formatting buttons for an [AdfEditor]: marks on the selection (or on what
/// is typed next, with nothing selected), and block types for the paragraph
/// the caret is in.
class AdfEditorToolbar extends StatelessWidget {
  const AdfEditorToolbar({super.key, required this.controller, this.onAfterAction});

  final AdfEditorController controller;

  /// Called after a button acted, to hand focus back to the text.
  final VoidCallback? onAfterAction;

  DocumentSelection? get _selection => controller.composer.selection;

  DocumentNode? get _caretNode {
    final selection = _selection;
    return selection == null ? null : controller.document.getNodeById(selection.extent.nodeId);
  }

  bool _hasMark(Attribution attribution) {
    final selection = _selection;
    if (selection == null) return false;
    if (selection.isCollapsed) return controller.composer.preferences.currentAttributions.contains(attribution);
    final node = _caretNode;
    final position = selection.extent.nodePosition;
    if (node is! TextNode || position is! TextNodePosition) return false;
    final offset = position.offset == 0 ? 0 : position.offset - 1;
    return offset < node.text.length && node.text.getAllAttributionsAt(offset).contains(attribution);
  }

  void _toggleMark(Attribution attribution) {
    final selection = _selection;
    if (selection == null) return;
    if (selection.isCollapsed) {
      controller.composer.preferences.toggleStyles({attribution});
    } else {
      controller.editor.execute([
        ToggleTextAttributionsRequest(documentRange: selection, attributions: {attribution}),
      ]);
    }
    onAfterAction?.call();
  }

  Object? get _blockType => _caretNode?.metadata[NodeMetadata.blockType];

  void _setBlockType(Attribution blockType) {
    final node = _caretNode;
    if (node == null) return;
    final requests = <EditRequest>[
      if (node is ListItemNode) ConvertListItemToParagraphRequest(nodeId: node.id),
      if (node is TaskNode) ConvertTaskToParagraphRequest(nodeId: node.id),
      ChangeParagraphBlockTypeRequest(nodeId: node.id, blockType: _blockType == blockType ? paragraphAttribution : blockType),
    ];
    controller.editor.execute(requests);
    onAfterAction?.call();
  }

  void _toggleList(ListItemType type) {
    final node = _caretNode;
    if (node == null) return;
    controller.editor.execute([
      if (node is ListItemNode && node.type == type)
        ConvertListItemToParagraphRequest(nodeId: node.id)
      else if (node is ListItemNode)
        ChangeListItemTypeRequest(nodeId: node.id, newType: type)
      else ...[
        if (node is TaskNode) ConvertTaskToParagraphRequest(nodeId: node.id),
        ConvertParagraphToListItemRequest(nodeId: node.id, type: type),
      ],
    ]);
    onAfterAction?.call();
  }

  void _toggleTask() {
    final node = _caretNode;
    if (node == null) return;
    controller.editor.execute([
      if (node is TaskNode)
        ConvertTaskToParagraphRequest(nodeId: node.id)
      else ...[
        if (node is ListItemNode) ConvertListItemToParagraphRequest(nodeId: node.id),
        ConvertParagraphToTaskRequest(nodeId: node.id),
      ],
    ]);
    onAfterAction?.call();
  }

  void _insertRule() {
    if (_selection == null) return;
    controller.editor.execute([InsertNodeAtCaretRequest(node: HorizontalRuleNode(id: Editor.createNodeId()))]);
    onAfterAction?.call();
  }

  Future<void> _editLink(BuildContext context) async {
    final selection = _selection;
    if (selection == null || selection.isCollapsed) return;
    final url = await showDialog<String>(context: context, builder: (_) => const _LinkDialog());
    if (url == null) return;
    final existing = _linkAt();
    controller.editor.execute([
      if (existing != null) RemoveTextAttributionsRequest(documentRange: selection, attributions: {existing}),
      if (url.isNotEmpty) AddTextAttributionsRequest(documentRange: selection, attributions: {LinkAttribution(url)}),
    ]);
    onAfterAction?.call();
  }

  LinkAttribution? _linkAt() {
    final node = _caretNode;
    final position = _selection?.extent.nodePosition;
    if (node is! TextNode || position is! TextNodePosition) return null;
    final offset = position.offset == 0 ? 0 : position.offset - 1;
    if (offset >= node.text.length) return null;
    return node.text.getAllAttributionsAt(offset).whereType<LinkAttribution>().firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final hasSelection = _selection != null;
    final node = _caretNode;
    final isText = node is ParagraphNode || node is ListItemNode || node is TaskNode;
    final blockType = _blockType;

    Widget button(String tooltip, IconData icon, VoidCallback? onPressed, {bool active = false}) => IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 18),
      isSelected: active,
      visualDensity: VisualDensity.compact,
      onPressed: hasSelection ? onPressed : null,
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        children: [
          button('Bold (Ctrl+B)', Symbols.format_bold, () => _toggleMark(boldAttribution), active: _hasMark(boldAttribution)),
          button('Italic (Ctrl+I)', Symbols.format_italic, () => _toggleMark(italicsAttribution), active: _hasMark(italicsAttribution)),
          button('Underline', Symbols.format_underlined, () => _toggleMark(underlineAttribution), active: _hasMark(underlineAttribution)),
          button('Strikethrough', Symbols.strikethrough_s, () => _toggleMark(strikethroughAttribution), active: _hasMark(strikethroughAttribution)),
          button('Inline code', Symbols.code, () => _toggleMark(codeAttribution), active: _hasMark(codeAttribution)),
          button(
            _selection?.isCollapsed ?? true ? 'Select text to link it' : 'Link',
            Symbols.link,
            _selection?.isCollapsed ?? true ? null : () => _editLink(context),
            active: _linkAt() != null,
          ),
          const SizedBox(height: 24, child: VerticalDivider(width: 12)),
          button('Heading', Symbols.format_h1, isText ? () => _setBlockType(header1Attribution) : null, active: blockType == header1Attribution),
          button('Subheading', Symbols.format_h2, isText ? () => _setBlockType(header2Attribution) : null, active: blockType == header2Attribution),
          button('Bulleted list', Symbols.format_list_bulleted, isText ? () => _toggleList(ListItemType.unordered) : null, active: node is ListItemNode && node.type == ListItemType.unordered),
          button('Numbered list', Symbols.format_list_numbered, isText ? () => _toggleList(ListItemType.ordered) : null, active: node is ListItemNode && node.type == ListItemType.ordered),
          button('Task list', Symbols.checklist, isText ? _toggleTask : null, active: node is TaskNode),
          button('Quote', Symbols.format_quote, isText ? () => _setBlockType(blockquoteAttribution) : null, active: blockType == blockquoteAttribution),
          button('Code block', Symbols.code_blocks, isText ? () => _setBlockType(codeAttribution) : null, active: blockType == codeAttribution),
          button('Divider', Symbols.horizontal_rule, _insertRule),
        ],
      ),
    );
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog();

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _url = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  /// A bare address gets https added — "example.com" is plainly a web address,
  /// and without a scheme it would not open as one.
  String _normalized() {
    final text = _url.text.trim();
    if (text.isEmpty || text.contains('://') || text.startsWith('mailto:')) return text;
    return 'https://$text';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Link'),
    content: SizedBox(
      width: 400,
      child: TextField(
        controller: _url,
        autofocus: true,
        decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Address', hintText: 'https://…'),
        onSubmitted: (_) => Navigator.of(context).pop(_normalized()),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(''), child: const Text('Remove link')),
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.of(context).pop(_normalized()), child: const Text('Apply')),
    ],
  );
}
