import 'package:vikunja_api/src/dto/json_values.dart';
import 'package:vikunja_api/src/dto/subscription_codec.dart';
import 'package:vikunja_api/src/dto/user_codec.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

/// `max_permission` comes computed only in lists with `expand=permissions`
/// and in v2 single reads; [maxPermission], the v1 `x-max-permission`
/// header of a single read, wins over the body, which servers before 2.6
/// fill with 0 when nothing computed it. Null stays null: never read-only.
/// The lists and single reads carry the resolved `subscription` too.
Project parseProject(Object? json, {Permission? maxPermission}) {
  final map = objectOf(json, 'project');
  return Project(
    id: requireInt(map, 'id', 'project'),
    title: requireString(map, 'title', 'project'),
    description: stringOr(map, 'description', ''),
    identifier: stringOr(map, 'identifier', ''),
    hexColor: hexColorOf(map['hex_color']),
    parentProjectId: intOr(map, 'parent_project_id', 0),
    isArchived: boolOr(map, 'is_archived', fallback: false),
    isFavorite: boolOr(map, 'is_favorite', fallback: false),
    position: doubleOr(map, 'position', 0),
    owner: parseUser(map['owner']),
    views: List.unmodifiable(
      objectListOf(map['views']).map(parseProjectView).nonNulls,
    ),
    created: dateOf(map['created']),
    updated: dateOf(map['updated']),
    maxPermission: maxPermission ?? Permission.fromValue(map['max_permission']),
    subscription: _projectSubscriptionOf(map),
  );
}

/// Lenient: an unreadable value is taken as unknown rather than failing the
/// whole project list and with it the sync. A project is only ever covered
/// by its own or a parent project's subscription.
Subscription? _projectSubscriptionOf(Map<String, Object?> map) {
  try {
    final subscription = subscriptionOf(map);
    return subscription?.entity == SubscriptionEntity.project
        ? subscription
        : null;
  } on MalformedJson {
    return null;
  }
}

/// Null for a view kind this client does not know, so a newer server does
/// not break the project it belongs to.
ProjectView? parseProjectView(Object? json) {
  final map = objectOf(json, 'project view');
  final kind = ProjectViewKind.fromWire(stringOr(map, 'view_kind', ''));
  if (kind == null) return null;
  return ProjectView(
    id: requireInt(map, 'id', 'project view'),
    projectId: requireInt(map, 'project_id', 'project view'),
    title: stringOr(map, 'title', ''),
    kind: kind,
    position: doubleOr(map, 'position', 0),
    filter: switch (map['filter']) {
      final Map<String, Object?> filter => parseViewFilter(filter),
      _ => null,
    },
    bucketConfigurationMode: BucketConfigurationMode.fromWire(
      stringOr(map, 'bucket_configuration_mode', ''),
    ),
    defaultBucketId: intOr(map, 'default_bucket_id', 0),
    doneBucketId: intOr(map, 'done_bucket_id', 0),
  );
}

/// A view's `filter` object, and a saved filter's `filters`.
ViewFilter parseViewFilter(Map<String, Object?> json) => ViewFilter(
  filter: stringOr(json, 'filter', ''),
  search: stringOr(json, 's', ''),
  sortBy: stringListOf(json['sort_by']),
  orderBy: stringListOf(json['order_by']),
  includeNulls: boolOr(json, 'filter_include_nulls', fallback: false),
  includeSubprojects: boolOr(json, 'include_subprojects', fallback: false),
);

/// v1 and v2 create body; empty optional fields are left out, so the server
/// picks the position.
Map<String, Object?> encodeNewProject(NewProject project) => {
  'title': project.title,
  if (project.parentProjectId != 0)
    'parent_project_id': project.parentProjectId,
  if (hexColorWire(project.hexColor) case final hexColor
      when hexColor.isNotEmpty)
    'hex_color': hexColor,
};

/// Only the set fields; an empty colour or identifier clears it.
Map<String, Object?> encodeProjectChanges(ProjectChanges changes) => {
  'title': ?changes.title,
  'description': ?changes.description,
  'identifier': ?changes.identifier,
  if (changes.hexColor case final hexColor?)
    'hex_color': hexColorWire(hexColor),
  'parent_project_id': ?changes.parentProjectId,
  'is_favorite': ?changes.isFavorite,
  'is_archived': ?changes.isArchived,
  'position': ?changes.position,
};

/// The create body: no filter and no position when the draft has none, and
/// never a `project_id`.
Map<String, Object?> encodeNewView(ViewDraft view) => {
  'title': view.title,
  'view_kind': view.kind.wireName,
  if (view.filter case final filter?) 'filter': encodeViewFilter(filter),
  'bucket_configuration_mode': ?view.bucketConfigurationMode?.wireName,
  'position': ?view.position,
};

/// The update body: a draft without a filter sends none, which drops the
/// view's whole. A field the draft left unchanged is not sent, which keeps
/// the server's on v2's merge-patch and on v1's write over a fresh read
/// alike.
Map<String, Object?> encodeViewChanges(ViewDraft view) {
  bool sends(ViewDraftField field) => !view.unchanged.contains(field);
  return {
    if (sends(ViewDraftField.title)) 'title': view.title,
    if (sends(ViewDraftField.kind)) 'view_kind': view.kind.wireName,
    if (sends(ViewDraftField.filter))
      'filter': switch (view.filter) {
        final filter? => encodeViewFilter(filter),
        null => null,
      },
    if (sends(ViewDraftField.bucketConfigurationMode))
      'bucket_configuration_mode': ?view.bucketConfigurationMode?.wireName,
    'position': ?view.position,
  };
}

/// Every key the app edits, so that a v2 merge-patch replaces them; never
/// `include_subprojects`, which 2.4 to 2.8 refuse in a body (422, even
/// false) and which the merge keeps.
Map<String, Object?> encodeViewFilter(ViewFilter filter) => {
  'filter': filter.filter,
  's': filter.search,
  'sort_by': filter.sortBy,
  'order_by': filter.orderBy,
  'filter_include_nulls': filter.includeNulls,
};
