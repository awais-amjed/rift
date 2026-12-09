import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/app_switch.dart';
import 'package:rift/presentation/screens/settings/widgets/activity/playing_servers.dart';

import 'support/memory_storage.dart';

class _StubServerCubit extends Cubit<ServerState> implements ServerCubit {
  _StubServerCubit(List<Server> servers) : super(ServerState(servers: servers));

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Server _server(String id, String name) =>
    Server(id: id, name: name, supabaseUrl: 'https://$id.invalid', token: 't');

/// "Show what I'm playing", chosen server by server (#25).
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  group('AppState.showsPlayingOn', () {
    test('off shows it nowhere', () {
      const state = AppState();
      expect(state.showsPlayingOn('a'), isFalse);
    });

    test('on shows it on every server, a new one too', () {
      const state = AppState(showPlaying: true);
      expect(state.showsPlayingOn('a'), isTrue);
      expect(state.showsPlayingOn('new'), isTrue);
    });

    test('a server left out is not shown it', () {
      const state = AppState(showPlaying: true, playingHiddenOn: ['a']);
      expect(state.showsPlayingOn('a'), isFalse);
      expect(state.showsPlayingOn('b'), isTrue);
    });

    test('the servers left out survive a save', () {
      const state = AppState(showPlaying: true, playingHiddenOn: ['a']);
      final back = AppState.fromJson(state.toJson());
      expect(back.playingHiddenOn, ['a']);
      expect(AppState.fromJson(const {}).playingHiddenOn, isEmpty);
    });
  });

  test('AppCubit.setPlayingOn leaves a server out and lets it back', () {
    final app = AppCubit();
    addTearDown(app.close);
    app.setPlayingOn('a', false);
    app.setPlayingOn('a', false);
    expect(app.state.playingHiddenOn, ['a']);
    app.setPlayingOn('a', true);
    expect(app.state.playingHiddenOn, isEmpty);
  });

  testWidgets('each server has its own switch', (tester) async {
    final app = AppCubit()..setShowPlaying(true);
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
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Bravo'), findsOneWidget);
    final bravo = find.descendant(
      of: find.byKey(const ValueKey('playing-on-b')),
      matching: find.byType(AppSwitch),
    );
    await tester.tap(bravo);
    await tester.pump();
    expect(app.state.playingHiddenOn, ['b']);
    expect(app.state.showsPlayingOn('a'), isTrue);
  });
}
