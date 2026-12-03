import 'package:flutter/widgets.dart';

/// The edit button of the editable field around a field's display — an
/// `EditableField` wrapped with `inlineButton: true` — for a display with a
/// place of its own to put it: a card's row, a text field's suffix.
class EditFieldButton extends InheritedWidget {
  const EditFieldButton({super.key, required this.button, required super.child});

  final Widget button;

  /// The button to place, or null where the field cannot be edited here.
  static Widget? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<EditFieldButton>()?.button;

  @override
  bool updateShouldNotify(EditFieldButton oldWidget) => button != oldWidget.button;
}
