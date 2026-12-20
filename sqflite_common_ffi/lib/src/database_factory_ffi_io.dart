import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi/src/sqflite_import.dart';
import 'package:synchronized/synchronized.dart';

import 'isolate.dart';
import 'sqflite_ffi_impl.dart';

/// The Ffi database factory.
var databaseFactoryFfiImpl = createDatabaseFactoryFfiImpl();

/// The Ffi database factory.
var databaseFactoryFfiNoIsolateImpl = createDatabaseFactoryFfiImpl(
  noIsolate: true,
);

/// Creates an FFI database factory
DatabaseFactory createDatabaseFactoryFfiImpl({
  SqfliteFfiInit? ffiInit,
  bool noIsolate = false,
  String? tag = 'ffi',
  SqfliteFfiIsolatePortServer? isolatePortServer,
}) {
  var noIsolateInitialized = false;
  return buildDatabaseFactory(
    tag: tag,
    invokeMethod: (String method, [Object? arguments]) {
      final methodCall = FfiMethodCall(method, arguments);
      if (noIsolate) {
        if (!noIsolateInitialized) {
          if (ffiInit != null) {
            ffiInit();
          }
          // Once per factory (a throwing ffiInit is called again next time).
          noIsolateInitialized = true;
        }
        return ffiMethodCallHandleNoIsolate(methodCall);
      } else {
        return ffiMethodCallhandleInIsolate(
          methodCall,
          ffiInit: ffiInit,
          isolatePortServer: isolatePortServer,
        );
      }
    },
  );
}

bool _debug = false; // devWarning(true); // false

SqfliteIsolate? _isolate;
final _isolateLock = Lock();

/// Stops the sqflite worker isolate started by the current isolate for the
/// isolate-based ffi factories.
///
/// Use it before a Flutter engine is destroyed (headless/background engines):
/// the worker otherwise outlives the engine and keeps its isolate group alive.
/// Close every database first and make sure no call is in flight: a call in
/// flight when the worker dies never completes. The next database call starts
/// a new worker.
///
/// A worker shared through an `isolatePortServer` (see
/// [createDatabaseFactoryFfi]) is not stopped, since other isolates may use
/// it; it is only forgotten by the current isolate.
///
/// Not needed for [databaseFactoryFfiNoIsolate].
Future<void> sqfliteFfiCloseIsolate() async {
  await _isolateLock.synchronized(() async {
    final isolate = _isolate;
    if (isolate != null) {
      isolate.isolate?.kill();
      _isolate = null;
    }
  });
}

// ignore: avoid_print
void _log(Object? object) => print(object);

/// Extension on MethodCall
/// Handle a method call in a background isolate
Future<dynamic> ffiMethodCallhandleInIsolate(
  FfiMethodCall methodCall, {
  SqfliteFfiInit? ffiInit,
  SqfliteFfiIsolatePortServer? isolatePortServer,
}) async {
  try {
    if (_debug) {
      _log('main_send: $methodCall');
    }
    var result = await _isolateHandle(methodCall, ffiInit, isolatePortServer);
    if (_debug) {
      _log('main_recv: $result');
    }
    return result;
  } catch (e, st) {
    if (_debug) {
      _log(e);
      _log(st);
    }
    rethrow;
  }
}

/// Handle a method call
Future<dynamic> ffiMethodCallHandleNoIsolate(FfiMethodCall methodCall) async {
  try {
    if (_debug) {
      _log('handle $methodCall');
    }
    dynamic result = await methodCall.rawHandle();

    if (_debug) {
      _log('result: $result');
    }

    // devPrint('result: $result');
    return result;
  } catch (e, st) {
    if (_debug) {
      _log(e);
      _log(st);
    }
    throw methodCall.wrapAnyExceptionNoIsolate(e);
  }
}

/// Create the isolate if needed
Future<dynamic> _isolateHandle(
  FfiMethodCall methodCall,
  SqfliteFfiInit? ffiInit,
  SqfliteFfiIsolatePortServer? isolatePortServer,
) async {
  // Read once: sqfliteFfiCloseIsolate() may reset [_isolate] meanwhile.
  var isolate =
      _isolate ??
      await _isolateLock.synchronized<SqfliteIsolate>(() async {
        return _isolate ??= await createIsolate(
          ffiInit,
          portServer: isolatePortServer,
        );
      });
  return await isolate.handle(methodCall);
}
