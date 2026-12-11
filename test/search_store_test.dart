import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_doc.dart';
import 'package:rift/data/classes/search_hit.dart';
import 'package:rift/logic/services/search/search_store.dart';

final _key = Uint8List.fromList(List.generate(32, (i) => i));
final _a = MessageCacheSlot.channel(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  channelId: 'a',
);
final _b = MessageCacheSlot.channel(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  channelId: 'b',
);
final _dm = MessageCacheSlot.serverDm(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  peerId: 'p',
);
final _other = MessageCacheSlot.centralDm(peerId: 'q');

SearchDoc _doc(
  MessageCacheSlot slot,
  int id,
  String text, {
  DateTime? at,
  DateTime? edited,
  bool locked = false,
}) => SearchDoc(
  slot: slot,
  messageId: id,
  senderId: 'u',
  senderName: 'Ann',
  createdAt: at ?? DateTime.utc(2026, 1, 1).add(Duration(minutes: id)),
  editedAt: edited,
  text: text,
  unencrypted: false,
  locked: locked,
);

List<int> _ids(List hits) => [for (final h in hits) h.messageId as int];

void main() {
  late SearchStore store;
  setUp(() => store = SearchStore.memory());
  tearDown(() => store.close());

  test('finds text inside a word, in Japanese, whatever the case', () {
    store.put([
      _doc(_a, 1, 'I ate a Raspberry pie'),
      _doc(_a, 2, 'ラズベリーパイ'),
      _doc(_a, 3, 'nothing here'),
    ], keep: null);
    expect(_ids(store.search('spberr', const SearchScope.everything())), [1]);
    expect(_ids(store.search('ベリー', const SearchScope.everything())), [2]);
    expect(_ids(store.search('RASPBERRY', const SearchScope.everything())), [
      1,
    ]);
  });

  test('newest first, whatever order the history arrived in', () {
    store.put([_doc(_a, 3, 'cat three')], keep: null);
    store.put([_doc(_a, 1, 'cat one'), _doc(_a, 2, 'cat two')], keep: null);
    expect(_ids(store.search('cat', const SearchScope.everything())), [
      3,
      2,
      1,
    ]);
  });

  test('two messages at the same microsecond are both kept, in order', () {
    final at = DateTime.utc(2026, 5, 5, 5, 5, 5, 5, 5);
    store.put([_doc(_a, 10, 'same time', at: at)], keep: null);
    store.put([_doc(_b, 10, 'same time', at: at)], keep: null);
    store.put([
      _doc(
        _b,
        11,
        'same time later',
        at: at.add(const Duration(microseconds: 1)),
      ),
    ], keep: null);
    final hits = store.search('same', const SearchScope.everything());
    expect(hits, hasLength(3));
    expect(hits.first.messageId, 11);
    final rows = [for (final h in hits) h.rowId];
    expect(rows, [...rows]..sort((x, y) => y.compareTo(x)));
    expect(rows.toSet(), hasLength(3));
  });

  test('a level keeps only the newest of a conversation', () {
    store.put([for (var i = 1; i <= 5; i++) _doc(_a, i, 'msg $i')], keep: 2);
    store.put([_doc(_b, 1, 'msg b')], keep: 2);
    expect(store.storedIds(_a), [4, 5]);
    expect(store.storedIds(_b), [1]);
    store.trimAll(1);
    expect(store.storedIds(_a), [5]);
  });

  test('an edit is found by its new text, not its old', () {
    store.put([_doc(_a, 1, 'old words')], keep: null);
    final row = store
        .search('old', const SearchScope.everything())
        .single
        .rowId;
    store.put([_doc(_a, 1, 'new words')], keep: null);
    expect(store.search('old', const SearchScope.everything()), isEmpty);
    final hit = store.search('new', const SearchScope.everything()).single;
    expect(hit.rowId, row, reason: 'an edit keeps its place');
  });

  test('a locked copy of a row held open leaves it open', () {
    // A key read that failed makes the same row come back locked; what was
    // read before is still what the sender said.
    store.put([_doc(_a, 1, 'secret plans')], keep: null);
    store.put([_doc(_a, 1, '', locked: true)], keep: null);
    expect(_ids(store.search('plans', const SearchScope.everything())), [1]);
    expect(store.lockedIds(_a), isEmpty);
  });

  test('a locked edit takes the place of the text it changed', () {
    store.put([_doc(_a, 1, 'secret plans')], keep: null);
    store.put([
      _doc(_a, 1, '', locked: true, edited: DateTime.utc(2026, 2, 1)),
    ], keep: null);
    expect(store.search('plans', const SearchScope.everything()), isEmpty);
    expect(store.lockedIds(_a), [1]);
  });

  test('removing what is not there does nothing', () {
    store.put([_doc(_a, 1, 'kept')], keep: null);
    store.remove(_a, [99]);
    store.remove(_other, [1]);
    store.dropConversation(_other);
    store.dropScope('nowhere');
    store.markOnlyHere(_other, 5);
    store.dropBelow(_other, 5);
    expect(store.storedIds(_a), [1]);
    store.remove(_a, [1]);
    expect(store.search('kept', const SearchScope.everything()), isEmpty);
  });

  test('older than the oldest surviving: marked, or dropped', () {
    store.put([for (var i = 1; i <= 4; i++) _doc(_a, i, 'row $i')], keep: null);
    store.markOnlyHere(_a, 3);
    final hits = store.search('row', const SearchScope.everything());
    expect(
      {for (final h in hits) h.messageId: h.onlyHere},
      {4: false, 3: false, 2: true, 1: true},
    );
    store.dropBelow(_a, 3);
    expect(store.storedIds(_a), [3, 4]);
  });

  test('a scope goes whole, a conversation alone', () {
    store.put([
      _doc(_a, 1, 'x1'),
      _doc(_b, 1, 'x2'),
      _doc(_dm, 1, 'x3'),
      _doc(_other, 1, 'x4'),
    ], keep: null);
    store.dropConversation(_b);
    expect(store.storedIds(_b), isEmpty);
    store.dropScope(_a.scope);
    expect(store.storedIds(_a), isEmpty);
    expect(store.storedIds(_dm), [1]);
    expect(store.storedIds(_other), [1]);
  });

  test('a search keeps to its scope', () {
    store.put([
      _doc(_a, 1, 'apple'),
      _doc(_b, 2, 'apple'),
      _doc(_dm, 3, 'apple'),
      _doc(_other, 4, 'apple'),
    ], keep: null);
    expect(_ids(store.search('apple', SearchScope.conversation(_a))), [1]);
    expect(
      _ids(store.search('apple', SearchScope.scopes([_a.scope, _dm.scope]))),
      [3, 2, 1],
    );
    expect(_ids(store.search('apple', const SearchScope.everything())), [
      4,
      3,
      2,
      1,
    ]);
  });

  test('short terms are searched without the index, with long ones too', () {
    store.put([
      _doc(_a, 1, 'go to the shop'),
      _doc(_a, 2, 'go home'),
      _doc(_a, 3, 'went to bed'),
    ], keep: null);
    expect(_ids(store.search('go to', const SearchScope.everything())), [1]);
    expect(_ids(store.search('to shop', const SearchScope.everything())), [1]);
    expect(_ids(store.search('go', const SearchScope.everything())), [2, 1]);
  });

  test('query syntax never throws', () {
    store.put([_doc(_a, 1, 'say "hi" NEAR(x) a*b col:umn -minus')], keep: null);
    for (final q in [
      '"',
      '"hi',
      '*',
      'AND',
      'NEAR(',
      'NEAR(x',
      '-',
      ':',
      'col:umn',
      'a*b',
      '"""',
      '%',
      '_',
      r'\',
    ]) {
      expect(
        () => store.search(q, const SearchScope.everything()),
        returnsNormally,
        reason: q,
      );
    }
    expect(_ids(store.search('NEAR(x', const SearchScope.everything())), [1]);
  });

  test('a locked row is stored without text and listed', () {
    store.put([_doc(_a, 1, '', locked: true), _doc(_a, 2, 'open')], keep: null);
    expect(store.lockedIds(_a), [1]);
    store.put([_doc(_a, 1, 'now readable')], keep: null);
    expect(store.lockedIds(_a), isEmpty);
    expect(_ids(store.search('readable', const SearchScope.everything())), [1]);
  });

  test('paging goes on from the last row', () {
    store.put([
      for (var i = 1; i <= 5; i++) _doc(_a, i, 'page $i'),
    ], keep: null);
    final first = store.search(
      'page',
      const SearchScope.everything(),
      limit: 2,
    );
    expect(_ids(first), [5, 4]);
    final next = store.search(
      'page',
      const SearchScope.everything(),
      limit: 2,
      beforeRowId: first.last.rowId,
    );
    expect(_ids(next), [3, 2]);
  });

  test('the snippet marks the match', () {
    store.put([
      _doc(_a, 1, 'a long line about raspberries and more'),
    ], keep: null);
    final hit = store.search('raspberr', const SearchScope.everything()).single;
    expect(hit.snippet, contains('raspberr'));
  });

  test('a short message shows whole in its snippet', () {
    store.put([_doc(_a, 1, 'lt4 deep quote five')], keep: null);
    final hit = store.search('quote', const SearchScope.everything()).single;
    expect(
      hit.snippet,
      'lt4 deep ${SearchHit.markStart}quote${SearchHit.markEnd} five',
    );
  });

  test('a long message shows a window round its first match', () {
    final text = '${'a' * 200} needle ${'b' * 200}';
    store.put([_doc(_a, 1, text)], keep: null);
    final hit = store.search('needle', const SearchScope.everything()).single;
    final plain = hit.snippet
        .replaceAll(SearchHit.markStart, '')
        .replaceAll(SearchHit.markEnd, '');
    expect(hit.snippet, contains('${SearchHit.markStart}needle'));
    expect(plain, startsWith('…'));
    expect(plain, endsWith('…'));
    expect(plain.length, lessThan(200));
  });

  test('meta is kept, and cleared with null', () {
    store.setMeta('since:x', '2026');
    expect(store.meta('since:x'), '2026');
    store.setMeta('since:x', null);
    expect(store.meta('since:x'), isNull);
  });

  test('the file is encrypted, and a wrong key will not open it', () {
    final dir = Directory.systemTemp.createTempSync('search_store');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/search.db';
    final s = SearchStore.open(path, _key);
    s.put([_doc(_a, 1, 'plainly findable words')], keep: null);
    s.close();
    final bytes = File(path).readAsBytesSync();
    expect(String.fromCharCodes(bytes).contains('plainly findable'), isFalse);
    expect(String.fromCharCodes(bytes).contains('SQLite format'), isFalse);
    final wrong = Uint8List.fromList(List.filled(32, 7));
    expect(() => SearchStore.open(path, wrong), throwsA(anything));
    final again = SearchStore.open(path, _key);
    expect(_ids(again.search('findable', const SearchScope.everything())), [1]);
    expect(again.sizeBytes(), greaterThan(0));
    again.close();
  });
}
