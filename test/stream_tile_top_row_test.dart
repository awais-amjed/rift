import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/participants_grid/participants_tile/stream_about_badge.dart';
import 'package:rift/presentation/screens/home/participants_grid/participants_tile/stream_tile_top_row.dart';

import 'helpers/memory_storage.dart';

/// What a stream tile says it shows, in its top left: given the row's width,
/// not half of it, and left out of a tile too small to hold it.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  const game = ShareAbout(
    kind: ShareAboutKind.window,
    name: 'A window with a rather long title indeed',
    sound: true,
  );

  Future<void> pump(WidgetTester tester, Size tile) => tester.pumpWidget(
    MaterialApp(
      home: BlocProvider(
        create: (_) => ThemeCubit(),
        child: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: tile,
              child: const Stack(
                children: [StreamTileTopRow(about: game, shareIdentity: null)],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('a long name takes the row, not half of it', (tester) async {
    await pump(tester, const Size(320, 200));
    final badge = tester.getSize(find.byType(StreamAboutBadge));
    expect(badge.width, greaterThan((320 - 24) / 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('left out of a tile in the row under a watched stream', (
    tester,
  ) async {
    await pump(tester, const Size(149, 84));
    expect(find.byType(StreamAboutBadge), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
