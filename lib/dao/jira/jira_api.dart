import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:jira_platform_api/api.dart' as jira;
import 'package:jira_software_api/api.dart' as agile;
import 'package:jira_watcher/dao/jira/jira_auth.dart';
import 'package:jira_watcher/models/jira_field_editing.dart';
import 'package:jira_watcher/models/jira_work_item_data.dart';
import 'package:jira_watcher/models/settings_model.dart';
import 'package:loggy/loggy.dart';

/// Jira access for the app.
///
/// Two layers on purpose. The generated API classes are exposed directly, so any
/// of the 721 published operations is reachable without adding a method here —
/// that was the whole point of generating them. On top sit the handful of
/// conveniences the app already had, which deliberately return **raw decoded
/// JSON** rather than typed models.
///
/// That raw boundary is not laziness. `JiraWorkItemData`, the update views and
/// `AdfRenderer` all read untyped maps today, and Atlassian Document Format is
/// not described by the spec at all — `Comment.body` carries a prose description
/// and no type, so the generator emits `Object?` regardless. Typing these paths
/// would mean rewriting the renderer for no gain. New code should prefer the
/// typed API classes below.
class JiraApi with GlobalLoggy {
  static final JiraApi _instance = JiraApi._internal();

  factory JiraApi() => _instance;

  JiraApi._internal() {
    // Credentials can change while running — the sign-in screen writes them — so
    // a cached client has to be discarded rather than kept pointing at the old site.
    JiraAuth().addListener(_invalidateClients);
  }

  jira.ApiClient? _platformClient;
  agile.ApiClient? _agileClient;

  void _invalidateClients() {
    _platformClient = null;
    _agileClient = null;
  }

  jira.ApiClient get client => _platformClient ??= jira.ApiClient(
    basePath: JiraAuth().siteUrl ?? 'https://unconfigured.invalid',
    authentication: JiraAuth().authentication,
  );

  agile.ApiClient get agileClient => _agileClient ??= agile.ApiClient(
    basePath: JiraAuth().siteUrl ?? 'https://unconfigured.invalid',
    authentication: agile.HttpBasicAuth(username: JiraAuth().email ?? '', password: JiraAuth().apiToken ?? ''),
  );

  // The generated surface. Anything not covered by a convenience below is one of
  // these, or one of the ~90 other classes constructed the same way.
  jira.MyselfApi get myselfApi => jira.MyselfApi(client);
  jira.IssuesApi get issues => jira.IssuesApi(client);
  jira.IssueSearchApi get search => jira.IssueSearchApi(client);
  jira.ProjectsApi get projects => jira.ProjectsApi(client);
  jira.IssueCommentsApi get comments => jira.IssueCommentsApi(client);
  jira.IssueWorklogsApi get worklogs => jira.IssueWorklogsApi(client);
  jira.IssueAttachmentsApi get attachments => jira.IssueAttachmentsApi(client);
  jira.IssueFieldsApi get fieldsApi => jira.IssueFieldsApi(client);
  jira.IssueRemoteLinksApi get remoteLinksApi => jira.IssueRemoteLinksApi(client);
  jira.JQLApi get jql => jira.JQLApi(client);
  agile.BoardApi get boards => agile.BoardApi(agileClient);
  agile.SprintApi get sprints => agile.SprintApi(agileClient);

  /// Fields the single-work-item view renders itself, so it can offer to hide
  /// them from the raw field dump.
  static const defaultFields = [
    'assignee',
    'attachment',
    'comment',
    'components',
    'created',
    'creator',
    'description',
    'environment',
    'fixVersions',
    'issuelinks',
    'issuetype',
    'labels',
    'lastViewed',
    'priority',
    'project',
    'reporter',
    'resolutiondate',
    'status',
    'statusCategory',
    'statuscategorychangedate',
    'summary',
    'updated',
    'versions',
    'watches',
  ];

  // CURRENT USER //////////////////////////////////////////////////////////////

  Map<String, dynamic>? _cachedMyself;

  /// The signed-in user, as a raw map.
  ///
  /// Cached because several widgets ask "is this me?" while rendering, and it
  /// cannot change without the credentials changing.
  Future<Map<String, dynamic>?> myself({bool allowCache = true}) async {
    if (allowCache && _cachedMyself != null) return _cachedMyself;
    final response = await myselfApi.getCurrentUserWithHttpInfo();
    if (response.statusCode != 200) {
      loggy.warning('GET /myself returned ${response.statusCode}');
      return null;
    }
    return _cachedMyself = _decode(response);
  }

  /// The raw response, for the one caller that needs the status code: startup
  /// distinguishes an expired token (401) from any other failure.
  Future<http.Response> myselfRaw() => myselfApi.getCurrentUserWithHttpInfo();

  // WORK ITEMS ////////////////////////////////////////////////////////////////

  /// A single work item as raw JSON, which is what [JiraWorkItemData] and the
  /// views consume.
  Future<Map<String, dynamic>?> workItem(String key, {List<String> expand = const []}) async {
    final response = await issues.getIssueWithHttpInfo(
      key,
      expand: expand.isEmpty ? null : expand.join(','),
    );
    if (response.statusCode != 200) {
      loggy.warning('GET /issue/$key returned ${response.statusCode}');
      return null;
    }
    return _decode(response);
  }

  /// A JQL search, as raw JSON.
  ///
  /// The endpoint rejects an unrestricted query outright — "Unbounded JQL queries
  /// are not allowed here" — so every caller has to narrow it, by project or by
  /// date. That is a constraint of the endpoint, not of this method.
  Future<Map<String, dynamic>?> jqlSearch(
    String jql, {
    int maxResults = 0,
    String? nextPageToken,
    List<String> fields = const ['id'],
    List<String> expand = const [],
  }) async {
    final response = await search.searchAndReconsileIssuesUsingJqlWithHttpInfo(
      jql: jql,
      maxResults: maxResults == 0 ? null : maxResults,
      nextPageToken: nextPageToken,
      fields: fields,
      expand: expand.isEmpty ? null : expand.join(','),
    );
    if (response.statusCode != 200) {
      loggy.warning('GET /search/jql returned ${response.statusCode}: ${response.body}');
      return null;
    }
    return _decode(response);
  }

  /// The updates list: work items ordered by recency, one page at a time.
  ///
  /// [extraClauses] are ANDed in as-is — the property filters build them, and
  /// they are the one part of the query this method does not write itself.
  ///
  /// Returns the items, whether this was the last page, and the token for the
  /// next one.
  Future<(Iterable<JiraWorkItemData>, bool, String?)> lastUpdatedWorkItems({
    int maxResults = 0,
    DateTime? before,
    DateTime? after,
    List<String>? filterByProjectCodes,
    List<String> extraClauses = const [],
    String? nextPageToken,
  }) async {
    final starred = SettingsModel().starredProjects.value?.toSet() ?? {};
    final keys = filterByProjectCodes?.join(', ') ?? starred.map((k) => k.trim()).where((k) => k.isNotEmpty).join(',');

    // Bounded by project, which is also what keeps the endpoint from rejecting it.
    final clauses = <String>[
      if (keys.isNotEmpty) 'project in ($keys)',
      if (before != null) 'updated <= "${_jiraDate(before)}"',
      if (after != null) 'updated >= "${_jiraDate(after)}"',
      ...extraClauses,
    ];
    final jql = '${clauses.join(' AND ')} ORDER BY updated DESC';

    final data = await jqlSearch(
      jql,
      maxResults: maxResults,
      nextPageToken: nextPageToken,
      fields: ['*all'],
      expand: ['changelog'],
    );
    if (data == null) return (const <JiraWorkItemData>[], true, null);

    final now = DateTime.now();
    final issues = (data['issues'] as List? ?? const []).map((e) => JiraWorkItemData(e, lastCacheUpdate: now));
    return (issues, data['isLast'] as bool? ?? true, data['nextPageToken'] as String?);
  }

  // JQL AUTOCOMPLETE //////////////////////////////////////////////////////////

  /// The values Jira itself would suggest for [fieldName] in a JQL query,
  /// optionally narrowed to those matching [query].
  ///
  /// Each suggestion carries the literal to put in the query (`value`) and what
  /// to show the user (`displayName`) — the two differ wherever a field is
  /// backed by ids, which is exactly where filtering by display name would
  /// break on a rename. Site-wide rather than per-project: this endpoint takes
  /// no project, so a project tab narrows the results, not the suggestions.
  ///
  /// Returns nothing rather than throwing when the field cannot be
  /// autocompleted (Jira answers 400 for those), which the picker shows as an
  /// empty list.
  Future<List<jira.AutoCompleteSuggestion>> fieldSuggestions(String fieldName, {String? query}) async {
    try {
      final data = await jql.getFieldAutoCompleteForQueryString(
        fieldName: fieldName,
        fieldValue: (query == null || query.isEmpty) ? null : query,
      );
      return data?.results ?? const [];
    } on jira.ApiException catch (e) {
      loggy.warning('No autocomplete for JQL field $fieldName: ${e.code}');
      return const [];
    }
  }

  jira.JQLReferenceData? _jqlReferenceCache;

  /// What Jira's own query editor knows about this site: every field it can be
  /// queried by, and every function that can stand in for a value
  /// (`currentUser()`, `openSprints()`…). Cached — it only moves when an admin
  /// adds or removes a field.
  Future<jira.JQLReferenceData?> jqlReferenceData({bool refresh = false}) async {
    if (_jqlReferenceCache != null && !refresh) return _jqlReferenceCache;
    try {
      return _jqlReferenceCache = await jql.getAutoComplete();
    } on jira.ApiException catch (e) {
      loggy.warning('GET /jql/autocompletedata returned ${e.code}');
      return null;
    }
  }

  /// The fields behind the custom property filter's menu.
  Future<List<jira.FieldReferenceData>> jqlFields({bool refresh = false}) async => (await jqlReferenceData(refresh: refresh))?.visibleFieldNames ?? const [];

  /// The JQL functions this site offers, for the smart values a picker can
  /// offer alongside the literal ones.
  Future<List<jira.FunctionReferenceData>> jqlFunctions({bool refresh = false}) async => (await jqlReferenceData(refresh: refresh))?.visibleFunctionNames ?? const [];

  /// Jira's own reading of [query]: the errors it would refuse it for, empty
  /// when it is good.
  ///
  /// Hand-decoded rather than through the generated [ParsedJqlQuery] model:
  /// that model's `structure` is Jira's discriminated union of clause shapes
  /// (a compound clause carries `clauses`, a leaf carries `field`/`operand`)
  /// flattened into one class that requires every variant's fields at once, so
  /// deserializing the structure of any *valid* query — the only time `strict`
  /// validation returns one — throws. Reading `errors` off the raw JSON sidesteps
  /// that; nothing here needs the parsed structure.
  ///
  /// An empty list also means "could not tell" — a site that will not answer
  /// the parse endpoint should not stop someone running a query, so the search
  /// itself stays the final word.
  Future<List<String>> jqlErrors(String query) async {
    try {
      final response = await jql.parseJqlQueriesWithHttpInfo('strict', jira.JqlQueriesToParse(queries: [query]));
      if (response.statusCode >= 400) {
        loggy.warning('POST /jql/parse returned ${response.statusCode}');
        return const [];
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final results = (decoded['queries'] as List? ?? const []).cast<Map<String, dynamic>>();
      return [
        for (final result in results) ...(result['errors'] as List? ?? const []).cast<String>(),
      ];
    } catch (e, st) {
      loggy.warning('POST /jql/parse failed: $e\n$st');
      return const [];
    }
  }

  // PROJECTS //////////////////////////////////////////////////////////////////

  Future<List<dynamic>> allProjects() async {
    final response = await projects.getAllProjectsWithHttpInfo();
    if (response.statusCode != 200) {
      loggy.warning('GET /project returned ${response.statusCode}');
      return const [];
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
  }

  Future<Map<String, dynamic>?> project(String keyOrId, {List<String>? expand}) async {
    final response = await projects.getProjectWithHttpInfo(
      keyOrId,
      expand: (expand == null || expand.isEmpty) ? null : expand.join(','),
    );
    if (response.statusCode != 200) {
      loggy.warning('GET /project/$keyOrId returned ${response.statusCode}');
      return null;
    }
    return _decode(response);
  }

  // REMOTE LINKS //////////////////////////////////////////////////////////////

  /// This issue's "Web Links" — added via Jira's own Link > paste-a-URL
  /// flow. Entirely separate from `issuelinks` (issue-to-issue links,
  /// already part of the issue's own `fields`) and from custom fields, so
  /// this is its own endpoint.
  ///
  /// Raw JSON, not the generated typed response: the spec's `200` schema
  /// for this endpoint is a single object rather than the array the API
  /// actually returns, so the generated `getRemoteIssueLinks()` decodes
  /// wrong — `getRemoteIssueLinksWithHttpInfo` sidesteps that.
  Future<List<dynamic>> remoteLinks(String issueIdOrKey) async {
    final response = await remoteLinksApi.getRemoteIssueLinksWithHttpInfo(issueIdOrKey);
    if (response.statusCode != 200) {
      loggy.warning('GET /issue/$issueIdOrKey/remotelink returned ${response.statusCode}');
      return const [];
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
  }

  // DEVELOPMENT (dev-status) ////////////////////////////////////////////////////

  /// Branch/commit/pull-request/build detail behind a "Development" field's
  /// summary. Jira's dev-status API — undocumented, not part of the public
  /// REST spec, so there is no generated client for it, no guarantee this
  /// endpoint or its parameters stay stable, and no confirmed set of valid
  /// [applicationType] values; it is whatever key the field's own summary
  /// reported this data under. Returns null on anything unexpected rather
  /// than throwing — every caller treats that identically to "no detail
  /// available", falling back to the summary counts alone.
  Future<Map<String, dynamic>?> developmentDetail({required String issueId, required String applicationType, required String dataType}) async {
    final site = JiraAuth().siteUrl;
    if (site == null) return null;
    final uri = Uri.parse(
      '$site/rest/dev-status/1.0/issue/detail',
    ).replace(queryParameters: {'issueId': issueId, 'applicationType': applicationType, 'dataType': dataType});
    try {
      final response = await authenticatedGet(uri);
      if (response.statusCode != 200) {
        loggy.warning('GET /rest/dev-status/1.0/issue/detail ($dataType via $applicationType) returned ${response.statusCode}');
        return null;
      }
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } on Object catch (e) {
      loggy.warning('GET /rest/dev-status/1.0/issue/detail ($dataType via $applicationType) failed: $e');
      return null;
    }
  }

  // FIELDS ////////////////////////////////////////////////////////////////////

  /// Every field this site knows about — built in and custom — with each
  /// one's display name and schema (type). Raw issue JSON only ever carries
  /// a custom field's id (`customfield_10056`); this is what turns that back
  /// into something a reader recognizes and a renderer knows how to format.
  /// Typed, unlike most of this class's conveniences — [FieldDetails]
  /// already fully describes this response, no ADF-shaped surprises here.
  Future<List<jira.FieldDetails>> allFields() async {
    try {
      return await fieldsApi.getFields() ?? const [];
    } on jira.ApiException catch (e) {
      loggy.warning('GET /field returned ${e.code}: ${e.message}');
      return const [];
    }
  }

  // EDITING ///////////////////////////////////////////////////////////////////

  /// Which of [key]'s fields the signed-in user may edit, and what each one
  /// accepts. A field missing from here is not editable by them on this issue.
  ///
  /// Raw rather than the generated `getEditIssueMeta`: allowed values are
  /// untyped objects whose keys differ by field type, which is exactly what
  /// [EditableFieldMeta] reads.
  Future<Map<String, EditableFieldMeta>?> editMeta(String key) async {
    try {
      final response = await issues.getEditIssueMetaWithHttpInfo(key);
      if (response.statusCode != 200) {
        loggy.warning('GET /issue/$key/editmeta returned ${response.statusCode}');
        return null;
      }
      return parseEditMeta(_decode(response));
    } on Object catch (e) {
      loggy.warning('GET /issue/$key/editmeta failed: $e');
      return null;
    }
  }

  /// Sets [fields] on [key] — each entry as [encodeFieldValue] produced it.
  ///
  /// Raw rather than the generated `editIssue`: clearing a field means sending
  /// `null` for it, and `IssueUpdateDetails.fields` is a `Map<String, Object>`
  /// that cannot hold one.
  Future<JiraWriteResult> editFields(String key, Map<String, Object?> fields, {Map<String, String> fieldNames = const {}}) => _write('PUT', '/rest/api/3/issue/${Uri.encodeComponent(key)}', {'fields': fields}, fieldNames: fieldNames);

  /// The status changes [key] can make, with the fields each one's screen asks
  /// for.
  Future<List<JiraTransition>?> transitions(String key) async {
    try {
      final response = await issues.getTransitionsWithHttpInfo(key, expand: 'transitions.fields');
      if (response.statusCode != 200) {
        loggy.warning('GET /issue/$key/transitions returned ${response.statusCode}');
        return null;
      }
      return parseTransitions(_decode(response));
    } on Object catch (e) {
      loggy.warning('GET /issue/$key/transitions failed: $e');
      return null;
    }
  }

  /// Moves [key] through [transitionId], filling in its screen's [fields].
  Future<JiraWriteResult> transition(String key, String transitionId, {Map<String, Object?> fields = const {}, Map<String, String> fieldNames = const {}}) => _write(
    'POST',
    '/rest/api/3/issue/${Uri.encodeComponent(key)}/transitions',
    {
      'transition': {'id': transitionId},
      if (fields.isNotEmpty) 'fields': fields,
    },
    fieldNames: fieldNames,
  );

  /// People matching [query], as raw user maps.
  ///
  /// With [assignableTo], only the ones who can be assigned that issue —
  /// anyone else would be refused by the save anyway. Without it, any active
  /// person on the site, for user-picker custom fields. Apps and bots are left
  /// out either way: nobody means one of them when they search for a name.
  Future<List<Map<String, dynamic>>> searchUsers(String query, {String? assignableTo}) async {
    final api = jira.UserSearchApi(client);
    try {
      final response = assignableTo == null ? await api.findUsersWithHttpInfo(query: query, maxResults: 20) : await api.findAssignableUsersWithHttpInfo(query: query, issueKey: assignableTo, maxResults: 20);
      if (response.statusCode != 200) {
        loggy.warning('User search returned ${response.statusCode}');
        return const [];
      }
      final users = jsonDecode(utf8.decode(response.bodyBytes));
      return [
        if (users is List)
          for (final user in users)
            if (user is Map && user['accountType'] != 'app' && user['active'] != false) user.cast<String, dynamic>(),
      ];
    } on Object catch (e) {
      loggy.warning('User search failed: $e');
      return const [];
    }
  }

  /// Adds a comment to [key], [body] being an ADF document.
  ///
  /// Raw, like the other writes: `Comment.body` is untyped in the spec, and the
  /// generated model would round-trip a document through `Object?` anyway.
  Future<JiraWriteResult> addComment(String key, Map<String, dynamic> body) => _write('POST', '/rest/api/3/issue/${Uri.encodeComponent(key)}/comment', {'body': body});

  /// Replaces the body of comment [commentId] on [key].
  Future<JiraWriteResult> updateComment(String key, String commentId, Map<String, dynamic> body) =>
      _write('PUT', '/rest/api/3/issue/${Uri.encodeComponent(key)}/comment/${Uri.encodeComponent(commentId)}', {'body': body});

  Future<JiraWriteResult> deleteComment(String key, String commentId) => _write('DELETE', '/rest/api/3/issue/${Uri.encodeComponent(key)}/comment/${Uri.encodeComponent(commentId)}', null);

  /// Starts the signed-in user watching [key].
  Future<JiraWriteResult> watch(String key) async {
    final accountId = (await myself())?['accountId'] as String?;
    if (accountId == null) return const JiraWriteResult.failed('Could not tell who is signed in.');
    // The body is the account id alone, as a JSON string.
    return _write('POST', '/rest/api/3/issue/${Uri.encodeComponent(key)}/watchers', accountId);
  }

  /// Stops the signed-in user watching [key].
  Future<JiraWriteResult> unwatch(String key) async {
    final accountId = (await myself())?['accountId'] as String?;
    if (accountId == null) return const JiraWriteResult.failed('Could not tell who is signed in.');
    return _write('DELETE', '/rest/api/3/issue/${Uri.encodeComponent(key)}/watchers?accountId=${Uri.encodeQueryComponent(accountId)}', null);
  }

  /// A write whose JSON body is built here rather than by a generated model.
  Future<JiraWriteResult> _write(String method, String path, Object? body, {Map<String, String> fieldNames = const {}}) async {
    try {
      final response = await client.invokeAPI(path, method, [], body, {}, {}, 'application/json');
      if (response.statusCode >= 200 && response.statusCode < 300) return const JiraWriteResult.ok();
      loggy.warning('$method $path returned ${response.statusCode}: ${response.body}');
      return JiraWriteResult.failed(describeJiraError(utf8.decode(response.bodyBytes), statusCode: response.statusCode, fieldNames: fieldNames));
    } on Object catch (e) {
      loggy.warning('$method $path failed: $e');
      return JiraWriteResult.failed('Could not reach Jira: $e');
    }
  }

  // RAW ///////////////////////////////////////////////////////////////////////

  /// An authenticated GET at an arbitrary URL on the site.
  ///
  /// For content the API describes only as a link — attachment bodies, media —
  /// where there is no typed operation to call.
  Future<http.Response> authenticatedGet(Uri uri, {Map<String, String>? headers}) => http.get(
    uri,
    headers: {
      'Authorization': JiraAuth().authHeader,
      'Accept': '*/*',
      ...?headers,
    },
  );

  /// Decoded as UTF-8 explicitly: Jira serves summaries and comments containing
  /// non-ASCII, and `response.body` would decode them as latin-1.
  Map<String, dynamic> _decode(http.Response response) => jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

  static String _jiraDate(DateTime d) => d.toIso8601String().replaceAll('T', ' ').substring(0, 16);
}
