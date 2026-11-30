import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/attachments/attachment_images.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/attachment_image_viewer.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/rich_text_view.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/sample_data.dart';
import '../../helpers/sync_fakes.dart';
import '../../helpers/task_details_fakes.dart';

const _anna = User(id: 9, username: 'anna', name: 'Anna');

const photo = RichImage(
  RichAttachmentImage(AttachmentRef(taskId: 5, attachmentId: 3)),
  alt: 'The fence',
);

RichImage attachmentImage(int attachmentId) => RichImage(
  RichAttachmentImage(AttachmentRef(taskId: 5, attachmentId: attachmentId)),
);

const AttachmentPreviewSize xl = AttachmentPreviewSize.extraLarge;
const noPreview = DomainError(422, code: 4038);

final class _Taps {
  final links = <String>[];
  final tasks = <int>[];
  final taskItems = <RichTaskItem>[];
}

void main() {
  late SyncFakes data;

  setUp(() {
    data = SyncFakes();
    data.projects.all = [
      sampleProject(id: 1, title: 'Work', identifier: 'WORK'),
      sampleProject(id: 2, title: 'Home'),
    ];
    data.tasks.all = [
      sampleTask(id: 5, title: 'Pay rent'),
      sampleTask(id: 6, title: 'Paint the fence', projectId: 2, done: true),
    ];
  });

  /// [document] on a page of its own over the signed-in app, with every
  /// provider the views read.
  Future<_Taps> pumpRichText(
    WidgetTester tester,
    List<RichBlock> blocks, {
    int? projectId = 1,
    User? Function(int commentId)? replyAuthorOf,
    bool toggleable = false,
    bool opensLinks = true,
    List<TaskAttachment>? attachments,
    bool settle = true,
  }) async {
    usePhoneSurface(tester, logicalSize: const Size(360, 1600));
    await pumpSignedInApp(tester, sync: data);
    final taps = _Taps();
    containerOf(tester)
        .read(appRouterProvider)
        .routerDelegate
        .navigatorKey
        .currentState!
        .push(
          MaterialPageRoute<void>(
            builder: (context) => Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectionArea(
                  child: RichTextView(
                    document: RichDocument(blocks),
                    onLink: opensLinks ? taps.links.add : null,
                    onTaskLink: taps.tasks.add,
                    onToggleTaskItem: toggleable ? taps.taskItems.add : null,
                    projectId: projectId,
                    replyAuthorOf: replyAuthorOf,
                    attachments: attachments,
                  ),
                ),
              ),
            ),
          ),
        );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // Spinners of images still loading never settle.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    return taps;
  }

  /// The style [text] is painted with: its span's merged over its
  /// paragraph's.
  TextStyle styleOf(WidgetTester tester, String text) {
    for (final paragraph in tester.widgetList<RichText>(
      find.byType(RichText),
    )) {
      TextStyle? found;
      void visit(InlineSpan span, TextStyle inherited) {
        final style = inherited.merge(span.style);
        if (span is TextSpan) {
          if (span.text == text) found = style;
          for (final child in span.children ?? const <InlineSpan>[]) {
            visit(child, style);
          }
        }
      }

      visit(paragraph.text, const TextStyle());
      if (found != null) return found!;
    }
    throw TestFailure('No span with "$text"');
  }

  group('blocks', () {
    testWidgets('paragraphs and headings, headings announced as such', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpRichText(tester, const [
        RichHeading(1, [RichTextRun('Plan')]),
        RichParagraph([RichTextRun('First '), RichTextRun('line')]),
        RichHeading(3, [RichTextRun('Details')]),
      ]);

      expect(find.text('First line'), findsOneWidget);
      expect(
        tester.getSemantics(find.text('Plan')),
        matchesSemantics(label: 'Plan', isHeader: true),
      );
      expect(
        tester.getSemantics(find.text('Details')),
        matchesSemantics(label: 'Details', isHeader: true),
      );
      // The platforms take only the level for a heading.
      expect(
        tester.getSemantics(find.text('Plan')).getSemanticsData().headingLevel,
        1,
      );
      expect(
        tester
            .getSemantics(find.text('Details'))
            .getSemanticsData()
            .headingLevel,
        3,
      );
      semantics.dispose();
    });

    testWidgets('bullet and ordered lists, nested, from their start', (
      tester,
    ) async {
      await pumpRichText(tester, const [
        RichBulletList([
          RichListItem([
            RichParagraph([RichTextRun('Milk')]),
            RichBulletList([
              RichListItem([
                RichParagraph([RichTextRun('Oat')]),
              ]),
            ]),
          ]),
        ]),
        RichOrderedList([
          RichListItem([
            RichParagraph([RichTextRun('Third')]),
          ]),
          RichListItem([
            RichParagraph([RichTextRun('Fourth')]),
          ]),
        ], start: 3),
      ]);

      expect(find.text('•'), findsOneWidget);
      expect(find.text('◦'), findsOneWidget);
      expect(find.text('Oat'), findsOneWidget);
      expect(find.text('3.'), findsOneWidget);
      expect(find.text('4.'), findsOneWidget);
      expect(find.text('Fourth'), findsOneWidget);
    });

    testWidgets('task lists with a toggle: items with a source offset take '
        'taps on their checkbox, one with a link keeps it apart', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      const nested = RichTaskItem(
        checked: false,
        sourceOffset: 120,
        blocks: [
          RichParagraph([RichTextRun('Second coat')]),
        ],
      );
      const withLink = RichTaskItem(
        checked: true,
        sourceOffset: 200,
        blocks: [
          RichParagraph([
            RichTextRun('Ask '),
            RichTextRun('Anna', href: 'https://example.org/anna'),
          ]),
        ],
      );
      final taps = await pumpRichText(tester, toggleable: true, const [
        RichTaskList([
          RichTaskItem(
            checked: false,
            sourceOffset: 10,
            blocks: [
              RichParagraph([RichTextRun('Paint')]),
              RichTaskList([nested]),
            ],
          ),
          withLink,
          RichTaskItem(
            checked: true,
            blocks: [
              RichParagraph([RichTextRun('Legacy')]),
            ],
          ),
        ]),
      ]);

      expect(
        tester.getSemantics(find.text('Paint')),
        isSemantics(
          label: 'Paint',
          hasCheckedState: true,
          isChecked: false,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Ask Anna')),
        isSemantics(hasCheckedState: true, isChecked: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.text('Legacy')),
        isSemantics(hasCheckedState: true, hasTapAction: false),
      );
      for (final size in [
        for (final element in find.byType(InkResponse).evaluate())
          element.size!,
      ]) {
        expect(size, const Size.square(48));
      }

      await tester.tap(find.byIcon(Icons.check_box_outline_blank).last);
      await tester.tap(find.byIcon(Icons.check_box).first);
      await tester.tap(find.byIcon(Icons.check_box).last);
      await tester.tapOnText(find.textRange.ofSubstring('Anna'));
      await tester.pump();

      expect(taps.taskItems, [nested, withLink]);
      expect(taps.links, ['https://example.org/anna']);
      semantics.dispose();
    });

    testWidgets('task lists: read-only checkboxes with their state, the '
        'checked text struck through and dimmed', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpRichText(tester, const [
        RichTaskList([
          RichTaskItem(
            checked: true,
            blocks: [
              RichParagraph([RichTextRun('Buy paint')]),
            ],
          ),
          RichTaskItem(
            checked: false,
            blocks: [
              RichParagraph([RichTextRun('Paint')]),
              RichTaskList([
                RichTaskItem(
                  checked: false,
                  blocks: [
                    RichParagraph([RichTextRun('Second coat')]),
                  ],
                ),
              ]),
            ],
          ),
        ]),
      ]);

      expect(
        tester.getSemantics(find.text('Buy paint')),
        matchesSemantics(
          label: 'Buy paint',
          hasCheckedState: true,
          isChecked: true,
        ),
      );
      expect(
        tester.getSemantics(find.text('Paint')),
        matchesSemantics(label: 'Paint', hasCheckedState: true),
      );
      expect(
        tester.getSemantics(find.text('Second coat')),
        matchesSemantics(label: 'Second coat', hasCheckedState: true),
      );
      expect(find.byIcon(Icons.check_box), findsOneWidget);
      expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(2));
      final checked = styleOf(tester, 'Buy paint');
      expect(checked.decoration, TextDecoration.lineThrough);
      expect(
        styleOf(tester, 'Paint').decoration,
        isNot(TextDecoration.lineThrough),
      );
      semantics.dispose();
    });

    testWidgets("a reply quote names the quoted comment's author when it is "
        'loaded, otherwise it is a plain quote', (tester) async {
      await pumpRichText(tester, const [
        RichBlockquote([
          RichParagraph([RichTextRun('Sounds good')]),
        ], commentId: 1),
        RichBlockquote([
          RichParagraph([RichTextRun('Older')]),
        ], commentId: 2),
      ], replyAuthorOf: (id) => id == 1 ? _anna : null);

      expect(find.text(en.richTextReplyTo('Anna')), findsOneWidget);
      expect(find.text('Sounds good'), findsOneWidget);
      expect(find.text('Older'), findsOneWidget);
    });

    testWidgets('code blocks keep their whitespace in monospace and scroll '
        'sideways; rules draw a line', (tester) async {
      const code = 'void main() {\n  print(1);\n}';
      await pumpRichText(tester, const [
        RichCodeBlock(code, language: 'dart'),
        RichHorizontalRule(),
      ]);

      final text = tester.widget<Text>(find.text(code));
      expect(text.style?.fontFamily, 'monospace');
      expect(
        find.ancestor(
          of: find.text(code),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SingleChildScrollView &&
                widget.scrollDirection == Axis.horizontal,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(Divider), findsOneWidget);
    });

    testWidgets('tables scroll sideways with emphasised header cells, valid '
        'cell colours and spans filled out', (tester) async {
      await pumpRichText(tester, const [
        RichTable([
          RichTableRow([
            RichTableCell(
              header: true,
              blocks: [
                RichParagraph([RichTextRun('Item')]),
              ],
            ),
            RichTableCell(
              header: true,
              blocks: [
                RichParagraph([RichTextRun('Cost')]),
              ],
            ),
          ]),
          RichTableRow([
            RichTableCell(
              colspan: 2,
              backgroundColor: 0xFFFF0000,
              blocks: [
                RichParagraph([RichTextRun('Total')]),
              ],
            ),
          ]),
          RichTableRow([
            RichTableCell(
              blocks: [
                RichCodeBlock('x = 1'),
                RichTable([
                  RichTableRow([
                    RichTableCell(
                      blocks: [
                        RichParagraph([RichTextRun('Inner')]),
                      ],
                    ),
                  ]),
                ]),
              ],
            ),
          ]),
        ]),
      ]);

      expect(tester.takeException(), isNull);
      expect(styleOf(tester, 'Item').fontWeight, FontWeight.bold);
      expect(styleOf(tester, 'Total').fontWeight, isNot(FontWeight.bold));
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children, hasLength(3));
      expect(table.children.every((row) => row.children.length == 2), isTrue);
      expect(
        find.ancestor(
          of: find.text('Total'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ColoredBox && widget.color == const Color(0xFFFF0000),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.byType(Table),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SingleChildScrollView &&
                widget.scrollDirection == Axis.horizontal,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('x = 1'), findsOneWidget);
      expect(find.text('Inner'), findsOneWidget);
    });

    RichTableCell cell(String text, {int colspan = 1, int rowspan = 1}) =>
        RichTableCell(
          colspan: colspan,
          rowspan: rowspan,
          blocks: [
            RichParagraph([RichTextRun(text)]),
          ],
        );

    Finder inGridCell(Table table, int row, int column, String text) =>
        find.descendant(
          of: find.byWidget(table.children[row].children[column]),
          matching: find.text(text),
        );

    testWidgets('a row span keeps the cells below it in their columns', (
      tester,
    ) async {
      await pumpRichText(tester, [
        RichTable([
          RichTableRow([cell('Q1', rowspan: 2), cell('Revenue')]),
          RichTableRow([cell('Costs')]),
          RichTableRow([cell('Q2'), cell('Revenue 2'), cell('Extra')]),
        ]),
      ]);

      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children.map((row) => row.children.length), [3, 3, 3]);
      expect(inGridCell(table, 0, 0, 'Q1'), findsOneWidget);
      expect(inGridCell(table, 1, 1, 'Costs'), findsOneWidget);
      expect(inGridCell(table, 2, 2, 'Extra'), findsOneWidget);
      expect(find.text('Q1'), findsOneWidget);
    });

    testWidgets('a small table with spans stays a table', (tester) async {
      await pumpRichText(tester, [
        RichTable([
          RichTableRow([cell('Wide', colspan: 3)]),
          RichTableRow([cell('a'), cell('b'), cell('c')]),
        ]),
      ]);

      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children.map((row) => row.children.length), [3, 3]);
    });

    for (final (name, html) in [
      (
        'a thousand cells spanning a thousand columns',
        '<table><tr>${'<td colspan="1000"></td>' * 1000}</tr></table>',
      ),
      (
        'one wide cell over a thousand rows',
        '<table><tr><td colspan="1000">wide</td></tr>'
            '${'<tr><td>x</td></tr>' * 1000}</table>',
      ),
    ]) {
      testWidgets('$name is shown row by row, not as a grid', (tester) async {
        final document = parseRichText(
          html,
          apiRoot: Uri.parse('https://tasks.example.org/vikunja/'),
          taskLinkBases: const [],
        );
        await pumpRichText(tester, document.blocks);

        expect(find.byType(Table), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a document of tens of thousands of paragraphs builds only '
        'its beginning, then an ellipsis', (tester) async {
      final document = parseRichText(
        [for (var i = 0; i < 20000; i++) '<p>Line $i</p>'].join(),
        apiRoot: Uri.parse('https://tasks.example.org/vikunja/'),
        taskLinkBases: const [],
      );
      await pumpRichText(tester, document.blocks);

      expect(find.text('Line 0'), findsOneWidget);
      expect(find.text('…'), findsOneWidget);
      expect(find.text('Line 19999'), findsNothing);
      expect(
        tester
            .widgetList(
              find.descendant(
                of: find.byType(RichTextView),
                matching: find.byType(RichText),
              ),
            )
            .length,
        lessThanOrEqualTo(maxRichNodes + 1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('headings are bold, larger than the body and ordered by '
        'level', (tester) async {
      await pumpRichText(tester, const [
        RichHeading(1, [RichTextRun('One')]),
        RichHeading(2, [RichTextRun('Two')]),
        RichHeading(3, [RichTextRun('Three')]),
        RichHeading(4, [RichTextRun('Four')]),
        RichParagraph([RichTextRun('Body')]),
      ]);

      final sizes = [
        for (final text in ['One', 'Two', 'Three', 'Four', 'Body'])
          styleOf(tester, text).fontSize!,
      ];
      for (var i = 1; i < sizes.length; i++) {
        expect(sizes[i - 1], greaterThanOrEqualTo(sizes[i]));
      }
      expect(sizes[2], greaterThan(sizes[3]));
      for (final text in ['One', 'Two', 'Three', 'Four']) {
        expect(styleOf(tester, text).fontWeight, FontWeight.bold);
      }
    });
  });

  group('marks', () {
    testWidgets('every mark changes the style', (tester) async {
      await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('bold', marks: {RichMark.bold}),
          RichTextRun('italic', marks: {RichMark.italic}),
          RichTextRun('under', marks: {RichMark.underline}),
          RichTextRun('struck', marks: {RichMark.strike}),
          RichTextRun('both', marks: {RichMark.underline, RichMark.strike}),
          RichTextRun('code', marks: {RichMark.code}),
          RichTextRun('sub', marks: {RichMark.subscript}),
          RichTextRun('sup', marks: {RichMark.superscript}),
          RichTextRun('plain'),
        ]),
      ]);

      final plain = styleOf(tester, 'plain');
      expect(styleOf(tester, 'bold').fontWeight, FontWeight.bold);
      expect(styleOf(tester, 'italic').fontStyle, FontStyle.italic);
      expect(styleOf(tester, 'under').decoration, TextDecoration.underline);
      expect(styleOf(tester, 'struck').decoration, TextDecoration.lineThrough);
      expect(
        styleOf(tester, 'both').decoration,
        TextDecoration.combine([
          TextDecoration.underline,
          TextDecoration.lineThrough,
        ]),
      );
      expect(styleOf(tester, 'code').fontFamily, 'monospace');
      expect(styleOf(tester, 'code').backgroundColor, isNotNull);
      expect(styleOf(tester, 'sub').fontSize, lessThan(plain.fontSize!));
      expect(styleOf(tester, 'sub').fontFeatures, [
        const FontFeature.subscripts(),
      ]);
      expect(styleOf(tester, 'sup').fontFeatures, [
        const FontFeature.superscripts(),
      ]);
      expect(plain.fontWeight, isNot(FontWeight.bold));
      expect(plain.decoration, anyOf(isNull, TextDecoration.none));
    });

    testWidgets('a link is in the theme colour, announced as a link and '
        'hands its href over on a tap', (tester) async {
      final semantics = tester.ensureSemantics();
      final taps = await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('See '),
          RichTextRun('the docs', href: 'https://example.com/docs'),
        ]),
      ]);

      final context = tester.element(find.byType(RichTextView));
      expect(
        styleOf(tester, 'the docs').color,
        Theme.of(context).colorScheme.primary,
      );
      expect(styleOf(tester, 'the docs').decoration, TextDecoration.underline);
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label == 'the docs' &&
              node.flagsCollection.isLink &&
              node.getSemanticsData().hasAction(SemanticsAction.tap),
        ),
        findsOne,
      );

      await tester.tapOnText(find.textRange.ofSubstring('the docs'));
      await tester.pumpAndSettle();

      expect(taps.links, ['https://example.com/docs']);
      semantics.dispose();
    });
  });

  group('where a link goes', () {
    const variant = TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    });
    const shop = 'https://bücher.example/a?b=1';
    const shopShown = 'https://xn--bcher-kva.example/a?b=1';
    late List<String> clipboardTexts;

    setUp(() => clipboardTexts = []);

    void mockClipboard(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboardTexts.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
    }

    Future<void> longPressOnText(WidgetTester tester, String text) async {
      final range = find.textRange.ofSubstring(text).evaluate().single;
      final box = range.renderObject
          .getBoxesForSelection(
            TextSelection(
              baseOffset: range.textRange.start,
              extentOffset: range.textRange.end,
            ),
          )
          .first;
      await tester.longPressAt(
        range.renderObject.localToGlobal(box.toRect().center),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a long press shows the full address and its host in '
        'punycode without opening it; Open opens it', (tester) async {
      final taps = await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('See '),
          RichTextRun('the shop', href: shop),
        ]),
      ]);

      await longPressOnText(tester, 'the shop');

      expect(find.text(en.linkDetailsTitle), findsOneWidget);
      expect(find.text(shopShown), findsOneWidget);
      expect(
        find.text(en.linkDetailsHost('xn--bcher-kva.example')),
        findsOneWidget,
      );
      expect(find.text(en.linkDetailsMismatch), findsNothing);
      expect(taps.links, isEmpty);

      await tester.tap(find.text(en.linkDetailsOpen));
      await tester.pumpAndSettle();

      expect(find.text(en.linkDetailsTitle), findsNothing);
      expect(taps.links, [shop]);
    }, variant: variant);

    testWidgets('Copy address copies the address as shown', (tester) async {
      mockClipboard(tester);
      final taps = await pumpRichText(tester, const [
        RichParagraph([RichTextRun('the shop', href: shop)]),
      ]);

      await longPressOnText(tester, 'the shop');
      await tester.tap(find.text(en.linkDetailsCopy));
      await tester.pumpAndSettle();

      expect(clipboardTexts, [shopShown]);
      expect(taps.links, isEmpty);
      expect(find.text(en.linkDetailsTitle), findsNothing);
    }, variant: variant);

    testWidgets('a tap on a link whose text names another host shows where '
        'it goes first; Cancel opens nothing', (tester) async {
      const target = 'https://evil.example/login';
      final taps = await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('https://vikunja.', href: target),
          RichTextRun(
            'example.com/login',
            marks: {RichMark.bold},
            href: target,
          ),
        ]),
      ]);

      await tester.tapOnText(find.textRange.ofSubstring('example.com/login'));
      await tester.pumpAndSettle();

      expect(find.text(en.linkDetailsMismatch), findsOneWidget);
      expect(find.text(en.linkDetailsHost('evil.example')), findsOneWidget);
      expect(find.text(target), findsOneWidget);
      expect(taps.links, isEmpty);

      await tester.tap(find.text(en.cancel));
      await tester.pumpAndSettle();
      expect(taps.links, isEmpty);

      await tester.tapOnText(find.textRange.ofSubstring('https://vikunja.'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.linkDetailsOpen));
      await tester.pumpAndSettle();
      expect(taps.links, [target]);
    }, variant: variant);

    testWidgets('where links open nothing, the dialog offers no Open', (
      tester,
    ) async {
      const target = 'https://evil.example/login';
      await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('the shop', href: shop),
          RichTextRun(' and '),
          RichTextRun('https://vikunja.example.com', href: target),
        ]),
      ], opensLinks: false);

      await longPressOnText(tester, 'the shop');
      expect(find.text(shopShown), findsOneWidget);
      expect(find.text(en.linkDetailsCopy), findsOneWidget);
      expect(find.text(en.linkDetailsOpen), findsNothing);
      await tester.tap(find.text(en.cancel));
      await tester.pumpAndSettle();

      await tester.tapOnText(
        find.textRange.ofSubstring('https://vikunja.example.com'),
      );
      await tester.pumpAndSettle();
      expect(find.text(en.linkDetailsMismatch), findsOneWidget);
      expect(find.text(en.linkDetailsCopy), findsOneWidget);
      expect(find.text(en.linkDetailsOpen), findsNothing);
    }, variant: variant);

    testWidgets('an invisible character before the address in a mark of its '
        'own still asks first', (tester) async {
      const target = 'https://evil.example/';
      final taps = await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('​', marks: {RichMark.bold}, href: target),
          RichTextRun('https://bank.example', href: target),
        ]),
      ]);

      await tester.tapOnText(
        find.textRange.ofSubstring('https://bank.example'),
      );
      await tester.pumpAndSettle();

      expect(find.text(en.linkDetailsMismatch), findsOneWidget);
      expect(taps.links, isEmpty);
    });

    testWidgets('a tap on a link whose text names its own host opens it at '
        'once', (tester) async {
      final taps = await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun(
            'https://example.com/docs',
            href: 'https://www.example.com/docs',
          ),
        ]),
      ]);

      await tester.tapOnText(
        find.textRange.ofSubstring('https://example.com/docs'),
      );
      await tester.pumpAndSettle();

      expect(find.text(en.linkDetailsTitle), findsNothing);
      expect(taps.links, ['https://www.example.com/docs']);
    });
  });

  group('pills', () {
    testWidgets('a mention shows the name', (tester) async {
      await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('Ask '),
          RichMention(username: 'anna', label: 'Anna'),
          RichMention(username: 'ben', label: ''),
        ]),
      ]);

      expect(find.text('Anna'), findsOneWidget);
      expect(find.text('ben'), findsOneWidget);
    });

    testWidgets("a task link shows the local task's title without its "
        'identifier, its project when it is another one, and done tasks '
        'checked and struck through', (tester) async {
      final semantics = tester.ensureSemantics();
      final taps = await pumpRichText(tester, const [
        RichParagraph([
          RichTaskLink(
            taskId: 5,
            href: 'https://tasks.example.org/vikunja/tasks/5',
          ),
          RichTaskLink(
            taskId: 6,
            href: 'https://tasks.example.org/vikunja/tasks/6',
          ),
        ]),
      ]);

      expect(find.text('Pay rent'), findsOneWidget);
      expect(find.text('Home › Paint the fence'), findsOneWidget);
      expect(find.textContaining('WORK-5'), findsNothing);
      expect(find.textContaining('#6'), findsNothing);
      expect(find.byIcon(Icons.done_all), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.text('Home › Paint the fence'))
            .style
            ?.decoration,
        TextDecoration.lineThrough,
      );
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label == 'Home › Paint the fence, ${en.taskDoneSemantics}' &&
              node.flagsCollection.isLink,
        ),
        findsOne,
      );

      await tester.tap(find.text('Pay rent'));
      expect(taps.tasks, [5]);
      semantics.dispose();
    });

    testWidgets('a task link that is not on this device shows its href and '
        'still opens', (tester) async {
      const href = 'https://tasks.example.org/vikunja/tasks/77';
      final taps = await pumpRichText(tester, const [
        RichParagraph([RichTaskLink(taskId: 77, href: href)]),
      ]);

      expect(find.text(href), findsOneWidget);
      await tester.tap(find.text(href));
      expect(taps.tasks, [77]);
    });

    testWidgets('pills grow with the text at 200 %, not twice as much', (
      tester,
    ) async {
      useAccessibilityExtremes(tester);
      // Short enough for one line: the test font's glyphs are squares.
      data.tasks.all = [...data.tasks.all, sampleTask(id: 8, title: 'Go')];
      await pumpRichText(tester, const [
        RichParagraph([
          RichTextRun('Ask '),
          RichMention(username: 'anna', label: 'Anna'),
          RichTaskLink(
            taskId: 8,
            href: 'https://tasks.example.org/vikunja/tasks/8',
          ),
        ]),
      ]);

      double paintedHeight(Finder finder) {
        final box = tester.renderObject<RenderBox>(finder);
        return box.localToGlobal(box.size.bottomRight(Offset.zero)).dy -
            box.localToGlobal(Offset.zero).dy;
      }

      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains('Ask'),
        ),
      );
      final lineHeight = paragraph.preferredLineHeight;
      for (final text in ['Anna', 'Go']) {
        expect(
          paintedHeight(find.text(text)),
          moreOrLessEquals(lineHeight, epsilon: 2),
          reason: text,
        );
      }
    });
  });

  group('images', () {
    testWidgets('an attachment image loads at the larger preview size '
        'and opens the original full screen', (tester) async {
      final semantics = tester.ensureSemantics();
      data.attachmentImages
        ..images[(5, 3, AttachmentPreviewSize.extraLarge)] = samplePngImage
        ..images[(5, 3, null)] = samplePngImage;
      await pumpRichText(tester, const [photo]);

      expect(data.attachmentImages.loads, ['5 3 xl']);
      expect(find.byType(Image), findsOneWidget);
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label == 'The fence' &&
              node.flagsCollection.isImage &&
              node.flagsCollection.isButton,
        ),
        findsOne,
      );

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();

      expect(find.byType(AttachmentImageViewer), findsOneWidget);
      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 original']);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.byTooltip(en.imageViewerClose));
      await tester.pumpAndSettle();
      expect(find.byType(AttachmentImageViewer), findsNothing);
      semantics.dispose();
    });

    testWidgets('an SVG is never decoded', (tester) async {
      data.attachmentImages.images[(5, 3, AttachmentPreviewSize.extraLarge)] =
          sampleSvgImage;
      await pumpRichText(tester, const [photo]);

      expect(find.byType(Image), findsNothing);
      expect(find.text(en.richTextImageUnsupported), findsOneWidget);
    });

    testWidgets('a text loads ten of its images by itself, an image named '
        'twice once, and each of the others on a tap', (tester) async {
      data.attachmentImages.fallback = samplePngImage;
      await pumpRichText(tester, [
        attachmentImage(1),
        for (var id = 1; id <= 12; id++) attachmentImage(id),
      ]);

      expect(data.attachmentImages.loads.toSet(), {
        for (var id = 1; id <= 10; id++) '5 $id xl',
      });
      expect(find.text(en.richTextLoadImage), findsNWidgets(2));

      data.attachmentImages.loads.clear();
      await tester.tap(find.text(en.richTextLoadImage).first);
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 11 xl']);
      expect(find.text(en.richTextLoadImage), findsOneWidget);
    });

    testWidgets('at most three images load at once, the others in turn, and '
        'one whose page closes while it waits is never asked for', (
      tester,
    ) async {
      data.attachmentImages.fallback = samplePngImage;
      final held = <String, Completer<void>>{};
      data.attachmentImages.beforeLoad = (load) =>
          (held[load] = Completer<void>()).future;
      await pumpRichText(tester, settle: false, [
        for (var id = 1; id <= 5; id++) attachmentImage(id),
      ]);

      expect(data.attachmentImages.loads, ['5 1 xl', '5 2 xl', '5 3 xl']);

      held['5 1 xl']!.complete();
      await tester.pump();

      expect(data.attachmentImages.loads, [
        '5 1 xl',
        '5 2 xl',
        '5 3 xl',
        '5 4 xl',
      ]);

      Navigator.of(tester.element(find.byType(RichTextView))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(RichTextView), findsNothing);
      for (final load in held.values) {
        if (!load.isCompleted) load.complete();
      }
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, [
        '5 1 xl',
        '5 2 xl',
        '5 3 xl',
        '5 4 xl',
      ]);
    });

    testWidgets('closing a text cancels its images still loading, so the next '
        "text's images load at once", (tester) async {
      data.attachmentImages
        ..fallback = samplePngImage
        ..beforeLoad = (_) => Completer<void>().future;
      await pumpRichText(tester, settle: false, [
        for (var id = 1; id <= 4; id++) attachmentImage(id),
      ]);
      expect(data.attachmentImages.loads, ['5 1 xl', '5 2 xl', '5 3 xl']);

      Navigator.of(tester.element(find.byType(RichTextView))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(RichTextView), findsNothing);
      expect(
        data.attachmentImages.cancels,
        unorderedEquals(['5 1 xl', '5 2 xl', '5 3 xl']),
      );

      data.attachmentImages.beforeLoad = null;
      containerOf(tester)
          .read(appRouterProvider)
          .routerDelegate
          .navigatorKey
          .currentState!
          .push(
            MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: RichTextView(
                  document: RichDocument([
                    attachmentImage(21),
                    attachmentImage(22),
                  ]),
                  onLink: null,
                  onTaskLink: (_) {},
                ),
              ),
            ),
          );
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads.skip(3), ['5 21 xl', '5 22 xl']);
      expect(find.byType(Image), findsNWidgets(2));
    });

    testWidgets('an image the list names without a type is asked for like '
        'one it does not name: its preview shows, and without one it waits '
        'for Load image', (tester) async {
      data.attachmentImages
        ..images[(5, 3, xl)] = samplePngImage
        ..failures[(5, 4, xl)] = noPreview
        ..images[(5, 4, null)] = samplePngImage;
      await pumpRichText(
        tester,
        [photo, attachmentImage(4)],
        attachments: const [
          TaskAttachment(id: 3, taskId: 5, name: 'fence', size: 9),
          TaskAttachment(
            id: 4,
            taskId: 5,
            name: 'gate',
            mime: 'application/octet-stream',
            size: 9,
          ),
        ],
      );

      expect(data.attachmentImages.loads, ['5 3 xl', '5 4 xl']);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text(en.richTextLoadImage), findsOneWidget);
      expect(find.text(en.richTextImageUnsupported), findsNothing);
    });

    testWidgets('an image past the ten shows at once when its preview is '
        'already in memory', (tester) async {
      data.attachmentImages.fallback = samplePngImage;
      await data.attachmentImages.load(5, 11, preview: xl);
      data.attachmentImages.loads.clear();
      await pumpRichText(tester, [
        for (var id = 1; id <= 11; id++) attachmentImage(id),
      ]);

      expect(find.text(en.richTextLoadImage), findsNothing);
      expect(find.byType(Image), findsNWidgets(11));
      expect(data.attachmentImages.loads.toSet(), {
        for (var id = 1; id <= 10; id++) '5 $id xl',
      });
    });

    testWidgets("an image the server has no preview of that the task's list "
        'names as an image of at most 8 MiB shows its original, which opens '
        'full screen', (tester) async {
      data.attachmentImages
        ..failures[(5, 3, xl)] = noPreview
        ..images[(5, 3, null)] = samplePngImage;
      await pumpRichText(
        tester,
        const [photo],
        attachments: const [
          TaskAttachment(
            id: 3,
            taskId: 5,
            name: 'fence.png',
            mime: 'image/png',
            size: 1024,
          ),
        ],
      );

      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 original']);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text(en.richTextImageFailed), findsNothing);

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.byType(AttachmentImageViewer), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
    });

    for (final (name, attachments) in [
      ('there is no list for', null),
      (
        'the list does not name',
        const [
          TaskAttachment(
            id: 4,
            taskId: 5,
            name: 'other.png',
            mime: 'image/png',
            size: 1024,
          ),
        ],
      ),
      (
        'the list names larger than 8 MiB',
        const [
          TaskAttachment(
            id: 3,
            taskId: 5,
            name: 'fence.png',
            mime: 'image/png',
            size: 8 * 1024 * 1024 + 1,
          ),
        ],
      ),
    ]) {
      testWidgets('an image the server has no preview of that $name waits '
          'for Load image, and a tap loads its original', (tester) async {
        final semantics = tester.ensureSemantics();
        data.attachmentImages
          ..failures[(5, 3, xl)] = noPreview
          ..images[(5, 3, null)] = samplePngImage;
        await pumpRichText(tester, const [photo], attachments: attachments);

        expect(data.attachmentImages.loads, ['5 3 xl']);
        expect(find.byType(Image), findsNothing);
        expect(
          find.semantics.byPredicate(
            (node) =>
                node.label == 'The fence' &&
                node.hint == en.richTextLoadImage &&
                node.flagsCollection.isButton &&
                node.getSemanticsData().hasAction(SemanticsAction.tap),
          ),
          findsOne,
        );

        await tester.tap(find.text(en.richTextLoadImage));
        await tester.pumpAndSettle();

        expect(data.attachmentImages.loads, ['5 3 xl', '5 3 original']);
        expect(find.byType(Image), findsOneWidget);
        expect(find.text(en.richTextLoadImage), findsNothing);
        semantics.dispose();
      });
    }

    testWidgets('an original already in memory stands in for a missing '
        'preview without a tap', (tester) async {
      data.attachmentImages
        ..failures[(5, 3, xl)] = noPreview
        ..images[(5, 3, null)] = samplePngImage;
      await data.attachmentImages.load(5, 3);
      data.attachmentImages.loads.clear();
      await pumpRichText(tester, const [photo]);

      expect(data.attachmentImages.loads, ['5 3 xl']);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text(en.richTextLoadImage), findsNothing);
    });

    testWidgets("a file the task's list names as no image, or as SVG, is "
        'never asked for and cannot be shown', (tester) async {
      data.attachmentImages.fallback = samplePngImage;
      await pumpRichText(
        tester,
        [photo, attachmentImage(4)],
        attachments: const [
          TaskAttachment(
            id: 3,
            taskId: 5,
            name: 'notes.txt',
            mime: 'text/plain; charset=utf-8',
            size: 1024,
          ),
          TaskAttachment(
            id: 4,
            taskId: 5,
            name: 'vector.svg',
            mime: 'image/svg+xml',
            size: 1024,
          ),
        ],
      );

      expect(data.attachmentImages.loads, isEmpty);
      expect(find.byType(Image), findsNothing);
      expect(find.text(en.richTextImageUnsupported), findsNWidgets(2));
      expect(find.text(en.richTextLoadImage), findsNothing);
    });

    testWidgets('an SVG without a preview is never decoded, also once asked '
        'for', (tester) async {
      data.attachmentImages
        ..failures[(5, 3, xl)] = noPreview
        ..images[(5, 3, null)] = sampleSvgImage;
      await pumpRichText(tester, const [photo]);

      expect(data.attachmentImages.loads, ['5 3 xl']);
      expect(find.text(en.richTextLoadImage), findsOneWidget);

      await tester.tap(find.text(en.richTextLoadImage));
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 original']);
      expect(find.byType(Image), findsNothing);
      expect(find.text(en.richTextImageUnsupported), findsOneWidget);
    });

    testWidgets('an image that needs a connection says so and a tap asks '
        'again', (tester) async {
      final semantics = tester.ensureSemantics();
      const key = (5, 3, AttachmentPreviewSize.extraLarge);
      data.attachmentImages.failures[key] = const NetworkFailure(
        NetworkProblem.unreachable,
      );
      await pumpRichText(tester, const [photo]);

      expect(find.byType(Image), findsNothing);
      expect(find.text(en.richTextImageOffline), findsOneWidget);
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label == en.richTextImageOffline &&
              node.hint == en.retry &&
              node.flagsCollection.isButton,
        ),
        findsOne,
      );

      data.attachmentImages
        ..failures.remove(key)
        ..images[key] = samplePngImage;
      await tester.tap(find.text(en.richTextImageOffline));
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 xl']);
      expect(find.byType(Image), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('an image the connection settings stopped points to them, '
        'not to a connection, and a tap asks again', (tester) async {
      const key = (5, 3, AttachmentPreviewSize.extraLarge);
      data.attachmentImages.failures[key] = const NetworkFailure(
        NetworkProblem.cleartextBlocked,
      );
      await pumpRichText(tester, const [photo]);
      final text =
          '${en.richTextImageFailed}\n${en.actionFailureConnectionSettings}';

      expect(find.byType(Image), findsNothing);
      expect(find.text(en.richTextImageOffline), findsNothing);
      expect(find.text(text), findsOneWidget);
      expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);

      data.attachmentImages
        ..failures.remove(key)
        ..images[key] = samplePngImage;
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 xl']);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('an image a page answered in place of, such as a Wi-Fi '
        'sign-in page, says it could not load and a tap asks again once the '
        'page is gone', (tester) async {
      final semantics = tester.ensureSemantics();
      const key = (5, 3, AttachmentPreviewSize.extraLarge);
      data.attachmentImages.failures[key] = const AttachmentImagePageInstead();
      await pumpRichText(tester, const [photo]);

      expect(find.byType(Image), findsNothing);
      expect(find.text(en.richTextImageFailed), findsOneWidget);
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label == en.richTextImageFailed &&
              node.hint == en.retry &&
              node.flagsCollection.isButton,
        ),
        findsOne,
      );

      data.attachmentImages
        ..failures.remove(key)
        ..images[key] = samplePngImage;
      await tester.tap(find.text(en.richTextImageFailed));
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 xl']);
      expect(find.byType(Image), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('an answer that is no image says it cannot be shown, without '
        'Try again', (tester) async {
      final semantics = tester.ensureSemantics();
      data.attachmentImages.failures[(5, 3, AttachmentPreviewSize.extraLarge)] =
          const AttachmentNotAnImage();
      await pumpRichText(tester, const [photo]);

      expect(find.text(en.richTextImageUnsupported), findsOneWidget);
      expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
      expect(
        find.semantics.byPredicate((node) => node.hint == en.retry),
        findsNothing,
      );
      await tester.tap(find.text(en.richTextImageUnsupported));
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 3 xl']);
      semantics.dispose();
    });

    testWidgets('an image whose read got no token says it failed, not that '
        'it needs a connection', (tester) async {
      data.attachmentImages.failures[(
        5,
        3,
        AttachmentPreviewSize.extraLarge,
      )] = const NetworkFailure(
        NetworkProblem.timeout,
        cause: RefreshDeferred.race,
      );
      await pumpRichText(tester, const [photo]);

      expect(find.text(en.richTextImageFailed), findsOneWidget);
      expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    });

    testWidgets('a missing or too large image cannot be asked for again', (
      tester,
    ) async {
      data.attachmentImages
        ..failures[(5, 3, AttachmentPreviewSize.extraLarge)] = const NotFound(
          code: 4011,
        )
        ..failures[(5, 4, AttachmentPreviewSize.extraLarge)] =
            const AttachmentImageTooLarge();
      await pumpRichText(tester, const [
        photo,
        RichImage(
          RichAttachmentImage(AttachmentRef(taskId: 5, attachmentId: 4)),
        ),
      ]);

      expect(find.text(en.richTextImageFailed), findsOneWidget);
      expect(find.text(en.richTextImageUnsupported), findsOneWidget);
      await tester.tap(find.text(en.richTextImageFailed));
      await tester.pumpAndSettle();
      expect(data.attachmentImages.loads, ['5 3 xl', '5 4 xl']);
    });

    testWidgets('an image whose failure is forgotten elsewhere is asked for '
        'again on the next build', (tester) async {
      const key = (5, 3, AttachmentPreviewSize.extraLarge);
      data.attachmentImages.failures[key] = const ServerFailure(502);
      await pumpRichText(tester, const [photo]);
      expect(find.text(en.richTextImageFailed), findsOneWidget);

      data.attachmentImages
        ..failures.remove(key)
        ..images[key] = samplePngImage
        ..forgetFailures();
      tester.element(find.byType(RichTextView)).markNeedsBuild();
      await tester.pumpAndSettle();

      expect(data.attachmentImages.loads, ['5 3 xl', '5 3 xl']);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets(
      'while the original loads without a preview, screen readers '
      'hear that the viewer is loading it',
      (tester) async {
        final semantics = tester.ensureSemantics();
        data.attachmentImages.beforeLoad = (_) => Completer<void>().future;
        await pumpRichText(tester, settle: false, const [photo]);
        unawaited(
          showAttachmentImage(
            tester.element(find.byType(RichTextView)),
            taskId: 5,
            attachmentId: 3,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(data.attachmentImages.loads, ['5 3 xl', '5 3 original']);
        expect(
          find.descendant(
            of: find.byType(AttachmentImageViewer),
            matching: find.byType(Image),
          ),
          findsNothing,
        );
        expect(find.bySemanticsLabel(en.imageViewerLoading), findsOneWidget);
        semantics.dispose();
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('the viewer says so when the original does not decode', (
      tester,
    ) async {
      data.attachmentImages
        ..images[(5, 3, AttachmentPreviewSize.extraLarge)] = samplePngImage
        ..images[(5, 3, null)] = AttachmentImage(
          bytes: Uint8List.fromList(List.filled(64, 7)),
          contentType: 'image/png',
        );
      await pumpRichText(tester, const [photo]);
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AttachmentImageViewer),
          matching: find.text(en.richTextImageUnsupported),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the viewer retries an original that needs a connection', (
      tester,
    ) async {
      data.attachmentImages
        ..images[(5, 3, AttachmentPreviewSize.extraLarge)] = samplePngImage
        ..failures[(5, 3, null)] = const NetworkFailure(
          NetworkProblem.unreachable,
        );
      await pumpRichText(tester, const [photo]);
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();

      expect(find.text(en.richTextImageOffline), findsOneWidget);
      data.attachmentImages
        ..failures.remove((5, 3, null))
        ..images[(5, 3, null)] = samplePngImage;
      await tester.tap(find.text(en.retry));
      await tester.pumpAndSettle();

      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(data.attachmentImages.loads.where((l) => l == '5 3 original'), [
        '5 3 original',
        '5 3 original',
      ]);
    });

    testWidgets('the viewer retries an original a page answered in place of', (
      tester,
    ) async {
      data.attachmentImages
        ..images[(5, 3, AttachmentPreviewSize.extraLarge)] = samplePngImage
        ..failures[(5, 3, null)] = const AttachmentImagePageInstead();
      await pumpRichText(tester, const [photo]);
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();

      expect(find.text(en.richTextImageFailed), findsOneWidget);
      data.attachmentImages
        ..failures.remove((5, 3, null))
        ..images[(5, 3, null)] = samplePngImage;
      await tester.tap(find.text(en.retry));
      await tester.pumpAndSettle();

      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(data.attachmentImages.loads.where((l) => l == '5 3 original'), [
        '5 3 original',
        '5 3 original',
      ]);
    });

    testWidgets('an image elsewhere is never loaded, only named, and opens '
        'in the browser', (tester) async {
      final taps = await pumpRichText(tester, [
        RichImage(
          RichExternalImage(Uri.parse('https://cdn.example.com/a.png')),
        ),
      ]);

      expect(data.attachmentImages.loads, isEmpty);
      expect(find.byType(Image), findsNothing);
      expect(
        find.text(en.richTextImageFrom('cdn.example.com')),
        findsOneWidget,
      );

      await tester.tap(find.text(en.richTextImageFrom('cdn.example.com')));
      expect(taps.links, ['https://cdn.example.com/a.png']);
    });
  });

  testWidgets('200 % text in dark mode lays out', (tester) async {
    useAccessibilityExtremes(tester);
    data.attachmentImages.fallback = samplePngImage;
    await pumpRichText(tester, const [
      RichHeading(2, [RichTextRun('Shopping')]),
      RichTaskList([
        RichTaskItem(
          checked: true,
          blocks: [
            RichParagraph([
              RichTextRun('Milk from the shop at the corner of the street'),
            ]),
          ],
        ),
      ]),
      RichParagraph([
        RichMention(username: 'anna', label: 'Anna'),
        RichTextRun(' see '),
        RichTaskLink(
          taskId: 5,
          href: 'https://tasks.example.org/vikunja/tasks/5',
        ),
      ]),
      RichTable([
        RichTableRow([
          RichTableCell(
            header: true,
            blocks: [
              RichParagraph([RichTextRun('A long header cell')]),
            ],
          ),
        ]),
      ]),
      photo,
    ]);

    expect(tester.takeException(), isNull);
    expect(find.text('Shopping'), findsOneWidget);
  });
}
