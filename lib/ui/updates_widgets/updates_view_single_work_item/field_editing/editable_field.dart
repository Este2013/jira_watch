import 'package:flutter/material.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/utils/widgets/anchored_popover.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'field_value_editor.dart';
import 'work_item_edit_scope.dart';

/// Makes [child] — a field's ordinary, read-only display — editable in place,
/// when this issue's edit metadata says [fieldId] can be edited and there is
/// an editor for it: a pencil shows on hover, and opens the editor against the
/// field.
///
/// Anything else — no edit scope above it, metadata still loading, a field
/// this user may not touch, one with no editor yet — gets [child] back
/// untouched, so wrapping a field costs nothing where it cannot be edited.
class EditableField extends StatelessWidget {
  const EditableField({super.key, required this.fieldId, required this.currentValue, required this.child, this.panelWidth = 360});

  final String fieldId;

  /// The field's value as the issue's JSON holds it, which the editor starts
  /// from.
  final Object? currentValue;
  final Widget child;
  final double panelWidth;

  @override
  Widget build(BuildContext context) {
    final scope = WorkItemEditScope.maybeOf(context);
    if (scope == null) return child;
    return FutureBuilder<Map<String, EditableFieldMeta>?>(
      future: scope.editMeta,
      builder: (context, snapshot) {
        final meta = snapshot.data?[fieldId];
        // Rich text is edited in its own panel (RichTextFieldPanel), not here.
        if (meta == null || !meta.kind.opensInPopover) return child;
        return _EditableFieldShell(meta: meta, scope: scope, currentValue: currentValue, panelWidth: panelWidth, child: child);
      },
    );
  }
}

class _EditableFieldShell extends StatefulWidget {
  const _EditableFieldShell({required this.meta, required this.scope, required this.currentValue, required this.panelWidth, required this.child});

  final EditableFieldMeta meta;
  final WorkItemEditScope scope;
  final Object? currentValue;
  final double panelWidth;
  final Widget child;

  @override
  State<_EditableFieldShell> createState() => _EditableFieldShellState();
}

class _EditableFieldShellState extends State<_EditableFieldShell> {
  final _popover = OverlayPortalController();
  bool _hovered = false;

  void _toggle() => setState(_popover.toggle);

  void _close() {
    if (_popover.isShowing) setState(_popover.hide);
  }

  @override
  Widget build(BuildContext context) {
    // Shown while hovered, and kept while the editor is open, so the field
    // being edited stays marked as the one being edited.
    final showPencil = _hovered || _popover.isShowing;
    return AnchoredPopover(
      controller: _popover,
      width: widget.panelWidth,
      onClosed: () => setState(() {}),
      panelBuilder: (context) => FieldEditorPanel(meta: widget.meta, scope: widget.scope, currentValue: widget.currentValue, onDone: _close),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Stack(
          // The field keeps exactly the constraints it had unwrapped — a loose
          // stack would let a field its parent stretched shrink to its content.
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned(
              top: 0,
              right: 0,
              child: AnimatedOpacity(
                opacity: showPencil ? 1 : 0,
                duration: Durations.short2,
                child: IgnorePointer(
                  ignoring: !showPencil,
                  child: IconButton.filledTonal(
                    tooltip: 'Edit ${widget.meta.name}',
                    icon: const Icon(Symbols.edit),
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                    onPressed: _toggle,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A field's editor with its name above and Cancel/Save below — what opens
/// against an editable field.
class FieldEditorPanel extends StatefulWidget {
  const FieldEditorPanel({super.key, required this.meta, required this.scope, required this.currentValue, required this.onDone});

  final EditableFieldMeta meta;
  final WorkItemEditScope scope;
  final Object? currentValue;

  /// Closes the panel — after a save went through, or on Cancel.
  final VoidCallback onDone;

  @override
  State<FieldEditorPanel> createState() => _FieldEditorPanelState();
}

class _FieldEditorPanelState extends State<FieldEditorPanel> {
  late final _controller = FieldEditController(widget.meta, initialRaw: widget.currentValue);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = _controller.problem;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    // Nothing changed: closing is the whole of it.
    if (!_controller.isChanged) return widget.onDone();

    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.scope.save({widget.meta.id: _controller.encoded}, fieldNames: {widget.meta.id: widget.meta.name});
    if (!mounted) return;
    if (result.isOk) return widget.onDone();
    setState(() {
      _saving = false;
      _error = result.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: widget.meta.name),
                if (widget.meta.required)
                  TextSpan(
                    text: ' *',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
              ],
            ),
            style: theme.textTheme.titleSmall,
          ),
          Flexible(
            child: FieldValueEditor(controller: _controller, issueKey: widget.scope.issueKey, onSubmit: _save),
          ),
          if (_error case final error?) SelectableText(error, style: TextStyle(color: theme.colorScheme.error)),
          ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(onPressed: _saving ? null : widget.onDone, child: const Text('Cancel')),
                FilledButton(
                  onPressed: _saving || _controller.problem != null ? null : _save,
                  child: _saving ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
