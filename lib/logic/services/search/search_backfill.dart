import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../data/classes/message_cache_slot.dart';
import '../../helper_methods.dart';
import 'backfill_holds.dart';
import 'backfill_progress.dart';
import 'backfill_source.dart';
import 'search_feed.dart';
import 'search_index.dart';
import 'search_support.dart';

export 'backfill_source.dart';

/// Over the helper budget and one job: the download's walks and its pacing,
/// which every walk goes through.
///
/// Downloads older messages for search in the background, back to the
/// person's level (`SearchIndex.keep`), and what is new in conversations
/// nobody has open (`docs/message-search/DESIGN.md`, *The background
/// download*).
///
/// Paced so a small server barely notices: one job at a time, so one server
/// at a time and one page in flight; a pause after every page is put; and on any
/// refusal a wait before anything is asked again, doubling from
/// [firstBackoff] while the same job is refused, whatever other servers
/// answer meanwhile. A job refused [triesPerJob] times running is let go,
/// and a whole pass then waits [passEvery], so a server that keeps refusing
/// is asked a few times an hour rather than all session. It waits while [_holding] says so (a low
/// battery always, and a call, a game or a phone on mobile data as the
/// person chooses), and says while it has work ([_onWorking]) so the game
/// watcher can look when games are waited out. What it is doing, and
/// how far each pass has got, it reports as it goes ([BackfillProgress]),
/// for settings to show.
///
/// Each conversation keeps a cursor in the index (`cursor:<scope>|<conv>`,
/// [cursorValue]): the stretch the download has walked, from the newest id
/// it read down from to the oldest it reached. Where it stands is never
/// taken from the ids held: the chat feeds the newest page, and a jump to
/// an old message a window far back, and walking on from either left holes
/// for good. A level change clears the cursors (`SearchIndex.setLevel`).
class SearchBackfill {
  final BackfillSources _sources;
  final SearchIndex _index;
  final SearchSupport _support;
  final SearchFeed _feed;
  final Future<BackfillHold?> Function() _holding;
  final void Function(bool working) _onWorking;
  final void Function(BackfillProgress) _onProgress;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _now;
  final Duration Function() _spread;

  SearchBackfill({
    required BackfillSources sources,
    required Future<BackfillHold?> Function() holding,
    void Function(bool working)? onWorking,
    void Function(BackfillProgress)? onProgress,
    Future<void> Function(Duration)? wait,
    DateTime Function()? now,
    Duration Function()? spread,
    SearchIndex? index,
    SearchSupport? support,
    SearchFeed? feed,
  }) : _sources = sources,
       _holding = holding,
       _onWorking = onWorking ?? ((_) {}),
       _onProgress = onProgress ?? ((_) {}),
       _wait = wait ?? ((d) => Future<void>.delayed(d)),
       _now = now ?? DateTime.now,
       _spread = spread ?? randomSpread,
       _index = index ?? SearchIndex.instance,
       _support = support ?? SearchSupport.instance,
       _feed = feed ?? SearchFeed.instance;

  /// What a server since self-host 091 answers at most, and the chat asks
  /// for 50.
  static const pageSize = 500;

  /// The most a server from before 091 answers, whatever was asked: 100 and
  /// the row past them. Asked for 500 it sends these 101, and the page then
  /// looks like the last one. A page of exactly this many may have more
  /// after it; a newer server's last page of that length costs one more ask.
  static const olderServerPage = 101;

  static bool _more(BackfillPage page) =>
      page.hasMore || page.rows.length == olderServerPage;
  static const pause = Duration(milliseconds: 1500);
  static const firstBackoff = Duration(seconds: 30);
  static const holdRecheck = Duration(seconds: 30);
  static const triesPerJob = 3;

  /// How long after a whole pass over a server another one is worth making.
  /// What rings in between is read as it rings ([SearchFeed.arrived]).
  static const passEvery = Duration(hours: 1);

  /// How often a conversation that rang is read: a message there rings
  /// every device, so a busy channel is read once a window by each, not once
  /// a message. Rings are anybody's to send, so a forged flood costs the
  /// same.
  static const arrivedEvery = Duration(minutes: 2);

  /// Up to how long a device waits, at random, before reading what rang:
  /// every device online hears a ring at the same moment, and read at once
  /// a hundred members are a hundred reads in the same second on a small
  /// server.
  static const arrivedSpread = Duration(seconds: 30);

  static final Random _random = Random();

  static Duration randomSpread() =>
      Duration(milliseconds: _random.nextInt(arrivedSpread.inMilliseconds));

  /// Locked ids asked for at once.
  static const lockedAtOnce = 100;

  /// How old an answer may be when it is put. Older, the laptop slept
  /// between the two, and a catch-up on waking may already have removed
  /// what the page still holds.
  static const staleAfter = Duration(minutes: 2);

  static String cursorKey(MessageCacheSlot slot) =>
      'cursor:${slot.scope}|${slot.conversation}';

  static const _done = 'done';

  /// What [cursorKey] holds: the stretch the download has walked, from
  /// [top] down to [bottom] (null once it reached the start). A [top] of
  /// null is a conversation nothing has been read from yet.
  static String cursorValue(int? top, int? bottom) =>
      '${bottom ?? _done}|${top ?? ''}';

  bool _running = false;
  BackfillProgress _progress = const BackfillProgress();
  StreamSubscription<BackfillWanted>? _wanted;
  StreamSubscription<int>? _generations;
  final List<_Job> _queue = [];
  Future<void>? _loop;
  _Job? _current;
  int _generation = 0;

  /// When the last request was answered, and whether its pause is still
  /// owed: taken before the next request, or when the job ends, so a page
  /// is put before it, not held through it.
  DateTime? _answeredAt;
  bool _pauseOwed = false;

  /// When each server's (and central's) last whole pass ended, in the index
  /// of [_passedIn]: a new one (a restore, a reset) starts them over.
  final Map<String, DateTime> _passed = {};
  int? _passedIn;

  /// Conversations whose locked rows were asked about once this run: keys
  /// may have come while the app was closed.
  final Set<String> _lockedAsked = {};

  /// When each conversation that rang was last read for it, and the read
  /// owed for one that rang again inside [arrivedEvery].
  final Map<String, DateTime> _arrivedAt = {};
  final Map<String, Future<void>> _owed = {};

  /// Finishes when nothing is queued or owed.
  Future<void> get idle async {
    while (true) {
      final owed = [..._owed.values];
      if (owed.isNotEmpty) {
        await Future.wait(owed);
        continue;
      }
      final loop = _loop;
      if (loop == null) return;
      await loop;
    }
  }

  void start() {
    if (_running || kIsWeb) return;
    _running = true;
    _wanted = _feed.wanted.listen((w) {
      w.keys ? unawaited(_keysArrived(w.slot)) : _rang(w.slot);
    });
    _generations = _index.generations.listen((_) => _syncGeneration());
  }

  void stop() {
    _running = false;
    unawaited(_wanted?.cancel());
    _wanted = null;
    unawaited(_generations?.cancel());
    _generations = null;
    _report(const BackfillProgress());
    for (final job in _queue) {
      job.finish();
    }
    _queue.clear();
    _arrivedAt.clear();
  }

  /// A whole pass over [serverId]'s conversations, unless one ended within
  /// [passEvery].
  Future<void> server(String serverId) => _pass(
    BackfillProgress.serverKey(serverId),
    () => _sources.backfillServer(serverId),
  );

  Future<void> central() =>
      _pass(BackfillProgress.centralKey, _sources.backfillCentral);

  /// A new index (a restore, a reset, a clear, a level change) starts the
  /// passes over, and what they reached is forgotten at once rather than
  /// at the next pass, which may be a while coming.
  void _syncGeneration() {
    if (_passedIn == _index.generation) return;
    _passedIn = _index.generation;
    _passed.clear();
    _lockedAsked.clear();
    _report(
      BackfillProgress(
        activity: _progress.activity,
        hold: _progress.hold,
        passKey: _progress.passKey,
        refusedKey: _progress.refusedKey,
      ),
    );
  }

  Future<void> _pass(String key, BackfillSource? Function() find) {
    _syncGeneration();
    final last = _passed[key];
    if (last != null && _now().difference(last) < passEvery) {
      return Future.value();
    }
    List<BackfillConversation>? list;
    var next = 0;
    return _enqueue(key, pass: true, () async {
      _report(_progress.copyWith(stopped: {..._progress.stopped}..remove(key)));
      final source = find();
      if (source == null || !await _anySupported(source.scopes)) {
        // Gone from the list, or no longer searchable: its row goes or
        // says why, so its reach would only hold the line short.
        _report(_progress.copyWith(passes: {..._progress.passes}..remove(key)));
        return;
      }
      list ??= await _fetch(source.conversations);
      final all = list!;
      _reach(key, next, all.length);
      while (next < all.length) {
        final c = all[next];
        if (await _support.allows(c.slot.scope)) {
          if (!_lockedAsked.contains(_keyOf(c.slot))) {
            await _openLocked(source, c.slot);
            _lockedAsked.add(_keyOf(c.slot));
          }
          await _forward(source, c.slot, c.newest);
          await _backward(source, c.slot);
        }
        next++;
        _reach(key, next, all.length);
      }
      if (_passedIn == _index.generation) _passed[key] = _now();
    });
  }

  /// [_arrived] after a spread of this device's own ([arrivedSpread]), and
  /// no sooner than [arrivedEvery] since the last read for [slot]: however
  /// often it rings in between, one read.
  void _rang(MessageCacheSlot slot) {
    final key = _keyOf(slot);
    if (_owed.containsKey(key)) return;
    final last = _arrivedAt[key];
    final since = last == null ? null : _now().difference(last);
    final due = since == null || since >= arrivedEvery
        ? Duration.zero
        : arrivedEvery - since;
    _owed[key] = _wait(due + _spread()).then((_) {
      _owed.remove(key);
      if (!_running) return null;
      _arrivedAt[key] = _now();
      return _arrived(slot);
    });
  }

  Future<void> _arrived(MessageCacheSlot slot) =>
      _enqueue('new:${_keyOf(slot)}', () async {
        final source = _sources.backfillFor(slot);
        if (source == null || !await _support.allows(slot.scope)) return;
        if ((await _walked(slot)).top == null) {
          await _backward(source, slot);
        } else {
          await _forward(source, slot, null);
        }
      });

  Future<void> _keysArrived(MessageCacheSlot slot) =>
      _enqueue('keys:${_keyOf(slot)}', () async {
        final source = _sources.backfillFor(slot);
        if (source == null || !await _support.allows(slot.scope)) return;
        await _openLocked(source, slot);
      });

  // ── The walks ─────────────────────────────────────────────

  Future<({int? top, int? bottom})> _walked(MessageCacheSlot slot) async {
    final value = await _index.meta(cursorKey(slot)) ?? '';
    final at = value.indexOf('|');
    if (at < 0) return (top: null, bottom: null);
    return (
      top: int.tryParse(value.substring(at + 1)),
      bottom: int.tryParse(value.substring(0, at)),
    );
  }

  Future<void> _walk(MessageCacheSlot slot, int? top, int? bottom) =>
      _setMeta(cursorKey(slot), cursorValue(top, bottom));

  /// What is newer than the top of the walk. A page or less is read
  /// forward; more than that is read from the newest down until it meets
  /// the walk, or the level's depth, so a long absence never reads a gap
  /// the level would trim away. Cut off on the way down, the top stays
  /// where it was, and the next pass reads down again.
  Future<void> _forward(
    BackfillSource source,
    MessageCacheSlot slot,
    int? listedNewest,
  ) async {
    final walked = await _walked(slot);
    final top = walked.top;
    if (top == null) return;
    if (listedNewest != null && listedNewest <= top) return;
    final probe = await _fetch(
      () => source.page(slot, afterId: top, limit: pageSize),
    );
    if (!_more(probe)) {
      await _put(source, slot, probe.rows);
      final high = _highest(probe.rows);
      if (high != null) await _walk(slot, high, walked.bottom);
      return;
    }
    int? before;
    int? newTop;
    var fetched = 0;
    while (true) {
      final keep = _index.keep;
      final limit = keep == null ? pageSize : min(pageSize, keep - fetched);
      final page = await _fetch(
        () => source.page(slot, beforeId: before, limit: limit),
      );
      await _put(source, slot, [
        for (final row in page.rows)
          if ((_idOf(row) ?? 0) > top) row,
      ]);
      newTop ??= _highest(page.rows);
      fetched += page.rows.length;
      final low = _lowest(page.rows);
      if (low == null || !_more(page) || low <= top + 1) {
        // Met the walk: one stretch again, from the new top.
        await _walk(slot, newTop ?? top, walked.bottom);
        return;
      }
      if (keep != null && fetched >= keep) {
        // The level's depth before meeting it: what is below is trimmed
        // away, and the walk is this stretch now.
        await _walk(slot, newTop, low);
        return;
      }
      before = low;
    }
  }

  /// Older pages, down from the bottom of the walk, until the level's depth
  /// or the start. A conversation nothing has been read from yet is read
  /// from its newest message.
  Future<void> _backward(BackfillSource source, MessageCacheSlot slot) async {
    while (true) {
      final walked = await _walked(slot);
      final keep = _index.keep;
      int? before;
      var limit = keep == null ? pageSize : min(pageSize, keep);
      if (walked.top != null) {
        if (walked.bottom == null) return;
        final held = (await _index.bounds(slot)).count;
        if (keep != null && held >= keep) return;
        before = walked.bottom;
        if (keep != null) limit = min(pageSize, keep - held);
      }
      final page = await _fetch(
        () => source.page(slot, beforeId: before, limit: limit),
      );
      await _put(source, slot, page.rows);
      final low = _lowest(page.rows);
      final atStart = low == null || !_more(page);
      await _walk(
        slot,
        walked.top ?? _highest(page.rows),
        atStart ? null : low,
      );
      if (atStart) return;
    }
  }

  /// Rows held locked, read again: a key that came since opens them. One
  /// that is gone, or no longer verifies, is taken out.
  Future<void> _openLocked(BackfillSource source, MessageCacheSlot slot) async {
    final ids = (await _index.lockedIds(slot)).reversed.toList();
    for (var i = 0; i < ids.length; i += lockedAtOnce) {
      final chunk = ids.sublist(i, min(i + lockedAtOnce, ids.length));
      final rows = await _fetch(() => source.rowsByIds(slot, chunk));
      final opened = await source.decryptPage(slot, rows);
      _checkFresh();
      await _feed.messages(slot, opened, generation: _generation);
      final kept = {for (final m in opened) m.id};
      await _feed.removed(slot, [
        for (final id in chunk)
          if (!kept.contains('$id')) '$id',
      ]);
    }
  }

  Future<void> _put(
    BackfillSource source,
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;
    final opened = await source.decryptPage(slot, rows);
    _checkFresh();
    await _feed.messages(slot, opened, generation: _generation);
    _report(_progress.copyWith(pages: _progress.pages + 1));
  }

  Future<void> _setMeta(String key, String value) =>
      _index.setMeta(key, value, generation: _generation);

  // ── Progress ──────────────────────────────────────────────

  void _report(BackfillProgress next) {
    if (next == _progress) return;
    _progress = next;
    _onProgress(next);
  }

  /// [done] of [total] conversations of the pass [key] finished.
  void _reach(String key, int done, int total) => _report(
    _progress.copyWith(
      passes: {
        ..._progress.passes,
        key: PassProgress(done: done, total: total),
      },
    ),
  );

  // ── Pacing ────────────────────────────────────────────────

  /// Every request goes through here: it takes the pause the last answer
  /// owes, and waits while something holds it.
  Future<T> _fetch<T>(Future<T> Function() request) async {
    await _payPause();
    for (var hold = await _holding(); hold != null; hold = await _holding()) {
      _checkStillWanted();
      _report(
        _progress.copyWith(activity: BackfillActivity.holding, hold: hold),
      );
      await _wait(holdRecheck);
    }
    _report(
      _progress.copyWith(activity: BackfillActivity.working, clearHold: true),
    );
    _checkStillWanted();
    final answer = await request();
    _checkStillWanted();
    final job = _current;
    if (job != null) job.tries = 0;
    _answeredAt = _now();
    _pauseOwed = true;
    return answer;
  }

  Future<void> _payPause() async {
    if (!_pauseOwed) return;
    _pauseOwed = false;
    await _wait(pause);
  }

  void _checkStillWanted() {
    if (!_running || !_index.isOpen || _index.generation != _generation) {
      throw const _Abandoned();
    }
  }

  /// Before a page is put: still wanted, and answered recently enough.
  void _checkFresh() {
    _checkStillWanted();
    final at = _answeredAt;
    if (at != null && _now().difference(at) > staleAfter) {
      throw const _Abandoned();
    }
  }

  Future<void> _enqueue(
    String key,
    Future<void> Function() work, {
    bool pass = false,
  }) {
    if (!_running || kIsWeb) return Future.value();
    for (final job in _queue) {
      if (job.key == key) return job.done.future;
    }
    final job = _Job(key, work, pass: pass);
    _queue.add(job);
    // A block, not an arrow: an arrow answers the loop itself, and a loop
    // waiting on its own end never ends.
    _loop ??= _drain().whenComplete(() {
      _loop = null;
    });
    return job.done.future;
  }

  Future<void> _drain() async {
    _onWorking(true);
    try {
      while (_running && _queue.isNotEmpty) {
        final job = _current = _queue.removeAt(0);
        _report(
          _progress.copyWith(
            activity: BackfillActivity.working,
            passKey: job.pass ? job.key : null,
            clearPassKey: !job.pass,
            clearHold: true,
            clearRefusedKey: true,
          ),
        );
        final ended = await _attempt(job);
        _current = null;
        await _payPause();
        if (!ended) {
          _report(
            _progress.copyWith(
              activity: BackfillActivity.retrying,
              refusedKey: job.pass ? job.key : null,
              clearRefusedKey: !job.pass,
              clearPassKey: true,
              clearHold: true,
            ),
          );
          // Refused: everything waits, as the design asks of any refusal.
          await _wait(firstBackoff * (1 << job.tries));
          // Then this goes to the back, so one server out of reach does not
          // keep the others from their turn, or is let go.
          if (_running && ++job.tries < triesPerJob) {
            _queue.add(job);
            continue;
          }
          if (job.pass) {
            _passed[job.key] = _now();
            _report(
              _progress.copyWith(stopped: {..._progress.stopped, job.key}),
            );
          }
        }
        job.finish();
      }
    } finally {
      _report(
        _progress.copyWith(
          activity: BackfillActivity.idle,
          clearHold: true,
          clearPassKey: true,
          clearRefusedKey: true,
        ),
      );
      _onWorking(false);
    }
  }

  /// Whether [job] ended, done or abandoned, rather than refused.
  Future<bool> _attempt(_Job job) async {
    if (!_index.isOpen) return true;
    _generation = _index.generation;
    try {
      await job.work();
      return true;
    } on _Abandoned {
      return true;
    } catch (e) {
      // Never the rows or the conversation: the log goes out with bug
      // reports.
      HelperMethods.printDebug('[SearchBackfill] refused: ${e.runtimeType}');
      return false;
    }
  }

  Future<bool> _anySupported(List<String> scopes) async {
    for (final scope in scopes) {
      if (await _support.allows(scope)) return true;
    }
    return false;
  }

  static String _keyOf(MessageCacheSlot slot) =>
      '${slot.scope}|${slot.conversation}';

  static int? _idOf(Map<String, dynamic> row) {
    final id = row['id'];
    return id is int ? id : int.tryParse('$id');
  }

  static int? _highest(List<Map<String, dynamic>> rows) {
    int? high;
    for (final row in rows) {
      final id = _idOf(row);
      if (id != null && (high == null || id > high)) high = id;
    }
    return high;
  }

  static int? _lowest(List<Map<String, dynamic>> rows) {
    int? low;
    for (final row in rows) {
      final id = _idOf(row);
      if (id != null && (low == null || id < low)) low = id;
    }
    return low;
  }
}

class _Job {
  final String key;
  final Future<void> Function() work;

  /// A whole pass over a server, let go for [SearchBackfill.passEvery].
  final bool pass;
  final Completer<void> done = Completer<void>();

  /// Refusals in a row; a page answered starts it over.
  int tries = 0;

  _Job(this.key, this.work, {this.pass = false});

  void finish() {
    if (!done.isCompleted) done.complete();
  }
}

class _Abandoned implements Exception {
  const _Abandoned();
}
