import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/share/share_intent_source.dart';
import 'package:vikunja_mobile/features/projects/presentation/board/project_board.dart';
import 'package:vikunja_mobile/features/projects/presentation/timeline/timeline_chart.dart';
import 'package:vikunja_mobile/features/quick_add/presentation/quick_add_help_sheet.dart';
import 'package:vikunja_mobile/features/share/presentation/open_shared_link_sheet.dart';
import 'package:vikunja_mobile/features/share/presentation/share_sheet.dart';
import 'package:vikunja_mobile/features/sync/presentation/offline_banner.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/account_picker.dart';

import '../helpers/large_screens.dart';
import '../helpers/pump_app.dart';
import '../helpers/sample_data.dart';
import '../helpers/sync_fakes.dart';
import 'sweep_data.dart';
import 'sweep_harness.dart';
import 'sweep_suites.dart';

/// Android's bar with three buttons, under which the app draws since
/// Android 15, or an iPhone's home indicator.
double get _barHeight => defaultTargetPlatform == TargetPlatform.iOS ? 34 : 48;

/// So low that nearly every list scrolls: a short one would end above the
/// bar by chance.
const _lowPhone = Size(360, 400);

void _showBar(WidgetTester tester) {
  final bar = FakeViewPadding(
    bottom: _barHeight * tester.view.devicePixelRatio,
  );
  tester.view
    ..padding = bar
    ..viewPadding = bar;
}

/// The part of [element] in [area] that a tap would reach, or null.
Rect? _shownIn(WidgetTester tester, Element element, Rect area) {
  final box = element.renderObject! as RenderBox;
  final part = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  ).intersect(area);
  if (part.width <= layoutTolerance || part.height <= layoutTolerance) {
    return null;
  }
  final hit = tester.hitTestOnBinding(part.center);
  return hit.path.any((entry) => entry.target == box) ? part : null;
}

/// With every list in front at its end, no text, field or control shows
/// under the bar.
Future<void> _expectClearOfBar(
  WidgetTester tester, {
  Future<void> Function()? settle,
}) async {
  final window = Offset.zero & windowSize(tester);
  final lists = [
    for (final element in find.byType(Scrollable).evaluate())
      if (_shownIn(tester, element, window) != null)
        (element as StatefulElement).state as ScrollableState,
  ];
  for (final list in lists) {
    if (!list.mounted || list.position.axis != Axis.vertical) continue;
    for (var page = 0; page < 80 && list.position.extentAfter > 0; page++) {
      final position = list.position;
      position.jumpTo(
        math.min(
          position.maxScrollExtent,
          position.pixels + position.viewportDimension * 0.8,
        ),
      );
      await (settle ?? tester.pumpAndSettle)();
    }
    expect(list.position.extentAfter, 0);
  }

  final bar = Rect.fromLTRB(
    0,
    window.bottom - _barHeight,
    window.right,
    window.bottom,
  );
  final content = find.byWidgetPredicate(
    (widget) =>
        widget is RichText || widget is EditableText || widget is InkResponse,
  );
  expect(
    [
      for (final element in content.evaluate())
        if (_shownIn(tester, element, bar) case final part?)
          switch (element.widget) {
            RichText(:final text) => '"${text.toPlainText()}" at $part',
            // Its colour fills the bar's room on purpose.
            InkResponse()
                when element.findAncestorWidgetOfExactType<ShellStrip>() !=
                    null =>
              null,
            final widget => '${widget.toStringShort()} at $part',
          },
    ].nonNulls,
    isEmpty,
  );
}

SyncFakes _readOnlyData() {
  final data = sweepData();
  data.projects.all = [
    for (final project in data.projects.all)
      project.copyWith(maxPermission: Permission.read),
  ];
  final tasks = [
    for (var id = 1; id <= 30; id++)
      sampleTask(
        id: id,
        title: 'Task $id',
        start: sweepNow,
        due: sweepNow.add(const Duration(days: 2)),
      ),
  ];
  data.tasks.all = tasks;
  data.tasks.setBoard(
    data.projects.all.first.views.firstWhere((view) => view.id == kanbanViewId),
    buckets: const [
      Bucket(id: 21, viewId: kanbanViewId, title: 'To do', position: 1),
    ],
    snapshot: {
      for (final task in tasks)
        task.id: (bucketId: 21, position: task.id.toDouble()),
    },
    loadedAt: sweepNow,
  );
  return data;
}

/// The sheets the sweep has no scenario for.
final _otherSheets = <(String, Future<void> Function(BuildContext), Type)>[
  (
    'the share sheet',
    (context) => showShareSheet(
      context,
      share: const IncomingShare(subject: 'A page', text: 'A long read'),
    ),
    ShareSheet,
  ),
  (
    'the Quick Add help',
    (context) => showQuickAddHelp(
      context,
      mode: QuickAddMagicMode.vikunja,
      prefixes: quickAddPrefixes(QuickAddMagicMode.vikunja)!,
      now: sweepNow,
    ),
    QuickAddHelpSheet,
  ),
  (
    "a link's account picker",
    (context) => pickAccount(
      context,
      ProviderScope.containerOf(context).read(accountsProvider).value!.accounts,
    ),
    AccountPickerSheet,
  ),
  (
    'the question about a shared link',
    (context) => askToOpenSharedLink(
      context,
      link: ParsedLinkShareUrl(
        base: Uri.parse('https://vikunja.example'),
        hash: 'abc',
      ),
      offerNewTask: true,
    ),
    OpenSharedLinkSheet,
  ),
];

void main() {
  const both = TargetPlatformVariant(bothPlatforms);

  group('ends above the navigation bar:', () {
    for (final scenario in sweepSuites.values.expand((suite) => suite)) {
      Future<void> open(WidgetTester tester, Size size) async {
        final l10n = lookupAppLocalizations(const Locale('en'));
        Future<void> settle() async {
          if (scenario.settle) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));
          }
        }

        final phone = size == phoneSize;
        phone
            ? usePhoneSurface(tester, logicalSize: size)
            : useWindow(tester, size);
        _showBar(tester);
        await scenario.setUp(tester, l10n);
        await scenario.navigate?.call(tester, l10n);
        await settle();
        if (!scenario.settle) {
          await pumpUntil(tester, scenario.expectScreen(l10n));
        }
        expect(scenario.expectScreen(l10n), findsOneWidget);
        await _expectClearOfBar(tester, settle: settle);

        if (phone) {
          usePhoneSurface(tester, logicalSize: _lowPhone);
          await settle();
          await _expectClearOfBar(tester, settle: settle);
        }
        await scenario.tearDown?.call(tester, l10n);
      }

      if (scenario.surfaces.contains(SweepSurface.phone)) {
        testWidgets(
          scenario.title,
          (tester) => open(tester, phoneSize),
          variant: TargetPlatformVariant(scenario.platforms),
        );
      }
      // Beside the rail no tab bar keeps the room free.
      if (scenario.surfaces.contains(SweepSurface.tabletLandscape) &&
          scenario.platforms.contains(TargetPlatform.android)) {
        testWidgets(
          '${scenario.title}, on a tablet',
          (tester) => open(tester, androidTabletLandscape),
          variant: TargetPlatformVariant.only(TargetPlatform.android),
        );
      }
    }

    for (final (name, open, sheet) in _otherSheets) {
      testWidgets(name, (tester) async {
        usePhoneSurface(tester, logicalSize: _lowPhone);
        _showBar(tester);
        await pumpSweepApp(tester);
        unawaited(open(tester.element(find.byType(Scaffold).first)));
        await tester.pumpAndSettle();
        expect(find.byType(sheet), findsOneWidget);

        await _expectClearOfBar(tester);
      }, variant: both);
    }

    // Without the right to add tasks no button keeps the room free either.
    for (final (name, viewId, body) in [
      ('board', kanbanViewId, ProjectBoard),
      ('timeline', ganttViewId, TimelineChart),
    ]) {
      testWidgets('a read-only $name on a tablet', (tester) async {
        useWindow(tester, androidTabletLandscape);
        _showBar(tester);
        await pumpSweepApp(tester, data: _readOnlyData());
        goTo(tester, AppRoutes.project(workProjectId, viewId: viewId));
        await tester.pumpAndSettle();
        expect(find.byType(body), findsOneWidget);

        await _expectClearOfBar(tester);
      }, variant: both);
    }
  });
}
