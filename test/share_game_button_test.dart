import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/played_game.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/cubits/running_game/running_game_cubit.dart';
import 'package:rift/logic/cubits/screenshare/screenshare_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/controls/screen_share/share_game_button.dart';

import 'support/memory_storage.dart';

/// The call bar's "Share game" chip (#26): there while a game runs and
/// nothing is shared, words where the bar has room for them.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  const game = PlayedGame(
    key: 'steam:730',
    name: 'Counter-Strike 2',
    pids: [40],
  );

  group('offers', () {
    test('with a game, nothing shared and sharing allowed', () {
      expect(
        ShareGameButton.offers(
          game: game,
          share: ScreenshareStatus.idle,
          mayShare: true,
        ),
        isTrue,
      );
      expect(
        ShareGameButton.offers(
          game: game,
          share: ScreenshareStatus.error,
          mayShare: true,
        ),
        isTrue,
      );
    });

    test('not with no game', () {
      expect(
        ShareGameButton.offers(
          game: null,
          share: ScreenshareStatus.idle,
          mayShare: true,
        ),
        isFalse,
      );
    });

    for (final status in [
      ScreenshareStatus.connecting,
      ScreenshareStatus.sharing,
      ScreenshareStatus.stopping,
    ]) {
      test('not while a share is ${status.name}', () {
        expect(
          ShareGameButton.offers(game: game, share: status, mayShare: true),
          isFalse,
        );
      });
    }

    test('not where the channel refuses sharing', () {
      expect(
        ShareGameButton.offers(
          game: game,
          share: ScreenshareStatus.idle,
          mayShare: false,
        ),
        isFalse,
      );
    });
  });

  group('its words', () {
    // The pill is ~450 px at Leave's threshold and the words add ~236: below
    // their own threshold they drop, rather than the whole bar shrinking.
    test('drop before the bar would have to shrink', () {
      expect(ShareGameButton.showsWords(compact: false, width: 600), isFalse);
    });

    test('show where the bar has room for them', () {
      expect(ShareGameButton.showsWords(compact: false, width: 900), isTrue);
    });

    test('never on a phone', () {
      expect(ShareGameButton.showsWords(compact: true, width: 900), isFalse);
    });
  });

  group('the chip', () {
    Future<RunningGameCubit> pump(
      WidgetTester tester, {
      required List<PlayedGame> running,
      required bool showLabel,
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
            BlocProvider<ScreenshareCubit>(create: (_) => _StubShare()),
            BlocProvider<LiveKitCubit>(create: (_) => _StubCall()),
            BlocProvider<ServerCubit>(create: (_) => _StubServers()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(child: ShareGameButton(showLabel: showLabel)),
            ),
          ),
        ),
      );
      await tester.pump();
      return games;
    }

    testWidgets('says "Share <game>" where the bar has room', (tester) async {
      final games = await pump(tester, running: [game], showLabel: true);
      expect(find.text('Share Counter-Strike 2'), findsOneWidget);
      games.release();
    });

    testWidgets('is the icon alone where it has not, the words its tooltip', (
      tester,
    ) async {
      final games = await pump(tester, running: [game], showLabel: false);
      expect(find.text('Share Counter-Strike 2'), findsNothing);
      expect(find.byTooltip('Share Counter-Strike 2'), findsOneWidget);
      games.release();
    });

    testWidgets('draws nothing with no game', (tester) async {
      final games = await pump(tester, running: const [], showLabel: true);
      expect(find.byType(InkWell), findsNothing);
      expect(find.textContaining('Share'), findsNothing);
      games.release();
    });
  });
}

class _StubShare extends Cubit<ScreenshareState> implements ScreenshareCubit {
  _StubShare() : super(const ScreenshareState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCall extends Cubit<LiveKitState> implements LiveKitCubit {
  _StubCall() : super(const LiveKitState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubServers extends Cubit<ServerState> implements ServerCubit {
  _StubServers() : super(const ServerState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
