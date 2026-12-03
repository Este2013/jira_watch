import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/jira_work_item_data.dart';
import 'package:jira_watcher/ui/utils/adf_editor/adf_editor.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_images.dart';
import 'package:jira_watcher/ui/utils/time_utils.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_doc_renderer.dart';
import 'package:jira_watcher/ui/utils/json_viewer.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'field_editing/work_item_edit_scope.dart';

/// Model for a Comment entry
class CommentEntry {
  final String created;
  final String updated;
  final Map author;
  final Map updateAuthor;
  final dynamic body;

  final dynamic data;

  CommentEntry(
    this.data, {
    required this.created,
    required this.updated,
    required this.author,
    required this.updateAuthor,
    required this.body,
  });

  factory CommentEntry.fromJson(Map<String, dynamic> json) {
    return CommentEntry(
      json,
      created: json['created'],
      updated: json['updated'],
      author: (json['author'] as Map<String, dynamic>) as Map,
      updateAuthor: (json['updateAuthor'] as Map<String, dynamic>) as Map,
      body: json['body'],
    );
  }

  String? get id => (data as Map)['id']?.toString();
  String? get authorAccountId => author['accountId']?.toString();

  String get authorAvatar => author['avatarUrls']['32x32'];
  String get updateAuthorAvatar => updateAuthor['avatarUrls']['32x32'];
  String get authorDisplayName => author['displayName'].toString();
  String get updateAuthorDisplayName => updateAuthor['displayName'].toString();

  bool get wasUpdated => created != updated;
}

/// A page that displays the changelog for a JIRA issue given its JSON
class CommentsPage extends StatelessWidget {
  final List<CommentEntry>? _entries;

  final JiraWorkItemData workItem;

  /// Provide the raw issue JSON (with `changelog.histories` included)
  CommentsPage({
    super.key,
    required this.workItem,
  }) : _entries = (workItem.commentsData?['comments'] as List<dynamic>?)?.map((h) => CommentEntry.fromJson(h as Map<String, dynamic>)).toList().reversed.toList();

  @override
  Widget build(BuildContext context) {
    final entries = _entries ?? const [];
    final list = entries.isEmpty
        ? const Center(child: Text('There are no comments'))
        : ListView.builder(
            key: Key(workItem['key']),
            padding: const EdgeInsets.all(8),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final comment = entries[index];
              // Keyed by the comment, not its position: a new comment arrives
              // at the top, and a comment being edited must not find itself
              // holding the one above it after the list refreshes.
              return CommentListEntry(key: ValueKey(comment.id ?? comment.created), workItem: workItem, comment: comment);
            },
          );

    final scope = WorkItemEditScope.maybeOf(context);
    if (scope == null) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Above the list rather than in it: outside a scroll view the editor
        // scrolls itself, and stays put while the comments below it scroll.
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: CommentComposer(scope: scope, attachments: workItem.fields?['attachment'] as List?),
        ),
        Expanded(child: list),
      ],
    );
  }
}

/// Where a new comment is written: a quiet "Add a comment" until clicked, then
/// the rich-text editor with Send.
class CommentComposer extends StatefulWidget {
  const CommentComposer({super.key, required this.scope, this.attachments});

  final WorkItemEditScope scope;
  final List? attachments;

  @override
  State<CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<CommentComposer> {
  final _controller = AdfEditorController();
  bool _open = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _controller.isBlank) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final result = await widget.scope.addComment(_controller.toAdf());
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (result.isOk) {
        _controller.reset();
        _open = false;
      } else {
        _error = result.error;
      }
    });
  }

  Future<void> _cancel() async {
    if (!_controller.isBlank && !await _confirmDiscard(context, 'Discard this comment?')) return;
    if (!mounted) return;
    setState(() {
      _controller.reset();
      _open = false;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_open) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft, padding: const EdgeInsets.all(16)),
        icon: const Icon(Symbols.add_comment),
        label: const Text('Add a comment'),
        onPressed: () => setState(() => _open = true),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        AdfEditor(controller: _controller, attachments: widget.attachments, autofocus: true, hintText: 'Write a comment (Ctrl+Enter to send)', onSubmit: _send, maxHeight: 300),
        if (_error case final error?) SelectableText(error, style: TextStyle(color: theme.colorScheme.error)),
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              TextButton(onPressed: _sending ? null : _cancel, child: const Text('Cancel')),
              FilledButton.icon(
                onPressed: _sending || _controller.isBlank ? null : _send,
                icon: _sending ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Symbols.send),
                label: const Text('Send'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<bool> _confirmDiscard(BuildContext context, String question) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(question),
        content: const Text('What you wrote will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Discard')),
        ],
      ),
    ) ??
    false;

class CommentListEntry extends StatefulWidget {
  const CommentListEntry({
    super.key,
    required this.workItem,
    required this.comment,
  });
  final JiraWorkItemData workItem;
  final CommentEntry comment;

  @override
  State<CommentListEntry> createState() => _CommentListEntryState();
}

class _CommentListEntryState extends State<CommentListEntry> {
  /// The editor while this comment is being edited; null otherwise.
  AdfEditorController? _editor;

  /// What the editor held when editing began, to tell whether Cancel throws
  /// anything away. Taken from the editor itself rather than the comment, so
  /// the comparison is between two documents written out the same way.
  String? _editStartedWith;
  bool _busy = false;
  String? _error;

  JiraWorkItemData get workItem => widget.workItem;
  CommentEntry get comment => widget.comment;

  @override
  void dispose() {
    _editor?.dispose();
    super.dispose();
  }

  void _startEditing() {
    final editor = AdfEditorController(initial: (comment.body as Map).cast<String, dynamic>());
    setState(() {
      _editor = editor;
      _editStartedWith = jsonEncode(editor.toAdf());
      _error = null;
    });
  }

  void _closeEditor(AdfEditorController editor) {
    setState(() => _editor = null);
    editor.dispose();
  }

  Future<void> _cancelEditing() async {
    final editor = _editor;
    if (editor == null) return;
    final changed = jsonEncode(editor.toAdf()) != _editStartedWith;
    if (changed && !await _confirmDiscard(context, 'Discard your changes?')) return;
    if (mounted) _closeEditor(editor);
  }

  Future<void> _saveEditing() async {
    final editor = _editor;
    final scope = WorkItemEditScope.maybeOf(context);
    if (editor == null || scope == null || comment.id == null || _busy) return;
    if (editor.isBlank) {
      setState(() => _error = 'A comment cannot be empty. Delete it instead.');
      return;
    }
    if (jsonEncode(editor.toAdf()) == _editStartedWith) return _closeEditor(editor);
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await scope.updateComment(comment.id!, editor.toAdf());
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.isOk) {
      _closeEditor(editor);
    } else {
      setState(() => _error = result.error);
    }
  }

  Future<void> _delete() async {
    final scope = WorkItemEditScope.maybeOf(context);
    if (scope == null || comment.id == null) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Delete this comment?'),
            content: const Text('It is removed from the work item for everyone, and cannot be brought back.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error, foregroundColor: Theme.of(context).colorScheme.onError),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    final result = await scope.deleteComment(comment.id!);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = result.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = WorkItemEditScope.maybeOf(context);
    final attachments = workItem.fields?['attachment'] as List?;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // title
            Row(
              spacing: 8,
              children: [
                ClipRRect(
                  borderRadius: BorderRadiusGeometry.circular(10000),
                  child: JiraAvatar(key: Key(comment.created), url: comment.authorAvatar),
                ),
                Text(
                  'By ${comment.authorDisplayName}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Spacer(),
                TimeAgoDisplay(timeStr: comment.created),
                // Only on the reader's own comments: by default Jira lets
                // people edit and delete theirs, and nobody else's.
                if (scope != null && _editor == null)
                  FutureBuilder<Map<String, dynamic>?>(
                    future: DataModel().jiraApi.myself(),
                    builder: (context, snapshot) {
                      final me = snapshot.data?['accountId'];
                      if (me == null || me != comment.authorAccountId) return const SizedBox.shrink();
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(tooltip: 'Edit', icon: const Icon(Symbols.edit, size: 18), visualDensity: VisualDensity.compact, onPressed: _busy ? null : _startEditing),
                          IconButton(tooltip: 'Delete', icon: const Icon(Symbols.delete, size: 18), visualDensity: VisualDensity.compact, onPressed: _busy ? null : _delete),
                        ],
                      );
                    },
                  ),
              ],
            ),
            if (comment.wasUpdated)
              Padding(
                padding: EdgeInsetsGeometry.only(top: 8),
                child: Row(
                  spacing: 8,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadiusGeometry.circular(10000),
                      child: JiraAvatar(key: Key(comment.updated), url: comment.updateAuthorAvatar),
                    ),
                    Text(
                      'Updated by ${comment.updateAuthorDisplayName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Spacer(),
                    TimeAgoDisplay(timeStr: comment.updated),
                  ],
                ),
              ),
            Divider(),
            const SizedBox(height: 8),

            // body
            if (_editor case final editor?) ...[
              // No height cap: the comment grows in place and the list does
              // the scrolling, rather than a box scrolling inside a scrolling
              // list.
              AdfEditor(controller: editor, attachments: attachments, autofocus: true, maxHeight: double.infinity, onSubmit: _saveEditing),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(onPressed: _busy ? null : _cancelEditing, child: const Text('Cancel')),
                  FilledButton(
                    onPressed: _busy ? null : _saveEditing,
                    child: _busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
                  ),
                ],
              ),
            ] else if (comment.body['type'] == 'doc')
              AdfRenderer(
                adf: comment.body,
                mediaBuilder: (context, node, size) => AdfRenderer.defaultMediaBuilder(node, context, (workItem.fields!['attachment'] as List), size),
                attachments: workItem.fields!['attachment'] as List,
              ),
            if (_error case final error?) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(error, style: TextStyle(color: Theme.of(context).colorScheme.error))),

            if (kDebugMode)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.amber.shade900),
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (context) => CommentDebugDialog(comment),
                    );
                  },
                  child: Text('Debug'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class CommentDebugDialog extends StatelessWidget {
  const CommentDebugDialog(this.comment, {super.key});

  final CommentEntry comment;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Comment debugger'),
    content: SizedBox(
      width: 600,
      child: DefaultTabController(
        length: 4,

        child: Column(
          children: [
            TabBar(
              tabs: [
                Tab(
                  text: 'Basic data',
                ),
                Tab(
                  text: 'Author',
                ),
                Tab(
                  text: 'Update author',
                ),
                Tab(
                  text: 'Body',
                ),
              ],
            ),

            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: TabBarView(
                  children: [
                    Column(
                      children: [
                        Text('Basic properties', style: Theme.of(context).textTheme.titleMedium),
                        SizedBox(height: 8),
                        for (var e in (comment.data as Map).entries.where((e) => !['author', 'updateAuthor', 'body'].contains(e.key)))
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Text(e.key.toString()),
                                      Spacer(),
                                      IconButton(
                                        iconSize: 16,
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => Clipboard.setData(ClipboardData(text: e.value.toString())),
                                        icon: Icon(Symbols.content_copy),
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 100.0),
                                    child: Text(e.value.toString(), textAlign: TextAlign.end),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    Column(
                      children: [
                        Text('Author', style: Theme.of(context).textTheme.titleMedium),
                        SizedBox(height: 8),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: SelectableText(JsonEncoder.withIndent('  ').convert(comment.author)),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        Text('Update author', style: Theme.of(context).textTheme.titleMedium),
                        SizedBox(height: 8),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: SelectableText(JsonEncoder.withIndent('  ').convert(comment.updateAuthor)),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        Text('Body', style: Theme.of(context).textTheme.titleMedium),
                        SizedBox(height: 8),
                        for (var e in (comment.body as Map).entries.where((e) => !['content'].contains(e.key)))
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Row(
                                spacing: 8,
                                children: [
                                  Text(e.key.toString()),
                                  Spacer(),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 100.0),
                                    child: Text(e.value.toString(), textAlign: TextAlign.end),
                                  ),
                                  IconButton(
                                    iconSize: 16,
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => Clipboard.setData(ClipboardData(text: e.value.toString())),
                                    icon: Icon(Symbols.content_copy),
                                  ),
                                ],
                              ),
                            ),
                          ),

                        SizedBox(height: 8),
                        Row(
                          spacing: 8,
                          children: [
                            Expanded(child: Divider()),
                            Text('Body content:'),
                            IconButton(
                              iconSize: 16,
                              visualDensity: VisualDensity.compact,
                              onPressed: () => Clipboard.setData(ClipboardData(text: JsonEncoder.withIndent('  ').convert(comment.body))),
                              icon: Icon(Symbols.content_copy),
                            ),
                            Expanded(child: Divider()),
                          ],
                        ),

                        JsonViewer(data: comment.body),
                      ],
                    ),
                  ].map((w) => SingleChildScrollView(child: w)).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: Navigator.of(context).pop, child: Text('Close')),
    ],
  );
}

extension StringCasingExtension on String {
  /// Capitalizes the first letter of this string.
  ///
  /// If the string is empty, returns it unchanged.
  String capitalize() {
    if (isEmpty) return this;
    return this[0].toUpperCase() + substring(1);
  }
}
