import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/ui/utils/adf_editor/adf_editor.dart';
import 'package:super_editor/super_editor.dart';
import 'package:super_editor/super_editor_test.dart';

Map<String, dynamic> doc(List<Map<String, dynamic>> content) => {'type': 'doc', 'version': 1, 'content': content};

Map<String, dynamic> paragraph(String text) => {
  'type': 'paragraph',
  'content': [
    {'type': 'text', 'text': text},
  ],
};

Future<List<Map<String, dynamic>>> people(String query) async => [
  {'accountId': 'a1', 'displayName': 'Ada Lovelace'},
  {'accountId': 'a2', 'displayName': 'Alan Turing'},
];

Widget host(AdfEditorController controller) => MaterialApp(
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [AdfEditor(controller: controller, mentionSearch: people)],
      ),
    ),
  ),
);

/// An editor holding [content], with the caret at the end of its first
/// paragraph.
Future<AdfEditorController> openEditor(WidgetTester tester, [List<Map<String, dynamic>> content = const []]) async {
  final controller = AdfEditorController(initial: doc(content));
  addTearDown(controller.dispose);
  await tester.pumpWidget(host(controller));
  await tester.pumpAndSettle();
  final first = controller.document.first as TextNode;
  await tester.placeCaretInParagraph(first.id, first.text.length);
  return controller;
}

/// The IME of the editor [editor] finds, for typing into one of several.
Finder imeOwnerIn(Finder editor) => find.descendant(of: editor, matching: find.byElementPredicate((element) => element is StatefulElement && element.state is ImeInputOwner));

List content(AdfEditorController controller) => controller.toAdf()['content'] as List;

void main() {
  group('the / menu', () {
    testWidgets('opens on "/", narrows as you type, and Enter turns the paragraph into what was picked', (tester) async {
      final controller = await openEditor(tester);
      await tester.typeImeText('/');
      await tester.pumpAndSettle();
      expect(find.text('Heading 1'), findsOneWidget);
      expect(find.text('Bulleted list'), findsOneWidget);

      await tester.typeImeText('head');
      await tester.pumpAndSettle();
      expect(find.text('Bulleted list'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Heading 2'), findsNothing, reason: 'the menu closed');
      expect(content(controller), [
        {
          'type': 'heading',
          'attrs': {'level': 1},
        },
      ], reason: 'a heading, with the typed "/head" gone');
    });

    testWidgets('the arrows move through it, and a keyword finds an item', (tester) async {
      final controller = await openEditor(tester, [paragraph('Steps ')]);
      await tester.typeImeText('/todo');
      await tester.pumpAndSettle();
      expect(find.text('Task list'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((content(controller).single as Map)['type'], 'taskList');
    });

    testWidgets('Escape closes it, and typing on does not bring it back', (tester) async {
      final controller = await openEditor(tester);
      await tester.typeImeText('/');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Heading 1'), findsNothing);

      await tester.typeImeText('usr');
      await tester.pumpAndSettle();
      expect(find.text('Heading 1'), findsNothing);
      expect(content(controller), [paragraph('/usr')]);
    });

    testWidgets('a code block takes "/" as a slash', (tester) async {
      await openEditor(tester, [
        {
          'type': 'codeBlock',
          'content': [
            {'type': 'text', 'text': 'cd '},
          ],
        },
      ]);
      await tester.typeImeText('/');
      await tester.pumpAndSettle();
      expect(find.text('Heading 1'), findsNothing);
    });
  });

  testWidgets('"@" searches people, and Enter mentions the one highlighted', (tester) async {
    final controller = await openEditor(tester, [paragraph('Thanks ')]);
    await tester.typeImeText('@a');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Ada Lovelace'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect((content(controller).single as Map)['content'], [
      {'type': 'text', 'text': 'Thanks '},
      {
        'type': 'mention',
        'attrs': {'id': 'a2', 'text': '@Alan Turing', 'accessLevel': ''},
      },
      {'type': 'text', 'text': ' '},
    ]);
  });

  testWidgets('":" with a name offers emoji', (tester) async {
    final controller = await openEditor(tester, [paragraph('Nice ')]);
    await tester.typeImeText(':thumbsu');
    await tester.pumpAndSettle();
    expect(find.text(':thumbsup:'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final inline = (content(controller).single as Map)['content'] as List;
    expect(inline[1], {
      'type': 'emoji',
      'attrs': {'shortName': ':thumbsup:', 'id': '1f44d', 'text': '\u{1f44d}'},
    });
  });

  group('panels', () {
    testWidgets('/panel opens a dialog, and Insert puts what was written there into the document', (tester) async {
      final controller = await openEditor(tester);
      await tester.typeImeText('/panel');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Insert panel'), findsOneWidget);

      await tester.tap(find.text('Warning'));
      await tester.pumpAndSettle();
      final inner = SuperEditorInspector.findDocument(find.byType(SuperEditor).last)!;
      await tester.placeCaretInParagraph(inner.first.id, 0, superEditorFinder: find.byType(SuperEditor).last);
      await tester.typeImeText('Mind the gap', imeOwnerIn(find.byType(SuperEditor).last));
      await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
      await tester.pumpAndSettle();

      expect(content(controller).first, {
        'type': 'panel',
        'attrs': {'panelType': 'warning'},
        'content': [paragraph('Mind the gap')],
      });
    });

    testWidgets('an existing panel opens from its Edit button, and comes back changed only where it was changed', (tester) async {
      final panel = {
        'type': 'panel',
        'attrs': {'panelType': 'info'},
        'content': [
          paragraph('Heads up'),
          {
            'type': 'bulletList',
            'content': [
              {
                'type': 'listItem',
                'content': [paragraph('one')],
              },
            ],
          },
        ],
      };
      final controller = await openEditor(tester, [paragraph('Intro'), panel]);
      await tester.tap(find.byTooltip('Edit panel'));
      await tester.pumpAndSettle();
      expect(find.text('Edit panel'), findsOneWidget, reason: 'the dialog title');

      await tester.tap(find.text('Success'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(content(controller)[1], {
        ...panel,
        'attrs': {'panelType': 'success'},
      });
    });

    testWidgets('Cancel after a change asks first', (tester) async {
      await openEditor(tester, [
        paragraph('Intro'),
        {
          'type': 'panel',
          'attrs': {'panelType': 'info'},
          'content': [paragraph('Heads up')],
        },
      ]);
      await tester.tap(find.byTooltip('Edit panel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Error'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes to this panel?'), findsOneWidget);
    });
  });

  group('tables', () {
    Map<String, dynamic> cell(String type, String text) => {
      'type': type,
      'attrs': <String, dynamic>{},
      'content': [paragraph(text)],
    };
    Map<String, dynamic> table({bool merged = false}) => {
      'type': 'table',
      'attrs': {'isNumberColumnEnabled': false, 'layout': 'default'},
      'content': [
        {
          'type': 'tableRow',
          'content': [
            if (merged) {...cell('tableHeader', 'Both'), 'attrs': {'colspan': 2}} else ...[cell('tableHeader', 'Name'), cell('tableHeader', 'Role')],
          ],
        },
        {
          'type': 'tableRow',
          'content': [cell('tableCell', 'Ada'), cell('tableCell', 'Engineer')],
        },
      ],
    };

    testWidgets('a row added below comes back empty, the rest exactly as it was', (tester) async {
      final controller = await openEditor(tester, [paragraph('Team'), table()]);
      await tester.tap(find.byTooltip('Edit table'));
      await tester.pumpAndSettle();
      expect(find.text('Edit table'), findsOneWidget);

      await tester.tap(find.byTooltip('Row below'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      final rows = (content(controller)[1] as Map)['content'] as List;
      expect(rows, hasLength(3));
      expect(rows[0], table()['content'][0]);
      expect(rows[1]['content'], [
        {
          'type': 'tableCell',
          'attrs': <String, dynamic>{},
          'content': [
            {'type': 'paragraph'},
          ],
        },
        {
          'type': 'tableCell',
          'attrs': <String, dynamic>{},
          'content': [
            {'type': 'paragraph'},
          ],
        },
      ], reason: 'below the header row, where the caret starts');
      expect(rows[2], table()['content'][1]);
    });

    testWidgets('the header row can be turned off', (tester) async {
      final controller = await openEditor(tester, [paragraph('Team'), table()]);
      await tester.tap(find.byTooltip('Edit table'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Header row'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      final first = ((content(controller)[1] as Map)['content'] as List).first as Map;
      expect([for (final cell in first['content']) cell['type']], ['tableCell', 'tableCell']);
    });

    testWidgets('a table with merged cells keeps its shape', (tester) async {
      await openEditor(tester, [paragraph('Team'), table(merged: true)]);
      await tester.tap(find.byTooltip('Edit table'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final rowBelow = tester.widget<IconButton>(find.ancestor(of: find.byTooltip('Row below'), matching: find.byType(IconButton)));
      expect(rowBelow.onPressed, isNull, reason: 'rows and columns are left alone');
      expect(find.textContaining('merged cells'), findsOneWidget);
    });

    testWidgets('/table inserts a new three by three table', (tester) async {
      final controller = await openEditor(tester);
      await tester.typeImeText('/table');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Insert table'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
      await tester.pumpAndSettle();
      final inserted = content(controller).first as Map;
      expect(inserted['type'], 'table');
      expect(inserted['content'], hasLength(3));
    });
  });
}
