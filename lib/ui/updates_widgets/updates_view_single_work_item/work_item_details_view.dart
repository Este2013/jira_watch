import 'dart:convert';
import 'package:charset/charset.dart';
import 'package:fading_edge_scrollview/fading_edge_scrollview.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:jira_watcher/models/jira_work_item_data.dart';
import 'package:jira_watcher/dao/jira/jira_auth.dart';
import 'package:jira_watcher/dao/jira/jira_api.dart';
import 'package:jira_watcher/models/data_model.dart';
import 'package:jira_watcher/models/settings_model.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_images.dart';
import 'package:jira_watcher/ui/utils/expandable_panel.dart';
import 'package:jira_watcher/ui/utils/jira_ui_utils/jira_doc_renderer.dart';
import 'package:jira_watcher/ui/utils/json_viewer.dart';
import 'package:jira_watcher/ui/utils/labelled_text_presenter.dart';
import 'package:jira_watcher/ui/utils/network_video_player.dart';
import 'package:loggy/loggy.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:jira_platform_api/api.dart' as jira;
import 'package:jira_watcher/models/details_layout_model.dart';

import '../issue_ui_elements.dart';
import 'details_layout_view.dart';
import 'details_properties.dart';
import 'field_editing/editable_field.dart';
import 'field_editing/rich_text_field_panel.dart';
import 'field_editing/work_item_edit_scope.dart';
import 'single_work_item_view.dart';

class JiraWorkItemDetailsView extends StatelessWidget {
  const JiraWorkItemDetailsView({super.key, required this.workItem});
  final JiraWorkItemData workItem;
  @override
  Widget build(BuildContext context) {
    if (workItem.fields == null) {
      return Text('No fields were found');
    }

    // Resolved once, here, rather than inside each arrangeable section:
    // both of them describe the same set of properties, and the pinned rows
    // above Description and the list below it have to agree about which
    // ones are already spoken for.
    return FutureBuilder<Map<String, jira.FieldDetails>>(
      future: DataModel().fieldMetadata(),
      builder: (context, snapshot) {
        final metadata = snapshot.data ?? const <String, jira.FieldDetails>{};
        return ListenableBuilder(
          listenable: DetailsLayoutModel().listenable,
          builder: (context, _) => _buildDetails(context, buildDetailsProperties(workItem, metadata), metadata),
        );
      },
    );
  }

  Widget _richTextField(String fieldId, String label) {
    final raw = workItem.fields?[fieldId];
    return RichTextFieldPanel(
      fieldId: fieldId,
      label: label,
      value: raw is Map ? raw.cast<String, dynamic>() : null,
      attachments: workItem.fields?['attachment'] as List?,
    );
  }

  Widget _buildDetails(BuildContext context, List<DetailsProperty> properties, Map<String, jira.FieldDetails> metadata) {
    // Shown empty too while the reader asks to see empty properties — the
    // same switch that reveals unset custom fields, and the way to add a
    // ticket's first label.
    final showEmpty = DetailsLayoutModel().showEmptyProperties.value;
    bool labels = showEmpty || (workItem.fields?['labels'] != null && workItem.fields!['labels'].isNotEmpty);
    bool components = showEmpty || (workItem.fields?['components'] != null && workItem.fields!['components'].isNotEmpty);
    return Padding(
      key: Key(workItem['key']),
      padding: const EdgeInsets.all(32.0),
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: PersonField('Assigned to', field: 'assignee', workItem: workItem),
                ),
                Expanded(
                  child: PersonField('Reported by', field: 'reporter', workItem: workItem),
                ),
                Expanded(child: PriorityField(workItem: workItem)),
                SizedBox(width: 50, child: WatchedByField(workItem: workItem)),
              ],
            ),
          ),
          if (labels || components)
            Row(
              children: [
                if (labels)
                  Expanded(
                    child: EditableField(
                      inlineButton: true,
                      fieldId: 'labels',
                      currentValue: workItem.fields?['labels'],
                      child: ListingTypeField(
                        'Labels',
                        icon: Icon(Symbols.label),
                        itemList: workItem.fields?['labels'],
                      ),
                    ),
                  ),
                if (components)
                  Expanded(
                    child: EditableField(
                      inlineButton: true,
                      fieldId: 'components',
                      currentValue: workItem.fields?['components'],
                      child: ListingTypeField(
                        'Components',
                        icon: Icon(Symbols.extension),
                        itemList: workItem.fields?['components'],
                        itemToString: (item) => (item as Map)['name']!,
                      ),
                    ),
                  ),
              ],
            ),
          Row(
            children: [
              Expanded(
                child: VersionsField('Affected version', workItem: workItem, property: 'versions', icon: Icon(Symbols.bug_report)),
              ),
              Expanded(
                child: VersionsField('Fix version', workItem: workItem, property: 'fixVersions', icon: Icon(Symbols.auto_awesome)),
              ),
            ],
          ),
          // Whatever the reader has lifted up here, above the long-form
          // documents where it can be read at a glance.
          DetailsPinnedSection(properties: properties),
          // Always offered, so an empty description can be written; it draws
          // nothing at all where it is empty and cannot be.
          _richTextField('description', 'Description'),
          // The environment is rarely used, so an empty one only shows while
          // the reader asks to see empty properties.
          if (workItem.fields!['environment'] != null || showEmpty) _richTextField('environment', 'Environment'),
          // Everything from here down — attachments, links, the dates, and
          // every custom field — is arranged by the reader rather than by
          // this list. See DetailsPropertiesSection.
          DetailsPropertiesSection(properties: properties, metadata: metadata),
        ].expand((w) => [w, SizedBox(height: 8)]).toList(),
      ),
    );
  }
}

class PersonField extends StatelessWidget {
  const PersonField(
    this.name, {
    super.key,
    required this.field,
    required this.workItem,
  });

  final JiraWorkItemData workItem;
  final String name, field;

  @override
  Widget build(BuildContext context) {
    Future<bool> isMe = DataModel().jiraApi.myself().then(
      (me) => me != null && me['accountId'] == workItem.fields?[field]?['accountId'],
    );

    var hasPerson = workItem.fields?[field] != null;
    return EditableField(
      inlineButton: true,
      fieldId: field,
      currentValue: workItem.fields?[field],
      child: FutureBuilder(
        future: isMe,
        builder: (context, asyncSnapshot) {
          return LabeledPopupTextField(
            controller: TextEditingController(text: hasPerson ? (workItem.fields?[field]['displayName']) : 'Unnassigned'),
            label: name,
            readOnly: true,
            showPopupOnFocus: true,
            borderColor: (asyncSnapshot.data ?? false) ? null : Theme.of(context).colorScheme.outlineVariant,
            prefixIcon: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4, left: 8),
              child: hasPerson ? ClipOval(child: JiraAvatar(url: workItem.fields?[field]['avatarUrls']['48x48'])) : Icon(Symbols.account_circle),
            ),
            popupBuilder: hasPerson
                ? (context, dismiss, controller) => Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: SizedBox(
                      width: 400,
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 8,
                              children: [
                                Spacer(),
                                ClipRRect(
                                  borderRadius: BorderRadiusGeometry.circular(4),
                                  child: JiraAvatar(url: workItem.fields?[field]['avatarUrls']['48x48']),
                                ),
                                Text(workItem.fields?[field]['displayName'], style: Theme.of(context).textTheme.titleLarge),
                                Expanded(
                                  child: Align(
                                    alignment: AlignmentGeometry.centerEnd,
                                    child: IconButton(
                                      onPressed: () => Clipboard.setData(ClipboardData(text: workItem.fields?[field]['displayName'])),
                                      icon: Icon(Symbols.content_copy),
                                      visualDensity: VisualDensity.compact,
                                      iconSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Divider(),
                            if (workItem.fields?[field]?['emailAddress'] != null)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                spacing: 8,
                                children: [
                                  Icon(Symbols.email),
                                  Text(workItem.fields?[field]['emailAddress']),
                                  IconButton(
                                    onPressed: () => Clipboard.setData(ClipboardData(text: workItem.fields?[field]['emailAddress'])),
                                    icon: Icon(Symbols.content_copy),
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 16,
                                  ),
                                ],
                              ),
                            if (workItem.fields?[field]?['timeZone'] != null)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                spacing: 8,
                                children: [
                                  Icon(Symbols.schedule),
                                  Text(workItem.fields?[field]['timeZone']),
                                ],
                              ),

                            if (workItem.fields?[field]?['active'] != null)
                              Text(
                                '${workItem.fields?[field]?['active'] ? "🟢" : "🔴"} This account is ${workItem.fields?[field]?['active'] ? '' : 'in'}active',
                                style: TextStyle(color: Theme.of(context).hintColor),
                              ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 8,
                              children: [
                                Flexible(
                                  child: Text(
                                    'ID #${workItem.fields?[field]['accountId']}',
                                    style: TextStyle(color: Theme.of(context).hintColor),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => Clipboard.setData(ClipboardData(text: workItem.fields?[field]['accountId'])),
                                  icon: Icon(Symbols.content_copy),
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 16,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : null,
          );
        },
      ),
    );
  }
}

class PriorityField extends StatelessWidget {
  const PriorityField({
    super.key,
    required this.workItem,
  });

  final JiraWorkItemData workItem;

  @override
  Widget build(BuildContext context) {
    String field = 'priority';
    var hasField = workItem.fields?[field] != null;
    return EditableField(
      inlineButton: true,
      fieldId: field,
      currentValue: workItem.fields?[field],
      child: LabeledPopupTextField(
        controller: TextEditingController(text: hasField ? (workItem.fields?[field]['name']) : 'None'),
        label: 'Priority',
        readOnly: true,
        showPopupOnFocus: true,
        borderColor: Theme.of(context).colorScheme.outlineVariant,
        prefixIcon: Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8, left: 8),
          child: hasField ? ClipOval(child: JiraAvatar(url: workItem.fields?[field]['iconUrl'])) : Icon(Symbols.block),
        ),
        popupBuilder: (context, dismiss, controller) => Padding(
          padding: const EdgeInsets.all(8.0),
          child: SizedBox(
            width: 400,
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                // mainAxisAlignment: MainAxisAlignment.spaceAround,
                spacing: 8,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 8,
                    children: [
                      JiraAvatar(url: workItem.fields?[field]['iconUrl']),
                      Text(workItem.fields?[field]['name'], style: Theme.of(context).textTheme.titleLarge),
                    ],
                  ),
                  Divider(),
                  if (workItem.fields?[field]?['description'] != null) Text(workItem.fields?[field]['description']),
                  Text(
                    'ID #${workItem.fields?[field]['id']}',
                    style: TextStyle(color: Theme.of(context).hintColor),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WatchedByField extends StatelessWidget {
  const WatchedByField({
    super.key,
    required this.workItem,
  });

  final JiraWorkItemData workItem;

  @override
  Widget build(BuildContext context) {
    final watches = workItem.fields?['watches'] as Map?;
    final isWatching = watches?['isWatching'] == true;
    // Captured here: the popup is built in the app's overlay, out of reach
    // of the scope that refreshes the issue after a change.
    final scope = WorkItemEditScope.maybeOf(context);
    return LabeledPopupTextField(
      controller: TextEditingController(),
      label: '',
      readOnly: true,
      showPopupOnFocus: true,
      borderColor: isWatching ? null : Theme.of(context).colorScheme.outlineVariant,
      prefixIcon: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8, left: 10),
        child: Tooltip(
          message: watches == null ? 'Watching is off on this site' : (isWatching ? 'You are watching this' : 'You are not watching this'),
          child: Icon(watches == null ? Symbols.block : (isWatching ? Symbols.visibility : Symbols.visibility_off)),
        ),
      ),
      popupBuilder: watches == null ? null : (context, dismiss, controller) => WatchersPopup(issueKey: workItem.key!, watches: watches, onChanged: scope?.onSaved),
    );
  }
}

/// Who watches an issue, with a header button to start or stop watching it
/// yourself.
class WatchersPopup extends StatefulWidget {
  const WatchersPopup({super.key, required this.issueKey, required this.watches, this.onChanged});

  final String issueKey;

  /// The issue's `watches` field: `isWatching`, `watchCount` and the `self`
  /// link the watchers are listed at.
  final Map watches;

  /// After watching or unwatching went through — to refresh the issue.
  final VoidCallback? onChanged;

  @override
  State<WatchersPopup> createState() => _WatchersPopupState();
}

class _WatchersPopupState extends State<WatchersPopup> with UiLoggy {
  late bool _isWatching = widget.watches['isWatching'] == true;
  late Future<List<Map>> _watchers = _fetch();
  bool _changing = false;
  String? _error;

  Future<List<Map>> _fetch() async {
    final url = widget.watches['self'] as String?;
    if (url == null) return const [];
    final response = await JiraApi().authenticatedGet(Uri.parse(url));
    if (response.statusCode != 200) {
      final problem = '${response.statusCode}: ${response.reasonPhrase}';
      loggy.warning(problem);
      throw problem;
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    return ((data['watchers'] as List?) ?? const []).cast<Map>();
  }

  Future<void> _toggle() async {
    setState(() {
      _changing = true;
      _error = null;
    });
    final api = DataModel().jiraApi;
    final result = await (_isWatching ? api.unwatch(widget.issueKey) : api.watch(widget.issueKey));
    if (!mounted) return;
    setState(() {
      _changing = false;
      if (result.isOk) {
        _isWatching = !_isWatching;
        _watchers = _fetch();
      } else {
        _error = result.error;
      }
    });
    if (result.isOk) widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 400,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: FutureBuilder<List<Map>>(
          future: _watchers,
          builder: (context, snapshot) {
            final watchers = snapshot.data;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: Text(watchers == null ? 'Watchers' : 'Watchers (${watchers.length})', style: theme.textTheme.titleMedium)),
                    _isWatching
                        ? OutlinedButton.icon(
                            onPressed: _changing ? null : _toggle,
                            icon: _changing ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Symbols.visibility_off),
                            label: const Text('Stop watching'),
                          )
                        : FilledButton.tonalIcon(
                            onPressed: _changing ? null : _toggle,
                            icon: _changing ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Symbols.visibility),
                            label: const Text('Start watching'),
                          ),
                  ],
                ),
                if (_error case final error?) SelectableText(error, style: TextStyle(color: theme.colorScheme.error)),
                const Divider(height: 1),
                if (snapshot.hasError)
                  Text('Could not list the watchers: ${snapshot.error}', style: TextStyle(color: theme.colorScheme.error))
                else if (watchers == null)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (watchers.isEmpty)
                  Text('No one is watching this work item.', style: TextStyle(color: theme.hintColor))
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final person in watchers)
                          ListTile(
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: JiraAvatar(url: person['avatarUrls']?['48x48']),
                            ),
                            title: Text(person['displayName']?.toString() ?? 'Someone'),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class DescriptionLikeField extends StatelessWidget {
  const DescriptionLikeField(
    this.name, {
    super.key,
    required this.contentData,
    this.attachments,
  });

  final String name;
  final dynamic contentData;
  final List? attachments;

  @override
  Widget build(BuildContext context) => ExpandablePanel(
    name,
    content: AdfRenderer(
      adf: contentData,
      attachments: attachments,
    ),
  );
}

class AttachmentsField extends StatelessWidget {
  const AttachmentsField({super.key, this.attachmentsData, this.startCollapsed = false});

  final dynamic attachmentsData;

  /// Starts closed where the carousel would otherwise dominate whatever it
  /// has been placed in — a pinned row, chiefly.
  final bool startCollapsed;

  @override
  Widget build(BuildContext context) {
    if (attachmentsData is! List) return Text('Why are attachments not a List (type: ${attachmentsData.runtimeType})? Contact Esteban');
    var attachments = attachmentsData as List;
    return ExpandablePanel(
      'Attachments (${attachments.length})',
      isInitiallyExpanded: !startCollapsed,
      content: SizedBox(
        height: 150,
        child: CarouselView(
          itemExtent: 200,
          shape: RoundedRectangleBorder(borderRadius: BorderRadiusGeometry.circular(8)),
          onTap: (value) {
            var attachment = attachments[value];
            showDialog(
              context: context,
              builder: (context) => AttachmentsDialog(
                attachments,
                selectedAttachmentID: attachment['id'],
              ),
            );
          },
          children: [
            for (var a in attachments) AttachmentPreview(a: a),
          ],
        ),
      ),
    );
  }
}

class AttachmentPreview extends StatelessWidget {
  const AttachmentPreview({
    super.key,
    required this.a,
  });

  final dynamic a;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: Builder(
          builder: (context) {
            String filetype = a['mimeType'];

            if (filetype == 'text/plain') {
              if (a['filename']?.endsWith('.md') ?? false) {
                return Center(
                  child: Icon(Symbols.markdown, size: 48),
                );
              }
              return Center(
                child: Icon(Symbols.text_fields, size: 48),
              );
            }
            if (filetype == 'application/json') {
              return Center(
                child: Icon(Symbols.file_json, size: 48, fill: 1),
              );
            }
            if (filetype.startsWith('video')) {
              return Center(
                child: Icon(Symbols.movie, size: 48),
              );
            }
            if (['zip', '7z'].any(filetype.endsWith)) {
              return Center(
                child: Icon(Symbols.folder_zip, size: 48),
              );
            }
            if (a['thumbnail'] != null) {
              return JiraAvatar(
                url: a['thumbnail'],
                boxFit: BoxFit.cover,
              );
            }
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(height: 12),
                  Icon(Symbols.file_present_rounded, size: 48),
                  Text(a['mimeType'], style: TextStyle(color: Theme.of(context).hintColor)),
                ],
              ),
            );
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(8.0),
        child: Builder(
          builder: (context) {
            String name = a['filename'];
            String part1 = basenameWithoutExtension(name);
            String part2 = extension(name);
            if (part1.length > 5) {
              part2 = '${part1.substring(part1.length - 3)}$part2';
              part1 = part1.substring(0, part1.length - 3);
            }
            return Tooltip(
              message: name,
              child: Row(
                children: [
                  Flexible(child: Text(part1, overflow: TextOverflow.ellipsis)),
                  Text(part2, overflow: TextOverflow.ellipsis),
                ],
              ),
            );
          },
        ),
      ),
    ],
  );
}

class AttachmentsDialog extends StatefulWidget {
  const AttachmentsDialog(this.attachments, {super.key, this.selectedAttachmentID});
  final List attachments;
  final String? selectedAttachmentID;

  @override
  State<AttachmentsDialog> createState() => _AttachmentsDialogState();
}

class _AttachmentsDialogState extends State<AttachmentsDialog> {
  late String selectedAttachmentID;
  bool previewAsText = false;

  @override
  void initState() {
    selectedAttachmentID = widget.selectedAttachmentID ?? widget.attachments.first['id'];
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    Map attachment = widget.attachments.firstWhere((a) => a['id'] == selectedAttachmentID);
    String contentURL = attachment['content'];
    String filetype = attachment['mimeType']; //"mimeType": "image/png"
    Widget content = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 16,
      children: [
        Text('Cannot preview this content type (${attachment['mimeType']}).'),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 16,
          children: [
            TextButton.icon(
              onPressed: () => setState(() => previewAsText = true),
              label: Text('View as text'),
              icon: Icon(Symbols.text_fields),
            ),
            FilledButton.icon(
              onPressed: () {
                launchUrl(Uri.parse(contentURL));
              },
              label: Text('Download'),
              icon: Icon(Symbols.download),
            ),
          ],
        ),
      ],
    );

    bool isMediaType = false;

    if (filetype.split('/')[0] == 'image') {
      isMediaType = true;
      content = Image.network(
        contentURL,
        headers: {'Authorization': JiraAuth().authHeader},
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child; // <- key line
          final total = progress.expectedTotalBytes;
          final loaded = progress.cumulativeBytesLoaded;
          return Center(
            child: CircularProgressIndicator(
              value: total != null ? loaded / total : null,
            ),
          );
        },
        errorBuilder: (context, error, stack) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Symbols.broken_image),
            const SizedBox(height: 8),
            Text('Failed to load image\n$error', textAlign: TextAlign.center),
          ],
        ),
      );
    } else if (previewAsText || filetype == 'text/plain') {
      content = FutureBuilder(
        future: fetchText(contentURL),
        builder: (context, asyncSnapshot) {
          if (asyncSnapshot.hasError) {
            return ErrorWidget('Could not load the text:\n${asyncSnapshot.error}');
          }
          if (asyncSnapshot.hasData) {
            return ScrollbarTheme(
              data: ScrollbarThemeData(thumbVisibility: WidgetStatePropertyAll(true)),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16.0),

                      child: (attachment['filename']?.endsWith('.md') ?? false)
                          ? MarkdownBody(
                              data: asyncSnapshot.data!,
                              selectable: true,
                              styleSheet: MarkdownStyleSheet(code: const TextStyle(fontFamily: 'RobotoMono')),
                            )
                          : SelectableText(
                              asyncSnapshot.data!,
                              style: const TextStyle(fontFamily: 'RobotoMono'),
                            ),
                    ),
                  ),
                ),
              ),
            );
          }
          return Center(child: CircularProgressIndicator());
        },
      );
    } else if (filetype == 'application/json') {
      content = FutureBuilder(
        future: fetchText(contentURL),
        builder: (context, asyncSnapshot) {
          if (asyncSnapshot.hasError) {
            return ErrorWidget('Could not load the text:\n${asyncSnapshot.error}');
          }
          if (asyncSnapshot.hasData) {
            dynamic jsonDecodedData;
            if ((attachment['filename'] as String).endsWith('.ips')) {
              // We wrap it in a list to ensure ips files don't crash the decoder (they dont have a single json root :/)
              jsonDecodedData = jsonDecode('{"data": [${asyncSnapshot.data!.replaceAll(RegExp(r'}\s*{'), '}, {')}]}');
              if ((jsonDecodedData["data"] as List).length == 1) {
                jsonDecodedData = jsonDecodedData["data"];
              }
            } else {
              jsonDecodedData = jsonDecode(asyncSnapshot.data!);
            }
            return ScrollbarTheme(
              data: ScrollbarThemeData(thumbVisibility: WidgetStatePropertyAll(true)),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16.0),
                      child: JsonViewer(
                        data: jsonDecodedData,
                        initialExpandDepth: ((attachment['filename'] as String).endsWith('.ips')) ? 4 : 2,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          return Center(child: CircularProgressIndicator());
        },
      );
    } // TODO are there non-plain text types?
    else if (filetype.startsWith('video')) {
      isMediaType = true;
      content = NetworkVideoPlayer(url: contentURL);
    }

    // Wrap medias with zoom controls
    if (isMediaType) {
      content = InteractiveViewer(child: Center(child: content));
    } else {
      content = Center(child: content);
    }

    return AlertDialog(
      constraints: BoxConstraints.expand(),
      title: Row(
        children: [
          Text(attachment['filename']),
          Spacer(),
          IconButton(onPressed: () => launchUrl(Uri.parse(contentURL)), icon: Icon(Symbols.download)),
        ],
      ),
      content: Row(
        children: [
          if (widget.attachments.length > 1)
            SizedBox(
              width: 200,
              child: ListView(
                scrollDirection: Axis.vertical,
                itemExtent: 150,

                children: [
                  for (var a in widget.attachments)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8.0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Material(
                          color: Theme.of(context).colorScheme.surfaceContainer,
                          child: InkWell(
                            onTap: (selectedAttachmentID == a['id'])
                                ? null
                                : () {
                                    setState(() {
                                      selectedAttachmentID = a['id'];
                                      previewAsText = false;
                                    });
                                  },
                            child: Container(
                              color: selectedAttachmentID == a['id'] ? Theme.of(context).colorScheme.secondaryContainer : null,
                              child: AttachmentPreview(a: a),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

          if (widget.attachments.length > 1) VerticalDivider(),
          Expanded(
            child: content,
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: Navigator.of(context).pop, child: Text('Close')),
      ],
    );
  }

  Future<String> fetchText(String url, {Duration timeout = const Duration(seconds: 15)}) async {
    final uri = Uri.parse(url);
    final res = await http.get(uri, headers: {'Authorization': JiraAuth().authHeader}).timeout(timeout);

    if (res.statusCode != 200) {
      throw Exception('Failed to load: ${res.statusCode}');
    }

    // Try to respect the server’s charset if provided; default to UTF-8.
    final contentType = res.headers['content-type'] ?? '';
    final charset = RegExp(r'charset=([^\s;]+)', caseSensitive: false).firstMatch(contentType)?.group(1)?.toLowerCase();

    if (charset == 'iso-8859-1' || charset == 'latin1') {
      return const Latin1Decoder().convert(res.bodyBytes);
    } else if (charset == 'utf-16') {
      return const Utf16Codec().decode(res.bodyBytes);
    } else {
      return utf8.decode(res.bodyBytes);
    }
  }
}

/// "Related work items": issue-to-issue links (already in this issue's own
/// `fields`, available immediately) plus Web Links (a separate endpoint,
/// fetched here) — combined into one panel since they're both, from a
/// reader's point of view, just "other things this issue points to".
class RelatedWorkItemsSection extends StatelessWidget {
  const RelatedWorkItemsSection({super.key, required this.workItem});
  final JiraWorkItemData workItem;

  @override
  Widget build(BuildContext context) {
    final issueLinksData = ((workItem.fields?['issuelinks'] as List?) ?? const []).cast<Map>();
    final issueKey = workItem.key;

    return FutureBuilder<List<dynamic>>(
      future: issueKey == null ? Future.value(const []) : JiraApi().remoteLinks(issueKey),
      builder: (context, snapshot) {
        final webLinks = snapshot.data ?? const [];
        // Nothing to show once loaded (or nothing that was ever going to
        // change once it does, with no issue links to show meanwhile).
        if (issueLinksData.isEmpty && webLinks.isEmpty) return const SizedBox.shrink();

        // type name => type data and list of links
        Map<String, (Map, List)> typesSplitData = {};
        for (var section in issueLinksData) {
          String sectionName = section['type']['name'];
          if (!typesSplitData.containsKey(sectionName)) {
            typesSplitData[sectionName] = (section['type'], []);
          }
          typesSplitData[sectionName]!.$2.add((section.containsKey('inwardIssue') ? 'in' : 'out', section['inwardIssue'] ?? section['outwardIssue']));
        }

        return ExpandablePanel(
          'Related work items',
          content: Column(
            spacing: 16,
            children: [
              for (var section in typesSplitData.entries) IssueLinkSection(section.value.$1, section.value.$2),
              if (webLinks.isNotEmpty)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Web links', style: Theme.of(context).textTheme.titleSmall),
                    SizedBox(height: 4),
                    TruncatedLinkList(children: [for (final link in webLinks) WebLinkTile(link as Map)]),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class WebLinkTile extends StatelessWidget {
  const WebLinkTile(this.data, {super.key});
  final Map data;

  @override
  Widget build(BuildContext context) {
    final object = (data['object'] as Map?) ?? const {};
    final url = object['url']?.toString();
    final title = object['title']?.toString() ?? url ?? 'Untitled link';
    final iconUrl = (object['icon'] as Map?)?['url16x16']?.toString();

    return ListTile(
      leading: iconUrl != null ? SizedBox.square(dimension: 20, child: JiraAvatar(url: iconUrl)) : const Icon(Symbols.link),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: url == null
          ? null
          : Text(
              url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Theme.of(context).hintColor),
            ),
      trailing: IconButton(
        onPressed: url == null ? null : () => launchUrl(Uri.parse(url)),
        icon: const Icon(Symbols.open_in_new),
        tooltip: 'Open in browser',
      ),
      onTap: url == null ? null : () => launchUrl(Uri.parse(url)),
    );
  }
}

/// A run of links, capped until the reader asks for the rest.
///
/// An issue with sixty web links would otherwise bury everything below it,
/// and the point of this section is to be glanced at.
class TruncatedLinkList extends StatefulWidget {
  const TruncatedLinkList({super.key, required this.children, this.limit = 10});

  final List<Widget> children;
  final int limit;

  @override
  State<TruncatedLinkList> createState() => _TruncatedLinkListState();
}

class _TruncatedLinkListState extends State<TruncatedLinkList> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final hiddenCount = widget.children.length - widget.limit;
    if (hiddenCount <= 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...(_showAll ? widget.children : widget.children.take(widget.limit)),
        ListTile(
          dense: true,
          leading: Icon(_showAll ? Symbols.expand_less : Symbols.expand_more, size: 20),
          title: Text(
            _showAll ? 'Show less' : 'Show $hiddenCount more',
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
          onTap: () => setState(() => _showAll = !_showAll),
        ),
      ],
    );
  }
}

class IssueLinkSection extends StatelessWidget {
  const IssueLinkSection(this.typeData, this.issueLinksData, {super.key});

  final Map typeData;
  final List issueLinksData;

  @override
  Widget build(BuildContext context) {
    bool containsInward = issueLinksData.any((element) => element.$1 == 'in');
    bool containsOutward = issueLinksData.any((element) => element.$1 == 'out');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (containsInward) ...[
          Text(typeData['inward'], style: Theme.of(context).textTheme.titleSmall),
          SizedBox(height: 4),
          TruncatedLinkList(children: [for (var i in issueLinksData.where((element) => element.$1 == 'in')) IssueLinkTile(i.$2)]),
        ],
        if (containsInward && containsOutward) SizedBox(height: 16),
        if (containsOutward) ...[
          Text(typeData['outward'], style: Theme.of(context).textTheme.titleSmall),
          SizedBox(height: 4),
          TruncatedLinkList(children: [for (var i in issueLinksData.where((element) => element.$1 == 'out')) IssueLinkTile(i.$2)]),
        ],
      ],
    );
  }
}

class IssueLinkTile extends StatelessWidget {
  const IssueLinkTile(this.issueLinkData, {super.key, this.onSelect, this.trailing});

  final Map issueLinkData;
  final void Function(String issueKey)? onSelect;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    titleAlignment: ListTileTitleAlignment.titleHeight,
    leading: SizedBox.square(dimension: 20, child: JiraAvatar(url: issueLinkData['fields']['issuetype']['iconUrl'])),
    title: Row(
      spacing: 16,
      children: [
        Expanded(
          child: Text.rich(
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            TextSpan(
              children: [
                TextSpan(
                  text: issueLinkData['key'],
                  style: TextStyle(
                    decoration: issueLinkData['fields']['status']['statusCategory']['key'] == 'done' ? TextDecoration.lineThrough : null,
                  ),
                ),
                WidgetSpan(child: SizedBox(width: 8)),
                TextSpan(
                  text: issueLinkData['fields']['summary'],
                ),
              ],
            ),
            style: Theme.of(context).textTheme.bodyLarge!.copyWith(
              color: Theme.of(context).hintColor,
            ),
          ),
        ),
        CustomWorkItemStatusIndicator(
          issueLinkData['fields']['status']['name'],
          colorName: issueLinkData['fields']['status']['statusCategory']['colorName'],
        ),
        SizedBox.square(
          dimension: 20,
          child: Tooltip(
            message: issueLinkData['fields']['priority']['name'],
            child: JiraAvatar(url: issueLinkData['fields']['priority']['iconUrl']),
          ),
        ),
        if (kDebugMode)
          IconButton(
            onPressed: () => showDialog(
              context: context,
              builder: (context) => AlertDialog(
                content: SingleChildScrollView(child: JsonViewer(data: issueLinkData)),
              ),
            ),
            tooltip: 'Debug: inspect json',
            icon: Icon(Symbols.code),
            color: Colors.amber.shade900,
          ),
      ],
    ),
    trailing:
        trailing ??
        IconButton(
          onPressed: () => launchUrl(Uri.parse('https://${SettingsModel().domainController.text}.atlassian.net/browse/${issueLinkData['key']}')),
          icon: Icon(Symbols.open_in_new),
          tooltip: 'Open in browser',
        ),
    onTap: () {
      if (onSelect != null) return onSelect!.call(issueLinkData['key']);
      final scope = IssueNavigationScope.maybeOf(context);
      if (scope != null) return scope.onOpen(issueLinkData['key'] as String);
      showDialog(
        context: context,
        builder: (_) => SingleJiraWorkItemDialog(
          JiraWorkItemData.fromJson({'data': issueLinkData}),
          initialTab: JiraWorkItemTab.details,
        ),
      );
    },
  );
}

class ListingTypeField<T> extends StatelessWidget {
  const ListingTypeField(
    this.name, {
    super.key,
    required this.itemList,
    this.itemToString,
    this.itemToTooltip,
    this.onTap,
    this.icon,
  });

  final String name;
  final List<T>? itemList;
  final String Function(T item)? itemToString;
  final String Function(T item)? itemToTooltip;
  final void Function(T item)? onTap;
  final Widget? icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Container(
      height: 50,
      padding: EdgeInsetsGeometry.only(top: 8, bottom: 8, left: 16, right: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: 8,
        children: [
          ?icon,

          Expanded(
            child: FadingEdgeScrollView.fromScrollView(
              child: ListView(
                scrollDirection: Axis.horizontal,
                controller: ScrollController(),
                children: [
                  // NAME
                  Center(child: Text(name, style: Theme.of(context).textTheme.titleSmall)),
                  SizedBox(width: 8),
                  // If none is listed
                  if (itemList == null || itemList!.isEmpty)
                    Center(child: Text('None'))
                  else
                    for (var item in itemList!)
                      Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: Tooltip(
                          message: _itemToTooltip(item),
                          child: Chip(label: Text(_itemToString(item))),
                        ),
                      ),
                ],
              ),
            ),
          ),
          // Where an EditableField around this card puts its edit button.
          ?EditFieldButton.maybeOf(context),
        ],
      ),
    ),
  );

  String _itemToString(T item) => itemToString?.call(item) ?? item.toString();
  String _itemToTooltip(T item) => itemToTooltip?.call(item) ?? '';
}

class VersionsField extends StatelessWidget {
  const VersionsField(
    this.name, {
    super.key,
    required this.workItem,
    required this.property,
    this.icon,
  });

  final String name, property;
  final JiraWorkItemData workItem;
  final Widget? icon;

  @override
  Widget build(BuildContext context) => EditableField(
    inlineButton: true,
    fieldId: property,
    currentValue: workItem.fields?[property],
    child: ListingTypeField(
      name,
      icon: icon,
      itemList: versionList(),
      itemToString: (item) => item['name'],
      itemToTooltip: (item) => item['description'],
    ),
  );

  List<dynamic>? versionList() {
    var versionList = workItem.fields![property] as List?;
    versionList?.sort(
      (a, b) {
        if (a['released'] && b['released']) {
          return DateTime.parse(b['releaseDate']).compareTo(DateTime.parse(a['releaseDate']));
        } else if (a['released']) {
          return DateTime(9999).compareTo(DateTime.parse(a['releaseDate']));
        } else if (b['released']) {
          return DateTime.parse(b['releaseDate']).compareTo(DateTime(9999));
        }
        return int.parse(b['id']).compareTo(int.parse(a['id']));
      },
    );
    return versionList;
  }
}

class DateDisplay extends StatelessWidget {
  const DateDisplay(this.title, {super.key, this.dateString, this.date}) : assert((dateString == null) != (date == null), 'Exactly one of dateString or date must be provided.');
  final String? title;
  final String? dateString;
  final DateTime? date;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        if (title != null) TextSpan(text: '$title: '),
        TextSpan(text: formatDateString()),
      ],
    ),
    style: TextStyle(
      color: Theme.of(context).hintColor,
    ),
  );

  String formatDateString() {
    DateTime time;
    if (date != null) {
      time = date!;
    } else {
      try {
        // Parse the input string — note that the timezone offset format (+0100)
        // isn't ISO 8601-compliant, so we insert a colon for Dart's parser.
        final normalized = dateString!.replaceFirstMapped(
          RegExp(r'([+-]\d{2})(\d{2})$'),
          (match) => '${match[1]}:${match[2]}',
        );

        time = DateTime.parse(normalized);
      } catch (e) {
        return 'Invalid date';
      }
    } // Example: "December 6, 2024 at 10:32 AM"
    final formatted = DateFormat("MMMM d, y 'at' h:mm a").format(time);
    return formatted;
  }
}
