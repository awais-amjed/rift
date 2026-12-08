import 'dart:async';

import '../../data/classes/played_game.dart';

/// What your presence entry says you are playing (#25), and how somebody
/// else's is read.
///
/// The game's name rides in the Realtime presence entry, beside who you are,
/// so it goes when you do and is kept nowhere. Presence is not sealed: the
/// server reads it as well as its members, which the setting says. And each
/// change is one of the few publishes presence allows (`PresenceRation`), so
/// only a short name goes, and only when it changes.
///
/// Pure, so the rules can be tested without a socket.
class ActivityStatus {
  ActivityStatus._();

  /// The longest name sent or believed, in characters (runes).
  static const int maxLength = 64;

  /// The presence payload's key for it. An app older than #25 ignores it.
  static const String key = 'playing';

  /// What to publish: the game's name while the setting is on and a game
  /// runs, and nothing otherwise.
  static String? published({required bool on, required PlayedGame? game}) =>
      on && game != null ? _clip(game.name.trim()) : null;

  /// A game from somebody's presence entry, or null if it does not hold one.
  /// Another app wrote it, so it is cut to [maxLength] whatever it says.
  static String? read(Object? raw) {
    if (raw is! String) return null;
    final name = raw.trim();
    return name.isEmpty ? null : _clip(name);
  }

  /// Our presence entry. The game is left out, not sent empty, when there is
  /// none: an entry without one is what every older app sends.
  static Map<String, dynamic> entry({
    required String userId,
    required String displayName,
    String? playing,
  }) => {'userId': userId, 'displayName': displayName, key: ?playing};

  /// userId → game, for each entry in [payloads] that says one.
  static Map<String, String> playingIn(
    Iterable<Map<String, dynamic>> payloads,
  ) => {
    for (final payload in payloads)
      if ((payload['userId'], read(payload[key])) case (
        final String userId,
        final String game,
      ))
        userId: game,
  };

  /// What to publish, each time it changes: when the setting is turned on or
  /// off, or a game starts or stops. Where it starts ([onNow], [gameNow]) is
  /// not said again.
  static Stream<String?> changes({
    required Stream<bool> on,
    required bool onNow,
    required Stream<PlayedGame?> game,
    required PlayedGame? gameNow,
  }) {
    var isOn = onNow;
    var current = gameNow;
    var last = published(on: isOn, game: current);
    final subs = <StreamSubscription<Object?>>[];
    late final StreamController<String?> out;

    void update() {
      final next = published(on: isOn, game: current);
      if (next == last) return;
      last = next;
      out.add(next);
    }

    out = StreamController<String?>(
      onListen: () {
        subs
          ..add(
            on.listen((value) {
              isOn = value;
              update();
            }),
          )
          ..add(
            game.listen((value) {
              current = value;
              update();
            }),
          );
      },
      onCancel: () async {
        await Future.wait([for (final sub in subs) sub.cancel()]);
        await out.close();
      },
    );
    return out.stream;
  }

  static String _clip(String name) => name.runes.length <= maxLength
      ? name
      : String.fromCharCodes(name.runes.take(maxLength));
}
