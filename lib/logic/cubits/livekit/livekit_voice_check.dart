part of 'livekit_cubit.dart';

/// What the log says about other people's voices, for a bug report.
///
/// One person nobody else has trouble with goes silent for one listener
/// until that listener rejoins (reported Dec 6 2026 from Linux, and by a
/// tester before). Their mic was still subscribed when the call was left,
/// and nothing in the log said whether its frames were arriving, decrypting
/// or switched off here. A voice that stops decrypting is logged as it
/// happens, a hold as it is put on or lifted, and a report sent from a call
/// writes every remote voice's state first ([logVoiceReception]).
mixin _VoiceCheckMixin on Cubit<LiveKitState> {
  AppCubit get _appCubit;

  /// The last state each remote audio track's frame cryptor reported.
  final Expando<E2EEState> _voiceDecryption = Expando('voice decryption');

  // Called from `_RoomEventsMixin` through its abstract declaration, which
  // the unused-element check can't follow.
  // ignore: unused_element
  void _noteVoiceDecryption(TrackE2EEStateEvent e) {
    if (e.participant is! RemoteParticipant) return;
    if (e.publication.kind != TrackType.AUDIO) return;
    final track = e.publication.track;
    if (track == null) return;
    final before = _voiceDecryption[track];
    _voiceDecryption[track] = e.state;
    if (before == e.state) return;
    final ok = e.state == E2EEState.kOk || e.state == E2EEState.kNew;
    final wasOk =
        before == null || before == E2EEState.kOk || before == E2EEState.kNew;
    if (ok && wasOk) return;
    HelperMethods.printDebug(
      '[LiveKit] audio from ${e.participant.identity} '
      '(${e.publication.source.name}): decryption ${e.state.name}',
    );
  }

  // ignore: unused_element
  void _noteSubscriptionFailed(TrackSubscriptionExceptionEvent e) {
    HelperMethods.printDebug(
      '[LiveKit] could not subscribe to ${e.sid} from '
      '${e.participant?.identity}: ${e.reason.name}',
    );
  }

  /// Writes each remote voice's state to the log, reading its receiver twice
  /// a second apart so the log says whether frames are still arriving.
  /// Does nothing outside a call.
  Future<void> logVoiceReception() async {
    final room = state.room;
    if (room == null ||
        state.connectionState != LiveKitConnectionState.connected) {
      return;
    }
    final pubs = [
      for (final p in room.remoteParticipants.values)
        for (final pub in p.audioTrackPublications) (p, pub),
    ];
    HelperMethods.printDebug(
      '[Voice check] ${pubs.length} remote audio tracks, '
      'deafened ${state.isDeafenedEffective}',
    );
    Future<List<VoiceInbound?>> read() =>
        Future.wait([for (final (_, pub) in pubs) _inbound(pub)]);
    final before = await read();
    await Future<void>.delayed(const Duration(seconds: 1));
    final after = await read();
    final app = _appCubit.state;
    for (var i = 0; i < pubs.length; i++) {
      final (participant, pub) = pubs[i];
      final track = pub.track;
      final setting = app.settingFor(
        ParticipantIdentity.settingsKeyOf(
          participant.identity,
          screenAudio: pub.source == TrackSource.screenShareAudio,
          localIdentity: room.localParticipant?.identity,
        ),
      );
      final check = VoiceCheck(
        identity: participant.identity,
        source: pub.source.name,
        subscribed: pub.subscribed,
        sendingAsked: pub.enabled,
        playing: track?.mediaStreamTrack.enabled,
        mutedByThem: pub.muted,
        decryption: track == null ? null : _voiceDecryption[track]?.name,
        mutedHere: setting.muted,
        volume: setting.volume,
        before: before[i],
        after: after[i],
      );
      HelperMethods.printDebug(check.describe());
    }
  }

  Future<VoiceInbound?> _inbound(RemoteTrackPublication pub) async {
    final receiver = pub.track?.receiver;
    if (receiver == null) return null;
    try {
      return VoiceInbound.from(await receiver.getStats());
    } catch (_) {
      return null;
    }
  }
}
