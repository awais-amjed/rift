import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/volume_slider.dart';
import 'package:rift/presentation/screens/home/sidebar/widgets/person_dead_hearing_control.dart';

import 'support/memory_storage.dart';

/// One person's own "When dead in CS2" (#27): in their right-click menu and
/// profile, once CS2 is set up here, and saved for them alone.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  Future<AppCubit> pump(
    WidgetTester tester, {
    bool report = true,
    bool compact = true,
  }) async {
    final app = AppCubit();
    addTearDown(app.close);
    app.setDeadPlayers(DeadPlayerSettings(report: report));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [ThemeState()]),
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: PersonDeadHearingControl(userId: 'ana', compact: compact),
            ),
          ),
        ),
      ),
    );
    return app;
  }

  testWidgets('hidden until CS2 is set up here', (tester) async {
    await pump(tester, report: false);
    expect(find.text('Mute'), findsNothing);
  });

  testWidgets('starts on Default, which keeps nothing for them', (
    tester,
  ) async {
    final app = await pump(tester);
    expect(find.text('Default'), findsOneWidget);
    expect(app.state.deadPlayers.choiceFor('ana'), isNull);
    expect(find.byType(VolumeSlider), findsNothing);
  });

  testWidgets('Mute is saved for them alone', (tester) async {
    final app = await pump(tester);
    await tester.tap(find.text('Mute'));
    await tester.pump();
    expect(
      app.state.deadPlayers.choiceFor('ana'),
      const PersonDeadHearing(hearing: DeadHearing.mute),
    );
    expect(app.state.deadPlayers.choiceFor('ben'), isNull);
    expect(app.state.deadPlayers.hearing, DeadHearing.normal);
  });

  testWidgets('Lower shows how far, and Default forgets it', (tester) async {
    final app = await pump(tester, compact: false);
    await tester.tap(find.text('Lower'));
    await tester.pump();
    expect(find.byType(VolumeSlider), findsOneWidget);
    expect(app.state.deadPlayers.choiceFor('ana')?.hearing, DeadHearing.lower);
    await tester.tap(find.text('Default'));
    await tester.pump();
    expect(app.state.deadPlayers.choiceFor('ana'), isNull);
    expect(find.byType(VolumeSlider), findsNothing);
  });
}
