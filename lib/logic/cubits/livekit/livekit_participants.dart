part of 'livekit_cubit.dart';

mixin _ParticipantMixin on Cubit<LiveKitState> {
  AppCubit get _appCubit;
  SessionRepository? get _session;

  /// Implemented by [_AudioReceptionMixin] and the cubit.
  void _syncAudioReception();
  void _applyStoredSettings();
  void _syncRustSound();
  bool _hearsAudio(
    Room room,
    Participant participant,
    TrackPublication publication,
  );
  double _deadFactor(Participant participant, TrackPublication publication);

  /// Mutes/unmutes a participant for everyone in the room (requires is_channel_manager).
  /// Server-side moderation: persistently mute/deafen a user for everyone.
  /// [participantIdentity] may be a screenshare or multi-device identity — the
  /// user id is extracted from it.
  Future<bool> moderateParticipant({
    required String participantIdentity,
    bool? muted,
    bool? deafened,
  }) async {
    final session = _session;
    // Only ever someone in our call, so on the call's server — which is not
    // the selected one while its member reads another.
    final serverId = state.currentServerId;
    if (session == null || serverId == null) return false;

    final userId = ParticipantIdentity.userIdOf(participantIdentity);

    final response = await ModerationApi(
      session.on(serverId),
    ).moderateUser(userId: userId, isMuted: muted, isDeafened: deafened);
    if (!response.success) {
      HelperMethods.printDebug('moderateParticipant error: ${response.error}');
    }
    return response.success;
  }

  /// Every live audio track whose local mute and volume are stored under
  /// [key] — see [ParticipantIdentity.settingsKeyOf].
  ///
  /// Matched by key rather than identity, which is what makes a setting reach
  /// every device somebody is on, a member muted from the members sidebar
  /// (which has only their user id), and a share restarted with a new device
  /// segment. Same rule [_applyStoredSettings] uses on join.
  ///
  /// Only those heard: a setting would turn a held one on, an unwatched
  /// stream or one whose owner has left. It is put on when it comes back
  /// ([_syncAudioReception]).
  Iterable<({rtc.MediaStreamTrack track, double dead})> _audioTracksFor(
    String key,
  ) sync* {
    final room = state.room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        final track = pub.track;
        if (track == null) continue;
        if (!_hearsAudio(room, participant, pub)) continue;
        final trackKey = ParticipantIdentity.settingsKeyOf(
          participant.identity,
          screenAudio: pub.source == TrackSource.screenShareAudio,
          localIdentity: room.localParticipant?.identity,
        );
        if (trackKey == key) {
          yield (
            track: track.mediaStreamTrack,
            dead: _deadFactor(participant, pub),
          );
        }
      }
    }
  }

  /// Locally mutes or unmutes whatever is stored under [key] (this listener
  /// only): a person's voice, or one of their shares.
  ///
  /// Each is stored apart from the others: a room where one member has music
  /// on should be able to turn the music down without also turning that
  /// member down. The preference is always persisted — live tracks are only
  /// touched where they exist, and `_applyStoredSettings` picks it up when
  /// they next join or share.
  void setMuteFor(String key, bool muted) {
    _appCubit.setParticipantSetting(key, muted: muted);
    _applySettingFor(key);
  }

  /// Sets the local volume of whatever is stored under [key] — see
  /// [setMuteFor]. Turning it up or down unmutes it, as in every player: a
  /// slider that stayed dead while muted read as broken.
  Future<void> setVolumeFor(String key, double volume) async {
    _appCubit.setParticipantSetting(
      key,
      muted: false,
      volume: volume.clamp(0.0, CallVolume.max),
    );
    _applySettingFor(key);
  }

  void _applySettingFor(String key) {
    _syncRustSound();
    // Stored for when the deafen lifts; nothing is playing to change now.
    if (state.isDeafenedEffective) return;
    final app = _appCubit.state;
    final setting = app.settingFor(key);
    for (final (:track, :dead) in _audioTracksFor(key)) {
      _applyAudioSetting(track, setting, app.outputVolume, dead: dead);
    }
  }

  /// Locally mutes/unmutes a remote participant's voice (this user only).
  ///
  /// [target] may be a live LiveKit identity *or* a bare user id: the setting
  /// is stored per user (`userIdOf` returns the string unchanged when there is
  /// no device segment), so this works for a member who isn't in a voice
  /// channel right now.
  ///
  /// Unmuting somebody "Mute all except {name}" holds lets them through
  /// as well, so they are heard beside the ones already let through.
  Future<void> setParticipantMute(String target, bool muted) async {
    final userId = ParticipantIdentity.userIdOf(target);
    if (!muted) _letThrough(userId);
    setMuteFor(userId, muted);
  }

  /// Sets the local volume of a remote participant's voice — see
  /// [setParticipantMute] for why [target] may be a bare user id. Unmutes
  /// them as [setVolumeFor] does, and lets them through "Mute all except
  /// {name}" as turning Mute off does, since menus show a held person as
  /// muted.
  Future<void> setParticipantVolume(String target, double volume) {
    final userId = ParticipantIdentity.userIdOf(target);
    _letThrough(userId);
    return setVolumeFor(userId, volume);
  }

  /// Lets [userId] through "Mute all except {name}", beside the ones
  /// already let through, when it holds them.
  void _letThrough(String userId) {
    if (!state.holdsVoiceOf(userId)) return;
    emit(state.copyWith(listeningOnlyTo: {...?state.listeningOnlyTo, userId}));
    _syncAudioReception();
  }

  /// Hides your voice from [target] in every call, or lets them hear you
  /// again. Saved, and put on the call you are in at once.
  ///
  /// [target] may be an identity or a bare user id, as for
  /// [setParticipantMute].
  ///
  /// Showing it to somebody "Talk only to {name}" keeps it from lets
  /// them hear you as well, beside the ones already shown it.
  void setVoiceHiddenFrom(String target, bool hidden) {
    final userId = ParticipantIdentity.userIdOf(target);
    if (!hidden && state.withholdsVoiceFrom(userId)) {
      emit(state.copyWith(voiceOnlyFor: {...?state.voiceOnlyFor, userId}));
    }
    _appCubit.setVoiceHiddenFrom(userId, hidden);
    _applyVoicePrivacy();
  }

  /// Hears only [target] in this call, or everyone again — see
  /// [LiveKitState.listeningOnlyTo]. [target] may be an identity or a bare
  /// user id, as for [setParticipantMute]. Choosing it again, on somebody
  /// held, starts over with only them.
  ///
  /// Hearing only somebody you had muted would be hearing nobody, so their
  /// own mute comes off.
  void setListeningOnlyTo(String target, bool only) {
    final userId = ParticipantIdentity.userIdOf(target);
    if (only && _appCubit.state.settingFor(userId).muted) {
      _appCubit.setParticipantSetting(userId, muted: false);
    }
    emit(
      state.copyWith(
        listeningOnlyTo: only ? {userId} : null,
        clearListeningOnlyTo: !only,
      ),
    );
    _syncAudioReception();
    // What comes back on, comes back with its own mute and volume, and so
    // does the one person heard. Their mute came off above, but their track
    // was never held, so nothing turned it back on: hearing only somebody
    // you had muted was hearing nobody.
    _applyStoredSettings();
  }

  /// Lets only [target] hear you in this call, or everyone again — see
  /// [LiveKitState.voiceOnlyFor]. Sent to the call server at once. Choosing
  /// it again, on somebody it hides from, starts over with only them.
  void setVoiceOnlyFor(String target, bool only) {
    emit(
      state.copyWith(
        voiceOnlyFor: only ? {ParticipantIdentity.userIdOf(target)} : null,
        clearVoiceOnlyFor: !only,
      ),
    );
    _applyVoicePrivacy();
  }

  /// Whether anybody in the call is kept from your microphone: a person
  /// hidden in every call, or everyone but one in this one.
  bool get _voiceRestricted =>
      _appCubit.state.voiceHiddenFrom.isNotEmpty || state.voiceOnlyFor != null;

  /// Whether a full reconnect is holding the mic silent — see
  /// [_holdMicThroughRestart]. The mic sync keeps it silent while this holds,
  /// so unmuting meanwhile does not open it.
  bool _micHeldForPrivacy = false;
  Timer? _micReleaseTimer;

  /// A full reconnect is a new session on the server, which lets everybody
  /// subscribe until it is told otherwise, and LiveKit publishes the mic
  /// again before it says the call is back. So while anybody is hidden, the
  /// mic sends silence from the moment the call drops until the list has gone
  /// again ([_releaseMicAfterRestart]): a hidden person may be subscribed for
  /// that moment, and hears nothing.
  ///
  /// Held with no mic track too: one published by an unmute during the
  /// reconnect went out live.
  void _holdMicThroughRestart() {
    if (!_voiceRestricted) return;
    _micReleaseTimer?.cancel();
    _micReleaseTimer = null;
    _micHeldForPrivacy = true;
    _keepMicHeld();
  }

  /// Silences the mic track while [_micHeldForPrivacy] holds. Called by the
  /// mic sync after each change, since unmuting switches the track back on.
  void _keepMicHeld() {
    if (!_micHeldForPrivacy) return;
    final track = state.room?.localParticipant
        ?.getTrackPublicationBySource(TrackSource.microphone)
        ?.track;
    track?.mediaStreamTrack.enabled = false;
  }

  /// Sends the list for the call that came back, then lets the mic speak —
  /// unless it was muted meanwhile, which a mute does by the same switch.
  ///
  /// After [K.voicePrivacySettle], not at once: the server does not answer
  /// the list, and the mic's sound travels apart from it, so sound let out
  /// with the list could reach a hidden person before the server had read it.
  void _releaseMicAfterRestart() {
    _applyVoicePrivacy();
    if (!_micHeldForPrivacy) return;
    _micReleaseTimer?.cancel();
    _micReleaseTimer = Timer(K.voicePrivacySettle, () {
      _micReleaseTimer = null;
      if (isClosed || !_micHeldForPrivacy) return;
      _micHeldForPrivacy = false;
      final pub = state.room?.localParticipant?.getTrackPublicationBySource(
        TrackSource.microphone,
      );
      final track = pub?.track;
      if (track != null && !pub!.muted) track.mediaStreamTrack.enabled = true;
    });
  }

  /// Lets go of a hold the call ended under: a reconnect that never came
  /// back would otherwise keep the next call's mic silent.
  // Called from `_LiveKitLeaveMixin` through its abstract declaration, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _forgetMicHold() {
    _micReleaseTimer?.cancel();
    _micReleaseTimer = null;
    _micHeldForPrivacy = false;
  }

  /// Tells the call server who may receive your microphone — see
  /// [VoicePrivacy]. Sent again whenever somebody joins or a track of yours
  /// is published, since the list names both.
  ///
  /// [room] is for the moment before it is in the state: the connect.
  ///
  /// Not while a call is being left: leaving clears "Let only them hear me"
  /// at once, but a phone keeps the room up for its page slide, and somebody
  /// joining then was sent a list that let everyone hear you. The list sent
  /// last stands until the room goes. A join names its [room], so it is
  /// never skipped: a new session lets everyone in until told.
  void _applyVoicePrivacy([Room? room]) {
    if (room == null &&
        state.connectionState == LiveKitConnectionState.disconnected) {
      return;
    }
    room ??= state.room;
    final local = room?.localParticipant;
    if (room == null || local == null) return;
    final result = VoicePrivacy.permissions(
      remoteIdentities: room.remoteParticipants.values.map((p) => p.identity),
      hiddenFrom: _appCubit.state.voiceHiddenFrom,
      onlyTo: state.voiceOnlyFor,
      nonMicTrackSids: [
        for (final pub in local.trackPublications.values)
          if (pub.source != TrackSource.microphone) pub.sid,
      ],
    );
    local.setTrackSubscriptionPermissions(
      allParticipantsAllowed: result.allowAll,
      trackPermissions: result.permissions,
    );
  }
}

/// Puts this device's mute and volume on one remote audio track, the volume
/// for every call ([output]) included — see [CallVolume.of].
///
/// A mute is also a volume of nothing. The SDK enables a remote track itself
/// as it starts it, just *after* telling us it subscribed, so a mute made of
/// `enabled` alone was undone the moment it was applied: a stored mute did not
/// hold, and your own stream's sound came back on and echoed.
///
/// The volume is set only when it changes ([_volumeSet]). On a phone the call
/// runs on the main thread and waits on libwebrtc's audio thread, which on
/// joining is opening the phone's call output (~300 ms on a Samsung); a new
/// track already plays at 100%, and setting it again froze the Connecting
/// screen for a third of a second.
///
/// [dead] is CS2's part, a factor from `deadVolume` (#27): 0 holds the track
/// like a mute of yours, and anything else scales your own volume.
void _applyAudioSetting(
  rtc.MediaStreamTrack track,
  ParticipantSetting setting,
  double output, {
  double dead = 1.0,
}) {
  track.enabled = !setting.muted && dead > 0;
  final volume = CallVolume.of(setting, output) * dead;
  if ((_volumeSet[track] ?? 1.0) == volume) return;
  _volumeSet[track] = volume;
  rtc.Helper.setVolume(volume, track).catchError((Object e) {
    _volumeSet[track] = null;
    HelperMethods.printDebug('setVolume error: $e');
  });
}

/// The volume last given to each remote track; none yet is libwebrtc's own,
/// 100%. Kept on the track object, so a track subscribed again starts over,
/// as its new receiver does.
final _volumeSet = Expando<double>('volume set');
