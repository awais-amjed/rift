import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/channel.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/enums/channel_type.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/server_scope.dart';
import 'package:rift/presentation/screens/home/sidebar/quick_switcher/quick_switcher_dialog.dart';

class _MemoryStorage implements Storage {
  final Map<String, dynamic> _data = {};

  @override
  dynamic read(String key) => _data[key];

  @override
  Future<void> write(String key, dynamic value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);

  @override
  Future<void> clear() async => _data.clear();

  @override
  Future<void> close() async {}
}

class _Servers extends Cubit<ServerState> implements ServerCubit {
  _Servers()
    : super(
        ServerState(
          selectedServerId: 's1',
          servers: [
            Server(
              id: 's1',
              name: 'Rift Test',
              supabaseUrl: 'http://localhost',
              token: 't',
              channels: [
                Channel(
                  id: 'c1',
                  name: 'announcements',
                  channelType: ChannelType.text,
                ),
                Channel(
                  id: 'c2',
                  name: 'annex',
                  channelType: ChannelType.voice,
                ),
              ],
            ),
          ],
        ),
      );

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The jump box found channels by name only, so finding a message meant
/// opening a channel first — on a phone, a step nobody would guess. Typing now
/// offers a search of the messages too, as the last row.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  Future<void> pump(
    WidgetTester tester, {
    void Function(String words)? onSearch,
  }) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<ServerCubit>(create: (_) => _Servers()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ServerScope(
              server: SessionRepository().on('s1'),
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => ServerScope(
                      server: SessionRepository().on('s1'),
                      child: QuickSwitcherDialog(onSearchMessages: onSearch),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('typing offers the messages after the channels', (tester) async {
    final asked = <String>[];
    await pump(tester, onSearch: asked.add);

    await tester.enterText(find.byType(TextField), 'ann');
    await tester.pump();

    expect(find.text('announcements'), findsOneWidget);
    expect(find.text('annex'), findsOneWidget);
    final row = find.text('Search messages for "ann"');
    expect(row, findsOneWidget);
    expect(
      tester.getTopLeft(row).dy,
      greaterThan(tester.getTopLeft(find.text('annex')).dy),
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(asked, ['ann']);
    // The box shuts on the way, or the search opens under it.
    expect(find.byType(QuickSwitcherDialog), findsNothing);
  });

  testWidgets('the keys reach it like any other row', (tester) async {
    final asked = <String>[];
    await pump(tester, onSearch: asked.add);

    await tester.enterText(find.byType(TextField), 'ann');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(asked, ['ann']);
  });

  testWidgets('words matching no channel still search the messages', (
    tester,
  ) async {
    final asked = <String>[];
    await pump(tester, onSearch: asked.add);

    await tester.enterText(find.byType(TextField), 'kiwiberry');
    await tester.pump();

    expect(find.text('No channels match'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(asked, ['kiwiberry']);
  });

  testWidgets('an empty box offers nothing to search', (tester) async {
    await pump(tester, onSearch: (_) {});

    expect(find.textContaining('Search messages'), findsNothing);
  });

  testWidgets('where nothing is kept to search, no row', (tester) async {
    await pump(tester);

    await tester.enterText(find.byType(TextField), 'kiwiberry');
    await tester.pump();

    expect(find.textContaining('Search messages'), findsNothing);
    expect(find.text('No channels match'), findsOneWidget);
  });
}
