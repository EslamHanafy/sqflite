@TestOn('vm')
library;

import 'dart:isolate';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi/src/isolate.dart';
import 'package:test/test.dart';

/// In memory port server (single isolate, for testing only).
class _TestPortServer implements SqfliteFfiIsolatePortServer {
  SendPort? port;

  @override
  SendPort? lookupPort() => port;

  @override
  bool registerPort(SendPort sendPort) {
    if (port != null) {
      return false;
    }
    port = sendPort;
    return true;
  }

  @override
  bool unregisterPort() {
    if (port == null) {
      return false;
    }
    port = null;
    return true;
  }
}

void main() {
  sqfliteFfiInit();

  group('sqfliteFfiCloseIsolate', () {
    test(
      'open + insert + close a database, sqfliteFfiCloseIsolate(), then open again + read works',
      () async {
        await sqfliteFfiCloseIsolate();
        var exitPort = ReceivePort();
        var exitSendPort = exitPort.sendPort;
        // Runs in the worker: tells us when the worker exits.
        var factory = createDatabaseFactoryFfi(
          ffiInit: () => Isolate.current.addOnExitListener(exitSendPort),
        );
        var db1 = await factory.openDatabase(inMemoryDatabasePath);
        await db1.execute('CREATE TABLE t (id INTEGER)');
        await db1.insert('t', {'id': 1});
        await db1.close();

        await sqfliteFfiCloseIsolate();
        await exitPort.first.timeout(const Duration(seconds: 5));

        var db2 = await factory.openDatabase(inMemoryDatabasePath);
        expect(await db2.rawQuery('SELECT 1 AS val'), [
          {'val': 1},
        ]);
        await db2.close();
      },
    );

    test('sqfliteFfiCloseIsolate() with no worker started completes', () async {
      await sqfliteFfiCloseIsolate();
      await sqfliteFfiCloseIsolate();
    });

    test('calling it twice is a no-op', () async {
      var factory = databaseFactoryFfi;
      var db = await factory.openDatabase(inMemoryDatabasePath);
      await db.close();

      await sqfliteFfiCloseIsolate();
      await sqfliteFfiCloseIsolate();
    });

    test(
      'with a port server: a worker obtained from the server is not killed — after close in this isolate, a database opened through the shared port still works',
      () async {
        var portServer = _TestPortServer();

        // A worker spawned and registered by another isolate.
        var rootWorker = await createIsolate(null);
        expect(portServer.registerPort(rootWorker.sendPort), isTrue);

        // Ensure this isolate has no cached worker handle.
        await sqfliteFfiCloseIsolate();

        // Open a database through a factory backed by portServer.
        var factory = createDatabaseFactoryFfi(isolatePortServer: portServer);
        var db1 = await factory.openDatabase(inMemoryDatabasePath);
        await db1.execute('CREATE TABLE t (id INTEGER)');
        await db1.insert('t', {'id': 1});
        await db1.close();

        // Close the isolate in this isolate.
        await sqfliteFfiCloseIsolate();

        // The worker from portServer is not killed.
        expect(await rootWorker.ping(), isTrue);

        // A database opened through the shared port still works.
        var db2 = await factory.openDatabase(inMemoryDatabasePath);
        expect(await db2.rawQuery('SELECT 1 AS val'), [
          {'val': 1},
        ]);
        await db2.close();

        // Clean up the spawned worker isolate.
        rootWorker.isolate?.kill();
      },
    );

    test(
      'with a port server: a worker spawned and registered by this isolate is not killed',
      () async {
        await sqfliteFfiCloseIsolate();
        var portServer = _TestPortServer();
        var factory = createDatabaseFactoryFfi(isolatePortServer: portServer);
        var db = await factory.openDatabase(inMemoryDatabasePath);
        await db.close();
        var registeredPort = portServer.lookupPort()!;

        await sqfliteFfiCloseIsolate();

        // Other isolates may still use the registered worker.
        expect(await SqfliteIsolate(sendPort: registeredPort).ping(), isTrue);
      },
    );
  });
}
