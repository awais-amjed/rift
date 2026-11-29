import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/call_clip_audio.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/cubits/screenshare/screenshare_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/soundboard/soundboard_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/cubits/voice_stats/voice_stats_cubit.dart';
import 'package:rift/logic/services/window_focus_service.dart';
import 'package:rift/presentation/screens/home/call_clip/call_clip_dialog.dart';
import 'package:rift/presentation/screens/home/call_clip/call_clip_opener.dart';

import 'support/memory_storage.dart';

/// A trim view opens only while Rift is focused. A clip taken in the
/// background opens if Rift is focused within `CallClipOpener.openWithin` of
/// the press, and is let go otherwise, so nothing pops up the next time Rift
/// is opened (the owner's call, Nov 29). Opening from the focus change must
/// not push a route from inside a build, which a debug build refuses.

class _StubLiveKitCubit extends Cubit<LiveKitState> implements LiveKitCubit {
  _StubLiveKitCubit() : super(const LiveKitState());

  void clipped(CallClipAudio clip) =>
      emit(state.copyWith(pendingClips: [clip]));

  @override
  void setAppSeen(bool seen) {}

  @override
  void takeClip(int id) => emit(
    state.copyWith(
      pendingClips: [
        for (final clip in state.pendingClips)
          if (clip.id != id) clip,
      ],
    ),
  );

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubScreenshareCubit extends Cubit<ScreenshareState>
    implements ScreenshareCubit {
  _StubScreenshareCubit() : super(const ScreenshareState());

  @override
  void setAppSeen(bool seen) {}

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubServerCubit extends Cubit<ServerState> implements ServerCubit {
  _StubServerCubit() : super(const ServerState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSoundboardCubit extends Cubit<SoundboardState>
    implements SoundboardCubit {
  _StubSoundboardCubit() : super(const SoundboardState());

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CallClipAudio _clip(int id) => CallClipAudio(
  id: id,
  pcm: Int16List(48000 * 2),
  rate: 48000,
  channels: 2,
  at: DateTime(2026, 11, 29),
);

Future<_StubLiveKitCubit> _pumpOpener(WidgetTester tester) async {
  final livekit = _StubLiveKitCubit();
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => ThemeCubit()),
        BlocProvider(create: (_) => AppCubit()),
        BlocProvider<ServerCubit>(create: (_) => _StubServerCubit()),
        BlocProvider<LiveKitCubit>.value(value: livekit),
        BlocProvider(create: (_) => VoiceStatsCubit(livekitCubit: livekit)),
        BlocProvider<ScreenshareCubit>(create: (_) => _StubScreenshareCubit()),
        BlocProvider<SoundboardCubit>(create: (_) => _StubSoundboardCubit()),
      ],
      child: const MaterialApp(
        home: CallClipOpener(child: Scaffold(body: SizedBox())),
      ),
    ),
  );
  await tester.pump();
  return livekit;
}

void main() {
  final focus = WindowFocusService.instance;

  setUp(() {
    HydratedBloc.storage = MemoryStorage();
    focus.setFocused(true);
  });
  tearDown(() => focus.setFocused(true));

  testWidgets('a clip taken with Rift focused opens at once', (tester) async {
    final livekit = await _pumpOpener(tester);
    livekit.clipped(_clip(1));
    await tester.pump();
    await tester.pump();
    expect(find.byType(CallClipDialog), findsOneWidget);
    expect(livekit.state.pendingClips, isEmpty);
  });

  testWidgets('a clip taken in the background opens if Rift is focused in '
      'time', (tester) async {
    final livekit = await _pumpOpener(tester);
    focus.setFocused(false);
    livekit.clipped(_clip(1));
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(CallClipDialog), findsNothing);
    expect(livekit.state.pendingClips, hasLength(1));

    focus.setFocused(true);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(CallClipDialog), findsOneWidget);
    expect(livekit.state.pendingClips, isEmpty);

    // Coming back in time cancelled the clock: nothing is let go later.
    await tester.pump(CallClipOpener.openWithin);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a clip taken in the background is let go once its time is '
      'up', (tester) async {
    final livekit = await _pumpOpener(tester);
    focus.setFocused(false);
    livekit.clipped(_clip(1));
    await tester.pump(CallClipOpener.openWithin);
    expect(livekit.state.pendingClips, isEmpty);

    focus.setFocused(true);
    await tester.pump();
    await tester.pump();
    expect(find.byType(CallClipDialog), findsNothing);
  });
}
