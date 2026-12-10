import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/constants.dart';
import 'package:rift/data/enums/playing_reach.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/settings/widgets/activity/playing_servers/playing_server_chip.dart';
import 'package:rift/presentation/screens/settings/widgets/activity/playing_servers/playing_servers.dart';

import 'support/memory_storage.dart';

class _StubServerCubit extends Cubit<ServerState> implements ServerCubit {
  _StubServerCubit(List<Server> servers) : super(ServerState(servers: servers));

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Server _server(String id, String name) =>
    Server(id: id, name: name, supabaseUrl: 'https://$id.invalid', token: 't');

/// "Show what I'm playing", on all servers, all but some, or only some (#25).
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  group('AppState.showsPlayingOn', () {
    test('off shows it nowhere', () {
      expect(const AppState().showsPlayingOn('a'), isFalse);
    });

    test('on, all servers: every one, a new one too', () {
      const state = AppState(showPlaying: true);
      expect(state.playingReach, PlayingReach.all);
      expect(state.showsPlayingOn('a'), isTrue);
      expect(state.showsPlayingOn('new'), isTrue);
    });

    test('all except: the ones picked are left out, a new one is shown', () {
      const state = AppState(
        showPlaying: true,
        playingReach: PlayingReach.except,
        playingHiddenOn: ['a'],
      );
      expect(state.showsPlayingOn('a'), isFalse);
      expect(state.showsPlayingOn('new'), isTrue);
    });

    test('only these: the ones picked alone, a new one is not', () {
      const state = AppState(
        showPlaying: true,
        playingReach: PlayingReach.only,
        playingOnlyOn: ['a'],
      );
      expect(state.showsPlayingOn('a'), isTrue);
      expect(state.showsPlayingOn('new'), isFalse);
    });

    test('each mode keeps its own picks', () {
      const state = AppState(
        showPlaying: true,
        playingReach: PlayingReach.all,
        playingHiddenOn: ['a'],
        playingOnlyOn: ['b'],
      );
      expect(state.showsPlayingOn('a'), isTrue);
      expect(state.playingPicked, isEmpty);
      expect(state.copyWith(playingReach: PlayingReach.except).playingPicked, [
        'a',
      ]);
      expect(state.copyWith(playingReach: PlayingReach.only).playingPicked, [
        'b',
      ]);
    });

    test('the choice and the picks survive a save', () {
      const state = AppState(
        showPlaying: true,
        playingReach: PlayingReach.only,
        playingHiddenOn: ['a'],
        playingOnlyOn: ['b'],
      );
      final back = AppState.fromJson(state.toJson());
      expect(back.playingReach, PlayingReach.only);
      expect(back.playingHiddenOn, ['a']);
      expect(back.playingOnlyOn, ['b']);
      final none = AppState.fromJson(const {});
      expect(none.playingReach, PlayingReach.all);
      expect(none.playingHiddenOn, isEmpty);
      expect(none.playingOnlyOn, isEmpty);
    });
  });

  test('AppCubit picks and unpicks for the mode chosen', () {
    final app = AppCubit()..setPlayingReach(PlayingReach.only);
    addTearDown(app.close);
    app
      ..pickPlayingServer('a', picked: true)
      ..pickPlayingServer('a', picked: true);
    expect(app.state.playingOnlyOn, ['a']);
    expect(app.state.playingHiddenOn, isEmpty);
    app.pickPlayingServer('a', picked: false);
    expect(app.state.playingOnlyOn, isEmpty);
  });

  test('a server that leaves the list is forgotten from both lists', () {
    // Picked under "only", left, and rejoined later (or another server
    // answering with its id): it must not be reached without a new pick.
    final app = AppCubit()..setPlayingReach(PlayingReach.only);
    addTearDown(app.close);
    app.pickPlayingServer('a', picked: true);
    app.pickPlayingServer('b', picked: true);
    app
      ..setPlayingReach(PlayingReach.except)
      ..pickPlayingServer('a', picked: true);
    app.forgetPlayingServers({'a'});
    expect(app.state.playingOnlyOn, ['b']);
    expect(app.state.playingHiddenOn, isEmpty);
  });

  test('a saved reach this build does not know reaches nobody new', () {
    expect(PlayingReach.fromJson('everywhere'), PlayingReach.only);
    expect(PlayingReach.fromJson(null), PlayingReach.all);
    expect(PlayingReach.fromJson('except'), PlayingReach.except);
  });

  test('each server hears only when its own answer changes', () async {
    final app = AppCubit()
      ..setShowPlaying(true)
      ..setPlayingReach(PlayingReach.only);
    addTearDown(app.close);
    final a = <bool>[];
    final b = <bool>[];
    final subs = [
      app.showsPlayingOnChanges('a').listen(a.add),
      app.showsPlayingOnChanges('b').listen(b.add),
    ];
    app.pickPlayingServer('a', picked: true);
    app.setClipSeconds(45); // any other change
    await Future<void>.delayed(Duration.zero);
    for (final sub in subs) {
      await sub.cancel();
    }
    expect(a, [true]);
    expect(b, isEmpty);
  });

  test(
    'the game is looked for only while it reaches a server, or in a call',
    () {
      final on = AppState(showPlaying: true, playingReach: PlayingReach.only);
      expect(on.showsPlayingOnAny(['a', 'b']), isFalse);
      expect(
        on.copyWith(playingOnlyOn: ['b']).showsPlayingOnAny(['a', 'b']),
        isTrue,
      );
      expect(const AppState(showPlaying: true).showsPlayingOnAny([]), isFalse);
    },
  );

  Future<AppCubit> pump(WidgetTester tester, PlayingReach reach) async {
    final app = AppCubit()
      ..setShowPlaying(true)
      ..setPlayingReach(reach);
    addTearDown(app.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<ServerCubit>.value(
            value: _StubServerCubit([
              _server('a', 'Alpha'),
              _server('b', 'Bravo'),
            ]),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: PlayingServers())),
        ),
      ),
    );
    return app;
  }

  testWidgets('all servers: no picks to make', (tester) async {
    await pump(tester, PlayingReach.all);
    expect(find.text('Add a server'), findsNothing);
    expect(find.byType(PlayingServerChip), findsNothing);
  });

  testWidgets('a server is added from the search and taken off its chip', (
    tester,
  ) async {
    final app = await pump(tester, PlayingReach.except);
    await tester.tap(find.text('Add a server'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bra');
    // The search waits for typing to stop.
    await tester.pump(K.searchDebounce);
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    await tester.tap(find.text('Bravo'));
    await tester.pumpAndSettle();
    expect(app.state.playingHiddenOn, ['b']);
    expect(find.byType(PlayingServerChip), findsOneWidget);
    await tester.tap(find.byTooltip('Remove Bravo'));
    await tester.pump();
    expect(app.state.playingHiddenOn, isEmpty);
  });
}
