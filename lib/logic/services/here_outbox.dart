import 'dart:async';

import 'package:rift_crypto/rift_crypto.dart';

import 'here_trust.dart';
import 'voice_locations.dart';

/// The sending half of signed `here`s (`HereTrust`): signs each with a time
/// later than the last, and sends them in the order they were said.
class HereOutbox {
  HereOutbox({
    required this.serverId,
    required this.userId,
    required int Function() nowMs,
    required Future<String?> Function(String payload) sign,
    required void Function(Map<String, dynamic> message) send,
    Future<void> Function()? ready,
  }) : _nowMs = nowMs,
       _sign = sign,
       _send = send,
       _ready = ready;

  final String serverId;
  final String userId;
  final int Function() _nowMs;

  /// Done once [_nowMs] is the server's clock (`ClaimSigner.ready`): nothing
  /// is dated before then.
  final Future<void> Function()? _ready;
  final Future<String?> Function(String payload) _sign;
  final void Function(Map<String, dynamic> message) _send;

  int _lastAt = 0;
  Future<void> _said = Future.value();

  /// Done once everything said so far has gone.
  Future<void> get idle => _said;

  void say({
    required String? channelId,
    required bool sharing,
    required String? about,
  }) {
    // Signed exactly as it will be written (`VoiceLocations.encode`).
    final shares = sharing && channelId != null;
    final shown = shares && about != null && about.isNotEmpty ? about : null;
    _said = _said
        .then((_) async {
          await _ready?.call();
          final at = _lastAt = nextAt(_nowMs(), _lastAt);
          final sig = await _sign(
            ClaimSignature.here(
              serverId: serverId,
              userId: userId,
              at: at,
              channelId: channelId,
              sharing: shares,
              about: shown,
            ),
          );
          _send(
            VoiceLocations.encode(
              userId: userId,
              channelId: channelId,
              sharing: shares,
              about: shown,
              at: at,
              sig: sig,
            ),
          );
          // One that failed must not hold up the ones after it.
        })
        .catchError((Object _) {});
  }

  /// The time to sign the next `here` with, at [now], after [lastAt]: later
  /// than the last, or a reader takes it for a replay. Unless the last is
  /// further ahead than any reader takes: dated by a clock since put right,
  /// nobody took it, and every one after it would be refused too.
  static int nextAt(int now, int lastAt) {
    if (now > lastAt) return now;
    if (lastAt - now > HereTrust.window.inMilliseconds) return now;
    return lastAt + 1;
  }
}
