import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/api_response.dart';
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

/// The Rift DMs column: what it is called, finding a friend to message, and
/// your own account at its foot. It replaced a header that said "Direct
/// messages" over a handle with a pencil, and a column that could add a
/// friend but not find one you already had.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());
  setUp(() => FriendSearchScope.repositoryOverride = _Friends());
  tearDown(() => FriendSearchScope.repositoryOverride = null);

  late List<String> copied;

  Future<_Central> pump(WidgetTester tester) async {
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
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

  testWidgets('your account sits at the foot, and copies your handle', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('@nova_7'), findsOneWidget);
    expect(find.text('Your Rift account'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy your handle'));
    await tester.pump();
    expect(copied, ['nova_7']);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('pressing your account opens what you can do with it', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Your Rift account'));
    await tester.pumpAndSettle();

    expect(find.text('Share my handle'), findsOneWidget);
    expect(find.text('Change handle'), findsOneWidget);
    expect(find.text('Rift account since Oct 2026'), findsOneWidget);
    expect(find.text('186 of 200'), findsOneWidget);
    expect(find.text('Account & backup settings'), findsOneWidget);

    await tester.tap(find.text('Share my handle'));
    await tester.pump();
    expect(copied, ['Add me on Rift: @nova_7']);
    await tester.pump(const Duration(seconds: 3));
  });
}
