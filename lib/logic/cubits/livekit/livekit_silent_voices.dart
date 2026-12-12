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
/// while it is still wrong, rejoins, and says so with a button to send the
/// report.
///
/// Only voices this listener means to hear are read: not while deafened,
/// not one held, muted here or turned all the way down, and never a stream's
/// sound. The reads cost a stats call per voice speaking, and none while
/// nobody is.
mixin _SilentVoicesMixin on Cubit<LiveKitState> {
  Future<void> retryConnection();
  Future<void> logVoiceReception();

  final SilentVoiceWatch _silentVoices = SilentVoiceWatch();
  Timer? _silentVoiceTimer;
  bool _readingSilentVoices = false;

  /// When this last joined again over a silent voice.
  DateTime? _lastSilentVoiceRejoin;

  /// Whether the wait after that rejoin has been logged: a voice still
  /// silent trips every few seconds until the wait is over.
  bool _saidWaiting = false;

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

  /// A new connection, or none: every voice starts over.
  // ignore: unused_element
  void _resetSilentVoices() {
    _silentVoiceTimer?.cancel();
    _silentVoiceTimer = null;
    _silentVoices.clear();
  }

  Future<void> _readSilentVoices() async {
    if (_readingSilentVoices) return;
    final room = state.room;
    if (room == null ||
        state.connectionState != LiveKitConnectionState.connected) {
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
      final now = DateTime.now();
      for (final (participant, pub) in voices) {
        final track = pub.track!;
        if (_silenceForTest) {
          await rtc.Helper.setVolume(0, track.mediaStreamTrack);
        }
        final List<rtc.StatsReport> reports;
        try {
          reports = await track.receiver!.getStats();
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
          await _cannotHear(participant, pub);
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

  Future<void> _cannotHear(
    RemoteParticipant participant,
    RemoteTrackPublication pub,
  ) async {
    final now = DateTime.now();
    final last = _lastSilentVoiceRejoin;
    if (last != null && now.difference(last) < K.silentVoiceRejoinGap) {
      // Said once in full already, at the rejoin. Counted afresh, a voice
      // still silent once the gap is over joins the call again then.
      if (!_saidWaiting) {
        _saidWaiting = true;
        HelperMethods.printDebug(
          '[Voice check] still cannot hear ${participant.identity}; joined '
          'again ${now.difference(last).inSeconds} s ago, so not until '
          '${K.silentVoiceRejoinGap.inMinutes} min after that',
        );
      }
      _silentVoices.rearm(pub.sid);
      return;
    }
    HelperMethods.printDebug(
      '[Voice check] cannot hear ${participant.identity}: the server says '
      'they are speaking, and nothing of theirs played here for '
      '${_silentVoices.ticksToTrip} s',
    );
    await _logAudioReceivers();
    await logVoiceReception();
    if (state.room == null) return;
    _lastSilentVoiceRejoin = now;
    _saidWaiting = false;
    final name = participant.name.trim().isNotEmpty
        ? participant.name.trim()
        : 'someone';
    HelperMethods.printDebug('[Voice check] joining the call again');
    await retryConnection();
    if (isClosed) return;
    emit(
      state.copyWith(
        notice: Notice.info(
          'Reconnected',
          "You couldn't hear $name, so Rift reconnected the call.",
          duration: K.silentVoiceNoticeTime,
          action: NoticeAction.report,
        ),
      ),
    );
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
