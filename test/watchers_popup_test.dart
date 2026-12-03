import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/work_item_details_view.dart';

// Watching and listing the watchers both reach Jira, and there is no site
// here: these watches have no `self` link, so there is nothing to list.

Widget host(Map watches) => MaterialApp(
  home: Scaffold(
    body: Center(child: WatchersPopup(issueKey: 'K-1', watches: watches)),
  ),
);

void main() {
  testWidgets('offers to start watching when you are not', (tester) async {
    await tester.pumpWidget(host({'isWatching': false, 'watchCount': 0}));
    await tester.pumpAndSettle();
    expect(find.text('Start watching'), findsOneWidget);
    expect(find.text('Watchers (0)'), findsOneWidget);
    expect(find.text('No one is watching this work item.'), findsOneWidget);
  });

  testWidgets('and to stop when you are', (tester) async {
    await tester.pumpWidget(host({'isWatching': true, 'watchCount': 1}));
    await tester.pumpAndSettle();
    expect(find.text('Stop watching'), findsOneWidget);
  });
}
