import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/running_game/running_game_cubit.dart';

/// Holds [RunningGameCubit] while you are in a call, where what you play is
/// used: on a share, for the "Share game" button and for CS2's dead
/// players. Outside a call nothing is looked at.
class GameWatchListener extends StatefulWidget {
  final Widget child;

  const GameWatchListener({super.key, required this.child});

  @override
  State<GameWatchListener> createState() => _GameWatchListenerState();
}

class _GameWatchListenerState extends State<GameWatchListener> {
  bool _holding = false;
  late final RunningGameCubit _games = context.read<RunningGameCubit>();

  @override
  void initState() {
    super.initState();
    _follow(context.read<LiveKitCubit>().state);
  }

  void _follow(LiveKitState call) {
    if (call.inCall == _holding) return;
    _holding = call.inCall;
    _holding ? _games.hold() : _games.release();
  }

  @override
  void dispose() {
    if (_holding) _games.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<LiveKitCubit, LiveKitState>(
        listenWhen: (before, now) => before.inCall != now.inCall,
        listener: (_, call) => _follow(call),
        child: widget.child,
      );
}
