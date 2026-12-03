import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A panel that opens against [child] — below it, or above when there is more
/// room there — and closes on a click outside it or on Escape.
///
/// Built on [OverlayPortal] rather than [MenuAnchor] on purpose: a menu panel
/// measures its content's intrinsic size, which a scrolling list or a calendar
/// (a page view inside) cannot report, and that ends in a framework assertion
/// rather than a panel. This lays the panel out at a fixed width instead and
/// lets its height follow its content, up to the room available.
class AnchoredPopover extends StatefulWidget {
  const AnchoredPopover({super.key, required this.controller, required this.panelBuilder, required this.child, this.width = 360, this.onClosed});

  final OverlayPortalController controller;
  final WidgetBuilder panelBuilder;
  final Widget child;
  final double width;

  /// Called whenever the panel closes itself — an outside click, Escape.
  final VoidCallback? onClosed;

  @override
  State<AnchoredPopover> createState() => _AnchoredPopoverState();
}

class _AnchoredPopoverState extends State<AnchoredPopover> {
  final _link = LayerLink();

  /// Keeps clicks on the anchor itself from counting as outside the panel —
  /// otherwise pressing the button that opened it would close it again on the
  /// way down and reopen it on the way up.
  final _tapGroup = Object();

  static const _gap = 4.0;
  static const _margin = 12.0;

  void _close() {
    if (!widget.controller.isShowing) return;
    widget.controller.hide();
    widget.onClosed?.call();
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    final anchor = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (anchor == null || overlay == null || !anchor.attached) return const SizedBox.shrink();

    final topLeft = anchor.localToGlobal(Offset.zero, ancestor: overlay);
    final anchorRect = topLeft & anchor.size;
    final spaceBelow = overlay.size.height - anchorRect.bottom - _gap - _margin;
    final spaceAbove = anchorRect.top - _gap - _margin;
    final opensBelow = spaceBelow >= 320 || spaceBelow >= spaceAbove;
    // Right-aligned when a left-aligned panel would run off the window.
    final alignsRight = anchorRect.left + widget.width > overlay.size.width - _margin;

    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: opensBelow ? (alignsRight ? Alignment.bottomRight : Alignment.bottomLeft) : (alignsRight ? Alignment.topRight : Alignment.topLeft),
        followerAnchor: opensBelow ? (alignsRight ? Alignment.topRight : Alignment.topLeft) : (alignsRight ? Alignment.bottomRight : Alignment.bottomLeft),
        offset: Offset(0, opensBelow ? _gap : -_gap),
        child: TapRegion(
          groupId: _tapGroup,
          onTapOutside: (_) => _close(),
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
            child: FocusScope(
              child: Material(
                elevation: 8,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints.tightFor(width: widget.width).copyWith(maxHeight: max(160, opensBelow ? spaceBelow : spaceAbove)),
                  child: PopoverTapGroup(group: _tapGroup, child: Builder(builder: widget.panelBuilder)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
    link: _link,
    child: TapRegion(
      groupId: _tapGroup,
      child: OverlayPortal(controller: widget.controller, overlayChildBuilder: _buildOverlay, child: widget.child),
    ),
  );
}

/// The tap group of the [AnchoredPopover] a panel's content sits in, for what
/// that content opens in an overlay of its own — a menu, a dialog. Clicks
/// there would otherwise count as outside the popover, and close it under
/// the reader's hand.
class PopoverTapGroup extends InheritedWidget {
  const PopoverTapGroup({super.key, required this.group, required super.child});

  final Object group;

  /// [child] in the tap group of the popover around [context], if there is
  /// one; otherwise [child] as it is.
  static Widget wrap(BuildContext context, Widget child) {
    final group = context.getInheritedWidgetOfExactType<PopoverTapGroup>()?.group;
    return group == null ? child : TapRegion(groupId: group, child: child);
  }

  @override
  bool updateShouldNotify(PopoverTapGroup oldWidget) => group != oldWidget.group;
}
