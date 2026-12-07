import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/features/common/presentation/avatar_stack.dart';
import 'package:vikunja_mobile/features/common/presentation/count_badge.dart';
import 'package:vikunja_mobile/features/common/presentation/initials_avatar.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/project_icon.dart';
import 'package:vikunja_mobile/features/common/presentation/search_pill.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/common/presentation/settings_section.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/overview/motd_card.dart';
import 'package:vikunja_mobile/features/tasks/presentation/selected_task_highlight.dart';
import 'package:vikunja_mobile/features/upcoming/presentation/timeline_day.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/text_lines.dart';

void main() {
  Future<ColorScheme> pump(WidgetTester tester, Widget body) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeAccountIdProvider.overrideWithValue(null)],
        child: MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appSupportedLocales,
          home: Scaffold(body: body),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
  }

  Material materialOf(WidgetTester tester, String text) => tester.widget(
    find.ancestor(of: find.text(text), matching: find.byType(Material)).first,
  );

  group('section card', () {
    testWidgets('puts the rows on one rounded card with dividers between '
        'them, under the header', (tester) async {
      final colors = await pump(
        tester,
        ListView(
          children: const [
            SectionCard(
              title: 'Today',
              trailing: Text('1 of 3 done'),
              children: [Text('One'), Text('Two'), Text('Three')],
            ),
          ],
        ),
      );

      expect(
        tester.widget<ListSectionHeader>(find.byType(ListSectionHeader)).title,
        'Today',
      );
      expect(find.text('1 of 3 done'), findsOneWidget);
      for (final row in ['One', 'Two', 'Three']) {
        expect(materialOf(tester, row).color, colors.surfaceContainerLow);
      }
      BorderRadius radiusOf(String row) =>
          (materialOf(tester, row).shape! as RoundedRectangleBorder)
                  .borderRadius
              as BorderRadius;
      expect(radiusOf('One').topLeft, SectionCardItem.radius);
      expect(radiusOf('One').bottomLeft, Radius.zero);
      expect(radiusOf('Two'), BorderRadius.zero);
      expect(radiusOf('Three').bottomRight, SectionCardItem.radius);
      expect(find.byType(Divider), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.text('One')).dx,
        tester.getTopLeft(find.byType(SectionCardItem).first).dx,
      );
    });

    testWidgets('a single row is rounded at both ends, without a divider', (
      tester,
    ) async {
      await pump(
        tester,
        ListView(
          children: const [
            SectionCard(children: [Text('Only')]),
          ],
        ),
      );

      final shape = materialOf(tester, 'Only').shape! as RoundedRectangleBorder;
      expect(
        shape.borderRadius,
        const BorderRadius.all(SectionCardItem.radius),
      );
      expect(find.byType(Divider), findsNothing);
      expect(find.byType(ListSectionHeader), findsNothing);
    });

    testWidgets('a row that stops or starts being the last keeps its state', (
      tester,
    ) async {
      Widget card(List<String> rows) => ListView(
        children: [
          SectionCard(
            children: [
              for (final row in rows) _StatefulRow(row, key: ValueKey(row)),
            ],
          ),
        ],
      );
      Widget sliverCard(List<String> rows) => CustomScrollView(
        slivers: [
          SliverSectionCard(
            itemCount: rows.length,
            itemBuilder: (context, index) =>
                _StatefulRow(rows[index], key: ValueKey(rows[index])),
          ),
        ],
      );
      for (final build in [card, sliverCard]) {
        await pump(tester, build(['One']));
        final state = tester.state(find.byType(_StatefulRow));

        await pump(tester, build(['One', 'Two']));
        expect(find.byType(Divider), findsOneWidget);
        expect(tester.state(find.byType(_StatefulRow).first), same(state));

        await pump(tester, build(['One']));
        expect(find.byType(Divider), findsNothing);
        expect(tester.state(find.byType(_StatefulRow)), same(state));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the sliver variant builds its rows lazily', (tester) async {
      final built = <int>{};
      usePhoneSurface(tester);
      await pump(
        tester,
        CustomScrollView(
          slivers: [
            SliverSectionCard(
              title: 'Later',
              count: 200,
              itemCount: 200,
              itemBuilder: (context, index) {
                built.add(index);
                return SizedBox(height: 56, child: Text('Row $index'));
              },
            ),
          ],
        ),
      );

      expect(
        tester.widget<ListSectionHeader>(find.byType(ListSectionHeader)).count,
        200,
      );
      expect(find.text('200'), findsOneWidget);
      expect(built.length, lessThan(40));
      final first =
          materialOf(tester, 'Row 0').shape! as RoundedRectangleBorder;
      expect(
        (first.borderRadius as BorderRadius).topLeft,
        SectionCardItem.radius,
      );
    });
  });

  group('settings section', () {
    Material cardOf(WidgetTester tester, String text) => tester.widget(
      find.ancestor(of: find.text(text), matching: find.byType(Material)).first,
    );

    testWidgets('is drawn like a section card: the header, then its tiles on '
        'one rounded card', (tester) async {
      final colors = await pump(
        tester,
        ListView(
          children: const [
            SectionCard(title: 'Privacy', children: [Text('Lock')]),
            SettingsSection(
              title: 'Appearance',
              trailing: Text('On this device'),
              children: [
                ListTile(title: Text('Theme')),
                ListTile(title: Text('Language')),
              ],
            ),
          ],
        ),
      );

      final card = cardOf(tester, 'Theme');
      expect(identical(card, cardOf(tester, 'Language')), isTrue);
      expect(card.color, colors.surfaceContainerLow);
      expect(card.clipBehavior, Clip.antiAlias);
      expect(
        card.shape,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(SectionCardItem.radius),
        ),
      );
      expect(
        tester.widget<Text>(find.text('Appearance')).style?.color,
        colors.primary,
      );
      expect(find.text('On this device'), findsOneWidget);
      double left(String text) => tester.getTopLeft(find.text(text)).dx;
      expect(left('Appearance'), left('Privacy'));
      Rect rectOf(String text) => tester.getRect(
        find
            .ancestor(of: find.text(text), matching: find.byType(Material))
            .first,
      );
      expect(rectOf('Theme').left, rectOf('Lock').left);
      expect(rectOf('Theme').width, rectOf('Lock').width);
      expect(find.byType(Divider), findsNothing);
    });

    testWidgets('draws an inset divider only between rows that take up '
        'space', (tester) async {
      final colors = await pump(
        tester,
        const Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 300,
            child: SettingsSection(
              title: 'Sync',
              children: [
                SizedBox.shrink(),
                SizedBox(height: 40, child: Text('One')),
                SizedBox.shrink(),
                SizedBox(height: 40, child: Text('Two')),
                SizedBox.shrink(),
              ],
            ),
          ),
        ),
      );

      final one = tester.getRect(find.text('One'));
      final two = tester.getRect(find.text('Two'));
      expect(two.top - one.bottom, 1);
      final card = tester.getRect(
        find
            .ancestor(of: find.text('One'), matching: find.byType(Material))
            .first,
      );
      expect(one.top, card.top);
      expect(two.bottom, card.bottom);
      expect(card.width, 300 - 32);

      final rows = find.ancestor(
        of: find.text('One'),
        matching: find.byWidgetPredicate(
          (widget) => '${widget.runtimeType}' == '_DividedRows',
        ),
      );
      expect(
        rows,
        paints..rect(
          rect: Rect.fromLTWH(16, one.bottom - card.top, 300 - 32 - 32, 1),
          color: colors.outlineVariant.withValues(alpha: 0.7),
        ),
      );
      expect(
        rows,
        isNot(
          paints
            ..rect()
            ..rect(),
        ),
      );
    });

    testWidgets('with every row empty, draws no divider', (tester) async {
      await pump(
        tester,
        const SettingsSection(
          title: 'Sync',
          children: [SizedBox.shrink(), SizedBox.shrink()],
        ),
      );

      final rows = find.descendant(
        of: find.byType(SettingsSection),
        matching: find.byWidgetPredicate(
          (widget) => '${widget.runtimeType}' == '_DividedRows',
        ),
      );
      expect(tester.getSize(rows).height, 0);
      expect(rows, isNot(paints..rect()));
    });

    testWidgets('a row tapped inside the card gets the tap', (tester) async {
      var taps = 0;
      await pump(
        tester,
        ListView(
          children: [
            SettingsSection(
              title: 'Accounts',
              children: [
                const SizedBox.shrink(),
                ListTile(title: const Text('Add account'), onTap: () => taps++),
              ],
            ),
          ],
        ),
      );

      await tester.tap(find.text('Add account'));
      expect(taps, 1);
    });
  });

  group('a heading stays a node of its own before a single tappable row, '
      'which reads after it', () {
    Widget tile() => ListTile(title: const Text('Add account'), onTap: () {});
    final sections = <String, (Widget, String)>{
      'settings section': (
        SettingsSection(title: 'Accounts', children: [tile()]),
        'Accounts',
      ),
      'section card': (
        SectionCard(title: 'Accounts', children: [tile()]),
        'Accounts',
      ),
      'Upcoming day': (
        TimelineDayHead(
          day: DateTime(2026, 10, 10),
          title: 'Accounts',
          today: false,
          count: 1,
          firstRow: tile(),
        ),
        'Accounts\n${en.sectionTaskCount(1)}',
      ),
    };
    for (final MapEntry(key: name, value: (section, heading))
        in sections.entries) {
      testWidgets(name, (tester) async {
        await pump(tester, ListView(children: [section]));

        final nodes = _visitedNodes(tester);
        final at = nodes.indexWhere((node) => node.label == heading);
        expect(at, isNonNegative, reason: '$nodes');
        expect(nodes[at].headingLevel, 2);
        expect(nodes[at].hasAction(SemanticsAction.tap), isFalse);
        expect(nodes[at + 1].label, 'Add account');
        expect(nodes[at + 1].hasAction(SemanticsAction.tap), isTrue);
        expect(nodes[at + 1].headingLevel, 0);
      });
    }

    testWidgets("the server's message, which can be selected", (tester) async {
      await pump(
        tester,
        ListView(children: const [MotdCard(message: 'Down tonight')]),
      );

      final nodes = _visitedNodes(tester);
      final heading = nodes.singleWhere((node) => node.headingLevel > 0);
      expect(heading.label, en.motdHeading);
      expect(heading.hasAction(SemanticsAction.tap), isFalse);
      expect(heading.hasAction(SemanticsAction.longPress), isFalse);
      final message = nodes.indexWhere(
        (node) => '${node.label}${node.value}'.contains('Down tonight'),
      );
      expect(nodes.indexOf(heading), lessThan(message));
    });
  });

  testWidgets('both section cards hand the spoken count to their header', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(
      tester,
      CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(
            child: SectionCard(
              title: 'Today',
              count: 1,
              countLabel: '1 task',
              children: [Text('One')],
            ),
          ),
          SliverSectionCard(
            title: 'Overdue',
            count: 2,
            countLabel: '2 tasks',
            action: TextButton(
              onPressed: () {},
              child: const Text('Reschedule'),
            ),
            itemCount: 2,
            itemBuilder: (context, index) => Text('Late $index'),
          ),
        ],
      ),
    );

    expect(
      tester.getSemantics(find.text('Today')),
      isSemantics(isHeader: true, label: 'Today\n1 task'),
    );
    expect(
      tester.getSemantics(find.text('Overdue')),
      isSemantics(isHeader: true, label: 'Overdue\n2 tasks'),
    );
    semantics.dispose();
  });

  testWidgets('a section header is a header with its count', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, const ListSectionHeader(title: 'Overdue', count: 3));

    expect(
      tester.getSemantics(find.text('Overdue')),
      isSemantics(isHeader: true, label: 'Overdue\n3'),
    );
    semantics.dispose();
  });

  testWidgets('a section header with an action reads its count with the '
      'heading, and its title sits level with the action and where the '
      "other headers' titles sit", (tester) async {
    final semantics = tester.ensureSemantics();
    const padding = EdgeInsetsDirectional.fromSTEB(20, 16, 20, 4);
    await pump(
      tester,
      Column(
        children: [
          const ListSectionHeader(
            title: 'Today',
            count: 2,
            countLabel: '2 tasks',
            padding: padding,
          ),
          ListSectionHeader(
            title: 'Overdue',
            count: 3,
            countLabel: '3 tasks',
            action: TextButton(
              onPressed: () {},
              child: const Text('Reschedule'),
            ),
            padding: padding,
          ),
          ListSectionHeader(
            title: 'Later',
            count: 4,
            action: TextButton(onPressed: () {}, child: const Text('Move')),
            padding: padding,
          ),
        ],
      ),
    );

    expect(
      tester.getSemantics(find.text('Today')),
      isSemantics(isHeader: true, label: 'Today\n2 tasks'),
    );
    expect(
      tester.getSemantics(find.text('Overdue')),
      isSemantics(isHeader: true, label: 'Overdue\n3 tasks'),
    );
    expect(
      tester.getSemantics(find.text('Later')),
      isSemantics(isHeader: true, label: 'Later\n4'),
    );
    final labels = [for (final node in _visitedNodes(tester)) node.label];
    expect(labels, isNot(contains('3')));
    expect(labels, isNot(contains('4')));

    double titleFromTop(String title) =>
        tester.getCenter(find.text(title)).dy -
        tester.getTopLeft(find.widgetWithText(ListSectionHeader, title)).dy;
    expect(
      tester.getCenter(find.text('Overdue')).dy,
      closeTo(tester.getCenter(find.text('Reschedule')).dy, 0.5),
    );
    expect(titleFromTop('Overdue'), closeTo(titleFromTop('Today'), 0.5));
    expect(
      tester.getSize(find.widgetWithText(ListSectionHeader, 'Overdue')).height,
      lessThanOrEqualTo(
        tester.getSize(find.widgetWithText(ListSectionHeader, 'Today')).height +
            4,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a section header whose action wraps below the title keeps '
      "its title where the other headers' titles sit", (tester) async {
    const padding = EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4);
    await pump(
      tester,
      Align(
        alignment: AlignmentDirectional.topStart,
        child: SizedBox(
          width: 220,
          child: Column(
            children: [
              const ListSectionHeader(
                title: 'Today',
                count: 2,
                padding: padding,
              ),
              ListSectionHeader(
                title: 'Overdue',
                count: 3,
                action: TextButton(
                  onPressed: () {},
                  child: const Text('Reschedule all of them'),
                ),
                padding: padding,
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      tester.getTopLeft(find.text('Reschedule all of them')).dy,
      greaterThan(tester.getBottomLeft(find.text('Overdue')).dy),
    );
    double titleFromTop(String title) =>
        tester.getCenter(find.text(title)).dy -
        tester.getTopLeft(find.widgetWithText(ListSectionHeader, title)).dy;
    expect(titleFromTop('Overdue'), closeTo(titleFromTop('Today'), 0.5));
  });

  testWidgets('a section header takes another title colour, and a long '
      'trailing text goes below the title in large text instead of crowding '
      'it', (tester) async {
    usePhoneSurface(tester, logicalSize: const Size(320, 640));
    useAccessibilityExtremes(tester);
    final colors = await pump(
      tester,
      const Column(
        children: [
          ListSectionHeader(
            title: 'Overdue',
            count: 3,
            color: Color(0xFFB00020),
          ),
          ListSectionHeader(
            title: 'Notifications',
            trailing: Text('Only on this device, not your account'),
          ),
        ],
      ),
    );

    expect(
      tester.widget<Text>(find.text('Overdue')).style?.color,
      const Color(0xFFB00020),
    );
    expect(
      tester.widget<Text>(find.text('Notifications')).style?.color,
      colors.primary,
    );
    const mark = 'Only on this device, not your account';
    expect(
      tester.getTopLeft(find.text(mark)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Notifications')).dy),
    );
    final lines = lineStarts(tester, find.text(mark));
    expect(lines, hasLength(greaterThan(1)));
    final titleStart = lineStarts(tester, find.text('Notifications')).first;
    for (final start in lines) {
      expect(start, closeTo(titleStart, 0.5));
    }
    expect(tester.takeException(), isNull);
  });

  group('count badge', () {
    testWidgets('shows the count and the limit, in the error colours once '
        'over it', (tester) async {
      final colors = await pump(
        tester,
        const Column(
          children: [
            CountBadge(count: 3),
            CountBadge(count: 3, limit: 5),
            CountBadge(count: 6, limit: 5),
            CountBadge(count: 5, limit: 5, alert: true),
          ],
        ),
      );

      Color? fillOf(String text) {
        final badge = tester.widget<DecoratedBox>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        return (badge.decoration as ShapeDecoration).color;
      }

      expect(fillOf('3'), colors.secondaryContainer);
      expect(fillOf('3/5'), colors.secondaryContainer);
      expect(fillOf('6/5'), colors.error);
      expect(fillOf('5/5'), colors.error);
    });

    testWidgets('reads its label to screen readers', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(
        tester,
        const CountBadge(count: 2, limit: 4, semanticsLabel: '2 of 4 tasks'),
      );

      expect(find.bySemanticsLabel('2 of 4 tasks'), findsOneWidget);
      semantics.dispose();
    });
  });

  testWidgets('the search pill opens on a tap and keeps its trailing '
      'button apart', (tester) async {
    final semantics = tester.ensureSemantics();
    var opened = 0;
    var avatar = 0;
    await pump(
      tester,
      SearchPill(
        hint: 'Search tasks',
        onTap: () => opened++,
        trailing: IconButton(
          tooltip: 'Accounts',
          onPressed: () => avatar++,
          icon: const Icon(Icons.person),
        ),
      ),
    );

    expect(tester.getSize(find.byType(SearchPill)).height, 56);
    expect(
      tester.getSemantics(find.text('Search tasks')),
      isSemantics(isButton: true, label: 'Search tasks', hasTapAction: true),
    );
    await tester.tap(find.text('Search tasks'));
    await tester.tap(find.byTooltip('Accounts'));
    expect((opened, avatar), (1, 1));
    semantics.dispose();
  });

  testWidgets("a project's icon is a folder in its colour, muted without "
      'one, at the given size; only decoration', (tester) async {
    final colors = await pump(
      tester,
      const Row(
        children: [
          ProjectIcon(hexColor: '#1973ff', size: 14),
          ProjectIcon(hexColor: ''),
          ProjectIcon(hexColor: 'nonsense'),
        ],
      ),
    );

    final icons = tester.widgetList<Icon>(find.byType(Icon)).toList();
    expect(icons.map((icon) => icon.icon), everyElement(Icons.folder_outlined));
    expect(icons.map((icon) => icon.color), [
      const Color(0xFF1973FF),
      colors.onSurfaceVariant,
      colors.onSurfaceVariant,
    ]);
    expect(tester.getSize(find.byType(Icon).first), const Size.square(14));
    expect(tester.getSize(find.byType(Icon).at(1)), const Size.square(24));
    expect(icons.map((icon) => icon.semanticLabel), everyElement(isNull));
  });

  group('avatar stack', () {
    const people = [
      User(id: 1, username: 'anna', name: 'Anna'),
      User(id: 2, username: 'ben'),
      User(id: 3, username: 'cleo', name: 'Cleo'),
      User(id: 4, username: 'dan', name: 'Dan'),
      User(id: 5, username: 'eve', name: 'Eve'),
    ];

    testWidgets('overlaps up to three avatars and counts the rest', (
      tester,
    ) async {
      await pump(tester, const Center(child: AvatarStack(users: people)));

      expect(find.byType(InitialsAvatar), findsNWidgets(3));
      expect(find.text(en.taskMoreAssignees(2)), findsOneWidget);
      expect(
        tester.getSize(find.byType(AvatarStack)).width,
        AvatarStack.widthOf(people.length),
      );
      expect(AvatarStack.widthOf(1), 24);
      expect(AvatarStack.widthOf(2), 42);
      expect(AvatarStack.widthOf(5), 78);
      expect(AvatarStack.widthOf(0), 0);
    });

    testWidgets("the ring takes the card's colour, and the tint of a "
        'selected row on it', (tester) async {
      Future<(Color, ColorScheme)> ringOn({required bool selected}) async {
        final colors = await pump(
          tester,
          Builder(
            builder: (context) => Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: SelectedTaskHighlight(
                selected: selected,
                child: const Center(child: AvatarStack(users: people)),
              ),
            ),
          ),
        );
        final rings = {
          for (final box in tester.widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(AvatarStack),
              matching: find.byType(DecoratedBox),
            ),
          ))
            if (box.position == DecorationPosition.foreground)
              (box.decoration as BoxDecoration).border!.top.color,
        };
        return (rings.single, colors);
      }

      final (unselected, colors) = await ringOn(selected: false);
      expect(unselected, colors.surfaceContainerLow);
      final (selected, _) = await ringOn(selected: true);
      expect(selected, SelectedTaskHighlight.fillOf(colors));
      expect(selected, isNot(colors.surfaceContainerLow));
    });
  });
}

class _StatefulRow extends StatefulWidget {
  const new(this.label, {super.key});

  final String label;

  @override
  State<_StatefulRow> createState() => _StatefulRowState();
}

class _StatefulRowState extends State<_StatefulRow> {
  @override
  Widget build(BuildContext context) => Text(widget.label);
}

/// The nodes with a label or a value that a screen reader visits, in its
/// order.
List<SemanticsData> _visitedNodes(WidgetTester tester) {
  final nodes = <SemanticsData>[];
  void visit(SemanticsNode node) {
    if (node.isMergedIntoParent) return;
    final data = node.getSemanticsData();
    if (data.label.isNotEmpty || data.value.isNotEmpty) nodes.add(data);
    node
        .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
        .forEach(visit);
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return nodes;
}
