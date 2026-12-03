import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/ui/utils/adf_editor/adf_editor.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:super_editor/super_editor.dart';
import 'package:super_editor/super_editor_test.dart';

Map<String, dynamic> doc(List<Map<String, dynamic>> content) => {'type': 'doc', 'version': 1, 'content': content};

Widget host(AdfEditorController controller, {String? hintText}) => MaterialApp(
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [AdfEditor(controller: controller, hintText: hintText)],
      ),
    ),
  ),
);

String firstNodeId(AdfEditorController controller) => controller.document.first.id;

void main() {
  testWidgets('lays out a document with read-only blocks and inline nodes, in a dark theme too', (tester) async {
    final controller = AdfEditorController(
      initial: doc([
        {
          'type': 'paragraph',
          'content': [
            {'type': 'text', 'text': 'Hi '},
            {
              'type': 'mention',
              'attrs': {'id': 'a1', 'text': '@Someone'},
            },
          ],
        },
        {
          'type': 'panel',
          'attrs': {'panelType': 'info'},
          'content': [
            {
              'type': 'paragraph',
              'content': [
                {'type': 'text', 'text': 'Heads up'},
              ],
            },
          ],
        },
      ]),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(Theme(data: ThemeData.dark(), child: host(controller)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('@Someone'), findsOneWidget, reason: 'the mention shows as a lozenge');
    expect(find.byIcon(Symbols.lock), findsOneWidget, reason: 'the panel is marked read-only');
  });

  testWidgets('typing goes into the document, and inline nodes survive it', (tester) async {
    final controller = AdfEditorController(
      initial: doc([
        {
          'type': 'paragraph',
          'content': [
            {'type': 'text', 'text': 'Hi '},
            {
              'type': 'mention',
              'attrs': {'id': 'a1', 'text': '@Someone'},
            },
          ],
        },
      ]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller));
    await tester.pumpAndSettle();

    // After the mention: "Hi " is three characters, the mention one more.
    await tester.placeCaretInParagraph(firstNodeId(controller), 4);
    await tester.typeImeText(', look');

    expect(controller.toAdf()['content'], [
      {
        'type': 'paragraph',
        'content': [
          {'type': 'text', 'text': 'Hi '},
          {
            'type': 'mention',
            'attrs': {'id': 'a1', 'text': '@Someone'},
          },
          {'type': 'text', 'text': ', look'},
        ],
      },
    ]);
  });

  testWidgets('bold from the toolbar applies to what is typed next', (tester) async {
    final controller = AdfEditorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller));
    await tester.pumpAndSettle();

    await tester.placeCaretInParagraph(firstNodeId(controller), 0);
    await tester.tap(find.byTooltip('Bold (Ctrl+B)'));
    await tester.pump();
    await tester.typeImeText('loud');

    expect(controller.toAdf()['content'], [
      {
        'type': 'paragraph',
        'content': [
          {
            'type': 'text',
            'text': 'loud',
            'marks': [
              {'type': 'strong'},
            ],
          },
        ],
      },
    ]);
  });

  testWidgets('the list button turns the paragraph into a list item', (tester) async {
    final controller = AdfEditorController(
      initial: doc([
        {
          'type': 'paragraph',
          'content': [
            {'type': 'text', 'text': 'item'},
          ],
        },
      ]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller));
    await tester.pumpAndSettle();

    await tester.placeCaretInParagraph(firstNodeId(controller), 2);
    await tester.tap(find.byTooltip('Bulleted list'));
    await tester.pump();

    expect(controller.toAdf()['content'], [
      {
        'type': 'bulletList',
        'content': [
          {
            'type': 'listItem',
            'content': [
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': 'item'},
                ],
              },
            ],
          },
        ],
      },
    ]);
  });

  testWidgets('task items show as checkboxes, not placeholders, and ticking one is saved', (tester) async {
    final controller = AdfEditorController(
      initial: doc([
        {
          'type': 'taskList',
          'attrs': {'localId': 'l1'},
          'content': [
            {
              'type': 'taskItem',
              'attrs': {'localId': 't1', 'state': 'TODO'},
              'content': [
                {'type': 'text', 'text': 'Write the test'},
              ],
            },
          ],
        },
      ]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller));
    await tester.pumpAndSettle();

    expect(find.byType(TaskComponent), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    final item = ((controller.toAdf()['content'] as List).first as Map)['content'][0] as Map;
    expect(item['attrs']['state'], 'DONE');
  });

  testWidgets('an empty editor is blank, shows its hint, and stops being blank once typed in', (tester) async {
    final controller = AdfEditorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller, hintText: 'Add a comment'));
    await tester.pumpAndSettle();

    expect(controller.isBlank, isTrue);
    expect(find.text('Add a comment'), findsOneWidget);

    await tester.placeCaretInParagraph(firstNodeId(controller), 0);
    await tester.typeImeText('x');
    await tester.pump();
    expect(controller.isBlank, isFalse);
    expect(find.text('Add a comment'), findsNothing);
  });

  group('inside a scrolling list, the way a comment is edited in place', () {
    // Regression: under an ancestor scroll view SuperEditor turns into a
    // sliver for that scroll view, and inside the comment list it landed in
    // the editor's box layout instead — "A RenderSemanticsAnnotations expected
    // a child of type RenderBox but received _RenderSliverHybridStack".
    final withTable = doc([
      {
        'type': 'paragraph',
        'content': [
          {'type': 'text', 'text': 'Results:'},
        ],
      },
      {
        'type': 'table',
        'attrs': {'layout': 'default'},
        'content': [
          {
            'type': 'tableRow',
            'content': [
              {
                'type': 'tableCell',
                'content': [
                  {
                    'type': 'paragraph',
                    'content': [
                      {'type': 'text', 'text': 'cell'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    ]);

    Widget listHost(AdfEditorController controller, {required double maxHeight}) => MaterialApp(
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(8),
          children: [
            const Card(child: SizedBox(height: 120, child: Center(child: Text('a comment above')))),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('By me'),
                    AdfEditor(controller: controller, autofocus: true, maxHeight: maxHeight),
                  ],
                ),
              ),
            ),
            const Card(child: SizedBox(height: 120, child: Center(child: Text('a comment below')))),
          ],
        ),
      ),
    );

    for (final maxHeight in [double.infinity, 300.0]) {
      testWidgets('lays out, with a table in it (height cap $maxHeight)', (tester) async {
        final controller = AdfEditorController(initial: withTable);
        addTearDown(controller.dispose);
        await tester.pumpWidget(listHost(controller, maxHeight: maxHeight));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Symbols.lock), findsOneWidget, reason: 'the table shows, read-only');
      });
    }

    testWidgets('and still takes typing, keeping the table', (tester) async {
      final controller = AdfEditorController(initial: withTable);
      addTearDown(controller.dispose);
      await tester.pumpWidget(listHost(controller, maxHeight: double.infinity));
      await tester.pumpAndSettle();

      await tester.placeCaretInParagraph(firstNodeId(controller), 'Results:'.length);
      await tester.typeImeText(' all green');

      final content = controller.toAdf()['content'] as List;
      expect(content.first, {
        'type': 'paragraph',
        'content': [
          {'type': 'text', 'text': 'Results: all green'},
        ],
      });
      expect(content[1], withTable['content'][1], reason: 'the table comes back exactly');
    });
  });

  testWidgets('reset starts over with a fresh document', (tester) async {
    final controller = AdfEditorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller));
    await tester.pumpAndSettle();
    await tester.placeCaretInParagraph(firstNodeId(controller), 0);
    await tester.typeImeText('sent');

    controller.reset();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(controller.isBlank, isTrue);
    expect(controller.document.first, isA<ParagraphNode>());
  });
}
