import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/detail_header.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/detail_title.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_detail_sheet.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';

void main() {
  final now = DateTime(2026, 10, 10, 12);
  late SyncFakes data;

  setUp(() {
    data = SyncFakes(now: now);
    data.projects.all = [sampleProject(id: 1, title: 'Work')];
    data.tasks.all = [
      sampleTask(
        id: 1,
        title: 'Read the long notes',
        description: [
          for (var line = 1; line <= 80; line++) '<p>Paragraph $line</p>',
        ].join(),
      ),
    ];
  });

  Finder inSheet(Finder matching) =>
      find.descendant(of: find.byType(TaskDetailSheet), matching: matching);

  Finder list() => inSheet(find.byType(CustomScrollView)).first;

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: list(), matching: find.byType(Scrollable)).first,
      )
      .position;

  Future<void> openDetail(WidgetTester tester, Size size) async {
    usePhoneSurface(tester, logicalSize: size);
    await pumpSignedInApp(tester, sync: data, now: now);
    final context = containerOf(tester)
        .read(appRouterProvider)
        .routerDelegate
        .navigatorKey
        .currentContext!;
    unawaited(showTaskDetail(context, task: data.tasks.find(1)!));
    await tester.pumpAndSettle();
  }

  testWidgets('on a phone the header stays at the top of the sheet while '
      'its content scrolls, and Close still closes it', (tester) async {
    await openDetail(tester, phoneSize);
    final header = inSheet(find.byType(TaskDetailHeader));

    for (var i = 0; i < 6; i++) {
      await tester.drag(list(), const Offset(0, -400));
      await tester.pumpAndSettle();
    }

    expect(position(tester).pixels, greaterThan(1000));
    expect(tester.getRect(header).top, tester.getRect(list()).top);
    expect(inSheet(find.byType(TaskDetailTitle)).hitTestable(), findsNothing);
    await tester.tap(inSheet(find.byTooltip(en.taskDetailClose)));
    await tester.pumpAndSettle();
    expect(find.byType(TaskDetailSheet), findsNothing);
  }, variant: _phones);

  testWidgets('in a list too low for it, such as in landscape with the '
      'keyboard up, the header scrolls away with the content', (tester) async {
    await openDetail(tester, const Size(740, 360));
    // As the comment field's focus does on Android: the sheet at its full
    // height before the keyboard comes up.
    await tester.drag(list(), const Offset(0, -300));
    await tester.pumpAndSettle();
    position(tester).jumpTo(0);
    tester.view.viewInsets = FakeViewPadding(
      bottom: 180 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final header = inSheet(find.byType(TaskDetailHeader));
    expect(
      tester.getSize(header).height * 2,
      greaterThan(tester.getSize(list()).height),
    );

    position(tester).jumpTo(200);
    await tester.pumpAndSettle();
    expect(header, findsNothing, reason: 'scrolled out of the list');

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.getRect(header).top, tester.getRect(list()).top);
  }, variant: _phones);
}

const _phones = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});
