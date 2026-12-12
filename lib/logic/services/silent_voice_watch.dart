/// Says when a voice the server hears speaking plays nothing here.
///
/// Twice (Dec 6 and Dec 11 2026) someone who joined a call could not be heard
/// by people who had been in it a long time, until those listeners rejoined.
/// Their ring lit, since it comes from the server, and the server's own log
/// showed their voice arriving at speaking rates. Nothing on the listener's
/// side said a thing, and a bug report sent afterwards described the call
/// after the rejoin had fixed it.
///
/// So while the server says someone is speaking, the call reads how much
/// sound their receiver has played (`totalAudioEnergy`, which libwebrtc
/// measures after the listener's volume for them) and hands it here. A voice
/// counts as silent for a reading when nothing above comfort noise played
/// since the last one. [ticksToTrip] such readings with no sound between
/// them trip the watch, once per track. Readings while the server says they
/// are quiet are never taken, so a pause in speech adds nothing; any sound
/// heard starts the count again.
class SilentVoiceWatch {
  /// Silent readings before it trips. Readings are a second apart, so about
  /// four seconds of somebody talking that nobody here hears.
  final int ticksToTrip;

  /// How long after a track's first reading before readings count: the
  /// moment its sound starts to flow is not a fault.
  final Duration grace;

  /// The least energy, in libwebrtc's units (seconds × level², level 0–1),
  /// that counts as hearing them over a reading at full volume: about
  /// -50 dBFS held for a second. Comfort noise between words is well under
  /// it; the quietest speech the server calls speaking is well over it.
  static const double audible = 1e-5;

  SilentVoiceWatch({
    this.ticksToTrip = 4,
    this.grace = const Duration(seconds: 5),
  });

  final Map<String, _Voice> _voices = {};

  /// Reads one voice, by its track [sid], that the server says is speaking.
  ///
  /// [energy] is its receiver's total so far, or null with no report (a
  /// receiver nothing reached has none), which counts as nothing played.
  /// [gain] is the volume it plays at here, which the energy is measured
  /// after: a voice turned down is judged by what it would play at full.
  /// True only on the reading that trips it.
  bool speaking(
    String sid, {
    required DateTime now,
    required double? energy,
    required double gain,
  }) {
    final voice = _voices[sid];
    if (voice == null) {
      _voices[sid] = _Voice(now, energy ?? 0);
      return false;
    }
    if (energy != null) {
      final played = energy - voice.energy;
      voice.energy = energy;
      final full = gain > 0 ? played / (gain * gain) : 0;
      if (full >= audible) {
        voice.silent = 0;
        return false;
      }
    }
    if (now.difference(voice.firstSeen) < grace) return false;
    if (voice.tripped) return false;
    voice.silent++;
    if (voice.silent < ticksToTrip) return false;
    voice.tripped = true;
    return true;
  }

  /// Lets [sid], which tripped, count afresh and trip again: what tripping
  /// set off was turned down (a rejoin too soon after the last), and a
  /// voice still silent once it is allowed should set it off then.
  void rearm(String sid) {
    final voice = _voices[sid];
    if (voice == null) return;
    voice.silent = 0;
    voice.tripped = false;
  }

  /// Forgets every track not in [sids]: one that went and comes back is a
  /// new receiver, and starts over.
  void keepOnly(Set<String> sids) =>
      _voices.removeWhere((sid, _) => !sids.contains(sid));

  /// A new connection: every track starts over.
  void clear() => _voices.clear();
}

class _Voice {
  final DateTime firstSeen;
  double energy;
  int silent = 0;
  bool tripped = false;

  _Voice(this.firstSeen, this.energy);
}
