import 'package:meta/meta.dart';
import 'package:vikunja_logic/src/links/attachment_urls.dart';
import 'package:vikunja_logic/src/text/rich_text_parser.dart';

/// The most nodes a [RichDocument] keeps: blocks, list and task items,
/// table rows and cells, links, mentions and task links, each counting one.
/// The app draws a description or comment all at once (decision log:
/// Descriptions, comments, attachments).
const int maxRichNodes = 5000;

/// The most characters of text a [RichDocument] keeps, line breaks and the
/// text of mentions, task links and image descriptions included.
const int maxRichCharacters = 100000;

/// A task description or comment as the web editor's schema reads it
/// (TipTap 3 / ProseMirror: 20 node types, 8 marks): whatever is not part of
/// that schema is gone, so nothing in the tree can run, load or leak by
/// itself. The renderer decides what an image may load and what a tap does.
@immutable
final class RichDocument {
  const new(this.blocks, {this.truncated = false});

  final List<RichBlock> blocks;

  /// The parser stopped at one of its limits, or the text holds more than
  /// [maxRichNodes] or [maxRichCharacters]: the rest was left out, and the
  /// last block is a paragraph `…`.
  final bool truncated;

  /// No visible content: no text other than whitespace, no image, mention,
  /// task link, rule, table or task item.
  bool get isEmpty => blocks.every(_isBlank);

  /// Blocks separated by a newline, hard breaks as newlines, mentions as
  /// their label, task links as their href, images as their alt text:
  /// for semantics and tests.
  String get plainText => _lines(blocks).join('\n');

  /// Every task item in document order, nested ones right after their
  /// parent, including those in quotes, lists and tables.
  List<RichTaskItem> get taskItems => List.unmodifiable(_taskItems(blocks));

  /// Every attachment image in document order, each attachment once, also
  /// those in lists, task items, quotes and table cells; other images are
  /// left out. A task item's own blocks come before its nested lists, as
  /// they are drawn.
  List<AttachmentRef> get attachmentImages =>
      List.unmodifiable(_attachmentImages(blocks, <AttachmentRef>{}));

  /// An image of any kind anywhere, also in lists, task items, quotes and
  /// table cells.
  bool get hasImage => _hasImage(blocks);
}

@immutable
sealed class RichBlock {
  const new();
}

final class RichParagraph extends RichBlock {
  const new(this.inlines);

  final List<RichInline> inlines;
}

final class RichHeading extends RichBlock {
  /// [level] is 1 to 6.
  const new(this.level, this.inlines);

  final int level;
  final List<RichInline> inlines;
}

final class RichBulletList extends RichBlock {
  const new(this.items);

  final List<RichListItem> items;
}

final class RichOrderedList extends RichBlock {
  const new(this.items, {this.start = 1});

  final List<RichListItem> items;
  final int start;
}

@immutable
final class RichListItem {
  /// Starts with a paragraph, like the schema's `paragraph block*`.
  const new(this.blocks);

  final List<RichBlock> blocks;
}

final class RichTaskList extends RichBlock {
  const new(this.items);

  final List<RichTaskItem> items;
}

@immutable
final class RichTaskItem {
  const new({
    required this.checked,
    required this.blocks,
    this.sourceOffset,
    this.taskId,
  });

  /// `data-checked` is exactly `true` (or empty), as in the web.
  final bool checked;
  final List<RichBlock> blocks;

  /// The offset of this item's `data-checked` attribute in the raw HTML,
  /// as `findCheckboxesInText` reports it, for `toggleTaskItem`; null when
  /// it cannot be told.
  final int? sourceOffset;

  /// `data-task-id`, which the web writes on every item it saves; null when
  /// missing, empty or already used by an earlier item (the web replaces
  /// such ids when it loads the HTML).
  final String? taskId;
}

final class RichBlockquote extends RichBlock {
  const new(this.blocks, {this.commentId});

  final List<RichBlock> blocks;

  /// The comment a reply quotes (`data-comment-id`, a positive integer).
  final int? commentId;
}

final class RichCodeBlock extends RichBlock {
  const new(this.text, {this.language});

  /// Whitespace kept exactly.
  final String text;

  /// From `class="language-…"` on the first `code` child.
  final String? language;
}

final class RichHorizontalRule extends RichBlock {
  const new();
}

final class RichTable extends RichBlock {
  const new(this.rows);

  final List<RichTableRow> rows;
}

@immutable
final class RichTableRow {
  const new(this.cells);

  final List<RichTableCell> cells;
}

enum RichAlign { left, center, right }

@immutable
final class RichTableCell {
  const new({
    required this.blocks,
    this.header = false,
    this.colspan = 1,
    this.rowspan = 1,
    this.align,
    this.backgroundColor,
  });

  final List<RichBlock> blocks;
  final bool header;
  final int colspan;
  final int rowspan;
  final RichAlign? align;

  /// `data-background-color` of a `td`, only when it is a valid `#rgb`,
  /// `#rrggbb` or `rgb(r, g, b)` colour, as 0xAARRGGBB; the web pastes the
  /// raw value into a style attribute, which this does not copy.
  final int? backgroundColor;
}

/// Images are blocks: an `img` inside a paragraph splits it, as in the web.
final class RichImage extends RichBlock {
  const new(this.source, {this.alt = '', this.title = ''});

  final RichImageSource source;
  final String alt;
  final String title;
}

@immutable
sealed class RichImageSource {
  const new();
}

/// `data-src`, else `src`, pointing at an attachment of this account
/// (`parseAttachmentUrl`): loaded only through the authenticated client, by
/// its ids.
final class RichAttachmentImage extends RichImageSource {
  const new(this.attachment);

  final AttachmentRef attachment;
}

/// An `http`/`https` image elsewhere: the app never loads it by itself.
final class RichExternalImage extends RichImageSource {
  const new(this.url);

  final Uri url;
}

@immutable
sealed class RichInline {
  const new();
}

enum RichMark { bold, italic, underline, strike, code, subscript, superscript }

final class RichTextRun extends RichInline {
  const new(this.text, {this.marks = const {}, this.href});

  /// Spaces and tabs as written (the web shows them with `pre-wrap`).
  final String text;
  final Set<RichMark> marks;

  /// The link, when its whitespace-stripped href passes the web's
  /// `isAllowedUri` (http, https, ftp, ftps, mailto, tel, callto, sms, cid,
  /// xmpp, git, obsidian, notion, message, or relative/schemeless); a
  /// rejected link keeps only its text. Cleaned as a browser cleans a URL
  /// (surrounding spaces and controls, tabs and newlines removed) but not
  /// resolved: the renderer resolves relative hrefs against the server and
  /// gates what it opens. A link inside `code` is dropped, as in the web.
  final String? href;
}

final class RichHardBreak extends RichInline {
  const new();
}

/// `<mention-user data-id data-label>`: shown as the label, else the id,
/// without `@`; inner text is ignored. Either may be empty, not both.
final class RichMention extends RichInline {
  const new({required this.username, required this.label});

  final String username;
  final String label;
}

/// An anchor the web upgrades to a task pill: `parseTaskIdFromUrl` accepts
/// the href, its trimmed text equals the href, it has no child elements and
/// no attributes but `href`, `target` and `rel`.
final class RichTaskLink extends RichInline {
  const new({required this.taskId, required this.href});

  final int taskId;
  final String href;
}

/// Parses untrusted HTML (or legacy plain text) the way the web editor
/// does (TipTap 3.31.3 on ProseMirror with `preserveWhitespace: true`,
/// pinned by `test/fixtures/sanitizer_oracle.json`):
/// - the HTML5 parser of `package:html` on `<body>…</body>`; text nodes
///   that are exactly `\n` or `\n` plus two whitespace characters are
///   dropped first;
/// - an element outside the schema is replaced by its children; the
///   content of `head`, `noscript`, `object`, `script`, `style`, `title`,
///   `iframe`, `template`, `svg`, `math`, `embed`, `video`, `audio`,
///   `canvas` and form controls is dropped (the web keeps the text of
///   `math` and of buttons, text areas and options); comments vanish;
///   entities decode to text;
/// - `\n`, `\r\n` and `\r` inside text are hard breaks; other whitespace is
///   kept; whitespace-only text between blocks is dropped;
/// - block elements end the current paragraph, and content that does not
///   fit where it stands is wrapped or moved out the way ProseMirror does
///   it (text directly in a list item, cell or quote gets a paragraph, a
///   list item starts with one, a stray `li` gets a list);
/// - marks from tags and from `style` (`font-weight`, `font-style`,
///   `text-decoration`, `vertical-align`), as the schema's parse rules;
/// - `img` without a source, with a `data:` one, or with one that is
///   neither an attachment of this account nor an absolute http(s) URL is
///   dropped (the web shows the last kind as a broken image);
/// - markup nested deeper than 96 elements is reduced to its text;
/// - the parse stops where the HTML would make `package:html` work too
///   long or create too much (`bounded_html_parser.dart`), and the result
///   keeps at most [maxRichNodes] nodes and [maxRichCharacters] characters
///   in document order, cut inside a text but never inside a surrogate
///   pair; a list item, task item, row or cell the cut leaves empty is left
///   out. The document is then [RichDocument.truncated].
///
/// Unlike the web: no link is created for a bare URL (the web's autolink
/// runs once on load), and no empty paragraph is appended after a last
/// block that is not a paragraph.
///
/// [taskLinkBases] are the server root and `/info`'s `frontend_url`;
/// attachment images are recognised under them and under [apiRoot], the
/// account's server root, as the web writes them under the address it runs
/// at.
RichDocument parseRichText(
  String html, {
  required Uri apiRoot,
  required List<Uri> taskLinkBases,
}) => buildRichDocument(html, apiRoot: apiRoot, taskLinkBases: taskLinkBases);

/// The web's exact test (`editorContentEmpty.ts`): `''` or `'<p></p>'`.
bool isRichTextEmpty(String html) => html.isEmpty || html == '<p></p>';

bool _isBlank(RichBlock block) => switch (block) {
  RichParagraph(:final inlines) || RichHeading(:final inlines) => inlines.every(
    (inline) => switch (inline) {
      RichTextRun(:final text) => text.trim().isEmpty,
      RichHardBreak() => true,
      RichMention() || RichTaskLink() => false,
    },
  ),
  RichBulletList(:final items) || RichOrderedList(:final items) => items.every(
    (item) => item.blocks.every(_isBlank),
  ),
  RichBlockquote(:final blocks) => blocks.every(_isBlank),
  RichCodeBlock(:final text) => text.trim().isEmpty,
  RichTaskList(:final items) => items.isEmpty,
  RichHorizontalRule() || RichTable() || RichImage() => false,
};

List<String> _lines(List<RichBlock> blocks) => [
  for (final block in blocks)
    ...switch (block) {
      RichParagraph(:final inlines) ||
      RichHeading(:final inlines) => [_inlineText(inlines)],
      RichBulletList(:final items) || RichOrderedList(:final items) => [
        for (final item in items) ..._lines(item.blocks),
      ],
      RichTaskList(:final items) => [
        for (final item in items) ..._lines(item.blocks),
      ],
      RichBlockquote(:final blocks) => _lines(blocks),
      RichCodeBlock(:final text) => [text],
      RichHorizontalRule() => const <String>[],
      RichTable(:final rows) => [
        for (final row in rows)
          for (final cell in row.cells) ..._lines(cell.blocks),
      ],
      RichImage(:final alt) => [if (alt.isNotEmpty) alt],
    },
];

String _inlineText(List<RichInline> inlines) => inlines
    .map(
      (inline) => switch (inline) {
        RichTextRun(:final text) => text,
        RichHardBreak() => '\n',
        RichMention(:final username, :final label) =>
          label.isEmpty ? username : label,
        RichTaskLink(:final href) => href,
      },
    )
    .join();

bool _hasImage(List<RichBlock> blocks) => blocks.any(
  (block) => switch (block) {
    RichImage() => true,
    RichBulletList(:final items) || RichOrderedList(:final items) => items.any(
      (item) => _hasImage(item.blocks),
    ),
    RichTaskList(:final items) => items.any((item) => _hasImage(item.blocks)),
    RichBlockquote(:final blocks) => _hasImage(blocks),
    RichTable(:final rows) => rows.any(
      (row) => row.cells.any((cell) => _hasImage(cell.blocks)),
    ),
    RichParagraph() ||
    RichHeading() ||
    RichCodeBlock() ||
    RichHorizontalRule() => false,
  },
);

Iterable<RichTaskItem> _taskItems(List<RichBlock> blocks) sync* {
  for (final block in blocks) {
    switch (block) {
      case RichTaskList(:final items):
        for (final item in items) {
          yield item;
          yield* _taskItems(item.blocks);
        }
      case RichBulletList(:final items) || RichOrderedList(:final items):
        for (final item in items) {
          yield* _taskItems(item.blocks);
        }
      case RichBlockquote(:final blocks):
        yield* _taskItems(blocks);
      case RichTable(:final rows):
        for (final row in rows) {
          for (final cell in row.cells) {
            yield* _taskItems(cell.blocks);
          }
        }
      case RichParagraph() ||
          RichHeading() ||
          RichCodeBlock() ||
          RichHorizontalRule() ||
          RichImage():
        break;
    }
  }
}

Set<AttachmentRef> _attachmentImages(
  List<RichBlock> blocks,
  Set<AttachmentRef> found,
) {
  for (final block in blocks) {
    switch (block) {
      case RichImage(source: RichAttachmentImage(:final attachment)):
        found.add(attachment);
      case RichImage():
        break;
      case RichBulletList(:final items) || RichOrderedList(:final items):
        for (final item in items) {
          _attachmentImages(item.blocks, found);
        }
      case RichTaskList(:final items):
        for (final item in items) {
          final own = <RichBlock>[];
          final nested = <RichBlock>[];
          for (final inner in item.blocks) {
            (inner is RichBulletList ||
                        inner is RichOrderedList ||
                        inner is RichTaskList
                    ? nested
                    : own)
                .add(inner);
          }
          _attachmentImages(own, found);
          _attachmentImages(nested, found);
        }
      case RichBlockquote(:final blocks):
        _attachmentImages(blocks, found);
      case RichTable(:final rows):
        for (final row in rows) {
          for (final cell in row.cells) {
            _attachmentImages(cell.blocks, found);
          }
        }
      case RichParagraph() ||
          RichHeading() ||
          RichCodeBlock() ||
          RichHorizontalRule():
        break;
    }
  }
  return found;
}
