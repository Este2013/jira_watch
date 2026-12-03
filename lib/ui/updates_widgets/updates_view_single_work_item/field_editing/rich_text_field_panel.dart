import 'package:flutter/material.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/utils/adf_editor/adf_editor.dart';
import 'package:jira_watcher/ui/utils/expandable_panel.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_doc_renderer.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'rich_text_drafts.dart';
import 'work_item_edit_scope.dart';

/// A rich-text field — the description, the environment, a paragraph custom
/// field — as a panel to read it in, with an Edit button that turns the panel
/// into the editor in place when this user may edit it.
///
/// An empty field shows an "Add …" button where it could be filled in, and
/// [whenEmpty] (nothing, by default) where it cannot.
class RichTextFieldPanel extends StatelessWidget {
  const RichTextFieldPanel({super.key, required this.fieldId, required this.label, required this.value, this.attachments, this.startCollapsed = false, this.whenEmpty});

  final String fieldId;
  final String label;

  /// The field's ADF document as the issue holds it, or null when unset.
  final Map<String, dynamic>? value;
  final List? attachments;
  final bool startCollapsed;
  final Widget? whenEmpty;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    Widget readOnly() => value == null
        ? (whenEmpty ?? const SizedBox.shrink())
        : ExpandablePanel(label, isInitiallyExpanded: !startCollapsed, content: AdfRenderer(adf: value, attachments: attachments));

    final scope = WorkItemEditScope.maybeOf(context);
    if (scope == null) return readOnly();

    return ListenableBuilder(
      listenable: scope.drafts,
      builder: (context, _) {
        final draft = scope.drafts[fieldId];
        if (draft != null) return _RichTextEditingPanel(fieldId: fieldId, label: label, draft: draft, scope: scope, attachments: attachments);

        return FutureBuilder<Map<String, EditableFieldMeta>?>(
          future: scope.editMeta,
          builder: (context, snapshot) {
            if (snapshot.data?[fieldId]?.kind != FieldEditorKind.richText) return readOnly();
            void startEditing() => scope.drafts.start(fieldId, value);
            if (value == null) {
              return Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(icon: const Icon(Symbols.edit_note), label: Text('Add ${label.toLowerCase()}'), onPressed: startEditing),
              );
            }
            return ExpandablePanel(
              label,
              isInitiallyExpanded: !startCollapsed,
              suffix: IconButton(tooltip: 'Edit $label', icon: const Icon(Symbols.edit, size: 18), visualDensity: VisualDensity.compact, onPressed: startEditing),
              content: AdfRenderer(adf: value, attachments: attachments),
            );
          },
        );
      },
    );
  }
}

class _RichTextEditingPanel extends StatefulWidget {
  const _RichTextEditingPanel({required this.fieldId, required this.label, required this.draft, required this.scope, required this.attachments});

  final String fieldId;
  final String label;
  final RichTextDraft draft;
  final WorkItemEditScope scope;
  final List? attachments;

  @override
  State<_RichTextEditingPanel> createState() => _RichTextEditingPanelState();
}

class _RichTextEditingPanelState extends State<_RichTextEditingPanel> {
  bool _saving = false;
  String? _error;

  RichTextDraft get _draft => widget.draft;

  Future<void> _cancel() async {
    if (_draft.isChanged) {
      final discard =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text('Discard your changes to the ${widget.label.toLowerCase()}?'),
              content: const Text('What you changed will be lost.'),
              actions: [
                TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep editing')),
                FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Discard')),
              ],
            ),
          ) ??
          false;
      if (!discard) return;
    }
    widget.scope.drafts.discard(widget.fieldId);
  }

  Future<void> _save() async {
    if (_saving) return;
    // Nothing changed: no write, and no new entry in the issue's history.
    if (!_draft.isChanged) return widget.scope.drafts.discard(widget.fieldId);

    setState(() {
      _saving = true;
      _error = null;
    });

    // Jira takes the last write, whoever made it, and says nothing — so look
    // first. Someone else saving this field while it was open here would
    // otherwise lose their change without either of you knowing.
    final current = await DataModel().jiraApi.workItem(widget.scope.issueKey);
    if (!mounted) return;
    if (current != null && _draft.isOutdatedBy((current['fields'] as Map?)?[widget.fieldId])) {
      final choice = await showDialog<_ConflictChoice>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _ConflictDialog(label: widget.label),
      );
      if (!mounted) return;
      switch (choice) {
        case _ConflictChoice.overwrite:
          break;
        case _ConflictChoice.discardMine:
          widget.scope.drafts.discard(widget.fieldId);
          widget.scope.onSaved();
          return;
        case _ConflictChoice.keepEditing || null:
          setState(() => _saving = false);
          return;
      }
    }

    final result = await widget.scope.save({widget.fieldId: _draft.value}, fieldNames: {widget.fieldId: widget.label});
    if (!mounted) return;
    if (result.isOk) {
      widget.scope.drafts.discard(widget.fieldId);
      return;
    }
    setState(() {
      _saving = false;
      _error = result.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpandablePanel(
      // Its own key, so it opens expanded even where the read-only panel
      // before it had been collapsed.
      key: ValueKey('editing ${widget.fieldId}'),
      widget.label,
      suffix: Text('Editing', style: TextStyle(color: theme.colorScheme.primary)),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          // Uncapped: this sits in the Details list, which does the scrolling.
          AdfEditor(controller: _draft.controller, attachments: widget.attachments, autofocus: true, maxHeight: double.infinity, minHeight: 160, onSubmit: _save),
          if (_error case final error?) SelectableText(error, style: TextStyle(color: theme.colorScheme.error)),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              Expanded(
                child: Text('Ctrl+Enter to save', style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor)),
              ),
              TextButton(onPressed: _saving ? null : _cancel, child: const Text('Cancel')),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _ConflictChoice { keepEditing, discardMine, overwrite }

class _ConflictDialog extends StatelessWidget {
  const _ConflictDialog({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final field = label.toLowerCase();
    return AlertDialog(
      icon: const Icon(Symbols.sync_problem),
      title: Text('The $field changed while you were editing'),
      content: Text(
        'Someone saved a different $field after you opened it here. Saving yours replaces theirs completely.\n\n'
        'To keep both, copy what you wrote, discard it, and add it back to the new version.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(_ConflictChoice.discardMine), child: const Text('Discard mine')),
        TextButton(onPressed: () => Navigator.of(context).pop(_ConflictChoice.keepEditing), child: const Text('Keep editing')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error, foregroundColor: Theme.of(context).colorScheme.onError),
          onPressed: () => Navigator.of(context).pop(_ConflictChoice.overwrite),
          child: const Text('Replace theirs'),
        ),
      ],
    );
  }
}
