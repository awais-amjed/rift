import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../data/classes/played_game.dart';
import '../../helper_methods.dart';
import '../../services/running_games.dart';

part 'running_game_state.dart';

/// The game being played on this computer (#23), for what builds on it:
/// what a share shows, the activity status, the "Share game" button and
/// CS2's dead players.
///
/// Looks only while something [hold]s it, every [every]: a scan reads the
/// list of processes, about 7 ms for 400 of them on Linux (Dec 8 2026), and
/// nothing needs it outside a call unless the activity status is on. Released
/// by the last holder, it stops and forgets the game.
class RunningGameCubit extends Cubit<RunningGameState> {
  /// How often to look. A game takes longer than this to start, and a
  /// status or a button a few seconds late is no harm.
  static const every = Duration(seconds: 5);

  final Future<List<PlayedGame>> Function() _scan;
  final Future<Uint8List?> Function(String key) _icon;
  final Future<void> Function() _forget;

  int _holds = 0;
  Timer? _timer;
  bool _scanning = false;

  RunningGameCubit({
    Future<List<PlayedGame>> Function()? scan,
    Future<Uint8List?> Function(String key)? icon,
    Future<void> Function()? forget,
  }) : _scan = scan ?? RunningGames.scan,
       _icon = icon ?? RunningGames.icon,
       _forget = forget ?? RunningGames.forget,
       super(const RunningGameState());

  /// Starts looking, if nothing else had it looking. Each [hold] is undone
  /// by one [release].
  void hold() {
    _holds++;
    if (_holds > 1) return;
    unawaited(refresh());
    _timer = Timer.periodic(every, (_) => unawaited(refresh()));
  }

  /// Stops looking once nothing holds it, and forgets the game.
  void release() {
    if (_holds == 0) return;
    _holds--;
    if (_holds > 0) return;
    _timer?.cancel();
    _timer = null;
    if (!isClosed) emit(const RunningGameState());
    // A scan still running lets go as it ends, or it would keep all again.
    if (!_scanning) unawaited(_forget());
  }

  /// Looks once now. One scan at a time: a slow one is not stacked on.
  Future<void> refresh() async {
    if (_scanning || _holds == 0) return;
    _scanning = true;
    try {
      final games = await _scan();
      if (isClosed || _holds == 0) return;
      final game = games.isEmpty ? null : games.first;
      final keys = [for (final game in games) game.key];
      if (game == state.game && listEquals(keys, state.keys)) return;
      final sameGame = game != null && game.key == state.game?.key;
      // Which game, never its name: the log goes with a bug report.
      if ((game == null) != (state.game == null)) {
        HelperMethods.printDebug(
          'RunningGame: ${game == null ? 'no game' : 'a game'}',
        );
      }
      emit(
        RunningGameState(
          game: game,
          icon: sameGame ? state.icon : null,
          keys: keys,
        ),
      );
      if (game != null && !sameGame) {
        final icon = await _icon(game.key);
        if (!isClosed && icon != null && state.game?.key == game.key) {
          emit(
            RunningGameState(game: state.game, icon: icon, keys: state.keys),
          );
        }
      }
    } finally {
      _scanning = false;
      // Released while it ran: let go now, as [release] could not.
      if (_holds == 0) unawaited(_forget());
    }
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
