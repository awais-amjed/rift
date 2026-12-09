import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/settings/widgets/activity/activity_content.dart';
import 'package:rift/presentation/screens/settings/widgets/activity/cs2/dead_choice.dart';
import 'package:rift/presentation/screens/settings/widgets/settings_tab.dart';

import 'support/memory_storage.dart';

/// Settings → Activity: what others see of what you do, and CS2's dead
/// players, whose choices about others come only with telling on yourself.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  Future<AppCubit> pump(WidgetTester tester, {bool report = false}) async {
    final app = AppCubit();
    addTearDown(app.close);
    app.setDeadPlayers(DeadPlayerSettings(report: report));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ActivityContent())),
        ),
      ),
    );
    return app;
  }

  test('is a tab of its own, after Clips', () {
    final tabs = SettingsTab.values;
    expect(
      tabs.indexOf(SettingsTab.activity),
      tabs.indexOf(SettingsTab.clips) + 1,
    );
    expect(SettingsTab.activity.label, 'Activity');
  });

  testWidgets('a share always says what it shows: no switch for it', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Show what I share'), findsNothing);
  });

  testWidgets('choices about dead players wait until you tell on yourself', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text("Tell the call when I'm dead"), findsOneWidget);
    expect(find.byType(DeadChoice), findsNothing);
    expect(
      find.text('Turn this on to mute or lower players when they die.'),
      findsOneWidget,
    );
  });

  testWidgets('telling on yourself offers both choices', (tester) async {
    await pump(tester, report: true);
    expect(find.byType(DeadChoice), findsNWidgets(2));
    expect(find.text('When a player is dead'), findsOneWidget);
    expect(find.text("When I'm dead"), findsOneWidget);
  });
}
