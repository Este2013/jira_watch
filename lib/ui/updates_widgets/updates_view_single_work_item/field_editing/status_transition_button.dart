import 'package:flutter/material.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/updates_widgets/issue_ui_elements.dart';
import 'package:jira_watcher/ui/utils/widgets/anchored_popover.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'field_value_editor.dart';
import 'work_item_edit_scope.dart';

/// Makes [child] — the status chip — open the issue's transitions: the moves
/// its workflow allows from here, each a click away, or a short form first
/// when the move's screen requires something (a resolution, typically).
///
/// A status is not a field like the others: it changes by transition, never
/// by setting it, which is why this is not an [EditableField].
class StatusTransitionButton extends StatefulWidget {
  const StatusTransitionButton({super.key, required this.child});

  final Widget child;

  @override
  State<StatusTransitionButton> createState() => _StatusTransitionButtonState();
}

class _StatusTransitionButtonState extends State<StatusTransitionButton> {
  final _popover = OverlayPortalController();

  void _close() {
    if (_popover.isShowing) setState(_popover.hide);
  }

  @override
  Widget build(BuildContext context) {
    final scope = WorkItemEditScope.maybeOf(context);
    if (scope == null) return widget.child;
    return AnchoredPopover(
      controller: _popover,
      width: 320,
      onClosed: () => setState(() {}),
      panelBuilder: (context) => _TransitionsPanel(scope: scope, onDone: _close),
      child: Tooltip(
        message: 'Change status',
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => setState(_popover.toggle),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              widget.child,
              Icon(_popover.isShowing ? Symbols.arrow_drop_up : Symbols.arrow_drop_down, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransitionsPanel extends StatefulWidget {
  const _TransitionsPanel({required this.scope, required this.onDone});

  final WorkItemEditScope scope;
  final VoidCallback onDone;

  @override
  State<_TransitionsPanel> createState() => _TransitionsPanelState();
}

class _TransitionsPanelState extends State<_TransitionsPanel> {
  /// Fetched each time the panel opens rather than cached: which moves are
  /// available depends on the status the issue is in now, and on conditions
  /// that can change between two looks at it.
  late final Future<List<JiraTransition>?> _transitions = DataModel().jiraApi.transitions(widget.scope.issueKey);

  /// The transition whose required fields are being filled in, if any.
  JiraTransition? _pending;
  Map<String, FieldEditController> _controllers = const {};
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _choose(JiraTransition transition) {
    if (transition.requiredInput.isEmpty) {
      _perform(transition);
      return;
    }
    setState(() {
      _pending = transition;
      _error = null;
      _controllers = {for (final field in transition.requiredInput) field.id: FieldEditController(field)};
    });
  }

  Future<void> _perform(JiraTransition transition) async {
    final problems = [
      for (final controller in _controllers.values) ?controller.problem,
    ];
    if (problems.isNotEmpty) {
      setState(() => _error = problems.join('\n'));
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    final result = await widget.scope.transition(
      transition.id,
      fields: {for (final entry in _controllers.entries) entry.key: entry.value.encoded},
      fieldNames: {for (final field in transition.fields.values) field.id: field.name},
    );
    if (!mounted) return;
    if (result.isOk) return widget.onDone();
    setState(() {
      _working = false;
      _error = result.error;
    });
  }

  Widget _target(JiraTransition transition) => CustomWorkItemStatusIndicator(transition.toStatusName, colorName: transition.toCategoryColor ?? 'medium-gray');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = _pending;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: pending != null ? _buildForm(context, pending) : _buildList(context, theme),
    );
  }

  Widget _buildList(BuildContext context, ThemeData theme) => FutureBuilder<List<JiraTransition>?>(
    future: _transitions,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      final transitions = snapshot.data;
      if (transitions == null) return const Padding(padding: EdgeInsets.all(16), child: Text('Could not load the available transitions.'));
      if (transitions.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('No transitions are available from this status.'));
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final transition in transitions)
                  ListTile(
                    dense: true,
                    enabled: !_working && transition.isAvailable && transition.canCompleteHere,
                    title: Align(alignment: Alignment.centerLeft, child: _target(transition)),
                    // The move's own name only where it says something the
                    // target status does not ("Reopen" → To Do).
                    subtitle: !transition.canCompleteHere ? const Text('Needs fields this app cannot fill in yet — use the website.') : (transition.name != transition.toStatusName ? Text(transition.name) : null),
                    trailing: transition.requiredInput.isNotEmpty && transition.canCompleteHere ? const Icon(Symbols.edit_note, size: 18) : null,
                    onTap: () => _choose(transition),
                  ),
              ],
            ),
          ),
          if (_working) const LinearProgressIndicator(),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.all(8),
              child: SelectableText(error, style: TextStyle(color: theme.colorScheme.error)),
            ),
        ],
      );
    },
  );

  Widget _buildForm(BuildContext context, JiraTransition transition) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          spacing: 8,
          children: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Symbols.arrow_back),
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: _working ? null : () => setState(() => _pending = null),
            ),
            Flexible(child: _target(transition)),
          ],
        ),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (final (index, field) in transition.requiredInput.indexed)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      Text('${field.name} *', style: theme.textTheme.labelLarge),
                      // Bounded: the choice editors size their lists with
                      // Flexible, which needs a height to flex within, and a
                      // scroll view offers none.
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 360),
                        child: FieldValueEditor(controller: _controllers[field.id]!, issueKey: widget.scope.issueKey, autofocus: index == 0),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (_error case final error?) SelectableText(error, style: TextStyle(color: theme.colorScheme.error)),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            TextButton(onPressed: _working ? null : widget.onDone, child: const Text('Cancel')),
            FilledButton(
              onPressed: _working ? null : () => _perform(transition),
              child: _working ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(transition.name),
            ),
          ],
        ),
      ],
    );
  }
}
