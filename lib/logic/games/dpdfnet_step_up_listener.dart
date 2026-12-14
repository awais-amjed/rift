import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/running_game/running_game_cubit.dart';
import '../services/noise_filter.dart';
import 'dpdfnet_step_up.dart';

/// Tells [DpdfnetStepUp] when a call, or a room of it, begins and ends and
/// when games open and close. [RunningGameCubit] is scanned throughout a call
/// (`GameWatchListener`), which is the only time this acts.
class DpdfnetStepUpListener extends StatefulWidget {
  final Widget child;

  const DpdfnetStepUpListener({super.key, required this.child});

  @override
  State<DpdfnetStepUpListener> createState() => _DpdfnetStepUpListenerState();
}

class _DpdfnetStepUpListenerState extends State<DpdfnetStepUpListener> {
  final _stepUp = DpdfnetStepUp(
    drops: NoiseFilter.largeDpdfnetDrops,
    stepUp: NoiseFilter.stepUpDpdfnet,
  );

  @override
  void initState() {
    super.initState();
    if (context.read<LiveKitCubit>().state.inCall) _stepUp.callStarted();
  }

  @override
  void dispose() {
    _stepUp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      // Each room as well: a channel switched to, or a rejoin, keeps the
      // call but has the model start over on DPDFNet-8.
      BlocListener<LiveKitCubit, LiveKitState>(
        listenWhen: (before, now) =>
            before.inCall != now.inCall || !identical(before.room, now.room),
        listener: (_, now) =>
            now.inCall ? _stepUp.callStarted() : _stepUp.callEnded(),
      ),
      BlocListener<RunningGameCubit, RunningGameState>(
        listenWhen: (before, now) => before.keys.isEmpty != now.keys.isEmpty,
        listener: (_, now) =>
            now.keys.isEmpty ? _stepUp.gameStopped() : _stepUp.gameStarted(),
      ),
    ],
    child: widget.child,
  );
}
