import 'dart:async';
import 'dart:js_interop';

import 'package:vikunja_mobile/core/storage/process_lock_timeout.dart';
import 'package:web/web.dart' as web;

/// The browser releases its origin-wide lock when the tab closes.
final class ProcessLock {
  new(
    this.name, {
    this.requireLock = false,
    this.giveUpAfter = const Duration(seconds: 10),
  });

  final String name;
  final bool requireLock;
  final Duration giveUpAfter;

  Future<T> run<T>(Future<T> Function() action) async {
    final abort = web.AbortController();
    final timer = Timer(giveUpAfter, () => abort.abort('Lock timeout'.toJS));
    late Future<T> result;
    try {
      await web.window.navigator.locks
          .request(
            name,
            web.LockOptions(signal: abort.signal),
            ((web.Lock _) {
              timer.cancel();
              result = Future.sync(action);
              // Release after the write, preserving its Dart error.
              return result
                  .then<JSAny?>((_) => null, onError: (Object _) => null)
                  .toJS;
            }).toJS,
          )
          .toDart;
    } on Object {
      if (!abort.signal.aborted) rethrow;
      if (requireLock) throw ProcessLockTimeout(name);
      return await action();
    } finally {
      timer.cancel();
    }
    return await result;
  }
}
