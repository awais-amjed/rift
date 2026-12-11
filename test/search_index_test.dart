import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_doc.dart';
import 'package:rift/logic/services/search/search_index.dart';
import 'package:rift/logic/services/search/search_isolate.dart';

final _seedA = base64Encode(List.filled(32, 1));
final _seedB = base64Encode(List.filled(32, 2));
final _a = MessageCacheSlot.channel(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  channelId: 'a',
);
final _dm = MessageCacheSlot.serverDm(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  peerId: 'p',
);
final _c = MessageCacheSlot.centralDm(peerId: 'q');

SearchDoc _doc(MessageCacheSlot slot, int id, String text) => SearchDoc(
  slot: slot,
  messageId: id,
  senderId: 'u',
  senderName: 'Ann',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: id)),
  editedAt: null,
  text: text,
  unencrypted: false,
  locked: false,
);

void main() {
  late Directory dir;
  late SearchIndex index;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('search_index');
    index = SearchIndex(
      runner: InProcessSearchRunner(),
      path: () async => '${dir.path}/search.db',
    );
  });
  tearDown(() async {
    await index.close();
    dir.deleteSync(recursive: true);
  });

  Future<List<int>> found(String q) async => [
    for (final h in await index.search(q, const SearchScope.everything()))
      h.messageId,
  ];

  test('nothing is kept before a seed is adopted', () async {
    await index.put([_doc(_a, 1, 'early words')]);
    await index.adopt(_seedA);
    expect(await found('early'), isEmpty);
  });

  test('calls complete in the order they were made', () async {
    await index.adopt(_seedA);
    final order = <String>[];
    final f1 = index
        .put([_doc(_a, 1, 'first one')])
        .then((_) => order.add('put'));
    final f2 = index.search('first', const SearchScope.everything()).then((h) {
      order.add('search:${h.length}');
    });
    final f3 = index.remove(_a, [1]).then((_) => order.add('remove'));
    final f4 = index.search('first', const SearchScope.everything()).then((h) {
      order.add('search:${h.length}');
    });
    await Future.wait([f1, f2, f3, f4]);
    expect(order, ['put', 'search:1', 'remove', 'search:0']);
  });

  // A reset must go on to the clips and the fresh state whatever the index
  // does: secure storage is already gone by then.
  test('clear answers even when the wipe throws', () async {
    final broken = SearchIndex(
      runner: _ThrowingRunner(),
      path: () async => '${dir.path}/broken.db',
    );
    await expectLater(broken.clear(), completes);
  });

  test('clear answers when the index never does', () {
    fakeAsync((async) {
      final stuck = SearchIndex(
        runner: _SilentRunner(),
        path: () async => '${dir.path}/stuck.db',
      );
      var done = false;
      stuck.clear().then((_) => done = true);
      async.elapse(SearchIndex.clearWithin + const Duration(seconds: 1));
      expect(done, isTrue);
    });
  });

  test('clear wipes, and a write queued behind it lands nowhere', () async {
    await index.adopt(_seedA);
    await index.put([_doc(_a, 1, 'before clear')]);
    final cleared = index.clear();
    final late = index.put([_doc(_a, 2, 'after clear')]);
    await Future.wait([cleared, late]);
    await index.adopt(_seedA);
    expect(await found('clear'), isEmpty);
  });

  test('a page fetched before a reset never lands in the next index', () async {
    await index.adopt(_seedA);
    final generation = index.generation;
    await index.clear();
    await index.adopt(_seedB);
    await index.put([_doc(_a, 1, 'stale page')], generation: generation);
    expect(await found('stale'), isEmpty);
    await index.put([_doc(_a, 2, 'fresh page')], generation: index.generation);
    expect(await found('page'), [2]);
  });

  test('a forgotten scope takes no writes until it is reopened', () async {
    await index.adopt(_seedA);
    await index.put([_doc(_a, 1, 'kept apple'), _doc(_c, 1, 'central apple')]);
    await index.setMeta('since:${_a.scope}', 'x');
    await index.setMeta('supported:${_a.scope}', 'true');
    await index.forgetScope(_a.scope);
    expect(await found('apple'), [1]);
    expect(await index.meta('since:${_a.scope}'), isNull);
    expect(await index.meta('supported:${_a.scope}'), isNull);
    await index.put([
      _doc(_a, 2, 'late apple'),
      _doc(_c, 2, 'central apple two'),
    ]);
    expect(
      (await index.search('apple', SearchScope.conversation(_a))),
      isEmpty,
    );
    expect(await index.storedIds(_c), [1, 2]);
    index.reopenScope(_a.scope);
    await index.put([_doc(_a, 3, 'back apple')]);
    expect(await index.storedIds(_a), [3]);
  });

  test('adopting another seed starts an empty index', () async {
    await index.adopt(_seedA);
    await index.put([_doc(_a, 1, 'seed a words')]);
    await index.adopt(_seedB);
    expect(await found('words'), isEmpty);
    await index.put([_doc(_a, 2, 'seed b words')]);
    expect(await found('words'), [2]);
  });

  test('the same seed reopens what it kept', () async {
    await index.adopt(_seedA);
    await index.put([_doc(_a, 1, 'kept words')]);
    await index.close();
    index = SearchIndex(
      runner: InProcessSearchRunner(),
      path: () async => '${dir.path}/search.db',
    );
    await index.adopt(_seedA);
    expect(await found('kept'), [1]);
  });

  test('a level trims as it writes', () async {
    await index.adopt(_seedA);
    index.keep = 2;
    await index.put([for (var i = 1; i <= 4; i++) _doc(_dm, i, 'row $i')]);
    expect(await index.storedIds(_dm), [3, 4]);
  });

  test('keepOnly drops the conversations a server stopped listing', () async {
    final b = MessageCacheSlot.channel(
      supabaseUrl: 'https://s.test',
      serverId: 'S',
      channelId: 'b',
    );
    await index.adopt(_seedA);
    await index.put([
      _doc(_a, 1, 'x a'),
      _doc(b, 1, 'x b'),
      _doc(_dm, 1, 'x dm'),
    ]);
    await index.keepOnly(_a.scope, [_a]);
    expect(await index.storedIds(_a), [1]);
    expect(await index.storedIds(b), isEmpty);
    expect(await index.storedIds(_dm), [1]);
  });

  test('the isolate runner gives the same answers', () async {
    final iso = SearchIndex(
      runner: IsolateSearchRunner(),
      path: () async => '${dir.path}/iso.db',
    );
    addTearDown(iso.close);
    await iso.adopt(_seedA);
    await iso.put([_doc(_a, 1, 'over the wall')]);
    final hits = await iso.search('wall', const SearchScope.everything());
    expect(hits.single.messageId, 1);
    expect(await iso.sizeBytes(), greaterThan(0));
    // Every call crosses to the isolate: none may carry anything unsendable.
    await iso.setMeta('k', 'v');
    expect(await iso.meta('k'), 'v');
    await iso.put([_doc(_a, 2, 'two'), _doc(_dm, 1, 'dm')]);
    expect(await iso.storedIds(_a), [1, 2]);
    expect(await iso.lockedIds(_a), isEmpty);
    expect(await iso.conversations(), hasLength(2));
    await iso.markOnlyHere(_a, 2);
    expect(
      (await iso.search(
        'wall',
        const SearchScope.everything(),
      )).single.onlyHere,
      isTrue,
    );
    await iso.dropBelow(_a, 2);
    await iso.remove(_a, [2]);
    await iso.trimAll(1);
    await iso.keepOnly(_a.scope, []);
    await iso.dropConversation(_dm);
    await iso.forgetScope(_c.scope);
    await iso.dropScope(_a.scope);
    expect(await iso.conversations(), isEmpty);
    await iso.setLevel(1000);
    expect((await iso.stats()).conversations, 0);
    await iso.clearHistory();
    expect(iso.isOpen, isTrue);
    await iso.put([_doc(_a, 3, 'after the clear')]);
    expect(await iso.storedIds(_a), [3]);
    await iso.clear();
    expect(await iso.search('wall', const SearchScope.everything()), isEmpty);
  });
}

/// A runner whose every job fails, as a wipe does on Windows when a scanner
/// holds the file.
class _ThrowingRunner implements SearchRunner {
  @override
  Future<T> run<T>(T Function(SearchHost host) op) =>
      Future.error(const FileSystemException('held'));

  @override
  Future<void> dispose() async {}
}

/// A runner whose isolate has died: nothing it is sent is ever answered.
class _SilentRunner implements SearchRunner {
  @override
  Future<T> run<T>(T Function(SearchHost host) op) => Completer<T>().future;

  @override
  Future<void> dispose() async {}
}
