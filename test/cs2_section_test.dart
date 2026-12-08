import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/volume_slider.dart';
import 'package:rift/presentation/screens/settings/widgets/voice_audio/cs2/dead_choice.dart';

Widget themed(Widget child) => MaterialApp(
  theme: ThemeData(extensions: [ThemeState()]),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

DeadChoice choice(DeadHearing value) => DeadChoice(
  title: 'When a player is dead',
  description: 'In CS2.',
  choices: DeadHearing.values,
  value: value,
  percent: 50,
  onChanged: (_) {},
  onPercent: (_) {},
);

void main() {
  testWidgets('Lower shows how far', (tester) async {
    await tester.pumpWidget(themed(choice(DeadHearing.lower)));
    expect(find.byType(VolumeSlider), findsOneWidget);
  });

  testWidgets('Normal and Mute have no percent', (tester) async {
    await tester.pumpWidget(themed(choice(DeadHearing.normal)));
    expect(find.byType(VolumeSlider), findsNothing);
    await tester.pumpWidget(themed(choice(DeadHearing.mute)));
    expect(find.byType(VolumeSlider), findsNothing);
  });

  testWidgets('each choice is named', (tester) async {
    await tester.pumpWidget(themed(choice(DeadHearing.mute)));
    expect(find.text('Mute'), findsOneWidget);
    expect(DeadChoice.labelOf(DeadHearing.lower), 'Lower');
    expect(DeadChoice.labelOf(DeadHearing.normal), 'Normal');
  });
}
