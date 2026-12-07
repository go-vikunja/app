import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/readable_app_bar.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/widgets/adaptive_dialog_action.dart';
import 'package:vikunja_mobile/core/attachments/attachment_image_providers.dart';
import 'package:vikunja_mobile/core/repositories/attachment_repository.dart';
import 'package:vikunja_mobile/core/repositories/attachment_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/saved_filter_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_details_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/team_repository_providers.dart';
import 'package:vikunja_mobile/features/attachments/application/attachment_picker.dart';
import 'package:vikunja_mobile/features/attachments/presentation/attachment_messages.dart';
import 'package:vikunja_mobile/features/attachments/presentation/location_kept_prompt.dart';
import 'package:vikunja_mobile/features/attachments/presentation/preparing_files_row.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/app_bar_text_action.dart';
import 'package:vikunja_mobile/features/common/presentation/centered_scroll_view.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/file_size_text.dart';
import 'package:vikunja_mobile/features/common/presentation/loading_placeholder.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/description_editor/application/description_drafts.dart';
import 'package:vikunja_mobile/features/description_editor/application/description_target.dart';
import 'package:vikunja_mobile/features/description_editor/application/editor_bridge.dart';
import 'package:vikunja_mobile/features/description_editor/application/editor_image_previews.dart';
import 'package:vikunja_mobile/features/description_editor/application/editor_load.dart';
import 'package:vikunja_mobile/features/description_editor/application/editor_protocol.dart';
import 'package:vikunja_mobile/features/description_editor/application/mention_suggestions.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/editor_theme.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/editor_toolbar.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/link_sheet.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/mention_bar.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/webview_editor_bridge.dart';
import 'package:vikunja_mobile/features/inbox/application/local_task_lookup.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_change_failure.dart';
import 'package:vikunja_mobile/features/projects/application/project_access.dart';
import 'package:vikunja_mobile/features/projects/application/project_tree.dart';
import 'package:vikunja_mobile/features/projects/application/projects_provider.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/project_change_failure.dart';
import 'package:vikunja_mobile/features/smart_lists/application/smart_list_providers.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/saved_filter_failure.dart';
import 'package:vikunja_mobile/features/sync/application/offline_state.dart';
import 'package:vikunja_mobile/features/tasks/application/account_context_providers.dart';
import 'package:vikunja_mobile/features/tasks/application/label_providers.dart';
import 'package:vikunja_mobile/features/tasks/application/people_search.dart';
import 'package:vikunja_mobile/features/tasks/application/task_providers.dart'
    show taskByIdProvider;
import 'package:vikunja_mobile/features/tasks/presentation/details/comment_messages.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/inline_pills.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_failure.dart';

final _log = Logger('DescriptionEditor');

enum _Leave { save, discard }

enum _Changed { overwrite, reload }

/// How a write ended.
sealed class _Outcome {
  const new();
}

final class _Saved extends _Outcome {
  const new();
}

/// The page has said why.
final class _Refused extends _Outcome {
  const new();
}

/// The server's description is no longer the one the edit started from,
/// it is [current]; nothing was written.
final class _ChangedOnWeb extends _Outcome {
  const new(this.current);

  final String current;
}

/// The description as it is stored now and its project, whose people can
/// be mentioned where the page offers mentions.
typedef _Subject = ({String description, int? projectId});

/// Edits a task's, project's, label's or team's description, or the user's
/// own comment, in the bundled web editor. The editor starts from the
/// description as it was when the page opened; Save writes only when the
/// editor reports a change, and for a task or project asks first when the
/// description changed meanwhile. Pops with true once saved, with the
/// stored `TaskComment` for a comment.
///
/// The edit itself lives in the WebView, so the page keeps a copy of it at
/// most a moment behind, also while typing goes on: when the WebView's
/// process ends, Reload goes on from that copy. Each new copy is kept as a
/// draft too, which a later editor for the same description offers back
/// when the app was ended meanwhile; Save and Discard drop it, and so does
/// leaving with nothing unsaved.
///
/// A task's description can take images while online: each is uploaded as
/// an attachment of the task first and then inserted the way the web
/// writes it, into the reloaded page when the WebView stopped meanwhile;
/// saved from the copy or left before that, the page says it was not
/// added. Like every attachment image in the editor, it shows as a
/// preview the app loads, with a placeholder until that arrives or when
/// none can be had.
class DescriptionEditorPage extends ConsumerStatefulWidget {
  const new({required this.target, super.key});

  static const loadTimeout = Duration(seconds: 20);
  static const copyDelay = Duration(seconds: 1);
  static const draftTimeout = Duration(seconds: 2);

  final DescriptionTarget target;

  /// The space the suggestions take of [available], what the body leaves
  /// between the app bar and the keyboard, so that the editor keeps about
  /// [editorMinHeight] and never less than half of what the toolbar leaves.
  @visibleForTesting
  static double mentionBarMaxHeight({
    required double available,
    required double toolbarHeight,
    required double editorMinHeight,
  }) {
    final remaining = math.max(0, available - toolbarHeight).toDouble();
    return (remaining - editorMinHeight).clamp(
      math.min(48, remaining / 2),
      remaining / 2,
    );
  }

  @override
  ConsumerState<DescriptionEditorPage> createState() =>
      _DescriptionEditorPageState();
}

class _DescriptionEditorPageState extends ConsumerState<DescriptionEditorPage> {
  late final _mentions = MentionController(
    search: _searchPeople,
    known: _knownPeople,
  )..addListener(_announceSuggestions);
  late final DescriptionDrafts _drafts;
  late final AppLifecycleListener _lifecycle;
  EditorBridge? _bridge;
  StreamSubscription<EditorEvent>? _events;
  Timer? _loadTimer;
  Timer? _copyTimer;

  /// The description the edit started from: what Save compares the stored
  /// one with and sends as its base.
  String? _opened;

  /// The comment as the server stored the edit.
  TaskComment? _savedComment;

  /// What this page load started from when that is not [_opened]: the
  /// copy of an edit after the WebView stopped, or a draft. It counts as a
  /// change even while the page reports none.
  String? _restored;

  /// The latest copy of the edit, null while there is none.
  String? _copy;

  /// The copy as this page last wrote it to the draft, null when it wrote
  /// none or dropped it.
  String? _drafted;

  /// Draft writes one after the other, so that a later one wins.
  Future<void> _draftWrites = Future.value();
  String? _account;
  IdResolver? _resolveId;
  int? _projectId;
  EditorTheme? _theme;
  var _starting = false;
  EditorLoad _load = EditorLoad.loading;
  var _saving = false;
  var _closing = false;
  var _gone = false;

  /// Why the task's description cannot be saved now, as of the last build.
  String? _taskLock;
  var _editingLink = false;
  var _searching = false;

  /// The image pick under way, until its file is ready; cancelled by the
  /// preparing row's Cancel, by a Save from the leave dialog and when the
  /// page goes.
  PickCancel? _imagePick;
  var _preparingImage = false;
  var _saveRuns = 0;

  /// The image being uploaded: cancelled when the page goes, waited for by
  /// a Save chosen meanwhile.
  ({CancelToken cancel, Future<void> done})? _imageUpload;

  /// The upload a Save waits for, which Back stops.
  CancelToken? _awaitedUpload;

  /// An image uploaded while its page load stopped or gave way to a reload:
  /// it goes into the next one once that is ready, unless the edit is saved
  /// from its copy or left before.
  TaskAttachment? _pendingImage;

  /// What the current page load recognises attachment images by.
  EditorLinks? _links;
  EditorImagePreviews? _previews;

  /// What the page shows of the editor's state; the revision is in
  /// [_revision].
  var _state = const EditorState();
  var _revision = 0;

  bool get _ready => _load == EditorLoad.ready;

  bool get _unsaved => hasUnsavedEdit(
    load: _load,
    dirty: _state.dirty,
    restored: _restored,
    copy: _copy,
  );

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(descriptionDraftsProvider);
    _lifecycle = AppLifecycleListener(onHide: () => unawaited(_keepDraft()));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTheme();
  }

  @override
  void dispose() {
    _imagePick?.cancel();
    _imageUpload?.cancel.cancel();
    _lifecycle.dispose();
    _copyTimer?.cancel();
    _stop();
    _mentions.dispose();
    // The fallback for a removal that bypasses the PopScope, as a sign-out
    // or `go` does: an unsaved edit, or a draft still offered, stays for the
    // next editor.
    if (_account case final account?
        when _opened != null && !_closing && !_unsaved) {
      _queueDraftWrite(
        () => _drafts.discard(account: account, target: widget.target),
      );
    }
    super.dispose();
  }

  AsyncValue<_Subject?> _watchSubject() => switch (widget.target) {
    TaskDescriptionTarget(:final taskId) =>
      ref
          .watch(taskByIdProvider(taskId))
          .whenData(
            (task) => task == null
                ? null
                : (description: task.description, projectId: task.projectId),
          ),
    ProjectDescriptionTarget(:final projectId) =>
      ref.watch(projectsProvider).whenData((projects) {
        for (final project in projects) {
          if (project.id == projectId) {
            return (description: project.description, projectId: projectId);
          }
        }
        return null;
      }),
    LabelDescriptionTarget(:final labelId) =>
      ref
          .watch(labelByIdProvider(labelId))
          .whenData(
            (label) => label == null
                ? null
                : (description: label.description, projectId: null),
          ),
    SavedFilterDescriptionTarget(:final pseudoProjectId) =>
      ref.watch(savedFiltersProvider).whenData((filters) {
        for (final filter in filters) {
          if (filter.projectId == pseudoProjectId) {
            return (description: filter.description, projectId: null);
          }
        }
        return null;
      }),
    TeamDescriptionTarget(:final description) => AsyncValue.data((
      description: description,
      projectId: null,
    )),
    CommentTarget(:final comment, :final projectId) => AsyncValue.data((
      description: comment.html,
      projectId: projectId,
    )),
  };

  String? _storedDescription() => switch (widget.target) {
    TaskDescriptionTarget(:final taskId) =>
      ref.read(taskByIdProvider(taskId)).value?.description,
    ProjectDescriptionTarget(:final projectId) =>
      ref.read(projectByIdProvider(projectId))?.description,
    // Only their creator, owner or a team admin changes these; nothing to
    // compare.
    LabelDescriptionTarget() ||
    SavedFilterDescriptionTarget() ||
    TeamDescriptionTarget() => null,
    CommentTarget(:final comment) => comment.html,
  };

  // Only where the web offers mentions and the server notifies them; the
  // web's other descriptions drop one.
  bool get _offersMentions => switch (widget.target) {
    TaskDescriptionTarget() || CommentTarget() => true,
    ProjectDescriptionTarget() ||
    LabelDescriptionTarget() ||
    SavedFilterDescriptionTarget() ||
    TeamDescriptionTarget() => false,
  };

  void _stop() {
    _loadTimer?.cancel();
    unawaited(_events?.cancel());
    _previews?.close();
    _previews = null;
    _bridge?.dispose();
    _bridge = null;
  }

  /// Offers a draft the app kept for this description before starting
  /// from [stored]; one declined, or saved already, is dropped.
  Future<void> _open(String stored) async {
    final account = _account = ref.read(activeAccountIdProvider);
    final resolveId = _resolveId = _idResolver();
    DescriptionDraft? draft;
    if (account != null) {
      try {
        draft = await _drafts.read(
          account: account,
          target: widget.target,
          resolveId: resolveId,
        );
      } on Object catch (error) {
        _log.warning('Reading the draft failed: ${error.runtimeType}');
      }
    }
    if (!mounted) return;
    if (draft == null || account == null) {
      _start(stored);
      return;
    }
    // Closed from outside, the offer was not answered: restored, the edit
    // counts as unsaved, so leaving asks.
    final restore = draft.html != stored && (await _askToRestore() ?? true);
    if (!mounted) return;
    if (restore) {
      _start(draft.base, restored: draft.html);
    } else {
      _queueDraftWrite(
        () => _drafts.discard(
          account: account,
          target: widget.target,
          resolveId: resolveId,
        ),
      );
      _start(stored);
    }
  }

  /// Follows a task's or a label's temporary id through the account's
  /// tasks or labels, which know the server id once the create was
  /// answered.
  IdResolver? _idResolver() {
    switch (widget.target) {
      case TaskDescriptionTarget():
        final tasks = ref.read(taskRepositoryProvider);
        if (tasks == null) return null;
        return (id) async => (await findLocalTask(tasks, id))?.id ?? id;
      case LabelDescriptionTarget():
        final labels = ref.read(labelRepositoryProvider);
        if (labels == null) return null;
        return (id) async => (await labels.watchLabel(id).first)?.id ?? id;
      case _:
        return null;
    }
  }

  /// A fresh page load of the edit that started from [opened]: [restored]
  /// when given, else [opened] itself. A reload throws away what the old
  /// load held.
  void _start(String opened, {String? restored}) {
    _stop();
    _copyTimer?.cancel();
    _mentions.end();
    final bridge = ref.read(editorBridgeFactoryProvider)();
    final theme = editorThemeOf(context);
    final bases = ref.read(activeLinkBasesProvider);
    final links = _links = editorLinksOf(bases);
    final l10n = context.l10n;
    setState(() {
      _bridge = bridge;
      _opened = opened;
      _restored = restored;
      _copy = restored;
      _theme = theme;
      _load = EditorLoad.loading;
      _state = const EditorState();
      _revision = 0;
    });
    _syncDraft();
    final details = ref.read(taskDetailsRepositoryProvider);
    _previews = switch (ref.read(attachmentImagesProvider)) {
      final images? => EditorImagePreviews(
        images: images,
        roots: bases?.taskLinkBases ?? const [],
        attachmentsOf: details == null
            ? null
            : (taskId) async =>
                  (await details.storedDetails(taskId))?.value.attachments,
      ),
      null => null,
    };
    _events = bridge.events.listen(_onEvent);
    _loadTimer = Timer(DescriptionEditorPage.loadTimeout, _fail);
    unawaited(
      bridge
          .start(
            EditorInit(
              html: restored ?? opened,
              theme: theme,
              placeholder: _editsComment
                  ? l10n.commentComposerHint
                  : l10n.descriptionEditorPlaceholder,
              label: _title(l10n),
              imageLabel: l10n.descriptionEditorImage,
              shownImageLabel: l10n.descriptionEditorImageShown,
              locale: Localizations.localeOf(context).toLanguageTag(),
              links: links,
            ),
            background: Theme.of(context).colorScheme.surface,
          )
          .catchError((Object error) {
            _log.warning('The editor did not load: ${error.runtimeType}');
            _fail();
          }),
    );
  }

  void _fail() {
    _loadTimer?.cancel();
    if (!mounted) return;
    final next = _load.next(EditorLoadEvent.failed);
    if (next != _load) setState(() => _load = next);
  }

  void _onEvent(EditorEvent event) {
    if (!mounted) return;
    switch (event) {
      case EditorReady():
        _loadTimer?.cancel();
        setState(() => _load = _load.next(EditorLoadEvent.ready));
        if (!_ready) return;
        _syncTheme();
        unawaited(_bridge?.focus());
        unawaited(_insertPendingImage());
      case EditorStateChanged(:final state):
        final edited =
            state.revision != _revision || state.dirty != _state.dirty;
        _revision = state.revision;
        // Typing reports a new revision up to every 50 ms; only the copy
        // needs it.
        final shown = EditorState(
          dirty: state.dirty,
          canUndo: state.canUndo,
          canRedo: state.canRedo,
          active: state.active,
        );
        if (shown != _state) setState(() => _state = shown);
        if (!state.dirty) {
          _copyTimer?.cancel();
          _copy = _restored;
          _syncDraft();
        } else if (edited && !(_copyTimer?.isActive ?? false)) {
          // Not restarted by later edits, so that the copy is at most this
          // old while typing goes on.
          _copyTimer = Timer(
            DescriptionEditorPage.copyDelay,
            () => unawaited(_takeCopy()),
          );
        }
      case MentionQuery(:final query):
        if (_offersMentions) _mentions.query(query);
      case MentionEnd():
        _mentions.end();
      case EditorImagesWanted(:final urls):
        if (_bridge case final bridge?) {
          unawaited(_previews?.provide(urls, bridge.setImagePreviews));
        }
      case EditorTaskLinksWanted(:final hrefs):
        if (_bridge case final bridge?) {
          unawaited(_sendTaskLinkTitles(bridge, hrefs));
        }
      case EditorStopped():
        _copyTimer?.cancel();
        _mentions.end();
        setState(() {
          _load = _load.next(EditorLoadEvent.stopped);
          _saving = false;
          _state = const EditorState();
        });
      case EditorFailed():
        if (_ready) {
          _log.warning('The editor reported a failure');
        } else {
          _fail();
        }
      case EditorHtml():
        break;
    }
  }

  /// What the reader shows of each task link of [hrefs] whose task is on
  /// this device ([taskLinkTitle]); others keep their address.
  Future<void> _sendTaskLinkTitles(
    EditorBridge bridge,
    List<String> hrefs,
  ) async {
    final bases = ref.read(activeLinkBasesProvider);
    final tasks = ref.read(taskRepositoryProvider);
    if (bases == null || tasks == null) return;
    final l10n = context.l10n;
    final titles = <String, EditorTaskLinkTitle>{};
    for (final href in hrefs) {
      final taskId = parseTaskIdFromUrl(href, bases: bases.taskLinkBases);
      if (taskId == null) continue;
      final Task? task;
      try {
        task = await findLocalTask(tasks, taskId);
      } on Object catch (error) {
        _log.fine('Reading a linked task failed: ${error.runtimeType}');
        continue;
      }
      if (!mounted) return;
      if (task == null) continue;
      final (:text, :label) = taskLinkTitle(
        task,
        ref.read(projectByIdProvider(task.projectId)),
        projectId: _projectId,
        l10n: l10n,
      );
      titles[href] = EditorTaskLinkTitle(
        text: text,
        label: label,
        done: task.done,
      );
    }
    // The page names them before it reports itself ready.
    if (titles.isEmpty ||
        !identical(bridge, _bridge) ||
        _load == EditorLoad.stopped) {
      return;
    }
    await bridge.setTaskLinkTitles(titles);
  }

  /// With [force], the copy is written as the draft even when this page
  /// wrote the same before.
  Future<void> _takeCopy({bool force = false}) async {
    final bridge = _bridge;
    if (bridge != null && _ready) {
      try {
        final document = await bridge.html().timeout(
          DescriptionEditorPage.draftTimeout,
        );
        if (!mounted || !identical(bridge, _bridge) || !_ready) return;
        _copy = document.dirty ? document.html : _restored;
      } on Object catch (error) {
        _log.fine('Copying the edit failed: ${error.runtimeType}');
        if (!mounted) return;
      }
    }
    _syncDraft(force: force);
  }

  /// A copy at once when the app leaves the screen: the system may end it
  /// in the background, and with it the WebView. Written even when this
  /// page wrote it before, as another editor of the same description may
  /// have replaced or dropped it since.
  Future<void> _keepDraft() async {
    if (!_closing && _unsaved) await _takeCopy(force: true);
  }

  /// Writes the copy as the draft when it changed, or with [force], and
  /// drops the draft once nothing is unsaved.
  void _syncDraft({bool force = false}) {
    final copy = _copy;
    final opened = _opened;
    final account = _account;
    final resolveId = _resolveId;
    if (opened == null || account == null) return;
    if (copy == _drafted && (!force || copy == null)) return;
    _drafted = copy;
    _queueDraftWrite(() async {
      // Signed out, the page stays until the next frame, which a hidden app
      // does not draw; the sign-out has wiped this account's draft by then.
      if (!mounted ||
          _closing ||
          ref.read(activeAccountIdProvider) != account) {
        return;
      }
      if (copy == null) {
        await _drafts.discard(
          account: account,
          target: widget.target,
          resolveId: resolveId,
        );
      } else {
        await _drafts.save(
          DescriptionDraft(html: copy, base: opened),
          account: account,
          target: widget.target,
          resolveId: resolveId,
        );
      }
    });
  }

  void _queueDraftWrite(Future<void> Function() write) {
    _draftWrites = _draftWrites
        .then((_) => write())
        .catchError(
          (Object error) =>
              _log.warning('Writing the draft failed: ${error.runtimeType}'),
        );
  }

  void _announceSuggestions() {
    final suggestions = _mentions.value;
    final arrived = _searching && suggestions.active && !suggestions.searching;
    _searching = suggestions.searching;
    if (!arrived || suggestions.people.isEmpty || !mounted) return;
    announce(
      context,
      context.l10n.editorMentionsFound(suggestions.people.length),
    );
  }

  void _syncTheme() {
    final bridge = _bridge;
    if (bridge == null || !_ready) return;
    final theme = editorThemeOf(context);
    if (theme == _theme) return;
    _theme = theme;
    unawaited(bridge.setTheme(theme));
  }

  void _command(EditorCommand command) => unawaited(_bridge?.command(command));

  /// The link at the cursor, with its address, or a new one.
  Future<void> _editLink() async {
    if (_editingLink) return;
    _editingLink = true;
    final active = _state.active;
    final LinkEdit? edit;
    try {
      edit = await showLinkSheet(
        context,
        href: active.link ? active.linkHref ?? '' : '',
        hasLink: active.link,
      );
    } finally {
      _editingLink = false;
    }
    final bridge = _bridge;
    if (!mounted || bridge == null) return;
    switch (edit) {
      case SetLink(:final href):
        await bridge.command(EditorCommand.setLink(href));
      case RemoveLink():
        await bridge.command(const EditorCommand(EditorCommandName.unsetLink));
      case null:
        break;
    }
    await bridge.focus();
  }

  /// The note for a task whose project is archived or known to be read
  /// only, which a sync can bring while the editor is open: the server
  /// would refuse the change, which would end as a sync problem. Null for
  /// other descriptions and an unknown permission.
  String? _watchTaskLock() {
    if (widget.target case TaskDescriptionTarget(:final taskId)) {
      final projectId = ref.watch(
        taskByIdProvider(taskId).select((task) => task.value?.projectId),
      );
      if (projectId == null) return null;
      final projects = ref.watch(projectsProvider).value ?? const <Project>[];
      final byId = {for (final project in projects) project.id: project};
      final l10n = context.l10n;
      if (isArchivedInTree(projectId, byId)) return l10n.projectArchivedNote;
      if (ref.watch(projectAccessProvider(projectId)).isReadOnly) {
        return l10n.shareReadOnlyProjectNote;
      }
    }
    return null;
  }

  /// The task an image would be attached to: online, on the server
  /// already, outside archived projects, on a server that takes
  /// attachments; null otherwise and for a project's description.
  int? _imageTaskId() {
    if (widget.target case TaskDescriptionTarget(:final taskId)) {
      final task = ref.watch(taskByIdProvider(taskId)).value;
      final attachments = ref.watch(attachmentRepositoryProvider);
      if (task == null ||
          task.id <= 0 ||
          !(attachments?.uploadsEnabled ?? false) ||
          ref.watch(offlineProvider) != null) {
        return null;
      }
      final projects = ref.watch(projectsProvider).value ?? const <Project>[];
      final byId = {for (final project in projects) project.id: project};
      return isArchivedInTree(task.projectId, byId) ? null : task.id;
    }
    return null;
  }

  /// Picks one image, uploads it to the task and inserts it at the cursor,
  /// of the page load ready by then; leaving the page cancels the pick's
  /// preparing or the upload. The picker's copy goes either way.
  Future<void> _insertImage(AttachmentSource source, int taskId) async {
    final attachments = ref.read(attachmentRepositoryProvider);
    if (attachments == null ||
        _bridge == null ||
        _imagePick != null ||
        _imageUpload != null ||
        _pendingImage != null) {
      return;
    }
    final l10n = context.l10n;
    final pickCancel = PickCancel();
    setState(() => _imagePick = pickCancel);
    final PickedFiles pick;
    try {
      pick = await ref
          .read(attachmentPickerProvider)
          .pick(
            source,
            maxBytes: attachments.maxUploadBytes,
            imagesOnly: true,
            multiple: false,
            cancel: pickCancel,
            onPreparing: () {
              if (mounted) setState(() => _preparingImage = true);
            },
          );
    } on Object catch (error) {
      _log.warning('Picking an image failed: ${error.runtimeType}');
      if (mounted) _showMessage(l10n.attachmentPickFailed);
      return;
    } finally {
      _imagePick = null;
      _preparingImage = false;
      if (mounted) setState(() {});
    }
    final picked = pick.files.firstOrNull;
    if (picked == null) {
      if (!mounted) return;
      if (pick.tooLarge.isNotEmpty) {
        _showMessage(
          l10n.attachmentFileTooLargeLimit(
            formatFileSize(l10n, attachments.maxUploadBytes),
          ),
        );
      } else if (pick.failed.isNotEmpty) {
        _showMessage(l10n.attachmentPickFailed);
      }
      return;
    }
    final upload =
        mounted &&
        (await withoutUnwantedLocations(context, [picked])).isNotEmpty;
    if (!upload || !mounted) {
      unawaited(_deletePicked(picked));
      return;
    }
    final cancel = CancelToken();
    final done = Completer<void>();
    setState(() => _imageUpload = (cancel: cancel, done: done.future));
    try {
      final attachment = await attachments.uploadNow(
        taskId,
        File(picked.path),
        fileName: safeFileName(picked.name),
        mimeType: picked.mimeType,
        cancel: cancel,
      );
      if (cancel.isCancelled || !mounted) return;
      setState(() => _pendingImage = attachment);
      await _insertPendingImage();
    } on Object catch (error) {
      if (cancel.isCancelled) return;
      _log.warning('Uploading an image failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) _showMessage(attachmentFailureText(l10n, error));
    } finally {
      unawaited(_deletePicked(picked));
      done.complete();
      if (mounted) setState(() => _imageUpload = null);
    }
  }

  /// The uploaded image that waits, inserted the way the web writes it once
  /// the current page load is ready.
  Future<void> _insertPendingImage() async {
    final attachment = _pendingImage;
    final bridge = _bridge;
    final links = _links;
    if (attachment == null || bridge == null || links == null || !_ready) {
      return;
    }
    setState(() => _pendingImage = null);
    _previews?.addUploaded(attachment);
    final l10n = context.l10n;
    await bridge.command(
      EditorCommand.insertImage(
        src: attachmentImageSrc(
          links,
          taskId: attachment.taskId,
          attachmentId: attachment.id,
        ),
        id: attachmentImageId(
          taskId: attachment.taskId,
          attachmentId: attachment.id,
        ),
      ),
    );
    if (!mounted) return;
    announce(context, l10n.editorImageInserted);
  }

  void _cancelImagePick() {
    _imagePick?.cancel();
    setState(() => _preparingImage = false);
  }

  static Future<void> _deletePicked(PickedFile picked) async {
    try {
      final file = File(picked.path);
      if (file.existsSync()) await file.delete();
    } on FileSystemException catch (error) {
      _log.info('Could not delete a picked image: ${error.osError?.errorCode}');
    }
  }

  Future<List<User>> _searchPeople(String query) async {
    // The server's user search refuses a link-share guest.
    if (ref.read(activeAccountIsGuestProvider)) {
      return filterUsers(await _knownPeople(), query);
    }
    final users = ref.read(userRepositoryProvider);
    final projectId = _projectId;
    if (users == null || projectId == null) {
      throw const NetworkFailure(NetworkProblem.unreachable);
    }
    return await users.searchAssignees(projectId, query);
  }

  Future<List<User>> _knownPeople() async =>
      await ref.read(userRepositoryProvider)?.knownUsers() ?? const [];

  void _mention(User user) {
    _mentions.end();
    unawaited(
      _bridge?.insertMention(
        EditorMention(username: user.username, label: user.displayName),
      ),
    );
  }

  void _showMessage(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    if (_saving) return;
    final run = ++_saveRuns;
    // Only the leave dialog saves while a picked image is prepared: the
    // save goes on without it.
    if (_preparingImage) {
      _cancelImagePick();
      _showMessage(context.l10n.editorImageNotAdded);
    }
    // Only the leave dialog saves during an upload: the image goes in first,
    // unless Back stops the upload meanwhile.
    if (_imageUpload case (:final cancel, :final done)?) {
      setState(() => _saving = true);
      _awaitedUpload = cancel;
      try {
        await Future.any<Object?>([done, cancel.whenCancel]);
      } finally {
        if (run == _saveRuns) _awaitedUpload = null;
      }
      // The page stopped meanwhile, which ends a save, or a Save chosen
      // after that took over.
      if (!mounted || !_saving || run != _saveRuns) return;
    }
    final opened = _opened;
    final bridge = _ready ? _bridge : null;
    final copy = _copy;
    if (opened == null || (bridge == null && copy == null)) {
      if (_saving) setState(() => _saving = false);
      return;
    }
    final l10n = context.l10n;
    setState(() => _saving = true);
    final String html;
    if (bridge != null) {
      final EditorDocument document;
      try {
        // Whatever is typed after the answer would be lost on closing.
        await bridge.setReadOnly(readOnly: true);
        document = await bridge.html();
      } on Object catch (error) {
        _log.warning(
          'Reading the edited description failed: '
          '${error.runtimeType}',
        );
        if (!mounted) return;
        _resume();
        _showMessage(
          _editsComment
              ? l10n.commentFailedSave
              : l10n.descriptionEditorSaveFailed,
        );
        return;
      }
      if (!mounted) return;
      // The page's state may lag behind its document; this answer does not.
      // A clean editor's HTML can still differ from the stored one,
      // normalised the way the web would on its next save; writing it is no
      // edit.
      if (!document.dirty && _restored == null) {
        _close(saved: false);
        return;
      }
      html = document.html;
    } else {
      html = copy!;
    }
    if (unchangedDescription(opened, html)) {
      _close(saved: false);
      return;
    }
    if (_refusedByLock()) return;
    var base = opened;
    var changed = switch (_storedDescription()) {
      final stored? when stored != opened => stored,
      _ => null,
    };
    for (;;) {
      if (changed != null) {
        setState(() => _saving = false);
        final choice = await _askAboutChange();
        if (!mounted) return;
        switch (choice) {
          case null:
            _resume();
            return;
          case _Changed.reload:
            _start(changed);
            return;
          case _Changed.overwrite:
            base = changed;
            setState(() => _saving = true);
        }
        // A sync can lock the task while the question is open.
        if (_refusedByLock()) return;
      }
      final outcome = await _write(html, base: base);
      if (!mounted) return;
      switch (outcome) {
        case _Saved():
          _close(saved: true);
          return;
        case _Refused():
          _resume();
          return;
        case _ChangedOnWeb(:final current):
          changed = current;
      }
    }
  }

  /// Whether the task's lock refused the save, with its note; the text
  /// stays in the editor and its draft.
  bool _refusedByLock() {
    final note = _taskLock;
    if (note == null) return false;
    _resume();
    _showMessage(note);
    return true;
  }

  /// Back to editing after a save that did not close the page.
  void _resume() {
    setState(() => _saving = false);
    final bridge = _bridge;
    if (!_ready || bridge == null) return;
    unawaited(bridge.setReadOnly(readOnly: false).then((_) => bridge.focus()));
  }

  /// The task's change goes through the outbox and never fails for
  /// network reasons; the project's goes to the server and may.
  Future<_Outcome> _write(String html, {required String base}) async {
    final l10n = context.l10n;
    try {
      switch (widget.target) {
        case TaskDescriptionTarget(:final taskId):
          final repository = ref.read(taskRepositoryProvider);
          if (repository == null) return const _Refused();
          // A queued create may have been answered while editing.
          final id = ref.read(taskByIdProvider(taskId)).value?.id ?? taskId;
          if (!await repository.updateDescription(id, html, base: base)) {
            if (mounted) _showMessage(l10n.taskEditGoneBody);
            return const _Refused();
          }
        case ProjectDescriptionTarget(:final projectId):
          final repository = ref.read(projectRepositoryProvider);
          if (repository == null) return const _Refused();
          final current = await repository.updateDescription(
            projectId,
            html,
            base: base,
          );
          if (current != null) return _ChangedOnWeb(current);
        case LabelDescriptionTarget(:final labelId):
          final repository = ref.read(labelRepositoryProvider);
          if (repository == null) return const _Refused();
          await repository.update(labelId, LabelChanges(description: html));
        case SavedFilterDescriptionTarget(:final pseudoProjectId):
          final repository = ref.read(savedFilterRepositoryProvider);
          if (repository == null) return const _Refused();
          await repository.updateDescription(pseudoProjectId, html);
        case TeamDescriptionTarget(:final teamId):
          final repository = ref.read(teamRepositoryProvider);
          if (repository == null) return const _Refused();
          await repository.update(teamId, TeamChanges(description: html));
        case CommentTarget(:final taskId, :final comment):
          final repository = ref.read(taskDetailsRepositoryProvider);
          if (repository == null) return const _Refused();
          // The server would store whitespace; the web sends no empty edit.
          if (parseRichText(
            html,
            apiRoot: Uri(),
            taskLinkBases: const [],
          ).isEmpty) {
            _showMessage(l10n.commentEmptyRefused);
            return const _Refused();
          }
          _savedComment = await repository.editComment(
            taskId,
            comment,
            CommentDraft(html),
          );
      }
      return const _Saved();
    } on Object catch (error) {
      _log.warning('Saving a description failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) {
        _showMessage(switch (widget.target) {
          TaskDescriptionTarget() => l10n.descriptionEditorSaveFailed,
          ProjectDescriptionTarget() => projectChangeFailureText(
            l10n,
            error,
            ProjectChange.edit,
          ),
          LabelDescriptionTarget() => labelChangeFailureText(l10n, error),
          SavedFilterDescriptionTarget() => savedFilterFailureText(
            l10n,
            error,
            fromForm: true,
          ),
          TeamDescriptionTarget() => teamFailureText(
            l10n,
            error,
            TeamChange.edit,
          ),
          CommentTarget() => commentFailureText(l10n, error, CommentWrite.save),
        });
      }
      return const _Refused();
    }
  }

  void _close({required bool saved}) {
    if (_account case final account?) {
      final resolveId = _resolveId;
      _queueDraftWrite(
        () => _drafts.discard(
          account: account,
          target: widget.target,
          resolveId: resolveId,
        ),
      );
    }
    setState(() => _closing = true);
    GoRouter.of(context).pop(saved ? _savedComment ?? true : false);
  }

  /// Null keeps editing: both other choices lose one of the two changes.
  Future<_Changed?> _askAboutChange() {
    final l10n = context.l10n;
    return showAdaptiveDialog<_Changed>(
      context: context,
      barrierDismissible: true,
      builder: (context) => AlertDialog.adaptive(
        scrollable: true,
        title: Text(l10n.descriptionEditorChangedTitle),
        content: Text(l10n.descriptionEditorChangedBody),
        actions: [
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            isDefault: true,
            child: Text(l10n.taskEditKeepEditing),
          ),
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(_Changed.reload),
            isDestructive: true,
            child: Text(l10n.descriptionEditorReload),
          ),
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(_Changed.overwrite),
            isDestructive: true,
            child: Text(l10n.descriptionEditorOverwrite),
          ),
        ],
      ),
    );
  }

  /// Answered only by its buttons: leaving it otherwise would decide
  /// against the draft unseen. Null when something else closed it.
  Future<bool?> _askToRestore() {
    final l10n = context.l10n;
    return showAdaptiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog.adaptive(
          scrollable: true,
          title: Text(l10n.descriptionEditorRestoreTitle),
          content: Text(
            _editsComment
                ? l10n.commentEditorRestoreBody
                : l10n.descriptionEditorRestoreBody,
          ),
          actions: [
            AdaptiveDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              isDestructive: true,
              child: Text(l10n.taskEditDiscard),
            ),
            AdaptiveDialogAction(
              onPressed: () => Navigator.of(context).pop(true),
              isDefault: true,
              child: Text(l10n.descriptionEditorRestore),
            ),
          ],
        ),
      ),
    );
  }

  /// Without Save when the description has gone meanwhile. While a Save
  /// waits for an image, stops its upload instead, so that the Save goes on
  /// without it.
  Future<void> _confirmLeave() async {
    if (_closing) return;
    if (_saving) {
      if (_awaitedUpload case final upload? when !upload.isCancelled) {
        upload.cancel();
        _showMessage(context.l10n.editorImageNotAdded);
      }
      return;
    }
    final l10n = context.l10n;
    final choice = await showAdaptiveDialog<_Leave>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        scrollable: true,
        title: Text(
          _editsComment
              ? l10n.commentEditorLeaveTitle
              : l10n.descriptionEditorLeaveTitle,
        ),
        content: Text(
          _editsComment
              ? l10n.commentEditorLeaveBody
              : l10n.descriptionEditorLeaveBody,
        ),
        actions: [
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            isDefault: _gone,
            child: Text(l10n.taskEditKeepEditing),
          ),
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(_Leave.discard),
            isDestructive: true,
            child: Text(l10n.taskEditDiscard),
          ),
          if (!_gone)
            AdaptiveDialogAction(
              onPressed: () => Navigator.of(context).pop(_Leave.save),
              isDefault: true,
              child: Text(l10n.taskEditSave),
            ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case _Leave.save:
        await _save();
      case _Leave.discard:
        _close(saved: false);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final subject = _watchSubject();
    if (subject.value case final subject?) {
      _projectId = subject.projectId;
      if (_opened == null && !_starting) {
        _starting = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_open(subject.description));
        });
      }
    }
    final bridge = _bridge;
    final gone = _gone = subject.hasValue && subject.value == null && !_closing;
    final unsaved = _unsaved;
    final imageTaskId = _imageTaskId();
    _taskLock = _watchTaskLock();
    final uploadingImage = _imageUpload != null;
    final preparingImage = _preparingImage;

    final content = gone
        ? CenteredScrollView(
            maxWidth: ReadableWidth.form,
            child: switch (widget.target) {
              TaskDescriptionTarget() => EmptyState(
                icon: Icons.search_off,
                title: l10n.taskEditGoneTitle,
                body: l10n.taskEditGoneBody,
              ),
              ProjectDescriptionTarget() => EmptyState(
                icon: Icons.search_off,
                title: l10n.projectGoneTitle,
                body: l10n.projectGoneBody,
              ),
              LabelDescriptionTarget() => EmptyState(
                icon: Icons.label_off_outlined,
                title: l10n.labelsGoneTitle,
                body: l10n.labelsGoneBody,
              ),
              SavedFilterDescriptionTarget() => EmptyState(
                icon: Icons.filter_list_off,
                title: l10n.smartListFilterGoneTitle,
                body: l10n.smartListFilterGoneBody,
              ),
              // Never gone: the page holds the comment or team's text.
              TeamDescriptionTarget() ||
              CommentTarget() => const SizedBox.shrink(),
            },
          )
        : LayoutBuilder(
            builder: (context, constraints) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  // A box around the view, not an inset in a scroll view:
                  // the page in the WebView scrolls itself.
                  child: ReadableWidth(
                    maxWidth: ReadableWidth.form,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (bridge != null)
                          KeyedSubtree(
                            key: ObjectKey(bridge),
                            child: bridge.buildView(context),
                          ),
                        if (_load case EditorLoad.failed || EditorLoad.stopped)
                          ColoredBox(
                            color: colors.surface,
                            child: CenteredScrollView(
                              child: _LoadFailure(
                                message: _load == EditorLoad.failed
                                    ? l10n.descriptionEditorFailed
                                    : _copy != null
                                    ? l10n.descriptionEditorStoppedKept
                                    : l10n.descriptionEditorStoppedLost,
                                action: _load == EditorLoad.stopped
                                    ? l10n.descriptionEditorReload
                                    : l10n.retry,
                                onRetry: () =>
                                    _start(_opened ?? '', restored: _copy),
                              ),
                            ),
                          )
                        else if (_load == EditorLoad.loading)
                          ColoredBox(
                            color: colors.surface,
                            child: CenteredScrollView(
                              child: LoadingPlaceholder(
                                label: l10n.descriptionEditorLoading,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ValueListenableBuilder(
                  valueListenable: _mentions,
                  builder: (context, suggestions, _) => suggestions.active
                      ? MentionBar(
                          suggestions: suggestions,
                          onPick: _mention,
                          maxHeight: DescriptionEditorPage.mentionBarMaxHeight(
                            available: constraints.maxHeight,
                            toolbarHeight: EditorToolbar.heightOf(context),
                            editorMinHeight: _editorMinHeight(
                              _theme?.fontScale ?? 1,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                EditorToolbar(
                  state: _state,
                  enabled: _ready && !_saving,
                  onCommand: _command,
                  onLink: () => unawaited(_editLink()),
                  onImage: imageTaskId == null
                      ? null
                      : (source) =>
                            unawaited(_insertImage(source, imageTaskId)),
                  imageEnabled:
                      !uploadingImage &&
                      _imagePick == null &&
                      _pendingImage == null,
                ),
              ],
            ),
          );

    return PopScope(
      canPop: _closing || !unsaved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_confirmLeave());
        } else if (_pendingImage != null) {
          // Also after a save from the kept copy, which closes the page.
          _showMessage(l10n.editorImageNotAdded);
        }
      },
      child: Scaffold(
        appBar: ReadableAppBar(
          maxWidth: ReadableWidth.form,
          title: ScreenTitle(_title(l10n)),
          actions: [
            AppBarTextAction(
              // The image goes in first.
              onPressed:
                  unsaved &&
                      !_saving &&
                      !gone &&
                      !uploadingImage &&
                      !preparingImage
                  ? () => unawaited(_save())
                  : null,
              child: Text(l10n.taskEditSave),
            ),
            const SizedBox(width: 8),
          ],
          bottom: _saving || uploadingImage
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(4),
                  child: Semantics(
                    liveRegion: uploadingImage,
                    label: uploadingImage ? l10n.editorImageUploading : null,
                    child: const LinearProgressIndicator(),
                  ),
                )
              : null,
        ),
        body: Column(
          children: [
            if (preparingImage)
              ReadableWidth(
                maxWidth: ReadableWidth.form,
                child: PreparingFilesRow(
                  label: l10n.editorImagePreparing,
                  onCancel: _cancelImagePick,
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
                ),
              ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  bool get _editsComment => widget.target is CommentTarget;

  String _title(AppLocalizations l10n) =>
      _editsComment ? l10n.commentEditorTitle : l10n.descriptionEditorTitle;

  /// About two lines of the page's text (16 px at line height 1.5) below
  /// its top padding.
  static double _editorMinHeight(double fontScale) => 12 + 2 * 24 * fontScale;
}

class _LoadFailure extends StatelessWidget {
  const new({
    required this.message,
    required this.action,
    required this.onRetry,
  });

  final String message;
  final String action;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Icon(
              Icons.error_outline,
              size: 56,
              color: theme.colorScheme.error,
            ),
          ),
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(action),
          ),
        ],
      ),
    );
  }
}
