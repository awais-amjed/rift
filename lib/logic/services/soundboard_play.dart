import 'dart:convert';

/// The packet one person's press becomes, and the rules a listener applies to
/// it before anything comes out of their speakers.
///
/// A play is sent on the call's own LiveKit data channel rather than published
/// as a track or written to the database. Three things follow from that, and
/// they are the whole design:
///
///   * **the audience is exactly the call.** The room is the delivery list, so
///     there is no topic to police and nobody outside can hear it;
///   * **every listener plays it themselves**, out of their own copy of the
///     clip, at their own volume. "Turn his soundboard down" is then a real
///     control rather than a request to the person pressing the button;
///   * **the listener enforces the limits.** A cooldown a *sender* honours is
///     a cooldown a modified client removes. Both of the ones here are
///     applied on the way in, so the person being spammed is the one who
///     decides — which is the only place the decision works.
///
/// Unlike [VoiceSignal], a packet with no sender is dropped rather than
/// trusted: this is exactly the case where we need to know whose it was, both
/// to rate-limit them and to honour a mute set against them.
class SoundboardPlay {
  const SoundboardPlay._();

  static const String topic = 'rift.sound';
  static const int version = 1;

  /// The shortest gap between two clips from the same person a listener will
  /// honour. Long enough that a held-down button is one sound, short enough
  /// that two people answering each other still works.
  static const Duration cooldown = Duration(milliseconds: 1200);

  /// However long a clip claims to be, playback is cut off here.
  ///
  /// The same half minute the `duration_ms` CHECK allows and the upload form
  /// refuses past, so for an ordinary clip this never fires — which is the
  /// point of the three agreeing.
  ///
  /// It stays because it is the one of the three that cannot be talked
  /// past. `duration_ms` is the uploader's word for it and the server cannot
  /// verify it; the form's refusal only happens where a length could be
  /// *measured*, and a file whose length no backend will report is stored as
  /// 0 and could be an hour long. A listener's own clock is what actually
  /// stops that one.
  static const Duration maxPlayback = Duration(seconds: 30);

  static List<int> encode(String soundId) =>
      utf8.encode(jsonEncode({'v': version, 'type': 'sound', 'id': soundId}));

  /// The clip being asked for, or null when [data] is not a play worth
  /// obeying.
  ///
  /// Every refusal is a null rather than a throw: this runs on whatever bytes
  /// arrive on a channel any participant can write to, so a malformed packet
  /// is an ordinary event and not an error.
  static String? soundId({
    required List<int> data,
    required String? topic,
    required bool fromParticipant,
  }) {
    if (!fromParticipant || topic != SoundboardPlay.topic) return null;

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(data));
    } catch (_) {
      return null;
    }

    if (decoded is! Map) return null;
    if (decoded['type'] != 'sound') return null;
    // An unknown version is a newer client talking to an older one. Ignoring
    // it is the safe reading: the fields we would act on may mean something
    // else by then.
    if (decoded['v'] != version) return null;

    final id = decoded['id'];
    if (id is! String || id.isEmpty) return null;
    return id;
  }
}

/// Who is allowed to be heard, and how often.
///
/// Kept apart from the player so the rule can be tested without an audio
/// stack: it is a map of last-heard times and one comparison, and it is the
/// only thing standing between a room and somebody holding a button down.
class SoundboardGate {
  final Map<String, DateTime> _lastHeard = {};

  /// Whether a play from [userId] at [now] should be heard, recording it if
  /// so. A press inside the cooldown is dropped and does **not** push the
  /// window out — otherwise holding the button down would keep the gate shut
  /// forever rather than letting one through every [SoundboardPlay.cooldown].
  bool admit(String userId, DateTime now) {
    final last = _lastHeard[userId];
    if (last != null && now.difference(last) < SoundboardPlay.cooldown) {
      return false;
    }
    _lastHeard[userId] = now;
    return true;
  }

  /// Forget everybody — the call ended, so the next one starts clean.
  void clear() => _lastHeard.clear();
}

/// How loud a clip should be on this device, and what can silence it.
///
/// Pure, and apart from the cubit, because it is the whole of a rule that is
/// easy to state and easy to get subtly wrong:
///
///   * **being deafened silences everything**, including a clip you pressed
///     yourself. Deafen is "I am not listening", and the mic goes with it.
///   * **muting the soundboard silences everybody else**, and only them. A
///     clip you pressed is one you asked for — and you should hear what you
///     have just put into the room, since everyone else is about to.
///
/// That second line used to read "silences everything", which made the mute
/// disagree with the preview button on the manage page: both are clips you
/// asked for, and only one of them played.
class SoundboardVolume {
  const SoundboardVolume._();

  /// [globalVolume] is this device's soundboard volume, 0–1.
  /// [setting] is what is stored against *that person's* soundboard, or null.
  /// [fromSelf] is a clip this device is playing at its own request — a press
  /// of our own, or the manage page's preview.
  /// [dead] is CS2's factor on that person's voice (`deadVolume`, #27): a
  /// dead player muted or lowered for us is muted or lowered here too, or
  /// the soundboard would be a way round it.
  static double resolve({
    required bool deafened,
    required bool muted,
    required double globalVolume,
    required bool fromSelf,
    bool personMuted = false,
    double personVolume = 1.0,
    double dead = 1.0,
  }) {
    if (deafened) return 0;
    if (fromSelf) return globalVolume.clamp(0.0, 1.0);
    if (muted || personMuted || dead <= 0) return 0;
    return (globalVolume * personVolume * dead).clamp(0.0, 1.0);
  }
}
