import 'package:drift/drift.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/db/chunks.dart';
import 'package:vikunja_mobile/core/db/daos/tasks_dao.dart';
import 'package:vikunja_mobile/core/db/mappers/project_mappers.dart';
import 'package:vikunja_mobile/core/db/mappers/user_mappers.dart';
import 'package:vikunja_mobile/core/db/tables/projects.dart';
import 'package:vikunja_mobile/core/db/tables/users.dart';
import 'package:vikunja_mobile/core/db/watch_tables.dart';
import 'package:vikunja_mobile/core/sync/archived_projects.dart';

part 'projects_dao.g.dart';

@DriftAccessor(tables: [Projects, ProjectViews, Users])
final class ProjectsDao extends DatabaseAccessor<AppDatabase>
    with _$ProjectsDaoMixin {
  new(super.attachedDatabase);

  /// Ordered by position, then id; archived projects included.
  Stream<List<Project>> watchAll() =>
      watchTables({projects, projectViews, users}, loadAll);

  Future<List<Project>> loadAll() async {
    final query =
        select(projects)
            .join([leftOuterJoin(users, users.id.equalsExp(projects.ownerId))])
          ..orderBy([
            OrderingTerm.asc(projects.position),
            OrderingTerm.asc(projects.id),
          ]);
    final rows = await query.get();
    final views =
        await (select(projectViews)..orderBy([
              (v) => OrderingTerm.asc(v.position),
              (v) => OrderingTerm.asc(v.id),
            ]))
            .get();
    final viewsByProject = <int, List<ProjectViewRow>>{};
    for (final view in views) {
      viewsByProject.putIfAbsent(view.projectId, () => []).add(view);
    }
    return [
      for (final row in rows)
        projectFromRow(
          row.readTable(projects),
          views: viewsByProject[row.readTable(projects).id] ?? const [],
          owner: switch (row.readTableOrNull(users)) {
            final user? => userFromRow(user),
            null => null,
          },
        ),
    ];
  }

  /// Pseudo projects are skipped; their views are replaced wholesale, a
  /// view's downloads dropped when it turns into a board or stops being one
  /// (`KanbanDao.forgetKindChanges`).
  Future<void> upsertAll(Iterable<Project> all) {
    final real = all.where((project) => !project.isPseudo).toList();
    if (real.isEmpty) return Future.value();
    return transaction(() async {
      await attachedDatabase.kanbanDao.forgetKindChanges([
        for (final project in real) ...project.views,
      ]);
      await batch((b) {
        b
          ..insertAllOnConflictUpdate(users, [
            for (final project in real)
              if (project.owner case final owner?) userRow(owner),
          ])
          ..insertAllOnConflictUpdate(projects, [
            for (final project in real) projectRow(project).toCompanion(false),
          ]);
        for (final chunk in chunksOf([
          for (final project in real) project.id,
        ])) {
          b.deleteWhere(projectViews, (v) => v.projectId.isIn(chunk));
        }
        b.insertAllOnConflictUpdate(projectViews, [
          for (final project in real)
            for (final view in project.views)
              projectViewRow(view).toCompanion(false),
        ]);
      });
    });
  }

  Future<Project?> loadProject(int projectId) async {
    final row = await (select(
      projects,
    )..where((p) => p.id.equals(projectId))).getSingleOrNull();
    if (row == null) return null;
    final views =
        await (select(projectViews)
              ..where((v) => v.projectId.equals(projectId))
              ..orderBy([
                (v) => OrderingTerm.asc(v.position),
                (v) => OrderingTerm.asc(v.id),
              ]))
            .get();
    final owner = switch (row.ownerId) {
      final ownerId? => await (select(
        users,
      )..where((u) => u.id.equals(ownerId))).getSingleOrNull(),
      null => null,
    };
    return projectFromRow(
      row,
      views: views,
      owner: owner == null ? null : userFromRow(owner),
    );
  }

  /// [projectId] and every stored project below it.
  Future<Set<int>> subtreeOf(int projectId) async => {
    projectId,
    for (final project in projectsBelow(await loadTree(), projectId))
      project.id,
  };

  /// The ids of the stored projects [projectId] is below.
  Future<Set<int>> projectsAbove(int projectId) async {
    final parents = {
      for (final project in await loadTree())
        project.id: project.parentProjectId,
    };
    final above = <int>{};
    var id = parents[projectId] ?? 0;
    while (id != 0 && above.add(id)) {
      id = parents[id] ?? 0;
    }
    return above;
  }

  /// [listedSubprojectIds] among the stored projects.
  Future<Set<int>> listedSubprojectsOf(int projectId) async =>
      listedSubprojectIds(await loadTree(), projectId);

  /// Every stored project with only its id, parent and archived flag.
  Future<List<Project>> loadTree() async {
    final query = selectOnly(
      projects,
    )..addColumns([projects.id, projects.parentProjectId, projects.isArchived]);
    return [
      for (final row in await query.get())
        Project(
          id: row.read(projects.id)!,
          title: '',
          parentProjectId: row.read(projects.parentProjectId)!,
          isArchived: row.read(projects.isArchived)!,
        ),
    ];
  }

  /// Changes only the given fields of the stored project, as an edit
  /// answered by the server; an [identifier] renames the stored tasks of
  /// the project too (`TasksDao.renameIdentifiers`), as the server does
  /// without a trace a sync could see. The stored `updated` stays, so the
  /// next sync stores the whole project again.
  Future<void> updateProject(
    int projectId, {
    String? title,
    String? description,
    String? identifier,
    String? hexColor,
    int? parentProjectId,
    bool? isFavorite,
    double? position,
  }) => transaction(() async {
    await (update(projects)..where((p) => p.id.equals(projectId))).write(
      ProjectsCompanion(
        title: Value.absentIfNull(title),
        description: Value.absentIfNull(description),
        identifier: Value.absentIfNull(identifier),
        hexColor: Value.absentIfNull(hexColor),
        parentProjectId: Value.absentIfNull(parentProjectId),
        isFavorite: Value.absentIfNull(isFavorite),
        position: Value.absentIfNull(position),
      ),
    );
    if (identifier != null) {
      await attachedDatabase.tasksDao.renameIdentifiers(projectId, identifier);
    }
  });

  /// Archives or unarchives the stored project and every stored project
  /// below it, as the server does; returns their ids. The stored `updated`
  /// stays: the next sync then sees the change and, for an archive, pulls
  /// the tasks' changes through the projects, which `GET /tasks` no longer
  /// lists.
  Future<Set<int>> setArchived(int projectId, {required bool archived}) =>
      transaction(() async {
        final ids = await subtreeOf(projectId);
        await (update(projects)..where((p) => p.id.isIn(ids))).write(
          ProjectsCompanion(isArchived: Value(archived)),
        );
        return ids;
      });

  /// Removes only the projects confirmed deleted on the server, not their
  /// cached descendants: their views, boards and list snapshots. Task
  /// cleanup leaves unverified queued work alone. Returns the view ids.
  Future<Set<int>> purgeDeletedProjects(
    Set<int> ids, {
    Map<TaskMembership, Task?> checkedTasks = const {},
  }) => transaction(() async {
    final viewQuery = selectOnly(projectViews)
      ..addColumns([projectViews.id])
      ..where(projectViews.projectId.isIn(ids));
    final viewIds = {
      for (final row in await viewQuery.get()) row.read(projectViews.id)!,
    };
    await attachedDatabase.tasksDao.purgeInDeletedProjects(
      ids,
      checkedTasks: checkedTasks,
    );
    await purge(ids);
    await attachedDatabase.kanbanDao.removeGoneViews();
    return viewIds;
  });

  /// Adds or replaces the view as the server answered it, its downloads
  /// dropped when it turns into a board or stops being one.
  Future<void> putView(ProjectView view) => transaction(() async {
    await attachedDatabase.kanbanDao.forgetKindChanges([view]);
    await into(projectViews)
        .insertOnConflictUpdate(projectViewRow(view).toCompanion(false));
  });

  /// Removes the view with its board and list snapshot.
  Future<void> removeView(int viewId) => transaction(() async {
    await (delete(projectViews)..where((v) => v.id.equals(viewId))).go();
    await attachedDatabase.kanbanDao.removeGoneViews();
  });

  Future<ProjectView?> loadView(int viewId) async {
    final row = await (select(
      projectViews,
    )..where((v) => v.id.equals(viewId))).getSingleOrNull();
    return row == null ? null : projectViewFromRow(row);
  }

  /// Of the stored views among [viewIds], 0 for one without a done bucket.
  Future<Map<int, int>> doneBucketIds(Iterable<int> viewIds) async {
    final query = selectOnly(projectViews)
      ..addColumns([projectViews.id, projectViews.doneBucketId])
      ..where(projectViews.id.isIn(viewIds));
    return {
      for (final row in await query.get())
        row.read(projectViews.id)!: row.read(projectViews.doneBucketId)!,
    };
  }

  /// Changes only the given bucket ids of the view (0: none), as a done or
  /// default bucket change answered by the server; the next sync stores
  /// the whole view again.
  Future<void> setViewBuckets(
    int viewId, {
    int? doneBucketId,
    int? defaultBucketId,
  }) async {
    if (doneBucketId == null && defaultBucketId == null) return;
    await (update(projectViews)..where((v) => v.id.equals(viewId))).write(
      ProjectViewsCompanion(
        doneBucketId: Value.absentIfNull(doneBucketId),
        defaultBucketId: Value.absentIfNull(defaultBucketId),
      ),
    );
  }

  /// Stores the user's subscription that covers the stored project, as a
  /// read of the project or a follow toggle answered; only a project's
  /// subscription can cover one, so anything else counts as none. The
  /// stored projects below it that were covered through it, by it or by a
  /// project above it, get the same, as the server resolves them through
  /// it; one that a nearer project covers keeps that, and one that none
  /// covers is left to the next project list, since an opt-out on the way
  /// cannot be told apart. Writes only on a change, so that the scheduler
  /// does not plan again for nothing; a project not stored here is not
  /// added.
  Future<void> storeSubscription(int projectId, Subscription? subscription) =>
      transaction(() async {
        final via = subscription?.entity == SubscriptionEntity.project
            ? subscription!.entityId
            : null;
        final below = (await subtreeOf(projectId))..remove(projectId);
        await (update(projects)..where(
              (p) =>
                  (p.id.equals(projectId) |
                      (p.id.isIn(below) &
                          p.subscribedVia.isNotNull() &
                          p.subscribedVia.isNotIn(below))) &
                  p.subscribedVia.isNotExp(Variable(via)),
            ))
            .write(ProjectsCompanion(subscribedVia: Value(via)));
      });

  /// Changes only the project's position and parent, as a move answered by
  /// the server; the next sync stores the whole project again.
  Future<void> moveProject(
    int projectId, {
    required double position,
    required int parentProjectId,
  }) => (update(projects)..where((p) => p.id.equals(projectId))).write(
    ProjectsCompanion(
      position: Value(position),
      parentProjectId: Value(parentProjectId),
    ),
  );

  Future<Set<int>> storedIds() async => {
    for (final row in await (selectOnly(
      projects,
    )..addColumns([projects.id])).get())
      row.read(projects.id)!,
  };

  Future<Set<int>> storedViewIds() async => {
    for (final row in await (selectOnly(
      projectViews,
    )..addColumns([projectViews.id])).get())
      row.read(projectViews.id)!,
  };

  /// Views go with their project through the foreign key.
  Future<int> purgeNotIn(Iterable<int> ids) => transaction(
    () async => await purge((await storedIds()).difference(ids.toSet())),
  );

  Future<int> purge(Iterable<int> ids) => transaction(() async {
    var purged = 0;
    for (final chunk in chunksOf(ids.toList())) {
      purged += await (delete(projects)..where((p) => p.id.isIn(chunk))).go();
    }
    return purged;
  });
}
