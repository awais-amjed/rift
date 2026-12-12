import '../../../data/classes/dead_player_settings.dart';
import '../call_volume.dart';

/// How loud a player is while dead in CS2 (#27), as a factor on top of
/// your own volume for them: 1 unchanged, 0 muted.
///
/// The quieter of the two choices wins, the [listener]'s for [senderId]
/// (their own, or the one for everyone) and the sender's
/// own [senderLowerTo] (a percent, 0 for their Mute); Mute beats everything. The [listener]'s
/// choice counts only while [listenerPlaying], CS2 running beside the call on
/// their computer and telling it so: you mute others for dying only while
/// they can do the same to you, and having set it up once is not playing.
/// The sender's own choice counts whether or not you play. A [listenerDead]
/// hears every dead player as usual, since dead players hear each other.
/// A percent plays as a person's volume slider at that reading would
/// ([CallVolume.personGain]), so "Lower to 50%" is as quiet as 50% there.
double deadVolume({
  required DeadPlayerSettings listener,
  required String senderId,
  required int? senderLowerTo,
  required bool senderDead,
  required bool listenerDead,
  required bool listenerPlaying,
}) {
  if (!senderDead || listenerDead) return 1.0;
  final choice = listenerPlaying ? listener.hearingFor(senderId) : null;
  if (choice?.hearing == DeadHearing.mute) return 0.0;
  var percent = 100;
  if (choice?.hearing == DeadHearing.lower) percent = choice!.percent;
  if (senderLowerTo != null && senderLowerTo < percent) percent = senderLowerTo;
  return CallVolume.personGain(percent / 100);
}

/// Whether somebody's speaking ring lights: they are talking and you hear
/// them. A dead player muted for you ([dead] 0) talks to nobody you can
/// hear, so a ring there says something that is not happening.
bool showsSpeaking({required bool speaking, required double dead}) =>
    speaking && dead > 0;
