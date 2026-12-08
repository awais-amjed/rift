part of 'livekit_cubit.dart';

/// The toast for somebody in [name]'s place starting a share in your call,
/// saying what it shows when the share said and this device could open it
/// (#24).
Notice shareStartedNotice({required String name, required ShareAbout? about}) =>
    Notice.info(
      '$name started sharing',
      about == null
          ? 'Their screen'
          : about.sound
          ? '${about.words} · With sound'
          : about.words,
    );

/// "Ada started sharing — Playing Counter-Strike 2" when somebody in this
/// call starts a screen share (#24). Until then only a sound said so.
///
/// The description arrives a moment after the share does: the sharer works
/// it out once the share is up, and a desktop share's connection is told it
/// after it joins. So this waits up to [_aboutWait] for it, and says what it
/// can if none comes. Opened with the call's own ring
/// ([_E2EEMixin.callKeyAt]), which needs no server.
mixin _ShareStartedMixin on Cubit<LiveKitState> {
  CryptoRepository get _crypto;
  bool _isOwnShare(String identity);
  Uint8List? callKeyAt(String channelId, int version);

  static const _aboutWait = Duration(seconds: 2);
  static const _aboutStep = Duration(milliseconds: 200);

  Future<void> _sayShareStarted(Participant participant) async {
    if (participant is LocalParticipant || _isOwnShare(participant.identity)) {
      return;
    }
    final channelId = state.currentChannelId;
    final userId = ParticipantIdentity.userIdOf(participant.identity);
    final waitUntil = DateTime.now().add(_aboutWait);
    ShareAbout? about;
    while (true) {
      final sealed = participant.attributes[VoiceAttributes.aboutKey];
      if (sealed != null && sealed.isNotEmpty) {
        if (channelId != null && state.dmCall == null) {
          about = await ShareAboutSeal.openFor(
            _crypto,
            sealed: sealed,
            userId: userId,
            keyFor: (version) => callKeyAt(channelId, version),
          );
        }
        break;
      }
      if (DateTime.now().isAfter(waitUntil)) break;
      await Future<void>.delayed(_aboutStep);
      if (isClosed || state.currentChannelId != channelId) return;
    }
    if (isClosed || state.currentChannelId != channelId) return;
    final name = participant.name.trim();
    emit(
      state.copyWith(
        notice: shareStartedNotice(
          name: name.isEmpty ? 'Someone' : name,
          about: about,
        ),
      ),
    );
  }
}
