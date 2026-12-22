@Tags(['contract'])
@Timeout(Duration(minutes: 6))
library;

import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

import 'helpers.dart';

// Three throwaway users: the owner shares projects with the member and the
// guest, the guest is in the owner's team, the member is not. No link
// share hash is ever printed: failures name shapes only.
const _pace = Duration(milliseconds: 500);
final _hashShape = RegExp(r'^[A-Za-z0-9]{40}$');

// Ten digits, so a password made with them is never under the 8 bytes
// that 2.9 asks for.
String _randomDigits() =>
    Random.secure().nextInt(1 << 32).toString().padLeft(10, '0');

Matcher _domainError(int status, int code) => isA<DomainError>()
    .having((f) => f.statusCode, 'status', status)
    .having((f) => f.code, 'code', code);

Matcher _notFound(int code) =>
    isA<NotFound>().having((f) => f.code, 'code', code);

Matcher _forbidden([int? code]) =>
    isA<Forbidden>().having((f) => f.code, 'code', code);

void main() {
  group('project sharing on local Docker servers', skip: contractSkip, () {
    for (final (:port, :version) in contractServers) {
      group('$version on :$port', () {
        late Dio dio;
        late ServerConnection connection;
        late TestUser owner;
        late TestUser member;
        late TestUser guest;
        late Map<int, RenewedJwt> sessions;
        late Dio ownerDio;
        late String runId;

        Future<T> paced<T>(Future<T> Function() write) async {
          final result = await despiteWriteRaces(write);
          await Future<void>.delayed(_pace);
          return result;
        }

        Future<int> createProject(String title, {int parent = 0}) async {
          final v1 = connection.apiBaseUri(ApiVersion.v1);
          final response = await paced(
            () => ownerDio.putUri<Map<String, Object?>>(
              v1.replace(path: '${v1.path}/projects'),
              data: {'title': title, 'parent_project_id': parent},
            ),
          );
          return response.data!['id']! as int;
        }

        Dio authenticated(TestUser user, ServerConnection over) =>
            createAuthenticatedDio(
              base: dio,
              connection: over,
              tokens: sessions[user.id]!,
            );

        setUpAll(() async {
          dio = contractDio();
          connection = await DioServerConnector(dio)
              .connect('http://localhost:$port');
          final users = [
            for (var i = 0; i < 3; i++)
              await registerAndLoginAgainLater(dio, connection),
          ];
          [owner, member, guest] = [
            for (final signedIn in users) signedIn.user,
          ];
          sessions = {
            for (final (:user, :loginAgain) in users)
              user.id: RenewedJwt(user.jwt, loginAgain),
          };
          ownerDio = authenticated(owner, connection);
          runId = Random.secure().nextInt(1 << 16).toRadixString(16);
        });

        tearDownAll(() => dio.close(force: true));

        for (final apiVersion in ApiVersion.values) {
          group(apiVersion.pathSegment, skip: skipWithout(apiVersion), () {
            late ProjectSharingPort sharing;
            late ProjectSharingPort memberSharing;
            late ProjectsPort memberProjects;
            late ProjectsPort guestProjects;
            late TeamsPort teams;
            late String suffix;

            setUpAll(() {
              suffix = '${apiVersion.pathSegment} $runId';
              final only = onlyVersion(connection, apiVersion);
              sharing = createProjectSharingPort(
                dio: authenticated(owner, only),
                connection: only,
              );
              memberSharing = createProjectSharingPort(
                dio: authenticated(member, only),
                connection: only,
              );
              memberProjects = createReadClient(
                dio: authenticated(member, only),
                connection: only,
              ).projects;
              guestProjects = createReadClient(
                dio: authenticated(guest, only),
                connection: only,
              ).projects;
              teams = createTeamsPort(
                dio: authenticated(owner, only),
                connection: only,
              );
            });

            // What the sync of the app sees: every page, archived included,
            // with the permissions.
            Future<Map<int, Permission?>> visible(ProjectsPort projects) async {
              final all = await projects.listAll(includeArchived: true);
              return {
                for (final project in all)
                  if (!project.isPseudo) project.id: project.maxPermission,
              };
            }

            test('acceptance: a share made read-only, raised to write and '
                'removed reaches the sharee with the next list', () async {
              final project = await createProject('Acceptance $suffix');
              final child = await createProject(
                'Acceptance child $suffix',
                parent: project,
              );

              await paced(
                () =>
                    sharing.addUser(project, member.username, Permission.read),
              );
              final shared = await visible(memberProjects);

              expect(shared[project], Permission.read);
              expect(shared[child], Permission.read);
              expect(
                (await memberProjects.read(project)).maxPermission,
                Permission.read,
              );

              await paced(
                () => sharing.setUserPermission(
                  project,
                  member.username,
                  Permission.write,
                ),
              );
              final raised = await visible(memberProjects);

              expect(raised[project], Permission.write);
              expect(raised[child], Permission.write);

              await paced(() => sharing.removeUser(project, member.username));
              final removed = await visible(memberProjects);

              expect(removed.keys, isNot(contains(project)));
              expect(removed.keys, isNot(contains(child)));
            });

            test('user shares: listed, refused twice and for unknown '
                'users, changed only by admins', () async {
              final project = await createProject('Users $suffix');

              await paced(
                () =>
                    sharing.addUser(project, member.username, Permission.read),
              );
              await paced(
                () =>
                    sharing.addUser(project, guest.username, Permission.write),
              );

              expect(await sharing.listUsers(project), [
                ProjectUserShare(
                  user: User(id: member.id, username: member.username),
                  permission: Permission.read,
                ),
                ProjectUserShare(
                  user: User(id: guest.id, username: guest.username),
                  permission: Permission.write,
                ),
              ]);
              await expectLater(
                sharing.addUser(project, member.username, Permission.read),
                throwsA(_domainError(409, 7002)),
              );
              await expectLater(
                sharing.addUser(project, owner.username, Permission.read),
                throwsA(_domainError(409, 7002)),
              );
              await expectLater(
                sharing.addUser(project, 'nobody-$runId', Permission.read),
                throwsA(_notFound(1005)),
              );
              await expectLater(
                memberSharing.setUserPermission(
                  project,
                  guest.username,
                  Permission.admin,
                ),
                throwsA(_forbidden()),
              );
              expect(
                (await memberSharing.listUsers(project)).map((s) => s.user.id),
                [member.id, guest.id],
              );

              await paced(() => sharing.removeUser(project, guest.username));
              await expectLater(
                sharing.removeUser(project, guest.username),
                throwsA(_forbidden(7003)),
              );
              await expectLater(
                sharing.removeUser(project, 'nobody-$runId'),
                throwsA(_notFound(1005)),
              );
            });

            test('team shares: the members get the permission, others see '
                'the team nameless', () async {
              final project = await createProject('Teams $suffix');
              final team = await paced(
                () => teams.create(NewTeam(name: 'Sharers $suffix')),
              );
              await paced(() => teams.addMember(team.id, guest.username));
              await paced(
                () =>
                    sharing.addUser(project, member.username, Permission.read),
              );

              await paced(
                () => sharing.addTeam(project, team.id, Permission.write),
              );

              expect(await sharing.listTeams(project), [
                ProjectTeamShare(
                  teamId: team.id,
                  teamName: 'Sharers $suffix',
                  memberCount: 2,
                  memberIds: {owner.id, guest.id},
                  permission: Permission.write,
                ),
              ]);
              expect(await memberSharing.listTeams(project), [
                // Before 2.6 a member sees the team's name too.
                if (connection.info.version!.isAtLeast(2, 6))
                  ProjectTeamShare(
                    teamId: team.id,
                    permission: Permission.write,
                  )
                else
                  ProjectTeamShare(
                    teamId: team.id,
                    teamName: 'Sharers $suffix',
                    memberCount: 2,
                    memberIds: {owner.id, guest.id},
                    permission: Permission.write,
                  ),
              ]);
              expect((await visible(guestProjects))[project], Permission.write);
              await expectLater(
                sharing.addTeam(project, team.id, Permission.read),
                throwsA(_domainError(409, 6004)),
              );
              await expectLater(
                sharing.addTeam(project, 99999999, Permission.read),
                throwsA(_notFound(6002)),
              );

              await paced(
                () => sharing.setTeamPermission(
                  project,
                  team.id,
                  Permission.admin,
                ),
              );
              expect((await visible(guestProjects))[project], Permission.admin);

              await paced(() => sharing.removeTeam(project, team.id));
              expect(
                (await visible(guestProjects)).keys,
                isNot(contains(project)),
              );
              await expectLater(
                sharing.removeTeam(project, team.id),
                throwsA(_forbidden(6007)),
              );
              await paced(() => teams.delete(team.id));
            });

            test('link shares: created with and without a password, listed '
                'for admins only, deleted', () async {
              final project = await createProject('Links $suffix');
              await paced(
                () =>
                    sharing.addUser(project, member.username, Permission.write),
              );

              final plain = await paced(
                () => sharing.createLinkShare(
                  project,
                  NewLinkShare(
                    permission: Permission.read,
                    name: 'Read $suffix',
                  ),
                ),
              );
              final guarded = await paced(
                () => sharing.createLinkShare(
                  project,
                  NewLinkShare(
                    permission: Permission.write,
                    password: 'pw-$runId-${_randomDigits()}',
                  ),
                ),
              );

              expect(_hashShape.hasMatch(plain.hash), isTrue);
              expect(plain.passwordProtected, isFalse);
              expect(plain.name, 'Read $suffix');
              expect(plain.sharedBy?.id, owner.id);
              expect(guarded.passwordProtected, isTrue);
              expect(guarded.permission, Permission.write);
              final listed = await sharing.listLinkShares(project);
              expect(listed.map((link) => link.id), [plain.id, guarded.id]);
              expect(listed.first.hash == plain.hash, isTrue);
              await expectLater(
                memberSharing.listLinkShares(project),
                throwsA(isA<Forbidden>()),
              );
              // Before 2.7 a member with write access creates them too.
              if (connection.info.version!.isAtLeast(2, 7)) {
                await expectLater(
                  memberSharing.createLinkShare(
                    project,
                    const NewLinkShare(permission: Permission.read),
                  ),
                  throwsA(_forbidden()),
                );
              }

              await paced(() => sharing.deleteLinkShare(project, plain.id));
              await expectLater(
                sharing.deleteLinkShare(project, plain.id),
                // Before 2.7 a second delete passes.
                connection.info.version!.isAtLeast(2, 7)
                    ? throwsA(_notFound(3006))
                    : completes,
              );
              expect(
                (await sharing.listLinkShares(project)).map((link) => link.id),
                [guarded.id],
              );
            });

            test('link share passwords of 8 and 72 UTF-8 bytes are taken; '
                'from 2.9 one byte fewer or more is refused for the password, '
                'before it a shorter one is taken and a longer one is a 500 '
                'that creates nothing', () async {
              final project = await createProject('Passwords $suffix');
              // Raw requests: the port refuses these passwords itself.
              final only = onlyVersion(connection, apiVersion);
              final api = only.apiBaseUri(apiVersion);
              final shares = api.replace(
                path: '${api.path}/projects/$project/shares',
              );
              final owned = authenticated(owner, only);
              Future<void> create(String password) => owned.requestUri<Object?>(
                shares,
                data: {'permission': 0, 'password': password},
                options: Options(
                  method: apiVersion == ApiVersion.v2 ? 'POST' : 'PUT',
                ),
              );
              // Not paced: despiteWriteRaces retries a 500 on 2.3's SQLite.
              Future<void> expectRefused(
                String password,
                Matcher failure,
              ) async {
                await expectLater(
                  patiently(() => create(password)),
                  throwsA(
                    isA<DioException>().having(
                      normalizeError,
                      'failure',
                      failure,
                    ),
                  ),
                );
                await Future<void>.delayed(_pace);
              }

              final refusedForPassword = isA<ValidationFailed>()
                  .having((f) => f.code, 'code', 2002)
                  .having((f) => f.fieldErrors.keys.toList(), 'fields', [
                    'password',
                  ]);
              final refuses = connection.info.version!.isAtLeast(2, 9);

              await paced(() => create('ääää'));
              await paced(() => create('ä' * 36));
              const sevenBytes = 'äääa';
              if (refuses) {
                await expectRefused(sevenBytes, refusedForPassword);
              } else {
                await paced(() => create(sevenBytes));
              }
              await expectRefused(
                '${'ä' * 36}a',
                refuses
                    ? refusedForPassword
                    : isA<ServerFailure>().having(
                        (f) => f.statusCode,
                        'status',
                        500,
                      ),
              );

              final listed = await sharing.listLinkShares(project);
              expect(listed, hasLength(refuses ? 2 : 3));
              expect(
                listed.map((link) => link.passwordProtected),
                everyElement(isTrue),
              );
            });

            // From 2.9 a move to another parent removes the assignments of
            // whoever loses access through it, without bumping the task's
            // `updated`; asked first (v2 only) it names their webhooks and
            // share links and changes nothing. Before 2.9 it removes
            // nothing.
            group('a change that costs the member access', () {
              late ProjectsWritePort projects;
              late ProjectsPort projectReads;
              late TasksWritePort tasks;
              late TasksPort taskReads;
              final cleansUp = contractServerVersion.isAtLeast(2, 9);
              final asks = cleansUp && apiVersion == ApiVersion.v2;

              setUpAll(() {
                final only = onlyVersion(connection, apiVersion);
                final writes = createWriteClient(
                  dio: authenticated(owner, only),
                  connection: only,
                );
                final reads = createReadClient(
                  dio: authenticated(owner, only),
                  connection: only,
                );
                projects = RetryingProjectsWrites(writes.projects);
                tasks = RetryingTasksWrites(writes.tasks);
                projectReads = reads.projects;
                taskReads = reads.tasks;
              });

              Future<Object?> raw(
                TestUser user,
                String method,
                String path, [
                Object? body,
              ]) async => (await paced(
                () => authenticated(user, connection).requestUri<Object?>(
                  newestApi(connection, path),
                  data: body,
                  options: Options(method: method),
                ),
              )).data;

              // On /api/v2 a page, on v1 (2.3) a bare list.
              Future<List<Map<String, Object?>>> webhooksOf(int project) async {
                final listed = await raw(
                  owner,
                  'GET',
                  '/projects/$project/webhooks',
                );
                final items = listed is Map<String, Object?>
                    ? listed['items']
                    : listed;
                return [
                  for (final item in (items as List<Object?>?) ?? const [])
                    item! as Map<String, Object?>,
                ];
              }

              /// The member's task in the child of a project shared with
              /// them as admin, or as [share] does it; with [memberData]
              /// also their share link and webhook in the child, for an
              /// event no test fires.
              Future<({int parent, int child, int elsewhere, int task})> seed(
                String name, {
                bool memberData = true,
                Future<void> Function(int project)? share,
              }) async {
                final parent = await createProject('$name $suffix');
                final child = await createProject(
                  '$name child $suffix',
                  parent: parent,
                );
                final elsewhere = await createProject('$name away $suffix');
                await (share?.call(parent) ??
                    paced(
                      () => sharing.addUser(
                        parent,
                        member.username,
                        Permission.admin,
                      ),
                    ));
                final task = await paced(
                  () => tasks.create(
                    NewTask(projectId: child, title: 'Assigned $suffix'),
                  ),
                );
                await paced(
                  () => tasks.update(
                    task.id,
                    TaskChanges(assignees: IdSetChange(added: {member.id})),
                  ),
                );
                if (memberData) {
                  await paced(
                    () => memberSharing.createLinkShare(
                      child,
                      const NewLinkShare(permission: Permission.read),
                    ),
                  );
                  await raw(
                    member,
                    contractServerHasV2 ? 'POST' : 'PUT',
                    '/projects/$child/webhooks',
                    {
                      'target_url': 'https://example.com/hook',
                      'events': ['task.comment.deleted'],
                    },
                  );
                }
                return (
                  parent: parent,
                  child: child,
                  elsewhere: elsewhere,
                  task: task.id,
                );
              }

              /// The task once the server's own bump after the assignment
              /// has landed: two reads agree, and the next second has begun,
              /// so a later bump would show.
              Future<Task> settled(int taskId) async {
                var last = await taskReads.read(taskId);
                while (true) {
                  await Future<void>.delayed(const Duration(milliseconds: 600));
                  final next = await taskReads.read(taskId);
                  if (next.updated == last.updated) break;
                  last = next;
                }
                await Future<void>.delayed(const Duration(milliseconds: 1100));
                return last;
              }

              Iterable<int> assigneeIds(Task task) =>
                  task.assignees.map((user) => user.id);

              int? ownerOf(Map<String, Object?> webhook) =>
                  ((webhook['owner'] ?? webhook['created_by'])
                          as Map<String, Object?>?)?['id']
                      as int?;

              test('asked first from 2.9 on v2, it names their webhook and '
                  'share link and changes nothing; the choice keeps the '
                  "webhook as the owner's and revokes the link; the "
                  "assignment goes and the task's updated stays", () async {
                final (:parent, :child, :elsewhere, :task) = await seed(
                  'Choice',
                );
                final before = await settled(task);
                expect(assigneeIds(before), [member.id]);

                if (asks) {
                  await expectLater(
                    projects.move(
                      child,
                      position: 1000,
                      parentProjectId: elsewhere,
                    ),
                    throwsA(
                      isA<AccessLossNeedsConfirmation>()
                          .having((f) => f.webhooks, 'webhooks', 1)
                          .having((f) => f.linkShares, 'linkShares', 1),
                    ),
                  );
                  expect(
                    (await projectReads.read(child)).parentProjectId,
                    parent,
                  );
                  expect(assigneeIds(await taskReads.read(task)), [member.id]);
                  expect(await webhooksOf(child), hasLength(1));
                  expect(await sharing.listLinkShares(child), hasLength(1));

                  await paced(
                    () => projects.move(
                      child,
                      position: 1000,
                      parentProjectId: elsewhere,
                      accessLoss: const AccessLossCleanup(
                        deleteWebhooks: false,
                        revokeLinkShares: true,
                      ),
                    ),
                  );
                } else {
                  await paced(
                    () => projects.move(
                      child,
                      position: 1000,
                      parentProjectId: elsewhere,
                    ),
                  );
                }

                expect(
                  (await projectReads.read(child)).parentProjectId,
                  elsewhere,
                );
                final after = await taskReads.read(task);
                expect(assigneeIds(after), cleansUp ? isEmpty : [member.id]);
                expect(after.updated, before.updated);
                final hooks = await webhooksOf(child);
                if (asks) {
                  expect(hooks.map(ownerOf), [owner.id]);
                  expect(await sharing.listLinkShares(child), isEmpty);
                } else if (cleansUp) {
                  // v1 cannot ask: the server's defaults apply.
                  expect(hooks, isEmpty);
                  expect(await sharing.listLinkShares(child), hasLength(1));
                } else {
                  expect(hooks.map(ownerOf), [member.id]);
                  expect(await sharing.listLinkShares(child), hasLength(1));
                }
              });

              test(
                'from 2.9 on v2 the defaults delete their webhook and keep '
                'their link',
                skip: asks ? null : 'asked only from 2.9 on v2',
                () async {
                  final (parent: _, :child, :elsewhere, :task) = await seed(
                    'Defaults',
                  );
                  await settled(task);

                  await paced(
                    () => projects.move(
                      child,
                      position: 1000,
                      parentProjectId: elsewhere,
                      accessLoss: const AccessLossCleanup(),
                    ),
                  );

                  expect(await webhooksOf(child), isEmpty);
                  expect(await sharing.listLinkShares(child), hasLength(1));
                  expect((await taskReads.read(task)).assignees, isEmpty);
                },
              );

              // Each removal takes the same choice, without being asked
              // first: v2 from 2.9 honours it, elsewhere the webhook goes
              // (from 2.7) and the share link stays.
              for (final (name, viaTeam, remove) in [
                (
                  'their share',
                  false,
                  (int parent, int team, AccessLossCleanup accessLoss) =>
                      sharing.removeUser(
                        parent,
                        member.username,
                        accessLoss: accessLoss,
                      ),
                ),
                (
                  "their team's share",
                  true,
                  (int parent, int team, AccessLossCleanup accessLoss) =>
                      sharing.removeTeam(parent, team, accessLoss: accessLoss),
                ),
                (
                  'them from their team',
                  true,
                  (int parent, int team, AccessLossCleanup accessLoss) =>
                      teams.removeMember(
                        team,
                        member.username,
                        accessLoss: accessLoss,
                      ),
                ),
                (
                  'their team',
                  true,
                  (int parent, int team, AccessLossCleanup accessLoss) =>
                      teams.delete(team, accessLoss: accessLoss),
                ),
              ]) {
                test('removing $name applies the choice about their webhook '
                    'and share link in the child', () async {
                  for (final accessLoss in const [
                    AccessLossCleanup(
                      deleteWebhooks: false,
                      revokeLinkShares: true,
                    ),
                    AccessLossCleanup(),
                  ]) {
                    var team = 0;
                    final seeded = await seed(
                      'Removal',
                      share: viaTeam
                          ? (project) async {
                              team = (await paced(
                                () => teams.create(
                                  NewTeam(name: 'Removal $suffix'),
                                ),
                              )).id;
                              await paced(
                                () => teams.addMember(team, member.username),
                              );
                              await paced(
                                () => sharing.addTeam(
                                  project,
                                  team,
                                  Permission.admin,
                                ),
                              );
                            }
                          : null,
                    );

                    await paced(() => remove(seeded.parent, team, accessLoss));

                    expect(
                      (await visible(memberProjects)).keys,
                      isNot(contains(seeded.child)),
                    );
                    final hooks = await webhooksOf(seeded.child);
                    final links = await sharing.listLinkShares(seeded.child);
                    if (asks) {
                      expect(
                        hooks.map(ownerOf),
                        accessLoss.deleteWebhooks ? isEmpty : [owner.id],
                      );
                      expect(
                        links,
                        hasLength(accessLoss.revokeLinkShares ? 0 : 1),
                      );
                    } else {
                      expect(
                        hooks,
                        hasLength(
                          contractServerVersion.isAtLeast(2, 7) ? 0 : 1,
                        ),
                      );
                      expect(links, hasLength(1));
                    }
                  }
                });
              }

              test('a move that costs only an assignment is never asked '
                  'about; from 2.9 it removes it', () async {
                final (parent: _, :child, :elsewhere, :task) = await seed(
                  'Unasked',
                  memberData: false,
                );
                final before = await settled(task);

                await paced(
                  () => projects.move(
                    child,
                    position: 1000,
                    parentProjectId: elsewhere,
                  ),
                );

                expect(
                  (await projectReads.read(child)).parentProjectId,
                  elsewhere,
                );
                final after = await taskReads.read(task);
                expect(assigneeIds(after), cleansUp ? isEmpty : [member.id]);
                expect(after.updated, before.updated);
              });

              test('an edit with a new parent asks alike and changes nothing; '
                  'with the choice the server applies all of it', () async {
                final (:parent, :child, :elsewhere, task: _) = await seed(
                  'Edit',
                );
                final before = await projectReads.read(child);
                final title = 'Edited $suffix';
                Matcher asksAboutOneOfEach() => throwsA(
                  isA<AccessLossNeedsConfirmation>()
                      .having((f) => f.webhooks, 'webhooks', 1)
                      .having((f) => f.linkShares, 'linkShares', 1),
                );
                // With a description the write reads the project first.
                Future<Project> editAll([AccessLossCleanup? accessLoss]) =>
                    projects.update(
                      child,
                      ProjectChanges(
                        title: title,
                        description: '<p>Edited</p>',
                        parentProjectId: elsewhere,
                      ),
                      rebaseDescription: (current) => '$current<p>Edited</p>',
                      accessLoss: accessLoss,
                    );

                if (asks) {
                  await expectLater(
                    projects.update(
                      child,
                      ProjectChanges(title: title, parentProjectId: elsewhere),
                    ),
                    asksAboutOneOfEach(),
                  );
                  await expectLater(editAll(), asksAboutOneOfEach());
                  final unchanged = await projectReads.read(child);
                  expect(unchanged.title, before.title);
                  expect(unchanged.description, before.description);
                  expect(unchanged.parentProjectId, parent);
                  expect(await webhooksOf(child), hasLength(1));
                }
                await paced(
                  () => editAll(asks ? const AccessLossCleanup() : null),
                );

                final edited = await projectReads.read(child);
                expect(edited.title, title);
                expect(edited.description, '<p>Edited</p>');
                expect(edited.parentProjectId, elsewhere);
                expect(
                  await webhooksOf(child),
                  cleansUp ? isEmpty : hasLength(1),
                );
                expect(await sharing.listLinkShares(child), hasLength(1));
              });

              test(
                'a server whose version the app cannot read is asked; '
                'before 2.9 its refusal of the question sends the move '
                'without it',
                skip: apiVersion == ApiVersion.v2
                    ? null
                    : 'v1 cannot carry the question',
                () async {
                  final unread = ServerInfo(
                    version: null,
                    rawVersion: 'unreadable',
                    maxItemsPerPage: connection.info.maxItemsPerPage,
                  );
                  final apiVersions = {ApiVersion.v1, ApiVersion.v2};
                  final over = ServerConnection(
                    rootUri: connection.rootUri,
                    apiVersions: apiVersions,
                    info: unread,
                    capabilities: ServerCapabilities.derive(
                      info: unread,
                      apiVersions: apiVersions,
                    ),
                  );
                  final unknown = RetryingProjectsWrites(
                    createWriteClient(
                      dio: authenticated(owner, over),
                      connection: over,
                    ).projects,
                  );
                  final (:parent, :child, :elsewhere, :task) = await seed(
                    'Unread',
                  );
                  await settled(task);

                  if (cleansUp) {
                    await expectLater(
                      unknown.move(
                        child,
                        position: 1000,
                        parentProjectId: elsewhere,
                      ),
                      throwsA(isA<AccessLossNeedsConfirmation>()),
                    );
                    expect(
                      (await projectReads.read(child)).parentProjectId,
                      parent,
                    );
                  } else {
                    await paced(
                      () => unknown.move(
                        child,
                        position: 1000,
                        parentProjectId: elsewhere,
                      ),
                    );
                    expect(
                      (await projectReads.read(child)).parentProjectId,
                      elsewhere,
                    );
                    expect(assigneeIds(await taskReads.read(task)), [
                      member.id,
                    ]);
                  }
                },
              );
            });
          });
        }
      });
    }
  });
}
