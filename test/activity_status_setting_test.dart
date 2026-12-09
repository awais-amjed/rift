import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/games/game_watch_listener.dart';
import 'package:rift/presentation/common/app_switch.dart';
import 'package:rift/presentation/screens/settings/widgets/activity/activity_content.dart';
import 'package:rift/presentation/screens/settings/widgets/setting_toggle_row.dart';

import 'support/memory_storage.dart';

class _StubServerCubit extends Cubit<ServerState> implements ServerCubit {
  _StubServerCubit() : super(const ServerState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The setting that shows what you are playing (#25): off until turned on,
/// kept, and what it makes Rift look for.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  group('saved', () {
    test('off by default, and for app state saved before it', () {
      expect(const AppState().showPlaying, isFalse);
      expect(AppState.fromJson(const {}).showPlaying, isFalse);
    });

    test('kept once on', () {
      final saved = const AppState().copyWith(showPlaying: true).toJson();
      expect(AppState.fromJson(saved).showPlaying, isTrue);
    });
  });

  group('what Rift looks for', () {
    test('games while in a call, or while the setting is on', () {
      expect(
        GameWatchListener.wants(inCall: false, showPlaying: false),
        isFalse,
      );
      expect(GameWatchListener.wants(inCall: true, showPlaying: false), isTrue);
      expect(GameWatchListener.wants(inCall: false, showPlaying: true), isTrue);
    });
  });

  testWidgets('Settings → Activity offers it, saying who sees it', (
    tester,
  ) async {
    final app = AppCubit();
    addTearDown(app.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<ServerCubit>.value(value: _StubServerCubit()),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ActivityContent())),
        ),
      ),
    );
    final title = find.text("Show what I'm playing");
    expect(title, findsOneWidget);
    expect(
      find.text("People in your servers see the game you're playing."),
      findsOneWidget,
    );
    final toggle = find.descendant(
      of: find.ancestor(of: title, matching: find.byType(SettingToggleRow)),
      matching: find.byType(AppSwitch),
    );
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pump();
    expect(app.state.showPlaying, isTrue);
  });
}
