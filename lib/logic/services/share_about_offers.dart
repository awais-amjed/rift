import '../../data/participant_identity.dart';
import '../cubits/channel_presence/channel_presence_cubit.dart';
import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/share_about/share_about_cubit.dart';

/// Where each member's share text is read for one server (#24), as
/// `ShareAboutCubit` is fed it.
class ShareAboutOffers {
  const ShareAboutOffers._();

  /// The call's, when the call is on [serverId]: each person in it, with
  /// the text their connections carry. A person carrying none is offered an
  /// empty text, so the voice list cannot speak for them: anybody on the
  /// server may send a `here` broadcast naming somebody else.
  static Map<String, ShareAboutOffer> ofCall(
    LiveKitState state, {
    required String serverId,
  }) {
    final channelId = state.currentChannelId;
    if (state.callServerId != serverId ||
        state.dmCall != null ||
        channelId == null) {
      return const {};
    }
    return {
      for (final participant in state.participants)
        ParticipantIdentity.userIdOf(participant.identity): (
          channelId: channelId,
          sealed: '',
        ),
      for (final MapEntry(key: identity, value: sealed)
          in state.shareAbouts.entries)
        ParticipantIdentity.userIdOf(identity): (
          channelId: channelId,
          sealed: sealed,
        ),
    };
  }

  /// The voice list's, for every channel: what each sharer's broadcast
  /// carried.
  static Map<String, ShareAboutOffer> ofList(ChannelPresenceState state) => {
    for (final MapEntry(key: userId, value: sealed) in state.abouts.entries)
      if (state.channelOf(userId) case final channelId?)
        userId: (channelId: channelId, sealed: sealed),
  };
}
