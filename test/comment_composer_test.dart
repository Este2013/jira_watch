import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/rich_text_drafts.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/work_item_edit_scope.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/work_item_comments_view.dart';
import 'package:super_editor/super_editor_test.dart';

// Sending is left out: it writes to Jira, and there is no site here.

Widget host() {
  late final WorkItemEditScope scope;
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) {
          scope = WorkItemEditScope(issueKey: 'K-1', editMeta: Future.value(const {}), onSaved: () {}, drafts: RichTextDrafts(), child: const SizedBox());
          return Padding(padding: const EdgeInsets.all(16), child: CommentComposer(scope: scope));
        },
      ),
    ),
  );
}

FilledButton sendButton(WidgetTester tester) => tester.widget<FilledButton>(find.ancestor(of: find.text('Send'), matching: find.byWidgetPredicate((w) => w is FilledButton)));

void main() {
  testWidgets('opens into an editor, with Send disabled until something is written', (tester) async {
    await tester.pumpWidget(host());
    expect(find.text('Add a comment'), findsOneWidget);

    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    expect(find.text('Send'), findsOneWidget);
    expect(sendButton(tester).onPressed, isNull, reason: 'Jira refuses an empty comment');

    await tester.placeCaretInParagraph(SuperEditorInspector.findDocument()!.first.id, 0);
    await tester.typeImeText('Looks good');
    await tester.pump();
    expect(sendButton(tester).onPressed, isNotNull);
  });

  testWidgets('Cancel on an empty comment just closes', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Add a comment'), findsOneWidget);
  });

  testWidgets('Cancel on a written comment asks first, and can keep it', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.text('Add a comment'));
    await tester.pumpAndSettle();
    await tester.placeCaretInParagraph(SuperEditorInspector.findDocument()!.first.id, 0);
    await tester.typeImeText('Half a thought');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this comment?'), findsOneWidget);

    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Send'), findsOneWidget, reason: 'still open, with the text kept');
    expect(SuperEditorInspector.findTextInComponent(SuperEditorInspector.findDocument()!.first.id).toPlainText(), 'Half a thought');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Add a comment'), findsOneWidget);
  });
}
