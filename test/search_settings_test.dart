import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/search_level.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/services/search/backfill_holds.dart';
import 'package:rift/logic/services/search/backfill_progress.dart';
import 'package:rift/logic/services/search/search_overview.dart';
import 'package:rift/presentation/common/app_button.dart';
import 'package:rift/presentation/common/app_switch.dart';
import 'package:rift/presentation/common/app_text_field.dart';
import 'package:rift/presentation/common/message_banner.dart';
import 'package:rift/presentation/common/progress_track.dart';
import 'package:rift/presentation/common/segmented_control.dart';
import 'package:rift/presentation/common/selectable_surface.dart';
import 'package:rift/presentation/screens/settings/widgets/search/widgets/search_clear_row.dart';
import 'package:rift/presentation/screens/settings/widgets/search/widgets/search_keep_control.dart';
import 'package:rift/presentation/screens/settings/widgets/search/widgets/search_pause_section.dart';
import 'package:rift/presentation/screens/settings/widgets/search/widgets/search_server_list.dart';
import 'package:rift/presentation/screens/settings/widgets/search/widgets/search_status_line.dart';

import 'helpers/memory_storage.dart';

/// Settings' Search tab: the number kept, and each server's state.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  const stats = (bytes: 100000, messages: 100, conversations: 4);

  Future<void> host(WidgetTester tester, Widget child, {double width = 600}) {
    return tester.pumpWidget(
      BlocProvider<ThemeCubit>(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    );
  }

  group('SearchKeepControl', () {
    late List<SearchLevel> picked;

    Future<void> pump(WidgetTester tester, SearchLevel level, {double? w}) {
      picked = [];
      return host(
        tester,
        SearchKeepControl(level: level, stats: stats, onChanged: picked.add),
        width: w ?? 600,
      );
    }

    Finder button(String label) => find.widgetWithText(AppButton, label);

    Future<void> save(WidgetTester tester) async {
      await tester.tap(button('Save'));
      await tester.pump();
    }

    testWidgets('nothing applies until Save', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '5000');
      await tester.tap(find.text('Everything'));
      await tester.pump();
      await tester.tap(find.text('Newest'));
      await tester.pump();
      await tester.tap(find.text('500'));
      await tester.pump();
      expect(picked, isEmpty);
      await save(tester);
      expect(picked, [SearchLevel.newest(500)]);
    });

    testWidgets('Save and Cancel show only while the choice differs', (
      tester,
    ) async {
      await pump(tester, SearchLevel.newest(1000));
      expect(button('Save'), findsNothing);
      expect(button('Cancel'), findsNothing);
      await tester.tap(find.text('5,000'));
      await tester.pump();
      expect(button('Save'), findsOneWidget);
      expect(button('Cancel'), findsOneWidget);
      await tester.tap(find.text('1,000'));
      await tester.pump();
      expect(button('Save'), findsNothing);
    });

    testWidgets('switching to Everything and back leaves nothing to save', (
      tester,
    ) async {
      await pump(tester, SearchLevel.newest(5000));
      await tester.tap(find.text('Everything'));
      await tester.pump();
      await tester.tap(find.text('Newest'));
      await tester.pump();
      expect(button('Save'), findsNothing);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '5000',
      );
    });

    testWidgets('Cancel puts back what is kept', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '20');
      await tester.pump();
      await tester.tap(button('Cancel'));
      await tester.pump();
      expect(picked, isEmpty);
      expect(button('Save'), findsNothing);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '1000',
      );
    });

    testWidgets('Cancel from Everything brings the number back', (
      tester,
    ) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.tap(find.text('Everything'));
      await tester.pump();
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(button('Cancel'));
      await tester.pump();
      expect(find.byType(EditableText), findsOneWidget);
      expect(picked, isEmpty);
    });

    testWidgets('Enter saves a typed number', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '5');
      await tester.enterText(find.byType(EditableText), '5000');
      expect(picked, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(picked, [SearchLevel.newest(5000)]);
    });

    testWidgets('the box losing focus saves nothing', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '3000');
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      expect(picked, isEmpty);
      expect(button('Save'), findsOneWidget);
    });

    testWidgets('too few is held to 50, and the box says so', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '10');
      await tester.pump();
      await save(tester);
      expect(picked, [SearchLevel.newest(50)]);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '50',
      );
    });

    testWidgets('a number that clamps to what is kept still offers Save, '
        'which puts the box right', (tester) async {
      await pump(tester, SearchLevel.fifty);
      await tester.enterText(find.byType(EditableText), '10');
      await tester.pump();
      expect(button('Save'), findsOneWidget);
      await save(tester);
      expect(picked, isEmpty);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '50',
      );
      expect(button('Save'), findsNothing);
    });

    testWidgets('on a computer, Enter still saves after a pick is clicked', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pump(tester, SearchLevel.newest(1000));
        await tester.tap(find.byType(EditableText));
        await tester.enterText(find.byType(EditableText), '3000');
        await tester.tap(find.text('5,000'), kind: PointerDeviceKind.mouse);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(picked, [SearchLevel.newest(5000)]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('the kept level changing under a draft puts the draft back', (
      tester,
    ) async {
      picked = [];
      var level = SearchLevel.newest(1000);
      late StateSetter set;
      await host(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return SearchKeepControl(
              level: level,
              stats: stats,
              onChanged: picked.add,
            );
          },
        ),
      );
      await tester.tap(find.text('Everything'));
      await tester.pump();
      set(() => level = SearchLevel.newest(500));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(button('Save'), findsNothing);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '500',
      );
    });

    testWidgets('raising shows no warning, nor does an empty box', (
      tester,
    ) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.tap(find.text('Everything'));
      await tester.pump();
      expect(find.textContaining('deletes'), findsNothing);
      await tester.tap(find.text('Newest'));
      await tester.pump();
      await tester.enterText(find.byType(EditableText), '');
      await tester.pump();
      expect(find.textContaining('deletes'), findsNothing);
    });

    testWidgets('too many is held to 100,000', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '999999');
      await tester.pump();
      await save(tester);
      expect(picked, [SearchLevel.newest(100000)]);
    });

    testWidgets('an empty box cannot be saved', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '');
      await tester.pump();
      expect(tester.widget<AppButton>(button('Save')).onPressed, isNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(picked, isEmpty);
    });

    testWidgets('Everything keeps everything', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.tap(find.text('Everything'));
      await tester.pump();
      await save(tester);
      expect(picked, [const SearchLevel.everything()]);
    });

    testWidgets('Everything hides the number, and says why', (tester) async {
      await pump(tester, const SearchLevel.everything());
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('Depends on how long'), findsOneWidget);
    });

    testWidgets('Newest from Everything keeps 1,000', (tester) async {
      await pump(tester, const SearchLevel.everything());
      await tester.tap(find.text('Newest'));
      await tester.pump();
      await save(tester);
      expect(picked, [SearchLevel.newest(1000)]);
    });

    testWidgets('keeping fewer says older messages are deleted', (
      tester,
    ) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.tap(find.text('5,000'));
      await tester.pump();
      expect(find.textContaining('deletes'), findsNothing);
      await tester.tap(find.text('500'));
      await tester.pump();
      expect(find.textContaining('deletes'), findsOneWidget);
    });

    testWidgets('leaving Everything says older messages are deleted', (
      tester,
    ) async {
      await pump(tester, const SearchLevel.everything());
      await tester.tap(find.text('Newest'));
      await tester.pump();
      expect(find.textContaining('deletes'), findsOneWidget);
    });

    testWidgets('the estimate follows the box as it is typed', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      // 1,000 bytes a message × 4 conversations × 1,000.
      expect(
        find.text(
          'About 3.8 MB for 4 channels or DMs, less when one is shorter.',
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(EditableText), '2000');
      await tester.pump();
      expect(find.textContaining('About 7.6 MB'), findsOneWidget);
    });

    /// A host that takes each level the control asks for, as settings does.
    Future<void> pumpLive(WidgetTester tester, SearchLevel start) {
      picked = [];
      var level = start;
      return host(
        tester,
        StatefulBuilder(
          builder: (context, setState) => SearchKeepControl(
            level: level,
            stats: stats,
            onChanged: (next) {
              picked.add(next);
              setState(() => level = next);
            },
          ),
        ),
      );
    }

    testWidgets('once saved, the buttons go', (tester) async {
      await pumpLive(tester, SearchLevel.newest(1000));
      await tester.tap(find.text('5,000'));
      await tester.pump();
      await save(tester);
      expect(picked, [SearchLevel.newest(5000)]);
      expect(button('Save'), findsNothing);
    });

    testWidgets('the window losing focus applies nothing', (tester) async {
      await pump(tester, SearchLevel.newest(5000));
      await tester.enterText(find.byType(EditableText), '1');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      expect(picked, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    testWidgets('leaving the tab drops an unsaved change', (tester) async {
      await pump(tester, SearchLevel.newest(1000));
      await tester.enterText(find.byType(EditableText), '3000');
      await host(tester, const SizedBox());
      await tester.pump();
      expect(picked, isEmpty);
    });

    testWidgets('fits a phone', (tester) async {
      await pump(tester, SearchLevel.newest(1000), w: 320);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a wide tab the mode sits at the trailing edge, and the '
        'number in a panel across the width under it', (tester) async {
      // Wider than the default window: the test font draws every letter
      // a full square, so the number and the picks need more than Geist.
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, SearchLevel.newest(1000), w: 1000);
      final label = tester.getTopLeft(find.text('Per channel or DM'));
      final segments = tester.getRect(find.byType(SegmentedControl<bool>));
      final box = tester.getRect(find.byType(EditableText));
      final lastPick = tester.getRect(find.text('5,000'));
      expect(label.dx, 0);
      expect(segments.right, 1000);
      expect(segments.left, greaterThan(500));
      expect(box.top, greaterThan(segments.bottom));
      expect(box.left, lessThan(500));
      expect(lastPick.right, greaterThan(950));
      expect((lastPick.center.dy - box.center.dy).abs(), lessThan(4));
      expect(tester.takeException(), isNull);
    });

    for (final w in [320.0, 560.0, 1000.0]) {
      testWidgets('with Save and the warning showing, fits at $w', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pump(tester, SearchLevel.newest(1000), w: w);
        await tester.tap(find.text('500'));
        await tester.pump();
        expect(button('Save'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the panel fits at the narrowest wide tab', (tester) async {
      await pump(tester, SearchLevel.newest(1000), w: 560);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone the segments span the width, and the number '
        'fills a panel under them', (tester) async {
      await pump(tester, SearchLevel.newest(1000), w: 320);
      final segments = tester.getRect(find.byType(SegmentedControl<bool>));
      expect(segments.left, 0);
      expect(segments.width, 320);
      expect(find.text('Per channel or DM'), findsNothing);
      expect(
        find.text('For each channel or DM, newest first.'),
        findsOneWidget,
      );
      final label = tester.getRect(find.text('Keep the newest'));
      final box = tester.getRect(find.byType(AppTextField));
      expect(box.top, greaterThan(label.bottom));
      // The box takes what the row leaves beside "messages", where a wide
      // tab gives it a fixed 112.
      expect(box.width, greaterThan(112));
      final picks = [
        for (final p in ['50', '500', '1,000', '5,000'])
          tester.getRect(
            find.ancestor(
              of: find.text(p),
              matching: find.byType(SelectableSurface),
            ),
          ),
      ];
      for (final pick in picks) {
        expect((pick.width - picks.first.width).abs(), lessThan(1));
        expect((pick.top - picks.first.top).abs(), lessThan(1));
      }
      expect(picks.last.right, greaterThan(290));
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone Cancel and Save share the width, the warning '
        'above them', (tester) async {
      await pump(tester, SearchLevel.newest(1000), w: 320);
      await tester.tap(find.text('500'));
      await tester.pump();
      final cancel = tester.getRect(button('Cancel'));
      final save = tester.getRect(button('Save'));
      expect(cancel.left, 0);
      expect(save.right, 320);
      expect((cancel.width - save.width).abs(), lessThan(1));
      final warning = tester.getRect(find.byType(MessageBanner));
      expect(warning.bottom, lessThanOrEqualTo(cancel.top));
      expect(warning.width, 320);
      expect(tester.takeException(), isNull);
    });

    testWidgets('at phone width, Enter still saves after the warning is '
        'clicked', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pump(tester, SearchLevel.newest(1000), w: 320);
        await tester.tap(find.byType(EditableText));
        await tester.enterText(find.byType(EditableText), '300');
        await tester.pump();
        await tester.tap(
          find.textContaining('Saving deletes'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(picked, [SearchLevel.newest(300)]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('on a phone with large text, a pick never splits its number', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, SearchLevel.newest(1000), w: 320);
      final heights = [
        for (final p in ['50', '500', '1,000', '5,000'])
          tester
              .getRect(
                find.ancestor(
                  of: find.text(p),
                  matching: find.byType(SelectableSurface),
                ),
              )
              .height,
      ];
      for (final h in heights) {
        expect((h - heights.first).abs(), lessThan(1));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone, raising shows Cancel and Save with no warning', (
      tester,
    ) async {
      await pump(tester, SearchLevel.newest(1000), w: 320);
      await tester.tap(find.text('Everything'));
      await tester.pump();
      expect(button('Save'), findsOneWidget);
      expect(find.textContaining('Saving deletes'), findsNothing);
    });

    testWidgets('the last phone width fits, the box beside "messages" at '
        'the panel\'s edge', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, SearchLevel.newest(1000), w: 559);
      final box = tester.getRect(find.byType(AppTextField));
      final words = tester.getRect(find.text('messages'));
      expect(words.left - box.right, closeTo(10, 0.5));
      // The panel's border and padding: 1 + 18.
      expect(words.right, closeTo(559 - 19, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone, Everything keeps the estimate in the panel', (
      tester,
    ) async {
      await pump(tester, const SearchLevel.everything(), w: 320);
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('Depends on how long'), findsOneWidget);
      // Only the estimate in the panel, with no hairline over it.
      expect(find.byType(Divider), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('SearchServerList', () {
    Server server(String id, String name) =>
        Server(id: id, name: name, supabaseUrl: 'https://$id.test', token: 't');

    testWidgets('names the servers needing an update first', (tester) async {
      await host(
        tester,
        SearchServerList(
          progress: const BackfillProgress(),
          rows: [
            SearchServerRow(
              server: server('g', 'Gracie'),
              state: SearchServerState.needsUpdate,
              messages: 0,
            ),
            SearchServerRow(
              server: server('w', 'Work'),
              state: SearchServerState.notChecked,
              messages: 0,
            ),
            SearchServerRow(
              server: server('l', 'Lobby'),
              state: SearchServerState.searchable,
              messages: 18402,
            ),
            const SearchServerRow(
              server: null,
              state: SearchServerState.searchable,
              messages: 3,
            ),
          ],
        ),
      );
      expect(find.text('1 needs an update'), findsOneWidget);
      expect(find.text('Needs an update'), findsOneWidget);
      expect(find.text('Not checked yet'), findsOneWidget);
      expect(find.text('Searchable'), findsNWidgets(2));
      expect(find.text('18,402 messages'), findsOneWidget);
      expect(find.text('Direct messages'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Gracie')).dy,
        lessThan(tester.getTopLeft(find.text('Lobby')).dy),
      );
    });

    testWidgets('no servers says so', (tester) async {
      await host(
        tester,
        const SearchServerList(rows: [], progress: BackfillProgress()),
      );
      expect(find.textContaining('No servers'), findsOneWidget);
    });

    testWidgets('fits a phone', (tester) async {
      await host(
        tester,
        SearchServerList(
          progress: const BackfillProgress(),
          rows: [
            SearchServerRow(
              server: server('g', 'A server with a rather long name'),
              state: SearchServerState.needsUpdate,
              messages: 0,
            ),
          ],
        ),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });
    // A server the download is reading says how far it got, under a bar,
    // and the others say they wait their turn.
    final downloading = BackfillProgress(
      activity: BackfillActivity.working,
      passKey: BackfillProgress.serverKey('l'),
      passes: {
        BackfillProgress.serverKey('l'): const PassProgress(done: 4, total: 12),
      },
    );
    List<SearchServerRow> searchable() => [
      SearchServerRow(
        server: server('l', 'Lobby'),
        state: SearchServerState.searchable,
        messages: 4210,
      ),
      SearchServerRow(
        server: server('b', 'Book Club'),
        state: SearchServerState.searchable,
        messages: 3117,
      ),
    ];

    testWidgets('the server being read shows how far it got', (tester) async {
      await host(
        tester,
        SearchServerList(rows: searchable(), progress: downloading),
      );
      expect(
        find.text('4,210 messages · 4 of 12 channels and DMs'),
        findsOneWidget,
      );
      expect(find.text('3,117 messages · waiting its turn'), findsOneWidget);
      expect(find.text('Downloading'), findsOneWidget);
      expect(find.text('Searchable'), findsOneWidget);
      expect(
        tester.widget<ProgressTrack>(find.byType(ProgressTrack)).progress,
        closeTo(4 / 12, 1e-9),
      );
    });

    testWidgets('paused, the row says so and keeps its bar', (tester) async {
      await host(
        tester,
        SearchServerList(
          rows: searchable(),
          progress: downloading.copyWith(
            activity: BackfillActivity.holding,
            hold: BackfillHold.call,
          ),
        ),
      );
      expect(find.text('Paused'), findsOneWidget);
      expect(find.byType(ProgressTrack), findsOneWidget);
    });

    testWidgets('a row being read fits a phone', (tester) async {
      await host(
        tester,
        SearchServerList(rows: searchable(), progress: downloading),
        width: 320,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('SearchStatusLine', () {
    testWidgets('says what the download is doing', (tester) async {
      await host(
        tester,
        SearchStatusLine(
          progress: const BackfillProgress(
            activity: BackfillActivity.holding,
            hold: BackfillHold.meteredData,
          ),
          nameOf: (_) => null,
        ),
        width: 320,
      );
      expect(find.text('Paused on mobile data'), findsOneWidget);
      expect(find.text('It carries on over Wi-Fi.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('SearchPauseSection', () {
    late List<({bool? calls, bool? games, bool? mobileData})> changed;

    Future<void> pump(WidgetTester tester, {required bool isPhone}) {
      changed = [];
      return host(
        tester,
        SearchPauseSection(
          calls: false,
          games: true,
          mobileData: true,
          isPhone: isPhone,
          onChanged: ({calls, games, mobileData}) =>
              changed.add((calls: calls, games: games, mobileData: mobileData)),
        ),
        width: isPhone ? 320 : 600,
      );
    }

    testWidgets('a computer offers calls and games', (tester) async {
      await pump(tester, isPhone: false);
      expect(find.text('During calls'), findsOneWidget);
      expect(find.text('While a game runs'), findsOneWidget);
      expect(find.text('On mobile data'), findsNothing);
    });

    // A phone cannot tell a game is running (`RunningGames.supported`), so
    // a games switch there would change nothing.
    testWidgets('a phone offers calls and mobile data, and fits', (
      tester,
    ) async {
      await pump(tester, isPhone: true);
      expect(find.text('During calls'), findsOneWidget);
      expect(find.text('On mobile data'), findsOneWidget);
      expect(find.text('While a game runs'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('each switch changes its own choice', (tester) async {
      await pump(tester, isPhone: false);
      var switches = find.byType(AppSwitch);
      expect(switches, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        await tester.tap(switches.at(i));
        await tester.pump();
      }
      expect(changed, [
        (calls: true, games: null, mobileData: null),
        (calls: null, games: false, mobileData: null),
      ]);
      await pump(tester, isPhone: true);
      switches = find.byType(AppSwitch);
      await tester.tap(switches.at(1));
      await tester.pump();
      expect(changed, [(calls: null, games: null, mobileData: false)]);
    });
  });

  group('SearchClearRow', () {
    // "Conversations" read as messages; channels and DMs are the app's words.
    testWidgets('names what it holds as channels and DMs', (tester) async {
      await host(tester, SearchClearRow(stats: stats, onClear: () async {}));
      expect(
        find.text('100 messages from 4 channels and DMs.'),
        findsOneWidget,
      );
    });

    testWidgets('one is a channel or DM', (tester) async {
      await host(
        tester,
        SearchClearRow(
          stats: (bytes: 1000, messages: 1, conversations: 1),
          onClear: () async {},
        ),
      );
      expect(find.text('1 message from 1 channel or DM.'), findsOneWidget);
    });
  });
}
