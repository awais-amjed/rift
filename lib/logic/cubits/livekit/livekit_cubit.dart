import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/apis/moderation_api.dart';
import '../../../data/apis/voice_api.dart';
import '../../../data/apis/voice_bots_api.dart';
import '../../../data/classes/api_response.dart';
import '../../../data/classes/call_clip_audio.dart';
import '../../../data/classes/call_to_resume.dart';
import '../../../data/classes/channel.dart';
import '../../../data/classes/dm_call_place.dart';
import '../../../data/classes/equality_props.dart';
import '../../../data/classes/notice.dart';
import '../../../data/classes/participant_info.dart';
import '../../../data/classes/participant_setting.dart';
import '../../../data/classes/server.dart';
import '../../../data/classes/share_about.dart';
import '../../../data/classes/watched_picture.dart';
import '../../../data/constants.dart';
import '../../../data/enums/app_sound.dart';
import '../../../data/enums/noise_suppression.dart';
import '../../../data/participant_identity.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../src/rust/api/watching.dart' show WatchEvent, WatchEventKind;
import '../../helper_methods.dart';
import '../../services/audio_devices.dart';
import '../../services/audio_reception.dart';
import '../../services/before_quit.dart';
import '../../services/call_clip/call_clip_native.dart';
import '../../services/call_clip/clip_library.dart';
import '../../services/call_clip/clip_notice_rules.dart';
import '../../services/call_clip/clip_recorder.dart';
import '../../services/call_clip/clip_signal.dart';
import '../../services/call_foreground_service.dart';
import '../../services/call_steps.dart';
import '../../services/call_volume.dart';
import '../../services/channel_keyring.dart';
import '../../services/connection_failure.dart';
import '../../services/cs2/dead_report_pacer.dart';
import '../../services/cs2/dead_signal.dart';
import '../../services/cs2/dead_volume.dart';
import '../../services/host_platform.dart';
import '../../services/key_sweep_doorbell.dart';
import '../../services/keyring_outcome.dart';
import '../../services/level_throttle.dart';
import '../../services/mic_access.dart';
import '../../services/mic_tap_format.dart';
import '../../services/noise_filter.dart';
import '../../services/notification_ids.dart';
import '../../services/notification_service.dart';
import '../../services/participant_roster.dart';
import '../../services/participant_video.dart';
import '../../services/pcm_level.dart';
import '../../services/phone_encoder_watch.dart';
import '../../services/phone_share_publish.dart';
import '../../services/pip_focus.dart';
import '../../services/pip_service.dart';
import '../../services/playout_warmup.dart';
import '../../services/room_tiles.dart';
import '../../services/rust_watch.dart';
import '../../services/serial_queue.dart';
import '../../services/share_about_seal.dart';
import '../../services/share_presence.dart';
import '../../services/silent_voice_watch.dart';
import '../../services/sound_service.dart';
import '../../services/soundboard_play.dart';
import '../../services/speech_detector.dart';
import '../../services/steady_clock.dart';
import '../../services/viewer_codecs.dart';
import '../../services/voice_attributes.dart';
import '../../services/voice_check.dart';
import '../../services/voice_keys.dart';
import '../../services/voice_privacy.dart';
import '../../services/voice_rejoin.dart';
import '../../services/voice_signal.dart';
import '../../services/watch_cues.dart';
import '../../services/watch_resume.dart';
import '../../services/window_focus_service.dart';
import '../app/app_cubit.dart';
import '../screenshare/screenshare_cubit.dart';
import '../sound_share/sound_share_cubit.dart';
import '../soundboard/soundboard_cubit.dart';
import '../vault/vault_cubit.dart';

part 'livekit_audio_reception.dart';
part 'livekit_capture_revive.dart';
part 'livekit_clipping.dart';
part 'livekit_connection.dart';
part 'livekit_default_devices.dart';
part 'livekit_dead_players.dart';
part 'livekit_dm_call.dart';
part 'livekit_e2ee.dart';
part 'livekit_leave.dart';
part 'livekit_media_controls.dart';
part 'livekit_participants.dart';
part 'livekit_picture_pause.dart';
part 'livekit_room_events.dart';
part 'livekit_rust_watch.dart';
part 'livekit_screenshare.dart';
part 'livekit_share_started.dart';
part 'livekit_state.dart';
part 'livekit_voice_activity.dart';
part 'livekit_silent_voices.dart';
part 'livekit_voice_check.dart';
part 'livekit_watch_request.dart';

/// Over the cubit-hub budget and one job: one call. What is left here after
/// eight parts is the internals several of them share, which CODE_STYLE §5 says
/// the class must hold — moving the mic sync into a part would mean making it
/// public.
///
/// Cubit managing LiveKit room connections, participants, and media controls.
class LiveKitCubit extends Cubit<LiveKitState>
    with
        _E2EEMixin,
        _DmCallConnectMixin,
        _LiveKitConnectionMixin,
        _LiveKitLeaveMixin,
        _MediaControlsMixin,
        _DeadPlayersMixin,
        _ParticipantMixin,
        _ScreenshareMixin,
        _AudioReceptionMixin,
        _PicturePauseMixin,
        _ShareStartedMixin,
        _RoomEventsMixin,
        _RustWatchMixin,
        _VoiceActivityMixin,
        _CaptureReviveMixin,
        _DefaultDevicesMixin,
        _WatchRequestMixin,
        _ClippingMixin,
        _VoiceCheckMixin,
        _SilentVoicesMixin {
  @override
  final AppCubit _appCubit;

  @override
  late final ClipRecorder _clipRecorder = ClipRecorder(
    CallClipNative.platform(),
    publish: _publishClipping,
  );
  @override
  final ClipNoticeRules _clipRules = ClipNoticeRules();
  @override
  final ClipLibrary _clipLibrary;
  @override
  final SessionRepository? _session;

  /// A server's call tokens, from the session; null without one, as in tests
  /// that never join.
  @override
  VoiceApi? _voiceOn(String serverId) => switch (_session) {
    final session? => VoiceApi(session.on(serverId)),
    null => null,
  };
  @override
  final CryptoRepository _crypto;
  @override
  final VaultCubit _vaultCubit;

  @override
  ScreenshareCubit? _screenshareCubit;
  @override
  SoundShareCubit? _soundShareCubit;

  @override
  void _shareKeyMoved() => unawaited(_screenshareCubit?.retellAbout());

  /// The call's server's soundboard: the ear on the data channel for presses,
  /// and the thing that stops a clip when the call ends. Asked for each time,
  /// because it belongs to that server's context (`ServerContext`) and the
  /// call moves between servers. Set after construction like the two share
  /// cubits — the soundboard needs this cubit to publish a press.
  SoundboardCubit? Function()? _soundboardOf;
  @override
  SoundboardCubit? get _soundboardCubit => _soundboardOf?.call();
  @override
  final List<EventsListener<RoomEvent>> _listeners = [];

  /// The streams each remote participant was last seen watching, so a change
  /// can be told from where somebody already was — see `watchCues`.
  @override
  final Map<String, Set<String>> _watchingSeen = {};

  /// Streams being watched that dropped out, waited for — see [WatchResume].
  @override
  final WatchResume _watchResume = WatchResume();

  /// Guards `disconnect` against re-entering itself — see its doc comment.
  /// State, so it lives here rather than in either mixin that reads it.
  @override
  bool _disconnecting = false;

  /// Joins and leaves, one at a time and the latest press winning — see
  /// [CallSteps].
  @override
  final CallSteps _callSteps = CallSteps();

  /// The DM call's key goes with the call, like a channel's ([disconnect]).
  @override
  void _forgetDmMediaKey() => _dmMediaKey = null;

  /// The input device this process last put in force, which every mic track
  /// has to name — see [_buildAudioCaptureOptions]. Null until a call has
  /// applied one.
  @override
  String? _captureDeviceId;
  StreamSubscription<AppState>? _appSubscription;
  AppState _lastAppState;

  LiveKitCubit({
    required AppCubit appCubit,
    required VaultCubit vaultCubit,
    SessionRepository? session,
    ScreenshareCubit? screenshareCubit,
    CryptoRepository? crypto,
    ClipLibrary? clipLibrary,
  }) : _appCubit = appCubit,
       _clipLibrary = clipLibrary ?? ClipLibrary.instance,
       _session = session,
       _vaultCubit = vaultCubit,
       _screenshareCubit = screenshareCubit,
       _crypto = crypto ?? CryptoRepository(),
       _lastAppState = appCubit.state,
       super(const LiveKitState()) {
    _appSubscription = _appCubit.stream.listen(_onAppStateChanged);
    BeforeQuit.instance.add(_leaveOnQuit);
  }

  /// Quitting in a call leaves it, rather than ending the process inside the
  /// room: without a goodbye the others went on seeing this person in the
  /// channel for about thirty seconds, until the server gave up on the
  /// connection.
  Future<void> _leaveOnQuit() async {
    if (state.inCall) await disconnect();
  }

  void setScreenshareCubit(ScreenshareCubit cubit) {
    _screenshareCubit = cubit;
  }

  void setSoundShareCubit(SoundShareCubit cubit) {
    _soundShareCubit = cubit;
  }

  void setSoundboardOf(SoundboardCubit? Function() soundboardOf) {
    _soundboardOf = soundboardOf;
  }

  /// Keeps the call notification's mute button honest.
  ///
  /// Here rather than in [toggleMicrophone] because the mic is muted from more
  /// than one place — the toggle, deafen, a moderator — and the shade should
  /// say the same thing as the app whichever it was.
  @override
  void onChange(Change<LiveKitState> change) {
    super.onChange(change);
    // Whether the mic is on, not the user's own toggle: deafening and a
    // moderator leave that alone, and the shade said the mic was on.
    if (change.currentState.isMicOn != change.nextState.isMicOn) {
      unawaited(CallForegroundService.micChanged(change.nextState.isMicOn));
    }
    _syncPictureInPicture(change.nextState);
    // What follows the call rather than the selection — its soundboard, its
    // roster, its presence — reads it there.
    _session?.publishCall(change.nextState.callServerId);
    // A share is part of being in the call, and a connection of its own, so
    // nothing about the call ending reaches it by itself: it can even
    // reconnect, with the token it holds, after a call that could not get a
    // new one. So every way out — leaving, a switch, being removed, a DM call
    // hanging up, a join that failed — is caught here, in the one place
    // every state change passes through, rather than at each of them. A
    // successful join is the other half; see [_followShares]. Run once the
    // state has changed, which is what it reads.
    if (change.nextState.leftCall(change.currentState)) {
      unawaited(Future(_followShares));
      _clipRules.reset();
    }
    // Clipping stops the moment the connection is not the call's any more,
    // and starts again only once the flag has gone round the room it is in.
    final wasConnected =
        change.currentState.connectionState == LiveKitConnectionState.connected;
    final isConnected =
        change.nextState.connectionState == LiveKitConnectionState.connected;
    if (wasConnected && !isConnected) _clipRecorder.pause();
    if (wasConnected != isConnected ||
        change.nextState.callKey != change.currentState.callKey) {
      unawaited(Future(_syncClipping));
    }
  }

  /// Tells Android whether leaving the app should shrink it to a floating
  /// window rather than put the call away.
  ///
  /// Armed on what there is to *see*, not on being in a call: a window with
  /// nothing in it is a black rectangle over whatever the user left to do, and
  /// an audio call is already represented in the notification shade. Cheap
  /// enough to recompute on every emit — a call is a handful of participants —
  /// and [PipService.setArmed] drops the ones that change nothing.
  void _syncPictureInPicture(LiveKitState state) {
    final connected = state.connectionState == LiveKitConnectionState.connected;
    final focus = connected
        ? pipFocus(
            roomVoiceTiles(state.participants),
            isLocal: (p) => p is LocalParticipant,
            isSpeaking: (p) => p.isSpeaking,
            hasVideo: (tile) =>
                ParticipantVideo.activePublication(
                  tile.participant.videoTrackPublications,
                  isScreenshare: tile.isScreenshare,
                )?.track !=
                null,
          )
        : null;
    unawaited(PipService.instance.setArmed(focus != null));
  }

  // ── Internal helpers ──────────────────────────────────────

  /// [speakingOnly] says the caller learned nothing but who is talking. The
  /// room then emits no new [LiveKitState] when it holds the same connections
  /// as before: nothing in it changed but a flag inside LiveKit's own
  /// objects, and an emit rebuilt the stage, every tile and the call bar
  /// several times a second per talker. Speaking reaches the UI through the
  /// roster published to [AppCubit] below, which every ring reads.
  @override
  void _syncParticipants({bool speakingOnly = false}) {
    final room = state.room;
    // Left already, with the room still open while a phone's page slides
    // away ([disconnect]): who is talking there is nobody's business now.
    if (room == null || _disconnecting) return;

    final inRoom = <Participant>[
      if (room.localParticipant != null) room.localParticipant!,
      // A watch connection is its owner, already here.
      for (final p in room.remoteParticipants.values)
        if (!ParticipantIdentity.isWatch(p.identity)) p,
    ];
    // A stream is part of somebody being in the call, never on its own.
    final ownerless = sharesWithoutOwner(inRoom.map((p) => p.identity));
    _syncAudioReception();
    _syncPictureReception();
    final allParticipants = [
      for (final p in inRoom)
        if (!ownerless.contains(p.identity)) p,
    ];

    // Don't derive mic state from LiveKit when deafened — deafen forces the
    // WebRTC track off but the cubit state should reflect the pre-deafen value.
    final isCameraEnabled =
        room.localParticipant?.isCameraEnabled() ?? state.isCameraEnabled;
    final isScreenSharing =
        room.localParticipant?.isScreenShareEnabled() ?? state.isScreenSharing;
    final unchanged =
        speakingOnly &&
        _sameConnections(state.participants, allParticipants) &&
        isCameraEnabled == state.isCameraEnabled &&
        isScreenSharing == state.isScreenSharing;
    if (!unchanged) {
      emit(
        state.copyWith(
          participants: allParticipants,
          isCameraEnabled: isCameraEnabled,
          isScreenSharing: isScreenSharing,
        ),
      );
    }

    // Who has a screen or a track up, so each person's row can say so. Their
    // share is a different connection, which is why this is a sweep of the
    // whole room rather than something read off the participant.
    final sharing = sharePresenceOf(
      allParticipants,
      identityOf: (p) => p.identity,
      publishesScreenshare: (p) => p.videoTrackPublications.any(
        (pub) => pub.source == TrackSource.screenShareVideo,
      ),
    );

    // Sync participant info to AppCubit for the UI.
    final infos = allParticipants.map((p) {
      final userId = ParticipantIdentity.userIdOf(p.identity);
      // A share is its owner's but plays on while they are dead in CS2
      // (`_deadFactor`), so it shows its sound playing too.
      final share = ParticipantIdentity.isShare(p.identity);
      final dead = p is LocalParticipant || share ? 1.0 : deadFactorOf(userId);
      final moderation = ParticipantInfo.moderationFromMetadata(p.metadata);
      return ParticipantInfo(
        identity: p.identity,
        userId: userId,
        name: p.name,
        // Only the *local* user is measured here. Doing it per remote track
        // meant one audio analyser per participant — CPU that scales with
        // channel size to duplicate work the SFU already does. Remote speaking
        // comes from LiveKit's active-speaker detection, tuned server-side via
        // `audio.active_level` / `update_interval` (see docs/livekit_tuning).
        //
        // The local user stays client-side: one analyser on our own mic, and
        // `update_interval` is a latency floor you'd feel on your own
        // indicator.
        isSpeaking: p is LocalParticipant
            ? localIsSpeaking
            : showsSpeaking(speaking: p.isSpeaking, dead: dead),
        isMicrophoneEnabled: VoiceAttributes.isMicOpen(
          p,
          pushToTalkIdle: p is LocalParticipant ? _pushToTalkIdle : null,
        ),
        isCameraEnabled: p.isCameraEnabled(),
        isLocal: p is LocalParticipant,
        isScreenshare: ParticipantIdentity.isScreenshare(p.identity),
        isSoundShare: ParticipantIdentity.isSoundShare(p.identity),
        shareLabel: _shareLabelOf(p),
        // Our own deafen is known here and now; everyone else's arrives as the
        // attribute they publish, which is the only way it travels.
        isDeafened: p is LocalParticipant
            ? state.isSelfDeafened
            : VoiceAttributes.isDeafened(p.attributes),
        isSharingScreen: sharing.sharesScreen(userId),
        isSharingSound: sharing.sharesSound(userId),
        isServerMuted: moderation.muted,
        isServerDeafened: moderation.deafened,
        isPushToTalkIdle: p is LocalParticipant
            ? _pushToTalkIdle
            : VoiceAttributes.isPushToTalkIdle(p.attributes),
        isClipping: p is LocalParticipant
            ? _clipRecorder.flagged
            : VoiceAttributes.isClipping(p.attributes),
        isSharePaused:
            ParticipantIdentity.isScreenshare(p.identity) &&
            VoiceAttributes.isSharePaused(p.attributes),
        shareQuality: ParticipantIdentity.isScreenshare(p.identity)
            ? VoiceAttributes.sentPictureOf(p.attributes)?.qualityLabel
            : null,
        // Ours is known here, like deafened; everyone else's is published.
        watching: p is LocalParticipant
            ? state.subscribedScreenshares
            : VoiceAttributes.watchingOf(p.attributes),
        cs2Dead: p is LocalParticipant
            ? state.cs2Self.dead
            : !share &&
                  (deadReportOf(state.deadReports, userId)?.dead ?? false),
        cs2DeadVolume: dead,
      );
    }).toList();

    _appCubit.setParticipants(ParticipantRoster.dedupeByUser(infos));
    if (!speakingOnly) _tellShareItsWatchers(allParticipants);
    _syncSelfModeration(infos);
    _openWanted();
  }

  static bool _sameConnections(List<Participant> a, List<Participant> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// Picks our own moderation state out of the roster and acts on a change.
  ///
  /// It has to be acted on, not merely displayed. Revoking the microphone makes
  /// LiveKit unpublish the track, so lifting the mute has to republish it —
  /// otherwise the member stays silent until they happen to toggle their mic,
  /// which is what "the admin unmuted me and nothing happened" looked like.
  /// Lifting a server deafen likewise has to hand the remote audio back.
  void _syncSelfModeration(List<ParticipantInfo> infos) {
    ParticipantInfo? me;
    for (final info in infos) {
      if (info.isLocal && !info.isShare) {
        me = info;
        break;
      }
    }
    if (me == null) return;

    final speakDenied =
        !me.isServerMuted && !me.isServerDeafened && _micNotAllowed();
    if (me.isServerMuted == state.isServerMuted &&
        me.isServerDeafened == state.isServerDeafened &&
        speakDenied == state.isSpeakDenied) {
      return;
    }

    final wasDeafened = state.isDeafenedEffective;
    emit(
      state.copyWith(
        isServerMuted: me.isServerMuted,
        isServerDeafened: me.isServerDeafened,
        isSpeakDenied: speakDenied,
      ),
    );
    unawaited(_reactToSelfModeration(wasDeafened: wasDeafened));
  }

  /// Whether our connection may not publish a microphone. An empty list is
  /// every source; a list without the microphone is a token minted without
  /// `SPEAK` in this channel (`get_channel_token`), or a moderator's mute,
  /// which the metadata says apart.
  bool _micNotAllowed() {
    final sources = state.room?.localParticipant?.permissions.canPublishSources;
    if (sources == null || sources.isEmpty) return false;
    return !sources.any((s) => s.name == 'MICROPHONE');
  }

  /// Brings the local media back in line after our moderation state moved. The
  /// user's own toggles are untouched, so what they get back is what they
  /// themselves last chose — a mic they had muted stays muted.
  Future<void> _reactToSelfModeration({required bool wasDeafened}) async {
    if (wasDeafened && !state.isDeafenedEffective) {
      await _restoreRemoteAudio();
    } else if (!wasDeafened && state.isDeafenedEffective) {
      await _silenceRemoteAudio();
    }
    await _syncMicrophoneTransmission(syncParticipants: true);
  }

  void _onAppStateChanged(AppState appState) {
    final previous = _lastAppState;
    _lastAppState = appState;

    if (previous.clippingEnabled != appState.clippingEnabled ||
        previous.clipSeconds != appState.clipSeconds ||
        previous.clipIncludeMic != appState.clipIncludeMic) {
      _syncClipping();
    }

    // Audio-processing toggles: recreate the mic track so the new capture
    // constraints apply mid-call. Of the noise choice, only whether
    // libwebrtc's own suppressor runs is the track's: it does for Standard,
    // and for a model until it can run — the runner's filter still on its
    // way at start, or the model's files downloading. The models themselves
    // switch in the runner, under every track at once.
    final audioProcessingChanged =
        (previous.noiseInEffect == NoiseSuppression.standard) !=
            (appState.noiseInEffect == NoiseSuppression.standard) ||
        previous.echoCancellation != appState.echoCancellation ||
        previous.autoGainControl != appState.autoGainControl;
    if (audioProcessingChanged) {
      unawaited(_refreshMicrophoneCapture());
    }

    if (previous.outputVolume != appState.outputVolume) {
      _applyStoredSettings();
    }
    if (previous.deadPlayers != appState.deadPlayers) {
      _deadSettingsChanged();
    }
    // The call's playback is moved by the picker in settings, which applies
    // it; a share Rust plays is told here.
    if (previous.streamOutputId != appState.streamOutputId) {
      _syncRustSound();
    }

    final pttChanged =
        previous.pushToTalkEnabled != appState.pushToTalkEnabled ||
        previous.pushToTalkKeyId != appState.pushToTalkKeyId;
    if (!pttChanged) return;

    final shouldResetPressed =
        !appState.pushToTalkEnabled || appState.pushToTalkKeyId == null;
    if (shouldResetPressed) {
      // Turning push-to-talk off mid-release must not leave a timer behind to
      // undo the mic state this is about to settle.
      _cancelPushToTalkRelease();
      if (state.isPushToTalkPressed) {
        emit(state.copyWith(isPushToTalkPressed: false));
      }
    }
    unawaited(_syncMicrophoneTransmission());
  }

  @override
  void _reviveCaptureIfCapturing() {
    if (_shouldCaptureMic()) unawaited(_syncMicrophoneTransmission());
  }

  @override
  bool _shouldTransmitMic({bool? micEnabled}) => state.transmitsMic(
    pushToTalk: _appCubit.state.pushToTalkEnabled,
    hasPushToTalkKey: _appCubit.state.pushToTalkKeyId != null,
    micEnabled: micEnabled,
  );

  /// See [LiveKitState.capturesMic].
  @override
  bool _shouldCaptureMic({bool? micEnabled}) => state.capturesMic(
    pushToTalk: _appCubit.state.pushToTalkEnabled,
    hasPushToTalkKey: _appCubit.state.pushToTalkKeyId != null,
    micEnabled: micEnabled,
  );

  /// Plays the push-to-talk tone for [on].
  ///
  /// Only when the key really opens or closes the mic, which is what
  /// [_shouldTransmitMic] says while the key is down: a tone saying you are
  /// live while muted or deafened would be a lie. Callers invoke it on edges
  /// only, never on auto-repeat.
  @override
  void _playPushToTalkTone(bool on) {
    if (state.room == null || !_shouldTransmitMic()) return;
    unawaited(SoundService.instance.play(AppSound.pushToTalk, ending: !on));
  }

  /// Runs every change to the mic one after another.
  ///
  /// Each one decides whether the mic should be on when it *runs*, not when
  /// it was asked for, so the last one always leaves the mic as the state now
  /// says. Deciding up front let two overlap: a push-to-talk press that had
  /// to republish the mic (see [_CaptureReviveMixin]) was still taking the
  /// old track down when the key came up, so the release found nothing to
  /// mute — and then the press published a live mic. The key was up, the
  /// state said so, and everyone could still hear them until a mute.
  final SerialQueue _micQueue = SerialQueue(label: '[LiveKit] microphone');

  @override
  Future<void> _syncMicrophoneTransmission({bool syncParticipants = false}) =>
      _micQueue.add(
        () => _applyMicrophoneTransmission(syncParticipants: syncParticipants),
      );

  /// One step of [_syncMicrophoneTransmission] — only ever run from its
  /// queue, which waiting on from in here would deadlock.
  Future<void> _applyMicrophoneTransmission({
    bool syncParticipants = false,
  }) async {
    final local = state.room?.localParticipant;
    if (local == null) return;
    final transmit = _shouldTransmitMic();
    final capture = _shouldCaptureMic();
    // Set before any track is touched, so one published live below never
    // carries a moment of the room — see [_pushToTalkIdle].
    final idle = capture && !transmit;
    final silenced = idle && NoiseFilter.canSilence;
    // Lifted here only to speak. To close the mic it is lifted once the mic
    // is muted, below: lifted first, a push-to-talk mic waiting for the key
    // sent a frame of the room as it was muted or deafened.
    if (silenced || transmit) NoiseFilter.setSilenced(silenced);
    if (idle != _pushToTalkIdle) {
      _pushToTalkIdle = idle;
      unawaited(_publishSelfState());
    }
    // A mic whose capture may have died under it is published afresh rather
    // than unmuted — see [_CaptureReviveMixin].
    if (capture && _takeCaptureRevive()) {
      final published = local.getTrackPublicationBySource(
        TrackSource.microphone,
      );
      if (published != null) await local.removePublishedTrack(published.sid);
    }
    final published = local.getTrackPublicationBySource(TrackSource.microphone);
    final track = published?.track;
    final running = track != null && track.isActive;
    // Pass the current capture options so a fresh mic track always picks up
    // the latest noise-suppression / echo / AGC settings, not the ones frozen
    // into RoomOptions at connect time.
    final options = _buildAudioCaptureOptions();
    if (transmit || silenced || (capture && !running)) {
      try {
        if (transmit || silenced) {
          // A running track is only switched back on; a stopped one is
          // restarted.
          await local.setMicrophoneEnabled(
            true,
            audioCaptureOptions: options.copyWith(
              stopAudioCaptureOnMute: !running,
            ),
          );
        } else {
          // Unmuting would restart a stopped track switched on, and it would
          // be heard before it could be muted again. A new one is published
          // instead.
          if (published != null) {
            await local.removePublishedTrack(published.sid);
          }
          await _publishMutedMicrophone(local, options);
        }
      } catch (error) {
        // The room this waited on was given up on meanwhile and the call
        // joined again, which already did what was pressed: a failure from
        // the old room said nothing about the new one, and muted it.
        if (!identical(state.room?.localParticipant, local)) {
          HelperMethods.printDebug(
            '[LiveKit] mic on a room since left: $error',
          );
          return;
        }
        _microphoneWouldNotOpen(error);
      }
    } else {
      await local.setMicrophoneEnabled(
        false,
        audioCaptureOptions: options.copyWith(stopAudioCaptureOnMute: !capture),
      );
      // Muting a track that is already muted does nothing, so one left
      // running for push-to-talk is stopped here.
      if (!capture && running) await track.stop();
    }
    if (!silenced && !transmit) NoiseFilter.setSilenced(false);
    // A reconnect keeping your voice from somebody holds the mic silent
    // whatever was pressed meanwhile; unmuting switches the track on.
    _keepMicHeld();
    // Re-bind the level monitor to the (possibly new) mic track.
    await _updateVoiceActivityMonitor();
    if (syncParticipants) _syncParticipants();
  }

  /// The mic was meant to be on and could not be opened: a browser refusing
  /// it, no input device, one another program holds.
  ///
  /// The call goes on muted, and says so. It used to keep the toggle on, so
  /// the call bar showed a live mic while your own tile, which reads the
  /// track, showed you muted, and nobody could hear you. Only this call's
  /// toggle moves: the saved choice is left, so the next call tries the mic
  /// again, and unmuting here does too.
  ///
  /// While the call is reconnecting the mic is not the trouble: LiveKit has
  /// let go of what sends it, so publishing fails whatever the device. That
  /// is said instead. Blaming the mic sent a friend checking their headset for
  /// an hour while their call could not reconnect (report 7b46f54f, Dec 3
  /// 2026).
  void _microphoneWouldNotOpen(Object error) {
    HelperMethods.printDebug('[LiveKit] microphone would not open: $error');
    if (isClosed) return;
    final reconnecting =
        state.room != null &&
        state.room!.connectionState != ConnectionState.connected;
    emit(
      state.copyWith(
        isMicEnabled: false,
        notice: Notice.error(
          reconnecting
              ? 'Your call is reconnecting, so you are still muted. '
                    'Unmute again once it is back.'
              : kIsWeb
              ? 'Rift could not open your microphone, so you are muted. '
                    'Check that this site may use it, then unmute.'
              : 'Rift could not open your microphone, so you are muted. '
                    'Check that one is connected, then unmute.',
          duration: Notice.long,
        ),
      ),
    );
    // Behind this step, to settle the rest the way the toggle now says.
    unawaited(_syncMicrophoneTransmission(syncParticipants: true));
  }

  /// Push-to-talk with the key up. Where the runner can, the mic keeps
  /// running and sends silence through its processing rather than muting the
  /// track.
  ///
  /// libwebrtc stops the microphone whenever every track sending it is muted,
  /// so muting on release meant opening the device again on every press, and
  /// the start of what was said was lost while it did — slowest on Windows,
  /// whose echo canceller starts with it. Here the track stays live, the
  /// device keeps running, and the key only switches the silence
  /// ([NoiseFilter.setSilenced]). LiveKit then sees an unmuted track, so the
  /// roster learns the mic is closed from an attribute instead
  /// ([VoiceAttributes.pushToTalkIdleKey]).
  ///
  /// Only where the runner can do it (Linux, Windows and the Mac); elsewhere
  /// the key mutes the track as before. The attribute goes out either way,
  /// so a waiting push-to-talk mic is drawn as one and not as a muted one.
  bool _pushToTalkIdle = false;

  @override
  void _resetMicSilence() {
    _pushToTalkIdle = false;
    NoiseFilter.setSilenced(false);
  }

  /// Publishes the mic muted with its capture running, for push-to-talk
  /// between presses where the runner cannot send silence.
  ///
  /// Started and muted before it is published, so it goes out muted and
  /// never carries a moment of sound: muting switches off only a track that
  /// has started.
  Future<void> _publishMutedMicrophone(
    LocalParticipant local,
    AudioCaptureOptions options,
  ) async {
    final track = await LocalAudioTrack.create(options);
    await track.start();
    await track.mute(stopOnMute: false);
    await local.publishAudioTrack(track);
  }

  /// Builds mic capture options from the persisted audio-processing settings
  /// and the input device in force.
  ///
  /// The device has to be named here even though it was already selected
  /// through `Hardware.instance.selectAudioInput`. On Linux and Windows the
  /// plugin's `getUserMedia` resets WebRTC's device module to the *first*
  /// listed input whenever a track is made without one, so a track built without the id
  /// quietly moved the call to whatever input enumerated first. On the web
  /// naming it is the only way to choose it: selecting does nothing there.
  @override
  AudioCaptureOptions _buildAudioCaptureOptions() {
    final settings = _appCubit.state;
    return AudioCaptureOptions(
      deviceId: HostPlatform.isMobile ? null : _captureDeviceId,
      noiseSuppression: NoiseFilter.usesBuiltIn(settings.noiseSuppression),
      echoCancellation: settings.echoCancellation,
      autoGainControl: settings.autoGainControl,
    );
  }

  /// Rebuilds mic capture on [deviceId], for after the input device changes.
  ///
  /// The track has to be remade naming the device — see
  /// [_buildAudioCaptureOptions] — or the plugin moves it back to the first
  /// input as it is made.
  ///
  /// There is deliberately no matching hook for the output device. Playout is
  /// not tied to a track this side owns: `Hardware.selectAudioOutput` reaches
  /// libwebrtc's `SetPlayoutDevice`, which already stops playout, sets the
  /// device, and initialises and starts it again when something is playing.
  /// This used to rejoin the channel on every output change, on the belief
  /// that mid-call switching was unsupported — it isn't, and the rejoin only
  /// tore the connection down underneath a device change that was already in
  /// flight on the worker thread.
  ///
  /// A null [deviceId] names no device, which leaves the plugin on its first
  /// entry — for "System default" where the default cannot be resolved.
  @override
  Future<void> refreshAudioInput(String? deviceId) {
    _captureDeviceId = deviceId;
    return _refreshMicrophoneCapture();
  }

  /// Re-publishes the mic track so changed capture options take effect during
  /// a live call. WebRTC bakes these constraints in at track creation, so the
  /// track must be recreated — stop it, then let the normal transmission sync
  /// bring it back with the new options.
  @override
  Future<void> _refreshMicrophoneCapture() => _micQueue.add(() async {
    final room = state.room;
    if (room == null) return;
    if (state.connectionState != LiveKitConnectionState.connected) return;
    final local = room.localParticipant;
    // Unmuting an existing track restarts it with the options it was *made*
    // with, not the ones passed in, so the new ones go onto the track first.
    final track = local
        ?.getTrackPublicationBySource(TrackSource.microphone)
        ?.track;
    if (track is LocalAudioTrack) {
      final options = _buildAudioCaptureOptions();
      track.currentOptions = options;
      HelperMethods.printDebug(
        '[LiveKit] microphone set up again, built-in noise suppression '
        '${options.noiseSuppression ? 'on' : 'off'}',
      );
    }
    await local?.setMicrophoneEnabled(false);
    // A track kept running for push-to-talk was already muted, so the line
    // above left it running on the old options.
    if (track != null && track.isActive) await track.stop();
    await _applyMicrophoneTransmission();
  });

  /// Applies HIGH video quality to screenshare tracks from remote participants.
  @override
  void _applyScreenshareQualitySettings(Participant participant) {
    if (participant is! RemoteParticipant) return;
    for (final pub in participant.videoTrackPublications) {
      if (pub.source == TrackSource.screenShareVideo) {
        pub.setVideoQuality(VideoQuality.HIGH);
      }
    }
  }

  /// Tells the room what this client is doing that it cannot see for itself.
  ///
  /// Deafening and the streams being watched. Failures are logged and dropped: the call is not
  /// worse for a roster icon being wrong, and this runs on a toggle somebody
  /// is watching the rest of the effects of.
  @override
  Future<void> _publishSelfState() async {
    await _publishSelfStateChecked();
  }

  /// [_publishSelfState], answering whether the room has the attributes —
  /// what clipping waits for before it keeps anything.
  @override
  Future<bool> _publishSelfStateChecked() async {
    if (state.room?.localParticipant == null) return false;
    final plays = await ViewerCodecs.forCall(
      rustWatchGaveOut: _rustWatchGaveOut,
    );
    final local = state.room?.localParticipant;
    if (local == null) return false;
    var told = false;
    try {
      await local.setAttributes(
        VoiceAttributes.forSelf(
          deafened: state.isSelfDeafened,
          watching: state.subscribedScreenshares,
          pushToTalkIdle: _pushToTalkIdle,
          plays: plays,
          clipping: _clipRecorder.claiming,
        ),
      );
      told = true;
    } catch (e) {
      HelperMethods.printDebug('[LiveKit] publishing own state: $e');
    }
    // Our own row reads what we watch from the cubit, so a stream's watchers
    // include us as soon as we open it.
    if (!isClosed) _syncParticipants();
    return told;
  }

  /// Who is watching this device's screen share and what each can play, for
  /// the share's codec to follow (`ShareLadder`). Connection by connection, not
  /// the roster's one row per person: somebody's laptop may play what their
  /// phone cannot, and it may be the sharer's own phone that is watching.
  void _tellShareItsWatchers(List<Participant> participants) {
    final own = state.room?.localParticipant?.identity;
    if (own == null || !ScreenshareCubit.changesQualityLive) return;
    final share = '$own${ParticipantIdentity.screenshareSuffix}';
    _screenshareCubit?.followWatchers([
      for (final p in participants)
        if (p is! LocalParticipant &&
            !ParticipantIdentity.isShare(p.identity) &&
            VoiceAttributes.watchingOf(p.attributes).contains(share))
          (name: p.name, plays: VoiceAttributes.playsOf(p.attributes)),
    ]);
  }

  /// What a sound share's track is called, which is the application it came
  /// from. A share publishes exactly one track, so the first is the one.
  String _shareLabelOf(Participant participant) {
    if (!ParticipantIdentity.isSoundShare(participant.identity)) return '';
    for (final pub in participant.audioTrackPublications) {
      if (pub.name.isNotEmpty) return pub.name;
    }
    return '';
  }

  /// Whether [identity] is a share started by *this* client — the sharer's own
  /// screen or track, arriving back as a second connection of theirs.
  @override
  bool _isOwnShare(String identity) => ParticipantIdentity.isShareOf(
    identity,
    state.room?.localParticipant?.identity,
  );

  /// Whether Rust plays [identity]'s sound, so this room holds its copy.
  @override
  bool _rustPlaysSoundOf(String identity) =>
      RustWatch.playsSound &&
      state.watchedPictures.containsKey(identity) &&
      !_rustSoundGaveOut.contains(identity);

  /// Whether this device has [pub] muted, under the key its setting is
  /// stored by — see [_applyStoredSettings] — or muted for being dead in
  /// CS2, which holds a track the same way.
  @override
  bool _mutedHere(Room room, Participant participant, TrackPublication pub) =>
      _appCubit.state
          .settingFor(
            ParticipantIdentity.settingsKeyOf(
              participant.identity,
              screenAudio: pub.source == TrackSource.screenShareAudio,
              localIdentity: room.localParticipant?.identity,
            ),
          )
          .muted ||
      _deadFactor(participant, pub) == 0;

  /// Re-applies persisted mute/volume settings to current remote participants.
  @override
  void _applyStoredSettings() {
    final room = state.room;
    if (room == null) return;
    _syncRustSound();
    // A setting turns a track back on; deafened, every one stays off. They
    // are put back when the deafen lifts ([_restoreRemoteAudio]).
    if (state.isDeafenedEffective) return;

    final app = _appCubit.state;
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        final track = pub.track;
        if (track == null) continue;
        // A stream nobody watches, or one whose owner has left, stays off
        // whatever is stored for it ([_syncAudioReception]).
        if (!_hearsAudio(room, participant, pub)) {
          track.mediaStreamTrack.enabled = false;
          continue;
        }
        // Keyed by user, never the raw identity (which carries a per-device
        // segment), and each share under a key of its own, so that turning
        // the music down does not also turn its owner down. Applied even
        // where nothing is stored: your own stream's sound is off until you
        // turn it on, or a shared screen hears itself and echoes.
        final setting = app.settingFor(
          ParticipantIdentity.settingsKeyOf(
            participant.identity,
            screenAudio: pub.source == TrackSource.screenShareAudio,
            localIdentity: room.localParticipant?.identity,
          ),
        );
        _applyAudioSetting(
          track.mediaStreamTrack,
          setting,
          app.outputVolume,
          dead: _deadFactor(participant, pub),
        );
      }
    }
  }

  @override
  Future<void> close() async {
    BeforeQuit.instance.remove(_leaveOnQuit);
    _clipRecorder.pause();
    await _clipRecorder.update(
      enabled: false,
      connected: false,
      inCall: false,
      call: null,
      seconds: 0,
      includeMic: false,
    );
    _cancelPushToTalkRelease();
    await _appSubscription?.cancel();
    await _cleanupRoom();
    unawaited(CallForegroundService.callEnded());
    await _endRustWatch();
    await _closeRustWatchEvents();
    await _micLevelController.close();
    return super.close();
  }
}
