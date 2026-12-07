import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/features/accounts/application/account_switcher.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_button.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_row.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_screen.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tasks_screen.dart';
import 'package:vikunja_mobile/features/sync/presentation/offline_notice.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_detail_sheet.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_page.dart';

import '../../helpers/announcer_region.dart';
import '../../helpers/label_user_fakes.dart';
import '../../helpers/large_screens.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import '../accounts/accounts_harness.dart';
import 'inbox_samples.dart';

void main() {
  final now = DateTime(2026, 10, 13, 15);
  final anna = payloadUser(id: 2, username: 'anna', name: 'Anna Example');
  final me = payloadUser(id: 7, username: 'alice', name: 'Alice Example');
  final plants = payloadTask(id: 40, title: 'Water the plants', index: 12);
  final gone = payloadTask(id: 99, title: 'Old chore', index: 3);
  late SyncFakes data;

  final comment = inboxNotification(
    id: 6,
    name: 'task.comment',
    created: DateTime(2026, 10, 13, 14),
    payload: {
      'doer': anna,
      'task': plants,
      'comment': {'id': 1, 'comment': '<p>Done with the balcony</p>'},
    },
  );
  final assigned = inboxNotification(
    id: 5,
    name: 'task.assigned',
    created: DateTime(2026, 10, 13, 9),
    payload: {'doer': anna, 'task': plants, 'assignee': me},
  );
  final projectCreated = inboxNotification(
    id: 4,
    name: 'project.created',
    created: DateTime(2026, 10, 12, 18),
    readAt: DateTime(2026, 10, 12, 19),
    payload: {
      'doer': anna,
      'project': {'id': 3, 'title': 'Garden'},
    },
  );
  final teamAdded = inboxNotification(
    id: 3,
    name: 'team.member.added',
    created: DateTime(2026, 10, 12, 8),
    payload: {
      'doer': anna,
      'member': me,
      'team': {'id': 1, 'name': 'Family'},
    },
  );
  final deleted = inboxNotification(
    id: 2,
    name: 'task.deleted',
    created: DateTime(2026, 10, 2),
    readAt: DateTime(2026, 10, 3),
    payload: {'doer': anna, 'task': gone},
  );
  final mentioned = inboxNotification(
    id: 1,
    name: 'task.mentioned',
    created: DateTime(2026, 9, 30),
    payload: {'doer': anna, 'task': gone, 'is_new': false},
  );
  final allKinds = [
    comment,
    assigned,
    projectCreated,
    teamAdded,
    deleted,
    mentioned,
  ];

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [sampleProject(id: 1, title: 'Work')];
    data.tasks.all = [sampleTask(id: 40, title: 'Water the plants')];
    data.activity.notifications = allKinds;
  });

  Future<void> openInbox(WidgetTester tester) async {
    await pumpSignedInApp(tester, sync: data, now: now);
    await tester.tap(find.byType(InboxButton));
    await tester.pumpAndSettle();
  }

  Finder inInbox(Finder finder) =>
      find.descendant(of: find.byType(InboxScreen), matching: finder);

  Finder inboxScrollable() => inInbox(find.byType(Scrollable)).first;

  String location(WidgetTester tester) =>
      containerOf(tester).read(appRouterProvider).state.matchedLocation;

  final commentText = en.inboxCommented('Anna Example', 'Water the plants');

  IconButton markAll(WidgetTester tester) => tester.widget<IconButton>(
    find.ancestor(
      of: inInbox(find.byTooltip(en.inboxMarkAllRead)),
      matching: find.byType(IconButton),
    ),
  );

  group('the bell', () {
    testWidgets('shows the unread count and names it', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSignedInApp(tester, sync: data, now: now);

      expect(
        find.descendant(of: find.byType(InboxButton), matching: find.text('4')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(en.activityButton(4)), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('follows reads and shows no badge without unread ones', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpSignedInApp(tester, sync: data, now: now);

      await data.activity.markAllRead();
      await tester.pumpAndSettle();

      final badge = tester.widget<Badge>(
        find.descendant(
          of: find.byType(InboxButton),
          matching: find.byType(Badge),
        ),
      );
      expect(badge.isLabelVisible, isFalse);
      expect(find.bySemanticsLabel(en.activityButton(0)), findsOneWidget);
      expect(en.activityButton(0), en.activityTitle);
      semantics.dispose();
    });

    testWidgets('counts a notification the server pushes at once', (
      tester,
    ) async {
      data.realtime.accepts = true;
      await pumpSignedInApp(tester, sync: data, now: now);
      expect(data.realtime.connectCalls, 1);

      data.realtime.lastSocket.push(
        RealtimeNotification(
          inboxNotification(
            id: 7,
            name: 'task.assigned',
            created: DateTime(2026, 10, 13, 14, 30),
            payload: {'doer': anna, 'task': plants, 'assignee': me},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(InboxButton), matching: find.text('5')),
        findsOneWidget,
      );
      expect(data.activity.notifications.first.id, 7);
    });

    testWidgets('opens the inbox over the shell', (tester) async {
      await openInbox(tester);

      expect(location(tester), AppRoutes.inbox);
      expect(find.byType(InboxScreen), findsOneWidget);
      expect(find.text(en.tabOverview), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(location(tester), AppRoutes.overview);
    });
  });

  testWidgets('lists every kind newest first under Today, Yesterday and '
      'Earlier', (tester) async {
    usePhoneSurface(tester, logicalSize: const Size(400, 1400));
    await openInbox(tester);

    final texts = [
      en.inboxToday,
      commentText,
      en.inboxAssignedYou('Anna Example', 'Water the plants'),
      en.inboxYesterday,
      en.inboxProjectCreated('Anna Example', 'Garden'),
      en.inboxAddedYouToTeam('Anna Example', 'Family'),
      en.inboxEarlier,
      en.inboxTaskDeleted('Anna Example', 'Old chore'),
      en.inboxMentioned('Anna Example', 'Old chore'),
    ];
    final tops = [
      for (final text in texts) tester.getTopLeft(inInbox(find.text(text))).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(
      inInbox(find.text(en.inboxQuoted('Done with the balcony'))),
      findsOne,
    );
    // The row's text names the task; the line below only says when.
    expect(inInbox(find.textContaining('Water the plants · ')), findsNothing);
    expect(
      find.descendant(
        of: find.ancestor(
          of: inInbox(find.text(commentText)),
          matching: find.byType(ListTile),
        ),
        matching: find.text(en.relativeHoursAgo(1)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a notification stamped by a server clock ahead of the '
      "device's reads now, not in 2 minutes", (tester) async {
    data.activity.notifications = [
      inboxNotification(
        id: 6,
        name: 'task.comment',
        created: now.add(const Duration(minutes: 2)),
        payload: comment.payload,
      ),
    ];
    await openInbox(tester);

    expect(
      find.descendant(
        of: find.ancestor(
          of: inInbox(find.text(commentText)),
          matching: find.byType(ListTile),
        ),
        matching: find.text(en.relativeNow),
      ),
      findsOneWidget,
    );
    expect(inInbox(find.text(en.relativeInMinutes(2))), findsNothing);
  });

  testWidgets('unread rows are bold and announced as unread', (tester) async {
    final semantics = tester.ensureSemantics();
    usePhoneSurface(tester, logicalSize: const Size(400, 1400));
    await openInbox(tester);

    FontWeight? weightOf(String text) =>
        tester.widget<Text>(inInbox(find.text(text))).style?.fontWeight;
    String labelOf(String text) => tester
        .getSemantics(
          find.ancestor(
            of: inInbox(find.text(text)),
            matching: find.byType(ListTile),
          ),
        )
        .label;
    final readText = en.inboxProjectCreated('Anna Example', 'Garden');

    expect(weightOf(commentText), FontWeight.w700);
    expect(weightOf(readText), isNot(FontWeight.w700));
    expect(labelOf(commentText), contains(en.inboxUnread));
    expect(labelOf(readText), isNot(contains(en.inboxUnread)));
    semantics.dispose();
  });

  testWidgets('a quoted comment shows half a surrogate pair as one '
      'replacement mark in its spot', (tester) async {
    data.activity.notifications = [
      inboxNotification(
        id: 6,
        name: 'task.comment',
        created: DateTime(2026, 10, 13, 14),
        payload: {
          'doer': anna,
          'task': plants,
          'comment': {
            'id': 1,
            'comment': '<p>Fix &#xD800; the &#xD83D;&#xDE00; tap</p>',
          },
        },
      ),
    ];
    await openInbox(tester);

    expect(
      inInbox(find.text(en.inboxQuoted('Fix \uFFFD the \uFFFD\uFFFD tap'))),
      findsOne,
    );
  });

  group('a tap', () {
    testWidgets('on a task on this device marks it read and opens it', (
      tester,
    ) async {
      await openInbox(tester);

      await tester.tap(inInbox(find.text(commentText)));
      await tester.pumpAndSettle();

      expect(data.activity.markedRead, [6]);
      // At the comment, which may have scrolled the title out of the list.
      final sheet = tester.widget<TaskDetailSheet>(
        find.byType(TaskDetailSheet),
      );
      expect(sheet.task.title, 'Water the plants');
      expect(sheet.commentId, 1);
    });

    testWidgets('on a task that is not on this device reads it online', (
      tester,
    ) async {
      data.activity.notifications = [mentioned];
      data.resolver.online[const TaskById(99)] = sampleTask(
        id: 99,
        title: 'Old chore',
      );
      await openInbox(tester);

      await tester.tap(
        inInbox(find.text(en.inboxMentioned('Anna Example', 'Old chore'))),
      );
      await tester.pumpAndSettle();

      expect(data.activity.markedRead, [1]);
      expect(data.resolver.onlineRequests, [const TaskById(99)]);
      expect(find.byType(InboxScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TaskDetailSheet),
          matching: find.text('Old chore'),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TaskDetailSheet>(find.byType(TaskDetailSheet)).commentId,
        isNull,
      );
    });

    for (final (name, failure, message) in [
      ('gone on the server', null, en.taskOpenNotFound),
      (
        'not readable any more',
        const Forbidden() as Exception,
        en.taskOpenForbidden,
      ),
      (
        'not on this device while offline',
        const NetworkFailure(NetworkProblem.unreachable),
        en.taskOpenOffline,
      ),
    ]) {
      testWidgets('on a task $name says so', (tester) async {
        data.activity.notifications = [mentioned];
        if (failure != null) {
          data.resolver.failures[const TaskById(99)] = failure;
        }
        await openInbox(tester);

        await tester.tap(
          inInbox(find.text(en.inboxMentioned('Anna Example', 'Old chore'))),
        );
        await tester.pumpAndSettle();

        expect(data.activity.markedRead, [1]);
        expect(find.byType(TaskDetailSheet), findsNothing);
        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('on a read row marks nothing; a deleted task says so', (
      tester,
    ) async {
      data.activity.notifications = [deleted];
      await openInbox(tester);

      await tester.tap(
        inInbox(find.text(en.inboxTaskDeleted('Anna Example', 'Old chore'))),
      );
      await tester.pumpAndSettle();

      expect(data.activity.markedRead, isEmpty);
      expect(data.resolver.resolved, isEmpty);
      expect(find.text(en.taskOpenNotFound), findsOneWidget);
      expect(find.text(en.taskEditGoneBody), findsNothing);
    });

    group('on a deleted task on a server with the bin', () {
      late Future<Task> Function() serverAnswer;

      setUp(() {
        data.activity.notifications = [deleted];
        // A row this device still has: its sync has not seen the delete.
        data.tasks.all = [
          ...data.tasks.all,
          sampleTask(id: 99, title: 'Old chore'),
        ];
      });

      Future<void> tapDeleted(WidgetTester tester) async {
        data.resolver.serverRead = (_) => serverAnswer();
        await pumpSignedInApp(
          tester,
          sync: data,
          now: now,
          connection: fullServer280(),
        );
        await tester.tap(find.byType(InboxButton));
        await tester.pumpAndSettle();
        await tester.tap(
          inInbox(find.text(en.inboxTaskDeleted('Anna Example', 'Old chore'))),
        );
        await tester.pumpAndSettle();
      }

      Finder inSheet(String text) => find.descendant(
        of: find.byType(TaskDetailSheet),
        matching: find.text(text),
      );

      testWidgets('asks the server, not the row here, and opens the task it '
          'still has', (tester) async {
        serverAnswer = () async => sampleTask(id: 99, title: 'Old chore');

        await tapDeleted(tester);

        expect(data.resolver.serverReads, [99]);
        expect(data.resolver.resolved, isEmpty);
        expect(inSheet('Old chore'), findsOneWidget);
        expect(find.text(en.taskOpenNotFound), findsNothing);
      });

      testWidgets('says the task is in the bin and offers Restore, which '
          'brings it back and opens it', (tester) async {
        serverAnswer = () async => throw const NotFound(
          code: 4040,
          trash: TrashDetails(id: 99, canRestore: true),
        );
        data.tasks.restorable[99] = sampleTask(id: 99, title: 'Old chore');

        await tapDeleted(tester);

        expect(data.resolver.serverReads, [99]);
        expect(find.byType(TaskDetailSheet), findsNothing);
        expect(find.text(en.taskOpenInTrash), findsOneWidget);
        expect(find.text(en.taskOpenNotFound), findsNothing);

        await tester.tap(find.text(en.trashRestore));
        await tester.pumpAndSettle();

        expect(data.tasks.writes, ['restore 99']);
        expect(inSheet('Old chore'), findsOneWidget);
      });

      testWidgets('says when its project is in the bin, without Restore', (
        tester,
      ) async {
        serverAnswer = () async => throw const NotFound(
          code: 3018,
          trash: TrashDetails(id: 1, canRestore: true),
        );

        await tapDeleted(tester);

        expect(find.text(en.taskOpenProjectInTrash), findsOneWidget);
        expect(find.text(en.trashRestore), findsNothing);
        expect(find.byType(TaskDetailSheet), findsNothing);
      });

      testWidgets("without the task's id says only that it was deleted", (
        tester,
      ) async {
        data.activity.notifications = [
          inboxNotification(
            id: 2,
            name: 'task.deleted',
            created: DateTime(2026, 10, 2),
            payload: {'doer': anna},
          ),
        ];
        await pumpSignedInApp(
          tester,
          sync: data,
          now: now,
          connection: fullServer280(),
        );
        await tester.tap(find.byType(InboxButton));
        await tester.pumpAndSettle();

        await tester.tap(inInbox(find.byIcon(Icons.delete_outline)));
        await tester.pumpAndSettle();

        expect(data.resolver.resolved, isEmpty);
        expect(find.text(en.taskOpenNotFound), findsOneWidget);
        expect(find.text(en.taskEditGoneBody), findsNothing);
      });

      for (final failure in [
        const NetworkFailure(NetworkProblem.unreachable) as Exception,
        const ServerFailure(502),
        const NotFound(code: 4002),
      ]) {
        testWidgets('says only that the task was deleted when the server '
            'cannot tell ($failure)', (tester) async {
          serverAnswer = () async => throw failure;

          await tapDeleted(tester);

          expect(data.resolver.serverReads, [99]);
          expect(find.text(en.taskOpenNotFound), findsOneWidget);
          expect(find.text(en.taskOpening), findsNothing);
          expect(find.byType(TaskDetailSheet), findsNothing);
        });
      }
    });

    testWidgets('on a new project over the edit page with unsaved changes '
        'asks before it drops them', (tester) async {
      usePhoneSurface(tester, logicalSize: const Size(360, 2200));
      data.projects.all = [
        ...data.projects.all,
        sampleProject(id: 3, title: 'Garden'),
      ];
      await pumpSignedInApp(
        tester,
        sync: data,
        now: now,
        overrides: [
          labelRepositoryProvider.overrideWithValue(FakeLabelRepository()),
          userRepositoryProvider.overrideWithValue(FakeUserRepository()),
        ],
      );
      final router = containerOf(tester).read(appRouterProvider);
      unawaited(router.push(AppRoutes.taskEdit(40)));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, en.taskEditTitleLabel),
        'Changed',
      );
      await tester.pumpAndSettle();
      unawaited(router.push(AppRoutes.inbox));
      await tester.pumpAndSettle();

      await tester.tap(
        inInbox(find.text(en.inboxProjectCreated('Anna Example', 'Garden'))),
      );
      await tester.pumpAndSettle();

      expect(find.text(en.taskEditDiscardTitle), findsOneWidget);
      expect(location(tester), AppRoutes.taskEdit(40));
      expect(find.widgetWithText(TextField, 'Changed'), findsOneWidget);
    });

    testWidgets('on a new project opens it when it is on this device', (
      tester,
    ) async {
      data.projects.all = [
        ...data.projects.all,
        sampleProject(id: 3, title: 'Garden'),
      ];
      await openInbox(tester);

      await tester.tap(
        inInbox(find.text(en.inboxProjectCreated('Anna Example', 'Garden'))),
      );
      await tester.pumpAndSettle();

      expect(location(tester), AppRoutes.project(3));
      expect(find.byType(ProjectTasksScreen), findsOneWidget);
    });

    testWidgets('on a new project that is not on this device says so', (
      tester,
    ) async {
      await openInbox(tester);

      await tester.tap(
        inInbox(find.text(en.inboxProjectCreated('Anna Example', 'Garden'))),
      );
      await tester.pumpAndSettle();

      expect(location(tester), AppRoutes.inbox);
      expect(find.text(en.inboxProjectNotLocal), findsOneWidget);
    });

    testWidgets("on a team membership marks it read and opens the team's "
        'page', (tester) async {
      const alice = User(id: 7, username: 'alice', name: 'Alice Example');
      data.teams
        ..me = alice
        ..teams = [
          Team(
            id: 1,
            name: 'Family',
            members: const [TeamMember(user: alice)],
          ),
        ];
      await openInbox(tester);

      await tester.tap(
        inInbox(find.text(en.inboxAddedYouToTeam('Anna Example', 'Family'))),
      );
      await tester.pumpAndSettle();

      expect(data.activity.markedRead, [3]);
      expect(location(tester), AppRoutes.team(1));
      expect(find.byType(TeamPage), findsOneWidget);
      expect(data.teams.calls, ['read 1']);
    });

    testWidgets('on a team membership that names no team only marks it read', (
      tester,
    ) async {
      data.activity.notifications = [
        inboxNotification(
          id: 3,
          name: 'team.member.added',
          created: DateTime(2026, 10, 12, 8),
          payload: {
            'doer': anna,
            'member': me,
            'team': {'name': 'Family'},
          },
        ),
      ];
      await openInbox(tester);

      await tester.tap(
        inInbox(find.text(en.inboxAddedYouToTeam('Anna Example', 'Family'))),
      );
      await tester.pumpAndSettle();

      expect(data.activity.markedRead, [3]);
      expect(location(tester), AppRoutes.inbox);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  testWidgets("the server's reminders are listed but stay out of the badge; "
      'mark all still takes them', (tester) async {
    final semantics = tester.ensureSemantics();
    data.activity.notifications = [
      inboxNotification(
        id: 9,
        name: 'task.reminder',
        created: DateTime(2026, 10, 13, 10),
        payload: {'task': plants},
      ),
    ];
    await pumpSignedInApp(tester, sync: data, now: now);

    expect(find.bySemanticsLabel(en.activityButton(0)), findsOneWidget);

    await tester.tap(find.byType(InboxButton));
    await tester.pumpAndSettle();
    expect(
      inInbox(find.text(en.inboxReminder('Water the plants'))),
      findsOneWidget,
    );
    expect(markAll(tester).onPressed, isNotNull);
    semantics.dispose();
  });

  testWidgets("Mark all as read is the app bar's button, not a menu; it "
      'says what it did to screen readers and then rests', (tester) async {
    useLiveRegionAnnouncements(tester);
    final semantics = tester.ensureSemantics();
    await openInbox(tester);
    expect(inInbox(find.byTooltip(en.moreActions)), findsNothing);
    expect(
      find.descendant(
        of: inInbox(find.byType(AppBar)),
        matching: find.byIcon(Icons.done_all),
      ),
      findsOneWidget,
    );

    final spoken = SpokenCount(tester, en.inboxMarkedAllRead);
    await tester.tap(inInbox(find.byTooltip(en.inboxMarkAllRead)));
    await spoken.frames();
    await tester.pumpAndSettle();

    expect(spoken.byAnnouncerRegion, 1);
    expect(data.activity.markAllReadCalls, 1);
    expect(data.activity.unreadCount, 0);
    expect(inInbox(find.byType(InboxButton)), findsNothing);
    expect(markAll(tester).onPressed, isNull);
    await tester.pump(AnnouncerHost.clearAfter);
    semantics.dispose();
  });

  testWidgets('Mark all as read that cannot be stored says so in a snackbar '
      'and announces nothing', (tester) async {
    useLiveRegionAnnouncements(tester);
    final semantics = tester.ensureSemantics();
    data.activity.markAllReadFailure = Exception('disk full');
    await openInbox(tester);

    final done = SpokenCount(tester, en.inboxMarkedAllRead);
    await tester.tap(inInbox(find.byTooltip(en.inboxMarkAllRead)));
    await done.frames();

    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(en.localChangeFailed),
      ),
      findsOneWidget,
    );
    expect(done.times, 0);
    expect(data.activity.unreadCount, greaterThan(0));
    expect(markAll(tester).onPressed, isNotNull);
    semantics.dispose();
  });

  group('pull-to-refresh', () {
    testWidgets('refreshes the inbox far enough back to take what was '
        'read elsewhere', (tester) async {
      await openInbox(tester);
      // The foreground cadence refreshes at start too.
      final before = data.activity.refreshCalls;

      await pullToRefresh(tester, inboxScrollable());

      expect(data.activity.refreshCalls, before + 1);
      expect(data.activity.wholeWindowRefreshes, 1);
      expect(find.byType(OfflineNotice), findsNothing);
    });

    testWidgets('offline shows the notice above the saved notifications', (
      tester,
    ) async {
      data.activity.onRefresh = () async =>
          throw const NetworkFailure(NetworkProblem.unreachable);
      await openInbox(tester);

      await pullToRefresh(tester, inboxScrollable());

      expect(inInbox(find.byType(OfflineNotice)), findsOneWidget);
      expect(inInbox(find.text(commentText)), findsOneWidget);
    });

    testWidgets('a refresh that got no token shows the failure card, not '
        'the offline notice', (tester) async {
      data.activity.onRefresh = () async => throw const NetworkFailure(
        NetworkProblem.timeout,
        cause: RefreshDeferred.cutoff,
      );
      await openInbox(tester);

      await pullToRefresh(tester, inboxScrollable());

      expect(inInbox(find.byType(OfflineNotice)), findsNothing);
      expect(inInbox(find.byType(DataFailureCard)), findsOneWidget);
    });

    testWidgets('another failure shows the failure card', (tester) async {
      data.activity.onRefresh = () async => throw const UnexpectedResponse(500);
      await openInbox(tester);

      await pullToRefresh(tester, inboxScrollable());

      expect(inInbox(find.byType(DataFailureCard)), findsOneWidget);
      expect(inInbox(find.text(commentText)), findsOneWidget);
    });

    testWidgets('the app bar button refreshes too', (tester) async {
      await openInbox(tester);
      final before = data.activity.refreshCalls;

      await tester.tap(inInbox(find.byTooltip(en.refresh)));
      await tester.pumpAndSettle();

      expect(data.activity.refreshCalls, before + 1);
    });
  });

  testWidgets('says when there is nothing', (tester) async {
    data.activity.notifications = [];
    await openInbox(tester);

    expect(find.text(en.activityEmptyTitle), findsOneWidget);
    expect(find.text(en.inboxEmptyBody), findsOneWidget);
  });

  testWidgets('an account switch closes the inbox', (tester) async {
    final accounts = ThreeAccounts();
    await accounts.seed();
    accounts.aliceData.activity.notifications = [comment];
    await accounts.pump(tester);
    await tester.tap(find.byType(InboxButton));
    await tester.pumpAndSettle();
    expect(find.byType(InboxScreen), findsOneWidget);

    await containerOf(tester)
        .read(accountSwitcherProvider)
        .switchTo(accounts.bob.id);
    await tester.pumpAndSettle();

    expect(find.byType(InboxScreen), findsNothing);
    expect(location(tester), AppRoutes.overview);
  });

  testWidgets('German texts', (tester) async {
    useLocale(tester, const Locale('de'));
    await openInbox(tester);

    expect(find.text(de.activityTitle), findsWidgets);
    expect(find.text(de.inboxToday), findsOneWidget);
    expect(
      find.text(de.inboxCommented('Anna Example', 'Water the plants')),
      findsOneWidget,
    );
    expect(find.text(de.inboxQuoted('Done with the balcony')), findsOneWidget);
  });

  testWidgets("on a tablet the app bar's back button, title and menu keep to "
      "the list's band, where the cards are, while its surface spans the "
      'window', (tester) async {
    useWindow(tester, androidTabletLandscape);
    await openInbox(tester);

    final band = readableBand(tester, ReadableWidth.list, left: 0);
    expect(band, (left: 220, right: 1060));
    final appBar = inInbox(find.byType(AppBar));
    expect(tester.getRect(appBar).width, androidTabletLandscape.width);
    expect(
      tester.getCenter(inInbox(find.byType(BackButton))).dx,
      band.left + kToolbarHeight / 2,
    );
    expect(
      tester
          .getTopLeft(
            find.descendant(of: appBar, matching: find.text(en.activityTitle)),
          )
          .dx,
      band.left + kToolbarHeight + NavigationToolbar.kMiddleSpacing,
    );
    expect(
      tester
          .getRect(
            find.ancestor(
              of: inInbox(find.byTooltip(en.inboxMarkAllRead)),
              matching: find.byType(IconButton),
            ),
          )
          .right,
      band.right,
    );
    expectFillsBand(
      tester.getRect(
        find.ancestor(
          of: find.text(commentText),
          matching: find.byType(InboxRow),
        ),
      ),
      (left: band.left + 16, right: band.right - 16),
    );
  });
}
