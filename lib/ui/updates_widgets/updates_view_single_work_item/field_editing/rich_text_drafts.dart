import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:jira_watcher/ui/utils/adf_editor/adf_editor.dart';

/// One rich-text field being edited: the editor, and what the field held when
/// editing began.
class RichTextDraft {
  RichTextDraft({required this.original}) : controller = AdfEditorController(initial: original), _originalJson = jsonEncode(original) {
    _startJson = jsonEncode(controller.toAdf());
  }

  final AdfEditorController controller;

  /// The field as Jira had it when editing began.
  final Map<String, dynamic>? original;
  final String _originalJson;

  /// The editor's own first rendering of [original]. Changes are measured
  /// against this rather than [original] itself, so a document the conversion
  /// merely writes out differently (marks in another order, two runs of text
  /// joined) does not count as edited.
  late final String _startJson;

  bool get isChanged => jsonEncode(controller.toAdf()) != _startJson;

  /// Whether [current] — the field as Jira holds it now — differs from what
  /// editing started from: someone else saved it in the meantime.
  bool isOutdatedBy(Object? current) => jsonEncode(current) != _originalJson;

  /// What a save sends: the document, or null to clear the field.
  Map<String, dynamic>? get value => controller.isBlank ? null : controller.toAdf();

  void dispose() => controller.dispose();
}

/// Rich-text edits in progress, by field.
///
/// Kept by the work item view itself rather than by the panel being edited:
/// switching to the History tab disposes the Details tab, and a save of some
/// other field refreshes the issue, and neither should cost an unfinished
/// description.
class RichTextDrafts extends ChangeNotifier {
  final Map<String, RichTextDraft> _drafts = {};

  RichTextDraft? operator [](String fieldId) => _drafts[fieldId];

  bool get isEmpty => _drafts.isEmpty;

  /// Starts editing [fieldId] from [original], or returns the edit already in
  /// progress.
  RichTextDraft start(String fieldId, Map<String, dynamic>? original) {
    final existing = _drafts[fieldId];
    if (existing != null) return existing;
    final draft = _drafts[fieldId] = RichTextDraft(original: original);
    notifyListeners();
    return draft;
  }

  void discard(String fieldId) {
    final draft = _drafts.remove(fieldId);
    if (draft == null) return;
    draft.dispose();
    notifyListeners();
  }

  /// Drops every draft — the view moved on to a different work item.
  void clear() {
    if (_drafts.isEmpty) return;
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    _drafts.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    _drafts.clear();
    super.dispose();
  }
}
