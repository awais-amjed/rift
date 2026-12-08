import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubits/app/app_cubit.dart';
import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/running_game/running_game_cubit.dart';

/// Holds [RunningGameCubit] while what you play is used: in a call, for a
/// share, the "Share game" button and CS2's dead players; and, while the
/// activity status is on (#25), at any time, for your presence entry.
/// Otherwise nothing is looked at.
class GameWatchListener extends StatefulWidget {
  final Widget child;

  const GameWatchListener({super.key, required this.child});

  /// Whether anything uses the game now. One hold covers both, so turning
  /// the setting off in a call, or leaving a call with it on, keeps looking.
  static bool wants({required bool inCall, required bool showPlaying}) =>
      inCall || showPlaying;

  @override
  State<GameWatchListener> createState() => _GameWatchListenerState();
}

class _GameWatchListenerState extends State<GameWatchListener> {
  bool _holding = false;
  late final RunningGameCubit _games = context.read<RunningGameCubit>();

  @override
  void initState() {
    super.initState();
    _follow();
  }

  void _follow() {
    final wants = GameWatchListener.wants(
      inCall: context.read<LiveKitCubit>().state.inCall,
      showPlaying: context.read<AppCubit>().state.showPlaying,
    );
    if (wants == _holding) return;
    _holding = wants;
    _holding ? _games.hold() : _games.release();
  }

  @override
  void dispose() {
    if (_holding) _games.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      BlocListener<LiveKitCubit, LiveKitState>(
        listenWhen: (before, now) => before.inCall != now.inCall,
        listener: (_, _) => _follow(),
      ),
      BlocListener<AppCubit, AppState>(
        listenWhen: (before, now) => before.showPlaying != now.showPlaying,
        listener: (_, _) => _follow(),
      ),
    ],
    child: widget.child,
  );
}
