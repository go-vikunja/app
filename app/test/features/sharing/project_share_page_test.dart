import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';
import 'package:vikunja_mobile/features/common/presentation/dialog_checkbox_row.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/sharing/presentation/link_share_form_sheet.dart';
import 'package:vikunja_mobile/features/sharing/presentation/link_share_sheet.dart';
import 'package:vikunja_mobile/features/sharing/presentation/project_share_page.dart';
import 'package:vikunja_mobile/features/sharing/presentation/qr_code_view.dart';
import 'package:vikunja_mobile/features/sync/presentation/offline_notice.dart';

import '../../helpers/network_failures.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import '../../helpers/team_sharing_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 26, 12);
  const me = User(id: 7, username: 'alice', name: 'Alice');
  const owner = User(id: 2, username: 'olga', name: 'Olga Owner');
  const ben = User(id: 3, username: 'ben', name: 'Ben Brown');
  const kim = User(id: 4, username: 'kim', name: 'Kim Kowalski');
  late SyncFakes data;

  Project project({Permission? permission = Permission.admin}) => Project(
    id: 1,
    title: 'Work',
    owner: owner,
    views: [
      sampleListView(id: 10, projectId: 1),
      sampleKanbanView(id: 13, projectId: 1),
    ],
    maxPermission: permission,
  );

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [project()];
    data.sharing
      ..people = [ben, kim, owner, me]
      ..ownerUsername = owner.username
      ..teamNames = {
        30: (name: 'Design', memberCount: 4),
        31: (name: 'Support', memberCount: 2),
      }
      ..projects[1] = FakeProjectShares(
        users: [
          const ProjectUserShare(user: me, permission: Permission.admin),
          const ProjectUserShare(user: ben, permission: Permission.read),
        ],
        teams: [
          const ProjectTeamShare(
            teamId: 30,
            teamName: 'Design',
            memberCount: 4,
            permission: Permission.write,
          ),
          const ProjectTeamShare(teamId: 99, permission: Permission.read),
        ],
        links: [
          LinkShare(
            id: 5,
            hash: fakeLinkShareHash(5),
            permission: Permission.read,
            name: 'Family',
            passwordProtected: true,
            sharedBy: owner,
          ),
        ],
      );
    data.users.everyone = [me, owner, ben, kim];
    data.teams.teams = [
      Team(
        id: 30,
        name: 'Design',
        members: const [TeamMember(user: me)],
      ),
      Team(
        id: 31,
        name: 'Support',
        members: const [
          TeamMember(user: me),
          TeamMember(user: kim),
        ],
      ),
    ];
  });

  Future<void> pumpSharePage(
    WidgetTester tester, {
    ServerConnection? connection,
  }) async {
    usePhoneSurface(tester);
    await pumpSignedInApp(tester, sync: data, now: now, connection: connection);
    final router = containerOf(tester).read(appRouterProvider)
      ..go(AppRoutes.project(1));
    await tester.pumpAndSettle();
    unawaited(router.push(AppRoutes.projectShare(1)));
    await tester.pumpAndSettle();
  }

  Finder sheetText(String text) =>
      find.descendant(of: find.byType(BottomSheet), matching: find.text(text));

  Finder sheetIcon(IconData icon) => find.descendant(
    of: find.byType(BottomSheet),
    matching: find.byIcon(icon),
  );

  Finder dialogText(String text) =>
      find.descendant(of: find.byType(Dialog), matching: find.text(text));

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ProjectSharePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  group('an admin', () {
    testWidgets('the page starts right below the app bar under a status bar', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 600);
      addTearDown(tester.view.resetPadding);
      await pumpSharePage(tester);

      final appBarBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
      final firstCard = tester.getTopLeft(find.byType(SectionCard).first).dy;
      expect(firstCard - appBarBottom, lessThan(80));
    });

    testWidgets('sees people, teams and links with what each may do', (
      tester,
    ) async {
      await pumpSharePage(tester);

      expect(find.text(en.sharePageTitle('Work')), findsOneWidget);
      expect(find.text(en.shareUserIsYou('Alice')), findsOneWidget);
      expect(find.text('Ben Brown'), findsOneWidget);
      expect(
        find.widgetWithText(ListTile, en.sharePermissionRead),
        findsWidgets,
      );
      expect(find.text('Design'), findsOneWidget);
      expect(
        find.text('${en.sharePermissionWrite} · ${en.shareTeamMemberCount(4)}'),
        findsOneWidget,
      );
      expect(find.text(en.shareHiddenTeam), findsOneWidget);
      expect(find.text(en.shareReadOnlyNote), findsNothing);
      await scrollTo(tester, find.text(en.linkShareCreate));
      expect(find.text('Family'), findsOneWidget);
      expect(
        find.text(
          '${en.sharePermissionRead} · ${en.linkSharePasswordProtected}',
        ),
        findsOneWidget,
      );
      expect(find.text(en.linkShareCreatedBy('Olga Owner')), findsOneWidget);
      expect(find.text(en.linkShareView('List')), findsOneWidget);
      // The hash only ever shows inside the link's URL.
      expect(find.textContaining(fakeLinkShareHash(5)), findsNothing);
    });

    testWidgets('adds a person found by username with the chosen '
        'permission, never offering who has access', (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text(en.shareAddPerson));
      await tester.pumpAndSettle();
      expect(sheetText(en.sharePeopleSearchHint), findsOneWidget);

      for (final query in ['alice', 'olga', 'ben']) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(sheetText(en.sharePeopleNoResults), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField), 'KIM');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(sheetText('Kim Kowalski'));
      await tester.pumpAndSettle();

      expect(sheetText(en.sharePermissionFor('Kim Kowalski')), findsOneWidget);
      await tester.tap(sheetText(en.sharePermissionWrite));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('shareWithUser 1 kim write'));
      expect(find.text(en.shareAdded('Kim Kowalski')), findsOneWidget);
      expect(find.text('Kim Kowalski'), findsOneWidget);
    });

    testWidgets("changes a person's permission from the row", (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text('Ben Brown'));
      await tester.pumpAndSettle();
      expect(sheetText(en.shareAccessFor('Ben Brown')), findsOneWidget);
      await tester.tap(sheetText(en.sharePermissionAdmin));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('setUserPermission 1 ben admin'));
      expect(find.text(en.sharePermissionChanged('Ben Brown')), findsOneWidget);
    });

    testWidgets('removes a person after a confirmation that lists what the '
        'server cleans up', (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text('Ben Brown'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(dialogText(en.shareRemoveTitle('Ben Brown')), findsOneWidget);
      final body = tester
          .widget<Text>(
            find.descendant(
              of: find.byType(Dialog),
              matching: find.textContaining(
                en.shareRemovePersonBody('Ben Brown'),
              ),
            ),
          )
          .data!;
      expect(body, contains('• ${en.shareCleanupOthersAssignments}'));
      expect(body, contains('• ${en.shareCleanupOthersWebhooks}'));
      await tester.tap(dialogText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('removeUserShare 1 ben'));
      expect(find.text('Ben Brown'), findsNothing);
      expect(find.byType(DialogCheckboxRow), findsNothing);
    });

    testWidgets('from 2.9 removing a person lets the admin keep their '
        'webhooks and delete their share links', (tester) async {
      await pumpSharePage(tester, connection: fullServer291());

      Future<void> askToRemove() async {
        await tester.tap(find.text('Ben Brown'));
        await tester.pumpAndSettle();
        await tester.tap(sheetText(en.shareRemove));
        await tester.pumpAndSettle();
      }

      await askToRemove();
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.textContaining(en.shareCleanupOthersWebhooks),
        ),
        findsNothing,
      );
      expect(
        [
          for (final row in tester.widgetList<DialogCheckboxRow>(
            find.byType(DialogCheckboxRow),
          ))
            (row.label, row.detail, row.value),
        ],
        [
          (en.accessLossDeleteWebhooks, en.accessLossKeptWebhooks, true),
          (en.accessLossRevokeLinks, en.accessLossKeptLinks, false),
        ],
      );
      await tester.tap(dialogText(en.accessLossDeleteWebhooks));
      await tester.tap(dialogText(en.cancel));
      await tester.pumpAndSettle();
      expect(data.sharing.accessLossChoices, isEmpty);
      expect(find.text('Ben Brown'), findsOneWidget);

      await askToRemove();
      await tester.tap(dialogText(en.accessLossDeleteWebhooks));
      await tester.ensureVisible(dialogText(en.accessLossRevokeLinks));
      await tester.pumpAndSettle();
      await tester.tap(dialogText(en.accessLossRevokeLinks));
      await tester.pump();
      await tester.tap(dialogText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('removeUserShare 1 ben'));
      expect(data.sharing.accessLossChoices, [
        const AccessLossCleanup(deleteWebhooks: false, revokeLinkShares: true),
      ]);
    });

    testWidgets("from 2.9 removing the user's own share offers their share "
        'links only: the server deletes their webhooks anyway', (tester) async {
      await pumpSharePage(tester, connection: fullServer291());

      await tester.tap(find.text(en.shareUserIsYou('Alice')));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.textContaining(en.shareCleanupSelfWebhooks),
        ),
        findsOneWidget,
      );
      expect(find.byType(DialogCheckboxRow), findsOneWidget);
      await tester.tap(dialogText(en.accessLossRevokeOwnLinks));
      await tester.pump();
      await tester.tap(dialogText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('removeUserShare 1 alice'));
      expect(data.sharing.accessLossChoices, [
        const AccessLossCleanup(revokeLinkShares: true),
      ]);
    });

    testWidgets("removing the user's own share speaks to them", (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text(en.shareUserIsYou('Alice')));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.textContaining(en.shareCleanupSelfAssignments),
        ),
        findsOneWidget,
      );
    });

    testWidgets("from 2.9 the question about a team the user isn't in says "
        'nothing of their own webhooks', (tester) async {
      await pumpSharePage(tester, connection: fullServer291());

      await tester.tap(find.text('Design'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.shareRemove));
      await tester.pumpAndSettle();

      expect(dialogText(en.accessLossKeptWebhooks), findsOneWidget);
    });

    testWidgets('lowering their own share asks first, saying what they may '
        'lose', (tester) async {
      await pumpSharePage(tester);

      Future<void> chooseWrite() async {
        await tester.tap(find.text(en.shareUserIsYou('Alice')));
        await tester.pumpAndSettle();
        await tester.tap(sheetText(en.sharePermissionWrite));
        await tester.pumpAndSettle();
      }

      await chooseWrite();
      expect(dialogText(en.shareLowerOwnAccessTitle), findsOneWidget);
      expect(dialogText(en.shareLowerOwnAccessAdminBody), findsOneWidget);
      await tester.tap(dialogText(en.cancel));
      await tester.pumpAndSettle();
      expect(
        data.sharing.calls,
        isNot(contains('setUserPermission 1 alice write')),
      );

      await chooseWrite();
      await tester.tap(dialogText(en.shareLowerOwnAccessConfirm));
      await tester.pumpAndSettle();
      expect(data.sharing.calls, contains('setUserPermission 1 alice write'));
    });

    testWidgets('removing their own share ends on having no access, not on a '
        'deleted project', (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text(en.shareUserIsYou('Alice')));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.shareRemove));
      await tester.pumpAndSettle();
      await tester.tap(dialogText(en.shareRemove));
      await tester.pumpAndSettle();
      expect(data.sharing.calls, contains('removeUserShare 1 alice'));
      expect(find.text(en.shareRemovedSelf), findsOneWidget);

      // The sync the removal starts takes the project away.
      data.projects.all = [];
      await tester.pumpAndSettle();

      expect(find.text(en.shareNoAccessTitle), findsOneWidget);
      expect(find.text(en.projectGoneTitle), findsNothing);
    });

    group('a team they are in', () {
      void shareWithMyTeam(Permission permission) =>
          data.sharing.projects[1]!.teams = [
            ProjectTeamShare(
              teamId: 30,
              teamName: 'Design',
              memberCount: 2,
              memberIds: {me.id, ben.id},
              permission: permission,
            ),
          ];

      Future<void> choose(WidgetTester tester, String option) async {
        await tester.tap(find.text('Design'));
        await tester.pumpAndSettle();
        await tester.tap(sheetText(option));
        await tester.pumpAndSettle();
      }

      testWidgets('lowering its share asks first, as for their own share', (
        tester,
      ) async {
        shareWithMyTeam(Permission.admin);
        await pumpSharePage(tester);

        await choose(tester, en.sharePermissionRead);
        expect(dialogText(en.shareLowerOwnAccessTitle), findsOneWidget);
        expect(dialogText(en.shareLowerOwnAccessAdminBody), findsOneWidget);
        await tester.tap(dialogText(en.cancel));
        await tester.pumpAndSettle();
        expect(
          data.sharing.calls,
          isNot(contains('setTeamPermission 1 30 read')),
        );

        await choose(tester, en.sharePermissionRead);
        await tester.tap(dialogText(en.shareLowerOwnAccessConfirm));
        await tester.pumpAndSettle();
        expect(data.sharing.calls, contains('setTeamPermission 1 30 read'));
      });

      testWidgets('removing its share says they lose access too and ends on '
          'having no access, not on a deleted project', (tester) async {
        shareWithMyTeam(Permission.admin);
        await pumpSharePage(tester);

        await choose(tester, en.shareRemove);
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.textContaining(en.shareRemoveOwnTeamBody('Design')),
          ),
          findsOneWidget,
        );
        await tester.tap(dialogText(en.shareRemove));
        await tester.pumpAndSettle();
        expect(data.sharing.calls, contains('removeTeamShare 1 30'));

        data.projects.all = [];
        await tester.pumpAndSettle();

        expect(find.text(en.shareNoAccessTitle), findsOneWidget);
        expect(find.text(en.projectGoneTitle), findsNothing);
      });

      testWidgets('from 2.9 its question says their own webhooks go anyway', (
        tester,
      ) async {
        shareWithMyTeam(Permission.admin);
        await pumpSharePage(tester, connection: fullServer291());

        await choose(tester, en.shareRemove);
        expect(
          dialogText(
            '${en.accessLossKeptWebhooks}\n${en.accessLossOwnWebhooks}',
          ),
          findsOneWidget,
        );
        await tester.tap(dialogText(en.accessLossDeleteWebhooks));
        await tester.pump();
        await tester.tap(dialogText(en.shareRemove));
        await tester.pumpAndSettle();

        expect(data.sharing.calls, contains('removeTeamShare 1 30'));
        expect(data.sharing.accessLossChoices, [
          const AccessLossCleanup(deleteWebhooks: false),
        ]);
      });

      testWidgets('a removal that failed is no loss of access', (tester) async {
        shareWithMyTeam(Permission.admin);
        data.sharing.failures['removeTeamShare'] = const ServerFailure(502);
        await pumpSharePage(tester);

        await choose(tester, en.shareRemove);
        await tester.tap(dialogText(en.shareRemove));
        await tester.pumpAndSettle();
        data.projects.all = [];
        await tester.pumpAndSettle();

        expect(find.text(en.shareNoAccessTitle), findsNothing);
        expect(find.text(en.projectGoneTitle), findsOneWidget);
      });

      testWidgets('as the project owner, its share changes without a '
          'question', (tester) async {
        data.projects.all = [project().copyWith(owner: me)];
        shareWithMyTeam(Permission.admin);
        await pumpSharePage(tester);

        await choose(tester, en.sharePermissionRead);

        expect(find.byType(Dialog), findsNothing);
        expect(data.sharing.calls, contains('setTeamPermission 1 30 read'));
      });
    });

    testWidgets('lowering a team they are not in asks nothing', (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text('Design'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionRead));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(data.sharing.calls, contains('setTeamPermission 1 30 read'));
    });

    testWidgets('a team synced from a sign-in provider shows its initials '
        'without the provider, in the list and when adding', (tester) async {
      data.sharing.projects[1]!.teams = [
        ...data.sharing.projects[1]!.teams,
        const ProjectTeamShare(
          teamId: 32,
          teamName: 'Ops (Keycloak)',
          memberCount: 3,
          permission: Permission.read,
        ),
      ];
      data.teams.teams = [
        ...data.teams.teams,
        Team(
          id: 33,
          name: 'Developers (Keycloak)',
          isExternal: true,
          members: const [TeamMember(user: me)],
        ),
      ];
      await pumpSharePage(tester);

      Finder initials(String row) => find.descendant(
        of: find.widgetWithText(ListTile, row),
        matching: find.byType(CircleAvatar),
      );
      expect(
        find.descendant(
          of: initials('Ops (Keycloak)'),
          matching: find.text('O'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(en.shareAddTeam));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: initials('Developers (Keycloak)'),
          matching: find.text('D'),
        ),
        findsOneWidget,
      );
      expect(find.text('D('), findsNothing);
    });

    testWidgets("each link's share button and row say which link they are "
        'for', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSharePage(tester);
      await scrollTo(tester, find.text(en.linkShareCreate));

      expect(find.byTooltip(en.linkShareShareNamed('Family')), findsOneWidget);
      expect(find.byTooltip(en.linkShareShare), findsNothing);
      expect(
        tester.getSemantics(find.text('Family')),
        isSemantics(onTapHint: en.linkShareRowHint),
      );
      expect(
        tester.getSemantics(find.text('Ben Brown')),
        isSemantics(onTapHint: en.shareChangeAccessHint),
      );
      semantics.dispose();
    });

    testWidgets('the app bar reads the shares again', (tester) async {
      await pumpSharePage(tester);
      final before = data.sharing.calls
          .where((call) => call == 'userShares 1')
          .length;

      await tester.tap(find.byTooltip(en.refresh));
      await tester.pumpAndSettle();

      expect(
        data.sharing.calls.where((call) => call == 'userShares 1'),
        hasLength(before + 1),
      );
    });

    testWidgets('changes a team the server hides by its id', (tester) async {
      await pumpSharePage(tester);

      await tester.tap(find.text(en.shareHiddenTeam));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionWrite));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('setTeamPermission 1 99 write'));
    });

    testWidgets('adds one of their teams that has no access yet', (
      tester,
    ) async {
      await pumpSharePage(tester);

      await tester.tap(find.text(en.shareAddTeam));
      await tester.pumpAndSettle();
      expect(sheetText('Design'), findsNothing);
      await tester.tap(sheetText('Support'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionRead));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('shareWithTeam 1 31 read'));
      expect(find.text('Support'), findsOneWidget);
    });

    testWidgets('of two retries in the team list, the later one wins', (
      tester,
    ) async {
      await pumpSharePage(tester);
      data.teams.failures['list'] = const ServerFailure(502);
      await tester.tap(find.text(en.shareAddTeam));
      await tester.pumpAndSettle();
      expect(sheetText(en.retry), findsOneWidget);
      data.teams.failures.remove('list');
      final held = Completer<void>();
      var holding = true;
      data.teams.beforeCall = (call) async {
        if (call == 'list public' && holding) {
          holding = false;
          await held.future;
        }
      };
      final before = data.teams.teams;

      await tester.tap(sheetText(en.retry));
      await tester.pump();
      data.teams.teams = [
        ...before,
        Team(
          id: 32,
          name: 'Ops',
          members: const [TeamMember(user: me)],
        ),
      ];
      await tester.tap(sheetText(en.retry));
      // Not pumpAndSettle: while a read is held the sheet may show a spinner.
      await tester.pump();
      await tester.pump();
      expect(sheetText('Ops'), findsOneWidget);

      // The held read answers as the server did before the new team.
      data.teams.teams = before;
      held.complete();
      await tester.pumpAndSettle();

      expect(sheetText('Ops'), findsOneWidget);
      expect(sheetText('Support'), findsOneWidget);
      expect(data.teams.calls, ['list public', 'list public', 'list public']);
    });

    testWidgets('creates a link with a password, then shares, copies and '
        'shows it as a QR code; the hash is never logged', (tester) async {
      final records = <String>[];
      final subscription = Logger.root.onRecord.listen(
        (record) => records.add('${record.message} ${record.error}'),
      );
      addTearDown(subscription.cancel);
      await pumpSharePage(tester);

      await scrollTo(tester, find.text(en.linkShareCreate));
      await tester.tap(find.text(en.linkShareCreate));
      await tester.pumpAndSettle();
      expect(find.byType(LinkShareFormSheet), findsOneWidget);
      await tester.tap(sheetText(en.linkShareFormPermission));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionWrite).last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, en.linkShareFormName),
        'Guests',
      );
      await tester.enterText(
        find.widgetWithText(TextField, en.linkShareFormPassword),
        'secret-pass',
      );
      await tester.tap(sheetText(en.linkShareFormSubmit));
      await tester.pumpAndSettle();

      expect(data.sharing.createdLinks.single.permission, Permission.write);
      expect(data.sharing.createdLinks.single.name, 'Guests');
      expect(data.sharing.createdLinks.single.password, 'secret-pass');
      expect(find.byType(LinkShareSheet), findsOneWidget);
      expect(sheetText(en.linkShareCreated), findsOneWidget);
      final hash = fakeLinkShareHash(6);
      final url = 'https://tasks.example.org/vikunja/share/$hash/auth?view=10';

      await tester.tap(sheetText(en.linkShareCopy));
      await tester.pumpAndSettle();
      expect(data.clipboard.copied, [url]);

      await tester.tap(sheetText(en.linkShareShare));
      await tester.pumpAndSettle();
      expect(data.linkShares.shared.single.url.toString(), url);
      expect(
        data.linkShares.shared.single.subject,
        en.linkShareSubject('Work'),
      );

      await tester.tap(sheetText(en.linkShareQr));
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsOneWidget);
      expect(find.bySemanticsLabel(en.linkShareQrSemantics), findsOneWidget);
      expect(find.text(url), findsOneWidget);

      expect(records.where((record) => record.contains(hash)), isEmpty);
      expect(
        records.where((record) => record.contains('secret-pass')),
        isEmpty,
      );
    });

    testWidgets('picks the view a link opens for the row and the sheet', (
      tester,
    ) async {
      await pumpSharePage(tester);

      await scrollTo(tester, find.text('Family'));
      await tester.tap(find.text('Family'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.linkShareViewTitle));
      await tester.pumpAndSettle();
      await tester.tap(sheetText('Kanban').last);
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.linkShareCopy));
      await tester.pumpAndSettle();

      expect(
        data.clipboard.copied.single,
        'https://tasks.example.org/vikunja/share/${fakeLinkShareHash(5)}/auth'
        '?view=13',
      );
      await tester.tap(sheetText(en.pickerDone));
      await tester.pumpAndSettle();
      expect(find.text(en.linkShareView('Kanban')), findsOneWidget);
    });

    testWidgets('deletes a link after saying who loses access', (tester) async {
      await pumpSharePage(tester);

      await scrollTo(tester, find.text('Family'));
      await tester.tap(find.text('Family'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.linkShareDelete));
      await tester.pumpAndSettle();
      expect(dialogText(en.linkShareDeleteTitle('Family')), findsOneWidget);
      expect(dialogText(en.linkShareDeleteBody), findsOneWidget);
      await tester.tap(dialogText(en.linkShareDelete));
      await tester.pumpAndSettle();

      expect(data.sharing.calls, contains('deleteLinkShare 1 5'));
      expect(find.text('Family'), findsNothing);
      expect(find.text(en.linkShareDeleted), findsOneWidget);
    });

    testWidgets('says that link sharing is off when the server has no link '
        'routes', (tester) async {
      data.sharing.linkSharingEnabled = false;
      await pumpSharePage(tester);

      await scrollTo(tester, find.text(en.shareFailureLinkSharingOff));
      expect(find.text(en.linkShareCreate), findsNothing);
    });

    testWidgets('says why a change was refused', (tester) async {
      await pumpSharePage(tester);
      data.sharing.failures['setUserPermission'] = const Forbidden();

      await tester.tap(find.text('Ben Brown'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionWrite));
      await tester.pumpAndSettle();

      expect(find.text(en.shareFailureForbidden), findsOneWidget);
    });

    testWidgets('a change whose answer did not come in time reads the list '
        'again, which shows whether it was made', (tester) async {
      await pumpSharePage(tester);
      // The server made the change; its answer was lost.
      data.sharing
        ..beforeCall = (call) async {
          if (call.startsWith('setUserPermission')) {
            data.sharing.sharesOf(1).users = [
              const ProjectUserShare(user: me, permission: Permission.admin),
              const ProjectUserShare(user: ben, permission: Permission.write),
            ];
          }
        }
        ..failures['setUserPermission'] = const NetworkFailure(
          NetworkProblem.timeout,
        );
      final reads = data.sharing.calls.where((c) => c == 'userShares 1').length;

      await tester.tap(find.text('Ben Brown'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionWrite));
      await tester.pumpAndSettle();

      expect(find.text(en.shareFailureUnconfirmed), findsOneWidget);
      expect(
        data.sharing.calls.where((c) => c == 'userShares 1').length,
        reads + 1,
      );
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Ben Brown'),
            matching: find.byType(ListTile),
          ),
          matching: find.text(en.sharePermissionWrite),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a link whose answer did not come in time closes the form '
        'and reads the list again, so it is not created twice', (tester) async {
      await pumpSharePage(tester);
      data.sharing
        ..beforeCall = (call) async {
          if (call.startsWith('createLinkShare')) {
            data.sharing
                .sharesOf(1)
                .links
                .add(
                  LinkShare(
                    id: 6,
                    hash: fakeLinkShareHash(6),
                    permission: Permission.read,
                    name: 'Guests',
                    sharedBy: me,
                  ),
                );
          }
        }
        ..failures['createLinkShare'] = const NetworkFailure(
          NetworkProblem.timeout,
        );

      await scrollTo(tester, find.text(en.linkShareCreate));
      await tester.tap(find.text(en.linkShareCreate));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, en.linkShareFormName),
        'Guests',
      );
      await tester.tap(sheetText(en.linkShareFormSubmit));
      await tester.pumpAndSettle();

      expect(find.byType(LinkShareFormSheet), findsNothing);
      expect(find.text(en.shareFailureUnconfirmed), findsOneWidget);
      expect(
        data.sharing.calls.where((c) => c == 'linkShares 1'),
        hasLength(2),
      );
      await scrollTo(tester, find.text('Guests'));
      expect(find.text('Guests'), findsOneWidget);
    });

    group('the link form dragged shut while it creates', () {
      late Completer<void> answer;

      Future<void> createAndDragShut(WidgetTester tester) async {
        answer = Completer();
        await pumpSharePage(tester);
        data.sharing.beforeCall = (call) async {
          if (call.startsWith('createLinkShare')) await answer.future;
        };
        await scrollTo(tester, find.text(en.linkShareCreate));
        await tester.tap(find.text(en.linkShareCreate));
        await tester.pumpAndSettle();
        await tester.tap(sheetText(en.linkShareFormSubmit));
        await tester.pump();
        // Past half its height closes it, with the closing still to run.
        final height = tester.getSize(find.byType(LinkShareFormSheet)).height;
        await tester.drag(
          sheetText(en.linkShareFormTitle),
          Offset(0, height * .7),
        );
        await tester.pump();
        expect(find.byType(LinkShareFormSheet), findsOneWidget);
      }

      testWidgets('an answer during the closing shows the link over the '
          'page, which stays open', (tester) async {
        await createAndDragShut(tester);

        answer.complete();
        await tester.pumpAndSettle();

        expect(find.byType(LinkShareFormSheet), findsNothing);
        expect(find.byType(LinkShareSheet), findsOneWidget);
        expect(sheetText(en.linkShareCreated), findsOneWidget);
        expect(find.byType(ProjectSharePage), findsOneWidget);
      });

      testWidgets('a refusal during the closing is a snackbar', (tester) async {
        data.sharing.failures['createLinkShare'] = offline;
        await createAndDragShut(tester);

        answer.complete();
        await tester.pumpAndSettle();

        expect(find.byType(LinkShareFormSheet), findsNothing);
        expect(find.byType(ProjectSharePage), findsOneWidget);
        expect(find.text(en.shareFailureOffline), findsOneWidget);
      });

      testWidgets('a refusal that leaves the list out of date during the '
          'closing reads it again, and the page stays open', (tester) async {
        data.sharing.failures['createLinkShare'] = const Forbidden();
        await createAndDragShut(tester);

        answer.complete();
        await tester.pumpAndSettle();

        expect(find.byType(LinkShareFormSheet), findsNothing);
        expect(find.byType(ProjectSharePage), findsOneWidget);
        expect(find.text(en.shareFailureForbidden), findsOneWidget);
        expect(
          data.sharing.calls.where((call) => call == 'linkShares 1'),
          hasLength(2),
        );
      });
    });

    testWidgets('a session that ended is said so, not that it did not work', (
      tester,
    ) async {
      await pumpSharePage(tester);
      data.sharing.failures['setUserPermission'] = const SessionEnded(
        SessionEndReason.expired,
        code: 16003,
      );

      await tester.tap(find.text('Ben Brown'));
      await tester.pumpAndSettle();
      await tester.tap(sheetText(en.sharePermissionWrite));
      await tester.pumpAndSettle();

      expect(find.text(en.actionFailureSessionEnded), findsOneWidget);
    });
  });

  group('someone who is not admin', () {
    testWidgets('sees the people and teams only, and why', (tester) async {
      data.projects.all = [project(permission: Permission.write)];
      await pumpSharePage(tester);

      expect(find.text(en.shareReadOnlyNote), findsOneWidget);
      expect(find.text('Ben Brown'), findsOneWidget);
      expect(find.text(en.shareAddPerson), findsNothing);
      expect(find.text(en.shareAddTeam), findsNothing);
      expect(find.text(en.shareLinksSection), findsNothing);
      expect(data.sharing.calls, isNot(contains('linkShares 1')));

      await tester.tap(find.text('Ben Brown'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    });
  });

  testWidgets('offline, says so and reads again once back', (tester) async {
    data.sharing.failure = const NetworkFailure(NetworkProblem.unreachable);
    await pumpSharePage(tester);

    expect(find.byType(OfflineNotice), findsOneWidget);
    data.sharing.failure = null;
    await pullToRefresh(tester, find.byType(ListView).last);

    expect(find.byType(OfflineNotice), findsNothing);
    expect(find.text('Ben Brown'), findsOneWidget);
  });

  testWidgets('a read the connection settings stopped says what went wrong '
      'and offers the settings, not offline', (tester) async {
    data.sharing.failure = const NetworkFailure(
      NetworkProblem.clientCertificate,
    );
    await pumpSharePage(tester);

    expect(find.byType(OfflineNotice), findsNothing);
    expect(find.byType(DataFailureCard), findsOneWidget);
    expect(find.text(en.connectionOpenSettings), findsOneWidget);

    data.sharing.failure = null;
    await tester.tap(find.text(en.retry));
    await tester.pumpAndSettle();

    expect(find.text('Ben Brown'), findsOneWidget);
  });

  testWidgets('a read that got no token is no outage: the failure is told, '
      'the links too', (tester) async {
    const noToken = NetworkFailure(
      NetworkProblem.timeout,
      cause: RefreshDeferred.race,
    );
    data.sharing.failure = noToken;
    await pumpSharePage(tester);

    expect(find.byType(OfflineNotice), findsNothing);
    expect(find.byType(DataFailureCard), findsOneWidget);

    data.sharing
      ..failure = null
      ..failures['linkShares'] = noToken;
    await pullToRefresh(tester, find.byType(ListView).last);

    expect(find.text('Ben Brown'), findsOneWidget);
    expect(find.byType(DataFailureCard), findsOneWidget);
  });

  testWidgets('links the network failed to read say why above the Links '
      'section, with Create link off, and Retry reads them', (tester) async {
    data.sharing.failures['linkShares'] = const NetworkFailure(
      NetworkProblem.unreachable,
    );
    await pumpSharePage(tester);

    expect(find.text('Ben Brown'), findsOneWidget);
    expect(find.text('Design'), findsOneWidget);
    expect(find.byType(OfflineNotice), findsNothing);

    await scrollTo(tester, find.text(en.linkShareCreate));
    expect(find.byType(DataFailureCard), findsOneWidget);
    expect(find.text(en.dataFailureLoadTitle), findsOneWidget);
    expect(
      find.text(en.failureUnreachableExplanation('tasks.example.org')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, en.linkShareCreate))
          .enabled,
      isFalse,
    );

    data.sharing.failures.remove('linkShares');
    final retry = find.descendant(
      of: find.byType(DataFailureCard),
      matching: find.text(en.retry),
    );
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();

    expect(find.byType(DataFailureCard), findsNothing);
    await scrollTo(tester, find.text('Family'));
    expect(find.text('Family'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, en.linkShareCreate))
          .enabled,
      isTrue,
    );
    expect(data.sharing.calls.where((c) => c == 'linkShares 1'), hasLength(2));
  });

  testWidgets('links the network failed to read are read again once a sync '
      'gets through', (tester) async {
    data.sharing.failures['linkShares'] = const NetworkFailure(
      NetworkProblem.timeout,
    );
    await pumpSharePage(tester);

    data.engine.emit(
      SyncFailed(
        failure: const NetworkFailure(NetworkProblem.unreachable),
        lastSyncedAt: now,
      ),
    );
    await tester.pumpAndSettle();
    data.sharing.failures.remove('linkShares');
    data.engine.emit(SyncIdle(lastSyncedAt: now));
    await tester.pumpAndSettle();

    expect(data.sharing.calls.where((c) => c == 'linkShares 1'), hasLength(2));
    await scrollTo(tester, find.text('Family'));
    expect(find.text('Family'), findsOneWidget);
    expect(find.byType(DataFailureCard), findsNothing);
  });

  testWidgets('an outage after the links failed to read shows the offline '
      "notice alone, not the links' stale failure", (tester) async {
    data.sharing.failures['linkShares'] = const NetworkFailure(
      NetworkProblem.timeout,
    );
    await pumpSharePage(tester);
    await scrollTo(tester, find.text(en.linkShareCreate));
    expect(find.byType(DataFailureCard), findsOneWidget);

    data.sharing.failure = const NetworkFailure(NetworkProblem.unreachable);
    await tester.tap(
      find.descendant(
        of: find.byType(ProjectSharePage),
        matching: find.byTooltip(en.refresh),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(en.linkShareCreate), findsOneWidget);
    expect(find.byType(DataFailureCard), findsNothing);
    await tester.scrollUntilVisible(
      find.byType(OfflineNotice),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(ProjectSharePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.byType(OfflineNotice), findsOneWidget);
    expect(find.byType(DataFailureCard), findsNothing);
  });

  testWidgets('links the connection settings stopped say so above the Links '
      'section and offer the settings', (tester) async {
    data.sharing.failures['linkShares'] = const NetworkFailure(
      NetworkProblem.clientCertificate,
    );
    await pumpSharePage(tester);

    expect(find.text('Ben Brown'), findsOneWidget);
    expect(find.byType(OfflineNotice), findsNothing);

    await scrollTo(tester, find.text(en.linkShareCreate));
    expect(find.byType(DataFailureCard), findsOneWidget);
    expect(find.text(en.connectionOpenSettings), findsOneWidget);
  });

  testWidgets('the people search says a search that got no token failed, '
      'not that it needs a connection', (tester) async {
    await pumpSharePage(tester);
    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();
    data.users.searchFailure = const NetworkFailure(
      NetworkProblem.unreachable,
      cause: SecureStorageUnreadable(PlatformException),
    );

    await tester.enterText(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      ),
      'kim',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);
    expect(sheetText(en.sharePeopleSearchFailed), findsOneWidget);
    expect(sheetIcon(Icons.error_outline), findsOneWidget);
    expect(sheetIcon(Icons.cloud_off_outlined), findsNothing);
  });

  testWidgets('after a read that found no connection, the people search '
      'still searches and finds people once the connection is back', (
    tester,
  ) async {
    await pumpSharePage(tester);
    data.sharing.failure = const NetworkFailure(NetworkProblem.unreachable);
    await pullToRefresh(tester, find.byType(ListView).last);
    expect(find.byType(OfflineNotice), findsOneWidget);
    data.sharing.failure = null;

    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsOneWidget);
    final field = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(field).enabled, isNot(isFalse));

    await tester.enterText(field, 'kim');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(sheetText('Kim Kowalski'), findsOneWidget);
    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);
  });

  testWidgets('after a read the connection settings stopped, the people '
      'search does not call itself offline', (tester) async {
    await pumpSharePage(tester);
    data.sharing.failure = const NetworkFailure(
      NetworkProblem.cleartextBlocked,
    );
    await pullToRefresh(tester, find.byType(ListView).last);
    expect(find.byType(DataFailureCard), findsOneWidget);
    data.sharing.failure = null;

    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();

    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);
  });

  testWidgets('the people search follows a sync that loses the connection '
      'after the page read the shares, and one that gets through again', (
    tester,
  ) async {
    await pumpSharePage(tester);
    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);

    data.engine.emit(
      SyncFailed(
        failure: const NetworkFailure(NetworkProblem.unreachable),
        lastSyncedAt: now,
      ),
    );
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsOneWidget);

    data.engine.emit(SyncIdle(lastSyncedAt: now));
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);
  });

  testWidgets('a sync that loses the connection after the read turns the '
      'share changes off and says so, until one gets through', (tester) async {
    bool tileEnabled(String title) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, title)).enabled;
    Future<void> closeSheet() async {
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
    }

    await pumpSharePage(tester);
    expect(find.byType(OfflineNotice), findsNothing);

    data.engine.emit(
      SyncFailed(
        failure: const NetworkFailure(NetworkProblem.unreachable),
        lastSyncedAt: now,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OfflineNotice), findsOneWidget);
    await tester.tap(find.text('Ben Brown'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text('Design'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    // The people search finds out by itself when the connection is back.
    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsOneWidget);
    await closeSheet();

    await scrollTo(tester, find.text(en.linkShareCreate));
    expect(tileEnabled(en.linkShareCreate), isFalse);
    // Share, Copy and the QR code need no connection.
    await tester.tap(find.text('Family'));
    await tester.pumpAndSettle();
    expect(sheetText(en.linkShareCopy), findsOneWidget);
    expect(sheetText(en.linkShareDelete), findsNothing);
    await closeSheet();

    data.engine.emit(SyncIdle(lastSyncedAt: now));
    await tester.pumpAndSettle();

    expect(tileEnabled(en.linkShareCreate), isTrue);
    await tester.tap(find.text('Family'));
    await tester.pumpAndSettle();
    expect(sheetText(en.linkShareDelete), findsOneWidget);
    await closeSheet();
    await tester.scrollUntilVisible(
      find.text('Ben Brown'),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(ProjectSharePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(OfflineNotice), findsNothing);
    await tester.tap(find.text('Ben Brown'));
    await tester.pumpAndSettle();
    expect(sheetText(en.shareAccessFor('Ben Brown')), findsOneWidget);
  });

  testWidgets('the Add team filter says when no team matches', (tester) async {
    data.teams.teams = [
      for (var id = 40; id < 50; id++)
        Team(
          id: id,
          name: 'Crew $id',
          members: const [TeamMember(user: me)],
        ),
    ];
    await pumpSharePage(tester);
    await tester.tap(find.text(en.shareAddTeam));
    await tester.pumpAndSettle();
    final filter = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );
    expect(sheetText(en.shareTeamsFilterEmpty('xyz')), findsNothing);

    await tester.enterText(filter, ' xyz ');
    await tester.pumpAndSettle();

    final empty = sheetText(en.shareTeamsFilterEmpty('xyz'));
    expect(empty, findsOneWidget);
    expect(sheetText('Crew 40'), findsNothing);
    final semantics = tester.ensureSemantics();
    expect(tester.getSemantics(empty), isSemantics(isLiveRegion: true));
    semantics.dispose();

    await tester.enterText(filter, '');
    await tester.pumpAndSettle();
    expect(empty, findsNothing);
    expect(sheetText('Crew 40'), findsOneWidget);
  });

  testWidgets('the people search says when a search found no connection', (
    tester,
  ) async {
    await pumpSharePage(tester);
    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();
    data.users.searchFailure = const NetworkFailure(NetworkProblem.unreachable);
    final field = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );

    await tester.enterText(field, 'kim');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsOneWidget);
    expect(sheetIcon(Icons.cloud_off_outlined), findsOneWidget);
    expect(sheetIcon(Icons.error_outline), findsNothing);

    data.users.searchFailure = null;
    await tester.enterText(field, 'kim k');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);
    expect(sheetText('Kim Kowalski'), findsOneWidget);
  });

  testWidgets('the people search says when the connection settings stopped '
      'a search', (tester) async {
    await pumpSharePage(tester);
    await tester.tap(find.text(en.shareAddPerson));
    await tester.pumpAndSettle();
    data.users.searchFailure = const NetworkFailure(
      NetworkProblem.clientCertificate,
    );

    await tester.enterText(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      ),
      'kim',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(sheetText(en.actionFailureConnectionSettings), findsOneWidget);
    expect(sheetText(en.sharePeopleSearchOffline), findsNothing);
    expect(sheetIcon(Icons.error_outline), findsOneWidget);
    expect(sheetIcon(Icons.cloud_off_outlined), findsNothing);
  });

  testWidgets('the project menu opens the share page', (tester) async {
    usePhoneSurface(tester);
    await pumpSignedInApp(tester, sync: data, now: now);
    containerOf(tester).read(appRouterProvider).go(AppRoutes.project(1));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(en.moreActions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.shareMenuItem));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectSharePage), findsOneWidget);
  });
}
