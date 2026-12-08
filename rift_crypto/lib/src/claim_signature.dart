/// What a member signs when they say something about themselves that nothing
/// else can vouch for (`WIRE.md` §9): the game they are playing, in their
/// presence entry, and where they are in voice, in each `here` broadcast.
///
/// Realtime lets any member put any user id on a presence entry or a
/// broadcast, so without these anybody could put a game, a call or a share
/// description under somebody else's name. Both are signed with the member's
/// sign-in key for the server — the key their messages are signed with — and
/// both name the server, because one key may serve several servers on a host.
///
/// Joined with `:` like a message's payload (`WIRE.md` §3). The free text goes
/// last, so a `:` inside it cannot move a field. Times are milliseconds since
/// the epoch by the *server's* clock, so a device whose own clock is wrong
/// still signs a time everybody else accepts.
abstract final class ClaimSignature {
  /// The game [userId] is playing on [serverId], as of [at].
  static String playing({
    required String serverId,
    required String userId,
    required int at,
    required String game,
  }) => 'playing:v1:$serverId:$userId:$at:$game';

  /// Where [userId] is in voice on [serverId], as of [at]. Sharing only counts
  /// in a channel, the same rule `here` itself follows.
  static String here({
    required String serverId,
    required String userId,
    required int at,
    required String? channelId,
    required bool sharing,
    required String? about,
  }) =>
      'here:v1:$serverId:$userId:$at:${channelId ?? ''}:'
      '${sharing && channelId != null ? 1 : 0}:${about ?? ''}';
}
