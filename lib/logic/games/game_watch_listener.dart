import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubits/app/app_cubit.dart';
import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/running_game/running_game_cubit.dart';
import '../cubits/server/server_cubit.dart';

/// Holds [RunningGameCubit] while what you play is used: in a call, for a
/// share, the dock's game card and CS2's dead players; and, while the
/// activity status reaches a server (#25), at any time, for your presence
/// entry there. Otherwise nothing is looked at, "Only these servers" with
/// none picked included.
class GameWatchListener extends StatefulWidget {
  final Widget child;

  const GameWatchListener({super.key, required this.child});

  /// Whether anything uses the game now: a call, or a status that [reaches]
  /// a server. One hold covers both, so turning the setting off in a call,
  /// or leaving a call with it on, keeps looking.
  static bool wants({required bool inCall, required bool reaches}) =>
      inCall || reaches;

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
      reaches: context.read<AppCubit>().state.showsPlayingOnAny(_serverIds),
    );
    if (wants == _holding) return;
    _holding = wants;
    _holding ? _games.hold() : _games.release();
  }

  Iterable<String> get _serverIds =>
      context.read<ServerCubit>().state.servers.map((server) => server.id);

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
        listenWhen: (before, now) =>
            before.showPlaying != now.showPlaying ||
            before.playingReach != now.playingReach ||
            before.playingPicked != now.playingPicked,
        listener: (_, _) => _follow(),
      ),
      BlocListener<ServerCubit, ServerState>(
        listenWhen: (before, now) => before.servers != now.servers,
        listener: (_, before) => _follow(),
      ),
      // A server that leaves the list is forgotten from the picks, so it is
      // not reached again without a new pick if it, or another server
      // answering with its id, is joined later.
      BlocListener<ServerCubit, ServerState>(
        listenWhen: (before, now) => before.servers != now.servers,
        listener: (context, now) {
          final listed = {for (final server in now.servers) server.id};
          final app = context.read<AppCubit>();
          final gone = {
            for (final id in [
              ...app.state.playingHiddenOn,
              ...app.state.playingOnlyOn,
            ])
              if (!listed.contains(id)) id,
          };
          if (gone.isNotEmpty) app.forgetPlayingServers(gone);
        },
      ),
    ],
    child: widget.child,
  );
}
