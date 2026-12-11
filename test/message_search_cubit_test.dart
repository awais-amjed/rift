import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_hit.dart';
import 'package:rift/logic/cubits/message_search/message_search_cubit.dart';
import 'package:rift/logic/services/search/search_query.dart';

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

SearchHit _hit(int rowId, {String text = 'x', MessageCacheSlot? slot}) =>
    SearchHit(
      slot: slot ?? _a,
      messageId: rowId,
      senderId: 'u',
      senderName: 'Ann',
      createdAt: DateTime.utc(2026, 3, 3),
      snippet: text,
      onlyHere: false,
      unencrypted: false,
      rowId: rowId,
    );

/// One search the cubit asked for, answered when the test says.
class _Ask {
  final String input;
  final SearchScope scope;
  final int limit;
  final int? beforeRowId;
  final answer = Completer<List<SearchHit>>();
  _Ask(this.input, this.scope, this.limit, this.beforeRowId);
}

void main() {
  _slotPlaces();

  late List<_Ask> asks;
  late MessageSearchCubit cubit;

  Future<List<SearchHit>> search(
    String input,
    SearchScope scope, {
    int limit = 50,
    int? beforeRowId,
  }) {
    final ask = _Ask(input, scope, limit, beforeRowId);
    asks.add(ask);
    return ask.answer.future;
  }

  setUp(() {
    asks = [];
    cubit = MessageSearchCubit(search: search, pageSize: 3)
      ..openIn(SearchScope.conversation(_a));
  });
  tearDown(() => cubit.close());

  test('typing is searched once, 150 ms after the last key', () {
    fakeAsync((time) {
      cubit
        ..setQuery('str')
        ..setQuery('stre')
        ..setQuery('stream');
      expect(cubit.state.loading, isTrue);
      time.elapse(const Duration(milliseconds: 149));
      expect(asks, isEmpty);
      time.elapse(const Duration(milliseconds: 1));
      expect(asks.map((a) => a.input), ['stream']);
      expect(asks.single.scope, SearchScope.conversation(_a));
      expect(asks.single.beforeRowId, isNull);
    });
  });

  test('an answer to an older query is ignored', () {
    fakeAsync((time) {
      cubit.setQuery('alpha');
      time.elapse(const Duration(milliseconds: 150));
      cubit.setQuery('beta');
      time.elapse(const Duration(milliseconds: 150));
      expect(asks.map((a) => a.input), ['alpha', 'beta']);

      asks[1].answer.complete([_hit(9, text: 'beta')]);
      time.flushMicrotasks();
      asks[0].answer.complete([_hit(8, text: 'alpha')]);
      time.flushMicrotasks();

      expect(cubit.state.hits.map((h) => h.snippet), ['beta']);
      expect(cubit.state.loading, isFalse);
    });
  });

  test('the next page asks below the last hit and is appended', () {
    fakeAsync((time) {
      cubit.setQuery('stream');
      time.elapse(const Duration(milliseconds: 150));
      asks.last.answer.complete([_hit(30), _hit(20), _hit(10)]);
      time.flushMicrotasks();
      expect(cubit.state.hasMore, isTrue);

      cubit.loadMore();
      cubit.loadMore(); // a second scroll while the first is out asks nothing
      expect(asks, hasLength(2));
      expect(asks.last.beforeRowId, 10);
      asks.last.answer.complete([_hit(5)]);
      time.flushMicrotasks();

      expect(cubit.state.hits.map((h) => h.rowId), [30, 20, 10, 5]);
      expect(cubit.state.hasMore, isFalse);
      cubit.loadMore();
      expect(asks, hasLength(2));
    });
  });

  test('a page that lands after the query changed is dropped', () {
    fakeAsync((time) {
      cubit.setQuery('stream');
      time.elapse(const Duration(milliseconds: 150));
      asks.last.answer.complete([_hit(30), _hit(20), _hit(10)]);
      time.flushMicrotasks();
      cubit.loadMore();
      final page = asks.last;
      cubit.setQuery('other');
      page.answer.complete([_hit(5)]);
      time.flushMicrotasks();
      expect(cubit.state.hits.map((h) => h.rowId), isNot(contains(5)));
    });
  });

  test('a scope change searches again at once', () {
    fakeAsync((time) {
      cubit.setQuery('stream');
      time.elapse(const Duration(milliseconds: 150));
      asks.last.answer.complete([_hit(30)]);
      time.flushMicrotasks();

      cubit.setScope(const SearchScope.everything());
      expect(asks, hasLength(2));
      expect(asks.last.scope, const SearchScope.everything());
      expect(cubit.state.scope, const SearchScope.everything());
      expect(cubit.state.hits, isEmpty);
      expect(cubit.state.loading, isTrue);
    });
  });

  test('an empty query clears the hits and asks nothing', () {
    fakeAsync((time) {
      cubit.setQuery('stream');
      time.elapse(const Duration(milliseconds: 150));
      final first = asks.last;
      cubit.setQuery('  ');
      first.answer.complete([_hit(30)]);
      time.elapse(const Duration(milliseconds: 300));

      expect(asks, hasLength(1));
      expect(cubit.state.hits, isEmpty);
      expect(cubit.state.loading, isFalse);
      expect(cubit.state.query, '  ');
    });
  });

  test('opening in another conversation starts over; the same one keeps', () {
    fakeAsync((time) {
      cubit.setQuery('stream');
      time.elapse(const Duration(milliseconds: 150));
      asks.last.answer.complete([_hit(30)]);
      time.flushMicrotasks();

      cubit.openIn(SearchScope.conversation(_a));
      expect(cubit.state.query, 'stream');
      expect(cubit.state.hits, hasLength(1));

      cubit.openIn(SearchScope.conversation(_b));
      expect(cubit.state.query, '');
      expect(cubit.state.hits, isEmpty);
      expect(cubit.state.scope, SearchScope.conversation(_b));
      expect(cubit.state.home, SearchScope.conversation(_b));
    });
  });

  test('a hit found gone is dropped from the list', () {
    fakeAsync((time) {
      cubit.setQuery('stream');
      time.elapse(const Duration(milliseconds: 150));
      asks.last.answer.complete([_hit(30), _hit(20)]);
      time.flushMicrotasks();
      cubit.drop(cubit.state.hits.first);
      expect(cubit.state.hits.map((h) => h.rowId), [20]);
    });
  });
  group('mentions in results', () {
    late List<(MessageCacheSlot, List<String>)> lookups;
    late Map<String, String> answer;
    late MessageSearchCubit named;

    setUp(() {
      lookups = [];
      answer = {'macfinal': 'Mac Final'};
      named = MessageSearchCubit(
        search: search,
        pageSize: 3,
        names: (slot, names) async {
          lookups.add((slot, names));
          return answer;
        },
      )..openIn(SearchScope.conversation(_a));
    });
    tearDown(() => named.close());

    test('a channel result\'s names are looked up in its channel, once', () {
      fakeAsync((time) {
        named.setQuery('icon');
        time.elapse(const Duration(milliseconds: 150));
        asks.last.answer.complete([
          _hit(30, text: '@macfinal icon'),
          _hit(20, text: '@MacFinal and @ann icon'),
          _hit(10, text: '@ann icon', slot: _b),
        ]);
        time.flushMicrotasks();
        expect(lookups.map((l) => (l.$1, l.$2.join(','))), [
          (_a, 'macfinal,ann'),
          (_b, 'ann'),
        ]);
        expect(named.state.mentionNames[_a], {'macfinal': 'Mac Final'});

        named.loadMore();
        asks.last.answer.complete([_hit(5, text: '@macfinal again')]);
        time.flushMicrotasks();
        expect(lookups, hasLength(2), reason: 'asked already');
      });
    });

    test('a DM result\'s names are not looked up, as its chat does not', () {
      fakeAsync((time) {
        final dm = MessageCacheSlot.serverDm(
          supabaseUrl: 'https://s.test',
          serverId: 'S',
          peerId: 'p',
        );
        named.setQuery('icon');
        time.elapse(const Duration(milliseconds: 150));
        asks.last.answer.complete([_hit(30, text: '@macfinal', slot: dm)]);
        time.flushMicrotasks();
        expect(lookups, isEmpty);
      });
    });

    test('a lookup that found nobody is asked again by the next search', () {
      fakeAsync((time) {
        answer = {};
        named.setQuery('icon');
        time.elapse(const Duration(milliseconds: 150));
        asks.last.answer.complete([_hit(30, text: '@macfinal icon')]);
        time.flushMicrotasks();
        named.setQuery('icons');
        time.elapse(const Duration(milliseconds: 150));
        asks.last.answer.complete([_hit(30, text: '@macfinal icon')]);
        time.flushMicrotasks();
        expect(lookups, hasLength(2));
      });
    });
  });
}

void _slotPlaces() {
  test('a slot names the server and conversation it belongs to', () {
    final channel = MessageCacheSlot.channel(
      supabaseUrl: 'https://s.test:8443',
      serverId: 'S1',
      channelId: 'c9',
    );
    expect(channel.server, (
      supabaseUrl: 'https://s.test:8443',
      serverId: 'S1',
    ));
    expect(channel.channelId, 'c9');
    expect(channel.peerId, isNull);
    expect(channel.isCentral, isFalse);

    final dm = MessageCacheSlot.serverDm(
      supabaseUrl: 'https://s.test',
      serverId: 'S1',
      peerId: 'p2',
    );
    expect(dm.server, (supabaseUrl: 'https://s.test', serverId: 'S1'));
    expect(dm.peerId, 'p2');
    expect(dm.channelId, isNull);

    final central = MessageCacheSlot.centralDm(peerId: 'p3');
    expect(central.server, isNull);
    expect(central.peerId, 'p3');
    expect(central.isCentral, isTrue);
  });
}
