import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/ui/utils/widgets/key_target.dart';

void main() {
  /// Which targets F5 refreshed, in order.
  late List<String> refreshed;
  setUp(() => refreshed = []);

  Widget target(String name, {bool preferred = false, Widget? child}) => KeyTarget(
    preferred: preferred,
    bindings: [KeyTargetBinding.refresh(() => refreshed.add(name))],
    child: child ?? SizedBox.expand(child: Center(child: Text(name))),
  );

  /// A list with a search field beside the issue it opened, like the Updates
  /// page and a search tab.
  Widget listAndIssue() => MaterialApp(
    home: Scaffold(
      body: Row(
        children: [
          Expanded(
            child: target(
              'list',
              child: const Column(
                children: [
                  TextField(key: Key('search')),
                  Expanded(child: Center(child: Text('list'))),
                ],
              ),
            ),
          ),
          Expanded(child: target('issue', preferred: true)),
        ],
      ),
    ),
  );

  Future<bool> pressF5(WidgetTester tester) => tester.sendKeyEvent(LogicalKeyboardKey.f5);

  testWidgets('refreshes the issue opened, by default', (tester) async {
    await tester.pumpWidget(listAndIssue());
    expect(await pressF5(tester), isTrue);
    expect(refreshed, ['issue']);
  });

  testWidgets('refreshes the list once it was clicked, and the issue again once that was', (tester) async {
    await tester.pumpWidget(listAndIssue());
    await tester.tap(find.text('list'));
    await pressF5(tester);
    await tester.tap(find.text('issue'));
    await pressF5(tester);
    expect(refreshed, ['list', 'issue']);
  });

  testWidgets('refreshes the list while typing in its search field', (tester) async {
    await tester.pumpWidget(listAndIssue());
    await tester.tap(find.byKey(const Key('search')));
    await tester.pump();
    await pressF5(tester);
    expect(refreshed, ['list']);
  });

  testWidgets('follows focus moved by keyboard', (tester) async {
    await tester.pumpWidget(listAndIssue());
    await tester.tap(find.text('issue'));
    // Focus moved into the list without a click there, as Tab would.
    tester.state<EditableTextState>(find.byType(EditableText)).widget.focusNode.requestFocus();
    await tester.pump();
    await pressF5(tester);
    expect(refreshed, ['list']);
  });

  testWidgets('a click inside a target with no refresh goes to the nearest one around it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: target(
                  'outer',
                  child: KeyTarget(
                    bindings: [KeyTargetBinding(LogicalKeyboardKey.f2, () => true)],
                    child: const SizedBox.expand(child: Center(child: Text('inner'))),
                  ),
                ),
              ),
              Expanded(child: target('issue', preferred: true)),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('inner'));
    await pressF5(tester);
    expect(refreshed, ['outer']);
  });

  testWidgets('goes to a dialog, not what is under it', (tester) async {
    await tester.pumpWidget(listAndIssue());
    await tester.tap(find.text('list'));
    showDialog<void>(
      context: tester.element(find.text('issue')),
      builder: (_) => Dialog(child: SizedBox(width: 300, height: 200, child: target('dialog issue', preferred: true))),
    );
    await tester.pumpAndSettle();
    await pressF5(tester);
    expect(refreshed, ['dialog issue']);
  });

  testWidgets('a dialog with nothing to refresh leaves the key unhandled', (tester) async {
    await tester.pumpWidget(listAndIssue());
    showDialog<void>(
      context: tester.element(find.text('issue')),
      builder: (_) => const AlertDialog(content: Text('Something else')),
    );
    await tester.pumpAndSettle();
    expect(await pressF5(tester), isFalse);
    expect(refreshed, isEmpty);
  });

  testWidgets('skips a page kept alive out of sight, even if it was the last clicked', (tester) async {
    var page = 0;
    late StateSetter setPage;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setPage = setState;
              return IndexedStack(index: page, children: [target('first page'), target('second page')]);
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('first page'));
    setPage(() => page = 1);
    await tester.pump();
    await pressF5(tester);
    expect(refreshed, ['second page']);
  });

  testWidgets('with a modifier held does nothing', (tester) async {
    await tester.pumpWidget(listAndIssue());
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await pressF5(tester);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(refreshed, isEmpty);
  });
}
