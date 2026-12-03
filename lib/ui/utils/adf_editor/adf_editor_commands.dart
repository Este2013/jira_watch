import 'package:jira_watcher/models/adf_editor_document.dart';
import 'package:super_editor/super_editor.dart';

import 'adf_editor.dart';

/// What can be done to an [AdfEditorController]'s document, in one place for
/// the toolbar and the "/" menu to share.
class AdfEditorCommands {
  const AdfEditorCommands(this.controller);

  final AdfEditorController controller;

  Editor get _editor => controller.editor;
  Document get _document => controller.document;

  DocumentSelection? get selection => controller.composer.selection;

  DocumentNode? get caretNode {
    final selection = this.selection;
    return selection == null ? null : _document.getNodeById(selection.extent.nodeId);
  }

  /// Whether the caret is in text that block types and lists apply to.
  bool get isInText {
    final node = caretNode;
    return node is ParagraphNode || node is ListItemNode || node is TaskNode;
  }

  // MARKS /////////////////////////////////////////////////////////////////////

  bool hasMark(Attribution attribution) {
    final selection = this.selection;
    if (selection == null) return false;
    if (selection.isCollapsed) return controller.composer.preferences.currentAttributions.contains(attribution);
    final node = caretNode;
    final position = selection.extent.nodePosition;
    if (node is! TextNode || position is! TextNodePosition) return false;
    final offset = position.offset == 0 ? 0 : position.offset - 1;
    return offset < node.text.length && node.text.getAllAttributionsAt(offset).contains(attribution);
  }

  void toggleMark(Attribution attribution) {
    final selection = this.selection;
    if (selection == null) return;
    if (selection.isCollapsed) {
      controller.composer.preferences.toggleStyles({attribution});
    } else {
      _editor.execute([
        ToggleTextAttributionsRequest(documentRange: selection, attributions: {attribution}),
      ]);
    }
  }

  LinkAttribution? linkAt() {
    final node = caretNode;
    final position = selection?.extent.nodePosition;
    if (node is! TextNode || position is! TextNodePosition) return null;
    final offset = position.offset == 0 ? 0 : position.offset - 1;
    if (offset >= node.text.length) return null;
    return node.text.getAllAttributionsAt(offset).whereType<LinkAttribution>().firstOrNull;
  }

  /// Links the selected text to [url]; an empty [url] removes the link.
  void setLink(String url) {
    final selection = this.selection;
    if (selection == null || selection.isCollapsed) return;
    final existing = linkAt();
    _editor.execute([
      if (existing != null) RemoveTextAttributionsRequest(documentRange: selection, attributions: {existing}),
      if (url.isNotEmpty) AddTextAttributionsRequest(documentRange: selection, attributions: {LinkAttribution(url)}),
    ]);
  }

  // BLOCK TYPES ///////////////////////////////////////////////////////////////

  Object? get blockType => caretNode?.metadata[NodeMetadata.blockType];

  /// Makes the caret's paragraph a heading, quote or code block — or, with
  /// [toggle], back to a plain paragraph when it already is one.
  void setBlockType(Attribution blockType, {bool toggle = true}) {
    final node = caretNode;
    if (node == null) return;
    _editor.execute([
      if (node is ListItemNode) ConvertListItemToParagraphRequest(nodeId: node.id),
      if (node is TaskNode) ConvertTaskToParagraphRequest(nodeId: node.id),
      ChangeParagraphBlockTypeRequest(nodeId: node.id, blockType: toggle && this.blockType == blockType ? paragraphAttribution : blockType),
    ]);
  }

  void toggleList(ListItemType type, {bool toggle = true}) {
    final node = caretNode;
    if (node == null) return;
    if (node is ListItemNode && node.type == type) {
      if (toggle) _editor.execute([ConvertListItemToParagraphRequest(nodeId: node.id)]);
      return;
    }
    _editor.execute([
      if (node is ListItemNode)
        ChangeListItemTypeRequest(nodeId: node.id, newType: type)
      else ...[
        if (node is TaskNode) ConvertTaskToParagraphRequest(nodeId: node.id),
        ConvertParagraphToListItemRequest(nodeId: node.id, type: type),
      ],
    ]);
  }

  void toggleTask({bool toggle = true}) {
    final node = caretNode;
    if (node == null) return;
    if (node is TaskNode) {
      if (toggle) _editor.execute([ConvertTaskToParagraphRequest(nodeId: node.id)]);
      return;
    }
    _editor.execute([
      if (node is ListItemNode) ConvertListItemToParagraphRequest(nodeId: node.id),
      ConvertParagraphToTaskRequest(nodeId: node.id),
    ]);
  }

  // INSERTING /////////////////////////////////////////////////////////////////

  void insertRule() => insertNode(HorizontalRuleNode(id: Editor.createNodeId()));

  /// Inserts a block the editor holds as ADF — a panel, a table — at the
  /// caret, and returns its node id.
  String? insertBlock(Map<String, dynamic> adf) {
    final node = AdfBlockNode(id: Editor.createNodeId(), adf: adf);
    return insertNode(node) ? node.id : null;
  }

  /// Inserts [node] at the caret: splitting a paragraph around it, or after
  /// whatever other text the caret is in. There is always somewhere to type
  /// after it.
  bool insertNode(DocumentNode node) {
    final selection = this.selection;
    final caretNode = this.caretNode;
    if (selection == null || caretNode == null) return false;
    if (caretNode is ParagraphNode) {
      _editor.execute([InsertNodeAtCaretRequest(node: node)]);
      return _document.getNodeById(node.id) != null;
    }
    // A list item or task: super_editor only inserts into paragraphs, so the
    // block goes after the item, with a paragraph after it to carry on in.
    final paragraph = ParagraphNode(id: Editor.createNodeId(), text: AttributedText());
    _editor.execute([
      InsertNodeAfterNodeRequest(existingNodeId: caretNode.id, newNode: node),
      InsertNodeAfterNodeRequest(existingNodeId: node.id, newNode: paragraph),
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(nodeId: paragraph.id, nodePosition: const TextNodePosition(offset: 0)),
        ),
        SelectionChangeType.insertContent,
        SelectionReason.contentChange,
      ),
    ]);
    return true;
  }

  /// Puts [adf] — a mention, an emoji, a date — at the caret, with a space
  /// after it to carry on typing from.
  void insertInline(Map<String, dynamic> adf) {
    if (caretNode is! TextNode) return;
    _editor.execute([InsertInlinePlaceholderAtCaretRequest(AdfInlineNode(adf))]);
    _editor.execute([
      InsertTextRequest(documentPosition: selection!.extent, textToInsert: ' ', attributions: const {}),
    ]);
  }

  /// Replaces the block at [nodeId] with [adf], as one undoable edit, and
  /// puts the caret after it.
  void replaceBlock(String nodeId, Map<String, dynamic> adf) {
    final old = _document.getNodeById(nodeId);
    if (old == null) return;
    final node = AdfBlockNode(id: Editor.createNodeId(), adf: adf, metadata: Map.of(old.metadata));
    _editor.execute([
      ReplaceNodeRequest(existingNodeId: nodeId, newNode: node),
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(nodeId: node.id, nodePosition: const UpstreamDownstreamNodePosition.downstream()),
        ),
        SelectionChangeType.alteredContent,
        SelectionReason.contentChange,
      ),
    ]);
  }

  /// Deletes [start] to [end] of the text in [nodeId] — a typed "/head" the
  /// menu has acted on — leaving the caret where it began.
  void deleteText(String nodeId, int start, int end) {
    if (end <= start) return;
    _editor.execute([
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(nodeId: nodeId, nodePosition: TextNodePosition(offset: start)),
        ),
        SelectionChangeType.deleteContent,
        SelectionReason.contentChange,
      ),
      DeleteContentRequest(
        documentRange: DocumentRange(
          start: DocumentPosition(nodeId: nodeId, nodePosition: TextNodePosition(offset: start)),
          end: DocumentPosition(nodeId: nodeId, nodePosition: TextNodePosition(offset: end)),
        ),
      ),
    ]);
  }
}
