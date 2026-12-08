import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/played_game.dart';
import 'package:rift/data/classes/screen_share_settings.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/running_game/running_game_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/app_button.dart';
import 'package:rift/presentation/common/selectable_surface.dart';
import 'package:rift/presentation/common/show_custom_dialog.dart';
import 'package:rift/presentation/screens/home/screenshare/screen_share_settings_dialog.dart';
import 'package:rift/presentation/screens/home/screenshare/widgets/settings_chip.dart';
import 'package:rift/presentation/screens/home/screenshare/widgets/share_choice_button.dart';
import 'package:rift/presentation/screens/home/screenshare/widgets/share_choice_grid.dart';
import 'package:rift/presentation/screens/home/screenshare/widgets/share_quality_row.dart';
import 'package:rift/src/rust/api/screenshare/types.dart';

import 'support/memory_storage.dart';

/// The desktop share dialog's flow: a card is the action, the list has a page
/// of its own, and a PC with one screen is not asked which.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  const screenOne = CaptureSource(
    index: 0,
    title: 'Screen 1',
    appId: '',
    minimised: false,
    shared: false,
  );
  const screenTwo = CaptureSource(
    index: 1,
    title: 'Screen 2',
    appId: '',
    minimised: false,
    shared: false,
  );
  const window = CaptureSource(
    index: 0,
    title: 'Notes',
    appId: '',
    minimised: false,
    shared: false,
  );

  /// Opens the dialog from a button, as the call bar does, and hands back
  /// where its answer lands.
  Future<List<ScreenShareSettings?>> open(
    WidgetTester tester, {
    bool picksSourceInApp = true,
    List<CaptureSource> screens = const [screenOne],
    List<CaptureSource> windows = const [window],
    bool switching = false,
    int maxShareMbps = 0,
    ScreenShareSettings settings = const ScreenShareSettings(),
    Size size = const Size(1180, 780),
    String? font,
    double textScale = 1,
    List<bool>? listings,
    PlayedGame? game,
    RunningGameCubit? games,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final answers = <ScreenShareSettings?>[];
    final app = AppCubit()..setScreenShareSettings(settings);
    addTearDown(app.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<RunningGameCubit>.value(
            value: games ?? RunningGameCubit(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: font),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                answers.add(
                  await showCustomDialog<ScreenShareSettings>(
                    context: context,
                    build: (_) => BlocProvider<AppCubit>.value(
                      value: app,
                      child: ScreenShareSettingsDialog(
                        maxShareMbps: maxShareMbps,
                        picksSourceInApp: picksSourceInApp,
                        switching: switching,
                        game: game,
                        listSources: ({required captureFullScreen}) async {
                          listings?.add(captureFullScreen);
                          return captureFullScreen ? screens : windows;
                        },
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return answers;
  }

  group('a card', () {
    testWidgets('where the desktop asks, closes the dialog at once', (
      tester,
    ) async {
      final answers = await open(tester, picksSourceInApp: false);
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();
      expect(answers.single?.captureFullScreen, isFalse);
      expect(find.text('Share your screen'), findsNothing);
    });

    // A Mac's share is picked in Apple's picker, which shows its own
    // previews and grants the capture: the dialog must not wait on a list,
    // its thumbnails or anything else before closing for it.
    for (final switching in [false, true]) {
      for (final card in ['Entire screen', 'A window']) {
        testWidgets('where the desktop asks, lists nothing: $card'
            '${switching ? ', switching' : ''}', (tester) async {
          final listings = <bool>[];
          final answers = await open(
            tester,
            picksSourceInApp: false,
            switching: switching,
            listings: listings,
          );
          await tester.tap(find.text(card));
          await tester.pumpAndSettle();
          expect(listings, isEmpty);
          final answer = answers.single!;
          expect(answer.captureFullScreen, card == 'Entire screen');
          expect(answer.selectedVideoSourceIndex, isNull);
        });
      }
    }

    testWidgets('Entire screen on one screen starts straight away', (
      tester,
    ) async {
      final answers = await open(tester);
      await tester.tap(find.text('Entire screen'));
      await tester.pumpAndSettle();
      expect(answers.single?.captureFullScreen, isTrue);
      expect(answers.single?.selectedVideoSourceTitle, 'Screen 1');
    });

    testWidgets('Entire screen on two screens asks which', (tester) async {
      final answers = await open(tester, screens: [screenOne, screenTwo]);
      await tester.tap(find.text('Entire screen'));
      await tester.pumpAndSettle();
      expect(answers, isEmpty);
      expect(find.text('Choose a screen'), findsOneWidget);

      await tester.tap(find.text('Screen 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start sharing'));
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceTitle, 'Screen 2');
    });

    testWidgets('A window lists them, the last one still picked', (
      tester,
    ) async {
      final answers = await open(
        tester,
        settings: const ScreenShareSettings(
          captureFullScreen: false,
          selectedVideoSourceTitle: 'Notes',
        ),
      );
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a window'), findsOneWidget);
      await tester.tap(find.text('Start sharing'));
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceTitle, 'Notes');
    });

    testWidgets('with nothing found says so, and cannot start', (tester) async {
      await open(tester, screens: const []);
      await tester.tap(find.text('Entire screen'));
      await tester.pumpAndSettle();
      expect(find.text('No screens found.'), findsOneWidget);
    });
  });

  group('going back', () {
    testWidgets('Escape leaves the list for the first page, then the dialog', (
      tester,
    ) async {
      final answers = await open(tester);
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Share your screen'), findsOneWidget);
      expect(answers, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Share your screen'), findsNothing);
      expect(answers.single, isNull);
    });

    testWidgets('Advanced comes back with what was changed there', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('120 fps'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Custom'), findsOneWidget);
      expect(find.text('1080p 120'), findsOneWidget);
    });
  });

  group('the quality row', () {
    test('offers 720p 60 and no 1080p 30', () {
      expect(ShareQualityRow.presets.map((p) => '${p.height} ${p.fps}'), [
        '720 30',
        '720 60',
        '1080 60',
        '1440 60',
        '2160 60',
      ]);
    });

    test('a pair nobody can press is Custom', () {
      bool preset(int height, int fps) => ShareQualityRow.isPreset(
        ScreenShareSettings(resolution: height, fps: fps),
      );
      expect(preset(1080, 60), isTrue);
      expect(preset(1080, 30), isFalse);
      expect(preset(1080, 120), isFalse);
      // 4K goes out at 60 whatever is kept for smaller pictures.
      expect(preset(2160, 120), isTrue);
    });

    testWidgets('a preset takes the Custom chip away', (tester) async {
      await open(
        tester,
        settings: const ScreenShareSettings(resolution: 1080, fps: 15),
      );
      expect(find.text('1080p 15'), findsOneWidget);
      await tester.tap(find.text('2K'));
      await tester.pumpAndSettle();
      expect(find.text('Custom'), findsNothing);
    });
  });

  group('Advanced', () {
    Future<void> openAdvanced(
      WidgetTester tester, {
      int maxShareMbps = 0,
      ScreenShareSettings settings = const ScreenShareSettings(),
    }) async {
      await open(tester, maxShareMbps: maxShareMbps, settings: settings);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
    }

    SelectableSurface surfaceOf(WidgetTester tester, String label) =>
        tester.widget<SelectableSurface>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(SelectableSurface),
          ),
        );

    bool isGreyed(WidgetTester tester, String label) =>
        surfaceOf(tester, label).onTap == null;

    bool isSelected(WidgetTester tester, String label) =>
        surfaceOf(tester, label).selected;

    testWidgets('the bitrate box is as tall as the chips beside it', (
      tester,
    ) async {
      await openAdvanced(tester);
      final chip = find.ancestor(
        of: find.text('2 Mbps'),
        matching: find.byType(SettingsChip),
      );
      final box = find
          .ancestor(
            of: find.byType(TextField),
            matching: find.byType(Container),
          )
          .last;
      expect(tester.getSize(box).height, tester.getSize(chip).height);
    });

    testWidgets('greys 120 fps at 4K and falls to 60, keeping 120 for later', (
      tester,
    ) async {
      await openAdvanced(
        tester,
        settings: const ScreenShareSettings(resolution: 1080, fps: 120),
      );
      expect(isSelected(tester, '120 fps'), isTrue);

      await tester.tap(find.text('4K'));
      await tester.pumpAndSettle();
      expect(isGreyed(tester, '120 fps'), isTrue);
      expect(isSelected(tester, '60 fps'), isTrue);

      await tester.tap(find.text('1080p'));
      await tester.pumpAndSettle();
      expect(isSelected(tester, '120 fps'), isTrue);
    });

    testWidgets('a number on the way to another does not take the box away', (
      tester,
    ) async {
      await openAdvanced(tester);
      final box = find.byType(TextField);
      await tester.enterText(box, '1');
      await tester.pump();
      await tester.enterText(box, '10');
      await tester.pump();
      expect(isSelected(tester, '10 Mbps'), isFalse);
      expect(find.text('10'), findsOneWidget);

      await tester.enterText(box, '100');
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.textContaining('100 Mbps'), findsOneWidget);
    });

    testWidgets('a button empties the box', (tester) async {
      await openAdvanced(tester);
      final box = find.byType(TextField);
      await tester.enterText(box, '12');
      await tester.pump();
      await tester.tap(find.text('20 Mbps'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(box).controller!.text, isEmpty);
      expect(isSelected(tester, '20 Mbps'), isTrue);
    });

    testWidgets('emptying the box goes back to Auto', (tester) async {
      await openAdvanced(tester);
      final box = find.byType(TextField);
      await tester.enterText(box, '12');
      await tester.pump();
      await tester.enterText(box, '');
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.textContaining('· 12 Mbps'), findsNothing);
    });

    testWidgets('the box takes digits, up to 100', (tester) async {
      await openAdvanced(tester);
      final box = find.byType(TextField);
      await tester.enterText(box, '4x5');
      await tester.pump();
      expect(tester.widget<TextField>(box).controller!.text, '45');
      await tester.enterText(box, '900');
      await tester.pump();
      expect(tester.widget<TextField>(box).controller!.text, '100');
    });

    testWidgets('a choice from the old ladder shows in the box', (
      tester,
    ) async {
      await openAdvanced(
        tester,
        settings: const ScreenShareSettings(bitrate: 25, bitrateChosen: true),
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '25',
      );
    });

    testWidgets('over the server limit is greyed, held, and said', (
      tester,
    ) async {
      await openAdvanced(
        tester,
        maxShareMbps: 8,
        settings: const ScreenShareSettings(bitrate: 15, bitrateChosen: true),
      );
      expect(isGreyed(tester, '10 Mbps'), isTrue);
      expect(isGreyed(tester, '8 Mbps'), isFalse);
      // The stored 15 goes out at 8, so 8 is what shows.
      expect(isSelected(tester, '8 Mbps'), isTrue);
      expect(find.textContaining('limits screen shares to 8 Mbps'), findsOne);
    });
  });

  group('wraps', () {
    int across({required int units, required int columns, double room = 392}) {
      return ShareChoiceGrid.acrossFor(
        units: units,
        columns: columns,
        room: room,
        minWidth: 84,
      );
    }

    test('keeps one row while everything fits', () {
      expect(across(units: 5, columns: 5, room: 592), 5);
      expect(across(units: 6, columns: 6, room: 592), 6);
    });

    test('evens out the rows when it does not', () {
      expect(across(units: 5, columns: 5), 3);
      expect(across(units: 6, columns: 6), 3);
    });

    group('in Rift\'s own font', () {
      setUpAll(() async {
        final loader = FontLoader('Geist');
        for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
          final bytes = File(
            'assets/fonts/Geist-$weight.ttf',
          ).readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
      });

      void expectNoWordCut(WidgetTester tester, double width) {
        final words = find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is ShareChoiceButton || w is SettingsChip,
          ),
          matching: find.byType(RichText),
        );
        expect(words, findsWidgets);
        for (final element in words.evaluate()) {
          final paragraph = element.renderObject! as RenderParagraph;
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason:
                '"${paragraph.text.toPlainText()}" cut off in a '
                '${width.toInt()} px wide window',
          );
        }
      }

      for (final textScale in const [1.0, 15 / 14]) {
        testWidgets('no choice loses a word at text scale '
            '${textScale.toStringAsFixed(2)}', (tester) async {
          for (var width = 340.0; width <= 700; width += 10) {
            await open(
              tester,
              size: Size(width, 2000),
              font: 'Geist',
              textScale: textScale,
              settings: const ScreenShareSettings(resolution: 1080, fps: 120),
            );
            expectNoWordCut(tester, width);
            await tester.ensureVisible(find.text('Advanced'));
            await tester.tap(find.text('Advanced'));
            await tester.pumpAndSettle();
            expectNoWordCut(tester, width);
            await tester.pumpWidget(const SizedBox());
          }
        });
      }
    });
  });

  group('fits', () {
    for (final size in const [
      Size(400, 520),
      Size(800, 600),
      Size(1180, 780),
      Size(3000, 1800),
    ]) {
      testWidgets(
        'every page in a ${size.width.toInt()}x${size.height.toInt()} '
        'window',
        (tester) async {
          await open(
            tester,
            size: size,
            settings: const ScreenShareSettings(resolution: 1080, fps: 120),
          );
          expect(tester.takeException(), isNull);

          await tester.ensureVisible(find.text('Advanced'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Advanced'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();

          await tester.ensureVisible(find.text('A window'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('A window'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Choose a window'), findsOneWidget);
        },
      );
    }
  });

  group('switching a running share', () {
    const shared = CaptureSource(
      index: 0,
      title: 'Game',
      appId: '',
      minimised: false,
      shared: true,
    );
    const browser = CaptureSource(
      index: 1,
      title: 'Browser',
      appId: '',
      minimised: false,
      shared: false,
    );
    const sharingGame = ScreenShareSettings(
      captureFullScreen: false,
      selectedVideoSourceIndex: 0,
      selectedVideoSourceTitle: 'Game',
    );

    AppButton switchButton(WidgetTester tester) =>
        tester.widget<AppButton>(find.widgetWithText(AppButton, 'Switch'));

    testWidgets('asks only what to switch to', (tester) async {
      await open(tester, switching: true);
      expect(find.text('Switch to'), findsOneWidget);
      expect(find.text('Share your screen'), findsNothing);
      expect(find.byType(ShareQualityRow), findsNothing);
      expect(find.text('Advanced'), findsNothing);
    });

    testWidgets('the list says Switch, not Start sharing', (tester) async {
      await open(tester, switching: true);
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();
      expect(find.text('Start sharing'), findsNothing);
      expect(find.widgetWithText(AppButton, 'Switch'), findsOneWidget);
    });

    testWidgets('marks what is shared now, and will not switch to it', (
      tester,
    ) async {
      await open(
        tester,
        switching: true,
        windows: [shared, browser],
        settings: sharingGame,
      );
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();
      expect(find.text('Sharing now'), findsOneWidget);
      expect(switchButton(tester).onPressed, isNull);

      await tester.tap(find.text('Browser'));
      await tester.pumpAndSettle();
      expect(switchButton(tester).onPressed, isNotNull);
    });

    testWidgets('answers with the source picked', (tester) async {
      final answers = await open(
        tester,
        switching: true,
        windows: [shared, browser],
        settings: sharingGame,
      );
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Browser'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch'));
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceTitle, 'Browser');
    });

    testWidgets('lists even one screen, so the one shared says so', (
      tester,
    ) async {
      const sharedScreen = CaptureSource(
        index: 0,
        title: 'Screen 1',
        appId: '',
        minimised: false,
        shared: true,
      );
      final answers = await open(
        tester,
        switching: true,
        screens: [sharedScreen],
      );
      await tester.tap(find.text('Entire screen'));
      await tester.pumpAndSettle();
      expect(answers, isEmpty);
      expect(find.text('Sharing now'), findsOneWidget);
      expect(switchButton(tester).onPressed, isNull);
    });

    testWidgets('a new share marks nothing', (tester) async {
      await open(tester, windows: [shared, browser], settings: sharingGame);
      await tester.tap(find.text('A window'));
      await tester.pumpAndSettle();
      expect(find.text('Sharing now'), findsNothing);
    });
  });

  group('a game (#26)', () {
    const game = PlayedGame(
      key: 'steam:730',
      name: 'Counter-Strike 2',
      pids: [40],
    );
    const gameWindow = CaptureSource(
      index: 4,
      title: 'Counter-Strike 2',
      audioSourcePid: 40,
      appId: '',
      minimised: false,
      shared: false,
    );

    /// The game cubit as a call holds it, finding [running]; released by
    /// the test once it is done, or its timer outlives it.
    Future<RunningGameCubit> playing(
      WidgetTester tester,
      List<PlayedGame> running,
    ) async {
      final games = RunningGameCubit(
        scan: () async => running,
        icon: (_) async => null,
        forget: () async {},
      );
      games.hold();
      await tester.pump();
      return games;
    }

    Finder shareButton() => find.widgetWithText(AppButton, 'Share');

    testWidgets('shows the game, not the two cards', (tester) async {
      final games = await playing(tester, [game]);
      await open(tester, game: game, games: games, windows: [gameWindow]);
      expect(find.text('Share Counter-Strike 2'), findsOneWidget);
      expect(find.text('Counter-Strike 2'), findsOneWidget);
      expect(find.text('Entire screen'), findsNothing);
      expect(find.text('A window'), findsNothing);
      games.release();
      await tester.pumpAndSettle();
    });

    testWidgets('Share answers with the game\'s window and the saved quality', (
      tester,
    ) async {
      final games = await playing(tester, [game]);
      final answers = await open(
        tester,
        game: game,
        games: games,
        settings: const ScreenShareSettings(resolution: 1440, fps: 120),
        windows: [window, gameWindow],
      );
      await tester.tap(shareButton());
      await tester.pumpAndSettle();
      final answer = answers.single!;
      expect(answer.captureFullScreen, isFalse);
      expect(answer.selectedVideoSourcePid, 40);
      expect(answer.selectedVideoSourceIndex, 4);
      expect(answer.resolution, 1440);
      expect(answer.fps, 120);
      games.release();
    });

    testWidgets('with no window yet says so and Share is off, then turns on '
        'when it opens', (tester) async {
      final games = await playing(tester, [game]);
      final windows = <CaptureSource>[window];
      final answers = await open(
        tester,
        game: game,
        games: games,
        windows: windows,
      );
      expect(find.text('Its window isn\'t open yet'), findsOneWidget);
      expect(tester.widget<AppButton>(shareButton()).onPressed, isNull);

      windows.add(gameWindow);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Its window isn\'t open yet'), findsNothing);
      await tester.tap(shareButton());
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceIndex, 4);
      games.release();
    });

    testWidgets('where the desktop asks, Share answers a window share with no '
        'source and lists nothing', (tester) async {
      final games = await playing(tester, [game]);
      final listings = <bool>[];
      final answers = await open(
        tester,
        game: game,
        games: games,
        picksSourceInApp: false,
        listings: listings,
        settings: const ScreenShareSettings(
          captureFullScreen: false,
          selectedVideoSourceTitle: 'Notes',
        ),
      );
      expect(find.text('Its window isn\'t open yet'), findsNothing);
      await tester.tap(shareButton());
      await tester.pumpAndSettle();
      expect(listings, isEmpty);
      expect(answers.single?.captureFullScreen, isFalse);
      expect(answers.single?.selectedVideoSourceTitle, isNull);
      games.release();
    });

    testWidgets('finds the window of a game process that started after it '
        'opened', (tester) async {
      final running = [game];
      final games = await playing(tester, running);
      const launched = CaptureSource(
        index: 6,
        title: 'Counter-Strike 2',
        audioSourcePid: 41,
        appId: '',
        minimised: false,
        shared: false,
      );
      final answers = await open(
        tester,
        game: game,
        games: games,
        windows: [launched],
      );
      expect(find.text('Its window isn\'t open yet'), findsOneWidget);

      // The launcher has started the game itself, a process of its own.
      running[0] = const PlayedGame(
        key: 'steam:730',
        name: 'Counter-Strike 2',
        pids: [40, 41],
      );
      await games.refresh();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.tap(shareButton());
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceIndex, 6);
      games.release();
    });

    testWidgets('keeps looking: drops a window that closed and takes the '
        'game\'s new one', (tester) async {
      final games = await playing(tester, [game]);
      const launcher = CaptureSource(
        index: 2,
        title: 'Launcher',
        audioSourcePid: 40,
        appId: '',
        minimised: false,
        shared: false,
      );
      final windows = <CaptureSource>[launcher];
      final answers = await open(
        tester,
        game: game,
        games: games,
        windows: windows,
      );
      expect(tester.widget<AppButton>(shareButton()).onPressed, isNotNull);

      // Play pressed: the launcher closes, and the game is not up yet.
      windows.clear();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Its window isn\'t open yet'), findsOneWidget);
      expect(tester.widget<AppButton>(shareButton()).onPressed, isNull);

      windows.add(gameWindow);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.tap(shareButton());
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceIndex, 4);
      games.release();
    });

    testWidgets('a game stopping as the dialog closes pops nothing else', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1180, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final running = [game];
      final games = await playing(tester, running);
      final app = AppCubit();
      addTearDown(app.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
            BlocProvider<AppCubit>.value(value: app),
            BlocProvider<RunningGameCubit>.value(value: games),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => showCustomDialog<ScreenShareSettings>(
                          context: context,
                          build: (_) => ScreenShareSettingsDialog(
                            game: game,
                            listSources: ({required captureFullScreen}) async =>
                                [gameWindow],
                          ),
                        ),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
                child: const Text('Page'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Share Counter-Strike 2'), findsOneWidget);

      // Escape closes it; the game stops while it fades out.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      running.clear();
      await games.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Share Counter-Strike 2'), findsNothing);
      expect(find.text('Open'), findsOneWidget);
      games.release();
    });

    testWidgets('closes when the game stops', (tester) async {
      final running = [game];
      final games = await playing(tester, running);
      final answers = await open(
        tester,
        game: game,
        games: games,
        windows: [gameWindow],
      );
      running.clear();
      await games.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Share Counter-Strike 2'), findsNothing);
      expect(answers, [null]);
      games.release();
    });

    testWidgets('Advanced and back keeps the game form', (tester) async {
      final games = await playing(tester, [game]);
      final answers = await open(
        tester,
        game: game,
        games: games,
        windows: [gameWindow],
      );
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Share Counter-Strike 2'), findsOneWidget);
      await tester.tap(shareButton());
      await tester.pumpAndSettle();
      expect(answers.single?.selectedVideoSourceIndex, 4);
      games.release();
    });
  });
}
