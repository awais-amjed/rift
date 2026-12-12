import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/search_doc.dart';
import '../../../data/classes/search_hit.dart';
import '../../helper_methods.dart';
import '../storage_namespace.dart';
import 'search_isolate.dart';
import 'search_store.dart';

export 'search_store.dart' show SearchBounds, SearchScope, SearchStats;

/// Over the helper budget and one job: the index's calls and the one queue
/// that orders them.
///
/// The message search index, as the rest of the app sees it: every call
/// queued in the order it was made and run on the index's own isolate
/// (`docs/message-search/DESIGN.md`).
///
/// **Wiped means staying wiped**, as for `MessageCache`: [clear] (a vault
/// reset) retires the index until a seed is adopted again, and [forgetScope]
/// (a server left, central signed out of) shuts that scope to writes until
/// [reopenScope]. A write asked for after either lands nowhere, and so does
/// one carrying a [generation] from before the last [clear] or [adopt]: the
/// background download fetches a page across a network wait, and a reset in
/// that wait must not let the page land in the next identity's index.
///
/// Nothing on the web, which keeps no history (`MessageCache` neither).
class SearchIndex {
  final SearchRunner _runner;
  final Future<String> Function() _path;
  final CryptoRepository _crypto;

  SearchIndex({
    SearchRunner? runner,
    Future<String> Function()? path,
    CryptoRepository? crypto,
  }) : _runner = runner ?? IsolateSearchRunner(),
       _path = path ?? _defaultPath,
       _crypto = crypto ?? CryptoRepository();

  static final SearchIndex instance = SearchIndex();

  /// The seed whose index is open, or null before one is adopted and after
  /// [clear].
  String? _seed;
  final Set<String> _shutScopes = {};

  /// Bumped by every [clear], [adopt] and [setLevel]; see the class comment.
  int get generation => _generation;
  int _generation = 0;

  /// Rings with each new [generation], so what reports on the old one (the
  /// download's progress) can forget it at once.
  Stream<int> get generations => _generations.stream;
  final _generations = StreamController<int>.broadcast();

  void _bump() => _generations.add(++_generation);

  /// How many of each conversation's newest messages to keep: the person's
  /// level (`SearchLevel.keep`); null keeps everything. Set before the
  /// first [adopt], and changed through [setLevel] after.
  int? keep = 50;

  /// Rings after [clearHistory], so the catch-up and the download start
  /// over on the empty index.
  Stream<void> get cleared => _cleared.stream;
  final _cleared = StreamController<void>.broadcast();

  Future<void> _last = Future.value();

  bool get isOpen => _seed != null;

  /// Opens the index for [seedB64], or keeps it open if it is already this
  /// seed's. A file written under another seed does not open with this one's
  /// key, and is deleted and started again.
  Future<void> adopt(String seedB64) async {
    if (kIsWeb || _seed == seedB64) return;
    _seed = seedB64;
    _bump();
    try {
      final key = await _crypto.deriveSearchIndexKey(
        CryptoRepository.fromBase64(seedB64),
      );
      final path = await _path();
      await _inTurn(() async {
        await _runner.run(_openJob(path, key));
        // The level as it stands when the file is open: a change asked for
        // while the key was derived ran its write before there was a file.
        await _runner.run(_levelJob(keep));
      });
    } catch (e) {
      // Search is then empty for this run; nothing else depends on it.
      HelperMethods.printDebug('[SearchIndex] open failed: ${e.runtimeType}');
    }
  }

  /// How long [clear] waits on the index before going on without it.
  static const clearWithin = Duration(seconds: 10);

  /// Deletes the index, and keeps nothing more until a seed is adopted: a
  /// vault reset.
  Future<void> clear() {
    _seed = null;
    _bump();
    if (kIsWeb) return Future.value();
    // Never throws and never waits for good: a reset goes on to the clips and
    // the fresh state after this, and secure storage is already gone by then.
    // A file left behind is sealed under the old seed, which will not open it
    // for the next one, so it is deleted when that one is adopted.
    return _inTurn(() async {
      try {
        final path = await _path();
        await _runner.run(_wipeJob(path)).timeout(clearWithin);
      } catch (e) {
        HelperMethods.printDebug(
          '[SearchIndex] clear failed: ${e.runtimeType}',
        );
      }
    });
  }

  /// "Clear search history": the index deleted and opened again, empty,
  /// under the same seed. Nothing if a reset or another vault came while it
  /// was being deleted.
  Future<void> clearHistory() async {
    final seed = _seed;
    if (kIsWeb || seed == null) return;
    final done = clear();
    final mine = _generation;
    await done;
    if (_generation != mine) return;
    await adopt(seed);
    _cleared.add(null);
  }

  /// The person chose another level: every conversation trimmed to it, and
  /// the download's cursors forgotten (`SearchStore.applyLevel`). What was
  /// fetched or walked under the old level lands nowhere, as across a
  /// [clear], and the download's passes start over.
  Future<void> setLevel(int? keep) {
    if (keep == this.keep) return Future.value();
    this.keep = keep;
    _bump();
    return _write((s) => s.applyLevel(keep));
  }

  /// Drops everything kept for [scope] and keeps nothing more there until
  /// [reopenScope].
  Future<void> forgetScope(String scope) {
    _shutScopes.add(scope);
    return _write((s) => s.dropScope(scope));
  }

  void reopenScope(String scope) => _shutScopes.remove(scope);

  Future<void> put(List<SearchDoc> docs, {int? generation}) {
    if (generation != null && generation != _generation) {
      return Future.value();
    }
    final wanted = [
      for (final d in docs)
        if (!_shutScopes.contains(d.slot.scope)) d,
    ];
    if (wanted.isEmpty) return Future.value();
    final k = keep;
    return _write((s) => s.put(wanted, keep: k));
  }

  Future<void> remove(MessageCacheSlot slot, Iterable<int> ids) {
    final list = ids.toList();
    return _write((s) => s.remove(slot, list));
  }

  Future<void> dropConversation(MessageCacheSlot slot) =>
      _write((s) => s.dropConversation(slot));

  Future<void> dropScope(String scope) => _write((s) => s.dropScope(scope));

  Future<void> keepOnly(String scope, Iterable<MessageCacheSlot> keep) {
    final list = keep.toList();
    return _write((s) => s.keepOnly(scope, list));
  }

  Future<void> markOnlyHere(MessageCacheSlot slot, int oldestSurviving) =>
      _write((s) => s.markOnlyHere(slot, oldestSurviving));

  Future<void> dropBelow(MessageCacheSlot slot, int oldestSurviving) =>
      _write((s) => s.dropBelow(slot, oldestSurviving));

  Future<void> markOnlyHereBefore(MessageCacheSlot slot, DateTime before) =>
      _write((s) => s.markOnlyHereBefore(slot, before));

  Future<void> dropBefore(MessageCacheSlot slot, DateTime before) =>
      _write((s) => s.dropBefore(slot, before));

  Future<void> trimAll(int? keep) => _write((s) => s.trimAll(keep));

  Future<List<int>> lockedIds(MessageCacheSlot slot) =>
      _read((s) => s.lockedIds(slot), const []);

  Future<SearchBounds> bounds(MessageCacheSlot slot) =>
      _read((s) => s.bounds(slot), (count: 0, oldest: null, newest: null));

  Future<List<int>> storedIds(MessageCacheSlot slot) =>
      _read((s) => s.storedIds(slot), const []);

  Future<List<int>> sharedIds(MessageCacheSlot slot) =>
      _read((s) => s.sharedIds(slot), const []);

  /// The whole text the index holds for one message, or null when it holds
  /// none: what a result only this device has opens to, since a result
  /// carries only a snippet.
  Future<String?> textOf(MessageCacheSlot slot, int messageId) =>
      _read((s) => s.textOf(slot, messageId), null);

  Future<List<MessageCacheSlot>> conversations() =>
      _read((s) => s.conversations(), const []);

  Future<List<SearchHit>> search(
    String input,
    SearchScope scope, {
    int limit = 50,
    int? beforeRowId,
  }) => _read(
    (s) => s.search(input, scope, limit: limit, beforeRowId: beforeRowId),
    const [],
  );

  Future<int> sizeBytes() => _read((s) => s.sizeBytes(), 0);

  Future<SearchStats> stats() =>
      _read((s) => s.stats(), (bytes: 0, messages: 0, conversations: 0));

  Future<Map<String, int>> countsByScope() =>
      _read((s) => s.countsByScope(), const {});

  Future<String?> meta(String key) => _read((s) => s.meta(key), null);

  /// [generation] as for [put].
  Future<void> setMeta(String key, String? value, {int? generation}) {
    if (generation != null && generation != _generation) {
      return Future.value();
    }
    return _write((s) => s.setMeta(key, value));
  }

  /// Closes the index without deleting it.
  Future<void> close() {
    _seed = null;
    return _inTurn(_runner.dispose);
  }

  // ── The queue ──────────────────────────────────────────────

  Future<void> _write(void Function(SearchStore store) op) {
    if (kIsWeb || _seed == null) return Future.value();
    final generation = _generation;
    return _inTurn(() async {
      // A clear or another seed asked for while this waited its turn.
      if (generation != _generation) return;
      try {
        await _runner.run(_writeJob(op));
      } catch (e) {
        HelperMethods.printDebug(
          '[SearchIndex] write failed: ${e.runtimeType}',
        );
      }
    });
  }

  Future<T> _read<T>(T Function(SearchStore store) op, T empty) {
    if (kIsWeb || _seed == null) return Future.value(empty);
    return _inTurn(() async {
      try {
        return await _runner.run(_readJob(op, empty));
      } catch (e) {
        HelperMethods.printDebug('[SearchIndex] read failed: ${e.runtimeType}');
        return empty;
      }
    });
  }

  Future<T> _inTurn<T>(Future<T> Function() op) {
    final result = _last.then((_) => op());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  // ── Jobs ───────────────────────────────────────────────────
  // Built here, out of any instance's reach: a closure made inside a method
  // can carry the whole object in its context, and this one holds futures,
  // which cannot cross to the index's isolate.

  static void Function(SearchHost) _openJob(String path, Uint8List key) =>
      (host) => host.open(path, key);

  static void Function(SearchHost) _levelJob(int? keep) =>
      (host) => host.store?.applyLevel(keep);

  static void Function(SearchHost) _wipeJob(String path) =>
      (host) => host.wipe(path);

  static void Function(SearchHost) _writeJob(void Function(SearchStore) op) =>
      (host) {
        final store = host.store;
        if (store != null) op(store);
      };

  static T Function(SearchHost) _readJob<T>(
    T Function(SearchStore) op,
    T empty,
  ) => (host) {
    final store = host.store;
    return store == null ? empty : op(store);
  };

  static Future<String> _defaultPath() async =>
      '${await StorageNamespace.profileDirectory(StorageNamespace.apply())}'
      '/search.db';
}
