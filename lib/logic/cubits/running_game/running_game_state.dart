part of 'running_game_cubit.dart';

/// Immutable state for [RunningGameCubit].
class RunningGameState extends Equatable {
  /// The game being played now, the most recently started if there are
  /// several; null when none is, or while nothing holds the cubit.
  final PlayedGame? game;

  /// [game]'s icon, PNG or JPEG, once read; null before then and for a game
  /// that has none.
  final Uint8List? icon;

  /// Every game running, [game] first. What follows one game asks here, not
  /// [game]: CS2 behind a newer game is still running.
  final List<String> keys;

  const RunningGameState({this.game, this.icon, this.keys = const []});

  bool isRunning(String key) => keys.contains(key);

  @override
  List<Object?> get props => [game, icon, keys];
}
