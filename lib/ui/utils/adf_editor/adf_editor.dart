import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:jira_watcher/models/adf_editor_document.dart';
import 'package:jira_watcher/models/adf_inserts.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/adf_emoji.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_doc_renderer.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_images.dart';
import 'package:jira_watcher/ui/utils/widgets/anchored_popover.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:super_editor/super_editor.dart';

import 'adf_block_dialogs.dart';
import 'adf_editor_commands.dart';
import 'adf_editor_menu.dart';

export 'package:jira_watcher/models/adf_inserts.dart' show AdfContainer;

/// Finds the people a mention can name, by what was typed after the "@".
typedef AdfMentionSearch = Future<List<Map<String, dynamic>>> Function(String query);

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
/// and the common text formatting in place. Panels, expands and tables open
/// in a dialog of their own from their Edit button; anything else — an image,
/// a smart card — is shown as it is and kept exactly as it is.
///
/// Typing "/" offers blocks to insert, "@" people to mention, and ":" emoji.
class AdfEditor extends StatefulWidget {
  const AdfEditor({
    super.key,
    required this.controller,
    this.attachments,
    this.autofocus = false,
    this.hintText,
    this.onSubmit,
    this.minHeight = 96,
    this.maxHeight = 420,
    this.container = AdfContainer.document,
    this.showToolbar = true,
    this.focusNode,
    this.mentionSearch,
  });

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

  /// Where this document lives, which decides which blocks may be inserted.
  final AdfContainer container;

  /// Off for a table's cells, which share one toolbar above the table.
  final bool showToolbar;

  /// The editor's focus, for whoever needs to give it back or watch it; the
  /// editor makes its own otherwise.
  final FocusNode? focusNode;

  /// Who "@" can mention; the site's active users by default.
  final AdfMentionSearch? mentionSearch;

  @override
  State<AdfEditor> createState() => _AdfEditorState();
}

class _AdfEditorState extends State<AdfEditor> {
  FocusNode? _ownFocusNode;
  FocusNode get _focusNode => widget.focusNode ?? (_ownFocusNode ??= FocusNode(debugLabel: 'ADF editor'));

  final _layoutKey = GlobalKey();
  late final _inputRole = 'adf-editor-${identityHashCode(this)}';
  final _menuPortal = OverlayPortalController();

  AdfEditorController? _listening;

  /// The last place the caret was. Opening a dialog or a menu takes the focus,
  /// and super_editor drops the selection with it — this is where an insert
  /// made from there goes.
  DocumentSelection? _lastSelection;

  /// The "/", "@" or ":" being typed after, and the text node it is in.
  (String, AdfTrigger)? _active;

  /// A trigger the reader closed with Escape: left alone until another is
  /// typed.
  (String, int)? _dismissed;
  List<AdfMenuItem> _items = const [];
  int _highlight = 0;
  bool _searching = false;
  Timer? _searchDebounce;

  AdfEditorController get controller => widget.controller;
  AdfEditorCommands get _commands => AdfEditorCommands(controller);
  AdfMentionSearch get _mentionSearch => widget.mentionSearch ?? DataModel().jiraApi.searchUsers;

  @override
  void initState() {
    super.initState();
    _listen();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(AdfEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _listen();
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownFocusNode)?.removeListener(_onFocusChanged);
      _focusNode.addListener(_onFocusChanged);
    }
  }

  void _listen() {
    _listening?.removeListener(_onControllerChanged);
    _listening = controller..addListener(_onControllerChanged);
    _lastSelection = null;
  }

  @override
  void dispose() {
    _listening?.removeListener(_onControllerChanged);
    _focusNode.removeListener(_onFocusChanged);
    _ownFocusNode?.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() {});
    _updateTrigger();
  }

  void _onControllerChanged() {
    final selection = controller.composer.selection;
    if (selection != null) _lastSelection = selection;
    _updateTrigger();
  }

  // MENU //////////////////////////////////////////////////////////////////////

  bool get _menuOpen => _active != null;

  (String, AdfTrigger)? _findTrigger() {
    if (!_focusNode.hasFocus) return null;
    final selection = controller.composer.selection;
    if (selection == null || !selection.isCollapsed) return null;
    final node = controller.document.getNodeById(selection.extent.nodeId);
    final position = selection.extent.nodePosition;
    if (node is! TextNode || position is! TextNodePosition) return null;
    // Code is written as it is: a "/" in a path there is just a slash.
    if (node.metadata[NodeMetadata.blockType] == codeAttribution) return null;
    final trigger = findAdfTrigger(node.text.toPlainText(), position.offset);
    if (trigger == null || _dismissed == (node.id, trigger.start)) return null;
    return (node.id, trigger);
  }

  void _updateTrigger() {
    final found = _findTrigger();
    if (found == _active) return;
    final previous = _active;
    _active = found;
    if (found == null) {
      _searchDebounce?.cancel();
      if (_menuPortal.isShowing) _menuPortal.hide();
      if (mounted) setState(() {});
      return;
    }
    // The same menu, typed further into: keep the place in it.
    final sameMenu = previous != null && previous.$1 == found.$1 && previous.$2.start == found.$2.start && previous.$2.kind == found.$2.kind;
    if (!sameMenu) _highlight = 0;
    _refreshItems(found.$2);
    if (!sameMenu) _menuAnchor = null;
    if (!_menuPortal.isShowing) _menuPortal.show();
    if (mounted) setState(() {});
    // Where the trigger is on screen can only be read once the text it was
    // typed into is laid out, after this frame.
    SchedulerBinding.instance.addPostFrameCallback((_) => _placeMenu());
  }

  /// Where the trigger character is, in global coordinates: what the menu
  /// opens under.
  Rect? _menuAnchor;

  void _placeMenu() {
    final active = _active;
    final layout = _layoutKey.currentState as DocumentLayout?;
    if (!mounted || active == null || layout == null) return;
    final rect = layout.getRectForPosition(DocumentPosition(nodeId: active.$1, nodePosition: TextNodePosition(offset: active.$2.start)));
    if (rect == null) return;
    final anchor = layout.getGlobalOffsetFromDocumentOffset(rect.topLeft) & rect.size;
    if (anchor != _menuAnchor) setState(() => _menuAnchor = anchor);
  }

  void _refreshItems(AdfTrigger trigger) {
    switch (trigger.kind) {
      case AdfTriggerKind.command:
        _items = filterAdfMenuItems(_commandItems(), trigger.query);
      case AdfTriggerKind.emoji:
        _items = [
          for (final (name, character) in matchEmoji(adfEmojiShortNames, trigger.query))
            AdfMenuItem(
              label: name,
              leading: Text(character, style: const TextStyle(fontSize: 18)),
              onSelected: () async => _commands.insertInline(adfEmoji(name, character)),
            ),
        ];
      case AdfTriggerKind.mention:
        _searchMentions(trigger.query);
    }
    _highlight = _items.isEmpty ? 0 : min(_highlight, _items.length - 1);
  }

  void _searchMentions(String query) {
    _searchDebounce?.cancel();
    final name = query.trim();
    _items = const [];
    if (name.isEmpty) {
      _searching = false;
      return;
    }
    _searching = true;
    _searchDebounce = Timer(const Duration(milliseconds: 250), () async {
      final people = await _mentionSearch(name);
      // Typed on while this was on its way: a newer search is coming.
      if (!mounted || _active?.$2.query != query) return;
      setState(() {
        _searching = false;
        _items = [
          for (final person in people)
            AdfMenuItem(
              label: '${person['displayName'] ?? 'Someone'}',
              subtitle: person['emailAddress'] as String?,
              leading: switch ((person['avatarUrls'] as Map?)?['24x24']) {
                final String url => ClipOval(child: JiraAvatar(url: url, size: 22)),
                _ => const Icon(Symbols.account_circle, size: 22),
              },
              onSelected: () async => _commands.insertInline(adfMention(person)),
            ),
        ];
        _highlight = 0;
      });
    });
  }

  String get _emptyText => switch (_active?.$2.kind) {
    AdfTriggerKind.mention => (_active!.$2.query.trim().isEmpty ? 'Type a name to mention someone' : 'No one by that name'),
    _ => 'No matches',
  };

  Future<void> _pick(AdfMenuItem item) async {
    final active = _active;
    if (active == null) return;
    final (nodeId, trigger) = active;
    // The typed "/head" goes; what it asked for comes in its place.
    _commands.deleteText(nodeId, trigger.start, trigger.end);
    await item.onSelected();
    if (mounted) _focusNode.requestFocus();
  }

  void _dismiss() {
    final active = _active;
    if (active == null) return;
    _dismissed = (active.$1, active.$2.start);
    _updateTrigger();
  }

  /// Ahead of the editor's own keys while a menu is open: the arrows move
  /// through it, Enter or Tab picks, Escape closes it.
  ExecutionInstruction _menuKeys({required SuperEditorContext editContext, required KeyEvent keyEvent}) {
    if (!_menuOpen || (keyEvent is! KeyDownEvent && keyEvent is! KeyRepeatEvent) || HardwareKeyboard.instance.isControlPressed) {
      return ExecutionInstruction.continueExecution;
    }
    final key = keyEvent.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _dismiss();
      return ExecutionInstruction.haltExecution;
    }
    if (_items.isEmpty) return ExecutionInstruction.continueExecution;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      setState(() => _highlight = (_highlight + step) % _items.length);
      return ExecutionInstruction.haltExecution;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.tab) {
      _pick(_items[_highlight]);
      return ExecutionInstruction.haltExecution;
    }
    return ExecutionInstruction.continueExecution;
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

  /// The menu, under the trigger character — or above it, near the bottom of
  /// the window.
  Widget _buildMenu(BuildContext overlayContext) {
    final anchor = _menuAnchor;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (_active == null || anchor == null || overlay == null || !overlay.hasSize) return const SizedBox.shrink();
    final topLeft = overlay.globalToLocal(anchor.topLeft);
    final rect = anchor;
    final size = overlay.size;
    final below = size.height - (topLeft.dy + rect.height) >= AdfMenuView.maxHeight + 16 || topLeft.dy < size.height / 2;
    return Positioned(
      left: topLeft.dx.clamp(8.0, max(8.0, size.width - AdfMenuView.width - 8)),
      top: below ? topLeft.dy + rect.height + 4 : null,
      bottom: below ? null : size.height - topLeft.dy + 4,
      child: PopoverTapGroup.wrap(
        context,
        AdfMenuView(
          items: _items,
          highlight: _highlight,
          searching: _searching,
          emptyText: _emptyText,
          onPick: _pick,
          onHighlight: (index) => setState(() => _highlight = index),
        ),
      ),
    );
  }

  // INSERTING /////////////////////////////////////////////////////////////////

  /// Puts the caret back where it last was, if a dialog or menu took it.
  void _restoreSelection() {
    final saved = _lastSelection;
    if (controller.composer.selection != null || saved == null) return;
    if (controller.document.getNodeById(saved.base.nodeId) == null || controller.document.getNodeById(saved.extent.nodeId) == null) return;
    controller.editor.execute([ChangeSelectionRequest(saved, SelectionChangeType.placeCaret, SelectionReason.userInteraction)]);
  }

  /// What "/" offers — and the toolbar's Insert menu, the blocks among them.
  List<AdfMenuItem> _commandItems() {
    final container = widget.container;
    AdfMenuItem textType(String label, IconData icon, Attribution type, List<String> keywords) => AdfMenuItem(label: label, icon: icon, keywords: keywords, onSelected: () async => _commands.setBlockType(type, toggle: false));
    return [
      textType('Text', Symbols.notes, paragraphAttribution, ['paragraph', 'plain', 'normal']),
      textType('Heading 1', Symbols.format_h1, header1Attribution, ['title', 'h1', 'heading']),
      textType('Heading 2', Symbols.format_h2, header2Attribution, ['h2', 'heading', 'subheading']),
      textType('Heading 3', Symbols.format_h3, header3Attribution, ['h3', 'heading']),
      AdfMenuItem(label: 'Bulleted list', icon: Symbols.format_list_bulleted, keywords: ['bullet', 'unordered', 'ul', 'list'], onSelected: () async => _commands.toggleList(ListItemType.unordered, toggle: false)),
      AdfMenuItem(label: 'Numbered list', icon: Symbols.format_list_numbered, keywords: ['ordered', 'number', 'ol', 'list'], onSelected: () async => _commands.toggleList(ListItemType.ordered, toggle: false)),
      AdfMenuItem(label: 'Task list', icon: Symbols.checklist, keywords: ['todo', 'task', 'checkbox', 'action'], onSelected: () async => _commands.toggleTask(toggle: false)),
      textType('Quote', Symbols.format_quote, blockquoteAttribution, ['blockquote', 'citation']),
      textType('Code block', Symbols.code_blocks, codeAttribution, ['code', 'snippet', 'pre']),
      ..._insertItems(container),
    ];
  }

  /// What can be inserted here: the toolbar's Insert menu, and the second
  /// half of the "/" menu.
  List<AdfMenuItem> _insertItems(AdfContainer container) => [
    if (container.panels) AdfMenuItem(label: 'Panel', icon: Symbols.info, keywords: ['info', 'note', 'warning', 'error', 'success', 'callout'], onSelected: () => _insertBlock(newAdfPanel())),
    if (container.expands) AdfMenuItem(label: 'Expand', icon: Symbols.expand_circle_down, keywords: ['collapse', 'toggle', 'details', 'spoiler'], onSelected: () => _insertBlock(newAdfExpand(type: container.expandType!))),
    if (container.tables) AdfMenuItem(label: 'Table', icon: Symbols.table, keywords: ['grid', 'columns', 'rows'], onSelected: () => _insertBlock(newAdfTable())),
    AdfMenuItem(label: 'Divider', icon: Symbols.horizontal_rule, keywords: ['rule', 'line', 'hr', 'separator'], onSelected: () async => _commands.insertRule()),
    AdfMenuItem(label: 'Mention', icon: Symbols.alternate_email, keywords: ['@', 'user', 'person', 'tag', 'someone'], onSelected: () async => _startMention()),
    AdfMenuItem(label: 'Emoji', icon: Symbols.sentiment_satisfied, keywords: ['smiley', 'emoticon', 'face'], onSelected: _insertEmoji),
    AdfMenuItem(label: 'Date', icon: Symbols.calendar_today, keywords: ['today', 'calendar', 'day', 'deadline'], onSelected: _insertDate),
    AdfMenuItem(label: 'Status', icon: Symbols.label, keywords: ['lozenge', 'badge', 'state'], onSelected: _insertStatus),
  ];

  /// Types an "@" — after a space, if the caret follows a word — which opens
  /// the mention menu.
  void _startMention() {
    _restoreSelection();
    final selection = controller.composer.selection;
    final node = selection == null ? null : controller.document.getNodeById(selection.extent.nodeId);
    final position = selection?.extent.nodePosition;
    if (node is! TextNode || position is! TextNodePosition) return;
    final text = node.text.toPlainText();
    final needsSpace = position.offset > 0 && text[position.offset - 1].trim().isNotEmpty;
    controller.editor.execute([InsertTextRequest(documentPosition: selection!.extent, textToInsert: needsSpace ? ' @' : '@', attributions: const {})]);
    _focusNode.requestFocus();
  }

  Future<void> _insertBlock(Map<String, dynamic> template) async {
    final block = await showAdfBlockEditor(context, template, attachments: widget.attachments, mentionSearch: widget.mentionSearch, isNew: true);
    if (block == null || !mounted) return;
    _restoreSelection();
    _commands.insertBlock(block);
  }

  Future<void> _insertEmoji() async {
    final picked = await showAdfEmojiPicker(context);
    if (picked == null || !mounted) return;
    _restoreSelection();
    _commands.insertInline(adfEmoji(picked.$1, picked.$2));
  }

  Future<void> _insertDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(now.year - 20), lastDate: DateTime(now.year + 20));
    if (day == null || !mounted) return;
    _restoreSelection();
    _commands.insertInline(adfDate(day));
  }

  Future<void> _insertStatus() async {
    final status = await showAdfStatusDialog(context);
    if (status == null || !mounted) return;
    _restoreSelection();
    _commands.insertInline(status);
  }

  /// Opens a panel, expand, quote or table in its dialog, and puts it back
  /// edited.
  Future<void> _editBlock(String nodeId) async {
    final node = controller.document.getNodeById(nodeId);
    if (node is! AdfBlockNode) return;
    final edited = await showAdfBlockEditor(context, node.adf, attachments: widget.attachments, mentionSearch: widget.mentionSearch);
    if (edited == null || !mounted) return;
    _commands.replaceBlock(nodeId, edited);
    _focusNode.requestFocus();
  }

  Future<void> _runInsert(AdfMenuItem item) async {
    _restoreSelection();
    await item.onSelected();
    if (mounted) _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => OverlayPortal(
        controller: _menuPortal,
        overlayChildBuilder: _buildMenu,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: _focusNode.hasFocus ? theme.colorScheme.primary : theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.showToolbar) ...[
                AdfEditorToolbar(controller: controller, onAfterAction: _focusNode.requestFocus, insertItems: _insertItems(widget.container), onInsert: _runInsert),
                const Divider(height: 1),
              ],
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: widget.minHeight, maxHeight: widget.maxHeight),
                child: Stack(
                  children: [
                    // Clicking the empty space under the text still means
                    // "type here": the editor's own gestures only cover the
                    // document, not the rest of the minimum height.
                    GestureDetector(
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
                            documentLayoutKey: _layoutKey,
                            // One of its own per editor: super_editor refuses
                            // two on screen sharing one — a comment edited
                            // while another is being written, a dialog's
                            // editor over the one it opened from.
                            inputRole: _inputRole,
                            stylesheet: adfEditorStylesheet(theme),
                            selectionStyle: SelectionStyles(selectionColor: theme.colorScheme.primary.withAlpha(70)),
                            // Tasks are not among super_editor's defaults (their
                            // checkbox needs the editor to tick itself), and
                            // without a builder of their own they fell through
                            // to its "unknown component" placeholder.
                            componentBuilders: [
                              AdfBlockComponentBuilder(attachments: widget.attachments, onEdit: _editBlock),
                              TaskComponentBuilder(controller.editor),
                              ...defaultComponentBuilders,
                            ],
                            keyboardActions: [_menuKeys, if (widget.onSubmit != null) _submitOnCtrlEnter, ...defaultKeyboardActions],
                            documentOverlayBuilders: [
                              DefaultCaretOverlayBuilder(caretStyle: CaretStyle(color: theme.colorScheme.primary, width: 2)),
                            ],
                          ),
                        ],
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
      'status' => lozenge('${attrs['text'] ?? ''}'.toUpperCase(), background: adfStatusColor('${attrs['color']}').withAlpha(50), foreground: scheme.onSurface),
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

// BLOCKS EDITED APART /////////////////////////////////////////////////////////

/// Shows an [AdfBlockNode] — a table, a panel, an image — through the same
/// renderer the rest of the app reads ADF with. One the editor can open in a
/// dialog (a panel, an expand, a quote, a table) carries an Edit button that
/// calls [onEdit]; anything else is marked read-only.
class AdfBlockComponentBuilder implements ComponentBuilder {
  const AdfBlockComponentBuilder({this.attachments, this.onEdit});

  final List? attachments;
  final void Function(String nodeId)? onEdit;

  @override
  SingleColumnLayoutComponentViewModel? createViewModel(Document document, DocumentNode node) {
    if (node is! AdfBlockNode) return null;
    return _AdfBlockViewModel(nodeId: node.id, createdAt: node.metadata[NodeMetadata.createdAt], adf: node.adf, caretColor: const Color(0x00000000));
  }

  @override
  Widget? createComponent(SingleColumnDocumentComponentContext componentContext, SingleColumnLayoutComponentViewModel componentViewModel) {
    if (componentViewModel is! _AdfBlockViewModel) return null;
    final onEdit = this.onEdit;
    return _AdfBlockComponent(
      componentKey: componentContext.componentKey,
      adf: componentViewModel.adf,
      attachments: attachments,
      selection: componentViewModel.selection?.nodeSelection as UpstreamDownstreamNodeSelection?,
      selectionColor: componentViewModel.selectionColor,
      onEdit: onEdit == null || !isEditableAdfBlock(componentViewModel.adf) ? null : () => onEdit(componentViewModel.nodeId),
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
  const _AdfBlockComponent({required this.componentKey, required this.adf, required this.attachments, required this.selection, required this.selectionColor, required this.onEdit});

  final GlobalKey componentKey;
  final Map<String, dynamic> adf;
  final List? attachments;
  final UpstreamDownstreamNodeSelection? selection;
  final Color selectionColor;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onEdit = this.onEdit;
    final isSelected = selection != null && !selection!.isCollapsed;
    // super_editor's own SelectableBox, minus the IgnorePointer it wraps the
    // whole block in — which would swallow the Edit button too.
    return DecoratedBox(
      decoration: BoxDecoration(color: isSelected ? selectionColor.withValues(alpha: 0.5) : Colors.transparent),
      position: DecorationPosition.foreground,
      child: BoxComponent(
        key: componentKey,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Stack(
            children: [
              // Shown, not interacted with: clicks select the block as a
              // whole, which is what lets it be deleted or moved past.
              Padding(
                padding: EdgeInsets.only(right: onEdit == null ? 16 : 36),
                child: IgnorePointer(
                  child: AdfRenderer(
                    adf: {
                      'type': 'doc',
                      'version': 1,
                      'content': [adf],
                    },
                    attachments: attachments,
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: onEdit == null
                    ? Tooltip(
                        message: 'Edit this on the website',
                        child: Icon(Symbols.lock, size: 14, color: scheme.outline),
                      )
                    : IconButton(
                        tooltip: 'Edit ${adfBlockLabel('${adf['type']}')}',
                        icon: const Icon(Symbols.edit, size: 18),
                        visualDensity: VisualDensity.compact,
                        onPressed: onEdit,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// TOOLBAR /////////////////////////////////////////////////////////////////////

/// Formatting buttons for an [AdfEditor]: marks on the selection (or on what
/// is typed next, with nothing selected), block types for the paragraph the
/// caret is in, and an Insert menu.
class AdfEditorToolbar extends StatelessWidget {
  const AdfEditorToolbar({super.key, required this.controller, this.onAfterAction, this.insertItems = const [], this.onInsert});

  final AdfEditorController controller;

  /// Called after a button acted, to hand focus back to the text.
  final VoidCallback? onAfterAction;

  /// What the Insert menu offers; no menu without any.
  final List<AdfMenuItem> insertItems;

  /// Runs an item from the Insert menu.
  final Future<void> Function(AdfMenuItem item)? onInsert;

  Future<void> _editLink(BuildContext context, AdfEditorCommands commands) async {
    final selection = commands.selection;
    if (selection == null || selection.isCollapsed) return;
    final url = await showDialog<String>(context: context, builder: (_) => PopoverTapGroup.wrap(context, const _LinkDialog()));
    if (url == null) return;
    commands.setLink(url);
    onAfterAction?.call();
  }

  @override
  Widget build(BuildContext context) {
    final commands = AdfEditorCommands(controller);
    final selection = commands.selection;
    final hasSelection = selection != null;
    final node = commands.caretNode;
    final isText = commands.isInText;
    final blockType = commands.blockType;

    Widget button(String tooltip, IconData icon, VoidCallback? onPressed, {bool active = false}) => IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 18),
      isSelected: active,
      visualDensity: VisualDensity.compact,
      onPressed: hasSelection && onPressed != null
          ? () {
              onPressed();
              onAfterAction?.call();
            }
          : null,
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        children: [
          button('Bold (Ctrl+B)', Symbols.format_bold, () => commands.toggleMark(boldAttribution), active: commands.hasMark(boldAttribution)),
          button('Italic (Ctrl+I)', Symbols.format_italic, () => commands.toggleMark(italicsAttribution), active: commands.hasMark(italicsAttribution)),
          button('Underline', Symbols.format_underlined, () => commands.toggleMark(underlineAttribution), active: commands.hasMark(underlineAttribution)),
          button('Strikethrough', Symbols.strikethrough_s, () => commands.toggleMark(strikethroughAttribution), active: commands.hasMark(strikethroughAttribution)),
          button('Inline code', Symbols.code, () => commands.toggleMark(codeAttribution), active: commands.hasMark(codeAttribution)),
          IconButton(
            tooltip: selection?.isCollapsed ?? true ? 'Select text to link it' : 'Link',
            icon: const Icon(Symbols.link, size: 18),
            isSelected: commands.linkAt() != null,
            visualDensity: VisualDensity.compact,
            onPressed: selection?.isCollapsed ?? true ? null : () => _editLink(context, commands),
          ),
          const SizedBox(height: 24, child: VerticalDivider(width: 12)),
          button('Heading', Symbols.format_h1, isText ? () => commands.setBlockType(header1Attribution) : null, active: blockType == header1Attribution),
          button('Subheading', Symbols.format_h2, isText ? () => commands.setBlockType(header2Attribution) : null, active: blockType == header2Attribution),
          button('Bulleted list', Symbols.format_list_bulleted, isText ? () => commands.toggleList(ListItemType.unordered) : null, active: node is ListItemNode && node.type == ListItemType.unordered),
          button('Numbered list', Symbols.format_list_numbered, isText ? () => commands.toggleList(ListItemType.ordered) : null, active: node is ListItemNode && node.type == ListItemType.ordered),
          button('Task list', Symbols.checklist, isText ? commands.toggleTask : null, active: node is TaskNode),
          button('Quote', Symbols.format_quote, isText ? () => commands.setBlockType(blockquoteAttribution) : null, active: blockType == blockquoteAttribution),
          button('Code block', Symbols.code_blocks, isText ? () => commands.setBlockType(codeAttribution) : null, active: blockType == codeAttribution),
          if (insertItems.isNotEmpty) ...[
            const SizedBox(height: 24, child: VerticalDivider(width: 12)),
            MenuAnchor(
              menuChildren: [
                for (final item in insertItems)
                  MenuItemButton(
                    leadingIcon: Icon(item.icon, size: 18),
                    onPressed: () => onInsert?.call(item),
                    child: Text(item.label),
                  ),
              ],
              builder: (context, menu, _) => TextButton.icon(
                icon: const Icon(Symbols.add, size: 18),
                label: const Text('Insert'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('or type /', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
            ),
          ],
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
