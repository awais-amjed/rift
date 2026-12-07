import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/sound_outputs.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/settings/widgets/audio_device_picker.dart';

import 'helpers/memory_storage.dart';

void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  Future<Size> pickerSize(
    WidgetTester tester, {
    required bool loading,
    List<MediaDevice> devices = const [],
    String? selectedDeviceId,
    String? followLabel,
    bool? defaultListedApart,
  }) async {
    await tester.pumpWidget(
      BlocProvider<ThemeCubit>(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                child: AudioDevicePicker(
                  label: 'Input device',
                  icon: Icons.mic_rounded,
                  devices: devices,
                  formats: const {},
                  selectedDeviceId: selectedDeviceId,
                  loading: loading,
                  followLabel: followLabel,
                  defaultListedApart: defaultListedApart,
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return tester.getSize(find.byType(AudioDevicePicker));
  }

  // Loading used to be a line of text, shorter than the field that replaced
  // it, so everything under the pickers jumped when the lists landed.
  testWidgets('the loading picker is the height of the filled one', (
    tester,
  ) async {
    final loading = await pickerSize(tester, loading: true);
    expect(find.text('Loading devices…'), findsOneWidget);
    final filled = await pickerSize(
      tester,
      loading: false,
      devices: const [MediaDevice('mic', 'Microphone', 'audioinput', null)],
    );
    expect(loading.height, filled.height);
  });

  // A kind of sound split off the output (Voice & audio → Separate devices)
  // has three choices, and "System default" must not read as "same as
  // output": with the output on a headset they play in different places.
  group('a picker that can follow the output', () {
    const speakers = [MediaDevice('spk', 'Speakers', 'audiooutput', null)];

    testWidgets('shows following the output when nothing is chosen', (
      tester,
    ) async {
      await pickerSize(
        tester,
        loading: false,
        devices: speakers,
        followLabel: 'Same as output device',
      );
      expect(find.text('Same as output device'), findsOneWidget);
      expect(find.text('System default'), findsNothing);
    });

    testWidgets('shows the system default when that was chosen', (
      tester,
    ) async {
      await pickerSize(
        tester,
        loading: false,
        devices: speakers,
        selectedDeviceId: SoundOutputs.systemDefault,
        followLabel: 'Same as output device',
      );
      expect(find.text('System default'), findsOneWidget);
      expect(find.text('Same as output device'), findsNothing);
    });
  });

  // Where WebRTC lists the default as an entry of its own, that entry is
  // taken out of the list, and on the Mac WebRTC lists no virtual device: a
  // Mac whose only mic was BlackHole read "No devices found" while its calls
  // recorded from BlackHole as the system default (Dec 1 2026).
  group('an empty list', () {
    testWidgets('still offers the system default where it is listed apart', (
      tester,
    ) async {
      await pickerSize(tester, loading: false, defaultListedApart: true);
      expect(find.text('System default'), findsOneWidget);
      expect(find.text('No devices found'), findsNothing);
    });

    testWidgets('says there are no devices where nothing else would play', (
      tester,
    ) async {
      await pickerSize(tester, loading: false, defaultListedApart: false);
      expect(find.text('No devices found'), findsOneWidget);
      expect(find.text('System default'), findsNothing);
    });
  });
}
