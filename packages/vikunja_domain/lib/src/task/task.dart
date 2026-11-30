import 'package:meta/meta.dart';
import 'package:vikunja_domain/src/account/user.dart';
import 'package:vikunja_domain/src/label/label.dart';
import 'package:vikunja_domain/src/task/task_relation_kind.dart';
import 'package:vikunja_domain/src/task/task_reminder.dart';

/// The web UI's priority scale.
enum TaskPriority {
  unset(0),
  low(1),
  medium(2),
  high(3),
  urgent(4),
  doNow(5);

  new(this.value);

  final int value;

  static TaskPriority fromValue(int value) =>
      values.where((p) => p.value == value).firstOrNull ?? unset;
}

enum RepeatMode {
  /// Every [Task.repeatAfter] after the previous date.
  afterAmount(0),

  /// Monthly, ignoring [Task.repeatAfter].
  monthly(1),

  /// [Task.repeatAfter] counted from the moment the task is marked done.
  fromCurrentDate(2);

  new(this.value);

  final int value;

  static RepeatMode fromValue(int value) =>
      values.where((m) => m.value == value).firstOrNull ?? afterAmount;
}

@immutable
final class Task {
  const new({
    required this.id,
    required this.title,
    required this.projectId,
    this.description = '',
    this.done = false,
    this.doneAt,
    this.dueDate,
    this.startDate,
    this.endDate,
    this.priority = TaskPriority.unset,
    this.percentDone = 0,
    this.hexColor = '',
    this.identifier = '',
    this.index = 0,
    this.isFavorite = false,
    this.position = 0,
    this.labels = const [],
    this.assignees = const [],
    this.reminders = const [],
    this.repeatAfter = Duration.zero,
    this.repeatMode = RepeatMode.afterAmount,
    this.relatedTasks = const {},
    this.bucketId = 0,
    this.createdBy,
    this.created,
    this.updated,
    this.commentCount = 0,
    this.isUnread = false,
  });

  /// The server's limit in code points from Vikunja 2.8.0 on. It checks
  /// only a title that changes, so a longer stored one stays editable.
  static const maxTitleLength = 1000;

  /// The server's limit from Vikunja 2.8.0 on, checked only when a task's
  /// reminders grow.
  static const maxReminders = 100;

  /// The longest [repeatAfter] the server takes (Vikunja's
  /// `MaxTaskRepeatAfterSeconds`, 10 years of 365 days); a longer one is
  /// refused with code 4029.
  static const maxRepeatAfter = Duration(days: 3650);

  final int id;
  final String title;
  final int projectId;

  /// HTML.
  final String description;
  final bool done;
  final DateTime? doneAt;
  final DateTime? dueDate;
  final DateTime? startDate;
  final DateTime? endDate;
  final TaskPriority priority;

  /// 0..1.
  final double percentDone;

  /// Six hex digits without `#`, or empty.
  final String hexColor;

  /// As the server sent it; see [displayIdentifier].
  final String identifier;
  final int index;
  final bool isFavorite;

  /// Position in the view the task was read through; 0 outside a view.
  final double position;
  final List<Label> labels;
  final List<User> assignees;
  final List<TaskReminder> reminders;
  final Duration repeatAfter;
  final RepeatMode repeatMode;

  /// Only the related tasks the user can access; nested tasks carry no
  /// relations of their own.
  final Map<TaskRelationKind, List<Task>> relatedTasks;

  /// Only set when the task was read through a kanban view.
  final int bucketId;
  final User? createdBy;
  final DateTime? created;
  final DateTime? updated;

  /// Only with the matching `expand`; 0 and false without it.
  final int commentCount;

  /// A comment by someone else arrived since the user last marked the task
  /// read.
  final bool isUnread;

  /// The web rule: a server identifier of `-<index>` (project without an
  /// identifier prefix) or an empty one is shown as `#<index>`.
  String get displayIdentifier {
    if (identifier.isEmpty || identifier == '-$index') return '#$index';
    return identifier;
  }

  bool get repeats =>
      repeatMode == RepeatMode.monthly || repeatAfter > Duration.zero;

  bool isOverdue(DateTime now) =>
      !done && dueDate != null && !dueDate!.isAfter(now);

  List<Task> get subtasks => relatedTasks[TaskRelationKind.subtask] ?? const [];

  List<Task> get parentTasks =>
      relatedTasks[TaskRelationKind.parentTask] ?? const [];

  static const _unset = Object();

  /// This task with the given fields replaced. A nullable field passed as
  /// null is cleared; one left out keeps its value.
  Task copyWith({
    String? title,
    int? projectId,
    String? description,
    bool? done,
    Object? doneAt = _unset,
    Object? dueDate = _unset,
    Object? startDate = _unset,
    Object? endDate = _unset,
    TaskPriority? priority,
    double? percentDone,
    String? hexColor,
    String? identifier,
    int? index,
    bool? isFavorite,
    double? position,
    List<Label>? labels,
    List<User>? assignees,
    List<TaskReminder>? reminders,
    Duration? repeatAfter,
    RepeatMode? repeatMode,
    Map<TaskRelationKind, List<Task>>? relatedTasks,
    int? bucketId,
    Object? createdBy = _unset,
    Object? created = _unset,
    Object? updated = _unset,
    int? commentCount,
    bool? isUnread,
  }) => Task(
    id: id,
    title: title ?? this.title,
    projectId: projectId ?? this.projectId,
    description: description ?? this.description,
    done: done ?? this.done,
    doneAt: _or(doneAt, this.doneAt),
    dueDate: _or(dueDate, this.dueDate),
    startDate: _or(startDate, this.startDate),
    endDate: _or(endDate, this.endDate),
    priority: priority ?? this.priority,
    percentDone: percentDone ?? this.percentDone,
    hexColor: hexColor ?? this.hexColor,
    identifier: identifier ?? this.identifier,
    index: index ?? this.index,
    isFavorite: isFavorite ?? this.isFavorite,
    position: position ?? this.position,
    labels: labels ?? this.labels,
    assignees: assignees ?? this.assignees,
    reminders: reminders ?? this.reminders,
    repeatAfter: repeatAfter ?? this.repeatAfter,
    repeatMode: repeatMode ?? this.repeatMode,
    relatedTasks: relatedTasks ?? this.relatedTasks,
    bucketId: bucketId ?? this.bucketId,
    createdBy: _or(createdBy, this.createdBy),
    created: _or(created, this.created),
    updated: _or(updated, this.updated),
    commentCount: commentCount ?? this.commentCount,
    isUnread: isUnread ?? this.isUnread,
  );

  static T? _or<T>(Object? given, T? current) =>
      identical(given, _unset) ? current : given as T?;

  @override
  bool operator ==(Object other) =>
      other is Task &&
      other.id == id &&
      other.title == title &&
      other.projectId == projectId &&
      other.description == description &&
      other.done == done &&
      other.doneAt == doneAt &&
      other.dueDate == dueDate &&
      other.startDate == startDate &&
      other.endDate == endDate &&
      other.priority == priority &&
      other.percentDone == percentDone &&
      other.hexColor == hexColor &&
      other.identifier == identifier &&
      other.index == index &&
      other.isFavorite == isFavorite &&
      other.position == position &&
      other.updated == updated &&
      other.commentCount == commentCount &&
      other.isUnread == isUnread;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    projectId,
    done,
    dueDate,
    priority,
    identifier,
    index,
    position,
    updated,
  );

  @override
  String toString() => 'Task($id, $displayIdentifier)';
}

/// `Task ==` and what it leaves out: the labels, assignees and reminders,
/// the repeat, the related tasks (compared the same way), the creator, the
/// creation time and the bucket. Neither a label renamed nor a change made
/// here touches [Task.updated].
bool deepTaskEquals(Task a, Task b) =>
    a == b &&
    a.repeatAfter == b.repeatAfter &&
    a.repeatMode == b.repeatMode &&
    a.bucketId == b.bucketId &&
    a.createdBy == b.createdBy &&
    a.created == b.created &&
    _sameItems(a.labels, b.labels) &&
    _sameItems(a.assignees, b.assignees) &&
    _sameItems(a.reminders, b.reminders) &&
    a.relatedTasks.length == b.relatedTasks.length &&
    a.relatedTasks.entries.every(
      (entry) => switch (b.relatedTasks[entry.key]) {
        final other? => deepTaskListEquals(entry.value, other),
        null => false,
      },
    );

/// [deepTaskEquals] for each task, in order.
bool deepTaskListEquals(List<Task> a, List<Task> b) =>
    _sameItems(a, b, deepTaskEquals);

bool _sameItems<T>(
  List<T> a,
  List<T> b, [
  bool Function(T a, T b) equals = _equal,
]) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!equals(a[i], b[i])) return false;
  }
  return true;
}

bool _equal(Object? a, Object? b) => a == b;
