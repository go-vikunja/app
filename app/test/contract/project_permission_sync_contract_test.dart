@Tags(['contract'])
@Timeout(Duration(minutes: 10))
library;

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/repositories/local/local_project_repository.dart';
import 'package:vikunja_mobile/core/repositories/online/online_project_sharing_repository.dart';
import 'package:vikunja_mobile/core/sync/sync_engine_impl.dart';
import 'package:vikunja_mobile/features/projects/application/project_access.dart';
import 'package:vikunja_mobile/features/projects/application/project_management.dart';
import 'package:vikunja_mobile/features/projects/application/project_moves.dart';
import 'package:vikunja_mobile/features/projects/application/project_tree.dart';

import '../helpers/recording_sync_engine.dart';
import '../helpers/test_database.dart';
import 'helpers.dart';

/// The writes are paced, so the SQLite server keeps up with the files
/// running in parallel.
Future<void> _pace() => Future<void>.delayed(const Duration(milliseconds: 500));

// The acceptance of step 28: a share changed on the web reaches the other
// user's app with its next sync, and the gating follows the stored
// permission. Two users: the owner shares, the other syncs.
void main() {
  group(
    'project permissions in the sync against the local Docker server',
    skip: contractSkip,
    () {
      late Dio dio;
      late ServerConnection connection;
      late TestUser owner;
      late TestUser guest;

      setUpAll(() async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        addTearDown(
          () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
        );
        dio = contractDio();
        connection = await DioServerConnector(dio)
            .connect('http://localhost:$contractServerPort');
        owner = await registerAndLogin(dio, connection);
        guest = await registerAndLogin(dio, connection);
      });

      tearDownAll(() => dio.close(force: true));

      for (final apiVersion in contractApiVersions) {
        test("a share is read, raised and removed through the guest's "
            'syncs over ${apiVersion.pathSegment}', () async {
          final only = onlyApiVersion(connection, apiVersion);
          Dio authenticatedAs(TestUser user) => createAuthenticatedDio(
            base: dio,
            connection: only,
            tokens: StaticJwt(user.jwt),
          );
          final ownerDio = authenticatedAs(owner);
          final sharing = OnlineProjectSharingRepository(
            port: createProjectSharingPort(dio: ownerDio, connection: only),
            sync: RecordingSyncEngine(),
            currentUsername: () => owner.username,
          );
          final seeder = Seeder(dio, connection, owner);
          final name = apiVersion.pathSegment;
          final parentId = await seeder.create('/projects', {
            'title': 'Shared over $name',
          });
          await _pace();
          final childId = await seeder.create('/projects', {
            'title': 'Child over $name',
            'parent_project_id': parentId,
          });
          await _pace();
          final taskId = await seeder.create('/projects/$parentId/tasks', {
            'title': 'Look, do not touch',
          });
          await _pace();

          final guestDio = authenticatedAs(guest);
          final db = testDatabase();
          addTearDown(db.close);
          final engine = DefaultSyncEngine(
            db: db,
            client: createReadClient(dio: guestDio, connection: only),
            perPage: only.info.maxItemsPerPage,
            currentUser: AccountApi(guestDio, only).currentUserWithSettings,
          );
          addTearDown(engine.dispose);
          await engine.ensureInitialSync();
          final ownInbox = (await db.projectsDao.loadAll()).single;
          expect(ownInbox.maxPermission, Permission.admin);
          expect(ProjectAccess.of(ownInbox).canManageShares, isTrue);

          await sharing.shareWithUser(
            parentId,
            guest.username,
            Permission.read,
          );
          await _pace();
          await engine.refresh();

          Future<Project?> stored(int id) => db.projectsDao.loadProject(id);
          final shared = (await stored(parentId))!;
          expect(shared.maxPermission, Permission.read);
          final access = ProjectAccess.of(shared);
          expect(access.isReadOnly, isTrue);
          expect(access.canWrite, isFalse);
          expect(access.canAddTasks, isFalse);
          expect(access.canManageShares, isFalse);
          expect((await stored(childId))!.maxPermission, Permission.read);
          expect((await db.tasksDao.find(taskId))?.title, 'Look, do not touch');

          await sharing.setUserPermission(
            parentId,
            guest.username,
            Permission.write,
          );
          await _pace();
          await engine.refresh();

          final raised = (await stored(parentId))!;
          expect(raised.maxPermission, Permission.write);
          expect(ProjectAccess.of(raised).canAddTasks, isTrue);
          expect(ProjectAccess.of(raised).canDelete, isFalse);
          expect(
            (await stored(childId))!.maxPermission,
            Permission.write,
            reason: "the child's own updated did not move",
          );

          await sharing.removeUserShare(parentId, guest.username);
          await _pace();
          await engine.refresh();

          expect(await stored(parentId), isNull);
          expect(await stored(childId), isNull);
          expect(await db.tasksDao.find(taskId), isNull);
          expect((await db.projectsDao.loadAll()).map((p) => p.id), [
            ownInbox.id,
          ]);
        });

        test('a project moves under a shared one only with admin there, as '
            'the app plans it, over ${apiVersion.pathSegment}', () async {
          final only = onlyApiVersion(connection, apiVersion);
          Dio authenticatedAs(TestUser user) => createAuthenticatedDio(
            base: dio,
            connection: only,
            tokens: StaticJwt(user.jwt),
          );
          // Not the guest, whose projects the other test counts.
          final member = await registerAndLogin(dio, connection);
          final sharing = OnlineProjectSharingRepository(
            port: createProjectSharingPort(
              dio: authenticatedAs(owner),
              connection: only,
            ),
            sync: RecordingSyncEngine(),
            currentUsername: () => owner.username,
          );
          final name = apiVersion.pathSegment;
          final teamId = await Seeder(
            dio,
            connection,
            owner,
          ).create('/projects', {'title': 'Team over $name'});
          await _pace();
          await sharing.shareWithUser(
            teamId,
            member.username,
            Permission.write,
          );
          await _pace();
          final ownId = await Seeder(
            dio,
            connection,
            member,
          ).create('/projects', {'title': 'Own over $name'});
          await _pace();

          final memberDio = authenticatedAs(member);
          final reads = createReadClient(dio: memberDio, connection: only);
          final db = testDatabase();
          addTearDown(db.close);
          final engine = DefaultSyncEngine(
            db: db,
            client: reads,
            perPage: only.info.maxItemsPerPage,
            currentUser: AccountApi(memberDio, only).currentUserWithSettings,
          );
          addTearDown(engine.dispose);
          final projects = LocalProjectRepository(
            db,
            RecordingSyncEngine(),
            createWriteClient(dio: memberDio, connection: only),
            readProject: reads.projects.read,
            readTask: reads.tasks.read,
            sendQueue: () async => null,
          );
          addTearDown(projects.dispose);
          await engine.ensureInitialSync();

          Future<ProjectTreeMoves> movesNow() async {
            final all = await db.projectsDao.loadAll();
            return ProjectTreeMoves(buildProjectTree(all), all: all);
          }

          var moves = await movesNow();
          expect(moves.projectOf(teamId)?.maxPermission, Permission.write);
          expect(moves.projectOf(ownId)?.maxPermission, Permission.admin);
          expect(
            moves.plan(ownId, parentId: teamId, index: 0),
            ProjectMoveRefused(
              reason: ProjectMoveRefusal.parentAdminOnly,
              parentId: teamId,
            ),
          );
          expect(
            parentCandidates(
              await db.projectsDao.loadAll(),
              movedProjectId: ownId,
            ).map((row) => row.node.project.id),
            isNot(contains(teamId)),
          );
          await expectLater(
            projects.moveProject(
              ownId,
              position: 65536,
              parentProjectId: teamId,
            ),
            throwsA(isA<Forbidden>()),
            reason: 'write on the new parent is not enough',
          );
          await _pace();

          await sharing.setUserPermission(
            teamId,
            member.username,
            Permission.admin,
          );
          await _pace();
          await engine.refresh();

          moves = await movesNow();
          expect(moves.projectOf(teamId)?.maxPermission, Permission.admin);
          expect(
            parentCandidates(
              await db.projectsDao.loadAll(),
              movedProjectId: ownId,
            ).map((row) => row.node.project.id),
            contains(teamId),
          );
          final move = moves.plan(ownId, parentId: teamId, index: 0);
          expect(
            move,
            MoveProject(
              projectId: ownId,
              position: 65536,
              parentProjectId: teamId,
            ),
          );
          await projects.moveProject(
            ownId,
            position: (move as MoveProject).position,
            parentProjectId: teamId,
          );
          await _pace();
          expect((await reads.projects.read(ownId)).parentProjectId, teamId);
        });
      }
    },
  );
}
