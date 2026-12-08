part of 'channel_presence_cubit.dart';

/// The one picture the UI reads, joined from the two transports: who
/// presence says is online, and where the voice broadcast says they are.
extension _PresencePicture on ChannelPresenceCubit {
  /// The state to emit now. Also moves what the picture keeps between
  /// emits: when each occupied channel's call started, and whether the
  /// voice roster has been read.
  ChannelPresenceState _picture() {
    // Mid-rebuild there are no locations to read, and treating that as every
    // channel emptying would restart every timer.
    if (_voice != null) {
      // Our own place comes from our own call, never from the locations: a
      // roster can seed us somewhere a previous session of ours died, and
      // our own "nowhere" goes to everyone else, not back to us.
      final occupied = {
        for (final entry in VoiceLocations.rosters(
          locations: _voice!.locations,
          online: _online,
          excluding: _server?.user?.id,
        ).entries)
          if (entry.value.isNotEmpty) entry.key,
        ?_ownChannel,
      };
      _starts = _starts.update(occupied, SteadyClock.now());
    }
    final byChannel = VoiceLocations.rosters(
      locations: _voice?.locations ?? const {},
      online: _online,
      // Our own channel is drawn from live LiveKit participants; without this
      // we'd be listed twice in the call we're actually in.
      excluding: _server?.user?.id,
    );

    if (_voice?.rosterRead ?? false) _rosterRead = true;

    final sharing = _voice?.sharing ?? const <String>{};
    final sealedAbouts = _voice?.abouts ?? const <String, String>{};
    final abouts = <String, String>{};
    final rosters = <String, List<PresenceUser>>{};
    for (final entry in byChannel.entries) {
      rosters[entry.key] = [
        for (final userId in entry.value)
          if (_names[userId] case final name?)
            PresenceUser(
              userId: userId,
              displayName: name,
              isSharingScreen: sharing.contains(userId),
            ),
      ]..sort((a, b) => a.displayName.compareTo(b.displayName));
      for (final user in rosters[entry.key]!) {
        if (sealedAbouts[user.userId] case final about?) {
          abouts[user.userId] = about;
        }
      }
    }

    return ChannelPresenceState(
      channelPresence: rosters,
      onlineUserIds: _online,
      callStartedAt: _starts.started,
      regionLoad: _regionLoad,
      onlineKnown: _onlineKnown,
      voiceKnown: _onlineKnown && _rosterRead,
      abouts: abouts,
      playing: _playingById,
    );
  }
}
