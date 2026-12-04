import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_editor/super_editor.dart' show SuperEditor;

import 'editable_field.dart';

/// Opens [opener]'s field — an issue's summary — when F2 is pressed while
/// [child], the issue's view, is on screen.
///
/// One raw keyboard handler for every instance, rather than a Shortcuts
/// binding: that would need focus to sit somewhere inside the view, and
/// clicking its text or background leaves focus wherever it was (see
/// CollapsibleSidePane). Several issue views can be mounted at once — the
/// Updates and Work items pages are both kept alive, and a dialog can show an
/// issue over another — so F2 goes to the one that is visible and on top,
/// preferring the one holding focus, then the one last clicked.
///
/// F2 pressed in a text field or rich-text editor is left to it.
class F2EditShortcut extends StatefulWidget {
  const F2EditShortcut({super.key, required this.opener, required this.child});

  final EditableFieldOpener opener;
  final Widget child;

  @override
  State<F2EditShortcut> createState() => _F2EditShortcutState();
}

class _F2EditShortcutState extends State<F2EditShortcut> {
  static final _live = <_F2EditShortcutState>{};
  static _F2EditShortcutState? _lastClicked;

  static bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.f2) return false;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isAltPressed || keyboard.isShiftPressed || keyboard.isMetaPressed) return false;

    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null && (focused.findAncestorStateOfType<EditableTextState>() != null || focused.findAncestorWidgetOfExactType<SuperEditor>() != null)) return false;

    final onScreen = _live.where((shortcut) => shortcut._isOnScreen).toList();
    if (onScreen.isEmpty) return false;
    final focusedOne = focused?.findAncestorStateOfType<_F2EditShortcutState>();
    final target = onScreen.contains(focusedOne)
        ? focusedOne!
        : onScreen.contains(_lastClicked)
        ? _lastClicked!
        : onScreen.last;
    return target.widget.opener.open();
  }

  /// Not on a page or tab kept alive behind another, nor under a dialog.
  bool get _isOnScreen => mounted && Visibility.of(context) && (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    if (_live.isEmpty) HardwareKeyboard.instance.addHandler(_handleKey);
    _live.add(this);
  }

  @override
  void dispose() {
    _live.remove(this);
    if (_live.isEmpty) HardwareKeyboard.instance.removeHandler(_handleKey);
    if (_lastClicked == this) _lastClicked = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => _lastClicked = this,
    child: widget.child,
  );
}
