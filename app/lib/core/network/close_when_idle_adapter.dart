import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:logging/logging.dart';

final _log = Logger('CloseWhenIdleAdapter');

/// Closes [inner] once its last request has ended, as `Dio.close` promises.
/// Cronet and cupertino_http throw when closed while a request runs
/// (dart-lang/http#2027), and Cronet's adapter ignores every close after the
/// first, so its engine would then stay until the process ends. A forced
/// close waits too.
final class CloseWhenIdleAdapter implements HttpClientAdapter {
  new(this.inner);

  static const _retryDelay = Duration(seconds: 1);

  final HttpClientAdapter inner;
  int _running = 0;
  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_closed) {
      // normalizeError knows a request that never left by this text.
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'The adapter was used after it was closed.',
      );
    }
    _running++;
    final ResponseBody body;
    try {
      body = await inner.fetch(options, requestStream, cancelFuture);
    } on Object {
      _requestEnded();
      rethrow;
    }
    body.stream = _untilEnded(body.stream, cancelFuture);
    return body;
  }

  @override
  void close({bool force = false}) {
    if (_closed) return;
    _closed = true;
    if (_running == 0) _closeInner();
  }

  Stream<Uint8List> _untilEnded(
    Stream<Uint8List> source,
    Future<void>? cancelFuture,
  ) {
    late final StreamSubscription<Uint8List> subscription;
    late final StreamController<Uint8List> body;
    var listened = false;
    var ended = false;
    void end() {
      if (ended) return;
      ended = true;
      _requestEnded();
    }

    body = StreamController<Uint8List>(
      onListen: () {
        listened = true;
        subscription = source.listen(
          body.add,
          onError: body.addError,
          onDone: () {
            end();
            body.close().ignore();
          },
        );
      },
      onPause: () => subscription.pause(),
      onResume: () => subscription.resume(),
      // Not waited for, as in BodyCapAdapter.
      onCancel: () => subscription.cancel().whenComplete(end).ignore(),
    );
    // dio drops an answer that arrives after its cancel, unread.
    cancelFuture
        ?.whenComplete(
          () => Timer.run(() {
            if (!listened) body.stream.listen(null).cancel().ignore();
          }),
        )
        .ignore();
    return body.stream;
  }

  // In a later turn: a fetch that times out fails before its native request
  // is cancelled.
  void _requestEnded() => Timer.run(() {
    _running--;
    if (_closed && _running == 0) _closeInner();
  });

  // cupertino_http counts a request that timed out until its native side has
  // reported back, so a failed close is tried once more.
  void _closeInner({bool retries = true}) {
    try {
      inner.close();
    } on Object catch (error) {
      _log.warning('Could not close the HTTP client: ${error.runtimeType}');
      if (retries) Timer(_retryDelay, () => _closeInner(retries: false));
    }
  }
}
