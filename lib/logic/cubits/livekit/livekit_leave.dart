part of 'livekit_cubit.dart';

/// Leaving a call, and taking everything down with it.
///
/// Split from joining because the two have opposite failure modes. A failed
/// join is reported to the person who pressed the button and can be retried; a
/// failed teardown leaves a room object, a listener and a key behind, and the
/// next join inherits them. That is why almost everything here is
/// unconditional and nothing here is retried.
mixin _LiveKitLeaveMixin on Cubit<LiveKitState>, _E2EEMixin {
  /// Guards [disconnect] against re-entering itself — see its doc comment.
  bool get _disconnecting;
  set _disconnecting(bool value);

  /// Implemented by the cubit and its other mixins.
  AppCubit get _appCubit;
  ScreenshareCubit? get _screenshareCubit;
  SoundShareCubit? get _soundShareCubit;
  SoundboardCubit? get _soundboardCubit;
  List<EventsListener<RoomEvent>> get _listeners;
  WatchResume get _watchResume;
  Future<void> _stopVoiceActivityMonitor();
  void _resetCaptureRevive();
  void _stopFollowingDeviceChanges();
  void _resetMicSilence();
  void _forgetMicHold();
  void _stopWatchingReconnect();
  void _resetSilentVoices();
  Future<void> _endRustWatch();
  CallSteps get _callSteps;
  void _forgetDmMediaKey();

  /// Disconnects from the current room.
  ///
  /// Runs at most once at a time. Clearing the selected channel below is the
  /// same signal `VoiceConnectionListener` listens on to leave a call, so this re-enters
  /// itself on every leave: the second call starts as soon as the first
  /// awaits, and both then tear down the same [Room].
  ///
  /// Said at once, taken down in turn ([CallSteps]): a join still connecting
  /// is made stale here and stands down by itself, and the room is taken down
  /// after it, so neither runs over the other.
  Future<void> disconnect() async {
    if (_disconnecting) return;
    _disconnecting = true;
    _callSteps.begin();
    try {
      if (_screenshareCubit?.state.isSharing == true) {
        await _screenshareCubit?.stopScreenShare();
      }
      // Same for a shared track: its connection outlives the call otherwise,
      // playing to a room the sharer has left.
      if (_soundShareCubit?.state.isSharing == true) {
        await _soundShareCubit?.stopSoundShare();
      }

      // A clip is played locally, so nothing about leaving the room stops
      // one that is halfway through — it would go on sounding in an empty
      // window. Not awaited: the leave should not wait on an airhorn.
      unawaited(_soundboardCubit?.silence() ?? Future<void>.value());

      unawaited(SoundService.instance.play(AppSound.presence, ending: true));
      _appCubit.setParticipants([]);
      _appCubit.setSelectedChannelId(null);
      // Nothing is coming back to a call that was left.
      _watchResume.clear();

      emit(
        state.copyWith(
          connectionState: LiveKitConnectionState.disconnected,
          clearChannelId: true,
          clearDmCall: true,
          clearFailure: true,
          participants: [],
          // Back to the saved choice, which the next call joins with: a mic
          // that would not open muted this call only (`_microphoneWouldNotOpen`).
          isMicEnabled: _appCubit.state.audioEnabled,
        ),
      );

      await _callSteps.run(() async {
        // A phone's call page is sliding away now, and the room is taken
        // down once it has gone. Closing it is native work on the phone's
        // main thread, which is the UI's: it waited 116 ms on libwebrtc in
        // the middle of the slide, which stuttered. The call is heard for
        // that half second more, under the leave cue.
        if (HostPlatform.isMobile && state.room != null) {
          await Future<void>.delayed(_pageSlide);
        }

        await _cleanupRoom();
        // Nothing left to hold the process up for.
        unawaited(CallForegroundService.callEnded());
        // The call's key ring goes with the call. Holding it would leave the
        // last channel's key in memory long after leaving, and would key the
        // next call with it if a load ever failed quietly. Nothing joins
        // meanwhile: a join pressed now runs after this.
        _clearE2EE();
        _keyring?.clear();
        _forgetDmMediaKey();
        emit(state.copyWith(clearRoom: true));
      });
    } finally {
      _disconnecting = false;
    }
  }

  /// How long a phone's page takes to slide away: Flutter's Android page
  /// transition (`FadeForwardsPageTransitionsBuilder`), which the shell's
  /// pages use. See [disconnect].
  static const _pageSlide = Duration(milliseconds: 450);

  /// Takes the room down, for a leave and for a rejoin alike. Not the call's
  /// foreground service: a rejoin keeps it, since Android refuses to start
  /// one again while Rift is out of sight. A leave ends it ([disconnect]), as
  /// does a join that failed (`_failJoin`).
  Future<void> _cleanupRoom() async {
    NoiseFilter.callEnded();

    // Claim the room and its listeners before the first await. Connecting and
    // disconnecting both land here, so two teardowns can otherwise overlap and
    // disconnect and dispose the same Room twice over.
    _resetCaptureRevive();
    _stopFollowingDeviceChanges();
    _forgetMicHold();
    _stopWatchingReconnect();
    _resetSilentVoices();
    // The mic closed before the silence lifts. Under push-to-talk with the
    // key up the track is live, kept quiet only by the silence, and the room
    // heard the open mic until the disconnect landed.
    state.room?.localParticipant
            ?.getTrackPublicationBySource(TrackSource.microphone)
            ?.track
            ?.mediaStreamTrack
            .enabled =
        false;
    _resetMicSilence();
    // The watch connection is this room's; the next room opens its own.
    unawaited(_endRustWatch());
    final room = state.room;
    if (room == null) {
      await _stopVoiceActivityMonitor();
      return;
    }
    emit(state.copyWith(clearRoom: true));
    final listeners = List.of(_listeners);
    _listeners.clear();

    await _stopVoiceActivityMonitor();

    try {
      if (room.connectionState == ConnectionState.connected ||
          room.connectionState == ConnectionState.connecting) {
        await room.disconnect();
      }
      for (final l in listeners) {
        try {
          await l.dispose();
        } catch (e) {
          HelperMethods.printDebug('Error disposing listener: $e');
        }
      }
      emit(state.copyWith(subscribedScreenshares: {}));
      await room.dispose();
    } catch (e) {
      HelperMethods.printDebug('Error during room cleanup: $e');
    }
  }
}
