import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../data/classes/chat_message.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/message_changes.dart';
import '../../helper_methods.dart';
import 'search_feed.dart';
import 'search_index.dart';
import 'search_support.dart';

/// One server's, or central's, side of a catch-up.
abstract class CatchUpSource {
  /// The index scopes it answers for: a server's channels and its DMs, or
  /// central.
  List<String> get scopes;

  /// The scope whose conversations [MessageChanges.oldest] lists in full: a
  /// server's channels, every one this member can read. One the index holds
  /// that is not listed was deleted, or this member was taken out of it,
  /// and its deletes are no longer told to them. Null for central, whose
  /// DMs with a deleted account stay as "only on this device".
  String? get listedScope;

  /// Every page of what changed since [since]; null from a server too old
  /// to say. Throws [ChangesUnavailable] when it cannot be asked.
  Future<MessageChanges?> since(DateTime? since);

  Future<List<EditedRow>> editedSince(DateTime since);

  /// Which of [ids] (at most [SearchCatchUp.idsAtOnce]) still exist in
  /// [slot].
  Future<Set<int>> idsPresent(MessageCacheSlot slot, List<int> ids);

  /// [rows] of [slot] opened as the chat opens them: opened and locked, a
  /// row that fails its signature left out.
  Future<List<ChatMessage>> decryptPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  );

  /// Whether the owner has devices drop what retention removed in [slot]
  /// rather than keep it as "only on this device".
  bool followsRetention(MessageCacheSlot slot);

  /// This member is banned or was removed: nothing of it is kept, as for a
  /// server left (DESIGN, *Losing access*). Always false for central.
  bool get shutOut;
}

/// Where the catch-up finds its sources: null for a server no longer on the
/// list, or for central with nobody signed in.
abstract class CatchUpSources {
  CatchUpSource? serverSource(String serverId);
  CatchUpSource? centralSource();
}

/// Keeps the search index true to what changed while the device was not
/// looking: deletes, edits, and what retention removed
/// (`docs/message-search/DESIGN.md`, *Keeping it true*). One call per server
/// and one to central, never one per conversation.
///
/// It is also what says a server can be searched at all: a server too old to
/// report its deletes is marked unsupported and nothing of it is kept, since
/// a message deleted there could otherwise stay findable here.
class SearchCatchUp {
  final CatchUpSources _sources;
  final SearchIndex _index;
  final SearchSupport _support;
  final SearchFeed _feed;

  SearchCatchUp({
    required CatchUpSources sources,
    SearchIndex? index,
    SearchSupport? support,
    SearchFeed? feed,
  }) : _sources = sources,
       _index = index ?? SearchIndex.instance,
       _support = support ?? SearchSupport.instance,
       _feed = feed ?? SearchFeed.instance;

  /// How many ids one recheck asks about (`message_ids_present`).
  static const idsAtOnce = 5000;

  /// Where a scope keeps the time to ask from next.
  static String sinceKey(String scope) => 'since:$scope';

  final Map<String, Future<bool>> _running = {};

  /// Catches up on the server [serverId], answering whether the run went
  /// through: the background download sets out only after one that did. A
  /// run already going for it is answered with that run.
  Future<bool> server(String serverId) {
    final source = _sources.serverSource(serverId);
    return source == null ? Future.value(false) : run(source);
  }

  Future<bool> central() {
    final source = _sources.centralSource();
    return source == null ? Future.value(false) : run(source);
  }

  Future<bool> run(CatchUpSource source) {
    final key = source.scopes.first;
    final going = _running[key];
    if (going != null) return going;
    // A block, not an arrow: `remove` answers the run itself, and a run
    // waiting on its own end never ends.
    final work = _run(source).whenComplete(() {
      _running.remove(key);
    });
    return _running[key] = work;
  }

  Future<bool> _run(CatchUpSource source) async {
    if (kIsWeb || !_index.isOpen) return false;
    // A reset or another vault while this waited on the network: what it
    // learned is about an index that is gone.
    final generation = _index.generation;
    bool stillHere() => _index.generation == generation;
    final key = sinceKey(source.scopes.first);
    try {
      if (source.shutOut) {
        // Asked nothing: the server refuses a banned member. Not shut in the
        // index either, so a lifted ban fills it again.
        for (final scope in source.scopes) {
          await _index.dropScope(scope);
        }
        return false;
      }
      final stored = await _index.meta(key);
      final since = stored == null ? null : DateTime.tryParse(stored);
      final changes = await source.since(since);
      if (!stillHere()) return false;

      if (changes == null) {
        // Dropped first: dropping a scope forgets what it said as well.
        for (final scope in source.scopes) {
          await _index.dropScope(scope);
          await _support.set(scope, false);
        }
        return true;
      }
      for (final scope in source.scopes) {
        await _support.set(scope, true);
      }

      await _removeDeleted(changes.deleted);
      if (since != null) await _followEdits(source, since, stillHere);
      if (!stillHere()) return false;
      // Before the oldest step, so what it marks now is checked like the
      // rest, and what earlier runs marked is not.
      if (changes.stale) await _recheck(source, stillHere);
      if (!stillHere()) return false;
      await _followRetention(source, changes);
      final listed = source.listedScope;
      if (listed != null) await _index.keepOnly(listed, changes.oldest.keys);

      await _index.setMeta(key, changes.now.toUtc().toIso8601String());
      return true;
    } catch (e) {
      // Asked again from the same time on the next run.
      HelperMethods.printDebug('[SearchCatchUp] stopped: ${e.runtimeType}');
      return false;
    }
  }

  Future<void> _removeDeleted(List<DeletedMessage> deleted) async {
    final bySlot = <MessageCacheSlot, List<String>>{};
    for (final d in deleted) {
      (bySlot[d.slot] ??= []).add('${d.id}');
    }
    for (final entry in bySlot.entries) {
      await _feed.removed(entry.key, entry.value);
    }
  }

  /// Each edited row opened again and put back over its old text; one that
  /// no longer verifies is taken out, since its old text is not what the
  /// sender now says.
  Future<void> _followEdits(
    CatchUpSource source,
    DateTime since,
    bool Function() stillHere,
  ) async {
    final bySlot = <MessageCacheSlot, List<Map<String, dynamic>>>{};
    for (final e in await source.editedSince(since)) {
      (bySlot[e.slot] ??= []).add(e.row);
    }
    for (final entry in bySlot.entries) {
      final opened = await source.decryptPage(entry.key, entry.value);
      if (!stillHere()) return;
      await _feed.messages(entry.key, opened);
      final kept = {for (final m in opened) m.id};
      await _feed.removed(entry.key, [
        for (final row in entry.value)
          if (!kept.contains('${row['id']}')) '${row['id']}',
      ]);
    }
  }

  /// What retention or the history cap removed: kept as "only on this
  /// device", or dropped where the owner has devices follow retention.
  ///
  /// A conversation with nothing left is listed with no oldest, or, for a
  /// DM, not listed at all where the DMs are: its head went with its last
  /// message. Either way only what was sent before the server answered is
  /// taken for removed, since what came after was given to this device
  /// since.
  Future<void> _followRetention(
    CatchUpSource source,
    MessageChanges changes,
  ) async {
    final oldest = {...changes.oldest};
    if (changes.dmsListed) {
      for (final slot in await _index.conversations()) {
        if (slot.peerId == null || !source.scopes.contains(slot.scope)) {
          continue;
        }
        oldest.putIfAbsent(slot, () => null);
      }
    }
    for (final MapEntry(key: slot, value: from) in oldest.entries) {
      final follows = source.followsRetention(slot);
      if (from == null) {
        follows
            ? await _index.dropBefore(slot, changes.now)
            : await _index.markOnlyHereBefore(slot, changes.now);
      } else {
        follows
            ? await _index.dropBelow(slot, from)
            : await _index.markOnlyHere(slot, from);
      }
    }
  }

  /// Away longer than the log is kept, or never asked: every id held is
  /// checked, and what the server no longer has goes. Whether a sender or
  /// retention took it cannot be told now, so none of it is kept as "only
  /// on this device". What an earlier run marked so is not asked about:
  /// retention had taken it, and nobody can delete it after that.
  Future<void> _recheck(CatchUpSource source, bool Function() stillHere) async {
    for (final slot in await _index.conversations()) {
      if (!source.scopes.contains(slot.scope)) continue;
      final ids = await _index.sharedIds(slot);
      for (var i = 0; i < ids.length; i += idsAtOnce) {
        final chunk = ids.sublist(i, (i + idsAtOnce).clamp(0, ids.length));
        final present = await source.idsPresent(slot, chunk);
        if (!stillHere()) return;
        await _feed.removed(slot, [
          for (final id in chunk)
            if (!present.contains(id)) '$id',
        ]);
      }
    }
  }
}
