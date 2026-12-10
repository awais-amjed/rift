import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/played_game.dart';
import 'package:rift/data/classes/screen_share_settings.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/cubits/running_game/running_game_cubit.dart';
import 'package:rift/logic/cubits/screenshare/screenshare_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/profile/user_dock/widgets/dock_game_card.dart';

import 'support/memory_storage.dart';

/// The game card above the call in the sidebar's dock (#26): there while a
/// game runs in a call, offering to share it, and saying so while it is.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  const game = PlayedGame(
    key: 'steam:730',
    name: 'Counter-Strike 2',
    pids: [40],
  );

  DockGameShows shows({
    PlayedGame? running = game,
    bool inCall = true,
    ScreenshareStatus share = ScreenshareStatus.idle,
    bool mayShare = true,
    int? sharedPid,
  }) => DockGameCard.showsFor(
    game: running,
    inCall: inCall,
    share: share,
    mayShare: mayShare,
    sharedPid: sharedPid,
  );

  group('what it shows', () {
    test('the offer, with a game in a call and nothing shared', () {
      expect(shows(), DockGameShows.offer);
      expect(shows(share: ScreenshareStatus.error), DockGameShows.offer);
    });

    test('nothing with no game', () {
      expect(shows(running: null), DockGameShows.nothing);
    });

    test('nothing outside a call', () {
      expect(shows(inCall: false), DockGameShows.nothing);
    });

    test('nothing where the channel refuses sharing', () {
      expect(shows(mayShare: false), DockGameShows.nothing);
    });

    test('"Sharing" while the share is the game\'s window', () {
      expect(
        shows(share: ScreenshareStatus.sharing, sharedPid: 40),
        DockGameShows.sharing,
      );
    });

    test('nothing while something else is shared', () {
      expect(
        shows(share: ScreenshareStatus.sharing, sharedPid: 99),
        DockGameShows.nothing,
      );
      // Where the share does not know its process: a Wayland portal.
      expect(shows(share: ScreenshareStatus.sharing), DockGameShows.nothing);
    });

    // Folding the card away and opening it again moved the channel list
    // above it twice on every start and every stop.
    test('stays while a share starts, unless it is plainly something else', () {
      expect(
        shows(share: ScreenshareStatus.connecting, sharedPid: 40),
        DockGameShows.starting,
      );
      expect(
        shows(share: ScreenshareStatus.connecting),
        DockGameShows.starting,
      );
      expect(
        shows(share: ScreenshareStatus.connecting, sharedPid: 99),
        DockGameShows.nothing,
      );
      expect(
        shows(share: ScreenshareStatus.connecting, mayShare: false),
        DockGameShows.nothing,
      );
    });

    test('stays while the game\'s share stops, and only then', () {
      expect(
        shows(share: ScreenshareStatus.stopping, sharedPid: 40),
        DockGameShows.stopping,
      );
      expect(
        shows(share: ScreenshareStatus.stopping, sharedPid: 99),
        DockGameShows.nothing,
      );
      expect(shows(share: ScreenshareStatus.stopping), DockGameShows.nothing);
    });
  });

  group('the card', () {
    Future<RunningGameCubit> pump(
      WidgetTester tester, {
      required List<PlayedGame> running,
      LiveKitConnectionState call = LiveKitConnectionState.connected,
      ScreenshareState share = const ScreenshareState(),
    }) async {
      final games = RunningGameCubit(
        scan: () async => running,
        icon: (_) async => null,
        forget: () async {},
      );
      games.hold();
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
            BlocProvider<RunningGameCubit>.value(value: games),
            BlocProvider<ScreenshareCubit>(create: (_) => _StubShare(share)),
            BlocProvider<LiveKitCubit>(create: (_) => _StubCall(call)),
            BlocProvider<ServerCubit>(create: (_) => _StubServers()),
          ],
          child: const MaterialApp(
            home: Scaffold(body: Center(child: DockGameCard())),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();
      return games;
    }

    testWidgets('names the game, says it is not shared, offers Share', (
      tester,
    ) async {
      final games = await pump(tester, running: [game]);
      expect(find.text('Counter-Strike 2'), findsOneWidget);
      expect(find.text('Not sharing'), findsOneWidget);
      expect(find.byTooltip('Share Counter-Strike 2'), findsOneWidget);
      games.release();
    });

    testWidgets('says "Sharing" and offers Stop while the game is shared', (
      tester,
    ) async {
      final games = await pump(
        tester,
        running: [game],
        share: const ScreenshareState(
          status: ScreenshareStatus.sharing,
          settings: ScreenShareSettings(selectedVideoSourcePid: 40),
        ),
      );
      expect(find.text('Sharing'), findsOneWidget);
      expect(find.byTooltip('Stop sharing'), findsOneWidget);
      expect(find.byTooltip('Share Counter-Strike 2'), findsNothing);
      games.release();
    });

    testWidgets('draws nothing outside a call', (tester) async {
      final games = await pump(
        tester,
        running: [game],
        call: LiveKitConnectionState.disconnected,
      );
      expect(find.text('Counter-Strike 2'), findsNothing);
      games.release();
    });

    testWidgets('draws nothing with no game', (tester) async {
      final games = await pump(tester, running: const []);
      expect(find.byType(InkWell), findsNothing);
      games.release();
    });
  });
}

class _StubShare extends Cubit<ScreenshareState> implements ScreenshareCubit {
  _StubShare(super.initial);

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCall extends Cubit<LiveKitState> implements LiveKitCubit {
  _StubCall(LiveKitConnectionState connection)
    : super(LiveKitState(connectionState: connection));

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubServers extends Cubit<ServerState> implements ServerCubit {
  _StubServers() : super(const ServerState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
