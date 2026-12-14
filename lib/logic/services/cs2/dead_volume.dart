import '../../../data/classes/dead_player_settings.dart';
import '../call_volume.dart';

/// How loud a player is while dead in CS2 (#27), as a factor on top of
/// your own volume for them: 1 unchanged, 0 muted.
///
/// Only a listener playing CS2 beside the call hears anyone lowered
/// ([listenerPlaying], their CS2 running and telling the call): neither
/// choice is about anybody outside the game, and having set it up once is
/// not playing. A choice the [listener] made for [senderId] alone, from
/// their menu or profile, is the one heard: the sender's own [senderLowerTo]
/// is a request, and picking one person out is the listener overruling it.
/// Otherwise the quieter wins of the listener's choice for everyone and the
/// sender's (a percent, 0 for their Mute). A [listenerDead] hears every dead
/// player as usual, since dead players hear each other.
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
  if (!senderDead || listenerDead || !listenerPlaying) return 1.0;
  final own = listener.choiceFor(senderId);
  final choice = own ?? listener.hearingFor(senderId);
  if (choice.hearing == DeadHearing.mute) return 0.0;
  var percent = 100;
  if (choice.hearing == DeadHearing.lower) percent = choice.percent;
  if (own == null && senderLowerTo != null && senderLowerTo < percent) {
    percent = senderLowerTo;
  }
  return CallVolume.personGain(percent / 100);
}

/// Whether somebody's speaking ring lights: they are talking and you hear
/// them. A dead player muted for you ([dead] 0) talks to nobody you can
/// hear, so a ring there says something that is not happening.
bool showsSpeaking({required bool speaking, required double dead}) =>
    speaking && dead > 0;
