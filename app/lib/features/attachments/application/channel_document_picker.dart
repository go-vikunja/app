import 'dart:async';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/platform/app_round_trips.dart';
import 'package:vikunja_mobile/core/security/app_excursions.dart';
import 'package:vikunja_mobile/features/attachments/application/attachment_picker.dart';

final _log = Logger('DocumentPicker');

/// Android's document picker through `MainActivity`'s channel, in place of
/// file_selector, which reads every picked file whole into memory on the
/// main thread. The activity reports the picked files first; only the
/// ones not known to be above the limit are copied, capped and off the
/// main thread, into the app's cache. Names come from other apps and are
/// made safe here. Leaving the app for the picker does not lock it.
final class ChannelDocumentPicker {
  new({this._channel = const MethodChannel(channelName), this._excursions});

  static const channelName = 'io.vikunja.app/documents';

  final MethodChannel _channel;
  final AppExcursions? _excursions;
  _Preparing? _preparing;

  /// [onPreparing] is called once, when the activity starts to describe
  /// what was picked or at the latest before the first copy; after a
  /// [cancel] the copies stop, the ones made go, and the pick is empty.
  Future<PickedFiles> pick({
    required int maxBytes,
    required bool imagesOnly,
    required bool multiple,
    PickCancel? cancel,
    VoidCallback? onPreparing,
  }) async {
    Future<List<Object?>?> pick() => _channel.invokeListMethod<Object?>(
      'pick',
      {'imagesOnly': imagesOnly, 'multiple': multiple},
    );
    final preparing = _Preparing(onPreparing);
    _channel.setMethodCallHandler(_onCall);
    _preparing = preparing;
    final List<Object?> described;
    try {
      // A provider may take its time to describe; a cancel meanwhile ends
      // the pick at once, and the late answer goes unread.
      described =
          await Future.any([
            _excursions?.roundTrip(pick) ?? pick(),
            ?cancel?.whenCancelled.then((_) => null),
          ]) ??
          const [];
    } finally {
      if (identical(_preparing, preparing)) _preparing = null;
    }
    final entries = [
      for (final entry in described)
        if (entry case {
          'uri': final String uri,
          'name': final String? rawName,
          'size': final int? size,
          'mime': final String? mimeType,
        })
          (
            uri: uri,
            name: safeFileName(rawName ?? ''),
            tooLarge: size != null && size > maxBytes,
            mimeType: mimeType,
          ),
    ];
    if (cancel?.isCancelled ?? false) return const PickedFiles();
    if (entries.any((entry) => !entry.tooLarge)) preparing();
    final files = <PickedFile>[];
    final tooLarge = <String>[];
    final failed = <String>[];
    for (final entry in entries) {
      if (entry.tooLarge) {
        tooLarge.add(entry.name);
        continue;
      }
      try {
        final copied = await _copy(entry.uri, maxBytes, cancel);
        if (copied case {'path': final String path}) {
          files.add(
            PickedFile(path: path, name: entry.name, mimeType: entry.mimeType),
          );
        } else {
          failed.add(entry.name);
        }
      } on _Cancelled {
        await _cancelCopies([for (final entry in entries) entry.uri]);
        await deletePickedCopies([for (final file in files) file.path]);
        return const PickedFiles();
      } on PlatformException catch (error) {
        if (error.code == 'too_large') {
          tooLarge.add(entry.name);
        } else {
          _log.info('A picked file could not be copied: ${error.code}');
          failed.add(entry.name);
        }
      }
    }
    return PickedFiles(files: files, tooLarge: tooLarge, failed: failed);
  }

  /// The copy of [uri], unless [cancel] comes first; a copy that still
  /// arrives after it is deleted.
  Future<Map<String, Object?>?> _copy(
    String uri,
    int maxBytes,
    PickCancel? cancel,
  ) async {
    if (cancel?.isCancelled ?? false) throw const _Cancelled();
    final copying = _channel.invokeMapMethod<String, Object?>('copy', {
      'uri': uri,
      'maxBytes': maxBytes,
    });
    final Object? first;
    try {
      first = await Future.any<Object?>([
        copying,
        ?cancel?.whenCancelled.then((_) => const _Cancelled()),
      ]);
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') throw const _Cancelled();
      rethrow;
    }
    if (first is _Cancelled) {
      unawaited(
        copying.then((copied) async {
          if (copied case {'path': final String path}) {
            await deletePickedCopies([path]);
          }
        }, onError: (Object _) {}),
      );
      throw first;
    }
    return first as Map<String, Object?>?;
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'preparing') {
      throw MissingPluginException('No method ${call.method}');
    }
    _preparing?.call();
    return null;
  }

  Future<void> _cancelCopies(List<String> uris) async {
    try {
      await _channel.invokeMethod<void>('cancel', {'uris': uris});
    } on Object catch (error) {
      _log.info('Could not cancel the copies: ${error.runtimeType}');
    }
  }
}

final class _Cancelled implements Exception {
  const new();
}

final class _Preparing {
  new(this._onPreparing);

  final VoidCallback? _onPreparing;
  var _told = false;

  void call() {
    if (_told) return;
    _told = true;
    _onPreparing?.call();
  }
}
