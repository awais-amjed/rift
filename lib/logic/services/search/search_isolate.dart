import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'search_store.dart';

/// What owns the open index: whichever isolate runs [SearchRunner.run]'s
/// work holds one of these, and only that isolate touches the database.
class SearchHost {
  SearchStore? store;
  String? _path;

  /// Opens [path] with [key]. A file that will not open with it was written
  /// under another seed, or is damaged: it is deleted and started again,
  /// since an index can always be filled again from the servers.
  void open(String path, Uint8List key) {
    close();
    try {
      store = SearchStore.open(path, key);
    } catch (_) {
      _delete(path);
      store = SearchStore.open(path, key);
    }
    _path = path;
  }

  void close() {
    store?.close();
    store = null;
  }

  /// Closes the index and deletes its file.
  void wipe(String path) {
    close();
    _delete(_path ?? path);
    if (_path != path) _delete(path);
    _path = null;
  }

  /// Each file tried on its own, so one held open (a scanner, on Windows)
  /// does not keep the rest; the first failure is answered after.
  static void _delete(String path) {
    Object? failed;
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      try {
        final file = File('$path$suffix');
        if (file.existsSync()) file.deleteSync();
      } catch (e) {
        failed ??= e;
      }
    }
    if (failed != null) throw failed;
  }
}

/// Where the index's work runs.
abstract interface class SearchRunner {
  /// Runs [op] against the host, after everything sent before it. [op] must
  /// capture only what can cross to another isolate: plain values, never an
  /// object holding a port.
  Future<T> run<T>(T Function(SearchHost host) op);

  Future<void> dispose();
}

/// The work on the calling isolate. For tests.
class InProcessSearchRunner implements SearchRunner {
  final SearchHost _host = SearchHost();

  @override
  Future<T> run<T>(T Function(SearchHost host) op) =>
      Future.sync(() => op(_host));

  @override
  Future<void> dispose() async => _host.close();
}

/// The work on one long-lived isolate of its own, so the UI thread never
/// waits on SQLite. Started on first use. An isolate handles its messages in
/// the order they arrive, which keeps [run]'s order.
class IsolateSearchRunner implements SearchRunner {
  Future<SendPort>? _port;
  Isolate? _isolate;
  ReceivePort? _replies;
  final Map<int, Completer<Object?>> _waiting = {};
  int _next = 0;

  @override
  Future<T> run<T>(T Function(SearchHost host) op) async {
    final port = await (_port ??= _start());
    final id = _next++;
    final done = Completer<Object?>();
    _waiting[id] = done;
    port.send(_Job(id, (host) => op(host)));
    return await done.future as T;
  }

  Future<SendPort> _start() async {
    final replies = ReceivePort();
    _replies = replies;
    final ready = Completer<SendPort>();
    replies.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is _Reply) {
        final waiting = _waiting.remove(message.id);
        if (waiting == null) return;
        if (message.error != null) {
          waiting.completeError(StateError(message.error!));
        } else {
          waiting.complete(message.value);
        }
      }
    });
    _isolate = await Isolate.spawn(
      _main,
      replies.sendPort,
      debugName: 'search_index',
    );
    return ready.future;
  }

  @override
  Future<void> dispose() async {
    final port = _port;
    if (port != null) {
      await run((host) => host.close());
    }
    _isolate?.kill(priority: Isolate.immediate);
    _replies?.close();
    _isolate = null;
    _replies = null;
    _port = null;
    for (final waiting in _waiting.values) {
      waiting.completeError(StateError('search index closed'));
    }
    _waiting.clear();
  }

  static void _main(SendPort replies) {
    final host = SearchHost();
    final jobs = ReceivePort();
    replies.send(jobs.sendPort);
    jobs.listen((message) {
      if (message is! _Job) return;
      try {
        replies.send(_Reply(message.id, message.op(host), null));
      } catch (e) {
        // The type alone: an exception from SQLite can quote the statement,
        // and a statement can hold what was searched for.
        replies.send(_Reply(message.id, null, e.runtimeType.toString()));
      }
    });
  }
}

class _Job {
  final int id;
  final Object? Function(SearchHost host) op;
  const _Job(this.id, this.op);
}

class _Reply {
  final int id;
  final Object? value;
  final String? error;
  const _Reply(this.id, this.value, this.error);
}
