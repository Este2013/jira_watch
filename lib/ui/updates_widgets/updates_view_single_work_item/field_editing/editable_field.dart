import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/utils/widgets/anchored_popover.dart';
import 'package:jira_watcher/ui/utils/widgets/edit_field_button.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'field_value_editor.dart';

export 'package:jira_watcher/ui/utils/widgets/edit_field_button.dart';
import 'work_item_edit_scope.dart';

/// Makes [child] — a field's ordinary, read-only display — editable in place,
/// when this issue's edit metadata says [fieldId] can be edited and there is
/// an editor for it: an edit button fades in while the field is hovered, and
/// opens the editor against the field.
///
/// A field whose display has room for the button — a card's row, a text
/// field's suffix — takes it from [EditFieldButton.maybeOf] and places it
/// itself, when wrapped with [inlineButton]; anything else gets it floated over
/// its top-right corner.
///
/// Anything else — no edit scope above it, metadata still loading, a field
/// this user may not touch, one with no editor yet — gets [child] back
/// untouched, so wrapping a field costs nothing where it cannot be edited.
class EditableField extends StatelessWidget {
  const EditableField({super.key, required this.fieldId, required this.currentValue, required this.child, this.panelWidth = 360, this.inlineButton = false});

  final String fieldId;

  /// The field's value as the issue's JSON holds it, which the editor starts
  /// from.
  final Object? currentValue;
  final Widget child;
  final double panelWidth;

  /// Whether [child] places the edit button itself, from
  /// [EditFieldButton.maybeOf], instead of having it floated over it.
  final bool inlineButton;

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
        return _EditableFieldShell(meta: meta, scope: scope, currentValue: currentValue, panelWidth: panelWidth, inlineButton: inlineButton, child: child);
      },
    );
  }
}

class _EditableFieldShell extends StatefulWidget {
  const _EditableFieldShell({required this.meta, required this.scope, required this.currentValue, required this.panelWidth, required this.inlineButton, required this.child});

  final EditableFieldMeta meta;
  final WorkItemEditScope scope;
  final Object? currentValue;
  final double panelWidth;
  final bool inlineButton;
  final Widget child;

  @override
  State<_EditableFieldShell> createState() => _EditableFieldShellState();
}

class _EditableFieldShellState extends State<_EditableFieldShell> {
  final _popover = OverlayPortalController();

  // Shown while hovered, and kept while the editor is open, so the field
  // being edited stays marked as the one being edited. A notifier rather
  // than state: the button sits deep inside the field's own display, and
  // fading it in should not rebuild that display.
  final _showButton = ValueNotifier(false);
  bool _hovered = false;

  void _update() => _showButton.value = _hovered || _popover.isShowing;

  void _toggle() {
    _popover.toggle();
    _update();
  }

  void _close() {
    if (_popover.isShowing) _popover.hide();
    _update();
  }

  void _hover(bool hovered) {
    _hovered = hovered;
    _update();
  }

  @override
  void dispose() {
    _showButton.dispose();
    super.dispose();
  }

  // Built once: a new instance on every build would tell every field
  // holding it, through EditFieldButton, to rebuild.
  late final Widget _button = _FadingEditButton(visible: _showButton, tooltip: 'Edit ${widget.meta.name}', onPressed: _toggle);

  @override
  Widget build(BuildContext context) {
    return AnchoredPopover(
      controller: _popover,
      width: widget.panelWidth,
      onClosed: _update,
      panelBuilder: (context) => FieldEditorPanel(meta: widget.meta, scope: widget.scope, currentValue: widget.currentValue, onDone: _close),
      child: MouseRegion(
        onEnter: (_) => _hover(true),
        onExit: (_) => _hover(false),
        child: widget.inlineButton
            ? EditFieldButton(button: _button, child: widget.child)
            : Stack(
                // The field keeps exactly the constraints it had unwrapped — a
                // loose stack would let a field its parent stretched shrink to
                // its content.
                fit: StackFit.passthrough,
                children: [
                  widget.child,
                  Positioned(top: 0, right: 0, child: _button),
                ],
              ),
      ),
    );
  }
}

/// The same small pencil the rich-text panels carry in their header, faded
/// out until its field is hovered.
class _FadingEditButton extends StatelessWidget {
  const _FadingEditButton({required this.visible, required this.tooltip, required this.onPressed});

  final ValueListenable<bool> visible;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: visible,
    builder: (context, visible, child) => AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: Durations.short3,
      child: IgnorePointer(ignoring: !visible, child: child),
    ),
    child: IconButton(tooltip: tooltip, icon: const Icon(Symbols.edit, size: 18), visualDensity: VisualDensity.compact, onPressed: onPressed),
  );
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
