import 'dart:async';

import 'package:rift_crypto/rift_crypto.dart';

import 'signed_game.dart' show ClaimVerify;
import 'voice_locations.dart';

/// What a reader does with one `here`.
enum HereVerdict {
  /// Signed and good: move the person, with what their share shows.
  take,

  /// Unsigned, from an app or SDK older than signing: move the person, but
  /// never show a share description, which nothing vouches for.
  takeUnsigned,

  /// Signed, but their key has not arrived: hold it until it does.
  wait,

  /// Forged, too old, too far ahead, overtaken, or unsigned where a signed
  /// one was expected: as if never sent.
  drop,
}

/// Which `here` broadcasts may move somebody in the voice list (signed
/// presence, `WIRE.md` §9).
///
/// Realtime takes any member's word for whose broadcast it is, so a `here`
/// is believed only with its sender's signature, made at most [window] from
/// now by the server's clock and newer than the last one taken from them: an
/// old one replayed after they moved changes nothing. Older apps and SDKs
/// send unsigned ones; until [acceptUnsigned] goes, those still place their
/// sender — except once a signed one from them has been taken, since
/// otherwise a forger would simply leave the signature off.
abstract final class HereTrust {
  /// Whether an unsigned `here` still places its sender. Off in the release
  /// that stops taking them.
  static const acceptUnsigned = true;

  static const window = Duration(minutes: 2);

  static Future<HereVerdict> judge({
    required String serverId,
    required HereDelta delta,
    required String? key,
    required int? lastAt,
    required bool signedSeen,
    required int nowMs,
    required ClaimVerify verify,
    bool acceptUnsigned = HereTrust.acceptUnsigned,
  }) async {
    final at = delta.at;
    final sig = delta.sig;
    if (at == null || sig == null) {
      return acceptUnsigned && !signedSeen
          ? HereVerdict.takeUnsigned
          : HereVerdict.drop;
    }
    if ((nowMs - at).abs() > window.inMilliseconds) return HereVerdict.drop;
    if (lastAt != null && at <= lastAt) return HereVerdict.drop;
    if (key == null) return HereVerdict.wait;
    final ok = await verify(
      payload: ClaimSignature.here(
        serverId: serverId,
        userId: delta.userId,
        at: at,
        channelId: delta.channelId,
        sharing: delta.sharing,
        about: delta.about,
      ),
      signature: sig,
      publicKey: key,
    );
    return ok ? HereVerdict.take : HereVerdict.drop;
  }
}

/// The receiving half: judges each `here` and hands on the ones to apply,
/// in each sender's order, holding a signed one whose key has not arrived.
class HereInbox {
  HereInbox({
    required this.serverId,
    required ClaimVerify verify,
    required int Function() nowMs,
    required void Function(HereDelta delta, {required bool withAbout}) onTake,
    this.acceptUnsigned = HereTrust.acceptUnsigned,
  }) : _verify = verify,
       _nowMs = nowMs,
       _onTake = onTake;

  final String serverId;
  final bool acceptUnsigned;
  final ClaimVerify _verify;
  final int Function() _nowMs;
  final void Function(HereDelta delta, {required bool withAbout}) _onTake;

  Map<String, String> _keys = const {};
  final Map<String, int> _lastAt = {};
  final Set<String> _signedSeen = {};

  /// The newest signed `here` per sender whose key we do not have yet. Only
  /// the newest: an older one would be overtaken the moment it was taken.
  final Map<String, HereDelta> _waiting = {};

  /// Everybody's sign-in key. Whatever was waiting for one is judged again.
  Future<void> setKeys(Map<String, String> keys) async {
    _keys = keys;
    final ready = [
      for (final userId in _waiting.keys)
        if (keys.containsKey(userId)) userId,
    ];
    for (final userId in ready) {
      final delta = _waiting.remove(userId);
      if (delta != null) await receive(delta);
    }
  }

  Future<void> receive(HereDelta delta) async {
    final userId = delta.userId;
    final verdict = await HereTrust.judge(
      serverId: serverId,
      delta: delta,
      key: _keys[userId],
      lastAt: _lastAt[userId],
      signedSeen: _signedSeen.contains(userId),
      nowMs: _nowMs(),
      verify: _verify,
      acceptUnsigned: acceptUnsigned,
    );
    switch (verdict) {
      case HereVerdict.take:
        // Checked while another from them may have landed: only the newer
        // one counts.
        final at = delta.at!;
        if ((_lastAt[userId] ?? -1) >= at) return;
        _lastAt[userId] = at;
        _signedSeen.add(userId);
        final waiting = _waiting[userId];
        if (waiting != null && (waiting.at ?? 0) <= at) _waiting.remove(userId);
        _onTake(delta, withAbout: true);
      case HereVerdict.takeUnsigned:
        if (_signedSeen.contains(userId)) return;
        _onTake(delta, withAbout: false);
      case HereVerdict.wait:
        final waiting = _waiting[userId];
        if (waiting == null || (waiting.at ?? 0) < delta.at!) {
          _waiting[userId] = delta;
        }
      case HereVerdict.drop:
        return;
    }
  }
}

/// The sending half: signs each `here` with a time later than the last, and
/// sends them in the order they were said.
class HereOutbox {
  HereOutbox({
    required this.serverId,
    required this.userId,
    required int Function() nowMs,
    required Future<String?> Function(String payload) sign,
    required void Function(Map<String, dynamic> message) send,
  }) : _nowMs = nowMs,
       _sign = sign,
       _send = send;

  final String serverId;
  final String userId;
  final int Function() _nowMs;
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
          final now = _nowMs();
          final at = _lastAt = now > _lastAt ? now : _lastAt + 1;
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
}
