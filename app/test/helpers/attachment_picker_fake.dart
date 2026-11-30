import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:vikunja_mobile/features/attachments/application/attachment_picker.dart';

/// The system pickers without a platform: [files], [photos] and [camera]
/// are what the user picks (empty or null: cancelled), [tooLargeFiles] the
/// files the document picker leaves uncopied, [failure] is thrown instead
/// while set. Every call is recorded in [calls] (`files`, `photos`,
/// `camera`, with ` images` and ` single` when asked so), the limit of
/// each document pick in [maxBytes]. A document pick with something picked
/// says it prepares it; a cancelled pick answers nothing and records
/// `cancelled`.
final class FakeAttachmentPicker implements AttachmentPicker {
  List<PickedFile> files = [];
  List<String> tooLargeFiles = [];
  List<PickedFile> photos = [];
  PickedFile? camera;
  Exception? failure;

  /// Lets a test hold the photo picker open.
  Completer<void>? photosHeld;

  /// Lets a test hold the document picker while it prepares what was
  /// picked; a cancel ends the hold.
  Completer<void>? filesHeld;
  final List<String> calls = [];
  final List<int> maxBytes = [];

  Override get providerOverride =>
      attachmentPickerProvider.overrideWithValue(this);

  @override
  Future<PickedFiles> pickFiles({
    required int maxBytes,
    bool imagesOnly = false,
    bool multiple = true,
    PickCancel? cancel,
    VoidCallback? onPreparing,
  }) async {
    this.maxBytes.add(maxBytes);
    _record('files', imagesOnly: imagesOnly, multiple: multiple);
    final picked = multiple ? files : files.take(1).toList();
    if (picked.isNotEmpty) onPreparing?.call();
    if (filesHeld case final held?) {
      await Future.any([held.future, ?cancel?.whenCancelled]);
    }
    if (_cancelled(cancel)) return const PickedFiles();
    return PickedFiles(files: picked, tooLarge: tooLargeFiles);
  }

  @override
  Future<List<PickedFile>> pickPhotos({
    bool imagesOnly = false,
    bool multiple = true,
    PickCancel? cancel,
  }) async {
    _record('photos', imagesOnly: imagesOnly, multiple: multiple);
    await photosHeld?.future;
    final picked = multiple ? photos : photos.take(1).toList();
    return _cancelled(cancel) ? const [] : picked;
  }

  @override
  Future<PickedFile?> takePhoto({PickCancel? cancel}) async {
    _record('camera', imagesOnly: false, multiple: true);
    return _cancelled(cancel) ? null : camera;
  }

  bool _cancelled(PickCancel? cancel) {
    if (!(cancel?.isCancelled ?? false)) return false;
    calls.add('cancelled');
    return true;
  }

  void _record(
    String call, {
    required bool imagesOnly,
    required bool multiple,
  }) {
    calls.add(
      [call, if (imagesOnly) 'images', if (!multiple) 'single'].join(' '),
    );
    if (failure case final failure?) throw failure;
  }
}
