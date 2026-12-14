import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/friend.dart';
import 'package:rift/data/classes/friend_buckets.dart';
import 'package:rift/data/classes/paged.dart';
import 'package:rift/data/enums/friendship_state.dart';
import 'package:rift/logic/cubits/central_dm/central_dm_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/empty_state.dart';
import 'package:rift/presentation/common/hint_card.dart';
import 'package:rift/presentation/screens/home/dms/widgets/friends/friend_row.dart';
import 'package:rift/presentation/screens/home/dms/widgets/friends/friends_list.dart';
import 'package:rift/presentation/screens/home/dms/widgets/friends/friends_tab_bar.dart';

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

class _StubCentralDmCubit extends Cubit<CentralDmState>
    implements CentralDmCubit {
  _StubCentralDmCubit(FriendBuckets friends)
    : super(CentralDmState(status: CentralDmStatus.ready, friends: friends));

  final List<FriendBucket> askedForMore = [];

  @override
  Future<void> loadMoreFriends(FriendBucket bucket) async =>
      askedForMore.add(bucket);

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A settled empty result for every bucket.
///
/// Every bucket, because [FriendsList] tells a loaded-and-empty tab from an
/// unopened one by whether its page is null — and a tab that said "no friends
/// yet" while its first page was in flight would be telling somebody something
/// untrue about their own account.
FriendBuckets loaded({
  List<Friend> friends = const [],
  List<Friend> incoming = const [],
  List<Friend> outgoing = const [],
  List<Friend> blocked = const [],
}) {
  Paged<Friend> page(List<Friend> items) =>
      Paged<Friend>(items: items, hasMore: false);
  return FriendBuckets(
    friends: page(friends),
    incoming: page(incoming),
    outgoing: page(outgoing),
    blocked: page(blocked),
  );
}

/// What each friends tab shows with nothing in it.
///
/// The empty state used to be a [HintCard] — a bordered grey panel pinned
/// under the tabs, which read as a row that had failed to render rather than
/// as a list with nothing in it. These assert the replacement stays a
/// replacement: the card must not come back, and each tab must say its own
/// thing, because "nothing here" for three different reasons is three
/// different sentences.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  late _StubCentralDmCubit central;

  Future<void> pump(WidgetTester tester, FriendsTab tab, FriendBuckets graph) {
    central = _StubCentralDmCubit(graph);
    return tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<CentralDmCubit>.value(value: central),
        ],
        child: MaterialApp(
          home: Scaffold(body: FriendsList(tab: tab)),
        ),
      ),
    );
  }

  final empty = loaded();

  testWidgets('every tab has its own empty state, and none of them is a card', (
    tester,
  ) async {
    for (final (tab, title) in const [
      (FriendsTab.friends, 'No friends yet'),
      (FriendsTab.pending, 'No requests'),
      (FriendsTab.blocked, 'Nobody blocked'),
    ]) {
      await pump(tester, tab, empty);

      expect(find.byType(EmptyState), findsOneWidget, reason: '$tab');
      expect(find.byType(HintCard), findsNothing, reason: '$tab');
      expect(find.text(title), findsOneWidget);
    }
  });

  testWidgets('a tab with rows in it shows rows and no empty state', (
    tester,
  ) async {
    final graph = loaded(
      friends: const [
        Friend(id: 'u1', handle: 'ana', state: FriendshipState.friends),
      ],
    );

    await pump(tester, FriendsTab.friends, graph);
    expect(find.byType(FriendRow), findsOneWidget);
    expect(find.byType(EmptyState), findsNothing);

    // The other two tabs are still empty, and read the graph independently —
    // a friend is not a pending request.
    await pump(tester, FriendsTab.pending, graph);
    expect(find.text('No requests'), findsOneWidget);
  });

  testWidgets('half a pending tab is not an empty one', (tester) async {
    // Pending is the one tab with two halves. Only one of them being filled
    // still means there is something waiting, so the empty state must not
    // stand in for the missing half.
    final graph = loaded(
      outgoing: const [
        Friend(id: 'u3', handle: 'cy', state: FriendshipState.outgoing),
      ],
    );

    await pump(tester, FriendsTab.pending, graph);
    expect(find.byType(EmptyState), findsNothing);
    expect(find.text('SENT BY YOU'), findsOneWidget);
  });

  testWidgets('a page that fits the screen still asks for the next one', (
    tester,
  ) async {
    // Two to a line, thirty friends fit a tall window with nothing to
    // scroll, and the next page waited on a scroll that never came: the
    // dots spun under the list for good.
    await pump(
      tester,
      FriendsTab.friends,
      FriendBuckets(
        friends: const Paged<Friend>(
          items: [
            Friend(id: 'u1', handle: 'ana', state: FriendshipState.friends),
          ],
          hasMore: true,
        ),
      ),
    );
    await tester.pump();
    expect(central.askedForMore, contains(FriendBucket.friends));
  });
}
