import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/models/updates_filters.dart';
import 'package:jira_watcher/ui/utils/adf_editor/adf_editor.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_images.dart';
import 'package:material_symbols_icons/symbols.dart';

/// What a field's editor currently holds, and whether it can be sent.
class FieldEditController extends ChangeNotifier {
  FieldEditController(this.meta, {Object? initialRaw}) : _value = decodeFieldValue(meta.kind, initialRaw) {
    _initialEncoded = _encodedKey;
  }

  final EditableFieldMeta meta;
  Object? _value;
  String? _invalid;
  late final String _initialEncoded;

  Object? get value => _value;

  /// Replaces the value. [invalid] marks what was typed as something that
  /// cannot be sent at all — "abc" in a number field — while keeping the last
  /// good value around.
  void set(Object? value, {String? invalid}) {
    _value = value;
    _invalid = invalid;
    notifyListeners();
  }

  /// The value as a save would send it.
  Object? get encoded => encodeFieldValue(meta.kind, _value);

  String get _encodedKey => jsonEncode(encoded);

  /// Whether the value differs from what the field started with — a save of
  /// an unchanged value would only add a pointless entry to the issue's history.
  bool get isChanged => _encodedKey != _initialEncoded;

  /// Why this cannot be sent yet, or null when it can.
  String? get problem {
    if (_invalid != null) return _invalid;
    final value = encoded;
    if (meta.required && (value == null || (value is List && value.isEmpty))) return '${meta.name} is required.';
    return null;
  }
}

/// The editor for one field, picked by its kind.
class FieldValueEditor extends StatelessWidget {
  const FieldValueEditor({super.key, required this.controller, required this.issueKey, this.onSubmit, this.autofocus = true});

  final FieldEditController controller;

  /// Narrows the assignee search to people who can actually be assigned it.
  final String issueKey;

  /// Called when the edit reads as finished — Enter in a text box, a pick from
  /// a single-choice list. Null where finishing is decided elsewhere: a
  /// transition's form, which has a button of its own.
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => switch (controller.meta.kind) {
    FieldEditorKind.text => _TextEditor(controller: controller, onSubmit: onSubmit, autofocus: autofocus),
    FieldEditorKind.number => _NumberEditor(controller: controller, onSubmit: onSubmit, autofocus: autofocus),
    FieldEditorKind.date => _DateEditor(controller: controller, withTime: false),
    FieldEditorKind.dateTime => _DateEditor(controller: controller, withTime: true),
    FieldEditorKind.option => _OptionEditor(controller: controller, onSubmit: onSubmit, autofocus: autofocus),
    FieldEditorKind.optionList => _OptionListEditor(controller: controller, autofocus: autofocus),
    FieldEditorKind.labels => _LabelsEditor(controller: controller, onSubmit: onSubmit, autofocus: autofocus),
    FieldEditorKind.user => _UserEditor(controller: controller, issueKey: issueKey, multiple: false, onSubmit: onSubmit, autofocus: autofocus),
    FieldEditorKind.userList => _UserEditor(controller: controller, issueKey: issueKey, multiple: true, autofocus: autofocus),
    FieldEditorKind.richText => _RichTextEditor(controller: controller, autofocus: autofocus),
    FieldEditorKind.unsupported => Text('This field can only be edited on the website for now.', style: TextStyle(color: Theme.of(context).hintColor)),
  };
}

// RICH TEXT ///////////////////////////////////////////////////////////////////

/// A paragraph field in a short form — a transition asking for one, chiefly.
/// Panels on the Details tab edit their documents in place instead; see
/// RichTextFieldPanel.
class _RichTextEditor extends StatefulWidget {
  const _RichTextEditor({required this.controller, required this.autofocus});

  final FieldEditController controller;
  final bool autofocus;

  @override
  State<_RichTextEditor> createState() => _RichTextEditorState();
}

class _RichTextEditorState extends State<_RichTextEditor> {
  late final _editor = AdfEditorController(initial: widget.controller.value as Map<String, dynamic>?)..addListener(_sync);

  /// Mirrors the document into the field's controller as it changes, blank
  /// counting as no value, so "required" means something was written.
  void _sync() => widget.controller.set(_editor.isBlank ? null : _editor.toAdf());

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdfEditor(controller: _editor, autofocus: widget.autofocus, minHeight: 80, maxHeight: 220);
}

// TEXT AND NUMBERS ////////////////////////////////////////////////////////////

class _TextEditor extends StatefulWidget {
  const _TextEditor({required this.controller, required this.onSubmit, required this.autofocus});

  final FieldEditController controller;
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> {
  late final _text = TextEditingController(text: widget.controller.value as String? ?? '');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    autofocus: widget.autofocus,
    // Wraps to show a long summary whole, while Enter still means "done":
    // these are single-line fields in Jira, and a newline typed here would
    // only be refused.
    minLines: 1,
    maxLines: 4,
    keyboardType: TextInputType.text,
    textInputAction: TextInputAction.done,
    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
    onChanged: widget.controller.set,
    onSubmitted: (_) => widget.onSubmit?.call(),
  );
}

class _NumberEditor extends StatefulWidget {
  const _NumberEditor({required this.controller, required this.onSubmit, required this.autofocus});

  final FieldEditController controller;
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  State<_NumberEditor> createState() => _NumberEditorState();
}

class _NumberEditorState extends State<_NumberEditor> {
  late final _text = TextEditingController(text: _format(widget.controller.value as num?));

  /// A whole number shown without a trailing ".0", which is how Jira hands
  /// story points back and how nobody types them.
  static String _format(num? value) => value == null ? '' : (value == value.roundToDouble() ? value.toInt().toString() : value.toString());

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return widget.controller.set(null);
    // A comma decimal separator is what half the readers' keyboards produce.
    final parsed = num.tryParse(trimmed.replaceAll(',', '.'));
    widget.controller.set(parsed ?? widget.controller.value, invalid: parsed == null ? '"$trimmed" is not a number.' : null);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    autofocus: widget.autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[-0-9.,]'))],
    decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
    onChanged: _onChanged,
    onSubmitted: (_) => widget.onSubmit?.call(),
  );
}

// DATES ///////////////////////////////////////////////////////////////////////

class _DateEditor extends StatefulWidget {
  const _DateEditor({required this.controller, required this.withTime});

  final FieldEditController controller;
  final bool withTime;

  @override
  State<_DateEditor> createState() => _DateEditorState();
}

class _DateEditorState extends State<_DateEditor> {
  late DateTime? _date = widget.controller.value as DateTime?;

  /// Typed rather than picked from dropdowns: a dropdown opens a route of its
  /// own, and a click on it counts as outside the editor's panel, closing it.
  late final _time = TextEditingController(text: _date == null ? '' : '${_two(_date!.hour)}:${_two(_date!.minute)}');

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  void _emit() {
    final date = _date;
    if (date == null) return widget.controller.set(null);
    if (!widget.withTime) return widget.controller.set(DateTime(date.year, date.month, date.day));

    final match = RegExp(r'^\s*(\d{1,2})[:h.]?(\d{2})?\s*$').firstMatch(_time.text);
    final hour = match == null ? null : int.parse(match.group(1)!);
    final minute = match?.group(2) == null ? 0 : int.parse(match!.group(2)!);
    if (_time.text.trim().isEmpty) {
      widget.controller.set(DateTime(date.year, date.month, date.day));
    } else if (hour == null || hour > 23 || minute > 59) {
      widget.controller.set(widget.controller.value, invalid: '"${_time.text.trim()}" is not a time of day.');
    } else {
      widget.controller.set(DateTime(date.year, date.month, date.day, hour, minute));
    }
  }

  // Scrolls rather than overflowing when the panel opens somewhere short.
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A calendar lays out at a fixed size, and needs one given to it.
        SizedBox(
          height: 300,
          child: CalendarDatePicker(
            initialDate: _date ?? DateTime.now(),
            firstDate: DateTime(1900),
            lastDate: DateTime(2200),
            onDateChanged: (date) {
              setState(() => _date = date);
              _emit();
            },
          ),
        ),
        Row(
          spacing: 8,
          children: [
            if (widget.withTime)
              SizedBox(
                width: 96,
                child: TextField(
                  controller: _time,
                  decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), hintText: 'hh:mm', prefixIcon: Icon(Symbols.schedule, size: 18)),
                  onChanged: (_) => _emit(),
                ),
              ),
            const Spacer(),
            if (!widget.controller.meta.required && _date != null)
              TextButton.icon(
                icon: const Icon(Symbols.event_busy, size: 18),
                label: const Text('Clear'),
                onPressed: () {
                  setState(() => _date = null);
                  _emit();
                },
              ),
          ],
        ),
      ],
    ),
  );
}

// CHOICES /////////////////////////////////////////////////////////////////////

/// A filter box for a long list of choices — shown only once a list is long
/// enough that scanning it is slower than typing.
class _ChoiceFilter extends StatelessWidget {
  const _ChoiceFilter({required this.controller, required this.autofocus});

  final TextEditingController controller;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: controller,
      autofocus: autofocus,
      decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), prefixIcon: Icon(Symbols.search, size: 18), hintText: 'Filter'),
    ),
  );
}

Widget? _optionIcon(Map option) {
  final url = option['iconUrl'] ?? option['avatarUrl'];
  return url is String ? SizedBox.square(dimension: 18, child: JiraAvatar(url: url)) : null;
}

class _OptionEditor extends StatefulWidget {
  const _OptionEditor({required this.controller, required this.onSubmit, required this.autofocus});

  final FieldEditController controller;
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  State<_OptionEditor> createState() => _OptionEditorState();
}

class _OptionEditorState extends State<_OptionEditor> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  void _pick(Map? option) {
    widget.controller.set(option);
    widget.onSubmit?.call();
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.controller.meta;
    final hasFilter = meta.allowedValues.length > 7;
    return ListenableBuilder(
      listenable: Listenable.merge([_filter, widget.controller]),
      builder: (context, _) {
        final query = _filter.text.trim().toLowerCase();
        final selected = widget.controller.value as Map?;
        final options = [
          for (final option in meta.allowedValues)
            if (query.isEmpty || optionLabel(option).toLowerCase().contains(query)) option,
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasFilter) _ChoiceFilter(controller: _filter, autofocus: widget.autofocus),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (!meta.required && query.isEmpty)
                    ListTile(
                      dense: true,
                      leading: const Icon(Symbols.block, size: 18),
                      title: const Text('None'),
                      trailing: selected == null ? const Icon(Symbols.check, size: 18) : null,
                      onTap: () => _pick(null),
                    ),
                  for (final option in options)
                    ListTile(
                      dense: true,
                      // Autofocused when there is no filter box, so the list
                      // itself takes the arrow keys and Enter.
                      autofocus: !hasFilter && widget.autofocus && sameOption(option, selected),
                      leading: _optionIcon(option),
                      title: Text(optionLabel(option)),
                      selected: sameOption(option, selected),
                      trailing: sameOption(option, selected) ? const Icon(Symbols.check, size: 18) : null,
                      onTap: () => _pick(option),
                    ),
                  if (options.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('Nothing matches.', style: TextStyle(color: Theme.of(context).hintColor)),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _OptionListEditor extends StatefulWidget {
  const _OptionListEditor({required this.controller, required this.autofocus});

  final FieldEditController controller;
  final bool autofocus;

  @override
  State<_OptionListEditor> createState() => _OptionListEditorState();
}

class _OptionListEditorState extends State<_OptionListEditor> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  List<Map> get _selected => [...?(widget.controller.value as List?)?.cast<Map>()];

  void _toggle(Map option) {
    final selected = _selected;
    final index = selected.indexWhere((s) => sameOption(s, option));
    if (index >= 0) {
      selected.removeAt(index);
    } else {
      selected.add(option);
    }
    widget.controller.set(selected);
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.controller.meta;
    return ListenableBuilder(
      listenable: Listenable.merge([_filter, widget.controller]),
      builder: (context, _) {
        final query = _filter.text.trim().toLowerCase();
        final selected = _selected;
        final options = [
          for (final option in meta.allowedValues)
            if (query.isEmpty || optionLabel(option).toLowerCase().contains(query)) option,
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (meta.allowedValues.length > 7) _ChoiceFilter(controller: _filter, autofocus: widget.autofocus),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final option in options)
                    CheckboxListTile(
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      secondary: _optionIcon(option),
                      title: Text(optionLabel(option)),
                      value: selected.any((s) => sameOption(s, option)),
                      onChanged: (_) => _toggle(option),
                    ),
                  if (options.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('Nothing matches.', style: TextStyle(color: Theme.of(context).hintColor)),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// LABELS //////////////////////////////////////////////////////////////////////

class _LabelsEditor extends StatefulWidget {
  const _LabelsEditor({required this.controller, required this.onSubmit, required this.autofocus});

  final FieldEditController controller;
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  State<_LabelsEditor> createState() => _LabelsEditorState();
}

class _LabelsEditorState extends State<_LabelsEditor> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  List<String> _suggestions = const [];

  /// Bumped per request, so a slow answer for an older prefix cannot replace
  /// the one for what is typed now.
  int _requestSeq = 0;

  List<String> get _labels => [...?(widget.controller.value as List?)?.cast<String>()];

  /// The name JQL autocomplete knows this field by.
  String get _jqlName {
    final id = widget.controller.meta.id;
    return id.startsWith('customfield_') ? 'cf[${id.substring('customfield_'.length)}]' : id;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add(Iterable<String> labels) {
    final current = _labels;
    for (final label in labels) {
      if (!current.contains(label)) current.add(label);
    }
    widget.controller.set(current);
  }

  void _onChanged(String text) {
    // A space ends a label, the way it does on the website.
    if (RegExp(r'\s').hasMatch(text)) {
      final parts = splitLabels(text);
      final endsInSpace = RegExp(r'\s$').hasMatch(text);
      final complete = endsInSpace ? parts : parts.take(parts.length - 1);
      _add(complete);
      _text.text = endsInSpace || parts.isEmpty ? '' : parts.last;
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _loadSuggestions);
  }

  Future<void> _loadSuggestions() async {
    final seq = ++_requestSeq;
    final query = _text.text.trim();
    final results = await DataModel().jiraApi.fieldSuggestions(_jqlName, query: query);
    if (!mounted || seq != _requestSeq) return;
    setState(() {
      _suggestions = [
        for (final result in results)
          if (result.value case final value?) unwrapJqlSuggestionValue(value),
      ];
    });
  }

  void _onSubmitted(String text) {
    final labels = splitLabels(text);
    if (labels.isEmpty) {
      // Enter on an empty box: the labels are what the reader wants.
      widget.onSubmit?.call();
      return;
    }
    _add(labels);
    _text.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final labels = _labels;
      final suggestions = [
        for (final suggestion in _suggestions)
          if (!labels.contains(suggestion)) suggestion,
      ];
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (labels.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final label in labels)
                  InputChip(
                    label: Text(label),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => widget.controller.set(labels.where((l) => l != label).toList()),
                  ),
              ],
            ),
          TextField(
            controller: _text,
            focusNode: _focus,
            autofocus: widget.autofocus,
            decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), hintText: 'Add a label', prefixIcon: Icon(Symbols.label, size: 18)),
            onChanged: _onChanged,
            onSubmitted: _onSubmitted,
          ),
          if (suggestions.isNotEmpty)
            Flexible(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final suggestion in suggestions.take(20))
                      ActionChip(
                        avatar: const Icon(Symbols.add, size: 16),
                        label: Text(suggestion),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          _add([suggestion]);
                          _text.clear();
                          _focus.requestFocus();
                        },
                      ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

// USERS ///////////////////////////////////////////////////////////////////////

class _UserEditor extends StatefulWidget {
  const _UserEditor({required this.controller, required this.issueKey, required this.multiple, this.onSubmit, required this.autofocus});

  final FieldEditController controller;
  final String issueKey;
  final bool multiple;
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  State<_UserEditor> createState() => _UserEditorState();
}

class _UserEditorState extends State<_UserEditor> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _results = const [];
  bool _searching = false;
  Map<String, dynamic>? _me;
  int _requestSeq = 0;

  bool get _isAssignee => widget.controller.meta.id == 'assignee';

  @override
  void initState() {
    super.initState();
    DataModel().jiraApi.myself().then((me) {
      if (mounted) setState(() => _me = me);
    });
    // The assignable list is short enough to be worth showing before anything
    // is typed; the site's whole directory is not.
    if (_isAssignee) _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final seq = ++_requestSeq;
    final query = _query.text.trim();
    if (query.isEmpty && !_isAssignee) {
      setState(() => _results = const []);
      return;
    }
    setState(() => _searching = true);
    final results = await DataModel().jiraApi.searchUsers(query, assignableTo: _isAssignee ? widget.issueKey : null);
    if (!mounted || seq != _requestSeq) return;
    setState(() {
      _results = results;
      _searching = false;
    });
  }

  List<Map> get _picked => widget.multiple ? [...?(widget.controller.value as List?)?.cast<Map>()] : [?(widget.controller.value as Map?)];

  void _pick(Map<String, dynamic>? user) {
    if (!widget.multiple) {
      widget.controller.set(user);
      widget.onSubmit?.call();
      return;
    }
    if (user == null) return;
    final picked = _picked;
    if (!picked.any((p) => sameUser(p, user))) picked.add(user);
    widget.controller.set(picked);
  }

  Widget _avatar(Map user) {
    final url = (user['avatarUrls'] as Map?)?['24x24'];
    return url is String
        ? ClipOval(
            child: SizedBox.square(dimension: 24, child: JiraAvatar(url: url)),
          )
        : const Icon(Symbols.account_circle);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final picked = _picked;
      final me = _me;
      final showMe = me != null && _query.text.trim().isEmpty && (!widget.multiple || !picked.any((p) => sameUser(p, me)));
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (widget.multiple && picked.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final user in picked)
                  InputChip(
                    avatar: _avatar(user),
                    label: Text('${user['displayName'] ?? user['accountId']}'),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => widget.controller.set(picked.where((p) => !sameUser(p, user)).toList()),
                  ),
              ],
            ),
          TextField(
            controller: _query,
            autofocus: widget.autofocus,
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              hintText: 'Search people',
              prefixIcon: const Icon(Symbols.person_search, size: 18),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : null,
            ),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 250), _search);
            },
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                if (!widget.multiple && !widget.controller.meta.required && _query.text.trim().isEmpty)
                  ListTile(
                    dense: true,
                    leading: const Icon(Symbols.person_off),
                    title: Text(_isAssignee ? 'Unassigned' : 'None'),
                    trailing: widget.controller.value == null ? const Icon(Symbols.check, size: 18) : null,
                    onTap: () => _pick(null),
                  ),
                if (showMe)
                  ListTile(
                    dense: true,
                    leading: _avatar(me),
                    title: Text(_isAssignee ? 'Assign to me' : 'Me'),
                    subtitle: Text('${me['displayName'] ?? ''}'),
                    onTap: () => _pick(me),
                  ),
                for (final user in _results)
                  if (!(showMe && sameUser(user, me)))
                    ListTile(
                      dense: true,
                      leading: _avatar(user),
                      title: Text('${user['displayName'] ?? user['accountId']}'),
                      selected: picked.any((p) => sameUser(p, user)),
                      trailing: picked.any((p) => sameUser(p, user)) ? const Icon(Symbols.check, size: 18) : null,
                      onTap: () => _pick(user),
                    ),
                if (!_searching && _results.isEmpty && _query.text.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('Nobody matches.', style: TextStyle(color: Theme.of(context).hintColor)),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
