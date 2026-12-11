import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/chat_message.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/logic/services/search/search_feed.dart';
import 'package:rift/logic/services/search/search_index.dart';
import 'package:rift/logic/services/search/search_isolate.dart';
import 'package:rift/logic/services/search/search_support.dart';

final _slot = MessageCacheSlot.channel(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  channelId: 'a',
);

ChatMessage _m(
  String id,
  String text, {
  bool pending = false,
  bool ephemeral = false,
}) => ChatMessage(
  id: id,
  authorId: 'u',
  authorName: 'Ann',
  text: text,
  sentAt: DateTime.utc(
    2026,
    3,
    3,
  ).add(Duration(minutes: int.tryParse(id) ?? 0)),
  isMine: false,
  isPending: pending,
  isEphemeral: ephemeral,
);

void main() {
  late Directory dir;
  late SearchIndex index;
  late SearchSupport support;
  late SearchFeed feed;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('search_feed');
    index = SearchIndex(
      runner: InProcessSearchRunner(),
      path: () async => '${dir.path}/s.db',
    );
    await index.adopt(base64Encode(List.filled(32, 3)));
    support = SearchSupport(index: index);
    feed = SearchFeed(index: index, support: support);
  });
  tearDown(() async {
    await index.close();
    dir.deleteSync(recursive: true);
  });

  test('a server never checked for support indexes nothing', () async {
    await feed.messages(_slot, [_m('1', 'hello there')]);
    expect(await index.storedIds(_slot), isEmpty);
  });

  test('one that said no indexes nothing', () async {
    await support.set(_slot.scope, false);
    await feed.messages(_slot, [_m('1', 'hello there')]);
    expect(await index.storedIds(_slot), isEmpty);
  });

  test(
    'a supported server is indexed, pending and ephemeral rows left out',
    () async {
      await support.set(_slot.scope, true);
      expect(await support.allows(_slot.scope), isTrue);
      await feed.messages(_slot, [
        _m('1', 'hello there'),
        _m('pending-2', 'on its way', pending: true),
        _m('3', 'only for you', ephemeral: true),
      ]);
      expect(await index.storedIds(_slot), [1]);
    },
  );

  test(
    'removed takes the ids out, and ignores ones that are not numbers',
    () async {
      await support.set(_slot.scope, true);
      await feed.messages(_slot, [_m('1', 'one'), _m('2', 'two')]);
      await feed.removed(_slot, ['1', 'pending-9']);
      expect(await index.storedIds(_slot), [2]);
    },
  );

  test('a delete heard right after a page is not overtaken by it', () async {
    await support.set(_slot.scope, true);
    // Neither awaited before the other starts, as a live insert then delete
    // arrive: the page's support check must not let the delete run first.
    final page = feed.messages(_slot, [_m('1', 'gone soon'), _m('2', 'stays')]);
    final gone = feed.removed(_slot, ['1']);
    await Future.wait([page, gone]);
    expect(await index.storedIds(_slot), [2]);
  });

  test('a page decrypted before a reset does not land after it', () async {
    await support.set(_slot.scope, true);
    final pending = feed.messages(_slot, [_m('1', 'stale words')]);
    await index.clear();
    await index.adopt(base64Encode(List.filled(32, 4)));
    await support.set(_slot.scope, true);
    await pending;
    expect(await index.storedIds(_slot), isEmpty);
  });
}
