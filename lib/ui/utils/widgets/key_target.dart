import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_editor/super_editor.dart' show SuperEditor;

/// A key a [KeyTarget] answers, pressed without modifiers.
class KeyTargetBinding {
  const KeyTargetBinding(this.key, this.onPressed, {this.whileTyping = false});

  /// F5 refreshes what [KeyTarget] wraps — in a search field of it too.
  KeyTargetBinding.refresh(VoidCallback onRefresh)
    : this(LogicalKeyboardKey.f5, () {
        onRefresh();
        return true;
      }, whileTyping: true);

  final LogicalKeyboardKey key;

  /// Does what the key is for; false when there was nothing to do, which
  /// leaves the key unhandled.
  final bool Function() onPressed;

  /// Whether the key still reaches this target while a text field or editor
  /// has focus — F5 does, F2 (rename) is left to the field.
  final bool whileTyping;
}

/// Makes [bindings] — whole-screen keys like F5 to refresh, F2 to edit —
/// work for [child] while it is on screen, without it having to hold focus.
///
/// One raw keyboard handler for every target, rather than a Shortcuts
/// binding: that would need focus to sit somewhere inside, and clicking text
/// or background leaves focus wherever it was (see CollapsibleSidePane).
/// Several targets are on screen at once — a list beside the issue it opened —
/// and others are mounted out of sight, on pages kept alive behind the current
/// one or under a dialog. A key goes to one target, of those visible, on top,
/// and answering it:
///
/// 1. the one last clicked or focused, or the nearest one around it; else
/// 2. a [preferred] one, the issue rather than the list beside it; else
/// 3. the last one built.
class KeyTarget extends StatefulWidget {
  const KeyTarget({super.key, required this.bindings, this.preferred = false, required this.child});

  final List<KeyTargetBinding> bindings;

  /// Wins over other targets on screen when the user has not been in any of
  /// them since.
  final bool preferred;

  final Widget child;

  @override
  State<KeyTarget> createState() => _KeyTargetState();
}

class _KeyTargetState extends State<KeyTarget> {
  static final _live = <_KeyTargetState>[];

  /// The innermost target last clicked or focused.
  static _KeyTargetState? _lastUsed;
  static PointerDownEvent? _lastClick;

  static bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isAltPressed || keyboard.isShiftPressed || keyboard.isMetaPressed) return false;

    final focused = FocusManager.instance.primaryFocus?.context;
    final typing = focused != null && (focused.findAncestorStateOfType<EditableTextState>() != null || focused.findAncestorWidgetOfExactType<SuperEditor>() != null);

    KeyTargetBinding? bindingOf(_KeyTargetState target) {
      for (final binding in target.widget.bindings) {
        if (binding.key == event.logicalKey && (binding.whileTyping || !typing)) return binding;
      }
      return null;
    }

    final candidates = [
      for (final target in _live)
        if (bindingOf(target) != null && target._isOnScreen) target,
    ];
    if (candidates.isEmpty) return false;

    _KeyTargetState? nearest(_KeyTargetState? from) {
      for (var target = from; target != null; target = target._parent) {
        if (candidates.contains(target)) return target;
      }
      return null;
    }

    final target = nearest(_lastUsed) ?? candidates.lastWhere((target) => target.widget.preferred, orElse: () => candidates.last);
    return bindingOf(target)!.onPressed();
  }

  static void _focusChanged() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return;
    final target = focused.findAncestorStateOfType<_KeyTargetState>();
    if (target != null) _lastUsed = target;
  }

  _KeyTargetState? get _parent => mounted ? context.findAncestorStateOfType<_KeyTargetState>() : null;

  /// Not on a page or tab kept alive behind another, nor under a dialog.
  bool get _isOnScreen => mounted && Visibility.of(context) && (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    if (_live.isEmpty) {
      HardwareKeyboard.instance.addHandler(_handleKey);
      FocusManager.instance.addListener(_focusChanged);
    }
    _live.add(this);
  }

  @override
  void dispose() {
    _live.remove(this);
    if (_live.isEmpty) {
      HardwareKeyboard.instance.removeHandler(_handleKey);
      FocusManager.instance.removeListener(_focusChanged);
    }
    if (_lastUsed == this) _lastUsed = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    // A click reaches every target around it, innermost first; the first to
    // see it is the one clicked.
    // Each sees its own transformed copy of it; the original is shared.
    onPointerDown: (event) {
      final click = (event.original ?? event) as PointerDownEvent;
      if (identical(click, _lastClick)) return;
      _lastClick = click;
      _lastUsed = this;
    },
    child: widget.child,
  );
}
