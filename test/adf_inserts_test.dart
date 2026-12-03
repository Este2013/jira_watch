import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/adf_inserts.dart';

void main() {
  group('findAdfTrigger', () {
    AdfTrigger? at(String text) => findAdfTrigger(text, text.length);

    test('a command at the start, or after a space', () {
      expect(at('/'), const AdfTrigger(AdfTriggerKind.command, 0, ''));
      expect(at('Hello /head'), const AdfTrigger(AdfTriggerKind.command, 6, 'head'));
    });

    test('not inside a word: a path, an address, a time', () {
      expect(at('src/lib'), isNull);
      expect(at('me@example'), isNull);
      expect(at('at 10:30'), isNull);
    });

    test('a command ends at a space; a mention may hold a full name', () {
      expect(at('/head more'), isNull);
      expect(at('@Ada Lovelace'), const AdfTrigger(AdfTriggerKind.mention, 0, 'Ada Lovelace'));
      expect(at('@a b c d'), isNull);
    });

    test('an emoji needs two letters before the menu opens', () {
      expect(at('nice :'), isNull);
      expect(at('nice :t'), isNull);
      expect(at('nice :th'), const AdfTrigger(AdfTriggerKind.emoji, 5, 'th'));
    });

    test('a new line or a caret before the trigger ends it', () {
      expect(at('/he\nllo'), isNull);
      expect(findAdfTrigger('/head', 0), isNull);
      expect(findAdfTrigger('x /head', 4), const AdfTrigger(AdfTriggerKind.command, 2, 'h'));
    });

    test('the end is where the caret is', () {
      expect(at('Hi @jo')!.end, 6);
    });
  });

  group('inserted nodes', () {
    test('a date is UTC midnight of the day, in milliseconds, as a string', () {
      expect(adfDate(DateTime(2026, 12, 3, 17, 45))['attrs'], {'timestamp': '${DateTime.utc(2026, 12, 3).millisecondsSinceEpoch}'});
    });

    test('an emoji carries its codepoints as the id, without the variation selector', () {
      expect(adfEmoji(':v:', '\u{270c}\u{fe0f}')['attrs'], {'shortName': ':v:', 'id': '270c', 'text': '\u{270c}\u{fe0f}'});
    });

    test('a mention names the account and shows the name', () {
      expect(adfMention({'accountId': 'a1', 'displayName': 'Ada'})['attrs'], {'id': 'a1', 'text': '@Ada', 'accessLevel': ''});
    });

    test('a new table has a header row and an empty paragraph in every cell', () {
      final table = newAdfTable(rows: 2, columns: 2);
      final rows = table['content'] as List;
      expect(rows, hasLength(2));
      expect([for (final cell in rows[0]['content']) cell['type']], ['tableHeader', 'tableHeader']);
      expect([for (final cell in rows[1]['content']) cell['type']], ['tableCell', 'tableCell']);
      expect(rows[1]['content'][0]['content'], [
        {'type': 'paragraph'},
      ]);
    });

    test('merged cells are spotted', () {
      expect(adfTableHasMergedCells(newAdfTable()), isFalse);
      final merged = newAdfTable();
      ((merged['content'] as List)[0]['content'][0]['attrs'] as Map)['colspan'] = 2;
      expect(adfTableHasMergedCells(merged), isTrue);
    });

    test('an emptied container still holds a paragraph', () {
      expect(adfDocumentAsContent({'type': 'doc', 'version': 1, 'content': []}), [
        {'type': 'paragraph'},
      ]);
    });
  });

  test('what may go where', () {
    expect(AdfContainer.document.tables, isTrue);
    expect(AdfContainer.panel.panels, isFalse);
    expect(AdfContainer.tableCell.tables, isFalse);
    expect(AdfContainer.tableCell.expandType, 'nestedExpand');
    expect(AdfContainer.expand.expands, isFalse);
    expect(AdfContainer.inside('tableHeader'), AdfContainer.tableCell);
  });

  test('emoji matches put names starting with the query first', () {
    final matches = matchEmoji({':smile:': 'a', ':grinning_smile:': 'b', ':sad:': 'c', ':smiley:': 'a'}, 'smi');
    expect(matches, [(':smile:', 'a'), (':grinning_smile:', 'b')]);
  });
}
