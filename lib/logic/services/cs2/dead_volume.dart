import '../../../data/classes/dead_player_settings.dart';

/// How loud a player is while dead in CS2 (#27), as a factor on top of
/// your own volume for them: 1 unchanged, 0 muted.
///
/// The quieter of the two choices wins, the [listener]'s and the sender's
/// own [senderLowerTo] (a percent); Mute beats everything. A [listenerDead]
/// hears every dead player as usual, since dead players hear each other.
double deadVolume({
  required DeadPlayerSettings listener,
  required int? senderLowerTo,
  required bool senderDead,
  required bool listenerDead,
}) {
  if (!senderDead || listenerDead) return 1.0;
  if (listener.hearing == DeadHearing.mute) return 0.0;
  var volume = 1.0;
  if (listener.hearing == DeadHearing.lower) {
    volume = listener.hearingPercent / 100;
  }
  if (senderLowerTo != null && senderLowerTo / 100 < volume) {
    volume = senderLowerTo / 100;
  }
  return volume;
}
