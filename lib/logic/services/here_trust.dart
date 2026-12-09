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

/// What a reader remembers of each sender's signed `here`s: the newest time
/// taken, and that they sign at all. Outlives the broadcast it was built for,
/// so a reconnect lets in neither a replay nor an unsigned `here` from
/// somebody already seen signing ("until the app restarts").
class HereMemory {
  final Map<String, int> lastAt = {};
  final Set<String> signedSeen = {};
}

/// The receiving half: judges each `here` and hands on the ones to apply,
/// in each sender's order, holding a signed one whose key has not arrived.
class HereInbox {
  HereInbox({
    required this.serverId,
    required ClaimVerify verify,
    required int Function() nowMs,
    required void Function(HereDelta delta, {required bool withAbout}) onTake,
    HereMemory? memory,
    this.acceptUnsigned = HereTrust.acceptUnsigned,
  }) : _verify = verify,
       _nowMs = nowMs,
       _onTake = onTake,
       _memory = memory ?? HereMemory();

  final String serverId;
  final bool acceptUnsigned;
  final ClaimVerify _verify;
  final int Function() _nowMs;
  final void Function(HereDelta delta, {required bool withAbout}) _onTake;
  final HereMemory _memory;

  Map<String, String> _keys = const {};

  /// How long a signed `here` is held for its sender's key, which the member
  /// list reads again after a failure (`SigningKeyReads`).
  static const holdFor = Duration(minutes: 5);

  /// How many are held per sender, and for how many senders. Anybody can
  /// send under any id, so a forged one must not push out the real one, nor
  /// forged ids grow the hold without end.
  static const heldPerSender = 4;
  static const heldSenders = 256;

  /// Signed `here`s whose sender's key we do not have yet, each with when it
  /// came, which is when it is judged: the key arriving late does not make it
  /// old. Newest last.
  final Map<String, List<({HereDelta delta, int came})>> _waiting = {};

  /// How many are held for [userId]: for a test.
  int heldFor(String userId) => _waiting[userId]?.length ?? 0;

  /// Everybody's sign-in key. Whatever was waiting for one is judged again.
  Future<void> setKeys(Map<String, String> keys) async {
    _keys = keys;
    _letGo();
    final ready = [
      for (final userId in _waiting.keys)
        if (keys.containsKey(userId)) userId,
    ];
    for (final userId in ready) {
      // Newest first: once one is taken, the older ones are overtaken and
      // dropped unchecked; a forged newest one fails and lets the next in.
      final held = _waiting.remove(userId) ?? const [];
      for (final one in held.reversed) {
        await _receive(one.delta, nowMs: one.came);
      }
    }
  }

  Future<void> receive(HereDelta delta) => _receive(delta, nowMs: _nowMs());

  Future<void> _receive(HereDelta delta, {required int nowMs}) async {
    final userId = delta.userId;
    final verdict = await HereTrust.judge(
      serverId: serverId,
      delta: delta,
      key: _keys[userId],
      lastAt: _memory.lastAt[userId],
      signedSeen: _memory.signedSeen.contains(userId),
      nowMs: nowMs,
      verify: _verify,
      acceptUnsigned: acceptUnsigned,
    );
    switch (verdict) {
      case HereVerdict.take:
        // Checked while another from them may have landed: only the newer
        // one counts.
        final at = delta.at!;
        if ((_memory.lastAt[userId] ?? -1) >= at) return;
        _memory.lastAt[userId] = at;
        _memory.signedSeen.add(userId);
        _onTake(delta, withAbout: true);
      case HereVerdict.takeUnsigned:
        if (_memory.signedSeen.contains(userId)) return;
        _onTake(delta, withAbout: false);
      case HereVerdict.wait:
        _hold(delta, came: nowMs);
      case HereVerdict.drop:
        return;
    }
  }

  void _hold(HereDelta delta, {required int came}) {
    _letGo();
    final held = _waiting[delta.userId];
    if (held == null && _waiting.length >= heldSenders) return;
    final list = held ?? (_waiting[delta.userId] = []);
    list
      ..add((delta: delta, came: came))
      ..sort((a, b) => a.delta.at!.compareTo(b.delta.at!));
    if (list.length > heldPerSender) list.removeAt(0);
  }

  /// Lets go of whatever has been held past [holdFor].
  void _letGo() {
    final cutoff = _nowMs() - holdFor.inMilliseconds;
    _waiting.removeWhere((_, list) {
      list.removeWhere((held) => held.came < cutoff);
      return list.isEmpty;
    });
  }
}
