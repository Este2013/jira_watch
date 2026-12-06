import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/editable_field.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/rich_text_drafts.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/work_item_edit_scope.dart';
import 'package:jira_watcher/ui/utils/widgets/key_target.dart';

// A function, not a shared future: one created out here belongs to the root
// zone, and its callbacks never run inside a test's fake-async zone.
Future<Map<String, EditableFieldMeta>?> summaryMeta() => Future.value({
  'summary': const EditableFieldMeta(id: 'summary', name: 'Summary', schemaType: 'string', schemaSystem: 'summary', required: true, operations: ['set']),
});

/// An issue's title the way the issue view shows it: no edit button, opened by
/// double-click or F2.
Widget issueTitle(String summary, {EditableFieldOpener? opener, Future<Map<String, EditableFieldMeta>?>? editMeta}) {
  opener ??= EditableFieldOpener();
  return WorkItemEditScope(
    issueKey: 'K-1',
    editMeta: editMeta ?? summaryMeta(),
    onSaved: () {},
    drafts: RichTextDrafts(),
    child: KeyTarget(
      preferred: true,
      bindings: [KeyTargetBinding(LogicalKeyboardKey.f2, opener.open)],
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: EditableField(
          fieldId: 'summary',
          currentValue: summary,
          showButton: false,
          opener: opener,
          child: Text(summary),
        ),
      ),
    ),
  );
}

Widget app(Widget body) => MaterialApp(home: Scaffold(body: body));

/// The summary editor open, editing [summary].
Finder editorFor(String summary) => find.widgetWithText(TextField, summary);

Future<void> pressF2(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.f2);
  await tester.pumpAndSettle();
}

void main() {
  group('a field edited without a button', () {
    testWidgets('shows no edit button', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit Summary'), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });

    testWidgets('opens its editor on a double-click', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Fix the thing'));
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(find.text('Fix the thing'));
      await tester.pumpAndSettle();
      expect(editorFor('Fix the thing'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('a single click does not open it', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Fix the thing'));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('its opener opens nothing while the field cannot be edited', (tester) async {
      final opener = EditableFieldOpener();
      await tester.pumpWidget(app(issueTitle('Fix the thing', opener: opener, editMeta: Future.value(const {}))));
      await tester.pumpAndSettle();
      expect(opener.open(), isFalse);

      await tester.pumpWidget(app(issueTitle('Fix the thing', opener: opener)));
      await tester.pumpAndSettle();
      expect(opener.open(), isTrue);
      await tester.pumpAndSettle();
      expect(editorFor('Fix the thing'), findsOneWidget);
    });

    testWidgets('its opener lets go once the field is gone', (tester) async {
      final opener = EditableFieldOpener();
      await tester.pumpWidget(app(issueTitle('Fix the thing', opener: opener)));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(const SizedBox()));
      expect(opener.open(), isFalse);
    });
  });

  group('F2', () {
    testWidgets('opens the summary editor', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();

      await pressF2(tester);
      expect(editorFor('Fix the thing'), findsOneWidget);
    });

    testWidgets('pressed again leaves the editor open', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();

      await pressF2(tester);
      // Focus is in the editor's own text field now, which keeps its F2.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await pressF2(tester);
      expect(editorFor('Fix the thing'), findsOneWidget);
    });

    testWidgets('with a modifier held does nothing', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('typed in a text field is left to it', (tester) async {
      await tester.pumpWidget(
        app(
          Column(
            children: [
              Expanded(child: issueTitle('Fix the thing')),
              const TextField(key: Key('other field')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('other field')));
      await tester.pump();

      await pressF2(tester);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('does nothing for an issue under a dialog', (tester) async {
      await tester.pumpWidget(app(issueTitle('Fix the thing')));
      await tester.pumpAndSettle();
      showDialog<void>(
        context: tester.element(find.text('Fix the thing')),
        builder: (_) => const AlertDialog(content: Text('Something else')),
      );
      await tester.pumpAndSettle();

      await pressF2(tester);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('goes to the issue in a dialog, not the one under it', (tester) async {
      await tester.pumpWidget(app(issueTitle('Under')));
      await tester.pumpAndSettle();
      showDialog<void>(
        context: tester.element(find.text('Under')),
        builder: (_) => Dialog(child: SizedBox(width: 400, height: 200, child: issueTitle('On top'))),
      );
      await tester.pumpAndSettle();

      await pressF2(tester);
      expect(editorFor('On top'), findsOneWidget);
      expect(editorFor('Under'), findsNothing);
    });

    testWidgets('skips an issue on a page kept alive out of sight', (tester) async {
      await tester.pumpWidget(
        app(
          IndexedStack(
            index: 1,
            children: [issueTitle('Hidden page'), issueTitle('Shown page')],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await pressF2(tester);
      expect(editorFor('Shown page'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget, reason: 'only one editor opens');
    });

    testWidgets('with two issues on screen, goes to the one last clicked', (tester) async {
      await tester.pumpWidget(
        app(
          Row(
            children: [
              Expanded(child: issueTitle('Left')),
              Expanded(child: issueTitle('Right')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Left'));
      await tester.pumpAndSettle();
      await pressF2(tester);
      expect(editorFor('Left'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget, reason: 'only one editor opens');
    });
  });
}
