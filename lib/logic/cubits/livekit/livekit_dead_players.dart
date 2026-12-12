part of 'livekit_cubit.dart';

/// CS2's dead players (#27): what this computer says about you, what the
/// others say about themselves, and how loud that leaves each of them.
///
/// Each person's own Rift reports them, since CS2 tells a player about
/// nobody else. The report travels sealed on the data channel
/// ([DeadSignal]), and is sent again to everyone who joins once their
/// connection is up, so somebody arriving mid-round hears a dead player
/// lowered at once. Each report is kept by the connection that sent it and
/// goes when that connection leaves. What it does to a
/// voice is a factor beside the listener's own volume for that person
/// ([deadVolume]), applied with it in `_applyAudioSetting`: a mute is the
/// track held here, never an unsubscribe.
mixin _DeadPlayersMixin on Cubit<LiveKitState> {
  AppCubit get _appCubit;
  void _applyStoredSettings();
  void _syncParticipants();

  /// Says what this computer now knows of you in CS2: [reporting] while CS2
  /// is set up and running beside the call, [dead] while you are dead in a
  /// round being played. Sent to the call when it changes.
  void reportCs2({required bool reporting, required bool dead}) {
    final next = _selfReport(reporting: reporting, dead: dead);
    if (next == state.cs2Self) return;
    emit(state.copyWith(cs2Self: next));
    HelperMethods.printDebug(
      'Cs2: reporting ${next.reporting}, dead ${next.dead}',
    );
    _cs2Changed();
    unawaited(_publishCs2());
  }

  DeadReport _selfReport({required bool reporting, required bool dead}) {
    if (!reporting) return const DeadReport();
    final settings = _appCubit.state.deadPlayers;
    return DeadReport(
      reporting: true,
      dead: dead,
      lowerTo: settings.lowerMineTo,
    );
  }

  final DeadReportPacer _cs2Pacer = DeadReportPacer();
  Timer? _cs2PublishLater;

  /// The settings changed: your own "When I'm dead" goes out again, and
  /// everyone is heard by the new choice. Sent once the slider rests, not
  /// on every step of a drag.
  void _deadSettingsChanged() {
    final self = state.cs2Self;
    final next = _selfReport(reporting: self.reporting, dead: self.dead);
    if (next != self) {
      emit(state.copyWith(cs2Self: next));
      _cs2PublishLater?.cancel();
      _cs2PublishLater = Timer(const Duration(milliseconds: 300), () {
        if (!isClosed) unawaited(_publishCs2());
      });
    }
    _applyStoredSettings();
    // A ring follows whether you hear them, which this may have changed.
    _syncParticipants();
  }

  /// Somebody's report arrived, from their connection [identity].
  // Called from the other parts through their abstract declarations, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _hearCs2(String identity, DeadReport report) {
    final wait = _cs2Pacer.admit(identity, report, DateTime.now());
    if (wait == null) return _takeCs2(identity, report);
    if (wait == Duration.zero) return;
    Timer(wait, () {
      if (isClosed) return;
      final waited = _cs2Pacer.release(identity, DateTime.now());
      if (waited != null) _takeCs2(identity, waited);
    });
  }

  void _takeCs2(String identity, DeadReport report) {
    final reports = applyDeadReport(state.deadReports, identity, report);
    if (mapEquals(reports, state.deadReports)) return;
    emit(state.copyWith(deadReports: reports));
    _cs2Changed();
  }

  /// [identity] left the call: the report it sent goes with it.
  // Called from the other parts through their abstract declarations, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _forgetCs2(String identity) {
    _cs2Pacer.forget(identity);
    if (!state.deadReports.containsKey(identity)) return;
    emit(
      state.copyWith(
        deadReports: applyDeadReport(state.deadReports, identity, null),
      ),
    );
    _cs2Changed();
  }

  /// Joining a call afresh, or again: the reports heard before are dropped.
  // Called from the other parts through their abstract declarations, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _clearCs2Reports() {
    _cs2Pacer.clear();
    if (state.deadReports.isEmpty) return;
    emit(state.copyWith(deadReports: const {}));
    _cs2Changed();
  }

  /// [participant] joined, or their connection came up: they were not there
  /// for the last report. Sent once they can receive it ([joinerReady]).
  // Called from the other parts through their abstract declarations, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _tellJoinerCs2(Participant participant) {
    final identity = participant.identity;
    if (ParticipantIdentity.isShare(identity) ||
        ParticipantIdentity.isWatch(identity)) {
      return;
    }
    if (!joinerReady(participant.state)) return;
    if (!sendsToJoiner(state.cs2Self)) return;
    unawaited(_publishCs2(to: [identity]));
  }

  /// This connection is in the call: the others hear where you stand.
  // Called from the other parts through their abstract declarations, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _announceCs2() {
    if (!sendsToJoiner(state.cs2Self)) return;
    unawaited(_publishCs2());
  }

  void _cs2Changed() {
    _applyStoredSettings();
    _syncParticipants();
  }

  Future<void> _publishCs2({List<String>? to}) async {
    if (state.connectionState != LiveKitConnectionState.connected) return;
    final local = state.room?.localParticipant;
    if (local == null) return;
    try {
      await local.publishData(
        DeadSignal.encode(state.cs2Self),
        reliable: true,
        destinationIdentities: to,
        topic: DeadSignal.topic,
      );
    } catch (e) {
      HelperMethods.printDebug('Cs2: could not send the report – $e');
    }
  }

  /// How loud [participant]'s [publication] is for CS2's sake: a voice of
  /// someone dead, by the rule in [deadVolume]; anything else unchanged.
  // Called from the cubit and `_ParticipantMixin` through their abstract
  // declarations, which the unused-element check can't follow.
  // ignore: unused_element
  double _deadFactor(Participant participant, TrackPublication publication) {
    if (publication.source != TrackSource.microphone) return 1.0;
    final identity = participant.identity;
    if (ParticipantIdentity.isShare(identity)) return 1.0;
    return deadFactorOf(ParticipantIdentity.userIdOf(identity));
  }

  /// How loud [userId]'s voice is for CS2's sake, by the rule in
  /// [deadVolume]: 1 while they are alive or not playing. Their speaking
  /// ring and their soundboard follow it too.
  double deadFactorOf(String userId) {
    final report = deadReportOf(state.deadReports, userId);
    if (report == null) return 1.0;
    return deadVolume(
      listener: _appCubit.state.deadPlayers,
      senderId: userId,
      senderLowerTo: report.lowerTo,
      senderDead: report.dead,
      listenerDead: state.cs2Self.dead,
      listenerPlaying: state.cs2Self.reporting,
    );
  }
}
