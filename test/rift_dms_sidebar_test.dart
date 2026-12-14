import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/api_response.dart';
import 'package:rift/data/classes/dm_conversation.dart';
import 'package:rift/data/classes/friend.dart';
import 'package:rift/data/classes/paged.dart';
import 'package:rift/data/enums/friendship_state.dart';
import 'package:rift/data/repositories/central_dm_repository.dart';
import 'package:rift/logic/cubits/central_dm/central_dm_cubit.dart';
import 'package:rift/logic/cubits/dm/dm_cubit.dart';
import 'package:rift/logic/cubits/friend_search/friend_search_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/dms/widgets/central_dm_list_panel.dart';
import 'package:rift/presentation/screens/home/dms/widgets/friend_search/friend_search_scope.dart';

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

class _Central extends Cubit<CentralDmState> implements CentralDmCubit {
  _Central()
    : super(
        CentralDmState(
          status: CentralDmStatus.ready,
          conversations: const [
            // A friend's chat, which the friends search already finds.
            DmConversation(
              peerId: 'id-river',
              peerName: 'river',
              state: FriendshipState.friends,
            ),
            // A chat with somebody who is no longer a friend: only the
            // chats can find it.
            DmConversation(
              peerId: 'id-rook',
              peerName: 'rook',
              state: FriendshipState.none,
            ),
          ],
          myHandle: 'nova_7',
          myId: 'me',
          mySince: DateTime.utc(2026, 10, 3),
          remaining: 186,
          quota: 200,
        ),
      );

  final List<String> opened = [];

  @override
  Future<void> openConversation({
    required String peerId,
    required String peerHandle,
    required String? peerChatKey,
    String? peerSigningKey,
    bool again = false,
  }) async => opened.add(peerHandle);

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Dm extends Cubit<DmState> implements DmCubit {
  _Dm() : super(const DmState());

  @override
  void setAsideConversation() {}

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Central's `search_friends` over a fixed list of friends.
class _Friends extends CentralDmRepository {
  static const handles = ['noor_k', 'rio', 'river'];

  @override
  Future<APIResponse> searchFriends(
    String query, {
    String? after,
    int limit = 30,
  }) async => APIResponse.success(
    Paged<Friend>(
      items: [
        for (final h in handles)
          if (h.contains(query.toLowerCase()))
            Friend(id: 'id-$h', handle: h, state: FriendshipState.friends),
      ],
      hasMore: false,
    ),
  );
}

/// Forty friends, thirty to a page; the second page fails until [fails] is
/// put back.
class _Paging extends CentralDmRepository {
  bool fails = true;

  @override
  Future<APIResponse> searchFriends(
    String query, {
    String? after,
    int limit = 30,
  }) async {
    if (after != null && fails) return APIResponse.error('central is down');
    final all = [for (var i = 10; i < 50; i++) 'pal_$i'];
    final from = after == null ? 0 : all.indexOf(after) + 1;
    final page = all.skip(from).take(limit).toList();
    return APIResponse.success(
      Paged<Friend>(
        items: [
          for (final h in page)
            Friend(id: 'id-$h', handle: h, state: FriendshipState.friends),
        ],
        hasMore: from + page.length < all.length,
      ),
    );
  }
}

/// The Rift DMs column: what it is called, finding a friend to message, and
/// your own account at its foot. It replaced a header that said "Direct
/// messages" over a handle with a pencil, and a column that could add a
/// friend but not find one you already had.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());
  setUp(() => FriendSearchScope.repositoryOverride = _Friends());
  tearDown(() => FriendSearchScope.repositoryOverride = null);

  Future<_Central> pump(WidgetTester tester) async {
    final central = _Central();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<CentralDmCubit>.value(value: central),
          BlocProvider<DmCubit>.value(value: _Dm()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, child: CentralDmListPanel()),
          ),
        ),
      ),
    );
    return central;
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pump(FriendSearchCubit.pause);
    await tester.pump();
  }

  testWidgets('says what the column is for', (tester) async {
    await pump(tester);
    expect(find.text('Rift DMs'), findsOneWidget);
    expect(
      find.text('Private chats with friends, across every server'),
      findsOneWidget,
    );
    expect(find.text('Direct messages'), findsNothing);
    // Your account is on the Friends page, not in the column: its foot is
    // the dock's.
    expect(find.text('@nova_7'), findsNothing);
  });

  testWidgets('Friends is a button like a server\'s Inbox', (tester) async {
    await pump(tester);
    expect(find.text('Friends'), findsOneWidget);
    expect(find.text('Add people and answer requests'), findsOneWidget);
  });

  testWidgets('finding a friend lists them, and a tap opens the chat', (
    tester,
  ) async {
    final central = await pump(tester);
    expect(find.text('Find a friend or chat'), findsOneWidget);

    await type(tester, 'ri');
    expect(find.text('@rio'), findsOneWidget);
    expect(find.text('@river'), findsOneWidget);
    expect(find.text('@noor_k'), findsNothing);
    // The results take the column's place while there is a question.
    expect(find.text('CONVERSATIONS'), findsNothing);

    await tester.tap(find.text('@river'));
    await tester.pump();
    expect(central.opened, ['river']);
  });

  testWidgets('nobody matching says how to add someone new', (tester) async {
    await pump(tester);
    await type(tester, 'zed');
    expect(
      find.text(
        'None of your friends is called that. To add someone new, use '
        'Add friend.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the + beside Conversations puts the caret in the search', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('New message'));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('a page of results that fails offers a retry, not dots', (
    tester,
  ) async {
    final paging = _Paging();
    FriendSearchScope.repositoryOverride = paging;
    await pump(tester);
    await type(tester, 'pal');
    await tester.drag(find.text('@pal_12'), const Offset(0, -3000));
    await tester.pump();
    await tester.pump();

    expect(find.text('Couldn\'t load more. Try again'), findsOneWidget);
    paging.fails = false;
    await tester.tap(find.text('Couldn\'t load more. Try again'));
    await tester.pump();
    await tester.pump();
    await tester.drag(find.text('@pal_30'), const Offset(0, -3000));
    await tester.pump();
    expect(find.text('@pal_49'), findsOneWidget);
    expect(find.text('Couldn\'t load more. Try again'), findsNothing);
  });
  testWidgets('a chat with somebody no longer a friend is found too', (
    tester,
  ) async {
    final central = await pump(tester);
    await type(tester, 'r');

    expect(find.text('CHATS'), findsOneWidget);
    expect(find.text('@rook'), findsOneWidget);
    // A friend's chat is found once, as the friend.
    expect(find.text('@river'), findsOneWidget);

    await tester.tap(find.text('@rook'));
    await tester.pump();
    expect(central.opened, ['rook']);
  });

  testWidgets('no chat heading when no chat matches', (tester) async {
    await pump(tester);
    await type(tester, 'noor');
    expect(find.text('CHATS'), findsNothing);
    expect(find.text('@noor_k'), findsOneWidget);
  });
}
