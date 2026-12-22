import 'package:meta/meta.dart';

enum ProjectViewKind {
  list('list'),
  gantt('gantt'),
  table('table'),
  kanban('kanban');

  new(this.wireName);

  final String wireName;

  static ProjectViewKind? fromWire(String? name) =>
      values.where((k) => k.wireName == name).firstOrNull;
}

enum BucketConfigurationMode {
  none('none'),
  manual('manual'),
  filter('filter');

  new(this.wireName);

  final String wireName;

  static BucketConfigurationMode fromWire(String? name) =>
      values.where((m) => m.wireName == name).firstOrNull ?? none;
}

/// The filter a view applies server-side on top of every request.
@immutable
final class ViewFilter {
  const new({
    this.filter = '',
    this.search = '',
    this.sortBy = const [],
    this.orderBy = const [],
    this.includeNulls = false,
    this.includeSubprojects = false,
  });

  final String filter;
  final String search;
  final List<String> sortBy;
  final List<String> orderBy;
  final bool includeNulls;

  /// Stored by Vikunja 2.9 and newer, set on the web; the app never sends
  /// it.
  final bool includeSubprojects;

  @override
  bool operator ==(Object other) =>
      other is ViewFilter &&
      other.filter == filter &&
      other.search == search &&
      _sameStrings(other.sortBy, sortBy) &&
      _sameStrings(other.orderBy, orderBy) &&
      other.includeNulls == includeNulls &&
      other.includeSubprojects == includeSubprojects;

  @override
  int get hashCode => Object.hash(
    filter,
    search,
    Object.hashAll(sortBy),
    Object.hashAll(orderBy),
    includeNulls,
    includeSubprojects,
  );

  static bool _sameStrings(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

@immutable
final class ProjectView {
  const new({
    required this.id,
    required this.projectId,
    required this.title,
    required this.kind,
    this.position = 0,
    this.filter,
    this.bucketConfigurationMode = BucketConfigurationMode.none,
    this.defaultBucketId = 0,
    this.doneBucketId = 0,
  });

  final int id;
  final int projectId;
  final String title;
  final ProjectViewKind kind;
  final double position;
  final ViewFilter? filter;
  final BucketConfigurationMode bucketConfigurationMode;

  /// 0 when the view has none.
  final int defaultBucketId;
  final int doneBucketId;

  /// Whether the view lists the tasks of the projects below its own too:
  /// the server takes its filter's flag only for a view of a real project
  /// that is no board.
  bool get includesSubprojects =>
      projectId > 0 &&
      kind != ProjectViewKind.kanban &&
      (filter?.includeSubprojects ?? false);

  @override
  bool operator ==(Object other) =>
      other is ProjectView &&
      other.id == id &&
      other.projectId == projectId &&
      other.title == title &&
      other.kind == kind &&
      other.position == position &&
      other.filter == filter &&
      other.bucketConfigurationMode == bucketConfigurationMode &&
      other.defaultBucketId == defaultBucketId &&
      other.doneBucketId == doneBucketId;

  @override
  int get hashCode => Object.hash(
    id,
    projectId,
    title,
    kind,
    position,
    filter,
    bucketConfigurationMode,
    defaultBucketId,
    doneBucketId,
  );

  @override
  String toString() => 'ProjectView($id, ${kind.wireName})';
}
