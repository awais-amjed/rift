import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/chat_message.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/message_changes.dart';
import 'package:rift/data/classes/search_doc.dart';
import 'package:rift/logic/services/search/search_catch_up.dart';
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
final _dm = MessageCacheSlot.serverDm(
  supabaseUrl: _url,
  serverId: 'S',
  peerId: 'q',
);
final _scopes = MessageCacheSlot.scopesOfServer(_url, 'S');

ChatMessage _m(int id, String text) => ChatMessage(
  id: '$id',
  authorId: 'u',
  authorName: 'Ann',
  text: text,
  sentAt: DateTime.utc(2026, 3, 3).add(Duration(minutes: id)),
  isMine: false,
);

SearchDoc _doc(MessageCacheSlot slot, int id, String text) =>
    SearchDoc.fromMessage(_m(id, text), slot)!;

MessageChanges _changes({
  bool stale = false,
  List<({MessageCacheSlot slot, int id})> deleted = const [],
  // Every channel the member can read is listed, as a server lists them.
  Map<MessageCacheSlot, int?>? oldest,
  bool dmsListed = false,
}) => MessageChanges(
  now: DateTime.utc(2026, 12, 11, 10),
  stale: stale,
  deleted: deleted,
  more: false,
  last: 0,
  oldest: oldest ?? {_a: 1, _b: 1},
  dmsListed: dmsListed,
);

/// A server or central, answering from what the test sets.
class _Source implements CatchUpSource {
  @override
  final List<String> scopes;
  MessageChanges? changes;
  Object? throwOnEdits;
  List<EditedRow> edited = const [];
  Set<int> present = const {};
  Set<int> forged = const {};
  bool follows = false;
  bool banned = false;
  var asks = 0;
  DateTime? askedSince;
  final List<List<int>> idsAsked = [];

  @override
  final String? listedScope;

  _Source(this.scopes, this.changes, {this.listedScope});

  @override
  Future<MessageChanges?> since(DateTime? since) async {
    asks++;
    askedSince = since;
    return changes;
  }

  @override
  Future<List<EditedRow>> editedSince(DateTime since) async {
    if (throwOnEdits != null) throw throwOnEdits!;
    return edited;
  }

  @override
  Future<Set<int>> idsPresent(MessageCacheSlot slot, List<int> ids) async {
    idsAsked.add(ids);
    return {...ids.where(present.contains)};
  }

  @override
  Future<List<ChatMessage>> decryptPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) async => [
    for (final r in rows)
      if (!forged.contains(r['id'])) _m(r['id'] as int, r['text'] as String),
  ];

  @override
  bool followsRetention(MessageCacheSlot slot) => follows;

  @override
  bool get shutOut => banned;
}

class _Sources implements CatchUpSources {
  final _Source server;
  final _Source central;
  _Sources(this.server, this.central);

  @override
  CatchUpSource? serverSource(String serverId) => server;

  @override
  CatchUpSource? centralSource() => central;
}

void main() {
  late Directory dir;
  late SearchIndex index;
  late SearchSupport support;
  late _Source server;
  late _Source central;
  late SearchCatchUp catchUp;

  Future<List<int>> ids(MessageCacheSlot slot) => index.storedIds(slot);

  Future<List<bool>> onlyHere(MessageCacheSlot slot, String word) async => [
    for (final h in await index.search(word, SearchScope.conversation(slot)))
      h.onlyHere,
  ];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('search_catch_up');
    index = SearchIndex(
      runner: InProcessSearchRunner(),
      path: () async => '${dir.path}/s.db',
    );
    await index.adopt(base64Encode(List.filled(32, 4)));
    support = SearchSupport(index: index);
    server = _Source(_scopes, _changes(), listedScope: _scopes.first);
    central = _Source([MessageCacheSlot.centralScope], _changes());
    catchUp = SearchCatchUp(
      sources: _Sources(server, central),
      index: index,
      support: support,
      feed: SearchFeed(index: index, support: support),
    );
  });
  tearDown(() async {
    await index.close();
    dir.deleteSync(recursive: true);
  });

  test('a server without the call is unsupported and keeps nothing', () async {
    await index.put([_doc(_a, 1, 'hello there')]);
    server.changes = null;
    await catchUp.server('S');
    expect(await support.allows(_scopes[0]), isFalse);
    expect(await support.allows(_scopes[1]), isFalse);
    expect(await index.meta(SearchSupport.keyOf(_scopes[0])), 'false');
    expect(await ids(_a), isEmpty);
  });

  test('one with it is supported, and asked from where it left off', () async {
    await catchUp.server('S');
    expect(await support.allows(_scopes[0]), isTrue);
    expect(await support.allows(_scopes[1]), isTrue);
    expect(server.askedSince, isNull);
    await catchUp.server('S');
    expect(server.askedSince, DateTime.utc(2026, 12, 11, 10));
  });

  test('a delete removes its message and nothing else', () async {
    await index.put([
      _doc(_a, 1, 'hello one'),
      _doc(_a, 2, 'hello two'),
      _doc(_b, 2, 'hello other'),
    ]);
    server.changes = _changes(deleted: [(slot: _a, id: 2)]);
    await catchUp.server('S');
    expect(await ids(_a), [1]);
    expect(await ids(_b), [2]);
  });

  test('a delete in a conversation never kept changes nothing', () async {
    await index.put([_doc(_a, 1, 'hello one')]);
    final unknown = MessageCacheSlot.channel(
      supabaseUrl: _url,
      serverId: 'S',
      channelId: 'nowhere',
    );
    server.changes = _changes(deleted: [(slot: unknown, id: 1)]);
    await catchUp.server('S');
    expect(await ids(_a), [1]);
    expect(await index.conversations(), [_a]);
  });

  test('an edit replaces the text, and a forged one leaves', () async {
    await index.put([_doc(_a, 1, 'hello before'), _doc(_a, 2, 'hello kept')]);
    await catchUp.server('S');
    server.edited = [
      (slot: _a, row: {'id': 1, 'text': 'goodbye after'}),
      (slot: _a, row: {'id': 2, 'text': 'forged words'}),
    ];
    server.forged = {2};
    await catchUp.server('S');
    expect(await ids(_a), [1]);
    expect(await index.search('before', SearchScope.conversation(_a)), isEmpty);
    expect(
      await index.search('after', SearchScope.conversation(_a)),
      hasLength(1),
    );
  });

  test('a channel the server no longer lists as readable goes', () async {
    // Taken out of a private channel, or the channel deleted, while another
    // server was on screen: its deletes are no longer told to this member.
    await index.put([
      _doc(_a, 1, 'hello kept'),
      _doc(_b, 1, 'hello gone'),
      _doc(_dm, 1, 'hello dm'),
    ]);
    server.changes = _changes(oldest: {_a: 1});
    await catchUp.server('S');
    expect(await ids(_a), [1]);
    expect(await ids(_b), isEmpty);
    expect(await ids(_dm), [1]);
  });

  // DESIGN, *Losing access*: a ban or a kick drops the rows, as leaving
  // does. The server stays on the rail, shut, and its deletes are no longer
  // told to this member.
  test('a server that shut this member out keeps nothing of it', () async {
    await index.put([_doc(_a, 1, 'hello there'), _doc(_dm, 2, 'a word')]);
    server.banned = true;
    expect(await catchUp.server('S'), isFalse);
    expect(server.asks, 0);
    expect(await ids(_a), isEmpty);
    expect(await ids(_dm), isEmpty);
  });

  test('central lists no conversations to keep only', () async {
    // A deleted account's DMs stay, as "Only on this device".
    await index.put([_doc(_p, 1, 'hello there')]);
    central.changes = _changes(oldest: const {}, dmsListed: true);
    await catchUp.central();
    expect(await ids(_p), [1]);
  });

  test('what retention removed is marked by default', () async {
    await index.put([_doc(_a, 1, 'hello old'), _doc(_a, 5, 'hello new')]);
    server.changes = _changes(oldest: {_a: 5});
    await catchUp.server('S');
    expect(await ids(_a), [1, 5]);
    expect(await onlyHere(_a, 'old'), [true]);
    expect(await onlyHere(_a, 'new'), [false]);
  });

  test('a conversation with nothing left is marked whole', () async {
    await index.put([_doc(_a, 1, 'hello old')]);
    server.changes = _changes(oldest: {_a: null});
    await catchUp.server('S');
    expect(await onlyHere(_a, 'old'), [true]);
  });

  test('and dropped where the owner has devices follow retention', () async {
    await index.put([_doc(_a, 1, 'hello old'), _doc(_a, 5, 'hello new')]);
    server.changes = _changes(oldest: {_a: 5});
    server.follows = true;
    await catchUp.server('S');
    expect(await ids(_a), [5]);
  });

  // A DM conversation retention emptied has no head left on the server, so
  // it is missing from the list rather than listed with nothing.
  test(
    'a DM conversation missing where DMs are listed is marked whole',
    () async {
      await index.put([_doc(_dm, 1, 'hello old')]);
      server.changes = _changes(dmsListed: true);
      await catchUp.server('S');
      expect(await onlyHere(_dm, 'old'), [true]);
    },
  );

  test('and dropped where the owner has devices follow retention', () async {
    await index.put([_doc(_dm, 1, 'hello old')]);
    server.changes = _changes(dmsListed: true);
    server.follows = true;
    await catchUp.server('S');
    expect(await ids(_dm), isEmpty);
  });

  test('a server that lists no DMs leaves them as they are', () async {
    await index.put([_doc(_dm, 1, 'hello old')]);
    await catchUp.server('S');
    expect(await onlyHere(_dm, 'old'), [false]);
  });

  test('a central conversation with nothing left is marked whole', () async {
    await index.put([_doc(_p, 1, 'hello old')]);
    central.changes = _changes(oldest: const {}, dmsListed: true);
    await catchUp.central();
    expect(await onlyHere(_p, 'old'), [true]);
  });

  // The answer was worked out before a message the device has since been
  // given: that one is not what retention removed.
  test('nothing left marks only what came before the answer', () async {
    final late = SearchDoc.fromMessage(
      ChatMessage(
        id: '9',
        authorId: 'u',
        authorName: 'Ann',
        text: 'hello late',
        sentAt: DateTime.utc(2026, 12, 11, 10, 3),
        isMine: false,
      ),
      _dm,
    )!;
    await index.put([_doc(_dm, 1, 'hello old'), late]);
    await index.put([_doc(_a, 1, 'channel old')]);
    server.changes = _changes(oldest: {_a: null, _b: 1}, dmsListed: true);
    await catchUp.server('S');
    expect(await onlyHere(_dm, 'old'), [true]);
    expect(await onlyHere(_dm, 'late'), [false]);
    expect(await onlyHere(_a, 'old'), [true]);
  });

  test('central marks', () async {
    await index.put([_doc(_p, 1, 'hello old'), _doc(_p, 5, 'hello new')]);
    central.changes = _changes(oldest: {_p: 5});
    await catchUp.central();
    expect(await ids(_p), [1, 5]);
    expect(await onlyHere(_p, 'old'), [true]);
  });

  test(
    'stale: what the server no longer has goes, and nothing is marked',
    () async {
      await index.put([
        _doc(_a, 1, 'hello one'),
        _doc(_a, 2, 'hello two'),
        _doc(_a, 3, 'hello three'),
      ]);
      server.changes = _changes(stale: true, oldest: {_a: 2});
      server.present = {2, 3};
      await catchUp.server('S');
      expect(await ids(_a), [2, 3]);
      expect(await onlyHere(_a, 'hello'), [false, false]);
    },
  );

  test('stale: what was already only on this device stays', () async {
    // Marked in an earlier run, retention had taken it: nobody can delete
    // it from the server after that. Row 2, found below the oldest only
    // now, could have been deleted by its sender first, so it goes.
    await index.put([
      _doc(_a, 1, 'hello one'),
      _doc(_a, 2, 'hello two'),
      _doc(_a, 3, 'hello three'),
      _doc(_a, 5, 'hello five'),
    ]);
    server.changes = _changes(oldest: {_a: 2});
    await catchUp.server('S');
    expect(await onlyHere(_a, 'one'), [true]);

    server.changes = _changes(stale: true, oldest: {_a: 3});
    server.present = {3};
    await catchUp.server('S');
    expect(await ids(_a), [1, 3]);
    expect(await onlyHere(_a, 'one'), [true]);
    expect(server.idsAsked.last, [2, 3, 5]);
  });

  test('stale: the ids go to the server 5000 at a time', () async {
    index.keep = null;
    await index.put([for (var i = 1; i <= 5001; i++) _doc(_a, i, 'hello $i')]);
    server.changes = _changes(stale: true);
    server.present = {for (var i = 1; i <= 5001; i++) i};
    await catchUp.server('S');
    expect(server.idsAsked.map((a) => a.length), [5000, 1]);
    expect(await ids(_a), hasLength(5001));
  });

  test('a failure keeps the old time to ask from', () async {
    expect(await catchUp.server('S'), isTrue);
    final before = await index.meta(SearchCatchUp.sinceKey(_scopes[0]));
    expect(before, isNotNull);
    server.changes = MessageChanges(
      now: DateTime.utc(2026, 12, 12),
      stale: false,
      deleted: const [],
      more: false,
      last: 0,
      oldest: const {},
    );
    server.throwOnEdits = StateError('offline');
    // Answered false, so the download does not set out after it.
    expect(await catchUp.server('S'), isFalse);
    expect(await index.meta(SearchCatchUp.sinceKey(_scopes[0])), before);
  });

  test('one run at a time per server', () async {
    final first = catchUp.server('S');
    final second = catchUp.server('S');
    await Future.wait([first, second]);
    expect(identical(first, second), isTrue);
  });
}
