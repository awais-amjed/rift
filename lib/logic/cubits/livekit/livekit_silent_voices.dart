part of 'livekit_cubit.dart';

/// Catches a voice the server hears and this listener does not, as it
/// happens, and joins the call again.
///
/// Twice in December 2026 somebody who joined a call could not be heard by
/// the people already in it, until each of those listeners rejoined; their
/// own rejoins changed nothing. The server's log showed their voice arriving,
/// and a report sent afterwards described the call after the rejoin had
/// fixed it. So while the server says somebody is speaking, their receiver is
/// read once a second ([SilentVoiceWatch]). A few seconds of their talking
/// with nothing of it played here writes the full voice check to the log,
/// while it is still wrong, rejoins ([SilentVoiceRejoins] says how often),
/// and says so with a button to send the report.
///
/// Only voices this listener means to hear are read: not while deafened,
/// not one held, muted here or turned all the way down, and never a stream's
/// sound. Nothing is judged while this listener's own connection is down or
/// coming back: the server's word that someone is speaking is then stale,
/// and their silence is the network's. LiveKit's reconnect deals with that.
/// The reads cost a stats call per voice speaking, and none while nobody is.
mixin _SilentVoicesMixin on Cubit<LiveKitState> {
  Future<void> retryConnection();
  Future<void> logVoiceReception();

  /// Implemented by `_RoomEventsMixin`: set while LiveKit reconnects.
  Timer? get _reconnectStall;

  final SilentVoiceWatch _silentVoices = SilentVoiceWatch();
  final SilentVoiceRejoins _silentRejoins = SilentVoiceRejoins();
  Timer? _silentVoiceTimer;
  bool _readingSilentVoices = false;

  /// What the subscriber connection had taken in at the last reading. A
  /// voice can only be told silent while this still grows: frozen, it is
  /// this listener's network that went, not one voice.
  int? _subscriberBytes;

  /// Whether the current wait, or giving up, has been logged: a voice still
  /// silent trips every few seconds.
  bool _saidHolding = false;

  /// Below this a voice is turned down too far to tell its silence from the
  /// volume: `CallVolume` cubes the slider, so 0.05 is the slider at about
  /// 37%, 26 dB down.
  static const double _quietestRead = 0.05;

  /// Built with `--dart-define=RIFT_TEST_SILENT_VOICES=true`, every voice
  /// read plays nothing, with all else about it as usual: the failure this
  /// catches, made on purpose to drive it (`TESTING.md`). A constant, so
  /// any other build leaves it out.
  static const bool _silenceForTest = bool.fromEnvironment(
    'RIFT_TEST_SILENT_VOICES',
  );

  /// The server's list of who is speaking changed: start reading while
  /// somebody else is.
  // Called from `_RoomEventsMixin` through its abstract declaration, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _noteSpeakers() {
    if (_silentVoiceTimer != null) return;
    final room = state.room;
    if (room == null) return;
    if (!room.remoteParticipants.values.any((p) => p.isSpeaking)) return;
    _silentVoiceTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_readSilentVoices()),
    );
  }

  /// A new connection, none, or one coming back: every voice starts over,
  /// with its grace again.
  // ignore: unused_element
  void _resetSilentVoices() {
    _silentVoiceTimer?.cancel();
    _silentVoiceTimer = null;
    _silentVoices.clear();
    _subscriberBytes = null;
  }

  Future<void> _readSilentVoices() async {
    if (_readingSilentVoices) return;
    final room = state.room;
    if (room == null ||
        state.connectionState != LiveKitConnectionState.connected ||
        room.connectionState != ConnectionState.connected ||
        _reconnectStall != null) {
      return _resetSilentVoices();
    }
    final voices = <(RemoteParticipant, RemoteTrackPublication)>[];
    final live = <String>{};
    var anyoneSpeaking = false;
    for (final p in room.remoteParticipants.values) {
      final identity = p.identity;
      if (ParticipantIdentity.isScreenshare(identity) ||
          ParticipantIdentity.isWatch(identity) ||
          ParticipantIdentity.isSoundShare(identity)) {
        continue;
      }
      final pub = p.getTrackPublicationBySource(TrackSource.microphone);
      if (pub is! RemoteTrackPublication) continue;
      live.add(pub.sid);
      if (!p.isSpeaking) continue;
      anyoneSpeaking = true;
      if (_meansToHear(pub)) voices.add((p, pub));
    }
    _silentVoices.keepOnly(live);
    if (!anyoneSpeaking) {
      _silentVoiceTimer?.cancel();
      _silentVoiceTimer = null;
      return;
    }
    if (state.isDeafenedEffective || voices.isEmpty) return;
    _readingSilentVoices = true;
    try {
      if (!await _connectionStillTakingIn(room)) {
        _silentVoices.clear();
        return;
      }
      final now = DateTime.now();
      for (final (participant, pub) in voices) {
        // Read again: what was awaited above may have taken it away.
        final track = pub.track;
        final receiver = track?.receiver;
        if (track == null || receiver == null) continue;
        if (!identical(state.room, room)) return;
        if (_silenceForTest) {
          await rtc.Helper.setVolume(0, track.mediaStreamTrack);
        }
        final List<rtc.StatsReport> reports;
        try {
          reports = await receiver.getStats();
        } catch (_) {
          // Nothing read is nothing known: no reading at all.
          continue;
        }
        final inbound = VoiceInbound.from(reports);
        // A platform that does not report what was played cannot be judged.
        if (inbound != null && inbound.energy == null) continue;
        final tripped = _silentVoices.speaking(
          pub.sid,
          now: now,
          energy: inbound?.energy,
          gain: _volumeSet[track.mediaStreamTrack] ?? 1.0,
        );
        if (tripped) {
          await _cannotHear(room, participant, pub);
          return;
        }
      }
    } finally {
      _readingSilentVoices = false;
    }
  }

  bool _meansToHear(RemoteTrackPublication pub) {
    final track = pub.track;
    if (!pub.subscribed || !pub.enabled || track == null) return false;
    if (track.receiver == null) return false;
    if (!track.mediaStreamTrack.enabled) return false;
    return (_volumeSet[track.mediaStreamTrack] ?? 1.0) >= _quietestRead;
  }

  /// Whether the subscriber connection took anything in since the last
  /// reading. False the first time, and wherever it cannot be read: nothing
  /// is judged without knowing this listener's own connection is alive.
  Future<bool> _connectionStillTakingIn(Room room) async {
    // The subscriber connection is the SDK's own; the call stats and the
    // receiver check read it the same way.
    // ignore: invalid_use_of_internal_member
    final pc = room.engine.subscriber?.pc;
    if (pc == null) return false;
    final int? bytes;
    try {
      bytes = SubscriberIntake.bytesFrom(await pc.getStats());
    } catch (_) {
      return false;
    }
    final before = _subscriberBytes;
    _subscriberBytes = bytes;
    return bytes != null && before != null && bytes > before;
  }

  Future<void> _cannotHear(
    Room room,
    RemoteParticipant participant,
    RemoteTrackPublication pub,
  ) async {
    final now = DateTime.now();
    final decision = _silentRejoins.decide(now);
    if (decision != SilentVoiceRejoin.rejoin) {
      // Said in full at the rejoin. Counted afresh, a voice still silent
      // once a rejoin is allowed again sets one off then.
      _silentVoices.rearm(pub.sid);
      if (_saidHolding) return;
      _saidHolding = true;
      final giveUp = decision == SilentVoiceRejoin.giveUp;
      HelperMethods.printDebug(
        giveUp
            ? '[Voice check] still cannot hear ${participant.identity} after '
                  '${_silentRejoins.most} rejoins; not joining again for now'
            : '[Voice check] still cannot hear ${participant.identity}; '
                  'joined again moments ago, so not yet',
      );
      if (giveUp) {
        emit(
          state.copyWith(
            notice: Notice.info(
              "Can't hear ${_nameOf(participant)}",
              "Reconnecting didn't help.",
              duration: K.silentVoiceNoticeTime,
              action: NoticeAction.report,
            ),
          ),
        );
      }
      return;
    }
    HelperMethods.printDebug(
      '[Voice check] cannot hear ${participant.identity}: the server says '
      'they are speaking, and nothing of theirs played here for '
      '${_silentVoices.ticksToTrip} s',
    );
    await _logAudioReceivers();
    await logVoiceReception();
    // The call may have moved on during that second: another channel's
    // call is not the one to rejoin.
    if (isClosed || !identical(state.room, room)) return;
    _silentRejoins.rejoined(now);
    _saidHolding = false;
    HelperMethods.printDebug('[Voice check] joining the call again');
    await retryConnection();
    if (isClosed || state.connectionState != LiveKitConnectionState.connected) {
      return;
    }
    emit(
      state.copyWith(
        notice: Notice.info(
          'Reconnected',
          "You couldn't hear ${_nameOf(participant)}, so Rift reconnected "
              'the call.',
          duration: K.silentVoiceNoticeTime,
          action: NoticeAction.report,
        ),
      ),
    );
  }

  String _nameOf(Participant participant) {
    final name = participant.name.trim();
    return name.isNotEmpty ? name : 'someone';
  }

  /// Each audio receiver on the subscriber connection, by id and track: two
  /// sharing an id is how a voice was lost before (`_checkReceivers`).
  Future<void> _logAudioReceivers() async {
    if (kIsWeb) return;
    // ignore: invalid_use_of_internal_member
    final pc = state.room?.engine.subscriber?.pc;
    if (pc == null) return;
    try {
      final receivers = await pc.getReceivers();
      final audio = [
        for (final r in receivers)
          if (r.track?.kind == 'audio')
            '${r.receiverId} (track ${r.track?.id}, '
                '${r.track?.enabled == true ? 'on' : 'off'})',
      ];
      HelperMethods.printDebug(
        '[Voice check] ${audio.length} audio receivers: ${audio.join(', ')}',
      );
    } catch (e) {
      HelperMethods.printDebug('[Voice check] receivers unread: $e');
    }
  }
}
