import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/channel.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/classes/server_user.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/data/enums/channel_type.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/channel_chat/channel_chat_cubit.dart';
import 'package:rift/logic/cubits/notifications/server_notifications_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/server_scope.dart';
import 'package:rift/presentation/screens/home/chat/widgets/chat_header.dart';
import 'package:rift/presentation/screens/home/dms/widgets/dm_chat_header.dart';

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

class _Servers extends Cubit<ServerState> implements ServerCubit {
  _Servers()
    : super(
        ServerState(
          selectedServerId: 's1',
          servers: [
            Server(
              id: 's1',
              name: 'Rift Test',
              supabaseUrl: 'http://localhost',
              token: 't',
              channels: [
                Channel(
                  id: 'c1',
                  name: 'general',
                  channelType: ChannelType.text,
                ),
              ],
              user: ServerUser(
                id: 'u1',
                username: 'me',
                displayName: 'Me',
                permissions: UserPermissions(),
              ),
            ),
          ],
        ),
      );

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Chat extends Cubit<ChannelChatState> implements ChannelChatCubit {
  _Chat() : super(const ChannelChatState(channelId: 'c1'));

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notifications extends Cubit<NotificationsState>
    implements ServerNotificationsCubit {
  _Notifications() : super(const NotificationsState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A phone's bar is a thumb's width per control, and the channel's name has
/// to share it: with search, pins, members and the menu each in a 44 box and
/// 10 between them, the server's name under the channel's was cut to "Rift
/// Te…" on a 384-wide phone (Dec 12 2026).
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  Future<void> pump(
    WidgetTester tester, {
    required double width,
    required void Function() onPins,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<ServerCubit>(create: (_) => _Servers()),
          BlocProvider<ServerNotificationsCubit>(
            create: (_) => _Notifications(),
          ),
          BlocProvider<ChannelChatCubit>(create: (_) => _Chat()),
          BlocProvider(
            create: (_) => ServerMembersCubit(
              session: SessionRepository(),
              serverId: 's1',
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ServerScope(
              server: SessionRepository().on('s1'),
              child: Align(
                alignment: Alignment.topCenter,
                child: ChatHeader(
                  onSearch: (_) {},
                  onShowPins: (_) => onPins(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('on a phone the pins are in the menu, not the bar', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, width: 390, onPins: () => opened++);

    expect(find.byIcon(Icons.push_pin_outlined), findsNothing);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pinned messages'));
    await tester.pumpAndSettle();

    expect(opened, 1);
    // The sheet shuts on the way, or the pinned page opens under it.
    expect(find.text('Pinned messages'), findsNothing);
  });

  testWidgets('on a phone the bar\'s buttons sit side by side', (tester) async {
    await pump(tester, width: 390, onPins: () {});

    final search = tester.getRect(
      find.ancestor(
        of: find.byIcon(Icons.search_rounded),
        matching: find.byType(InkWell),
      ),
    );
    final menu = tester.getRect(
      find.ancestor(
        of: find.byIcon(Icons.more_vert_rounded),
        matching: find.byType(InkWell),
      ),
    );
    // Each is a whole thumb's target already; a gap between them is only
    // width the name could have had.
    expect(menu.left - search.right, 0);
  });

  testWidgets('a desktop keeps its pin button', (tester) async {
    await pump(tester, width: 1200, onPins: () {});

    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
  });

  testWidgets('a conversation\'s bar packs its buttons the same way', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      BlocProvider<ThemeCubit>(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: DmChatHeader(
                title: 'Cara',
                tierLabel: 'Central',
                tierIcon: Icons.public,
                onClose: () {},
                onCall: () {},
                onSearch: (_) {},
                onShowPins: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Rect box(IconData icon) => tester.getRect(
      find.ancestor(of: find.byIcon(icon), matching: find.byType(InkWell)),
    );
    expect(box(Icons.search_rounded).left - box(Icons.call_outlined).right, 0);
    expect(
      box(Icons.push_pin_outlined).left - box(Icons.search_rounded).right,
      0,
    );
  });
}
