import 'package:equatable/equatable.dart';

/// A game running on this computer, as `rust/src/games` found it (#23).
class PlayedGame extends Equatable {
  /// What Rift knows the game by: `steam:<appid>`, the same on every
  /// computer; `epic:<app>`, `list:<key>`, or `steamdir:<folder>` for a Steam
  /// game no manifest names.
  final String key;

  /// Its name as its store gives it ("Counter-Strike 2").
  final String name;

  /// The processes running it, for finding its window.
  final List<int> pids;

  const PlayedGame({required this.key, required this.name, required this.pids});

  @override
  List<Object?> get props => [key, name, pids];
}
