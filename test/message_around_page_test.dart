import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/channel.dart';
import 'package:rift/data/classes/chat_message.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_hit.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/classes/server_limits.dart';
import 'package:rift/data/enums/channel_type.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/services/message_around.dart';
import 'package:rift/logic/services/search/search_feed.dart';
import 'package:rift/logic/services/search/search_index.dart';
import 'package:rift/logic/services/search/search_isolate.dart';
import 'package:rift/logic/services/search/search_support.dart';
import 'package:rift/presentation/common/chat/chat_message_list.dart';
import 'package:rift/presentation/common/chat/only_here_message_view.dart';

import 'support/stub_members_cubit.dart';

final _slot = MessageCacheSlot.channel(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  channelId: 'a',
);

ChatMessage _m(int id, [String? text]) => ChatMessage(
  id: '$id',
  authorId: 'u',
  authorName: 'Ann',
  text: text ?? 'message number $id',
  sentAt: DateTime.utc(2026, 3, 3).add(Duration(minutes: id)),
  isMine: false,
);

Map<String, dynamic> _row(int id) => {'id': id};

class _MemoryStorage implements Storage {
  final Map<String, dynamic> _data = {};
  @override
  dynamic read(String key) => _data[key];
  @override
  Future<void> write(String key, dynamic value) async => _data[key] = value;
  @override
  Future<void> delete(String key) async => _data.remove(key);
  @override
  Future<void> clear() async => _data.clear();
  @override
  Future<void> close() async {}
}

void main() {
  // ── What a jump found ──────────────────────────────────────
  group('what a jump to a message found', () {
    test('a window that holds it shows it', () {
      expect(
        AroundOutcome.judge(5, landed: true, olderRows: [_row(5), _row(4)]),
        AroundOutcome.shown,
      );
    });

    test('there but not shown: dropped or locked, not gone', () {
      expect(
        AroundOutcome.judge(5, landed: false, olderRows: [_row(5), _row(4)]),
        AroundOutcome.unshown,
      );
    });

    test('missing with older history still there: deleted', () {
      expect(
        AroundOutcome.judge(5, landed: false, olderRows: [_row(4), _row(2)]),
        AroundOutcome.deleted,
      );
    });

    test('missing with nothing older: past what the server keeps', () {
      expect(
        AroundOutcome.judge(5, landed: false, olderRows: const []),
        AroundOutcome.pastHistory,
      );
    });
  });

  // ── What the index does about it ───────────────────────────
  group('the index after a jump', () {
    late Directory dir;
    late SearchIndex index;
    late SearchFeed feed;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('message_around');
      index = SearchIndex(
        runner: InProcessSearchRunner(),
        path: () async => '${dir.path}/s.db',
      );
      await index.adopt(base64Encode(List.filled(32, 3)));
      final support = SearchSupport(index: index);
      await support.set(_slot.scope, true);
      feed = SearchFeed(index: index, support: support);
      await feed.messages(_slot, [for (var i = 1; i <= 6; i++) _m(i)]);
    });
    tearDown(() async {
      await index.close();
      dir.deleteSync(recursive: true);
    });

    test('a deleted message is forgotten, and only it', () async {
      await feed.gone(_slot, 4, AroundOutcome.deleted, follow: false);
      expect(await index.storedIds(_slot), [1, 2, 3, 5, 6]);
    });

    test('past the history, kept: it and older are only here', () async {
      await feed.gone(_slot, 3, AroundOutcome.pastHistory, follow: false);
      expect(await index.storedIds(_slot), [1, 2, 3, 4, 5, 6]);
      expect(await index.sharedIds(_slot), [4, 5, 6]);
    });

    test('past the history, following the server: dropped', () async {
      await feed.gone(_slot, 3, AroundOutcome.pastHistory, follow: true);
      expect(await index.storedIds(_slot), [4, 5, 6]);
    });

    test('a message shown, unshown or not reached changes nothing', () async {
      for (final outcome in [
        AroundOutcome.shown,
        AroundOutcome.unshown,
        AroundOutcome.failed,
      ]) {
        await feed.gone(_slot, 4, outcome, follow: true);
      }
      expect(await index.sharedIds(_slot), [1, 2, 3, 4, 5, 6]);
    });

    test('the whole stored text of one message', () async {
      expect(await index.textOf(_slot, 4), 'message number 4');
      expect(await index.textOf(_slot, 99), isNull);
    });
  });

  // ── Whose rule decides ─────────────────────────────────────
  group("which rule a server's devices follow", () {
    Server server({required bool follows, bool? channel}) => Server(
      id: 'S',
      name: 'S',
      supabaseUrl: 'https://s.test',
      token: 't',
      limits: ServerLimits(devicesFollowRetention: follows),
      channels: [
        Channel(
          id: 'a',
          name: 'general',
          channelType: ChannelType.text,
          devicesFollowRetention: channel,
        ),
      ],
    );

    test("a channel's own choice wins", () {
      expect(
        server(follows: false, channel: true).devicesFollow(channelId: 'a'),
        isTrue,
      );
      expect(
        server(follows: true, channel: false).devicesFollow(channelId: 'a'),
        isFalse,
      );
    });

    test("a channel with none, and the DMs, take the server's", () {
      expect(server(follows: true).devicesFollow(channelId: 'a'), isTrue);
      expect(server(follows: true).devicesFollow(), isTrue);
      expect(server(follows: false).devicesFollow(channelId: 'zz'), isFalse);
    });
  });

  // ── Opening one only this device has ───────────────────────
  group('a message only this device has', () {
    final hit = SearchHit(
      slot: _slot,
      messageId: 4,
      senderId: 'u',
      senderName: 'Ann',
      createdAt: DateTime.utc(2025, 6, 2, 15, 4),
      snippet: 'message',
      onlyHere: true,
      unencrypted: false,
      rowId: 4,
    );

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [ThemeState()]),
        home: Scaffold(
          body: OnlyHereMessageView(hit: hit, text: 'the whole of it'),
        ),
      ),
    );

    testWidgets('shows who, when, all of it, and why it is alone', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('Ann'), findsOneWidget);
      expect(find.text('the whole of it'), findsOneWidget);
      expect(find.text('Only on this device'), findsOneWidget);
      expect(find.textContaining('2025'), findsOneWidget);
      // Nobody else can see it: nothing to answer, react to or pin.
      expect(find.text('Reply'), findsNothing);
      expect(find.text('Pin'), findsNothing);
    });

    testWidgets('Copy puts the text on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      await pump(tester);
      await tester.tap(find.text('Copy'));
      await tester.pump();
      expect(copied, 'the whole of it');
    });
  });

  // ── A jump asked for before the list was there ─────────────
  group('a jump asked for before the list is built', () {
    setUpAll(() => HydratedBloc.storage = _MemoryStorage());

    testWidgets('is taken once the list is up', (tester) async {
      final requests = ValueNotifier<String?>('3');
      addTearDown(requests.dispose);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
            BlocProvider<AppCubit>(create: (_) => AppCubit()),
            BlocProvider<ServerMembersCubit>(create: (_) => StubMembersCubit()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ChatMessageList(
                messages: [for (var i = 1; i <= 5; i++) _m(i)],
                controller: ScrollController(),
                jumpRequests: requests,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests.value, isNull);
    });
  });
}
