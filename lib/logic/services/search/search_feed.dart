import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../data/classes/chat_message.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/search_doc.dart';
import '../message_around.dart';
import 'search_index.dart';
import 'search_support.dart';

/// What the chats hand the search index: every row they decrypt, and every
/// message they learn went away.
///
/// Like the saved copy, the index is fed by the code that fetches rows
/// (`AGENTS.md`, *A conversation's saved copy*), so a cubit calls [messages]
/// with what its decrypt step returned — rows that opened, and locked ones,
/// never one whose signature failed, which that step drops — and [removed]
/// wherever it learns of a delete. Unlike the saved copy it merges, which is
/// safe only because the catch-up tells it what was deleted while it was not
/// looking (`SearchCatchUp`). Nothing on the web.
class SearchFeed {
  final SearchIndex _index;
  final SearchSupport _support;

  SearchFeed({SearchIndex? index, SearchSupport? support})
    : _index = index ?? SearchIndex.instance,
      _support = support ?? SearchSupport.instance;

  static final SearchFeed instance = SearchFeed();

  /// The feed's work, one after another in the order it was handed in. A page
  /// waits on its support check before it writes, and a delete heard while it
  /// waited must not run first and leave the deleted message findable.
  Future<void> _tail = Future.value();

  Future<void> _then(Future<void> Function() work) {
    final next = _tail.then((_) => work());
    // One failure must not stop everything queued after it.
    _tail = next.catchError((Object _) {});
    return next;
  }

  /// [generation] is the index's when the rows were fetched, where that was
  /// longer ago than this call (the background download); otherwise taken
  /// now. A reset since drops the write.
  Future<void> messages(
    MessageCacheSlot slot,
    List<ChatMessage> decrypted, {
    int? generation,
  }) {
    if (kIsWeb || decrypted.isEmpty) return Future.value();
    final asOf = generation ?? _index.generation;
    final docs = [
      for (final m in decrypted)
        if (!m.isEphemeral) SearchDoc.fromMessage(m, slot),
    ].nonNulls.toList();
    if (docs.isEmpty) return Future.value();
    return _then(() async {
      if (!await _support.allows(slot.scope)) return;
      await _index.put(docs, generation: asOf);
    });
  }

  /// What the background download should read soon (`SearchBackfill`):
  /// something new in a conversation that is not open, or a key that opens
  /// rows held locked. Synchronous, so the worker has it queued by the time
  /// the call returns.
  final StreamController<BackfillWanted> _wanted =
      StreamController<BackfillWanted>.broadcast(sync: true);

  Stream<BackfillWanted> get wanted => _wanted.stream;

  /// A message rang for [slot] while it was not open. Nothing reads its rows
  /// here, so the download reads what is new.
  void arrived(MessageCacheSlot slot) {
    if (kIsWeb) return;
    _wanted.add((slot: slot, keys: false));
  }

  /// A key arrived for [slot]: rows the index holds locked may open now.
  void keysArrived(MessageCacheSlot slot) {
    if (kIsWeb) return;
    _wanted.add((slot: slot, keys: true));
  }

  Future<void> removed(MessageCacheSlot slot, Iterable<String> messageIds) {
    if (kIsWeb) return Future.value();
    final ids = messageIds.map(int.tryParse).nonNulls.toList();
    if (ids.isEmpty) return Future.value();
    return _then(() => _index.remove(slot, ids));
  }

  /// A jump to [messageId] found it gone from the server ([AroundOutcome]):
  /// deleted, so forgotten; or past what the server keeps, so it and
  /// everything older are kept as "Only on this device", or dropped where
  /// the owner has devices [follow] the server's retention. Anything else
  /// changes nothing.
  ///
  /// The catch-up would get there on its own for most of these, on its next
  /// run. This is for a result opened before then, and for a reply removed
  /// with what it answered, which leaves no record for the catch-up to read.
  Future<void> gone(
    MessageCacheSlot slot,
    int messageId,
    AroundOutcome outcome, {
    required bool follow,
  }) {
    if (kIsWeb) return Future.value();
    return switch (outcome) {
      AroundOutcome.deleted => _then(() => _index.remove(slot, [messageId])),
      // Nothing at or before it is left on the server, so the line sits just
      // above it.
      AroundOutcome.pastHistory when follow => _then(
        () => _index.dropBelow(slot, messageId + 1),
      ),
      AroundOutcome.pastHistory => _then(
        () => _index.markOnlyHere(slot, messageId + 1),
      ),
      _ => Future.value(),
    };
  }
}

/// A conversation the background download should read: what is new in it,
/// or, with [keys], what it holds locked.
typedef BackfillWanted = ({MessageCacheSlot slot, bool keys});
