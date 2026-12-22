import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:vikunja_api/src/read/read_client.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

/// Read access to the resources the first screens need. Implementations
/// throw `VikunjaFailure` and rethrow a cancelled request's `DioException`.
abstract interface class ProjectsPort {
  /// Real projects plus the pseudo projects (Favorites, saved filters),
  /// which the server repeats on every page.
  Future<Page<Project>> list({
    int page = 1,
    int? perPage,
    bool includeArchived = false,
    String? search,
  });

  /// Every page, pseudo projects de-duplicated.
  Future<List<Project>> listAll({bool includeArchived = false});

  /// Includes the project's views.
  Future<Project> read(int id);
}

abstract interface class LabelsPort {
  Future<Page<Label>> list({int page = 1, int? perPage, String? search});

  Future<List<Label>> listAll();
}

abstract interface class TasksPort {
  /// All tasks the user can see, across projects (`GET /tasks`).
  Future<Page<Task>> list(TaskQuery query);

  /// Tasks of one project, without any view filter.
  Future<Page<Task>> listInProject(int projectId, TaskQuery query);

  /// Tasks through a view: the view's own filter and sort apply server-side
  /// on top of [query]. A kanban view answers with buckets on v1; see
  /// [BucketsPort].
  Future<Page<Task>> listInView(int projectId, int viewId, TaskQuery query);

  Future<Task> read(int id, {Set<TaskExpand> expand = const {}});

  /// What only a single read carries: `GET /tasks/{id}` with the repeated
  /// `expand=reactions`, `comment_count` and `is_unread`, and the user's
  /// permission (v2 `max_permission`, v1 the `x-max-permission` header).
  Future<TaskDetails> readDetails(int id);

  /// `GET /projects/{project}/tasks/by-index/{index}`: [project] is a
  /// numeric project id, or a project identifier (any case, percent-encoded
  /// by the port). A v2 307 for an index the task had before it moved to
  /// another project is followed once, keeping the authorization and
  /// re-attaching the root-relative `Location` (it hard-codes `/api/v2`) to
  /// the configured base; v1 never redirects. Unknown project and unknown
  /// index are `NotFound`, an unreadable project `Forbidden` by id; by
  /// identifier it is `Forbidden` before 2.9 and `NotFound` from 2.9. The
  /// identifiers `.` and `..` cannot be put in a path and are `NotFound`
  /// without a request.
  ///
  /// Vikunja 2.3 has no such route: there a [project] of digits is the
  /// project id, else the one project that `namedByIdentifier` finds among
  /// all the user's projects (archived ones too; none for several, and an
  /// unreadable project's identifier is `NotFound` as well), and the task
  /// comes from that project's tasks filtered by `index`.
  Future<Task> readByIndex(String project, int index);
}

/// One column of a board read with its first tasks, in the server's order
/// (position, then id), each with its [Task.position] in the view and
/// [Task.bucketId] set to the bucket.
final class BoardBucket {
  const new({required this.bucket, required this.tasks});

  final Bucket bucket;
  final List<Task> tasks;
}

/// The board of a kanban view. `per_page` and `page` apply to every
/// bucket on its own, and the server caps them at `max_items_per_page`.
abstract interface class BucketsPort {
  /// The buckets with their first [perPage] tasks each and their real
  /// counts: v1 `GET /projects/{p}/views/{v}/tasks` on a kanban view (a
  /// bare bucket array; the paging headers count buckets), v2
  /// `GET …/views/{v}/buckets/tasks`. A filter-mode view answers with
  /// synthetic buckets whose ids are 0 to n-1. A view that is not a kanban
  /// view is `UnexpectedResponse` (v1 answers its tasks, v2 a 400 without
  /// a code).
  Future<List<BoardBucket>> board(
    int projectId,
    int viewId, {
    int perPage = 50,
    String? filterTimezone,
  });

  /// One more page of a bucket: `GET …/views/{v}/tasks` with
  /// `filter=bucket_id = N`, sorted by position. The server sends
  /// `bucket_id: 0` on these tasks, so the port sets [bucketId].
  Future<Page<Task>> bucketTasks(
    int projectId,
    int viewId,
    int bucketId, {
    required int page,
    int perPage = 50,
    String? filterTimezone,
  });
}

abstract interface class CommentsPort {
  /// `GET /tasks/{id}/comments`, one page (default and cap: the server's
  /// `max_items_per_page`). The server sorts by `created` with second
  /// resolution, so the caller sorts a page by `(created, id)` itself.
  /// Each comment carries its reactions. A task with comments disabled on
  /// the server answers `NotFound`.
  Future<Page<TaskComment>> list(
    int taskId, {
    int page = 1,
    int? perPage,
    bool newestFirst = false,
  });
}

enum AttachmentPreviewSize {
  small('sm'),
  medium('md'),
  large('lg'),
  extraLarge('xl');

  new(this.wireName);

  final String wireName;
}

/// The largest attachment body [AttachmentsPort.fetch] takes.
const int maxAttachmentBytes = 25 * 1024 * 1024;

/// The most [AttachmentsPort.download] writes to a file, whatever the
/// server lists: about 20 times the largest upload the app sends and 50
/// times Vikunja's default `files.maxsize`, room for a video that a raised
/// server limit let through the web, while a hostile server takes at most
/// this much of the device's storage per download (decision log:
/// Connections).
const int maxDownloadBytes = 1024 * 1024 * 1024;

/// A download refused at [maxBytes], the most the app downloads to a file.
final class DownloadTooLarge implements Exception {
  const new(this.maxBytes);

  final int maxBytes;

  @override
  String toString() => 'DownloadTooLarge($maxBytes)';
}

/// Whether [failure] is the answer of a 2.7.1 or newer server to a preview
/// of a file it cannot preview: 422 with code 4038.
bool isNoAttachmentPreview(Object failure) =>
    failure is DomainError && failure.code == 4038;

abstract interface class AttachmentsPort {
  /// `GET /tasks/{task}/attachments/{id}`: the original, or with [preview]
  /// an image of that width (100, 200, 400 or 800 px, height
  /// proportional).
  ///
  /// From 2.7.1 on, v2 serves previews at `…/{id}/preview?size=` (its
  /// download route ignores `preview_size`) and v1 at `?preview_size=`;
  /// they are JPEGs, PNGs for images with transparency, never wider than
  /// the image. A file the server cannot preview (anything but a raster
  /// image it decodes: text, SVG, HEIC, AVIF) fails, see
  /// [isNoAttachmentPreview]. Older servers answer `?preview_size=` with a
  /// PNG (small images upscaled). For a file they cannot preview they send
  /// the file itself: if that is not a raster image it fails like 2.7.1's
  /// no-preview ([isNoAttachmentPreview]) before its body is read, unless it
  /// is a web page (`text/html` or `application/xhtml+xml`). An image they
  /// cannot preview, such as WebP or HEIC, comes back as it is, so
  /// [AttachmentBlob.contentType] still needs checking.
  ///
  /// A missing attachment is `NotFound`, a foreign one `Forbidden`; a body
  /// above [maxAttachmentBytes] is refused while it arrives, with
  /// `UnexpectedResponse`. [cancel] closes the connection, also while the
  /// body arrives, and the fetch ends with dio's cancel.
  Future<AttachmentBlob> fetch(
    int taskId,
    int attachmentId, {
    AttachmentPreviewSize? preview,
    CancelToken? cancel,
  });

  /// The original into [target], streamed: the body goes to `<target>.part`
  /// first and is renamed when complete, so [target] only ever holds a whole
  /// file. A part left by a cancelled or broken-off download is resumed with
  /// a range request that reads its last 4 KiB again; when those bytes
  /// differ, as for a part that came from another answer, or the answer ends
  /// before them, the part is dropped and the file read in full, as it is
  /// when the range does not fit (416). A part of at most 4 KiB, or longer
  /// than the file may be, is dropped, and a full answer replaces the part.
  /// The parent directory is created. One download per target at a time.
  ///
  /// [size] is the attachment's listed size, null when the list gives none.
  /// A file that would grow past it fails as `UnexpectedResponse` without a
  /// message, a file past [maxDownloadBytes] as [DownloadTooLarge]: by the
  /// answer's `Content-Length` before the body is read, else once that much
  /// arrived; the connection is closed and the part deleted. A [size] above
  /// [maxDownloadBytes] fails before any request. A shorter file is not
  /// refused here.
  ///
  /// The name of the answer's `Content-Disposition` is not used. A missing
  /// attachment is `NotFound` code 4011, a foreign one `Forbidden`; a
  /// failed write to disk is rethrown as it is.
  Future<void> download(
    int taskId,
    int attachmentId, {
    required File target,
    int? size,
    CancelToken? cancel,
  });

  /// The original as it arrives, each chunk added to [into] and none kept,
  /// so a file too large for [fetch] can be checked in constant memory.
  /// Reading stops at the first byte past [maxBytes], by the answer's
  /// `Content-Length` or by what arrives, and closes the connection; the
  /// result is the number of bytes the body had, or a number above
  /// [maxBytes] when it stopped there, with only the bytes within it in
  /// [into]. [into] is never closed.
  ///
  /// A missing attachment is `NotFound` code 4011, a foreign one
  /// `Forbidden`; a request that gets no answer is a `NetworkFailure`, and a
  /// body that breaks off or times out after the answer arrived an
  /// `UnexpectedResponse` with its status. [cancel] closes the connection,
  /// also while the body arrives, and the read ends with dio's cancel.
  Future<int> stream(
    int taskId,
    int attachmentId, {
    required Sink<List<int>> into,
    required int maxBytes,
    CancelToken? cancel,
  });
}

final class AttachmentBlob {
  const new({required this.bytes, required this.contentType});

  final Uint8List bytes;

  /// The response's media type without parameters, e.g. `image/png`.
  final String contentType;

  bool get isSvg => contentType == 'image/svg+xml';
}

abstract interface class UsersPort {
  /// The users who can be assigned to tasks of [projectId]: owner, shares
  /// and team members, matched by [query] on username and name (and email
  /// where the user allows it); an empty query lists them all. v2
  /// `GET /projects/{id}/users/search?q=`, v1
  /// `GET /projects/{id}/projectusers?s=`. One page, never paged.
  Future<List<User>> searchProjectUsers(int projectId, {String query = ''});

  /// Anyone on the server, to share with or add to a team: v2 `GET
  /// /users?q=`, v1 `GET /users?s=`, one answer, never paged. Matches the
  /// exact username in any case; a name (substring) or the exact email only
  /// of users who allow it; parts separated by `,` each. Never with emails.
  /// A blank [query] is an empty list without a request.
  Future<List<User>> searchUsers(String query);
}

abstract interface class NotificationsPort {
  /// The user's notifications, newest first: v2 envelope, v1 bare array
  /// with paging headers. Only notifications of projects the user can
  /// still read come back.
  Future<Page<ServerNotification>> list({int page = 1, int? perPage});
}

abstract interface class SubscriptionsPort {
  /// The subscription covering the task (its own or a parent project's),
  /// from `GET /tasks/{id}`; null when not subscribed.
  Future<Subscription?> forTask(int taskId);

  /// From `GET /projects/{id}`; null when not subscribed.
  Future<Subscription?> forProject(int projectId);
}

abstract interface class AvatarsPort {
  /// `GET /avatar/{username}?size=`: the user's avatar in whatever format
  /// their avatar provider makes (PNG, JPEG, or SVG for some providers).
  /// An unknown username gets the server's placeholder; an answer that is
  /// not an image (`image/*` or `application/octet-stream`) or is empty
  /// throws `UnexpectedResponse`.
  Future<AvatarImage> fetch(String username, {required int size});
}

final class AvatarImage {
  const new({required this.bytes, required this.contentType});

  final Uint8List bytes;

  /// The response's media type without parameters, e.g. `image/png`.
  final String contentType;

  bool get isSvg => contentType == 'image/svg+xml';
}

abstract interface class SavedFiltersReadPort {
  /// `GET /filters/{id}` on both versions: the only place the filter
  /// itself comes from (the project list names saved filters without it).
  /// Another user's is `Forbidden`, one that does not exist a `NotFound`
  /// code 11001.
  Future<SavedFilter> read(int id);
}

abstract interface class VikunjaReadClient {
  ProjectsPort get projects;
  LabelsPort get labels;
  TasksPort get tasks;
  UsersPort get users;
  NotificationsPort get notifications;
  SubscriptionsPort get subscriptions;
  AvatarsPort get avatars;
  CommentsPort get comments;
  AttachmentsPort get attachments;
  BucketsPort get buckets;
  SavedFiltersReadPort get savedFilters;
}

/// [dio] is an authenticated client from `createAuthenticatedDio`; the
/// adapters pick `/api/v2` or `/api/v1` from [connection].
VikunjaReadClient createReadClient({
  required Dio dio,
  required ServerConnection connection,
}) => ReadClient(dio: dio, connection: connection);
