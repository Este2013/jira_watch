import 'package:flutter/widgets.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';

import 'rich_text_drafts.dart';

/// What the single work item view offers everything inside it for editing:
/// which fields can be edited, and a way to write one and see the result.
///
/// Ambient rather than threaded through constructors, the way
/// `IssueNavigationScope` is: the fields that become editable are scattered
/// through a dozen widgets, several levels deep, most of which have no other
/// reason to know about saving. A field with no scope above it simply stays
/// read-only.
class WorkItemEditScope extends InheritedWidget {
  const WorkItemEditScope({super.key, required this.issueKey, required this.editMeta, required this.onSaved, required this.drafts, required super.child});

  final String issueKey;

  /// The issue's edit metadata. Fetched once per view and again after every
  /// write: a save can change what may be edited next.
  final Future<Map<String, EditableFieldMeta>?> editMeta;

  /// Called after a write went through, so the view fetches the issue again
  /// and shows what Jira now holds rather than what the editor sent.
  final VoidCallback onSaved;

  /// Rich-text edits in progress — owned by the view, see [RichTextDrafts].
  final RichTextDrafts drafts;

  static WorkItemEditScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WorkItemEditScope>();

  /// Writes [fields] — each already through [encodeFieldValue] — to this issue.
  Future<JiraWriteResult> save(Map<String, Object?> fields, {Map<String, String> fieldNames = const {}}) async {
    final result = await DataModel().jiraApi.editFields(issueKey, fields, fieldNames: fieldNames);
    if (result.isOk) onSaved();
    return result;
  }

  /// Moves this issue through [transitionId], filling in its screen's [fields].
  Future<JiraWriteResult> transition(String transitionId, {Map<String, Object?> fields = const {}, Map<String, String> fieldNames = const {}}) async {
    final result = await DataModel().jiraApi.transition(issueKey, transitionId, fields: fields, fieldNames: fieldNames);
    if (result.isOk) onSaved();
    return result;
  }

  /// Adds a comment to this issue — [body] an ADF document.
  Future<JiraWriteResult> addComment(Map<String, dynamic> body) => _refreshingAfter(DataModel().jiraApi.addComment(issueKey, body));

  Future<JiraWriteResult> updateComment(String commentId, Map<String, dynamic> body) => _refreshingAfter(DataModel().jiraApi.updateComment(issueKey, commentId, body));

  Future<JiraWriteResult> deleteComment(String commentId) => _refreshingAfter(DataModel().jiraApi.deleteComment(issueKey, commentId));

  Future<JiraWriteResult> _refreshingAfter(Future<JiraWriteResult> write) async {
    final result = await write;
    if (result.isOk) onSaved();
    return result;
  }

  @override
  bool updateShouldNotify(WorkItemEditScope oldWidget) => issueKey != oldWidget.issueKey || editMeta != oldWidget.editMeta || onSaved != oldWidget.onSaved || drafts != oldWidget.drafts;
}
