import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/share_about_label.dart';
import 'package:rift/presentation/screens/home/participants_grid/participants_tile/stream_about_badge.dart';
import 'package:rift/presentation/theme/app_text.dart';

import 'helpers/memory_storage.dart';

/// What a share says it shows, as the tile, the voice list and the card draw
/// it (CALLS.md, *What a share says it shows*).
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  Widget wrap(Widget child, {double width = 300}) => MaterialApp(
    home: BlocProvider(
      create: (_) => ThemeCubit(),
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: Row(children: [child]),
          ),
        ),
      ),
    ),
  );

  Widget label(ShareAbout about) => Flexible(
    child: ShareAboutLabel(about: about, style: AppText.meta),
  );

  test('each kind says what it shows', () {
    expect(
      ShareAboutLabel.textOf(
        const ShareAbout(kind: ShareAboutKind.screen, sound: false),
      ),
      'Entire Screen',
    );
    expect(
      ShareAboutLabel.textOf(
        const ShareAbout(
          kind: ShareAboutKind.game,
          name: 'Counter-Strike 2',
          sound: true,
        ),
      ),
      'Playing Counter-Strike 2',
    );
    expect(
      ShareAboutLabel.textOf(
        const ShareAbout(
          kind: ShareAboutKind.window,
          name: 'Google Chrome',
          sound: false,
        ),
      ),
      'Google Chrome',
    );
    expect(
      ShareAboutLabel.textOf(
        const ShareAbout(kind: ShareAboutKind.window, sound: false),
      ),
      'A window',
    );
  });

  testWidgets('no speaker without sound', (tester) async {
    await tester.pumpWidget(
      wrap(
        label(
          const ShareAbout(
            kind: ShareAboutKind.window,
            name: 'Google Chrome',
            sound: false,
          ),
        ),
      ),
    );
    expect(find.text('Google Chrome'), findsOneWidget);
    expect(find.byIcon(ShareAboutLabel.soundIcon), findsNothing);
  });

  testWidgets('a speaker with sound', (tester) async {
    await tester.pumpWidget(
      wrap(label(const ShareAbout(kind: ShareAboutKind.screen, sound: true))),
    );
    expect(find.text('Entire Screen'), findsOneWidget);
    expect(find.byIcon(ShareAboutLabel.soundIcon), findsOneWidget);
  });

  testWidgets('a long name stays inside a narrow row', (tester) async {
    await tester.pumpWidget(
      wrap(
        label(
          ShareAbout(
            kind: ShareAboutKind.game,
            name: 'A Very Long Game Name ' * 6,
            sound: true,
          ),
        ),
        width: 90,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(ShareAboutLabel)).width,
      lessThanOrEqualTo(90),
    );
  });

  testWidgets('on a stream tile a game is its title alone', (tester) async {
    await tester.pumpWidget(
      wrap(
        const Flexible(
          child: StreamAboutBadge(
            about: ShareAbout(
              kind: ShareAboutKind.game,
              name: 'Counter-Strike 2',
              sound: true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Counter-Strike 2'), findsOneWidget);
    expect(find.textContaining('Playing'), findsNothing);
  });

  test('the title alone still says what an unnamed game or a screen is', () {
    expect(
      const ShareAbout(kind: ShareAboutKind.game, sound: false).title,
      'A game',
    );
    expect(
      const ShareAbout(kind: ShareAboutKind.screen, sound: false).title,
      'Entire Screen',
    );
  });
}
