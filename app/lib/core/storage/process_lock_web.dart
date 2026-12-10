import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The browser releases its origin-wide lock when the tab closes.
final class ProcessLock {
  new(this.name, {bool requireLock = false});

  final String name;

  Future<T> run<T>(Future<T> Function() action) async {
    late T result;
    await web.window.navigator.locks
        .request(
          name,
          ((web.Lock _) {
            return action().then<JSAny?>((value) {
              result = value;
              return null;
            }).toJS;
          }).toJS,
        )
        .toDart;
    return result;
  }
}
