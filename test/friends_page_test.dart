import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/api_response.dart';
import 'package:rift/data/classes/friend.dart';
import 'package:rift/data/classes/friend_buckets.dart';
import 'package:rift/data/classes/paged.dart';
import 'package:rift/data/enums/friendship_state.dart';
import 'package:rift/data/repositories/central_dm_repository.dart';
import 'package:rift/logic/cubits/central_dm/central_dm_cubit.dart';
import 'package:rift/logic/cubits/dm/dm_cubit.dart';
import 'package:rift/logic/cubits/friend_search/friend_search_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/dms/central_friends_view.dart';
import 'package:rift/presentation/screens/home/dms/widgets/friend_search/friend_search_scope.dart';
import 'package:rift/presentation/screens/home/dms/widgets/friends/add_friend_field.dart';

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

Friend _f(String handle, FriendshipState state) =>
    Friend(id: 'id-$handle', handle: handle, state: state);

final _friends = [
  _f('noor_k', FriendshipState.friends),
  _f('rio', FriendshipState.friends),
  _f('river', FriendshipState.friends),
];

class _Central extends Cubit<CentralDmState> implements CentralDmCubit {
  _Central()
    : super(
        CentralDmState(
          status: CentralDmStatus.ready,
          myHandle: 'nova_7',
          friends: FriendBuckets(
            counts: (friends: 3, incoming: 1, outgoing: 1, blocked: 1),
            friends: Paged(items: _friends, hasMore: false),
            incoming: Paged(
              items: [_f('kai', FriendshipState.incoming)],
              hasMore: false,
            ),
            outgoing: Paged(
              items: [_f('cy', FriendshipState.outgoing)],
              hasMore: false,
            ),
            blocked: Paged(
              items: [_f('spam', FriendshipState.blocked)],
              hasMore: false,
            ),
          ),
        ),
      );

  final List<String> opened = [];
  final List<String> accepted = [];

  @override
  Future<void> openBuckets(List<FriendBucket> buckets) async {}

  @override
  Future<bool> acceptRequest(String peerId) async {
    accepted.add(peerId);
    return true;
  }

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

class _Search extends CentralDmRepository {
  @override
  Future<APIResponse> searchFriends(
    String query, {
    String? after,
    int limit = 30,
  }) async => APIResponse.success(
    Paged<Friend>(
      items: [
        for (final f in _friends)
          if (f.handle.contains(query)) f,
      ],
      hasMore: false,
    ),
  );
}

/// The friends page as design A has it: the tabs beside the title, Add
/// friend as a button that opens its box, a search over your friends, and
/// each tab's rows saying what can be done with them in words.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());
  setUp(() => FriendSearchScope.repositoryOverride = _Search());
  tearDown(() => FriendSearchScope.repositoryOverride = null);

  Future<_Central> pump(
    WidgetTester tester, {
    double width = 900,
    Widget? leading,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final central = _Central();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<CentralDmCubit>.value(value: central),
          BlocProvider<DmCubit>.value(value: _Dm()),
        ],
        child: MaterialApp(
          home: Scaffold(body: CentralFriendsView(leading: leading)),
        ),
      ),
    );
    return central;
  }

  testWidgets('the tabs are All, Requests and Blocked, with their counts', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('All  3'), findsOneWidget);
    expect(find.text('Requests  1'), findsOneWidget);
    expect(find.text('Blocked  1'), findsOneWidget);
  });

  testWidgets('Add friend opens the box to type a handle, and closes it', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byType(AddFriendField), findsNothing);

    await tester.tap(find.text('Add friend'));
    await tester.pump();
    expect(find.text('Add a friend'), findsOneWidget);
    expect(find.byType(AddFriendField), findsOneWidget);
    expect(
      find.text(
        'Type their handle exactly. Rift never lists or suggests people, and '
        'nobody can message you until you accept.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Add friend'));
    await tester.pump();
    expect(find.byType(AddFriendField), findsNothing);
  });

  testWidgets('searching your friends narrows the list, and a row opens', (
    tester,
  ) async {
    final central = await pump(tester);
    expect(find.text('Search your 3 friends'), findsOneWidget);
    expect(find.text('@noor_k'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'ri');
    await tester.pump(FriendSearchCubit.pause);
    await tester.pump();
    expect(find.text('@noor_k'), findsNothing);
    expect(find.text('@rio'), findsOneWidget);
    expect(find.text('@river'), findsOneWidget);

    await tester.tap(find.text('@river'));
    await tester.pump();
    expect(central.opened, ['river']);
  });

  testWidgets('a friend\'s row has Remove friend and Block as buttons, and '
      'no Message button or more menu', (tester) async {
    await pump(tester);
    expect(find.byTooltip('Remove friend'), findsNWidgets(3));
    expect(find.byTooltip('Block'), findsNWidgets(3));
    expect(find.text('Message'), findsNothing);
    expect(find.byTooltip('More'), findsNothing);
  });

  testWidgets('friends are one to a line however wide the page', (
    tester,
  ) async {
    await pump(tester, width: 1400);
    final first = tester.getTopLeft(find.text('@noor_k'));
    final second = tester.getTopLeft(find.text('@rio'));
    expect(second.dx, first.dx);
    expect(second.dy, greaterThan(first.dy));
  });

  testWidgets('requests are split into waiting for you and sent by you', (
    tester,
  ) async {
    final central = await pump(tester);
    await tester.tap(find.text('Requests  1'));
    await tester.pump();

    expect(find.text('WAITING FOR YOU · 1'), findsOneWidget);
    expect(find.text('SENT BY YOU · 1'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(find.text('Cancel request'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    expect(central.accepted, ['id-kai']);
  });

  testWidgets('the blocked tab says what blocking does', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Blocked  1'));
    await tester.pump();
    expect(
      find.text(
        'People you block can\'t send you requests or messages. They aren\'t '
        'told.',
      ),
      findsOneWidget,
    );
    expect(find.text('Unblock'), findsOneWidget);
  });

  testWidgets('your account sits at the top of the page, over Friends', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('@nova_7'), findsOneWidget);
    expect(find.text('Copy handle'), findsOneWidget);
    expect(find.text('Share my handle'), findsNothing);
    expect(find.text('Change handle'), findsOneWidget);
    final account = tester.getTopLeft(find.text('@nova_7'));
    final title = tester.getTopLeft(find.text('Friends'));
    expect(account.dy, lessThan(title.dy));
  });

  testWidgets('a page with a back arrow, a phone\'s, leaves your account to '
      'Home', (tester) async {
    // Here it split the tabs from their list and repeated the sheet that
    // Home's account button opens.
    await pump(tester, width: 380, leading: const Icon(Icons.arrow_back));
    expect(find.text('@nova_7'), findsNothing);
    expect(find.text('Change handle'), findsNothing);
  });

  testWidgets('a narrow page puts the tabs under the title', (tester) async {
    await pump(tester, width: 380);
    expect(tester.takeException(), isNull);
    final title = tester.getBottomLeft(find.text('Friends'));
    final tabs = tester.getTopLeft(find.text('All  3'));
    expect(tabs.dy, greaterThanOrEqualTo(title.dy));
  });

  testWidgets('a phone\'s back arrow sits on the title line', (tester) async {
    await pump(tester, width: 380, leading: const Icon(Icons.arrow_back));
    final back = tester.getCenter(find.byIcon(Icons.arrow_back));
    final title = tester.getCenter(find.text('Friends'));
    final add = tester.getCenter(find.text('Add friend'));
    expect((back.dy - title.dy).abs(), lessThan(4));
    expect((add.dy - title.dy).abs(), lessThan(4));
  });
  testWidgets('a search is still in its box after a visit to another tab', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'ri');
    await tester.pump(FriendSearchCubit.pause);
    await tester.pump();

    await tester.tap(find.text('Requests  1'));
    await tester.pump();
    await tester.tap(find.text('All  3'));
    await tester.pump();

    // The list is still narrowed, so the box has to say by what, and offer
    // the cross that undoes it.
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller!.text, 'ri');
    expect(find.text('@noor_k'), findsNothing);
    expect(find.text('@river'), findsOneWidget);
  });

  testWidgets('the search box stays while it holds a search that left '
      'nobody', (tester) async {
    final central = await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'ri');
    await tester.pump(FriendSearchCubit.pause);
    await tester.pump();

    // Your last friends removed while the search is up.
    central.emit(
      central.state.copyWith(
        friends: const FriendBuckets(
          counts: (friends: 0, incoming: 1, outgoing: 1, blocked: 1),
        ),
      ),
    );
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller!.text, 'ri');
  });
  testWidgets('on a phone a request\'s buttons go under the handle', (
    tester,
  ) async {
    // Beside the handle, Accept and Decline left it a few letters at 360
    // wide, and the handle is all there is to decide by.
    await pump(tester, width: 360, leading: const Icon(Icons.arrow_back));
    await tester.tap(find.text('Requests  1'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final handle = tester.getRect(find.text('@kai'));
    final accept = tester.getRect(find.text('Accept'));
    expect(accept.top, greaterThan(handle.bottom));
    expect(tester.getTopLeft(find.text('Decline')).dy, accept.top);
  });

  testWidgets('a wide page keeps a request\'s buttons beside the handle', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Requests  1'));
    await tester.pump();
    final handle = tester.getCenter(find.text('@kai'));
    final accept = tester.getCenter(find.text('Accept'));
    expect(accept.dx, greaterThan(handle.dx));
    expect(accept.dy, lessThan(handle.dy + 20));
  });
}
