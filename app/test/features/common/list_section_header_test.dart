import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/theme/app_theme.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';

import '../../helpers/large_screens.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/real_fonts.dart';
import '../../helpers/text_lines.dart';

double _trailingCap(WidgetTester tester, String trailing) => tester
    .renderObject<RenderParagraph>(find.text(trailing))
    .constraints
    .maxWidth;

Widget _card() => const SectionCard(
  title: 'Alerts',
  trailing: Text('Only on this device'),
  children: [ListTile(title: Text('Reminders'))],
);

void main() {
  var robotoLoaded = false;
  setUpAll(() async => robotoLoaded = await loadRoboto());

  testWidgets("a section header's trailing text takes at most 40 % of the "
      "header's own width: the phone's width on a phone", (tester) async {
    useWindow(tester, androidPhone);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ListView(children: [_card()])),
      ),
    );

    expect(_trailingCap(tester, 'Only on this device'), 144);
  });

  testWidgets("and the band's width in a capped list on a tablet", (
    tester,
  ) async {
    useWindow(tester, androidTabletLandscape);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReadableWidth.builder(
            maxWidth: ReadableWidth.list,
            builder: (context, width, inset) => ListView(
              padding: EdgeInsets.symmetric(horizontal: inset),
              children: [_card()],
            ),
          ),
        ),
      ),
    );

    expect(_trailingCap(tester, 'Only on this device'), 336);
  });

  Future<void> pumpHeader(
    WidgetTester tester, {
    required double width,
    required double scale,
    required String title,
    String? trailing,
    Widget? action,
    TextDirection direction = TextDirection.ltr,
  }) async {
    usePhoneSurface(tester, logicalSize: Size(width, 740));
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: ListView(
              children: [
                ListSectionHeader(
                  title: title,
                  trailing: trailing == null ? null : Text(trailing),
                  count: action == null ? null : 3,
                  countLabel: action == null ? null : de.sectionTaskCount(3),
                  action: action,
                  padding: SectionCard.headerPadding,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The words of [text] that its lines break inside.
  List<String> brokenWords(WidgetTester tester, String text) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
    return [
      for (final word in RegExp(r'\S+').allMatches(text))
        if ({
              for (final box in paragraph.getBoxesForSelection(
                TextSelection(baseOffset: word.start, extentOffset: word.end),
              ))
                box.top,
            }.length >
            1)
          word[0]!,
    ];
  }

  void expectHeading(WidgetTester tester, String title, String? heardAfter) {
    final data = tester.getSemantics(find.text(title)).getSemanticsData();
    expect(data.flagsCollection.isHeader, isTrue, reason: title);
    expect(data.headingLevel, 2, reason: title);
    expect(
      data.label,
      heardAfter == null ? title : '$title\n$heardAfter',
      reason: title,
    );
  }

  bool shrunk(WidgetTester tester) => find
      .descendant(
        of: find.byType(ListSectionHeader),
        matching: find.byType(FittedBox),
      )
      .evaluate()
      .isNotEmpty;

  /// [title] at full size where its longest word fits the header's line,
  /// else shrunk only until that word fills the line; inside the line
  /// either way.
  void expectFitsLine(WidgetTester tester, String title) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
    final header = tester.getRect(find.byType(ListSectionHeader));
    final line = header.width - SectionCard.headerPadding.horizontal;
    final longestWord = paragraph
        .getMinIntrinsicWidth(double.infinity)
        .ceilToDouble();
    final drawn = tester.getRect(find.text(title));
    if (longestWord <= line) {
      expect(shrunk(tester), isFalse, reason: title);
      expect(drawn.width, closeTo(paragraph.size.width, 0.01), reason: title);
    } else {
      expect(drawn.width, closeTo(line, 0.5), reason: title);
    }
    expect(
      drawn.left,
      greaterThanOrEqualTo(header.left + SectionCard.headerPadding.start - 0.5),
      reason: title,
    );
    expect(
      drawn.right,
      lessThanOrEqualTo(header.right - SectionCard.headerPadding.end + 0.5),
      reason: title,
    );
  }

  bool markBelow(WidgetTester tester, String title, String mark) =>
      tester.getTopLeft(find.text(mark)).dy >=
      tester.getBottomLeft(find.text(title)).dy;

  /// Each line of [mark] below [title] starts where the title does.
  void expectStartsBelow(WidgetTester tester, String title, String mark) {
    expect(markBelow(tester, title, mark), isTrue, reason: title);
    final titleStart = lineStarts(tester, find.text(title)).first;
    for (final start in lineStarts(tester, find.text(mark))) {
      expect(start, closeTo(titleStart, 0.5), reason: title);
    }
  }

  /// [mark] on one line at the end of [title]'s line.
  void expectBeside(WidgetTester tester, String title, String mark) {
    final header = tester.getRect(find.byType(ListSectionHeader));
    final end = tester.getRect(find.text(mark));
    expect(lineStarts(tester, find.text(mark)), hasLength(1), reason: title);
    expect(
      end.center.dy,
      closeTo(tester.getCenter(find.text(title)).dy, 0.5),
      reason: title,
    );
    final rtl =
        tester.renderObject<RenderParagraph>(find.text(mark)).textDirection ==
        TextDirection.rtl;
    expect(
      rtl ? end.left : end.right,
      rtl
          ? header.left + SectionCard.headerPadding.end
          : header.right - SectionCard.headerPadding.end,
      reason: title,
    );
  }

  // The German titles of the Account tab's sections kept on the device; at
  // 312 % "Benachrichtigungen" alone is wider than the line on a phone,
  // "Startbildschirm" too on the 320 pt iPhone SE.
  final germanTitles = [
    de.widgetsHeading,
    de.notificationsHeading,
    de.privacyTitle,
    de.appearanceHeading,
  ];
  for (final scale in const [2.0, 3.12]) {
    for (final width in const [412.0, 360.0, 320.0]) {
      testWidgets('at ${(scale * 100).round()} % on a ${width.round()} dp '
          'phone no word of a German title or its mark breaks inside: the '
          'title shrinks only where its longest word is wider than the line, '
          'and the mark stays beside the title or starts a line below it', (
        tester,
      ) async {
        if (!robotoLoaded) {
          markTestSkipped("the Flutter SDK's Roboto is needed to measure");
          return;
        }
        final semantics = tester.ensureSemantics();
        final mark = de.onThisDeviceHeading;
        for (final title in germanTitles) {
          await pumpHeader(
            tester,
            width: width,
            scale: scale,
            title: title,
            trailing: mark,
          );

          expect(brokenWords(tester, title), isEmpty, reason: title);
          expect(brokenWords(tester, mark), isEmpty, reason: title);
          expectFitsLine(tester, title);
          if (markBelow(tester, title, mark)) {
            expectStartsBelow(tester, title, mark);
          } else {
            expectBeside(tester, title, mark);
          }
          expectHeading(tester, title, mark);

          await pumpHeader(tester, width: width, scale: scale, title: title);

          expect(brokenWords(tester, title), isEmpty, reason: title);
          expectFitsLine(tester, title);
          expectHeading(tester, title, null);

          await pumpHeader(
            tester,
            width: width,
            scale: scale,
            title: title,
            action: TextButton(
              onPressed: () {},
              child: Text(de.overdueReschedule),
            ),
          );

          expect(brokenWords(tester, title), isEmpty, reason: title);
          expectFitsLine(tester, title);
          expectHeading(tester, title, de.sectionTaskCount(3));
        }
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }
  }

  for (final direction in TextDirection.values) {
    testWidgets('at 312 % "Benachrichtigungen" is wider than the line on a '
        '412, a 360 and a 320 dp phone, so it shrinks just until it fills '
        'the line, and the mark starts a line below it where the title '
        'starts (${direction.name})', (tester) async {
      if (!robotoLoaded) {
        markTestSkipped("the Flutter SDK's Roboto is needed to measure");
        return;
      }
      final semantics = tester.ensureSemantics();
      final title = de.notificationsHeading;
      final mark = de.onThisDeviceHeading;
      for (final width in const [412.0, 360.0, 320.0]) {
        await pumpHeader(
          tester,
          width: width,
          scale: 3.12,
          title: title,
          trailing: mark,
          direction: direction,
        );

        expect(shrunk(tester), isTrue, reason: '$width');
        expect(
          tester.getRect(find.text(title)).width,
          closeTo(width - SectionCard.headerPadding.horizontal, 0.5),
          reason: '$width',
        );
        expect(lineStarts(tester, find.text(title)), hasLength(1));
        expect(brokenWords(tester, title), isEmpty);
        expectStartsBelow(tester, title, mark);
        expectHeading(tester, title, mark);
      }
      semantics.dispose();
    });
  }

  testWidgets('a title that starts or stops shrinking as the text size '
      'changes is still heard before its mark', (tester) async {
    if (!robotoLoaded) {
      markTestSkipped("the Flutter SDK's Roboto is needed to measure");
      return;
    }
    final semantics = tester.ensureSemantics();
    for (final scale in const [2.0, 3.12, 2.0]) {
      await pumpHeader(
        tester,
        width: 412,
        scale: scale,
        title: de.notificationsHeading,
        trailing: de.onThisDeviceHeading,
      );

      expect(shrunk(tester), scale > 2);
      expectHeading(tester, de.notificationsHeading, de.onThisDeviceHeading);
    }
    semantics.dispose();
  });

  testWidgets('where its longest word fits the line, as every German title '
      'does at 200 % on a phone, a title is drawn at full size: alone, with '
      'a mark and with an action', (tester) async {
    if (!robotoLoaded) {
      markTestSkipped("the Flutter SDK's Roboto is needed to measure");
      return;
    }
    for (final width in const [412.0, 360.0, 320.0]) {
      for (final title in germanTitles) {
        for (final (mark, action) in [
          (null, null),
          (de.onThisDeviceHeading, null),
          (
            null,
            TextButton(onPressed: () {}, child: Text(de.overdueReschedule)),
          ),
        ]) {
          await pumpHeader(
            tester,
            width: width,
            scale: 2,
            title: title,
            trailing: mark,
            action: action,
          );
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(title),
          );
          final drawn = tester.getRect(find.text(title));

          expect(shrunk(tester), isFalse, reason: '$title at $width');
          expect(
            drawn.width,
            closeTo(paragraph.size.width, 0.01),
            reason: '$title at $width',
          );
          expect(
            drawn.height,
            closeTo(paragraph.size.height, 0.01),
            reason: '$title at $width',
          );
        }
      }
    }
  });

  testWidgets('at 200 % "Benachrichtigungen" leaves no room beside it on a '
      '412 or a 360 dp phone, so the mark goes below', (tester) async {
    if (!robotoLoaded) {
      markTestSkipped("the Flutter SDK's Roboto is needed to measure");
      return;
    }
    for (final width in const [412.0, 360.0]) {
      await pumpHeader(
        tester,
        width: width,
        scale: 2,
        title: de.notificationsHeading,
        trailing: de.onThisDeviceHeading,
      );

      expectStartsBelow(
        tester,
        de.notificationsHeading,
        de.onThisDeviceHeading,
      );
    }
  });

  testWidgets('where the title fits beside it, the mark stays at the end of '
      "the title's line, on one line in its share of the width", (
    tester,
  ) async {
    if (!robotoLoaded) {
      markTestSkipped("the Flutter SDK's Roboto is needed to measure");
      return;
    }
    final semantics = tester.ensureSemantics();
    for (final (width, scale, title, mark, direction) in [
      (
        360.0,
        1.0,
        de.notificationsHeading,
        de.onThisDeviceHeading,
        TextDirection.ltr,
      ),
      (
        412.0,
        1.5,
        de.notificationsHeading,
        de.onThisDeviceHeading,
        TextDirection.ltr,
      ),
      (
        412.0,
        2.0,
        en.notificationsHeading,
        en.onThisDeviceHeading,
        TextDirection.ltr,
      ),
      (
        360.0,
        1.0,
        de.notificationsHeading,
        de.onThisDeviceHeading,
        TextDirection.rtl,
      ),
    ]) {
      await pumpHeader(
        tester,
        width: width,
        scale: scale,
        title: title,
        trailing: mark,
        direction: direction,
      );
      final header = tester.getRect(find.byType(ListSectionHeader));

      expectBeside(tester, title, mark);
      expect(
        tester.getSize(find.text(mark)).width,
        lessThanOrEqualTo(header.width * 0.4),
        reason: title,
      );
      expect(brokenWords(tester, title), isEmpty, reason: title);
      expectHeading(tester, title, mark);
    }
    semantics.dispose();
  });

  testWidgets('a mark that needs more than its share of the width on one line '
      'goes below the title instead of wrapping beside it', (tester) async {
    if (!robotoLoaded) {
      markTestSkipped("the Flutter SDK's Roboto is needed to measure");
      return;
    }
    final semantics = tester.ensureSemantics();
    final mark = de.onThisDeviceHeading;
    for (final scale in const [1.75, 2.0]) {
      await pumpHeader(
        tester,
        width: 412,
        scale: scale,
        title: de.appearanceHeading,
        trailing: mark,
      );

      expectStartsBelow(tester, de.appearanceHeading, mark);
      expect(lineStarts(tester, find.text(mark)), hasLength(1));
      expectHeading(tester, de.appearanceHeading, mark);
    }
    semantics.dispose();
  });

  for (final direction in TextDirection.values) {
    testWidgets('on the 320 pt iPhone SE at 312 %, the mark wraps below the '
        'title, each of its lines starting where the title does '
        '(${direction.name})', (tester) async {
      if (!robotoLoaded) {
        markTestSkipped("the Flutter SDK's Roboto is needed to measure");
        return;
      }
      final semantics = tester.ensureSemantics();
      for (final title in [de.widgetsHeading, de.appearanceHeading]) {
        await pumpHeader(
          tester,
          width: 320,
          scale: 3.12,
          title: title,
          trailing: de.onThisDeviceHeading,
          direction: direction,
        );
        final mark = find.text(de.onThisDeviceHeading);

        expect(lineStarts(tester, mark), hasLength(2), reason: title);
        expectStartsBelow(tester, title, de.onThisDeviceHeading);
        expect(brokenWords(tester, de.onThisDeviceHeading), isEmpty);
        expectHeading(tester, title, de.onThisDeviceHeading);
      }
      semantics.dispose();
    });
  }
}
