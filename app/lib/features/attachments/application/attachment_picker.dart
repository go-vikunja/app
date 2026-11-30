import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vikunja_mobile/core/platform/location_removal.dart';
import 'package:vikunja_mobile/core/security/app_excursions.dart';
import 'package:vikunja_mobile/features/attachments/application/channel_document_picker.dart';
import 'package:vikunja_mobile/features/attachments/application/plugin_attachment_picker.dart';

part 'attachment_picker.g.dart';

final _log = Logger('AttachmentPicker');

/// A file the user picked, as a copy the picker made in the app's cache,
/// which the app may move or delete. [name] is what the other app or the
/// photo library calls it.
@immutable
final class PickedFile {
  const new({
    required this.path,
    required this.name,
    this.mimeType,
    this.keptLocation = false,
  });

  final String path;
  final String name;
  final String? mimeType;

  /// A photo, video or picture whose location could not be removed.
  final bool keptLocation;

  PickedFile withKeptLocation() => PickedFile(
    path: path,
    name: name,
    mimeType: mimeType,
    keptLocation: true,
  );
}

/// What a pick came to: the copies, and by name the files left uncopied
/// because they are above the limit or could not be read.
@immutable
final class PickedFiles {
  const new({
    this.files = const [],
    this.tooLarge = const [],
    this.failed = const [],
  });

  final List<PickedFile> files;
  final List<String> tooLarge;
  final List<String> failed;

  bool get isEmpty => files.isEmpty && tooLarge.isEmpty && failed.isEmpty;

  PickedFiles withFiles(List<PickedFile> files) =>
      PickedFiles(files: files, tooLarge: tooLarge, failed: failed);
}

enum AttachmentSource { files, photos, camera }

/// Calls off the preparing of what the user picked: a pick cancelled
/// meanwhile answers nothing and leaves no copies behind.
final class PickCancel {
  final _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;

  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

/// The system's pickers; none of them needs a permission on Android. Each
/// answers nothing when the user cancels, and throws when the picker could
/// not open (no camera, a denied permission on iOS). A pick's `cancel`
/// calls off what follows the picker, such as the removal of locations.
abstract interface class AttachmentPicker {
  /// Any files from the system's document picker, or only images; one
  /// known to be above [maxBytes] is not copied. Pictures among them lose
  /// their location as photos do; other files stay as they are. On
  /// Android the files are copied in after the picker closes, which for a
  /// file another app first downloads may take minutes: [onPreparing] is
  /// called when that starts.
  Future<PickedFiles> pickFiles({
    required int maxBytes,
    bool imagesOnly = false,
    bool multiple = true,
    PickCancel? cancel,
    VoidCallback? onPreparing,
  });

  /// Photos and videos from the photo picker, or only photos.
  Future<List<PickedFile>> pickPhotos({
    bool imagesOnly = false,
    bool multiple = true,
    PickCancel? cancel,
  });

  Future<PickedFile?> takePhoto({PickCancel? cancel});
}

extension PickFrom on AttachmentPicker {
  Future<PickedFiles> pick(
    AttachmentSource source, {
    required int maxBytes,
    bool imagesOnly = false,
    bool multiple = true,
    PickCancel? cancel,
    VoidCallback? onPreparing,
  }) async => switch (source) {
    AttachmentSource.files => await pickFiles(
      maxBytes: maxBytes,
      imagesOnly: imagesOnly,
      multiple: multiple,
      cancel: cancel,
      onPreparing: onPreparing,
    ),
    AttachmentSource.photos => PickedFiles(
      files: await pickPhotos(
        imagesOnly: imagesOnly,
        multiple: multiple,
        cancel: cancel,
      ),
    ),
    AttachmentSource.camera => PickedFiles(
      files: [?await takePhoto(cancel: cancel)],
    ),
  };
}

Future<void> deletePickedCopies(Iterable<String> paths) async {
  for (final path in paths) {
    try {
      final file = File(path);
      if (file.existsSync()) await file.delete();
    } on FileSystemException catch (error) {
      _log.info('Could not delete a picked copy: ${error.osError?.errorCode}');
    }
  }
}

@Riverpod(keepAlive: true)
AttachmentPicker attachmentPicker(Ref ref) {
  final excursions = ref.watch(appExcursionsProvider);
  return PluginAttachmentPicker(
    documents: defaultTargetPlatform == TargetPlatform.android
        ? ChannelDocumentPicker(excursions: excursions)
        : null,
    excursions: excursions,
    locations: switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => PlatformLocationRemoval(),
      _ => null,
    },
  );
}
