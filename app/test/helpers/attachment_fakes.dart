import 'dart:async';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/files/file_actions.dart';
import 'package:vikunja_mobile/core/platform/location_removal.dart';
import 'package:vikunja_mobile/core/repositories/attachment_repository.dart';
import 'package:vikunja_mobile/core/share/share_intent_source.dart';

/// The server's attachments as the repository reaches them, without a
/// network. Every call is recorded in [calls] (`delete 3 7`,
/// `setCover 3 7`, `setCover 3 null`, `download 3 7`,
/// `download 3 7 cached`, `uploadNow 3 photo.png`); [beforeCall] can hold
/// or fail one, except a cached download, and
/// [failure] fails every call while set (a `VikunjaFailure`,
/// `TaskNotSyncedYet` or `UploadTooLarge`). [download] answers
/// `<downloadDirectory>/<task>/<id>/<name>` without writing anything unless
/// [downloads] has a file for the attachment id; an id in [cached] is
/// answered so also while [failure] is set, as the real one answers from
/// its download cache before any request. [uploadNow] answers the next id
/// from [nextAttachmentId]
/// with the size from [uploadSizes] by file path (0 when absent) and
/// refuses a size above [maxUploadBytes] with `UploadTooLarge`. The cancel
/// tokens handed in are kept in [cancelTokens].
final class FakeAttachmentRepository implements AttachmentRepository {
  @override
  bool uploadsEnabled = true;

  @override
  int maxUploadBytes = 20 * 1024 * 1024;

  final List<String> calls = [];
  Exception? failure;
  Future<void> Function(String call)? beforeCall;

  String downloadDirectory = '/cache/attachments';
  final Map<int, File> downloads = {};
  final Set<int> cached = {};

  int nextAttachmentId = 500;
  final Map<String, int> uploadSizes = {};
  final List<TaskAttachment> uploaded = [];
  final List<CancelToken?> cancelTokens = [];

  /// The cover per task id after [setCover] (0: none); a delete leaves it,
  /// as the server keeps the id of a deleted cover.
  final Map<int, int> covers = {};

  @override
  Future<void> delete(int taskId, int attachmentId) =>
      _call('delete $taskId $attachmentId');

  @override
  Future<void> setCover(int taskId, int? attachmentId) async {
    await _call('setCover $taskId $attachmentId');
    covers[taskId] = attachmentId ?? 0;
  }

  @override
  Future<File> download(
    int taskId,
    TaskAttachment attachment, {
    CancelToken? cancel,
  }) async {
    cancelTokens.add(cancel);
    if (cached.contains(attachment.id)) {
      calls.add('download $taskId ${attachment.id} cached');
    } else {
      await _call('download $taskId ${attachment.id}');
    }
    return downloads[attachment.id] ??
        File('$downloadDirectory/$taskId/${attachment.id}/${attachment.name}');
  }

  @override
  Future<TaskAttachment> uploadNow(
    int taskId,
    File file, {
    required String fileName,
    String? mimeType,
    CancelToken? cancel,
  }) async {
    cancelTokens.add(cancel);
    final size = uploadSizes[file.path] ?? 0;
    if (size > maxUploadBytes) {
      throw UploadTooLarge(size: size, maxBytes: maxUploadBytes);
    }
    await _call('uploadNow $taskId $fileName');
    final attachment = TaskAttachment(
      id: nextAttachmentId++,
      taskId: taskId,
      name: fileName,
      mime: mimeType ?? '',
      size: size,
    );
    uploaded.add(attachment);
    return attachment;
  }

  Future<void> _call(String call) async {
    calls.add(call);
    await beforeCall?.call(call);
    if (failure case final failure?) throw failure;
  }
}

/// Records every action in [calls] (`openWith <path> <mime>`,
/// `saveAs <path> <name> <mime>`, `share <path> <name> <mime>`) with its
/// share sheet anchor in [origins]; [openWith] answers [openResult], [saveAs]
/// answers [saveConfirmed]; [beforeCall] can hold or fail one and
/// [failure] fails every call while set.
final class FakeFileActions implements FileActions {
  final List<String> calls = [];
  final List<Rect?> origins = [];
  FileOpenResult openResult = FileOpenResult.opened;
  bool saveConfirmed = true;
  Exception? failure;
  Future<void> Function(String call)? beforeCall;

  @override
  Future<FileOpenResult> openWith(
    File file, {
    required String mimeType,
    Rect? origin,
  }) async {
    await _call('openWith ${file.path} $mimeType', origin);
    return openResult;
  }

  @override
  Future<bool> saveAs(
    File file, {
    required String fileName,
    required String mimeType,
    Rect? origin,
  }) async {
    await _call('saveAs ${file.path} $fileName $mimeType', origin);
    return saveConfirmed;
  }

  @override
  Future<void> share(
    File file, {
    required String fileName,
    required String mimeType,
    Rect? origin,
  }) => _call('share ${file.path} $fileName $mimeType', origin);

  Future<void> _call(String call, Rect? origin) async {
    calls.add(call);
    origins.add(origin);
    await beforeCall?.call(call);
    if (failure case final failure?) throw failure;
  }
}

/// `initial` is the share waiting at start; [push] delivers one while the
/// app runs (it becomes the pending one, as on the platform). [copy]
/// answers [copies] by URI, fails with [copyFailures] by URI, refuses a
/// file whose known size is above `maxBytes` with `SharedFileTooLarge`,
/// and else answers `/cache/share-inbox/<n>` with the file's size (0 when
/// unknown); a URI that is not in the pending share is
/// `SharedFileUnreadable`, as on the platform. [clear] forgets the pending
/// share if it matches. Every call is recorded in [calls] (`pending`,
/// `copy <uri> max <bytes>`, `cancelCopy <uri>`, `clear`); [beforeCall] can
/// hold or fail one.
final class FakeShareIntentSource implements ShareIntentSource {
  new({IncomingShare? initial}) : _pending = initial;

  IncomingShare? _pending;
  final controller = StreamController<IncomingShare>.broadcast();
  final Map<String, CopiedSharedFile> copies = {};
  final Map<String, Exception> copyFailures = {};
  final List<String> calls = [];
  final List<String> copiedPaths = [];
  final List<IncomingShare> clearedShares = [];
  Future<void> Function(String call)? beforeCall;
  var _nextCopy = 1;

  void push(IncomingShare share) {
    _pending = share;
    controller.add(share);
  }

  @override
  Future<IncomingShare?> pending() async {
    await _call('pending');
    return _pending;
  }

  @override
  Stream<IncomingShare> get shares => controller.stream;

  @override
  Future<CopiedSharedFile> copy(
    IncomingShare share,
    String uri, {
    required int maxBytes,
  }) async {
    await _call('copy $uri max $maxBytes');
    if (_pending != share) throw const SharedFileUnreadable();
    if (copyFailures[uri] case final failure?) throw failure;
    final file = _pending?.files.where((file) => file.uri == uri).firstOrNull;
    if (file == null) throw const SharedFileUnreadable();
    if ((file.size ?? 0) > maxBytes) {
      throw SharedFileTooLarge(maxBytes: maxBytes);
    }
    final copied =
        copies[uri] ??
        CopiedSharedFile(
          path: '/cache/share-inbox/${_nextCopy++}',
          size: file.size ?? 0,
        );
    copiedPaths.add(copied.path);
    return copied;
  }

  @override
  Future<void> cancelCopy(IncomingShare share, String uri) =>
      _call('cancelCopy $uri');

  @override
  Future<void> clear(IncomingShare share) async {
    clearedShares.add(share);
    await _call('clear');
    if (_pending == share) _pending = null;
  }

  Future<void> _call(String call) async {
    calls.add(call);
    await beforeCall?.call(call);
  }
}

/// Every path asked for in [paths], those asked for as pictures only also in
/// [asPictures], and in [removed] once its removal is done; a removal waits
/// while [block]ed and throws the path's entry in [failures], if it has one.
final class RecordingLocationRemoval implements LocationRemoval {
  final List<String> paths = [];
  final List<String> asPictures = [];
  final List<String> removed = [];
  final Map<String, Exception> failures = {};
  Future<void>? _blocked;

  Completer<void> block() {
    final blocked = Completer<void>();
    _blocked = blocked.future;
    return blocked;
  }

  @override
  Future<void> removeFrom(String path, {bool picturesOnly = false}) async {
    paths.add(path);
    if (picturesOnly) asPictures.add(path);
    await _blocked;
    if (failures[path] case final failure?) throw failure;
    removed.add(path);
  }
}
