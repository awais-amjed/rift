import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/services/cs2/dead_signal.dart';
import 'package:rift/presentation/common/context_menu/context_menu_sheet.dart';
import 'package:rift/presentation/common/volume_slider.dart';
import 'package:rift/presentation/screens/home/sidebar/widgets/person_dead_hearing_control.dart';
import 'package:rift/presentation/screens/home/sidebar/widgets/person_dead_hearing_menu.dart';

import 'support/memory_storage.dart';

/// One person's own "When dead in CS2" (#27): a submenu at the foot of their
/// right-click menu, and a row in their profile, once CS2 is set up here,
/// and saved for them alone.
class _StubLiveKitCubit extends Cubit<LiveKitState> implements LiveKitCubit {
  _StubLiveKitCubit(super.state);

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A call in which Ana's Rift tells everyone when she dies in CS2, or not.
LiveKitState _call({bool anaReports = true}) => LiveKitState(
  deadReports: {if (anaReports) 'ana': const DeadReport(reporting: true)},
);

void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  Future<AppCubit> pump(
    WidgetTester tester, {
    bool report = true,
    bool menu = true,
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
              child: menu
                  ? const PersonDeadHearingMenu(userId: 'ana')
                  : const PersonDeadHearingControl(userId: 'ana'),
            ),
          ),
        ),
      ),
    );
    return app;
  }

  testWidgets('opens in a phone-width sheet, where the row it hangs from '
      'is gone by then', (tester) async {
    final app = AppCubit();
    addTearDown(app.close);
    app.setDeadPlayers(const DeadPlayerSettings(report: true));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<LiveKitCubit>(create: (_) => _StubLiveKitCubit(_call())),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [ThemeState()]),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showContextMenuSheet(
                context,
                const PersonDeadHearingMenuItem(userId: 'ana'),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CS2'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Mute'), findsOneWidget);
  });

  testWidgets('hidden until CS2 is set up here', (tester) async {
    await pump(tester, report: false, menu: false);
    expect(find.text('Mute'), findsNothing);
  });

  group('what the menu row says', () {
    const base = DeadPlayerSettings(report: true);
    String of(DeadPlayerSettings s) => PersonDeadHearingMenu.valueOf(s, 'ana');

    test('Default with nothing kept for them', () {
      expect(of(base), 'Default');
    });

    test('their own choice, with the percent for Lower', () {
      expect(
        of(
          base.forPerson(
            'ana',
            const PersonDeadHearing(hearing: DeadHearing.mute),
          ),
        ),
        'Mute',
      );
      expect(
        of(
          base.forPerson(
            'ana',
            const PersonDeadHearing(hearing: DeadHearing.lower, percent: 30),
          ),
        ),
        'Lower 30%',
      );
    });
  });

  testWidgets('the menu row is hidden until CS2 is set up here', (
    tester,
  ) async {
    final app = AppCubit();
    addTearDown(app.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<LiveKitCubit>(create: (_) => _StubLiveKitCubit(_call())),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [ThemeState()]),
          home: const Scaffold(body: PersonDeadHearingMenuItem(userId: 'ana')),
        ),
      ),
    );
    expect(find.text('CS2'), findsNothing);
    app.setDeadPlayers(const DeadPlayerSettings(report: true));
    await tester.pump();
    expect(find.text('CS2'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
  });

  testWidgets('the menu row is hidden for someone whose Rift does not tell '
      'the call when they die', (tester) async {
    final app = AppCubit();
    addTearDown(app.close);
    app.setDeadPlayers(const DeadPlayerSettings(report: true));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<LiveKitCubit>(
            create: (_) => _StubLiveKitCubit(_call(anaReports: false)),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [ThemeState()]),
          home: const Scaffold(body: PersonDeadHearingMenuItem(userId: 'ana')),
        ),
      ),
    );
    expect(find.text('CS2'), findsNothing);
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
    final app = await pump(tester);
    await tester.tap(find.text('Lower'));
    await tester.pump();
    expect(find.byType(VolumeSlider), findsOneWidget);
    expect(app.state.deadPlayers.choiceFor('ana')?.hearing, DeadHearing.lower);
    await tester.tap(find.text('Default'));
    await tester.pump();
    expect(app.state.deadPlayers.choiceFor('ana'), isNull);
    expect(find.byType(VolumeSlider), findsNothing);
  });

  testWidgets('the profile offers the same choices', (tester) async {
    final app = await pump(tester, menu: false);
    await tester.tap(find.text('Lower'));
    await tester.pump();
    expect(find.byType(VolumeSlider), findsOneWidget);
    expect(app.state.deadPlayers.choiceFor('ana')?.hearing, DeadHearing.lower);
  });
}
