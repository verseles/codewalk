import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Holds the Web Lock [name] while [operation] runs. A browser without Web
/// Locks runs it directly, as before.
Future<T> runExclusive<T>(String name, Future<T> Function() operation) async {
  if (!(web.window.navigator as JSObject).has('locks')) return operation();
  late T value;
  Object? error;
  StackTrace? stack;
  JSPromise<JSAny?> held(web.Lock? _) => () async {
    try {
      value = await operation();
    } on Object catch (caught, trace) {
      error = caught;
      stack = trace;
    }
  }().toJS;
  await web.window.navigator.locks.request(name, held.toJS).toDart;
  final failure = error;
  if (failure != null) Error.throwWithStackTrace(failure, stack!);
  return value;
}
