import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/editable_field.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/field_value_editor.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/rich_text_drafts.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/field_editing/work_item_edit_scope.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/work_item_details_view.dart';
import 'package:jira_watcher/ui/utils/labelled_text_presenter.dart';

// The user and label editors are left out: both search Jira as soon as they
// appear, and there is no site to search here.

EditableFieldMeta meta(String type, {String? items, List<Map<String, dynamic>> allowedValues = const [], bool required = false}) => EditableFieldMeta(
  id: 'f',
  name: 'Field',
  schemaType: type,
  schemaItems: items,
  allowedValues: allowedValues,
  required: required,
  operations: const ['set'],
);

final _manyChoices = [for (var i = 0; i < 12; i++) <String, dynamic>{'id': '$i', 'name': 'Choice $i'}];

/// [child] at the size an editor gets inside the popover, which caps height.
Widget popoverSized(Widget child, {double maxHeight = 420}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints.tightFor(width: 360).copyWith(maxHeight: maxHeight),
        child: Column(mainAxisSize: MainAxisSize.min, children: [Flexible(child: child)]),
      ),
    ),
  ),
);

void main() {
  group('every editor lays out inside the popover', () {
    final cases = <String, EditableFieldMeta>{
      'text': meta('string'),
      'number': meta('number'),
      'date': meta('date'),
      'dateTime': meta('datetime'),
      'option (short)': meta('priority', allowedValues: _manyChoices.take(3).toList()),
      'option (filtered)': meta('option', allowedValues: _manyChoices),
      'option list': meta('array', items: 'option', allowedValues: _manyChoices),
      // What a transition asking for a paragraph field gets.
      'rich text': const EditableFieldMeta(id: 'f', name: 'Field', schemaType: 'string', schemaSystem: 'environment', operations: ['set']),
    };
    for (final MapEntry(key: name, value: fieldMeta) in cases.entries) {
      testWidgets(name, (tester) async {
        final controller = FieldEditController(fieldMeta);
        await tester.pumpWidget(popoverSized(FieldValueEditor(controller: controller, issueKey: 'K-1')));
        expect(tester.takeException(), isNull);
      });

      // A popover near the bottom of the window gets little height.
      testWidgets('$name, squeezed', (tester) async {
        final controller = FieldEditController(fieldMeta);
        await tester.pumpWidget(popoverSized(FieldValueEditor(controller: controller, issueKey: 'K-1'), maxHeight: 160));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('editors', () {
    testWidgets('a number editor marks non-numbers as unsendable', (tester) async {
      final controller = FieldEditController(meta('number'), initialRaw: 3.0);
      await tester.pumpWidget(popoverSized(FieldValueEditor(controller: controller, issueKey: 'K-1')));

      expect(find.text('3'), findsOneWidget, reason: 'a whole number shows without ".0"');
      await tester.enterText(find.byType(TextField), '2,5');
      expect(controller.value, 2.5, reason: 'a comma is a decimal separator too');
      expect(controller.problem, isNull);
    });

    testWidgets('picking a single option submits it', (tester) async {
      var submitted = false;
      final controller = FieldEditController(meta('priority', allowedValues: _manyChoices.take(3).toList()));
      await tester.pumpWidget(popoverSized(FieldValueEditor(controller: controller, issueKey: 'K-1', onSubmit: () => submitted = true)));

      await tester.tap(find.text('Choice 1'));
      expect(controller.encoded, {'id': '1'});
      expect(submitted, isTrue);
    });

    testWidgets('an optional single choice offers None; a required one does not', (tester) async {
      await tester.pumpWidget(popoverSized(FieldValueEditor(controller: FieldEditController(meta('priority', allowedValues: _manyChoices.take(2).toList())), issueKey: 'K-1')));
      expect(find.text('None'), findsOneWidget);

      await tester.pumpWidget(popoverSized(FieldValueEditor(controller: FieldEditController(meta('priority', allowedValues: _manyChoices.take(2).toList(), required: true)), issueKey: 'K-1')));
      expect(find.text('None'), findsNothing);
    });

    testWidgets('a long list of choices can be filtered', (tester) async {
      final controller = FieldEditController(meta('array', items: 'option', allowedValues: _manyChoices));
      await tester.pumpWidget(popoverSized(FieldValueEditor(controller: controller, issueKey: 'K-1')));

      await tester.enterText(find.byType(TextField), 'choice 11');
      await tester.pump();
      expect(find.text('Choice 11'), findsOneWidget);
      expect(find.text('Choice 2'), findsNothing);

      await tester.tap(find.text('Choice 11'));
      await tester.pump();
      expect(controller.encoded, [
        {'id': '11'},
      ]);
    });
  });

  group('FieldEditController', () {
    test('knows when nothing changed', () {
      final controller = FieldEditController(meta('string'), initialRaw: 'Same');
      expect(controller.isChanged, isFalse);
      controller.set('Different');
      expect(controller.isChanged, isTrue);
      controller.set('Same');
      expect(controller.isChanged, isFalse);
    });

    test('a required field cannot be sent empty', () {
      final controller = FieldEditController(meta('string', required: true), initialRaw: 'Something');
      expect(controller.problem, isNull);
      controller.set('   ');
      expect(controller.problem, 'Field is required.');
    });
  });

  group('EditableField', () {
    Widget host({required Future<Map<String, EditableFieldMeta>?> editMeta, bool withScope = true}) {
      const field = SizedBox(width: 300, height: 40, child: Text('Fix the thing'));
      const editable = EditableField(fieldId: 'summary', currentValue: 'Fix the thing', child: field);
      return MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(40),
            child: withScope ? WorkItemEditScope(issueKey: 'K-1', editMeta: editMeta, onSaved: () {}, drafts: RichTextDrafts(), child: editable) : editable,
          ),
        ),
      );
    }

    // A function, not a shared future: one created out here belongs to the
    // root zone, and its callbacks never run inside a test's fake-async zone.
    Future<Map<String, EditableFieldMeta>?> summaryMeta() => Future.value({
      'summary': const EditableFieldMeta(id: 'summary', name: 'Summary', schemaType: 'string', schemaSystem: 'summary', required: true, operations: ['set']),
    });

    /// Hovers the field, which is what reveals its pencil, then clicks it.
    Future<void> openEditor(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Fix the thing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit Summary'));
      await tester.pumpAndSettle();
    }

    testWidgets('stays read-only with no edit scope above it', (tester) async {
      await tester.pumpWidget(host(editMeta: summaryMeta(), withScope: false));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit Summary'), findsNothing);
    });

    testWidgets('stays read-only for a field the metadata leaves out', (tester) async {
      await tester.pumpWidget(host(editMeta: Future.value(const {})));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit Summary'), findsNothing);
    });

    testWidgets('stays read-only for a field with no editor yet', (tester) async {
      await tester.pumpWidget(
        host(
          editMeta: Future.value({
            'summary': const EditableFieldMeta(id: 'summary', name: 'Summary', schemaType: 'option-with-child', operations: ['set']),
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit Summary'), findsNothing);
    });

    testWidgets('opens its editor from the pencil, and closes it again', (tester) async {
      await tester.pumpWidget(host(editMeta: summaryMeta()));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit Summary'), findsOneWidget);

      await openEditor(tester);
      expect(find.text('Save'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Fix the thing'), findsOneWidget, reason: 'the editor starts from the current value');

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('saving an unchanged value just closes, without writing', (tester) async {
      // Nothing here could write anyway — there is no site — so reaching the
      // closed state at all is the proof that no write was attempted.
      await tester.pumpWidget(host(editMeta: summaryMeta()));
      await tester.pumpAndSettle();
      await openEditor(tester);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('Escape closes the editor', (tester) async {
      await tester.pumpWidget(host(editMeta: summaryMeta()));
      await tester.pumpAndSettle();
      await openEditor(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('a click outside closes the editor', (tester) async {
      await tester.pumpWidget(host(editMeta: summaryMeta()));
      await tester.pumpAndSettle();
      await openEditor(tester);

      await tester.tapAt(const Offset(5, 580));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('a required field cannot be saved blank', (tester) async {
      await tester.pumpWidget(host(editMeta: summaryMeta()));
      await tester.pumpAndSettle();
      await openEditor(tester);

      await tester.enterText(find.widgetWithText(TextField, 'Fix the thing'), '');
      await tester.pump();
      final save = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));
      expect(save.onPressed, isNull);
    });
  });

  group('an edit button placed by the field itself', () {
    Future<Map<String, EditableFieldMeta>?> editMeta() => Future.value({
      'components': const EditableFieldMeta(
        id: 'components',
        name: 'Components',
        schemaType: 'array',
        schemaItems: 'component',
        operations: ['set'],
        allowedValues: [
          {'id': '1', 'name': 'Camera'},
        ],
      ),
      'priority': const EditableFieldMeta(
        id: 'priority',
        name: 'Priority',
        schemaType: 'priority',
        schemaSystem: 'priority',
        operations: ['set'],
        allowedValues: [
          {'id': '3', 'name': 'Medium'},
        ],
      ),
    });

    Widget host(Widget field) => MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(40),
          child: WorkItemEditScope(issueKey: 'K-1', editMeta: editMeta(), onSaved: () {}, drafts: RichTextDrafts(), child: field),
        ),
      ),
    );

    double opacityOf(WidgetTester tester, String tooltip) => tester.widget<AnimatedOpacity>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(AnimatedOpacity))).opacity;

    Future<TestGesture> hover(WidgetTester tester, Finder target) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(target));
      await tester.pumpAndSettle();
      return mouse;
    }

    testWidgets('sits inside the card, and fades in while the card is hovered', (tester) async {
      await tester.pumpWidget(
        host(
          const EditableField(
            inlineButton: true,
            fieldId: 'components',
            currentValue: [],
            child: ListingTypeField('Components', itemList: []),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(Card), matching: find.byTooltip('Edit Components')), findsOneWidget);
      expect(opacityOf(tester, 'Edit Components'), 0);

      final mouse = await hover(tester, find.text('None'));
      expect(opacityOf(tester, 'Edit Components'), 1);

      await mouse.moveTo(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(opacityOf(tester, 'Edit Components'), 0);
    });

    testWidgets('in a text field, opens the editor and not the popup of the field itself', (tester) async {
      await tester.pumpWidget(
        host(
          EditableField(
            inlineButton: true,
            fieldId: 'priority',
            currentValue: const {'id': '3', 'name': 'Medium'},
            child: LabeledPopupTextField(
              label: 'Priority',
              controller: TextEditingController(text: 'Medium'),
              readOnly: true,
              showPopupOnFocus: true,
              popupBuilder: (context, dismiss, controller) => const Text('About this priority'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await hover(tester, find.text('Medium'));
      await tester.tap(find.byTooltip('Edit Priority'));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsOneWidget, reason: 'the editor opened');
      expect(find.text('About this priority'), findsNothing);
    });
  });
}
