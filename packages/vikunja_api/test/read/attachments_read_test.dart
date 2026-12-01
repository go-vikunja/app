import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/vikunja_api.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

import '../helpers/fake_http_adapter.dart';
import '../helpers/server_connection.dart';

const _v1 = '$testServerRoot/api/v1';
const _v2 = '$testServerRoot/api/v2';

final _png = Uint8List.fromList([
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
]);

final _jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]);

AttachmentsPort _attachments(Dio dio, {bool hasV2 = true}) => createReadClient(
  dio: dio,
  connection: testConnection(hasV2: hasV2),
).attachments;

AttachmentsPort _attachmentsOf(
  Dio dio,
  ServerVersion? version, {
  bool hasV1 = true,
  bool hasV2 = true,
}) {
  final info = ServerInfo(version: version);
  final apiVersions = {if (hasV1) ApiVersion.v1, if (hasV2) ApiVersion.v2};
  return createReadClient(
    dio: dio,
    connection: ServerConnection(
      rootUri: Uri.parse(testServerRoot),
      apiVersions: apiVersions,
      info: info,
      capabilities: ServerCapabilities.derive(
        info: info,
        apiVersions: apiVersions,
      ),
    ),
  ).attachments;
}

FakeRoute _file(
  List<int> bytes,
  String? contentType, {
  int status = 200,
  bool withLength = true,
}) =>
    (_) => ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        if (contentType != null) Headers.contentTypeHeader: [contentType],
        if (withLength) Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );

/// Chunks of [chunkSize] bytes until [total], counting what was sent, so
/// a test sees that the client stopped early.
final class _Endless {
  new({required this.total, this.declared, this.status = 200});

  static const int chunkSize = 1024 * 1024;

  final int total;
  final int? declared;
  final int status;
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
      status,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
        if (declared != null) Headers.contentLengthHeader: ['$declared'],
      },
    );
  }
}

/// What [AttachmentsPort.stream] handed on.
final class _Collected implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  int chunks = 0;
  bool closed = false;

  @override
  void add(List<int> data) {
    bytes.add(data);
    chunks++;
  }

  @override
  void close() => closed = true;
}

/// A few bytes and then nothing, never closed: a client that reads the
/// body waits for ever.
final class _Stalled {
  new(this.contentType);

  final String contentType;
  bool cancelled = false;

  ResponseBody call(RequestOptions request) {
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      onListen: () => controller.add(Uint8List.fromList(utf8.encode('%PDF-'))),
      onCancel: () {
        cancelled = true;
        return controller.close();
      },
    );
    return ResponseBody(
      controller.stream,
      200,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }
}

void main() {
  for (final (hasV2, base) in [(true, _v2), (false, _v1)]) {
    group(hasV2 ? 'v2' : 'v1', () {
      test('the original, any media type accepted', () async {
        final dio = fakeDio({
          '$base/tasks/17/attachments/14': _file(_png, 'image/png'),
        });

        final blob = await _attachments(dio, hasV2: hasV2).fetch(17, 14);

        expect(blob.bytes, _png);
        expect(blob.contentType, 'image/png');
        expect(blob.isSvg, isFalse);
        final request = adapterOf(dio).requests.single;
        expect(request.method, 'GET');
        expect(request.headers['Accept'], '*/*');
        expect(request.extra[maxBodyBytesKey], maxAttachmentBytes);
      });

      test('the cap of other answers does not apply', () async {
        final bytes = Uint8List(64 * 1024);
        final dio = Dio()
          ..httpClientAdapter = BodyCapAdapter(
            FakeHttpAdapter({
              '$base/tasks/17/attachments/14': _file(bytes, 'image/png'),
            }),
            defaultMaxBytes: 1024,
          );

        final blob = await _attachments(dio, hasV2: hasV2).fetch(17, 14);

        expect(blob.bytes, hasLength(bytes.length));
      });

      test('a preview by preview_size over v1, images accepted', () async {
        final dio = fakeDio({
          for (final size in AttachmentPreviewSize.values)
            '$_v1/tasks/17/attachments/14?preview_size=${size.wireName}': _file(
              _png,
              'image/png',
            ),
        });
        final attachments = _attachments(dio, hasV2: hasV2);

        for (final size in AttachmentPreviewSize.values) {
          final blob = await attachments.fetch(17, 14, preview: size);
          expect(blob.contentType, 'image/png');
        }
        expect(adapterOf(dio).requests.map((r) => r.uri.query), [
          'preview_size=sm',
          'preview_size=md',
          'preview_size=lg',
          'preview_size=xl',
        ]);
        expect(
          adapterOf(dio).requests.map((r) => r.headers['Accept']).toSet(),
          {'image/*'},
        );
      });

      test('before 2.7.1: a file that is no raster image, sent in place of a '
          'preview, is no preview and its body is not read', () async {
        const svg = '<svg><script>alert(1)</script></svg>';
        final pdf = _Stalled('application/pdf');
        final dio = fakeDio({
          '$_v1/tasks/17/attachments/15?preview_size=md': _file(
            utf8.encode('just some text'),
            'text/plain; charset=utf-8',
          ),
          '$_v1/tasks/17/attachments/16?preview_size=md': _file(
            utf8.encode(svg),
            'Image/SVG+XML',
          ),
          '$_v1/tasks/17/attachments/17?preview_size=md': pdf.call,
          '$_v1/tasks/17/attachments/18?preview_size=md': _file(
            utf8.encode('x'),
            null,
          ),
          '$base/tasks/17/attachments/18': _file(utf8.encode('x'), null),
        });
        final attachments = _attachments(dio, hasV2: hasV2);

        for (final id in [15, 16, 17, 18]) {
          final failure = await attachments
              .fetch(17, id, preview: AttachmentPreviewSize.medium)
              .then<Object>((blob) => blob, onError: (Object error) => error);
          expect(isNoAttachmentPreview(failure), isTrue, reason: '$id');
        }
        await pumpEventQueue();
        expect(pdf.cancelled, isTrue);
        final untyped = await attachments.fetch(17, 18);
        expect(untyped.contentType, 'application/octet-stream');
      });

      test('before 2.7.1: an image the server cannot preview, and a page in '
          'its place, come back as they are', () async {
        final types = {
          15: 'image/webp',
          16: 'text/html',
          17: 'application/xhtml+xml',
        };
        final dio = fakeDio({
          for (final MapEntry(key: id, value: type) in types.entries)
            '$_v1/tasks/17/attachments/$id?preview_size=md': _file(
              utf8.encode('body $id'),
              '$type; charset=utf-8',
            ),
        });
        final attachments = _attachments(dio, hasV2: hasV2);

        for (final MapEntry(key: id, value: type) in types.entries) {
          final blob = await attachments.fetch(
            17,
            id,
            preview: AttachmentPreviewSize.medium,
          );
          expect(blob.contentType, type);
          expect(utf8.decode(blob.bytes), 'body $id');
        }
      });

      test('an empty file is a file', () async {
        final dio = fakeDio({
          '$base/tasks/17/attachments/19': _file(const [], 'text/plain'),
        });

        final blob = await _attachments(dio, hasV2: hasV2).fetch(17, 19);

        expect(blob.bytes, isEmpty);
      });

      group('bodies above 25 MB are refused', () {
        test('by their Content-Length, before reading', () async {
          final endless = _Endless(
            total: 64 * 1024 * 1024,
            declared: maxAttachmentBytes + 1,
          );
          final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});

          await expectLater(
            _attachments(dio, hasV2: hasV2).fetch(17, 14),
            throwsA(isA<UnexpectedResponse>()),
          );
          // The cancel reaches the source a moment later.
          await pumpEventQueue();
          expect(endless.sent, lessThan(8 * _Endless.chunkSize));
          expect(endless.cancelled, isTrue);
        });

        test('by what arrives, without a Content-Length', () async {
          final endless = _Endless(total: 64 * 1024 * 1024);
          final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});

          await expectLater(
            _attachments(dio, hasV2: hasV2).fetch(17, 14),
            throwsA(isA<UnexpectedResponse>()),
          );
          await pumpEventQueue();
          expect(endless.sent, lessThan(30 * 1024 * 1024));
          expect(endless.cancelled, isTrue);
        });

        test('by what arrives, despite a smaller Content-Length', () async {
          final endless = _Endless(total: 64 * 1024 * 1024, declared: 100);
          final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});

          await expectLater(
            _attachments(dio, hasV2: hasV2).fetch(17, 14),
            throwsA(isA<UnexpectedResponse>()),
          );
        });

        test('exactly 25 MB passes', () async {
          final endless = _Endless(total: maxAttachmentBytes);
          final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});

          final blob = await _attachments(dio, hasV2: hasV2).fetch(17, 14);

          expect(blob.bytes.length, maxAttachmentBytes);
        });
      });

      test('errors keep their codes although the body streams', () async {
        final dio = fakeDio({
          '$base/tasks/17/attachments/99': json({
            'code': 4011,
            'message': 'This task attachment does not exist.',
          }, status: 404),
          '$base/tasks/21/attachments/22': json({
            'code': 1,
            'message': "You're not allowed to do this.",
          }, status: 403),
          '$base/tasks/17/attachments/98': errorFixture(
            'v1_401_code11_missing_2.7.0',
          ),
          '$base/tasks/17/attachments/97': json({
            'message': 'Internal Server Error',
          }, status: 500),
        });
        final attachments = _attachments(dio, hasV2: hasV2);

        await expectLater(
          attachments.fetch(17, 99),
          throwsA(isA<NotFound>().having((f) => f.code, 'code', 4011)),
        );
        await expectLater(attachments.fetch(21, 22), throwsA(isA<Forbidden>()));
        await expectLater(
          attachments.fetch(17, 98),
          throwsA(isA<TokenRejected>()),
        );
        await expectLater(
          attachments.fetch(17, 97),
          throwsA(isA<ServerFailure>()),
        );
      });

      test('an endless error body stops downloading after its cap', () async {
        final endless = _Endless(total: 64 * 1024 * 1024, status: 500);
        final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});

        await expectLater(
          _attachments(dio, hasV2: hasV2).fetch(17, 14),
          throwsA(isA<ServerFailure>()),
        );
        await pumpEventQueue();
        expect(endless.sent, lessThan(8 * _Endless.chunkSize));
        expect(endless.cancelled, isTrue);
      });

      test('network failures are normalized, cancellations rethrown', () async {
        await expectLater(
          _attachments(fakeDio({}), hasV2: hasV2).fetch(17, 14),
          throwsA(isA<NetworkFailure>()),
        );
        final dio = fakeDio({
          '$base/tasks/17/attachments/14': failsWith(
            (request) => DioException.requestCancelled(
              requestOptions: request,
              reason: 'closed',
            ),
          ),
        });
        await expectLater(
          _attachments(dio, hasV2: hasV2).fetch(17, 14),
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
      });

      test("the caller's cancel ends a fetch while its body arrives and "
          "closes the connection; a refusal leaves the caller's token "
          'alone', () async {
        final stalled = _Stalled('image/png');
        final endless = _Endless(
          total: 64 * 1024 * 1024,
          declared: maxAttachmentBytes + 1,
        );
        final dio = fakeDio({
          '$base/tasks/17/attachments/14': stalled.call,
          '$base/tasks/17/attachments/15': endless.call,
        });
        final attachments = _attachments(dio, hasV2: hasV2);
        final cancel = CancelToken();

        final fetch = attachments.fetch(17, 14, cancel: cancel);
        await pumpEventQueue();
        expect(stalled.cancelled, isFalse);
        cancel.cancel();

        await expectLater(
          fetch,
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
        await pumpEventQueue();
        expect(stalled.cancelled, isTrue);

        final kept = CancelToken();
        await expectLater(
          attachments.fetch(17, 15, cancel: kept),
          throwsA(isA<UnexpectedResponse>()),
        );
        expect(kept.isCancelled, isFalse);
      });

      group('stream', () {
        test('the original into the sink, which stays open; neither the cap '
            'of other answers nor the one of fetch applies', () async {
          final bytes = Uint8List.fromList([
            for (var i = 0; i < 64 * 1024 + 7; i++) i % 251,
          ]);
          final adapter = FakeHttpAdapter({
            '$base/tasks/17/attachments/14': _file(bytes, 'text/html'),
          });
          final dio = Dio()
            ..httpClientAdapter = BodyCapAdapter(
              adapter,
              defaultMaxBytes: 1024,
            );
          final into = _Collected();

          final length = await _attachments(
            dio,
            hasV2: hasV2,
          ).stream(17, 14, into: into, maxBytes: bytes.length);

          expect(length, bytes.length);
          expect(into.bytes.takeBytes(), bytes);
          expect(into.closed, isFalse);
          final request = adapter.requests.single;
          expect(request.method, 'GET');
          expect(request.uri.toString(), '$base/tasks/17/attachments/14');
          expect(request.headers['Accept'], '*/*');
          expect(request.extra.containsKey(maxBodyBytesKey), isTrue);
          expect(request.extra[maxBodyBytesKey], isNull);
        });

        test('a body above 25 MB arrives whole, chunk by chunk', () async {
          const total = maxAttachmentBytes + 5 * _Endless.chunkSize;
          final endless = _Endless(total: total, declared: total);
          final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});
          final into = _Collected();

          final length = await _attachments(
            dio,
            hasV2: hasV2,
          ).stream(17, 14, into: into, maxBytes: total);

          expect(length, total);
          expect(into.bytes.length, total);
          expect(into.chunks, total ~/ _Endless.chunkSize);
        });

        test('stops by the Content-Length past maxBytes before reading and '
            'closes the connection', () async {
          const maxBytes = 10 * 1024 * 1024;
          final endless = _Endless(
            total: 64 * 1024 * 1024,
            declared: maxBytes + 1,
          );
          final dio = fakeDio({'$base/tasks/17/attachments/14': endless.call});
          final into = _Collected();

          final length = await _attachments(
            dio,
            hasV2: hasV2,
          ).stream(17, 14, into: into, maxBytes: maxBytes);

          expect(length, maxBytes + 1);
          expect(into.chunks, 0);
          await pumpEventQueue();
          expect(endless.sent, lessThan(8 * _Endless.chunkSize));
          expect(endless.cancelled, isTrue);
        });

        for (final declared in const [null, 100]) {
          test('stops by what arrives past maxBytes (Content-Length '
              '$declared) and closes the connection; only the bytes within '
              'it reach the sink', () async {
            const maxBytes = 3 * _Endless.chunkSize + 5;
            final endless = _Endless(
              total: 64 * 1024 * 1024,
              declared: declared,
            );
            final dio = fakeDio({
              '$base/tasks/17/attachments/14': endless.call,
            });
            final into = _Collected();

            final length = await _attachments(
              dio,
              hasV2: hasV2,
            ).stream(17, 14, into: into, maxBytes: maxBytes);

            expect(length, greaterThan(maxBytes));
            expect(into.bytes.length, 3 * _Endless.chunkSize);
            await pumpEventQueue();
            expect(endless.sent, lessThan(8 * _Endless.chunkSize));
            expect(endless.cancelled, isTrue);
          });
        }

        test('errors keep their codes; no answer is a network failure, a body '
            'that breaks off or times out after the answer an unexpected '
            'one', () async {
          ResponseBody breaksOff(Object error) {
            final controller = StreamController<Uint8List>()
              ..add(Uint8List(10))
              ..addError(error);
            unawaited(controller.close());
            return ResponseBody(
              controller.stream,
              200,
              headers: {
                Headers.contentLengthHeader: ['100'],
              },
            );
          }

          final dio = fakeDio({
            '$base/tasks/17/attachments/99': json({
              'code': 4011,
              'message': 'This task attachment does not exist.',
            }, status: 404),
            '$base/tasks/21/attachments/22': json({
              'code': 1,
              'message': "You're not allowed to do this.",
            }, status: 403),
            '$base/tasks/17/attachments/97': json({
              'message': 'Internal Server Error',
            }, status: 500),
            '$base/tasks/17/attachments/96': (_) =>
                breaksOff(const SocketException('Connection reset by peer')),
            '$base/tasks/17/attachments/95': (request) => breaksOff(
              DioException.receiveTimeout(
                timeout: const Duration(seconds: 30),
                requestOptions: request,
              ),
            ),
            '$base/tasks/17/attachments/94': refused,
            '$base/tasks/17/attachments/93': failsWith(
              (request) => DioException.receiveTimeout(
                timeout: const Duration(seconds: 30),
                requestOptions: request,
              ),
            ),
          });
          final attachments = _attachments(dio, hasV2: hasV2);

          Future<int> stream(int taskId, int attachmentId) => attachments
              .stream(taskId, attachmentId, into: _Collected(), maxBytes: 100);

          await expectLater(
            stream(17, 99),
            throwsA(isA<NotFound>().having((f) => f.code, 'code', 4011)),
          );
          await expectLater(stream(21, 22), throwsA(isA<Forbidden>()));
          await expectLater(stream(17, 97), throwsA(isA<ServerFailure>()));
          for (final brokeOff in const [96, 95]) {
            await expectLater(
              stream(17, brokeOff),
              throwsA(
                isA<UnexpectedResponse>().having(
                  (f) => f.statusCode,
                  'statusCode',
                  200,
                ),
              ),
            );
          }
          await expectLater(
            stream(17, 94),
            throwsA(
              isA<NetworkFailure>().having(
                (f) => f.problem,
                'problem',
                NetworkProblem.unreachable,
              ),
            ),
          );
          await expectLater(
            stream(17, 93),
            throwsA(
              isA<NetworkFailure>().having(
                (f) => f.problem,
                'problem',
                NetworkProblem.timeout,
              ),
            ),
          );
        });

        test("the caller's cancel ends it while the body arrives and closes "
            "the connection; a stop leaves the caller's token alone", () async {
          final stalled = _Stalled('application/octet-stream');
          final endless = _Endless(total: 64 * 1024 * 1024);
          final dio = fakeDio({
            '$base/tasks/17/attachments/14': stalled.call,
            '$base/tasks/17/attachments/15': endless.call,
          });
          final attachments = _attachments(dio, hasV2: hasV2);
          final cancel = CancelToken();

          final streamed = attachments.stream(
            17,
            14,
            into: _Collected(),
            maxBytes: 100,
            cancel: cancel,
          );
          await pumpEventQueue();
          expect(stalled.cancelled, isFalse);
          cancel.cancel();

          await expectLater(
            streamed,
            throwsA(
              isA<DioException>().having(
                (e) => e.type,
                'type',
                DioExceptionType.cancel,
              ),
            ),
          );
          await pumpEventQueue();
          expect(stalled.cancelled, isTrue);

          final kept = CancelToken();
          expect(
            await attachments.stream(
              17,
              15,
              into: _Collected(),
              maxBytes: 100,
              cancel: kept,
            ),
            greaterThan(100),
          );
          expect(kept.isCancelled, isFalse);
        });
      });
    });
  }

  group('previews by server version', () {
    test('2.7.1 and newer, v2 only: the preview route by its size, images '
        'accepted', () async {
      for (final version in const [
        ServerVersion(2, 7, 1),
        ServerVersion(2, 8, 0),
        ServerVersion.development('unstable'),
      ]) {
        final dio = fakeDio({
          for (final size in AttachmentPreviewSize.values)
            '$_v2/tasks/17/attachments/14/preview?size=${size.wireName}': _file(
              _jpeg,
              'image/jpeg',
            ),
        });
        final attachments = _attachmentsOf(dio, version, hasV1: false);

        for (final size in AttachmentPreviewSize.values) {
          final blob = await attachments.fetch(17, 14, preview: size);
          expect(blob.contentType, 'image/jpeg');
          expect(blob.bytes, _jpeg);
        }
        expect(adapterOf(dio).requestedUrls, [
          for (final size in ['sm', 'md', 'lg', 'xl'])
            '$_v2/tasks/17/attachments/14/preview?size=$size',
        ], reason: version.raw);
        expect(
          adapterOf(dio).requests.map((r) => r.headers['Accept']).toSet(),
          {'image/*'},
        );
      }
    });

    test('preview_size over v1 whenever the server offers it, whatever the '
        'stored version says; over v2 only without v1, before 2.7.1 or when '
        'the version is unknown', () async {
      for (final (version, hasV1, hasV2) in const [
        (ServerVersion(2, 3, 0), true, false),
        (ServerVersion(2, 7, 0), true, true),
        (ServerVersion(2, 7, 1), true, true),
        (ServerVersion(2, 7, 1), true, false),
        (ServerVersion.development('unstable'), true, true),
        (null, true, true),
        (ServerVersion(2, 7, 0), false, true),
        (null, false, true),
      ]) {
        final base = hasV1 ? _v1 : _v2;
        final dio = fakeDio({
          '$base/tasks/17/attachments/14?preview_size=md': _file(
            _png,
            'image/png',
          ),
        });

        await _attachmentsOf(
          dio,
          version,
          hasV1: hasV1,
          hasV2: hasV2,
        ).fetch(17, 14, preview: AttachmentPreviewSize.medium);

        expect(adapterOf(dio).requestedUrls, [
          '$base/tasks/17/attachments/14?preview_size=md',
        ], reason: '$version, v1 $hasV1, v2 $hasV2');
      }
    });

    test('the original is the download route on 2.7.1 too', () async {
      final dio = fakeDio({
        '$_v2/tasks/17/attachments/14': _file(_png, 'image/png'),
      });

      final blob = await _attachmentsOf(
        dio,
        const ServerVersion(2, 7, 1),
      ).fetch(17, 14);

      expect(blob.bytes, _png);
      expect(adapterOf(dio).requestedUrls, ['$_v2/tasks/17/attachments/14']);
      expect(adapterOf(dio).requests.single.headers['Accept'], '*/*');
    });

    test('2.7.1: a file the server cannot preview is code 4038 on both '
        'versions', () async {
      final dio = fakeDio({
        '$_v2/tasks/572/attachments/41/preview?size=md': capturedFixture(
          'attachments/v2_preview_no_preview_2.7.1',
        ),
        '$_v1/tasks/572/attachments/41?preview_size=md': capturedFixture(
          'attachments/v1_preview_no_preview_2.7.1',
        ),
      });

      for (final hasV1 in [true, false]) {
        final failure =
            await _attachmentsOf(
                  dio,
                  const ServerVersion(2, 7, 1),
                  hasV1: hasV1,
                )
                .fetch(572, 41, preview: AttachmentPreviewSize.medium)
                .then<Object>((blob) => blob, onError: (Object error) => error);

        expect(
          failure,
          isA<DomainError>()
              .having((f) => f.statusCode, 'statusCode', 422)
              .having((f) => f.code, 'code', 4038),
        );
        expect(isNoAttachmentPreview(failure), isTrue);
      }
    });

    test('2.7.1: an unknown attachment is NotFound', () async {
      final dio = fakeDio({
        '$_v2/tasks/572/attachments/999999/preview?size=md': capturedFixture(
          'attachments/v2_preview_unknown_2.7.1',
        ),
      });

      final failure =
          await _attachmentsOf(dio, const ServerVersion(2, 7, 1), hasV1: false)
              .fetch(572, 999999, preview: AttachmentPreviewSize.medium)
              .then<Object>((blob) => blob, onError: (Object error) => error);

      expect(failure, isA<NotFound>().having((f) => f.code, 'code', 4011));
      expect(isNoAttachmentPreview(failure), isFalse);
    });

    test('no other failure means there is no preview', () {
      for (final failure in <Object>[
        const DomainError(422, code: 4039),
        const NotFound(code: 4038),
        const ValidationFailed(),
        const NetworkFailure(NetworkProblem.unreachable),
        StateError('4038'),
      ]) {
        expect(isNoAttachmentPreview(failure), isFalse, reason: '$failure');
      }
    });
  });

  test('v2 before 2.7.1 rejects an unknown preview size with a validation '
      'problem', () async {
    final dio = fakeDio({
      '$_v2/tasks/17/attachments/14?preview_size=sm': (_) =>
          ResponseBody.fromString(
            jsonEncode({
              'title': 'Unprocessable Entity',
              'status': 422,
              'detail': 'validation failed',
              'errors': [
                {
                  'message': 'expected value to be one of "sm, md, lg, xl"',
                  'location': 'query.preview_size',
                  'value': 'foo',
                },
              ],
            }),
            422,
            headers: {
              Headers.contentTypeHeader: ['application/problem+json'],
            },
          ),
    });

    await expectLater(
      _attachmentsOf(
        dio,
        const ServerVersion(2, 7, 0),
        hasV1: false,
      ).fetch(17, 14, preview: AttachmentPreviewSize.small),
      throwsA(isA<ValidationFailed>()),
    );
  });
}
