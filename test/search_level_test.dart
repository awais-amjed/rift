import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_doc.dart';
import 'package:rift/data/classes/search_level.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/services/search/search_backfill.dart';
import 'package:rift/logic/services/search/search_index.dart';
import 'package:rift/logic/services/search/search_isolate.dart';
import 'package:rift/logic/services/search/search_support.dart';
import 'package:rift/presentation/screens/settings/widgets/search/search_estimate.dart';

final _seed = base64Encode(List.filled(32, 1));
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

SearchDoc _doc(MessageCacheSlot slot, int id) => SearchDoc(
  slot: slot,
  messageId: id,
  senderId: 'u',
  senderName: 'Ann',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: id)),
  editedAt: null,
  text: 'words $id',
  unencrypted: false,
  locked: false,
);

List<SearchDoc> _docs(MessageCacheSlot slot, int count) => [
  for (var id = 1; id <= count; id++) _doc(slot, id),
];

void main() {
  group('SearchLevel', () {
    test('keeps a number, or everything', () {
      expect(SearchLevel.fifty.keep, 50);
      expect(SearchLevel.newest(1234).keep, 1234);
      expect(const SearchLevel.everything().keep, isNull);
    });

    test('a number outside 50 to 100,000 is held to it', () {
      expect(SearchLevel.newest(10).keep, 50);
      expect(SearchLevel.newest(0).keep, 50);
      expect(SearchLevel.newest(200000).keep, 100000);
    });

    test('the four levels saved before any number reads as theirs', () {
      expect(SearchLevel.fromJson('fifty'), SearchLevel.newest(50));
      expect(SearchLevel.fromJson('thousand'), SearchLevel.newest(1000));
      expect(SearchLevel.fromJson('twoThousand'), SearchLevel.newest(2000));
      expect(
        SearchLevel.fromJson('everything'),
        const SearchLevel.everything(),
      );
    });

    test('each level reads back as itself', () {
      for (final level in [
        SearchLevel.fifty,
        SearchLevel.newest(777),
        const SearchLevel.everything(),
      ]) {
        expect(SearchLevel.fromJson(level.toJson()), level);
      }
    });

    test('a value this build does not know is the default', () {
      expect(SearchLevel.fromJson('ten'), SearchLevel.fifty);
      expect(SearchLevel.fromJson(null), SearchLevel.fifty);
      expect(SearchLevel.fromJson(12.5), SearchLevel.fifty);
    });
  });

  group('AppState', () {
    test('search keeps the newest 50 until changed', () {
      expect(const AppState().searchLevel, SearchLevel.fifty);
    });

    test('it pauses for games and mobile data, not calls, until told', () {
      const fresh = AppState();
      expect(fresh.searchPausesInCalls, isFalse);
      expect(fresh.searchPausesInGames, isTrue);
      expect(fresh.searchPausesOnMobileData, isTrue);
      final saved = jsonDecode(
        jsonEncode(
          const AppState(
            searchPausesInCalls: true,
            searchPausesInGames: false,
            searchPausesOnMobileData: false,
          ).toJson(),
        ),
      );
      final back = AppState.fromJson(saved);
      expect(back.searchPausesInCalls, isTrue);
      expect(back.searchPausesInGames, isFalse);
      expect(back.searchPausesOnMobileData, isFalse);
      // Saved by a build from before the settings.
      final older = Map<String, dynamic>.from(saved)
        ..remove('searchPausesInCalls')
        ..remove('searchPausesInGames')
        ..remove('searchPausesOnMobileData');
      final old = AppState.fromJson(older);
      expect(old.searchPausesInCalls, isFalse);
      expect(old.searchPausesInGames, isTrue);
      expect(old.searchPausesOnMobileData, isTrue);
    });

    test('a level survives a JSON round-trip', () {
      final state = AppState(searchLevel: SearchLevel.newest(3500));
      final json = jsonDecode(jsonEncode(state.toJson()));
      expect(AppState.fromJson(json).searchLevel, SearchLevel.newest(3500));
    });

    test('everything survives a JSON round-trip', () {
      const state = AppState(searchLevel: SearchLevel.everything());
      final json = jsonDecode(jsonEncode(state.toJson()));
      expect(
        AppState.fromJson(json).searchLevel,
        const SearchLevel.everything(),
      );
    });

    test('a fixed level saved by a development build reads as its number', () {
      final json = const AppState().toJson()..['searchLevel'] = 'thousand';
      expect(AppState.fromJson(json).searchLevel, SearchLevel.newest(1000));
    });

    test('a state saved before the setting existed keeps 50', () {
      final json = const AppState().toJson()..remove('searchLevel');
      expect(AppState.fromJson(json).searchLevel, SearchLevel.fifty);
    });
  });

  group('SearchIndex.setLevel', () {
    late Directory dir;
    late SearchIndex index;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('search_level');
      index = SearchIndex(
        runner: InProcessSearchRunner(),
        path: () async => '${dir.path}/search.db',
      )..keep = null;
      await index.adopt(_seed);
    });
    tearDown(() async {
      await index.close();
      dir.deleteSync(recursive: true);
    });

    test('a lower level trims every conversation to it', () async {
      await index.put(_docs(_a, 120));
      await index.put(_docs(_b, 30));
      await index.setLevel(50);
      expect((await index.bounds(_a)).count, 50);
      expect((await index.bounds(_a)).oldest, 71);
      expect((await index.bounds(_b)).count, 30);
      expect(index.keep, 50);
    });

    test('a change clears where each download had got to', () async {
      await index.put(_docs(_a, 10));
      await index.setMeta(
        SearchBackfill.cursorKey(_a),
        SearchBackfill.cursorValue(10, 1),
      );
      await index.setMeta('since:x', 'kept');
      await index.setLevel(1000);
      expect(await index.meta(SearchBackfill.cursorKey(_a)), isNull);
      expect(await index.meta('since:x'), 'kept');
    });

    test('the same level again clears nothing', () async {
      await index.setLevel(1000);
      await index.setMeta(SearchBackfill.cursorKey(_a), '1|10');
      final before = index.generation;
      await index.setLevel(1000);
      expect(await index.meta(SearchBackfill.cursorKey(_a)), '1|10');
      expect(index.generation, before);
    });

    test('a page fetched under the old level lands nowhere', () async {
      final asOf = index.generation;
      await index.setLevel(1000);
      await index.put(_docs(_a, 5), generation: asOf);
      await index.setMeta(
        SearchBackfill.cursorKey(_a),
        '1|5',
        generation: asOf,
      );
      expect((await index.bounds(_a)).count, 0);
      expect(await index.meta(SearchBackfill.cursorKey(_a)), isNull);
    });

    test(
      'a level changed while the index was shut applies on opening',
      () async {
        await index.setLevel(null);
        await index.put(_docs(_a, 80));
        await index.setMeta(SearchBackfill.cursorKey(_a), '1|80');
        await index.close();

        final reopened = SearchIndex(
          runner: InProcessSearchRunner(),
          path: () async => '${dir.path}/search.db',
        )..keep = 50;
        await reopened.adopt(_seed);
        expect((await reopened.bounds(_a)).count, 50);
        expect(await reopened.meta(SearchBackfill.cursorKey(_a)), isNull);
        await reopened.close();
      },
    );

    test('opening at the level it was left at keeps the cursors', () async {
      await index.setLevel(1000);
      await index.setMeta(SearchBackfill.cursorKey(_a), '1|10');
      await index.close();

      final reopened = SearchIndex(
        runner: InProcessSearchRunner(),
        path: () async => '${dir.path}/search.db',
      )..keep = 1000;
      await reopened.adopt(_seed);
      expect(await reopened.meta(SearchBackfill.cursorKey(_a)), '1|10');
      await reopened.close();
    });

    test('stats count messages and conversations', () async {
      await index.put(_docs(_a, 3));
      await index.put(_docs(_b, 2));
      final stats = await index.stats();
      expect(stats.messages, 5);
      expect(stats.conversations, 2);
      expect(stats.bytes, greaterThan(0));
    });

    test('counts each scope\'s messages', () async {
      final other = MessageCacheSlot.channel(
        supabaseUrl: 'https://t.test',
        serverId: 'T',
        channelId: 'c',
      );
      await index.put(_docs(_a, 3));
      await index.put(_docs(_b, 2));
      await index.put(_docs(other, 4));
      expect(await index.countsByScope(), {_a.scope: 5, other.scope: 4});
    });

    test('an empty index counts nothing', () async {
      expect(await index.countsByScope(), isEmpty);
    });

    test('clearing history empties it and opens it again', () async {
      await index.put(_docs(_a, 3));
      final cleared = index.cleared.first;
      await index.clearHistory();
      await cleared;
      expect(index.isOpen, isTrue);
      expect((await index.bounds(_a)).count, 0);
      await index.put(_docs(_a, 2));
      expect((await index.bounds(_a)).count, 2);
    });

    test('a server that answered no is listed as refusing', () async {
      final support = SearchSupport(index: index);
      await support.set('s1', false);
      await support.set('s2', true);
      expect(await support.refuses('s1'), isTrue);
      expect(await support.refuses('s2'), isFalse);
      // Never asked: not known to refuse.
      expect(await support.refuses('s3'), isFalse);
    });
  });

  group('SearchEstimate', () {
    test('measured bytes per message times conversations times the level', () {
      const stats = (bytes: 100000, messages: 100, conversations: 4);
      expect(SearchEstimate.bytesFor(SearchLevel.fifty, stats), 200000);
      expect(SearchEstimate.bytesFor(SearchLevel.newest(1000), stats), 4000000);
    });

    test('an empty index guesses 700 bytes a message', () {
      const stats = (bytes: 4096, messages: 0, conversations: 2);
      expect(SearchEstimate.bytesFor(SearchLevel.fifty, stats), 70000);
    });

    test('everything has no estimate', () {
      const stats = (bytes: 100000, messages: 100, conversations: 4);
      expect(
        SearchEstimate.bytesFor(const SearchLevel.everything(), stats),
        isNull,
      );
      expect(
        SearchEstimate.label(const SearchLevel.everything(), stats),
        'depends on history',
      );
    });

    test('nothing to go on yet shows no estimate', () {
      const stats = (bytes: 4096, messages: 0, conversations: 0);
      expect(SearchEstimate.label(SearchLevel.fifty, stats), isNull);
    });

    test('a level reads as about its size', () {
      const stats = (bytes: 100000, messages: 100, conversations: 4);
      expect(SearchEstimate.label(SearchLevel.fifty, stats), 'About 195 KB');
    });
  });
}
