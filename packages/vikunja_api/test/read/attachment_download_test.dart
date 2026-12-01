import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/src/read/read_client.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

import '../helpers/fake_http_adapter.dart';
import '../helpers/server_connection.dart';

// The text answers were captured by tool/capture_attachment_fixtures.dart:
// "Ünïcødé 日本 ü.txt", 215 of task 12827 over v1 and 218 of task 12828
// over v2, 25 bytes.
const _v1 = '$testServerRoot/api/v1';
const _v2 = '$testServerRoot/api/v2';
const _text = 'Attachment fixture text.\n';

AttachmentsPort _attachments(Dio dio, {bool hasV2 = true}) => createReadClient(
  dio: dio,
  connection: testConnection(hasV2: hasV2),
).attachments;

AttachmentsPort _withCeiling(Dio dio, int ceiling) => ReadClient(
  dio: dio,
  connection: testConnection(),
  downloadCeiling: ceiling,
).attachments;

FakeRoute _captured(String name) =>
    capturedFixture('attachments/${name}_2.7.0');

FakeRoute _bytes(List<int> bytes, {int status = 200}) =>
    (_) => ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        Headers.contentTypeHeader: ['application/octet-stream'],
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );

/// Answers like Vikunja's ServeContent: the whole file, its rest for
/// `Range: bytes=N-`, and 416 for a range past its end.
FakeRoute _ranged(List<int> bytes) => (request) {
  final range = request.headers['Range'] as String?;
  if (range == null) return _bytes(bytes)(request);
  final from = int.parse(range.substring('bytes='.length, range.length - 1));
  if (from >= bytes.length) return status(416)(request);
  final rest = bytes.sublist(from);
  return ResponseBody.fromBytes(
    rest,
    206,
    headers: {
      Headers.contentTypeHeader: ['application/octet-stream'],
      Headers.contentLengthHeader: ['${rest.length}'],
      'content-range': ['bytes $from-${bytes.length - 1}/${bytes.length}'],
    },
  );
};

Uint8List _randomBytes(int length) {
  final random = Random(26);
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

/// Sends [head], then breaks off like a reset connection.
FakeRoute _brokenOff(
  List<int> head, {
  required int declared,
  int status = 200,
  String? contentRange,
}) => (_) {
  final controller = StreamController<Uint8List>()
    ..add(Uint8List.fromList(head))
    ..addError(const SocketException('Connection reset by peer'));
  unawaited(controller.close());
  return ResponseBody(
    controller.stream,
    status,
    headers: {
      Headers.contentLengthHeader: ['$declared'],
      if (contentRange != null) 'content-range': [contentRange],
    },
  );
};

/// Sends [head] and then nothing until the request is cancelled.
FakeRoute _stalling(List<int> head, {required Completer<void> sent}) => (_) {
  final controller = StreamController<Uint8List>()
    ..add(Uint8List.fromList(head));
  sent.complete();
  return ResponseBody(controller.stream, 200);
};

/// Chunks of [chunkSize] bytes until [total], counting what was sent, so
/// a test sees that the download stopped early.
final class _Endless {
  new({required this.total, this.declared});

  static const int chunkSize = 256;

  final int total;
  final int? declared;
  int sent = 0;
  bool cancelled = false;

  ResponseBody call(RequestOptions request) {
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      onListen: () async {
        while (sent < total && !cancelled) {
          await Future<void>.delayed(Duration.zero);
          if (cancelled) break;
          // Like a socket's flow control: nothing more while the reader is
          // paused, as `await for` is while it writes a chunk.
          if (controller.isPaused) continue;
          controller.add(Uint8List(chunkSize));
          sent += chunkSize;
        }
        await controller.close();
      },
      onCancel: () => cancelled = true,
    );
    return ResponseBody(
      controller.stream,
      200,
      headers: {
        if (declared != null) Headers.contentLengthHeader: ['$declared'],
      },
    );
  }
}

Matcher _unexpectedWithoutMessage([int status = 200]) =>
    isA<UnexpectedResponse>()
        .having((f) => f.statusCode, 'statusCode', status)
        .having((f) => f.message, 'message', isEmpty);

Matcher _tooLarge(int maxBytes) =>
    isA<DownloadTooLarge>().having((f) => f.maxBytes, 'maxBytes', maxBytes);

void main() {
  late Directory temp;
  late File target;

  File part() => File('${target.path}.part');

  setUp(() {
    temp = Directory.systemTemp.createTempSync('vikunja_download');
    target = File('${temp.path}/attachments/12828/218/notes.txt');
  });

  tearDown(() => temp.deleteSync(recursive: true));

  for (final (name, hasV2, url) in [
    ('v1_download_unicode', false, '$_v1/tasks/12827/attachments/215'),
    ('v2_download_unicode', true, '$_v2/tasks/12828/attachments/218'),
  ]) {
    test('$name: the original lands in the target, named by the caller, '
        'the directories created', () async {
      final dio = fakeDio({url: _captured(name)});

      await _attachments(
        dio,
        hasV2: hasV2,
      ).download(hasV2 ? 12828 : 12827, hasV2 ? 218 : 215, target: target);

      expect(target.readAsStringSync(), _text);
      expect(part().existsSync(), isFalse);
      expect(temp.listSync(recursive: true).whereType<File>(), hasLength(1));
      final request = adapterOf(dio).requests.single;
      expect(request.method, 'GET');
      expect(request.headers['Accept'], '*/*');
      expect(request.headers.containsKey('Range'), isFalse);
    });
  }

  test('binary bodies arrive byte for byte', () async {
    final random = Random(26);
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 300 * 1024; i++) random.nextInt(256),
    ]);
    final dio = fakeDio({'$_v2/tasks/1/attachments/2': _bytes(bytes)});

    await _attachments(dio).download(1, 2, target: target);

    expect(target.readAsBytesSync(), bytes);
  });

  test('a file larger than the cap of other answers lands whole', () async {
    final bytes = Uint8List(64 * 1024);
    final adapter = FakeHttpAdapter({
      '$_v2/tasks/1/attachments/2': _bytes(bytes),
    });
    final dio = Dio()
      ..httpClientAdapter = BodyCapAdapter(adapter, defaultMaxBytes: 1024);

    await _attachments(dio).download(1, 2, target: target);

    expect(target.readAsBytesSync(), bytes);
    expect(adapter.requests.single.extra, containsPair(maxBodyBytesKey, null));
  });

  test('replaces a target that is there already', () async {
    target
      ..createSync(recursive: true)
      ..writeAsStringSync('an older copy that is longer than the new one');
    final dio = fakeDio({
      '$_v2/tasks/1/attachments/2': _bytes([1, 2, 3]),
    });

    await _attachments(dio).download(1, 2, target: target);

    expect(target.readAsBytesSync(), [1, 2, 3]);
  });

  test('a part left behind is resumed from 4 KiB before its end, which must '
      'match it', () async {
    final bytes = _randomBytes(20000);
    part()
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes.sublist(0, 10000));
    final dio = fakeDio({'$_v2/tasks/1/attachments/2': _ranged(bytes)});

    await _attachments(dio).download(1, 2, target: target);

    expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=5904-');
    expect(target.readAsBytesSync(), bytes);
    expect(part().existsSync(), isFalse);
  });

  test('a part whose end differs from the file there, such as a page that '
      'broke off, is dropped and the file read in full', () async {
    final bytes = _randomBytes(20000);
    part()
      ..createSync(recursive: true)
      ..writeAsStringSync('<html>Sign in</html>' * 500);
    final dio = fakeDio({'$_v2/tasks/1/attachments/2': _ranged(bytes)});

    await _attachments(dio).download(1, 2, target: target);

    expect(adapterOf(dio).requests.map((request) => request.headers['Range']), [
      'bytes=5904-',
      null,
    ]);
    expect(target.readAsBytesSync(), bytes);
    expect(part().existsSync(), isFalse);
  });

  test('a part longer than the file, which the answer ends before covering, '
      'is dropped and the file read in full', () async {
    final bytes = _randomBytes(6000);
    part()
      ..createSync(recursive: true)
      ..writeAsBytesSync([...bytes, ..._randomBytes(2000)]);
    final dio = fakeDio({'$_v2/tasks/1/attachments/2': _ranged(bytes)});

    await _attachments(dio).download(1, 2, target: target);

    expect(adapterOf(dio).requests.map((request) => request.headers['Range']), [
      'bytes=3904-',
      null,
    ]);
    expect(target.readAsBytesSync(), bytes);
    expect(part().existsSync(), isFalse);
  });

  test(
    'a part of at most 4 KiB is dropped and the file read in full',
    () async {
      part()
        ..createSync(recursive: true)
        ..writeAsStringSync(_text.substring(0, 11));
      final dio = fakeDio({
        '$_v2/tasks/12828/attachments/218': _captured('v2_download_unicode'),
      });

      await _attachments(dio).download(12828, 218, target: target);

      expect(adapterOf(dio).requests.single.headers['Range'], isNull);
      expect(target.readAsStringSync(), _text);
      expect(part().existsSync(), isFalse);
    },
  );

  test('a resumed body that breaks off while its end is compared keeps the '
      'part as it was', () async {
    final bytes = _randomBytes(20000);
    final kept = bytes.sublist(0, 10000);
    part()
      ..createSync(recursive: true)
      ..writeAsBytesSync(kept);
    final dio = fakeDio({
      '$_v2/tasks/1/attachments/2': _brokenOff(
        bytes.sublist(5904, 6904),
        declared: 14096,
        status: 206,
        contentRange: 'bytes 5904-19999/20000',
      ),
    });

    await expectLater(
      _attachments(dio).download(1, 2, target: target),
      throwsA(isA<NetworkFailure>()),
    );
    expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=5904-');
    expect(part().readAsBytesSync(), kept);
    expect(target.existsSync(), isFalse);
  });

  test('a part is replaced when the server answers in full', () async {
    part()
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(5000));
    final dio = fakeDio({
      '$_v2/tasks/12828/attachments/218': _captured('v2_download_unicode'),
    });

    await _attachments(dio).download(12828, 218, target: target);

    expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=904-');
    expect(target.readAsStringSync(), _text);
    expect(part().existsSync(), isFalse);
  });

  test('a part the range does not fit (416) is dropped and the file read '
      'again in full', () async {
    part()
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(5000));
    final dio = fakeDio({
      '$_v2/tasks/12828/attachments/218': sequence([
        status(416),
        _captured('v2_download_unicode'),
      ]),
    });

    await _attachments(dio).download(12828, 218, target: target);

    expect(adapterOf(dio).requests.map((request) => request.headers['Range']), [
      'bytes=904-',
      null,
    ]);
    expect(target.readAsStringSync(), _text);
  });

  test('a range other than the one asked for is refused and the part '
      'dropped', () async {
    part()
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(5000));
    final dio = fakeDio({
      '$_v2/tasks/12828/attachments/218': _captured('v2_download_range'),
    });

    await expectLater(
      _attachments(dio).download(12828, 218, target: target),
      throwsA(isA<UnexpectedResponse>()),
    );
    expect(part().existsSync(), isFalse);
    expect(target.existsSync(), isFalse);
  });

  for (final (name, hasV2, url) in [
    ('v1_download_unknown', false, '$_v1/tasks/12827/attachments/999999'),
    ('v2_download_unknown', true, '$_v2/tasks/12828/attachments/999999'),
  ]) {
    test('$name: a missing attachment is NotFound 4011', () async {
      final dio = fakeDio({url: _captured(name)});

      await expectLater(
        _attachments(
          dio,
          hasV2: hasV2,
        ).download(hasV2 ? 12828 : 12827, 999999, target: target),
        throwsA(isA<NotFound>().having((f) => f.code, 'code', 4011)),
      );
      expect(target.existsSync(), isFalse);
    });
  }

  test('a foreign attachment is Forbidden', () async {
    final dio = fakeDio({
      '$_v2/tasks/1/attachments/2': errorFixture('v2_403_project_2.7.0'),
    });

    await expectLater(
      _attachments(dio).download(1, 2, target: target),
      throwsA(isA<Forbidden>()),
    );
  });

  test('a body that breaks off is a network failure and keeps the part for '
      'the next attempt', () async {
    final dio = fakeDio({
      '$_v2/tasks/1/attachments/2': _brokenOff(
        utf8.encode('first half'),
        declared: 20,
      ),
    });

    await expectLater(
      _attachments(dio).download(1, 2, target: target),
      throwsA(isA<NetworkFailure>()),
    );
    expect(target.existsSync(), isFalse);
    expect(part().readAsStringSync(), 'first half');
  });

  test("the caller's cancel stops the download and keeps the part", () async {
    final sent = Completer<void>();
    final dio = fakeDio({
      '$_v2/tasks/1/attachments/2': _stalling(utf8.encode('head'), sent: sent),
    });
    final cancel = CancelToken();

    final download = _attachments(dio)
        .download(1, 2, target: target, cancel: cancel);
    await sent.future;
    await pumpEventQueue();
    cancel.cancel();

    await expectLater(
      download,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(target.existsSync(), isFalse);
    expect(part().readAsStringSync(), 'head');
  });

  test("a failed write to disk is rethrown as it is, the caller's token "
      'left alone', () async {
    Directory(part().path).createSync(recursive: true);
    final dio = fakeDio({
      '$_v2/tasks/1/attachments/2': _bytes([1, 2, 3]),
    });
    final cancel = CancelToken();

    await expectLater(
      _attachments(dio).download(1, 2, target: target, cancel: cancel),
      throwsA(isA<FileSystemException>()),
    );
    expect(cancel.isCancelled, isFalse);
  });

  group('the listed size', () {
    test('a file of exactly that size lands, also resumed', () async {
      final bytes = _randomBytes(20000);
      part()
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes.sublist(0, 10000));
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': _ranged(bytes)});

      await _attachments(dio)
          .download(1, 2, target: target, size: bytes.length);

      expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=5904-');
      expect(target.readAsBytesSync(), bytes);
    });

    test('a Content-Length past it is refused before reading, as an '
        'unexpected answer without a message, the connection closed and no '
        'file left', () async {
      final endless = _Endless(total: 64 * 1024, declared: 64 * 1024);
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': endless.call});

      await expectLater(
        _attachments(dio).download(1, 2, target: target, size: 1000),
        throwsA(_unexpectedWithoutMessage()),
      );
      await pumpEventQueue();
      expect(endless.sent, lessThan(8 * _Endless.chunkSize));
      expect(endless.cancelled, isTrue);
      expect(part().existsSync(), isFalse);
      expect(target.existsSync(), isFalse);
    });

    test('without a Content-Length, a body stops once it passes it, the '
        'part deleted', () async {
      final endless = _Endless(total: 1024 * 1024);
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': endless.call});

      await expectLater(
        _attachments(dio).download(1, 2, target: target, size: 1000),
        throwsA(_unexpectedWithoutMessage()),
      );
      await pumpEventQueue();
      // Dio listens before the download opens its file and holds what
      // arrives meanwhile, so the bytes sent past the limit depend on the
      // machine; stopping long before the end is what counts.
      expect(endless.sent, lessThan(endless.total ~/ 2));
      expect(endless.cancelled, isTrue);
      expect(part().existsSync(), isFalse);
      expect(target.existsSync(), isFalse);
    });

    test('a resumed answer that would take the part past it is refused and '
        'the part deleted', () async {
      final bytes = _randomBytes(20000);
      part()
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes.sublist(0, 10000));
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': _ranged(bytes)});

      await expectLater(
        _attachments(dio).download(1, 2, target: target, size: 15000),
        throwsA(isA<UnexpectedResponse>()),
      );
      expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=5904-');
      expect(part().existsSync(), isFalse);
      expect(target.existsSync(), isFalse);
    });

    test('a full answer to a resume is counted from its first byte and '
        'lands', () async {
      final bytes = _randomBytes(20000);
      part()
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes.sublist(0, 10000));
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': _bytes(bytes)});

      await _attachments(dio)
          .download(1, 2, target: target, size: bytes.length);

      expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=5904-');
      expect(target.readAsBytesSync(), bytes);
      expect(part().existsSync(), isFalse);
    });

    test(
      'a resumed answer without a Content-Length is counted from the '
      "part's length and refused once it passes it, the part deleted",
      () async {
        final bytes = _randomBytes(22000);
        part()
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes.sublist(0, 10000));
        final dio = fakeDio({
          '$_v2/tasks/1/attachments/2': (_) => ResponseBody(
            Stream.value(bytes.sublist(5904)),
            206,
            headers: {
              'content-range': ['bytes 5904-21999/22000'],
            },
          ),
        });

        await expectLater(
          _attachments(dio).download(1, 2, target: target, size: 20000),
          throwsA(_unexpectedWithoutMessage(206)),
        );
        expect(adapterOf(dio).requests.single.headers['Range'], 'bytes=5904-');
        expect(part().existsSync(), isFalse);
        expect(target.existsSync(), isFalse);
      },
    );

    test(
      'a part longer than it is dropped and the file read in full',
      () async {
        final bytes = _randomBytes(6000);
        part()
          ..createSync(recursive: true)
          ..writeAsBytesSync([...bytes, ..._randomBytes(2000)]);
        final dio = fakeDio({'$_v2/tasks/1/attachments/2': _ranged(bytes)});

        await _attachments(dio)
            .download(1, 2, target: target, size: bytes.length);

        expect(adapterOf(dio).requests.single.headers['Range'], isNull);
        expect(target.readAsBytesSync(), bytes);
      },
    );
  });

  group('the ceiling', () {
    test('is 1 GiB: a listed size above it fails before any request', () async {
      final dio = fakeDio({});

      await expectLater(
        _attachments(dio)
            .download(1, 2, target: target, size: maxDownloadBytes + 1),
        throwsA(_tooLarge(maxDownloadBytes)),
      );
      expect(maxDownloadBytes, 1024 * 1024 * 1024);
      expect(adapterOf(dio).requests, isEmpty);
      expect(target.parent.existsSync(), isFalse);
    });

    test('a listed size at it is asked for', () async {
      final dio = fakeDio({
        '$_v2/tasks/1/attachments/2': _bytes(Uint8List(1000)),
      });

      await _withCeiling(dio, 1000).download(1, 2, target: target, size: 1000);

      expect(target.lengthSync(), 1000);
    });

    test('without a listed size, a Content-Length past it is refused before '
        'reading', () async {
      final endless = _Endless(total: 64 * 1024, declared: 64 * 1024);
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': endless.call});

      await expectLater(
        _withCeiling(dio, 1000).download(1, 2, target: target),
        throwsA(_tooLarge(1000)),
      );
      await pumpEventQueue();
      expect(endless.sent, lessThan(8 * _Endless.chunkSize));
      expect(endless.cancelled, isTrue);
      expect(part().existsSync(), isFalse);
    });

    test('without a listed size or a Content-Length, a body stops once it '
        'passes it, the part deleted', () async {
      final endless = _Endless(total: 1024 * 1024);
      final dio = fakeDio({'$_v2/tasks/1/attachments/2': endless.call});

      await expectLater(
        _withCeiling(dio, 1000).download(1, 2, target: target),
        throwsA(_tooLarge(1000)),
      );
      await pumpEventQueue();
      // As above: what Dio holds before the download reads varies.
      expect(endless.sent, lessThan(endless.total ~/ 2));
      expect(endless.cancelled, isTrue);
      expect(part().existsSync(), isFalse);
      expect(target.existsSync(), isFalse);
    });

    test('a file at it lands whole', () async {
      final bytes = _randomBytes(1000);
      final dio = fakeDio({
        '$_v2/tasks/1/attachments/2': (_) =>
            ResponseBody(Stream.value(bytes), 200),
      });

      await _withCeiling(dio, 1000).download(1, 2, target: target);

      expect(target.readAsBytesSync(), bytes);
    });
  });
}
