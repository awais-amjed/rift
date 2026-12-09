import 'package:rift_crypto/rift_crypto.dart';

import 'activity_status.dart';

/// Checks a signature: `CryptoRepository.verifyClaim`, or a fake in a test.
typedef ClaimVerify =
    Future<bool> Function({
      required String payload,
      required String signature,
      required String publicKey,
    });

/// Which game each presence entry may show (#25, signed presence).
///
/// Any member can put any user id on a presence entry, so a game is shown
/// only with its player's signature over it (`ClaimSignature.playing`), made
/// when it changed. Being online stays unsigned: proving that would mean
/// re-signing on a timer, and every re-sign reaches everybody online.
///
/// A signature lasts a day ([maxAge]) and is made again before that
/// ([resignAfter]), so a copied entry can bring back only a game its player
/// really played that day, never one they didn't.
abstract final class SignedGame {
  static const maxAge = Duration(hours: 24);
  static const resignAfter = Duration(hours: 20);

  /// How far ahead of our clock a signature may be: two clocks set by the
  /// same server's answers still differ by a round trip and a rounded second.
  static const maxAhead = Duration(minutes: 5);

  /// The game each user in [payloads] may be shown playing, by user id,
  /// checked against [keys] at [nowMs] by [serverId]'s clock. With several
  /// entries for one user (two devices), the newest good one.
  static Future<Map<String, String>> read(
    Iterable<Map<String, dynamic>> payloads, {
    required String serverId,
    required Map<String, String> keys,
    required int nowMs,
    required ClaimVerify verify,
  }) async {
    final best = <String, ({int at, String game})>{};
    for (final payload in payloads) {
      if ((
            payload['userId'],
            payload[ActivityStatus.key],
            payload[atKey],
            payload[sigKey],
          )
          case (
            final String userId,
            final String game,
            final int at,
            final String sig,
          )) {
        final key = keys[userId];
        if (key == null || !fresh(at, nowMs)) continue;
        if ((best[userId]?.at ?? -1) >= at) continue;
        final shown = ActivityStatus.read(game);
        if (shown == null) continue;
        // The exact string that was signed, before it is trimmed or cut.
        final ok = await verify(
          payload: ClaimSignature.playing(
            serverId: serverId,
            userId: userId,
            at: at,
            game: game,
          ),
          signature: sig,
          publicKey: key,
        );
        if (ok) best[userId] = (at: at, game: shown);
      }
    }
    return {for (final entry in best.entries) entry.key: entry.value.game};
  }

  /// Whether a signature made at [at] may still be shown at [nowMs]. A time
  /// at or before 1970 is nobody's: far enough back, `nowMs - at` wraps round.
  static bool fresh(int at, int nowMs) =>
      at > 0 &&
      at <= nowMs + maxAhead.inMilliseconds &&
      nowMs - at <= maxAge.inMilliseconds;

  /// Whether our own signature made at [signedAt] is due to be made again.
  static bool stale(int signedAt, int nowMs) =>
      nowMs - signedAt >= resignAfter.inMilliseconds;

  /// Whether our own signature made at [signedAt] may go out again at
  /// [nowMs]: not due, and still shown. One dated by a clock since put right
  /// is never stale, and would be refused until the clock caught up with it.
  static bool reusable(int signedAt, int nowMs) =>
      fresh(signedAt, nowMs) && !stale(signedAt, nowMs);

  /// The presence entry's keys for the signature and its time.
  static const atKey = 'playingAt';
  static const sigKey = 'playingSig';
}
