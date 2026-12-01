import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The JavaScript channel the editor page posts its messages to.
const editorChannelName = 'VikunjaEditor';

/// The editor page's commands; [heading], [setLink], [insertTable] and
/// [insertImage] take arguments, see [EditorCommand].
enum EditorCommandName {
  bold,
  italic,
  underline,
  strike,
  code,
  heading,
  bulletList,
  orderedList,
  taskList,
  blockquote,
  codeBlock,
  horizontalRule,
  setLink,
  unsetLink,
  insertTable,
  addRowAfter,
  addColumnAfter,
  deleteRow,
  deleteColumn,
  deleteTable,
  undo,
  redo,
  clearFormatting,
  insertImage,
}

@immutable
final class EditorCommand {
  const new(this.name, [this.args = const {}]);

  /// 0 is a paragraph.
  factory heading(int level) =>
      EditorCommand(EditorCommandName.heading, {'level': level});

  factory setLink(String href) =>
      EditorCommand(EditorCommandName.setLink, {'href': href});

  factory insertTable({required int rows, required int cols}) => EditorCommand(
    EditorCommandName.insertTable,
    {'rows': rows, 'cols': cols},
  );

  /// An attachment of this server by its address, which the page accepts
  /// only with the id the web gives it; [alt] is left out when empty.
  factory insertImage({
    required String src,
    required String id,
    String alt = '',
  }) => EditorCommand(EditorCommandName.insertImage, {
    'src': src,
    'id': id,
    if (alt.isNotEmpty) 'alt': alt,
  });

  final EditorCommandName name;
  final Map<String, Object> args;

  @override
  bool operator ==(Object other) =>
      other is EditorCommand &&
      other.name == name &&
      mapEquals(other.args, args);

  @override
  int get hashCode => Object.hash(name, Object.hashAllUnordered(args.keys));

  @override
  String toString() => 'EditorCommand(${name.name}, $args)';
}

/// CSS colours for the page, from the app's colour scheme, and the text
/// scale it applies to its own font size.
@immutable
final class EditorTheme {
  const new({
    required this.dark,
    required this.colors,
    required this.fontScale,
  });

  final bool dark;

  /// By the names the page knows: text, background, primary, outline,
  /// muted, surface, error, selection, link, codeBackground.
  final Map<String, String> colors;
  final double fontScale;

  Map<String, Object> toJson() => {
    'dark': dark,
    'colors': colors,
    'fontScale': fontScale,
  };

  @override
  bool operator ==(Object other) =>
      other is EditorTheme &&
      other.dark == dark &&
      other.fontScale == fontScale &&
      mapEquals(other.colors, colors);

  @override
  int get hashCode =>
      Object.hash(dark, fontScale, Object.hashAllUnordered(colors.values));
}

/// What the page needs to recognise the server's task links and
/// attachment images as the web does.
@immutable
final class EditorLinks {
  const new({required this.taskLinkBases, required this.apiRoot});

  final List<String> taskLinkBases;
  final String apiRoot;

  Map<String, Object> toJson() => {
    'taskLinkBases': taskLinkBases,
    'apiRoot': apiRoot,
  };
}

/// What the page shows of a task link in place of its address: [text], the
/// task's title, after its project when that is not the edited one's, and
/// [label], what screen readers read, which also says when it is [done].
@immutable
final class EditorTaskLinkTitle {
  const new({required this.text, required this.label, required this.done});

  final String text;
  final String label;
  final bool done;

  Map<String, Object> toJson() => {'text': text, 'label': label, 'done': done};

  @override
  bool operator ==(Object other) =>
      other is EditorTaskLinkTitle &&
      other.text == text &&
      other.label == label &&
      other.done == done;

  @override
  int get hashCode => Object.hash(text, label, done);

  @override
  String toString() => 'EditorTaskLinkTitle($text, done: $done)';
}

/// The page's texts in the app's language: [label] names the editor for
/// screen readers, [imageLabel] marks the images it does not show,
/// [shownImageLabel] names a shown one without an alt text, and
/// [locale] (a language tag) is the page's language, so that they are read
/// with its voice.
@immutable
final class EditorInit {
  const new({
    required this.html,
    required this.theme,
    required this.placeholder,
    required this.label,
    required this.imageLabel,
    required this.locale,
    required this.links,
    this.shownImageLabel = '',
  });

  final String html;
  final EditorTheme theme;
  final String placeholder;
  final String label;
  final String imageLabel;
  final String shownImageLabel;
  final String locale;
  final EditorLinks links;
}

/// A person picked from the suggestions; [id] is what the mention stores,
/// the username, as on the web.
@immutable
final class EditorMention {
  const new({required this.username, required this.label});

  final String username;
  final String label;

  String get id => username;

  @override
  bool operator ==(Object other) =>
      other is EditorMention &&
      other.username == username &&
      other.label == label;

  @override
  int get hashCode => Object.hash(username, label);
}

/// The marks and blocks at the cursor.
@immutable
final class EditorActive {
  const new({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.code = false,
    this.heading = 0,
    this.bulletList = false,
    this.orderedList = false,
    this.taskList = false,
    this.blockquote = false,
    this.codeBlock = false,
    this.link = false,
    this.linkHref,
    this.table = false,
  });

  factory fromJson(Map<String, Object?> json) {
    bool flag(String key) => json[key] == true;
    final heading = json['heading'];
    return EditorActive(
      bold: flag('bold'),
      italic: flag('italic'),
      underline: flag('underline'),
      strike: flag('strike'),
      code: flag('code'),
      heading: heading is num ? heading.toInt().clamp(0, 6) : 0,
      bulletList: flag('bulletList'),
      orderedList: flag('orderedList'),
      taskList: flag('taskList'),
      blockquote: flag('blockquote'),
      codeBlock: flag('codeBlock'),
      link: flag('link'),
      linkHref: switch (json['linkHref']) {
        final String href => href,
        _ => null,
      },
      table: flag('table'),
    );
  }

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool code;

  /// 0 for a paragraph; the toolbar offers levels 1 to 3, the web's text
  /// may hold up to 6.
  final int heading;
  final bool bulletList;
  final bool orderedList;
  final bool taskList;
  final bool blockquote;
  final bool codeBlock;
  final bool link;

  /// The address of the link at the cursor.
  final String? linkHref;
  final bool table;

  @override
  bool operator ==(Object other) =>
      other is EditorActive &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.strike == strike &&
      other.code == code &&
      other.heading == heading &&
      other.bulletList == bulletList &&
      other.orderedList == orderedList &&
      other.taskList == taskList &&
      other.blockquote == blockquote &&
      other.codeBlock == codeBlock &&
      other.link == link &&
      other.linkHref == linkHref &&
      other.table == table;

  @override
  int get hashCode => Object.hash(
    bold,
    italic,
    underline,
    strike,
    code,
    heading,
    bulletList,
    orderedList,
    taskList,
    blockquote,
    codeBlock,
    link,
    linkHref,
    table,
  );
}

@immutable
final class EditorState {
  const new({
    this.dirty = false,
    this.revision = 0,
    this.canUndo = false,
    this.canRedo = false,
    this.active = const EditorActive(),
  });

  /// The document differs from the one the page was given.
  final bool dirty;

  /// How many edits the page has made since it loaded its document; a new
  /// value means the document changed.
  final int revision;
  final bool canUndo;
  final bool canRedo;
  final EditorActive active;

  @override
  bool operator ==(Object other) =>
      other is EditorState &&
      other.dirty == dirty &&
      other.revision == revision &&
      other.canUndo == canUndo &&
      other.canRedo == canRedo &&
      other.active == active;

  @override
  int get hashCode => Object.hash(dirty, revision, canUndo, canRedo, active);
}

/// What the page reports, once its token checked out.
@immutable
sealed class EditorEvent {
  const new();
}

/// The page has loaded its document and takes commands.
final class EditorReady extends EditorEvent {
  const new();
}

final class EditorStateChanged extends EditorEvent {
  const new(this.state);

  final EditorState state;
}

/// The user typed `@` and [query] after it.
final class MentionQuery extends EditorEvent {
  const new(this.query);

  final String query;
}

final class MentionEnd extends EditorEvent {
  const new();
}

final class EditorHtml extends EditorEvent {
  const new(this.requestId, this.document);

  final int requestId;
  final EditorDocument document;
}

/// The page's attachment images, by URL, in order; sent whenever that
/// list changes.
final class EditorImagesWanted extends EditorEvent {
  const new(this.urls);

  final List<String> urls;
}

/// The page's task links, by address, in order; sent whenever that list
/// changes. At most [maxTaskLinks] are taken, each at most [maxHrefLength]
/// long.
final class EditorTaskLinksWanted extends EditorEvent {
  const new(this.hrefs);

  static const maxTaskLinks = 100;
  static const maxHrefLength = 2048;

  final List<String> hrefs;
}

/// The page failed; [message] carries no content of the document.
final class EditorFailed extends EditorEvent {
  const new(this.message);

  final String message;
}

/// The WebView's process ended after the page was ready (iOS ends it under
/// memory pressure): the page is blank and what it held is gone.
final class EditorStopped extends EditorEvent {
  const new();
}

/// The page's document as it serialises it, and whether that differs from
/// the one it was given, decided when it answered.
@immutable
final class EditorDocument {
  const new(this.html, {required this.dirty});

  final String html;
  final bool dirty;
}

/// Messages to the page, as the script that delivers them.
abstract final class EditorMessages {
  static String init(EditorInit init, {required String token}) => _script({
    'type': 'init',
    'token': token,
    'html': init.html,
    'readOnly': false,
    'theme': init.theme.toJson(),
    'l10n': {
      'placeholder': init.placeholder,
      'label': init.label,
      'image': init.imageLabel,
      'imageShown': init.shownImageLabel,
      'locale': init.locale,
    },
    'links': init.links.toJson(),
  });

  static String command(EditorCommand command, {required String token}) =>
      _script({
        'type': 'command',
        'token': token,
        'name': command.name.name,
        'args': command.args,
      });

  static String insertMention(EditorMention mention, {required String token}) =>
      _script({
        'type': 'insertMention',
        'token': token,
        'id': mention.id,
        'username': mention.username,
        'label': mention.label,
      });

  static String getHtml(int requestId, {required String token}) =>
      _script({'type': 'getHtml', 'token': token, 'requestId': requestId});

  static String setTheme(EditorTheme theme, {required String token}) =>
      _script({'type': 'setTheme', 'token': token, 'theme': theme.toJson()});

  static String imagePreviews(
    Map<String, String> previews, {
    required String token,
  }) =>
      _script({'type': 'imagePreviews', 'token': token, 'previews': previews});

  static String taskLinkTitles(
    Map<String, EditorTaskLinkTitle> titles, {
    required String token,
  }) => _script({
    'type': 'taskLinkTitles',
    'token': token,
    'titles': {
      for (final MapEntry(:key, :value) in titles.entries) key: value.toJson(),
    },
  });

  static String focus({required String token}) =>
      _script({'type': 'focus', 'token': token});

  static String setReadOnly({required bool readOnly, required String token}) =>
      _script({'type': 'setReadOnly', 'token': token, 'readOnly': readOnly});

  // JSON is a valid JavaScript literal, U+2028 and U+2029 included since
  // ES2019, so the payload needs no further escaping.
  static String _script(Map<String, Object?> message) =>
      'window.vikunja.receive(${jsonEncode(message)})';
}

/// [message] from the page as an event, or null when it is not one: not
/// JSON, an unknown type, or without [token]. Before the page has a token
/// ([token] null) only its `ready` counts, which carries none.
EditorEvent? decodeEditorMessage(String message, {required String? token}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(message);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, Object?>) return null;
  final type = decoded['type'];
  if (token == null) return type == 'ready' ? const EditorReady() : null;
  if (decoded['token'] != token) return null;
  return switch (type) {
    'state' => EditorStateChanged(
      EditorState(
        dirty: decoded['dirty'] == true,
        revision: switch (decoded['revision']) {
          final int revision when revision >= 0 => revision,
          _ => 0,
        },
        canUndo: decoded['canUndo'] == true,
        canRedo: decoded['canRedo'] == true,
        active: switch (decoded['active']) {
          final Map<String, Object?> active => EditorActive.fromJson(active),
          _ => const EditorActive(),
        },
      ),
    ),
    'mentionQuery' => MentionQuery(switch (decoded['query']) {
      final String query => query,
      _ => '',
    }),
    'mentionEnd' => const MentionEnd(),
    'images' => switch (decoded['urls']) {
      final List<Object?> urls => EditorImagesWanted([
        for (final url in urls)
          if (url is String) url,
      ]),
      _ => null,
    },
    'taskLinks' => switch (decoded['hrefs']) {
      final List<Object?> hrefs => EditorTaskLinksWanted([
        for (final href in hrefs.take(EditorTaskLinksWanted.maxTaskLinks))
          if (href is String &&
              href.length <= EditorTaskLinksWanted.maxHrefLength)
            href,
      ]),
      _ => null,
    },
    'html' => switch ((decoded['requestId'], decoded['html'])) {
      (final int requestId, final String html) => EditorHtml(
        requestId,
        EditorDocument(html, dirty: decoded['dirty'] == true),
      ),
      _ => null,
    },
    'error' => EditorFailed(switch (decoded['message']) {
      final String text => text,
      _ => '',
    }),
    _ => null,
  };
}
