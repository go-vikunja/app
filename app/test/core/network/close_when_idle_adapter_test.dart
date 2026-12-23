import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:vikunja_api/vikunja_api.dart' show ClientClosed, normalizeError;
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/network/close_when_idle_adapter.dart';
import 'package:vikunja_mobile/core/network/dio_factory.dart';

/// Cronet below native_dio_adapter: a close while a request runs throws,
/// and the adapter ignores every close after the first.
base class _Platform implements HttpClientAdapter {
  final requests = <_Request>[];
  bool closed = false;
  bool shutDown = false;

  int get running => requests.where((request) => request.running).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final request = _Request();
    requests.add(request);
    return request.answer.future;
  }

  @override
  void close({bool force = false}) {
    if (closed) return;
    closed = true;
    if (running > 0) {
      throw StateError('Cannot shutdown with running requests.');
    }
    shutDown = true;
  }
}

final class _Request {
  final answer = Completer<ResponseBody>();
  late final body = StreamController<Uint8List>(
    onCancel: () => running = false,
  );
  bool running = true;

  void respond() => answer.complete(ResponseBody(body.stream, 200));

  void finish() {
    running = false;
    unawaited(body.close());
  }

  /// The conversion layer fails the fetch first; its abort trigger cancels
  /// the native request some microtasks later.
  void timeOut(RequestOptions options) {
    answer.completeError(
      DioException.receiveTimeout(
        timeout: const Duration(seconds: 25),
        requestOptions: options,
      ),
    );
    unawaited(
      Future.any([Future<void>.value()])
          .then((_) {})
          .then((_) {})
          .whenComplete(() => running = false),
    );
  }
}

/// cupertino_http while its native side still has a request.
final class _Refusing extends _Platform {
  int closes = 0;

  @override
  void close({bool force = false}) {
    closes++;
    throw StateError('cannot close with running requests');
  }
}

void main() {
  final options = RequestOptions(path: 'https://vikunja.example.com/api/v1');
  late _Platform platform;
  late CloseWhenIdleAdapter adapter;

  setUp(() {
    platform = _Platform();
    adapter = CloseWhenIdleAdapter(platform);
  });

  Future<ResponseBody> fetch() => adapter.fetch(options, null, null);

  test('the platform adapter is wrapped', () {
    final created = createPlatformHttpAdapter();
    addTearDown(created.close);

    expect(created, isA<CloseWhenIdleAdapter>());
  });

  test('an unused adapter closes at once', () {
    adapter.close();

    expect(platform.shutDown, isTrue);
  });

  test('an adapter whose requests have ended closes at once', () async {
    final body = fetch();
    platform.requests.single
      ..respond()
      ..finish();
    await (await body).stream.drain<void>();
    await pumpEventQueue();

    adapter.close();

    expect(platform.shutDown, isTrue);
  });

  test('a request without an answer yet keeps it open until its body is '
      'read', () async {
    final body = fetch();

    adapter.close();
    await pumpEventQueue();
    expect(platform.closed, isFalse);

    final request = platform.requests.single..respond();
    final read = (await body).stream.toList();
    request.body.add(Uint8List.fromList([1, 2]));
    await pumpEventQueue();
    expect(platform.closed, isFalse);

    request.finish();
    expect(await read, [
      [1, 2],
    ]);
    await pumpEventQueue();
    expect(platform.shutDown, isTrue);
  });

  test('it closes after a request that timed out was cancelled', () async {
    final failed = expectLater(fetch(), throwsA(isA<DioException>()));

    adapter.close();
    platform.requests.single.timeOut(options);
    await failed;
    await pumpEventQueue();

    expect(platform.shutDown, isTrue);
  });

  test('a close right after a timeout waits for the cancel too', () async {
    final failed = fetch().then<void>(
      (_) => fail('The request should time out'),
      onError: (Object _) => adapter.close(),
    );

    platform.requests.single.timeOut(options);
    await failed;
    await pumpEventQueue();

    expect(platform.shutDown, isTrue);
  });

  test('it closes once the reader cancels the body', () async {
    final body = fetch();
    platform.requests.single.respond();
    final reader = (await body).stream.listen((_) {});

    adapter.close();
    await pumpEventQueue();
    expect(platform.closed, isFalse);

    await reader.cancel();
    await pumpEventQueue();
    expect(platform.shutDown, isTrue);
  });

  test('it closes after a body that broke off', () async {
    final body = fetch();
    final request = platform.requests.single..respond();
    final read = expectLater(
      (await body).stream.toList(),
      throwsA(isA<StateError>()),
    );

    adapter.close();
    request.body.addError(StateError('connection lost'));
    request.finish();
    await read;
    await pumpEventQueue();

    expect(platform.shutDown, isTrue);
  });

  test('it closes after an answer that dio dropped, as it came after the '
      'cancel', () async {
    final dio = Dio()..httpClientAdapter = adapter;
    final token = CancelToken();
    final request = expectLater(
      dio.getUri<Object?>(options.uri, cancelToken: token),
      throwsA(isA<DioException>()),
    );
    await pumpEventQueue();

    token.cancel();
    platform.requests.single.respond();
    await request;
    dio.close();
    await pumpEventQueue();

    expect(platform.shutDown, isTrue);
  });

  test('it closes only after the last of several requests', () async {
    final first = fetch();
    final second = fetch();
    adapter.close();

    platform.requests.first
      ..respond()
      ..finish();
    await (await first).stream.drain<void>();
    await pumpEventQueue();
    expect(platform.closed, isFalse);

    platform.requests.last
      ..respond()
      ..finish();
    await (await second).stream.drain<void>();
    await pumpEventQueue();
    expect(platform.shutDown, isTrue);
  });

  test('a request after the close is refused as never sent', () async {
    final running = fetch();
    adapter.close();

    await expectLater(
      fetch(),
      throwsA(
        isA<DioException>().having(
          normalizeError,
          'normalized',
          isA<NetworkFailure>().having(
            (failure) => failure.cause,
            'cause',
            isA<ClientClosed>(),
          ),
        ),
      ),
    );
    expect(platform.requests, hasLength(1));

    platform.requests.single
      ..respond()
      ..finish();
    await (await running).stream.drain<void>();
    await pumpEventQueue();
    expect(platform.shutDown, isTrue);
  });

  testWidgets('a close the platform refuses is logged and tried once more', (
    tester,
  ) async {
    final records = <LogRecord>[];
    final subscription = Logger.root.onRecord.listen(records.add);
    addTearDown(subscription.cancel);
    final refusing = _Refusing();

    CloseWhenIdleAdapter(refusing).close();
    expect(refusing.closes, 1);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(refusing.closes, 2);

    expect(records, hasLength(2));
    expect(records.first.message, contains('StateError'));
    expect(records.first.level, lessThan(Level.SEVERE));
  });
}
