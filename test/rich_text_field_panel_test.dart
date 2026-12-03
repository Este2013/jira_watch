import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/rich_text_drafts.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/rich_text_field_panel.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/work_item_edit_scope.dart';
import 'package:super_editor/super_editor_test.dart';

// Saving a change is left out: it re-reads the issue from Jira to check for a
// conflicting edit, and there is no site here.

const description = {
  'type': 'doc',
  'version': 1,
  'content': [
    {
      'type': 'paragraph',
      'content': [
        {'type': 'text', 'text': 'Steps to reproduce'},
      ],
    },
  ],
};

Future<Map<String, EditableFieldMeta>?> editable() => Future.value({
  'description': const EditableFieldMeta(id: 'description', name: 'Description', schemaType: 'string', schemaSystem: 'description', operations: ['set']),
});

/// The panel in a scrolling list, as the Details tab holds it, under a scope
/// whose drafts are passed in — so a test can tear the panel down and bring
/// it back the way switching tabs does, with the drafts living on.
Widget host({required RichTextDrafts drafts, required Future<Map<String, EditableFieldMeta>?> editMeta, Map<String, dynamic>? value = description, bool showPanel = true}) => MaterialApp(
  home: Scaffold(
    body: WorkItemEditScope(
      issueKey: 'K-1',
      editMeta: editMeta,
      onSaved: () {},
      drafts: drafts,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 100, child: Text('fields above')),
          if (showPanel) RichTextFieldPanel(fieldId: 'description', label: 'Description', value: value, whenEmpty: const Text('no description')) else const Text('History tab'),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('read-only for a field the user may not edit', (tester) async {
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: Future.value(const {})));
    await tester.pumpAndSettle();
    expect(find.text('Steps to reproduce', findRichText: true), findsOneWidget);
    expect(find.byTooltip('Edit Description'), findsNothing);
  });

  testWidgets('Edit turns the panel into the editor, inside a scrolling list', (tester) async {
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit Description'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Editing'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(drafts['description'], isNotNull);
  });

  testWidgets('an unfinished edit survives the panel going away and coming back', (tester) async {
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit Description'));
    await tester.pumpAndSettle();
    final nodeId = drafts['description']!.controller.document.first.id;
    await tester.placeCaretInParagraph(nodeId, 'Steps to reproduce'.length);
    await tester.typeImeText(': open the app');

    // The History tab, then back: the Details tab is disposed and rebuilt.
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable(), showPanel: false));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable()));
    await tester.pumpAndSettle();

    expect(find.text('Editing'), findsOneWidget, reason: 'still editing');
    expect(drafts['description']!.controller.document.first, isA<Object>());
    expect(SuperEditorInspector.findTextInComponent(nodeId).toPlainText(), 'Steps to reproduce: open the app');
  });

  testWidgets('Cancel with changes asks first; Keep editing keeps them', (tester) async {
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit Description'));
    await tester.pumpAndSettle();
    final nodeId = drafts['description']!.controller.document.first.id;
    await tester.placeCaretInParagraph(nodeId, 0);
    await tester.typeImeText('Draft: ');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard your changes to the description?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(drafts['description'], isNotNull);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(drafts['description'], isNull);
    expect(find.text('Steps to reproduce', findRichText: true), findsOneWidget, reason: 'back to the description as it was');
  });

  testWidgets('saving with nothing changed just closes, without writing', (tester) async {
    // There is no site to write to, so reaching the closed state at all shows
    // no write — nor the conflict check before one — was attempted.
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit Description'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(drafts['description'], isNull);
  });

  testWidgets('an empty field offers to be written where it can be', (tester) async {
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: editable(), value: null));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add description'));
    await tester.pumpAndSettle();
    expect(find.text('Editing'), findsOneWidget);
  });

  testWidgets('and shows whenEmpty where it cannot', (tester) async {
    final drafts = RichTextDrafts();
    addTearDown(drafts.dispose);
    await tester.pumpWidget(host(drafts: drafts, editMeta: Future.value(const {}), value: null));
    await tester.pumpAndSettle();
    expect(find.text('no description'), findsOneWidget);
    expect(find.text('Add description'), findsNothing);
  });

  group('RichTextDraft', () {
    test('knows unchanged from changed, and a document saved by someone else since', () {
      final draft = RichTextDraft(original: description);
      addTearDown(draft.dispose);
      expect(draft.isChanged, isFalse);
      expect(draft.isOutdatedBy(description), isFalse);
      expect(
        draft.isOutdatedBy({
          ...description,
          'content': [],
        }),
        isTrue,
      );
    });

    test('a blank document is sent as nothing, clearing the field', () {
      final draft = RichTextDraft(original: null);
      addTearDown(draft.dispose);
      expect(draft.value, isNull);
    });
  });
}
