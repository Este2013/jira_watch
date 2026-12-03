import 'package:flutter/material.dart';

/// One thing a menu of the editor offers: a block to insert, someone to
/// mention, an emoji.
class AdfMenuItem {
  const AdfMenuItem({required this.label, required this.onSelected, this.icon, this.leading, this.subtitle, this.keywords = const []});

  final String label;
  final IconData? icon;

  /// Shown instead of [icon]: an avatar, an emoji.
  final Widget? leading;
  final String? subtitle;

  /// Other words it is found by: "/todo" finds the task list.
  final List<String> keywords;
  final Future<void> Function() onSelected;

  /// Whether typing [query] after the "/" should offer this.
  bool matches(String query) {
    final q = query.toLowerCase();
    return q.isEmpty || label.toLowerCase().contains(q) || keywords.any((keyword) => keyword.startsWith(q));
  }
}

/// [items] that match [query], those whose label starts with it first.
List<AdfMenuItem> filterAdfMenuItems(List<AdfMenuItem> items, String query) {
  final q = query.toLowerCase();
  final matching = items.where((item) => item.matches(q)).toList();
  final first = matching.where((item) => item.label.toLowerCase().startsWith(q));
  return [...first, ...matching.where((item) => !first.contains(item))];
}

/// The list that opens at the caret when "/", "@" or ":" is typed: the
/// highlighted row is what Enter picks.
class AdfMenuView extends StatefulWidget {
  const AdfMenuView({super.key, required this.items, required this.highlight, required this.onPick, required this.onHighlight, this.searching = false, this.emptyText = 'No matches'});

  final List<AdfMenuItem> items;
  final int highlight;
  final ValueChanged<AdfMenuItem> onPick;
  final ValueChanged<int> onHighlight;

  /// Still waiting for results — a user search.
  final bool searching;
  final String emptyText;

  static const width = 300.0;
  static const maxHeight = 300.0;
  static const _rowHeight = 48.0;

  @override
  State<AdfMenuView> createState() => _AdfMenuViewState();
}

class _AdfMenuViewState extends State<AdfMenuView> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(AdfMenuView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlight != widget.highlight) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  /// Scrolls the highlighted row into view, as arrowing through a long list
  /// moves it out of sight.
  void _reveal() {
    if (!_scroll.hasClients) return;
    final top = widget.highlight * AdfMenuView._rowHeight;
    final bottom = top + AdfMenuView._rowHeight;
    final position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > position.pixels + position.viewportDimension) {
      _scroll.jumpTo(bottom - position.viewportDimension);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget message(String text, {bool busy = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        spacing: 12,
        children: [
          if (busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          Flexible(
            child: Text(text, style: TextStyle(color: theme.hintColor)),
          ),
        ],
      ),
    );

    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: AdfMenuView.width,
        child: widget.items.isEmpty
            ? message(widget.searching ? 'Searching…' : widget.emptyText, busy: widget.searching)
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: AdfMenuView.maxHeight),
                child: ListView.builder(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemExtent: AdfMenuView._rowHeight,
                  itemCount: widget.items.length,
                  itemBuilder: (context, index) {
                    final item = widget.items[index];
                    return MouseRegion(
                      onEnter: (_) => widget.onHighlight(index),
                      child: ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        selected: index == widget.highlight,
                        selectedTileColor: theme.colorScheme.secondaryContainer,
                        selectedColor: theme.colorScheme.onSecondaryContainer,
                        leading: SizedBox(width: 24, child: Center(child: item.leading ?? Icon(item.icon, size: 20))),
                        title: Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: item.subtitle == null ? null : Text(item.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => widget.onPick(item),
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}
