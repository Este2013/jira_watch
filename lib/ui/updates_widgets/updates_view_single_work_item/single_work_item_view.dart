import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jira_watcher/models/jira_work_item_data.dart';
import 'package:jira_watcher/dao/jira/jira_auth.dart';
import 'package:jira_watcher/dao/jira/jira_api.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/models/work_item_tabs_model.dart';
import 'package:jira_watcher/ui/home.dart';
import 'package:jira_watcher/ui/to_do_widgets/to_do_main.dart';
import 'package:jira_watcher/ui/updates_widgets/issue_ui_elements.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_home_view.dart';
import 'package:jira_watcher/ui/updates_widgets/updates_view_single_work_item/work_item_history_view.dart';
import 'package:jira_watcher/ui/utils/json_viewer.dart';
import 'package:jira_watcher/ui/utils/widgets/key_target.dart';
import 'package:loggy/loggy.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

// ignore: unused_import
import '../../utils/under_constuction_notice.dart';
import 'custom_fields_view.dart';
import 'field_editing/editable_field.dart';
import 'field_editing/rich_text_drafts.dart';
import 'field_editing/status_transition_button.dart';
import 'field_editing/work_item_edit_scope.dart';
import 'work_item_comments_view.dart';
import 'work_item_details_view.dart';

enum JiraWorkItemTab { history, comments, details, json }

class SingleJiraWorkItemView extends StatefulWidget {
  const SingleJiraWorkItemView(this.workItem, {super.key, this.isPartOfDialog = false, this.initialTab = JiraWorkItemTab.history});

  final JiraWorkItemData workItem;
  final bool isPartOfDialog;
  final JiraWorkItemTab initialTab;

  @override
  State<SingleJiraWorkItemView> createState() => _SingleJiraWorkItemViewState();
}

class _SingleJiraWorkItemViewState extends State<SingleJiraWorkItemView> with TickerProviderStateMixin, UiLoggy {
  late final TabController tabController;

  /// Set by the "Refresh" menu action: a fresh fetch to show in place of
  /// [widget.workItem], overriding the normal "fetch only if something looks
  /// incomplete" check below — the whole point of asking for one is that the
  /// cached data might be stale even though it is not missing anything.
  Future<JiraWorkItemData>? _refreshedWorkItem;

  /// Which fields the signed-in user may edit here. Fetched with the view and
  /// again with every refresh — a save can change what is editable next.
  Future<Map<String, EditableFieldMeta>?>? _editMeta;

  Future<Map<String, EditableFieldMeta>?> _editMetaFor(String key) => _editMeta ??= DataModel().jiraApi.editMeta(key);

  /// Rich-text edits in progress, kept here so they outlive the Details tab
  /// being disposed on a switch to History, and a refresh after any save.
  final _drafts = RichTextDrafts();

  /// Opens the summary's editor on F2 — the title has no edit button.
  final _summaryOpener = EditableFieldOpener();

  @override
  void initState() {
    tabController = TabController(
      length: 4,
      initialIndex: widget.initialTab.index,
      vsync: this,
    );

    super.initState();
  }

  @override
  void didUpdateWidget(SingleJiraWorkItemView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A refresh belongs to the item it was asked for — reusing this State for
    // a different one (a dialog recreated over a new key, say) must not go on
    // showing a stale refetch of the one before it.
    if (widget.workItem.key != oldWidget.workItem.key) {
      _refreshedWorkItem = null;
      _editMeta = null;
      _drafts.clear();
    }
  }

  @override
  void dispose() {
    _drafts.dispose();
    tabController.dispose();
    super.dispose();
  }

  void _refresh() {
    final key = widget.workItem.key;
    if (key == null) return;
    setState(() {
      _refreshedWorkItem = DataModel().jiraApi.workItem(key, expand: ['changelog']).then((value) {
        if (value == null) throw Exception('Could not fetch $key from Jira.');
        return JiraWorkItemData.fromJson({'data': value});
      });
      _editMeta = DataModel().jiraApi.editMeta(key);
    });
  }

  @override
  Widget build(BuildContext context) {
    // From the issue as fetched, not as handed in: a comment added or deleted
    // from here has to change the count without reopening the view.
    List<Tab> tabsFor(JiraWorkItemData item) => [
      Tab(
        text: 'History',
        icon: Icon(Symbols.history),
      ),
      Tab(
        text: 'Comments (${item.commentsData?['comments']?.length ?? 0})',
        icon: Icon(Symbols.chat_bubble),
      ),
      Tab(
        text: 'Details',
        icon: Icon(Symbols.document_scanner),
      ),
      Tab(
        text: 'Json',
        icon: Icon(Symbols.data_object),
      ),
    ];
    Future<JiraWorkItemData>? fullWorkItemData = _refreshedWorkItem;
    if (fullWorkItemData == null) {
      if ([widget.workItem.changelog, widget.workItem.fields, widget.workItem.commentsData].any((e) => e == null)) {
        loggy.info('Provided data for ${widget.workItem.key} is incomplete; fetching a full version online');
        if (widget.workItem.key == null) return ErrorWidget("Can't work if the issue's key is null!!!");
        fullWorkItemData = DataModel().jiraApi.workItem(widget.workItem.key!, expand: ['changelog']).then(
          (value) {
            // Surfaced through the FutureBuilder's error branch below; a null here
            // means Jira refused the fetch, which JiraApi has already logged.
            if (value == null) throw Exception('Could not fetch ${widget.workItem.key} from Jira.');
            return JiraWorkItemData.fromJson({'data': value});
          },
        );
      } else {
        fullWorkItemData = Future.value(widget.workItem);
      }
    }

    return FutureBuilder(
      future: fullWorkItemData,
      builder: (context, asyncSnapshot) {
        if (asyncSnapshot.hasData) {
          var workItem = asyncSnapshot.data!;
          final summary = workItem['fields']['summary']?.toString() ?? 'null';
          final titleStyle = Theme.of(context).textTheme.titleLarge ?? const TextStyle(fontSize: 22);

          // LayoutBuilder rather than MediaQuery for the available width —
          // this view is also shown at a fixed width inside
          // SingleJiraWorkItemDialog, narrower or wider than the actual
          // window, and MediaQuery would measure the wrong box there.
          return LayoutBuilder(
            builder: (context, constraints) {
              // What's left for the title once the back button and the
              // "..." menu take their share — an estimate, not an exact
              // figure, but only used to decide whether the summary needs
              // one line or two; maxLines below is what actually keeps it
              // from ever growing past that regardless.
              final availableTitleWidth = max(160.0, constraints.maxWidth - 240);
              final titleLineMetrics = (TextPainter(
                text: TextSpan(text: summary, style: titleStyle),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 3,
              )..layout(maxWidth: availableTitleWidth)).computeLineMetrics();
              final titleLineHeight = titleLineMetrics.isNotEmpty ? titleLineMetrics.first.height : (titleStyle.fontSize ?? 22) * 1.2;
              final isTitleTruncated = titleLineMetrics.length > 2;
              final titleText = Text(summary, style: titleStyle, maxLines: 2, overflow: TextOverflow.ellipsis);

              // FutureBuilder keeps the previous issue while a refresh is in
              // flight, so a save never blanks the view — this only marks that
              // what is on screen is about to be replaced.
              final isRefreshing = asyncSnapshot.connectionState == ConnectionState.waiting;

              return WorkItemEditScope(
                issueKey: workItem.key ?? widget.workItem.key!,
                editMeta: _editMetaFor(workItem.key ?? widget.workItem.key!),
                onSaved: _refresh,
                drafts: _drafts,
                // F2 edits the summary, F5 refreshes. Preferred over a list
                // beside it: the issue opened is what a refresh is wanted
                // for, unless the list was the last thing clicked.
                child: KeyTarget(
                  preferred: true,
                  bindings: [
                    KeyTargetBinding(LogicalKeyboardKey.f2, _summaryOpener.open),
                    KeyTargetBinding.refresh(_refresh),
                  ],
                  child: DefaultTabController(
                    length: 4,

                    child: Scaffold(
                      backgroundColor: widget.isPartOfDialog ? Colors.transparent : null,
                      appBar: AppBar(
                        backgroundColor: widget.isPartOfDialog ? Colors.transparent : null,
                        // Tall enough for a one-line title as before; grows by
                        // exactly one more line's height when the summary needs
                        // a second one, rather than letting it clip.
                        toolbarHeight: kToolbarHeight + 10 + (titleLineMetrics.length.clamp(1, 2) - 1) * titleLineHeight,
                        title: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DefaultTextStyle(
                              style: Theme.of(context).textTheme.bodyMedium ?? TextStyle(),
                              child: Row(
                                children: [
                                  // Present only inside a work item tab, which is
                                  // the one place "back" and "forward" mean
                                  // anything — a dialog or an inline preview has
                                  // no history of its own to step through.
                                  if (IssueNavigationScope.maybeOf(context) case final scope? when scope.hasHistory) ...[
                                    IconButton(
                                      tooltip: 'Back',
                                      icon: const Icon(Symbols.arrow_back),
                                      iconSize: 18,
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: scope.onBack,
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      tooltip: 'Forward',
                                      icon: const Icon(Symbols.arrow_forward),
                                      iconSize: 18,
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: scope.onForward,
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  WorkItemLinkWithParentsRow(workItem),

                                  StatusTransitionButton(child: JiraWorkItemStatusIndicator(issue: workItem)),
                                ],
                              ),
                            ),
                            // Double-click or F2 to edit; an edit button on the
                            // title had nowhere good to sit.
                            EditableField(
                              fieldId: 'summary',
                              currentValue: workItem['fields']['summary'],
                              panelWidth: 480,
                              showButton: false,
                              opener: _summaryOpener,
                              child: isTitleTruncated ? Tooltip(message: summary, child: titleText) : titleText,
                            ),
                          ],
                        ),
                        actionsPadding: EdgeInsets.only(right: 8),
                        actions: [
                          MenuAnchor(
                            menuChildren: [
                              MenuItemButton(
                                onPressed: _refresh,
                                leadingIcon: const Icon(Symbols.refresh),
                                child: const Text('Refresh'),
                              ),
                              MenuItemButton(
                                onPressed: () => keepForLater(context),
                                leadingIcon: Transform.rotate(
                                  angle: pi / 4,
                                  child: const Icon(Symbols.push_pin),
                                ),
                                child: const Text('Pin'),
                              ),
                              MenuItemButton(
                                onPressed: () => addToTasks(context),
                                leadingIcon: const Icon(Symbols.assignment_add),
                                child: AddToTasksLabel(workItem: widget.workItem),
                              ),
                              MenuItemButton(
                                onPressed: () => viewInBrowser(context),
                                leadingIcon: const Icon(Symbols.open_in_browser),
                                child: const Text('View in browser'),
                              ),
                            ],
                            builder: (context, controller, child) {
                              return IconButton(
                                icon: const Icon(Symbols.more_vert),
                                onPressed: () {
                                  controller.isOpen ? controller.close() : controller.open();
                                },
                              );
                            },
                          ),
                        ],
                        bottom: TabBar(tabs: tabsFor(workItem), controller: tabController),
                      ),
                      body: Column(
                        children: [
                          // Always two pixels tall, filled only while refreshing,
                          // so the tabs below do not jump as it comes and goes.
                          SizedBox(height: 2, child: isRefreshing ? const LinearProgressIndicator(minHeight: 2) : null),
                          Expanded(
                            child: TabBarView(
                              controller: tabController,
                              physics: NeverScrollableScrollPhysics(),
                              children: [
                                HistoryPage(workItem: workItem),
                                CommentsPage(workItem: workItem),
                                JiraWorkItemDetailsView(workItem: workItem),
                                AdvancedDataView(workItem: workItem),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        }
        return Center(child: CircularProgressIndicator());
      },
    );
  }

  /// Pins the work item — opening (or focusing) its tab in the Work items
  /// view and switching straight to it, the same "jump there and show it"
  /// pattern the Development card already uses to land on a GitLab project.
  void keepForLater(BuildContext context) {
    final key = widget.workItem.key;
    if (key == null) return;
    currentHomePage.value = HomePage.workItems;
    WorkItemTabsModel().pinAndOpen(key);
  }

  void addToTasks(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AddIssueToDoDialog(widget.workItem),
    );
  }

  void viewInBrowser(BuildContext context) {
    String? getWorkItemUrl(dynamic workItemKey) {
      final domain = JiraAuth().domain;
      if (domain != null && workItemKey != null) {
        return 'https://$domain/browse/$workItemKey';
      }
      return null;
    }

    var workItemURL = getWorkItemUrl(widget.workItem.key);
    if (workItemURL != null) {
      launchUrl(Uri.parse(workItemURL));
    } else {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Something went wrong'),
          content: Text('The given workItemURL is null?\nFor workItem key: ${widget.workItem.key}, domain ${JiraAuth().domain}'),
        ),
      );
    }
  }
}

class SingleJiraWorkItemDialog extends StatelessWidget {
  const SingleJiraWorkItemDialog(this.workItem, {super.key, this.initialTab = JiraWorkItemTab.history});

  final JiraWorkItemTab initialTab;
  final JiraWorkItemData workItem;

  @override
  Widget build(BuildContext context) => AlertDialog(
    clipBehavior: Clip.hardEdge,
    content: SizedBox(
      width: 1200 - 50,
      child: SingleJiraWorkItemView(
        workItem,
        isPartOfDialog: true,
        key: Key(workItem.data['key']),
        initialTab: initialTab,
      ),
    ),
  );
}

class AdvancedDataView extends StatelessWidget {
  const AdvancedDataView({
    super.key,
    required this.workItem,
  });

  final JiraWorkItemData workItem;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Column(
      children: [
        TabBar.secondary(
          tabs: [
            Tab(text: 'Full json'),
            Tab(text: 'Default fields'),
            Tab(text: 'Custom fields'),
          ],
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: TabBarView(
              children: [
                JsonWorkItemView(workItem: workItem),
                FieldsTable(workItem),
                CustomFieldsDebugView(workItem: workItem),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class JsonWorkItemView extends StatefulWidget {
  const JsonWorkItemView({
    super.key,
    required this.workItem,
  });

  final JiraWorkItemData workItem;

  @override
  State<JsonWorkItemView> createState() => _JsonWorkItemViewState();
}

class _JsonWorkItemViewState extends State<JsonWorkItemView> {
  TextEditingController search = TextEditingController();
  bool filterEmpties = false;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 8,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        spacing: 8,
        children: [
          Expanded(
            child: TextField(
              controller: search,
              decoration: InputDecoration(border: OutlineInputBorder(), icon: Icon(Symbols.search)),
            ),
          ),
          IconButton(
            tooltip: 'Filtering null values: ${filterEmpties ? 'ON' : 'OFF'}',
            onPressed: () => setState(() {
              filterEmpties = !filterEmpties;
            }),
            icon: Icon(Symbols.circle),
            selectedIcon: Icon(Symbols.block),
            isSelected: filterEmpties,
          ),
          IconButton(
            tooltip: 'Copy all json data',
            onPressed: () => Clipboard.setData(ClipboardData(text: JsonEncoder.withIndent('    ').convert(widget.workItem.data))),
            icon: Icon(Symbols.copy_all),
          ),
        ],
      ),
      Expanded(
        child: SingleChildScrollView(
          child: JsonViewer(
            data: json.decode(JsonEncoder().convert(widget.workItem)),
            initialExpandDepth: 2,
            searchController: search,
            filterNullValues: filterEmpties,
          ),
        ),
      ),
    ],
  );
}

class FieldsTable extends StatefulWidget {
  const FieldsTable(this.workItem, {super.key});

  final JiraWorkItemData workItem;
  @override
  State<FieldsTable> createState() => _FieldsTableState();
}

class _FieldsTableState extends State<FieldsTable> {
  String? selectedKey;

  TextEditingController searchController = TextEditingController();

  bool onlyNonHandled = false;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 8,
    crossAxisAlignment: CrossAxisAlignment.stretch,

    children: [
      Row(
        spacing: 8,
        children: [
          Expanded(
            child: TextField(
              autofocus: true,
              controller: searchController,
              decoration: InputDecoration(
                border: OutlineInputBorder(),
                icon: Icon(Symbols.search),
              ),
            ),
          ),
          IconButton(
            onPressed: () => setState(() {
              onlyNonHandled = !onlyNonHandled;
            }),
            tooltip: 'Hide fields that are handled in Details view: ${onlyNonHandled ? 'ON' : 'OFF'}',
            icon: Icon(Symbols.filter_alt_off),
            selectedIcon: Icon(Symbols.filter_alt),
            isSelected: onlyNonHandled,
          ),
        ],
      ),
      Expanded(
        child: Row(
          spacing: 8,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: AnimatedBuilder(
                animation: searchController,
                builder: (context, _) {
                  List<MapEntry<dynamic, dynamic>> fields =
                      widget.workItem.fields!.entries
                          .where(
                            (e) => !(e.key as String).contains('customfield'),
                          )
                          .where(
                            // search
                            (e) => (e.key as String).toLowerCase().contains(searchController.text.toLowerCase()),
                          )
                          .where(
                            // non-handled filtering
                            (e) => !onlyNonHandled || !JiraApi.defaultFields.contains(e.key as String),
                          )
                          .toList()
                        ..sort(
                          (a, b) => (a.key as String).compareTo(b.key),
                        );
                  return ListView(
                    children: [
                      for (var field in fields)
                        Builder(
                          builder: (context) {
                            String type = field.value.runtimeType.toString().replaceAll(RegExp('^_'), '').replaceAll(RegExp('<.*>'), '');
                            var typeSpan = TextSpan(
                              text: type,
                              style: TextStyle(
                                color: type == 'Null' ? Colors.red : Colors.green.shade600,
                              ),
                            );
                            return ListTile(
                              title: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(text: field.key),

                                    TextSpan(
                                      children: [
                                        TextSpan(text: ' ('),
                                        typeSpan,
                                        TextSpan(text: ')'),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              subtitle: type == 'Map'
                                  ? Text('{ ${(field.value as Map).length} }')
                                  : type == 'List'
                                  ? Text('[ ${(field.value as List).length} ]')
                                  : Text(field.value.toString()),
                              trailing: Wrap(
                                children: [
                                  IconButton(
                                    onPressed: () => Clipboard.setData(ClipboardData(text: field.key)),
                                    icon: Icon(Symbols.key),
                                    tooltip: 'Copy key',
                                  ),
                                  IconButton(
                                    onPressed: () => Clipboard.setData(ClipboardData(text: JsonEncoder.withIndent('    ').convert(field.value))),
                                    icon: Icon(Symbols.data_object),
                                    tooltip: 'Copy value',
                                  ),
                                ],
                              ),
                              onTap: () => setState(() => selectedKey = field.key),
                              selected: selectedKey == field.key,
                              selectedTileColor: Theme.of(context).colorScheme.secondaryContainer.withAlpha(200),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            ),

            AnimatedSize(
              key: Key(selectedKey ?? 'none is selected'),
              duration: Durations.medium1,
              child: selectedKey == null
                  ? SizedBox.shrink()
                  : SizedBox(
                      width: 500,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            spacing: 16,
                            children: [
                              Text(
                                selectedKey!,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Divider(),
                              Expanded(
                                child: SingleChildScrollView(
                                  child: JsonViewer(
                                    key: Key('viewer:${selectedKey ?? 'none is selected'}'),
                                    data: widget.workItem.fields![selectedKey],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    ],
  );
}
