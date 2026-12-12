import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/changes_unavailable.dart';
import 'package:rift/data/classes/chat_message.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_doc.dart';
import 'package:rift/logic/services/search/backfill_holds.dart';
import 'package:rift/logic/services/search/backfill_progress.dart';
import 'package:rift/logic/services/search/search_backfill.dart';
import 'package:rift/logic/services/search/search_feed.dart';
import 'package:rift/logic/services/search/search_index.dart';
import 'package:rift/logic/services/search/search_isolate.dart';
import 'package:rift/logic/services/search/search_support.dart';

const _url = 'https://s.test';
final _a = MessageCacheSlot.channel(
  supabaseUrl: _url,
  serverId: 'S',
  channelId: 'a',
);
final _b = MessageCacheSlot.channel(
  supabaseUrl: _url,
  serverId: 'S',
  channelId: 'b',
);
final _p = MessageCacheSlot.centralDm(peerId: 'p');
final _scopes = MessageCacheSlot.scopesOfServer(_url, 'S');

ChatMessage _m(int id, {bool locked = false}) => ChatMessage(
  id: '$id',
  authorId: 'u',
  authorName: 'Ann',
  text: locked ? '' : 'word$id',
  sentAt: DateTime.utc(2026, 3, 3).add(Duration(minutes: id)),
  isMine: false,
  isLocked: locked,
);

/// A server or central with [rows] ids 1..n per conversation.
class _Source implements BackfillSource {
  @override
  final List<String> scopes;
  final Map<MessageCacheSlot, int> rows;
  final Map<MessageCacheSlot, int?> newest;
  Set<int> lockedNow = const {};
  int failures = 0;

  /// Refusals of the conversation list itself, before any page.
  int listFailures = 0;
  Set<int> failOnCall = const {};
  int _calls = 0;
  int inFlight = 0;
  int mostInFlight = 0;

  /// Run as a page is opened: between its answer and its put.
  Future<void> Function()? beforeDecrypt;
  final List<({MessageCacheSlot slot, int? before, int? after, int limit})>
  pages = [];
  final List<List<int>> byIds = [];

  /// The most rows a page request comes back with, as on a server from
  /// before self-host 091 (101); unbounded when null.
  final int? ceiling;

  _Source(this.scopes, this.rows, {this.newest = const {}, this.ceiling});

  @override
  Future<List<BackfillConversation>> conversations() async {
    if (listFailures > 0) {
      listFailures--;
      throw const ChangesUnavailable('rate limited');
    }
    return [for (final slot in rows.keys) (slot: slot, newest: newest[slot])];
  }

  @override
  Future<BackfillPage> page(
    MessageCacheSlot slot, {
    int? beforeId,
    int? afterId,
    required int limit,
  }) async {
    inFlight++;
    mostInFlight = inFlight > mostInFlight ? inFlight : mostInFlight;
    try {
      await Future<void>.delayed(Duration.zero);
      final call = _calls++;
      if (failures > 0 || failOnCall.contains(call)) {
        if (failures > 0) failures--;
        throw const ChangesUnavailable('rate limited');
      }
      pages.add((slot: slot, before: beforeId, after: afterId, limit: limit));
      final all = [for (var i = 1; i <= (rows[slot] ?? 0); i++) i];
      final List<int> wanted = afterId != null
          ? all.where((id) => id > afterId).toList()
          : all.reversed
                .where((id) => beforeId == null || id < beforeId)
                .toList();
      // What the app's reads do: ask for one row past the page, then split
      // it off. A server's ceiling cuts the answer before the split.
      final answered = wanted.take(min(limit + 1, ceiling ?? limit + 1));
      return (
        rows: [
          for (final id in answered.take(limit)) <String, dynamic>{'id': id},
        ],
        hasMore: answered.length > limit,
      );
    } finally {
      inFlight--;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> rowsByIds(
    MessageCacheSlot slot,
    List<int> ids,
  ) async {
    byIds.add(ids);
    return [
      for (final id in ids)
        if (id <= (rows[slot] ?? 0)) <String, dynamic>{'id': id},
    ];
  }

  @override
  Future<List<ChatMessage>> decryptPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) async {
    await beforeDecrypt?.call();
    return [
      for (final r in rows)
        _m(r['id'] as int, locked: lockedNow.contains(r['id'])),
    ];
  }
}

class _Sources implements BackfillSources {
  final _Source server;
  final _Source central;
  _Sources(this.server, this.central);

  /// The server left the list: no source for it any more.
  bool serverGone = false;

  @override
  BackfillSource? backfillServer(String serverId) => serverGone ? null : server;

  @override
  BackfillSource? backfillCentral() => central;

  @override
  BackfillSource? backfillFor(MessageCacheSlot slot) =>
      slot.scope == MessageCacheSlot.centralScope ? central : server;
}

void main() {
  late Directory dir;
  late SearchIndex index;
  late SearchSupport support;
  late SearchFeed feed;
  late _Source server;
  late _Source central;
  late List<Duration> waits;
  late List<BackfillHold?> holds;
  late List<bool> working;
  late List<BackfillProgress> progress;
  late _Sources sources;

  var clock = DateTime.utc(2026, 12, 11, 9);
  var spreadBy = Duration.zero;

  SearchBackfill backfill({Future<void> Function(Duration)? wait}) =>
      SearchBackfill(
        now: () => clock,
        spread: () => spreadBy,
        sources: sources = _Sources(server, central),
        index: index,
        support: support,
        feed: feed,
        holding: () async => holds.isEmpty ? null : holds.removeAt(0),
        onWorking: working.add,
        onProgress: progress.add,
        wait: wait ?? (d) async => waits.add(d),
      )..start();

  Future<List<int>> ids(MessageCacheSlot slot) => index.storedIds(slot);

  Future<void> supportAll() async {
    for (final scope in [..._scopes, MessageCacheSlot.centralScope]) {
      await support.set(scope, true);
    }
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('search_backfill');
    index = SearchIndex(
      runner: InProcessSearchRunner(),
      path: () async => '${dir.path}/s.db',
    );
    await index.adopt(base64Encode(List.filled(32, 6)));
    support = SearchSupport(index: index);
    feed = SearchFeed(index: index, support: support);
    server = _Source(_scopes, {_a: 1000});
    central = _Source([MessageCacheSlot.centralScope], {});
    clock = DateTime.utc(2026, 12, 11, 9);
    waits = [];
    spreadBy = Duration.zero;
    holds = [];
    working = [];
    progress = [];
    await supportAll();
  });
  tearDown(() async {
    await index.close();
    dir.deleteSync(recursive: true);
  });

  test('the default level is one page per conversation', () async {
    await backfill().server('S');
    expect(server.pages, [(slot: _a, before: null, after: null, limit: 50)]);
    expect((await ids(_a)).length, 50);
    expect(
      await index.meta(SearchBackfill.cursorKey(_a)),
      SearchBackfill.cursorValue(1000, 951),
    );
  });

  test('a higher level walks on at once, inside the hour', () async {
    final b = backfill();
    await b.server('S');
    expect((await ids(_a)).length, 50);

    await index.setLevel(150);
    server.pages.clear();
    await b.server('S');
    final held = await ids(_a);
    expect(held.length, 150);
    expect(held.first, 851);
  });

  test('a lower level then a higher one leaves no hole', () async {
    await index.setLevel(150);
    final b = backfill();
    await b.server('S');
    await index.setLevel(50);
    expect((await ids(_a)).length, 50);

    await index.setLevel(150);
    await b.server('S');
    final held = await ids(_a);
    expect(held.length, 150);
    expect(held, [for (var id = 851; id <= 1000; id++) id]);
  });

  test('it stops at the level\'s depth', () async {
    index.keep = 700;
    await backfill().server('S');
    expect(
      [for (final p in server.pages) (p.before, p.limit)],
      [(null, 500), (501, 200)],
    );
    final held = await ids(_a);
    expect(held.length, 700);
    expect(held.first, 301);
  });

  test('everything reads to the start and marks it done', () async {
    index.keep = null;
    server = _Source(_scopes, {_a: 1100});
    await backfill().server('S');
    expect([for (final p in server.pages) p.before], [null, 601, 101]);
    expect((await ids(_a)).length, 1100);
    expect(
      await index.meta(SearchBackfill.cursorKey(_a)),
      SearchBackfill.cursorValue(1100, null),
    );

    final again = backfill();
    server.pages.clear();
    await again.server('S');
    expect(server.pages.where((p) => p.after == null), isEmpty);
  });

  test('it asks for pages of 500', () async {
    index.keep = null;
    server = _Source(_scopes, {_a: 1200});
    await backfill().server('S');
    expect(
      [for (final p in server.pages) (p.before, p.limit)],
      [(null, 500), (701, 500), (201, 500)],
    );
    expect((await ids(_a)).length, 1200);
  });

  test(
    'a server that answers 101 to a page of 500 is read to the start',
    () async {
      // A server from before self-host 091 clamps a page at 101, and the
      // split then finds nothing past the page: read as the start, the walk
      // stopped at the newest 101.
      index.keep = null;
      server = _Source(_scopes, {_a: 350}, ceiling: 101);
      await backfill().server('S');
      expect((await ids(_a)).length, 350);
      expect(
        await index.meta(SearchBackfill.cursorKey(_a)),
        SearchBackfill.cursorValue(350, null),
      );
    },
  );

  test('a server that answers 101 is read to the level\'s depth', () async {
    index.keep = 300;
    server = _Source(_scopes, {_a: 1000}, ceiling: 101);
    await backfill().server('S');
    final held = await ids(_a);
    expect(held.length, 300);
    expect(held.first, 701);
  });

  test('it resumes from the cursor', () async {
    index.keep = null;
    await index.put([
      for (var id = 300; id <= 1000; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(1000, 400),
    );
    await backfill().server('S');
    final back = [
      for (final p in server.pages)
        if (p.after == null) p.before,
    ];
    expect(back.first, 400);
  });

  test('a first walk starts from the newest, whatever the chat fed', () async {
    // A jump to an old message feeds a window far back; walking on from
    // below what is held would skip everything between.
    index.keep = 100;
    await index.put([
      for (var id = 401; id <= 450; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await backfill().server('S');
    expect(server.pages.first, (
      slot: _a,
      before: null,
      after: null,
      limit: 100,
    ));
    final held = await ids(_a);
    expect(held.where((id) => id > 900), hasLength(100));
  });

  test(
    'a conversation empty on its first walk is read once it is not',
    () async {
      server = _Source(_scopes, {_a: 0});
      final worker = backfill();
      await worker.server('S');
      expect(await ids(_a), isEmpty);
      server.rows[_a] = 30;
      clock = clock.add(const Duration(hours: 2));
      await worker.server('S');
      expect(await ids(_a), hasLength(30));
    },
  );

  test('what the chat fed above the walk leaves no hole below it', () async {
    index.keep = null;
    server = _Source(_scopes, {_a: 300});
    await index.put([
      for (var id = 1; id <= 100; id++) SearchDoc.fromMessage(_m(id), _a)!,
      // The newest page, fed as the conversation was opened.
      for (var id = 251; id <= 300; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(100, null),
    );
    await backfill().server('S');
    expect(await ids(_a), hasLength(300));
  });

  test('a walk down from the top cut off is taken up again', () async {
    index.keep = null;
    server = _Source(_scopes, {_a: 300});
    await index.put([
      for (var id = 1; id <= 100; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(100, null),
    );
    // The probe, the newest page, then a refusal before the next.
    server.failOnCall = {2};
    await backfill().server('S');
    expect(await ids(_a), hasLength(300));
  });

  test('it walks forward to what is new since', () async {
    await index.put([
      for (var id = 951; id <= 990; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(990, null),
    );
    await backfill().server('S');
    expect(server.pages.first, (
      slot: _a,
      before: null,
      after: 990,
      limit: SearchBackfill.pageSize,
    ));
    expect((await ids(_a)).last, 1000);
  });

  test('rings for one conversation are read at most once per window', () async {
    await index.put([
      for (var id = 951; id <= 990; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(990, null),
    );
    server = _Source(_scopes, {_a: 991});
    final worker = backfill();
    feed.arrived(_a);
    await worker.idle;
    expect(server.pages, hasLength(1));
    expect((await ids(_a)).last, 991);

    // A busy channel: three more rings inside the window are one read,
    // made when the window ends.
    server.rows[_a] = 994;
    clock = clock.add(const Duration(seconds: 30));
    feed.arrived(_a);
    feed.arrived(_a);
    feed.arrived(_a);
    await worker.idle;
    expect(server.pages, hasLength(2));
    expect(
      waits,
      contains(SearchBackfill.arrivedEvery - const Duration(seconds: 30)),
    );
    expect((await ids(_a)).last, 994);
  });

  // Every online device hears the same ring at the same moment; read at
  // once, a hundred members are a hundred reads in one second.
  test('a ring is read after a spread of its own, not at once', () async {
    await index.put([
      for (var id = 951; id <= 990; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(990, null),
    );
    server = _Source(_scopes, {_a: 991});
    spreadBy = const Duration(seconds: 17);
    final worker = backfill();
    feed.arrived(_a);
    await worker.idle;
    expect(waits.first, const Duration(seconds: 17));
    expect(server.pages, hasLength(1));
  });

  test('the spread stays inside its bound', () {
    for (var i = 0; i < 200; i++) {
      final d = SearchBackfill.randomSpread();
      expect(d, greaterThanOrEqualTo(Duration.zero));
      expect(d, lessThan(SearchBackfill.arrivedSpread));
    }
  });

  test('a gap longer than a page is read from the top down', () async {
    await index.put([
      for (var id = 1; id <= 10; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(10, null),
    );
    await backfill().server('S');
    expect(server.pages[1], (slot: _a, before: null, after: null, limit: 50));
    final held = await ids(_a);
    expect(held.first, 951);
    expect(held.last, 1000);
  });

  test('a conversation the list says has nothing new is not asked', () async {
    server = _Source(_scopes, {_a: 1000}, newest: {_a: 1000});
    await index.put([
      for (var id = 951; id <= 1000; id++) SearchDoc.fromMessage(_m(id), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(1000, null),
    );
    await backfill().server('S');
    expect(server.pages, isEmpty);
  });

  test(
    'it backs off after a refusal, then lets the pass go for an hour',
    () async {
      List<Duration> backoffs() => [
        for (final w in waits)
          if (w >= SearchBackfill.firstBackoff) w,
      ];
      server.failures = 3;
      final worker = backfill();
      await worker.server('S');
      expect(backoffs(), const [
        Duration(seconds: 30),
        Duration(seconds: 60),
        Duration(seconds: 120),
      ]);
      expect(await ids(_a), isEmpty);
      await worker.server('S');
      expect(backoffs(), hasLength(3));
      expect(server.pages, isEmpty);

      clock = clock.add(const Duration(minutes: 61));
      await worker.server('S');
      expect((await ids(_a)).length, 50);
    },
  );

  test('another server answering does not start the backoff over', () async {
    central = _Source([MessageCacheSlot.centralScope], {_p: 10});
    server.failures = 3;
    final worker = backfill();
    await Future.wait([worker.server('S'), worker.central()]);
    expect(await ids(_p), hasLength(10));
    expect(
      [
        for (final w in waits)
          if (w >= SearchBackfill.firstBackoff) w,
      ],
      const [
        Duration(seconds: 30),
        Duration(seconds: 60),
        Duration(seconds: 120),
      ],
    );
  });

  test('a page that answers starts the backoff over', () async {
    index.keep = 1000;
    server.failOnCall = {0, 2};
    await backfill().server('S');
    expect(
      [
        for (final w in waits)
          if (w >= SearchBackfill.firstBackoff) w,
      ],
      [const Duration(seconds: 30), const Duration(seconds: 30)],
    );
  });

  test('it pauses between pages', () async {
    index.keep = 1000;
    await backfill().server('S');
    expect(server.pages.length, 2);
    // And one after the conversation list, which is a request too.
    expect(waits.where((w) => w == SearchBackfill.pause).length, 3);
  });

  test('it never has two pages in flight', () async {
    server = _Source(_scopes, {_a: 1000, _b: 1000});
    central = _Source([MessageCacheSlot.centralScope], {_p: 500});
    index.keep = 300;
    final worker = backfill();
    await Future.wait([
      worker.server('S'),
      worker.central(),
      Future(() => feed.arrived(_a)),
      Future(() => feed.arrived(_p)),
    ]);
    await worker.idle;
    expect(server.pages, isNotEmpty);
    expect(central.pages, isNotEmpty);
    expect(server.mostInFlight, 1);
    expect(central.mostInFlight, 1);
  });

  test('an unsupported scope is never fetched', () async {
    await support.set(_scopes[0], false);
    central = _Source([MessageCacheSlot.centralScope], {_p: 10});
    await support.set(MessageCacheSlot.centralScope, false);
    final worker = backfill();
    await worker.server('S');
    await worker.central();
    feed.arrived(_a);
    await worker.idle;
    expect(server.pages, isEmpty);
    expect(central.pages, isEmpty);
  });

  test('it waits while something holds it', () async {
    holds = [BackfillHold.call, BackfillHold.call];
    await backfill().server('S');
    expect(waits.take(2), [
      SearchBackfill.holdRecheck,
      SearchBackfill.holdRecheck,
    ]);
    expect(server.pages, hasLength(1));
  });

  test('it watches for games only while it has work', () async {
    final worker = backfill();
    await worker.server('S');
    await worker.idle;
    expect(working, [true, false]);
  });

  test('a pass within the hour asks nothing again', () async {
    final worker = backfill();
    await worker.server('S');
    server.pages.clear();
    await worker.server('S');
    expect(server.pages, isEmpty);
  });

  test('a new index starts the passes over', () async {
    final worker = backfill();
    await worker.server('S');
    await index.clear();
    await index.adopt(base64Encode(List.filled(32, 7)));
    await supportAll();
    server.pages.clear();
    await worker.server('S');
    expect(server.pages, isNotEmpty);
  });

  test('a key arriving opens what was locked', () async {
    server = _Source(_scopes, {_a: 1000}, newest: {_a: 1000});
    await index.put([
      for (var id = 951; id <= 1000; id++)
        SearchDoc.fromMessage(_m(id, locked: id.isEven), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(1000, null),
    );
    expect(await index.lockedIds(_a), hasLength(25));
    final worker = backfill();
    feed.keysArrived(_a);
    await Future<void>.delayed(Duration.zero);
    await worker.idle;
    expect(await index.lockedIds(_a), isEmpty);
    final hits = await index.search('word952', SearchScope.conversation(_a));
    expect(hits, hasLength(1));
  });

  test('the first pass of a run opens what was locked meanwhile', () async {
    server = _Source(_scopes, {_a: 1000}, newest: {_a: 1000});
    await index.put([
      for (var id = 951; id <= 1000; id++)
        SearchDoc.fromMessage(_m(id, locked: id == 960), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(1000, null),
    );
    server.lockedNow = {960};
    final worker = backfill();
    await worker.server('S');
    expect(server.byIds, [
      [960],
    ]);
    expect(await index.lockedIds(_a), [960]);
  });

  test('locked rows are asked about once a run, not every pass', () async {
    server = _Source(_scopes, {_a: 1000}, newest: {_a: 1000});
    await index.put([
      for (var id = 951; id <= 1000; id++)
        SearchDoc.fromMessage(_m(id, locked: id == 960), _a)!,
    ]);
    await index.setMeta(
      SearchBackfill.cursorKey(_a),
      SearchBackfill.cursorValue(1000, null),
    );
    server.lockedNow = {960};
    final worker = backfill();
    await worker.server('S');
    clock = clock.add(const Duration(hours: 2));
    await worker.server('S');
    expect(server.byIds, hasLength(1));
  });

  test('a page fetched before another vault opened lands nowhere', () async {
    server.beforeDecrypt = () async {
      server.beforeDecrypt = null;
      await index.adopt(base64Encode(List.filled(32, 9)));
      await supportAll();
    };
    await backfill().server('S');
    expect(await ids(_a), isEmpty);
    expect(await index.meta(SearchBackfill.cursorKey(_a)), isNull);
  });

  test('a page is put before the pause after it', () async {
    final heldAtPause = <int>[];
    await backfill(
      wait: (d) async {
        waits.add(d);
        heldAtPause.add((await ids(_a)).length);
      },
    ).server('S');
    // The list, then the page: by the page's pause it is in the index.
    expect(heldAtPause.last, 50);
  });

  test('a page answered long before it could be put is dropped', () async {
    // The laptop slept between the answer and the put: a catch-up on waking
    // may already have removed what this page still holds.
    server.beforeDecrypt = () async {
      server.beforeDecrypt = null;
      clock = clock.add(const Duration(minutes: 3));
    };
    await backfill().server('S');
    expect(await ids(_a), isEmpty);
    expect(await index.meta(SearchBackfill.cursorKey(_a)), isNull);
  });

  group('progress', () {
    final key = BackfillProgress.serverKey('S');

    test('a pass counts each channel or DM as it ends', () async {
      server = _Source(_scopes, {_a: 10, _b: 10});
      final worker = backfill();
      await worker.server('S');
      await worker.idle;
      final reached = <PassProgress>[];
      for (final p in progress) {
        final pass = p.passes[key];
        if (pass != null && (reached.isEmpty || reached.last != pass)) {
          reached.add(pass);
        }
      }
      expect(reached, const [
        PassProgress(done: 0, total: 2),
        PassProgress(done: 1, total: 2),
        PassProgress(done: 2, total: 2),
      ]);
      expect(
        progress.any(
          (p) => p.activity == BackfillActivity.working && p.passKey == key,
        ),
        isTrue,
      );
      expect(progress.last.activity, BackfillActivity.idle);
      expect(progress.last.passKey, isNull);
    });

    test('a hold says why, and the work goes on after it', () async {
      holds = [BackfillHold.game];
      final worker = backfill();
      await worker.server('S');
      await worker.idle;
      final held = progress.indexWhere(
        (p) =>
            p.activity == BackfillActivity.holding &&
            p.hold == BackfillHold.game,
      );
      expect(held, isNot(-1));
      expect(
        progress
            .skip(held + 1)
            .any(
              (p) => p.activity == BackfillActivity.working && p.hold == null,
            ),
        isTrue,
      );
      expect(progress.last.activity, BackfillActivity.idle);
    });

    test('a refusal names the pass refused, then it works again', () async {
      server.failures = 1;
      final worker = backfill();
      await worker.server('S');
      await worker.idle;
      final refused = progress.indexWhere(
        (p) => p.activity == BackfillActivity.retrying && p.refusedKey == key,
      );
      expect(refused, isNot(-1));
      expect(
        progress
            .skip(refused + 1)
            .any(
              (p) =>
                  p.activity == BackfillActivity.working &&
                  p.refusedKey == null,
            ),
        isTrue,
      );
      expect(progress.last.passes[key], const PassProgress(done: 1, total: 1));
    });

    test('each page put is counted, so settings can read again', () async {
      index.keep = 700;
      await backfill().server('S');
      expect(progress.last.pages, 2);
    });

    test('a server gone from the list takes its reach with it', () async {
      final worker = backfill();
      await worker.server('S');
      expect(progress.last.passes.keys, [key]);
      clock = clock.add(const Duration(minutes: 61));
      sources.serverGone = true;
      await worker.server('S');
      expect(progress.last.passes, isEmpty);
      expect(progress.last.stopped, isEmpty);
    });

    test('a server that can no longer be searched drops its reach', () async {
      final worker = backfill();
      await worker.server('S');
      clock = clock.add(const Duration(minutes: 61));
      for (final scope in _scopes) {
        await support.set(scope, false);
      }
      await worker.server('S');
      expect(progress.last.passes, isEmpty);
    });

    test('a pass let go after its refusals is marked stopped', () async {
      server.listFailures = 3;
      final worker = backfill();
      await worker.server('S');
      await worker.idle;
      expect(progress.last.activity, BackfillActivity.idle);
      expect(progress.last.stopped, {key});
      expect(progress.last.passes, isEmpty);

      clock = clock.add(const Duration(minutes: 61));
      await worker.server('S');
      expect(progress.last.stopped, isEmpty);
      expect(progress.last.passes[key], const PassProgress(done: 1, total: 1));
    });

    test('a new index forgets the reach at once, before any pass', () async {
      final worker = backfill();
      await worker.server('S');
      await index.setLevel(150);
      await pumpEventQueue();
      expect(progress.last.passes, isEmpty);
      await index.clear();
      await pumpEventQueue();
      expect(progress.last, const BackfillProgress());
    });

    test('stopped, it reports nothing held over', () async {
      final worker = backfill();
      await worker.server('S');
      worker.stop();
      expect(progress.last, const BackfillProgress());
    });

    test('a new index forgets what the passes reached', () async {
      central = _Source([MessageCacheSlot.centralScope], {_p: 10});
      final worker = backfill();
      await worker.central();
      expect(progress.last.passes.keys, [BackfillProgress.centralKey]);
      await index.clear();
      await index.adopt(base64Encode(List.filled(32, 7)));
      await supportAll();
      await worker.server('S');
      expect(progress.last.passes.keys, [key]);
    });
  });

  test('stopped, it fetches nothing more', () async {
    index.keep = null;
    final worker = backfill();
    final pass = worker.server('S');
    worker.stop();
    await pass;
    expect(server.pages.length, lessThanOrEqualTo(1));
  });
}
