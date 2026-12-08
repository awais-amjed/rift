import '../../data/classes/participant_info.dart';

/// What a roster row says somebody is doing.
enum VoiceStatusIcon {
  /// They have a screen or window shared.
  sharingScreen,

  /// They have an application's sound shared.
  sharingSound,

  /// They keep the last stretch of the call for clips (CALLS.md, "Clipping a
  /// call"). Only known for the call this device is in: presence does not
  /// carry it.
  clipping,

  /// Their Rift tells the call when they die in CS2 (#27), so a choice about
  /// dead players covers them. Only known for the call this device is in.
  cs2,

  /// They are dead in CS2's round being played, and [cs2] besides.
  cs2Dead,

  /// They have deafened themselves.
  deafened,

  /// A bot that has not been allowed to hear this channel: it can play into
  /// the call, but nothing said there reaches it.
  cannotHear,

  /// A moderator has deafened them.
  deafenedByModerator,

  /// Their microphone is off — their own choice, or because they are deafened,
  /// which takes the microphone with it.
  muted,

  /// A moderator is holding their microphone.
  mutedByModerator,

  /// Their microphone opens while they hold their push-to-talk key, which is
  /// up. Not a mute, so not drawn as one.
  waitingToTalk,

  /// *You* have muted them, for yourself only.
  mutedForYou,

  /// *You* are hiding your voice from them: the call server does not send
  /// them your microphone.
  hiddenFromThem,
}

/// The icons for one row, left to right.
///
/// Deafening always carries a muted microphone: you cannot hold up your end of
/// a conversation you cannot hear, so the two are drawn together rather than
/// the headphones alone — which would otherwise read as "can't hear you, but
/// go ahead and talk to them".
///
/// At most one of each kind: whose doing it is (a moderator's or their own)
/// picks *which* icon, never how many.
///
/// Somebody who can be heard gets no icon at all. A grey microphone on every
/// row used to say so, and a call's worth of them was a column of the same
/// mark that made the one red one harder to spot.
List<VoiceStatusIcon> voiceStatusIcons(
  ParticipantInfo participant, {

  /// Whether this listener has muted them locally, which is nobody's business
  /// but this client's and so is not in [participant].
  required bool mutedForYou,

  /// A bot without a listening grant here. Unlike deafening it leaves the
  /// microphone alone: the bot is in the call to be heard.
  bool cannotHear = false,

  /// Whether this listener hides their voice from them (`VoicePrivacy`).
  /// Last, after what they are doing: it is about you, not them.
  bool hiddenFromThem = false,
}) {
  final icons = <VoiceStatusIcon>[];
  if (participant.isSharingScreen) icons.add(VoiceStatusIcon.sharingScreen);
  if (participant.isSharingSound) icons.add(VoiceStatusIcon.sharingSound);
  if (participant.isClipping) icons.add(VoiceStatusIcon.clipping);
  if (participant.cs2Dead) {
    icons.add(VoiceStatusIcon.cs2Dead);
  } else if (participant.reportsCs2) {
    icons.add(VoiceStatusIcon.cs2);
  }

  final deafened = participant.isServerDeafened || participant.isDeafened;
  if (participant.isServerDeafened) {
    icons.add(VoiceStatusIcon.deafenedByModerator);
  } else if (participant.isDeafened) {
    icons.add(VoiceStatusIcon.deafened);
  } else if (cannotHear) {
    icons.add(VoiceStatusIcon.cannotHear);
  }

  if (mutedForYou) {
    icons.add(VoiceStatusIcon.mutedForYou);
  } else if (participant.isServerMuted) {
    icons.add(VoiceStatusIcon.mutedByModerator);
  } else if (deafened) {
    icons.add(VoiceStatusIcon.muted);
  } else if (participant.isPushToTalkIdle) {
    icons.add(VoiceStatusIcon.waitingToTalk);
  } else if (!participant.isMicrophoneEnabled) {
    icons.add(VoiceStatusIcon.muted);
  }

  if (hiddenFromThem) icons.add(VoiceStatusIcon.hiddenFromThem);
  return icons;
}
