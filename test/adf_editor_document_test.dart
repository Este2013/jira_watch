import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/adf_editor_document.dart';
import 'package:super_editor/super_editor.dart';

Map<String, dynamic> doc(List<Map<String, dynamic>> content) => {'type': 'doc', 'version': 1, 'content': content};

Map<String, dynamic> p(List<Map<String, dynamic>> content) => {'type': 'paragraph', 'content': content};

Map<String, dynamic> t(String text, [List<Map<String, dynamic>>? marks]) => {'type': 'text', 'text': text, 'marks': ?marks};

const strong = {'type': 'strong'};
const em = {'type': 'em'};
const code = {'type': 'code'};

/// Every fixture below is in canonical form — the shape the conversion writes
/// — so a round trip has to give back exactly what went in.
void expectRoundTrip(Map<String, dynamic> adf) {
  expect(documentToAdf(adfToDocument(adf)), adf);
}

void main() {
  group('round trips', () {
    test('paragraphs, including an empty one', () {
      expectRoundTrip(
        doc([
          p([t('Hello')]),
          {'type': 'paragraph'},
          p([t('World')]),
        ]),
      );
    });

    test('every text mark the editor offers', () {
      expectRoundTrip(
        doc([
          p([
            t('bold', [strong]),
            t(' '),
            t('italic', [em]),
            t(' '),
            t('under', [
              {'type': 'underline'},
            ]),
            t(' '),
            t('struck', [
              {'type': 'strike'},
            ]),
            t(' '),
            t('mono', [code]),
            t(' '),
            t('link', [
              {
                'type': 'link',
                'attrs': {'href': 'https://example.com'},
              },
            ]),
          ]),
        ]),
      );
    });

    test('overlapping marks come out as runs with the marks of each', () {
      expectRoundTrip(
        doc([
          p([
            t('a', [strong]),
            t('b', [strong, em]),
            t('c', [em]),
          ]),
        ]),
      );
    });

    test('hard breaks', () {
      expectRoundTrip(
        doc([
          p([
            t('line one'),
            {'type': 'hardBreak'},
            t('line two'),
          ]),
        ]),
      );
    });

    test('headings, every level', () {
      expectRoundTrip(
        doc([
          for (var level = 1; level <= 6; level++)
            {
              'type': 'heading',
              'attrs': {'level': level},
              'content': [t('Heading $level')],
            },
        ]),
      );
    });

    test('code blocks keep their language, and their text unmarked', () {
      expectRoundTrip(
        doc([
          {
            'type': 'codeBlock',
            'attrs': {'language': 'dart'},
            'content': [t('void main() {\n  print(1);\n}')],
          },
          {
            'type': 'codeBlock',
            'content': [t('no language')],
          },
          {'type': 'codeBlock'},
        ]),
      );
    });

    test('a quote of several paragraphs stays one quote', () {
      expectRoundTrip(
        doc([
          {
            'type': 'blockquote',
            'content': [
              p([t('first')]),
              p([t('second')]),
            ],
          },
        ]),
      );
    });

    test('nested lists, and an ordered list starting elsewhere than 1', () {
      expectRoundTrip(
        doc([
          {
            'type': 'bulletList',
            'content': [
              {
                'type': 'listItem',
                'content': [
                  p([t('one')]),
                  {
                    'type': 'orderedList',
                    'attrs': {'order': 1},
                    'content': [
                      {
                        'type': 'listItem',
                        'content': [
                          p([t('one.a')]),
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'type': 'listItem',
                'content': [
                  p([t('two')]),
                ],
              },
            ],
          },
          {
            'type': 'orderedList',
            'attrs': {'order': 3},
            'content': [
              {
                'type': 'listItem',
                'content': [
                  p([t('third')]),
                ],
              },
            ],
          },
        ]),
      );
    });

    test('a bullet list then an ordered list stay two lists', () {
      expectRoundTrip(
        doc([
          {
            'type': 'bulletList',
            'content': [
              {
                'type': 'listItem',
                'content': [
                  p([t('bullet')]),
                ],
              },
            ],
          },
          {
            'type': 'orderedList',
            'attrs': {'order': 1},
            'content': [
              {
                'type': 'listItem',
                'content': [
                  p([t('numbered')]),
                ],
              },
            ],
          },
        ]),
      );
    });

    test('task lists keep their ids, states and nesting', () {
      expectRoundTrip(
        doc([
          {
            'type': 'taskList',
            'attrs': {'localId': 'list-1'},
            'content': [
              {
                'type': 'taskItem',
                'attrs': {'localId': 'task-1', 'state': 'DONE'},
                'content': [t('done thing')],
              },
              {
                'type': 'taskList',
                'attrs': {'localId': 'list-2'},
                'content': [
                  {
                    'type': 'taskItem',
                    'attrs': {'localId': 'task-2', 'state': 'TODO'},
                    'content': [t('nested thing')],
                  },
                ],
              },
              {
                'type': 'taskItem',
                'attrs': {'localId': 'task-3', 'state': 'TODO'},
              },
            ],
          },
        ]),
      );
    });

    test('rules', () {
      expectRoundTrip(
        doc([
          p([t('above')]),
          {'type': 'rule'},
          p([t('below')]),
        ]),
      );
    });

    test('mentions, emoji and other inline nodes stay exactly as they were', () {
      expectRoundTrip(
        doc([
          p([
            t('Hey '),
            {
              'type': 'mention',
              'attrs': {'id': 'abc123', 'text': '@Someone', 'accessLevel': ''},
            },
            t(' look', [strong]),
            {
              'type': 'emoji',
              'attrs': {'shortName': ':clap:', 'id': '1f44f', 'text': '👏'},
            },
            {
              'type': 'status',
              'attrs': {'text': 'IN PROGRESS', 'color': 'blue', 'localId': 's1'},
            },
            t(' at '),
            {
              'type': 'inlineCard',
              'attrs': {'url': 'https://example.atlassian.net/browse/K-1'},
            },
            {
              'type': 'date',
              'attrs': {'timestamp': '1767225600000'},
            },
          ]),
        ]),
      );
    });

    test('marks the editor has no button for are carried through', () {
      expectRoundTrip(
        doc([
          p([
            t('red', [
              {
                'type': 'textColor',
                'attrs': {'color': '#ff5630'},
              },
            ]),
            t('2', [
              {
                'type': 'subsup',
                'attrs': {'type': 'sub'},
              },
            ]),
            t('titled link', [
              {
                'type': 'link',
                'attrs': {'href': 'https://example.com', 'title': 'Example'},
              },
            ]),
          ]),
        ]),
      );
    });

    test('a paragraph keeps its own alignment mark', () {
      expectRoundTrip(
        doc([
          {
            'type': 'paragraph',
            'marks': [
              {
                'type': 'alignment',
                'attrs': {'align': 'center'},
              },
            ],
            'content': [t('centred')],
          },
        ]),
      );
    });
  });

  group('what the editor cannot edit is carried through untouched', () {
    final table = {
      'type': 'table',
      'attrs': {'isNumberColumnEnabled': false, 'layout': 'default'},
      'content': [
        {
          'type': 'tableRow',
          'content': [
            {
              'type': 'tableCell',
              'content': [
                p([t('cell', [strong])]),
              ],
            },
          ],
        },
      ],
    };
    final panel = {
      'type': 'panel',
      'attrs': {'panelType': 'info'},
      'content': [
        p([t('Heads up')]),
      ],
    };
    final media = {
      'type': 'mediaSingle',
      'attrs': {'layout': 'center'},
      'content': [
        {
          'type': 'media',
          'attrs': {'id': 'f1', 'type': 'file', 'collection': ''},
        },
      ],
    };

    test('tables, panels and media become read-only blocks', () {
      final document = adfToDocument(doc([table, p([t('between')]), panel, media]));
      expect(document.whereType<AdfBlockNode>().map((n) => n.adfType), ['table', 'panel', 'mediaSingle']);
    });

    test('and are written back exactly', () {
      final out = documentToAdf(adfToDocument(doc([table, p([t('between')]), panel, media])));
      expect(out['content'], [table, p([t('between')]), panel, media]);
    });

    test('a list item holding more than text keeps the whole list as it was', () {
      final list = {
        'type': 'bulletList',
        'content': [
          {
            'type': 'listItem',
            'content': [
              p([t('item')]),
              {
                'type': 'codeBlock',
                'content': [t('x')],
              },
            ],
          },
        ],
      };
      final document = adfToDocument(doc([list]));
      expect(document.first, isA<AdfBlockNode>());
      expect(documentToAdf(document)['content'], [list]);
    });

    test('a quote holding a list stays as it was', () {
      final quote = {
        'type': 'blockquote',
        'content': [
          {
            'type': 'bulletList',
            'content': [
              {
                'type': 'listItem',
                'content': [
                  p([t('quoted item')]),
                ],
              },
            ],
          },
        ],
      };
      expect(documentToAdf(adfToDocument(doc([quote])))['content'], [quote]);
    });

    test('a heading of an impossible level stays as it was', () {
      final heading = {
        'type': 'heading',
        'attrs': {'level': 9},
        'content': [t('?')],
      };
      expect(documentToAdf(adfToDocument(doc([heading])))['content'], [heading]);
    });

    test('a document ending in one gets a paragraph to type into, dropped if left empty', () {
      final document = adfToDocument(doc([panel]));
      expect(document.last, isA<ParagraphNode>(), reason: 'the caret needs somewhere to go after the panel');
      expect(documentToAdf(document)['content'], [panel], reason: 'and it is not sent if nothing was typed');
    });

    test('that paragraph is kept once something is typed into it', () {
      final document = adfToDocument(doc([panel]));
      final paragraph = document.last as ParagraphNode;
      document.replaceNodeById(paragraph.id, paragraph.copyParagraphWith(text: AttributedText('typed after')));
      expect(documentToAdf(document)['content'], [
        panel,
        p([t('typed after')]),
      ]);
    });
  });

  group('documents the editor builds', () {
    test('inline code drops other formatting, which Jira would refuse', () {
      final text = AttributedText('mono')
        ..addAttribution(codeAttribution, const SpanRange(0, 3))
        ..addAttribution(boldAttribution, const SpanRange(0, 3))
        ..addAttribution(const LinkAttribution('https://example.com'), const SpanRange(0, 3));
      final out = documentToAdf(MutableDocument(nodes: [ParagraphNode(id: '1', text: text)]));
      expect(out['content'], [
        p([
          t('mono', [
            {
              'type': 'link',
              'attrs': {'href': 'https://example.com'},
            },
            code,
          ]),
        ]),
      ]);
    });

    test('a task list typed fresh gets the ids ADF requires', () {
      final out = documentToAdf(MutableDocument(nodes: [TaskNode(id: '1', text: AttributedText('new task'), isComplete: false)]));
      final list = (out['content'] as List).single as Map;
      final uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      expect(list['attrs']['localId'], matches(uuid));
      expect(list['content'][0]['attrs']['localId'], matches(uuid));
      expect(list['content'][0]['attrs']['state'], 'TODO');
    });

    test('a list that starts indented, with nothing above it, is a list of its own', () {
      final out = documentToAdf(MutableDocument(nodes: [ListItemNode(id: '1', itemType: ListItemType.unordered, text: AttributedText('deep'), indent: 1)]));
      expect(out['content'], [
        {
          'type': 'bulletList',
          'content': [
            {
              'type': 'listItem',
              'content': [
                p([t('deep')]),
              ],
            },
          ],
        },
      ]);
    });

    test('an indent that skips a level still nests under the item above', () {
      final out = documentToAdf(
        MutableDocument(
          nodes: [
            ListItemNode(id: '1', itemType: ListItemType.unordered, text: AttributedText('top')),
            ListItemNode(id: '2', itemType: ListItemType.unordered, text: AttributedText('two deep'), indent: 2),
          ],
        ),
      );
      final top = (out['content'] as List).single as Map;
      final item = (top['content'] as List).single as Map;
      expect((item['content'] as List)[1]['type'], 'bulletList');
      expect((item['content'] as List)[1]['content'][0]['content'][0], p([t('two deep')]));
    });

    test('editor-only formatting (spelling, composing) is not sent', () {
      final text = AttributedText('teh')..addAttribution(spellingErrorAttribution, const SpanRange(0, 2));
      expect(documentToAdf(MutableDocument(nodes: [ParagraphNode(id: '1', text: text)]))['content'], [
        p([t('teh')]),
      ]);
    });
  });

  group('blank documents', () {
    test('nothing at all becomes one empty paragraph', () {
      final document = adfToDocument(null);
      expect(document.nodeCount, 1);
      expect(isAdfDocumentBlank(document), isTrue);
    });

    test('blank lines are blank; a mention or a table is not', () {
      expect(isAdfDocumentBlank(adfToDocument(doc([p([t('   ')]), {'type': 'paragraph'}]))), isTrue);
      expect(
        isAdfDocumentBlank(
          adfToDocument(
            doc([
              p([
                {
                  'type': 'mention',
                  'attrs': {'id': 'a', 'text': '@A'},
                },
              ]),
            ]),
          ),
        ),
        isFalse,
      );
      expect(isAdfDocumentBlank(adfToDocument(doc([{'type': 'rule'}]))), isFalse);
    });
  });
}
