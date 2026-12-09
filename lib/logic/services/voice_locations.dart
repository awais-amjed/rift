/// One `voice_roster` read: where everyone is, who has a screen up, and what
/// each of those shares says it shows, sealed (#24). [sharing] and [abouts]
/// are null from a server older than them, which is not the same as nobody
/// sharing.
typedef VoiceRosterRead = ({
  Map<String, String> locations,
  Set<String>? sharing,
  Map<String, String>? abouts,
});

/// One `here`: where [userId] says they are, and, from an app or SDK that
/// signs, when by the server's clock ([at]) and their signature ([sig]) over
/// it (`ClaimSignature.here`, `HereTrust`).
typedef HereDelta = ({
  String userId,
  String? channelId,
  bool sharing,
  String? about,
  int? at,
  String? sig,
});

/// Who is in which voice channel, and the wire format members tell each other
/// with.
///
/// Split out from presence on purpose. Presence answers *who is online* — a
/// fact that changes once per session and is worth the rationed event it costs
/// (Realtime allows one client five presence publishes per 30 seconds and kills
/// the channel on the sixth). *Where* someone is changes far too often for that
/// budget: people hop voice channels constantly. So location travels as a plain
/// broadcast, which has no per-client window, and presence is left to do the
/// one thing broadcast cannot — vanish on its own when a client dies.
///
/// That pairing is what [rosters] encodes: a location is only believed while
/// presence still vouches for the person it belongs to. A client that crashes
/// mid-call never gets to say it left, and doesn't need to.
///
/// Pure, so the merge rules can be tested without a socket. [VoiceBroadcast]
/// holds the socket and obeys them.
class VoiceLocations {
  VoiceLocations._();

  /// Broadcast topic and event. Bots say them too: both bot SDKs announce a
  /// join and a leave in this format (`voice_location` in each).
  static String topic(String serverId) => 'voice:$serverId';
  static const String event = 'here';
  static const int version = 1;

  /// [sharing] says they have a screen up, so the sidebar can offer to watch
  /// it from a call the reader is not in. Written only when true: a message
  /// without it — every bot's, and an older app's — means nothing is shared,
  /// which is what it always meant. Still version 1, since an older reader
  /// ignores a key it does not know.
  ///
  /// [about] is what the share shows, sealed under the channel's key (#24,
  /// `ShareAboutSeal`): written only beside `sharing`, and read only there.
  ///
  /// [at] and [sig] are the sender's signature over all of it
  /// (`ClaimSignature.here`, `WIRE.md` §9). Still version 1: an older reader
  /// ignores them, and an unsigned message is what an older app sends.
  static Map<String, dynamic> encode({
    required String userId,
    required String? channelId,
    bool sharing = false,
    String? about,
    int? at,
    String? sig,
  }) => {
    'v': version,
    'userId': userId,
    'channelId': channelId,
    if (sharing && channelId != null) 'sharing': true,
    if (sharing && channelId != null && about != null && about.isNotEmpty)
      'about': about,
    if (at != null && sig != null) 't': at,
    if (at != null && sig != null) 'sig': sig,
  };

  /// The longest sealed `about` kept (`ShareAboutSeal.maxLength`).
  static const int maxAboutLength = 12000;

  /// The longest user id and signature read. A user id is a UUID and a
  /// signature 88 characters of base64; anything far longer is not a `here`,
  /// and would only grow what a reader holds while it waits for a key.
  static const int maxIdLength = 64;
  static const int maxSigLength = 128;

  /// The delta in a broadcast [message], or null if it isn't one we understand.
  ///
  /// Realtime wraps what was sent in a `payload` key, and older brokers hand it
  /// over flat, so both shapes are accepted — the same unwrap the chat topics do.
  ///
  /// A null `channelId` is a real value — it means *left voice* — so "absent"
  /// and "null" have to stay distinguishable, hence the record rather than a
  /// bare string.
  static HereDelta? decode(Map<String, dynamic> message) {
    final payload = (message['payload'] ?? message) as Map<String, dynamic>?;
    if (payload == null) return null;
    if (payload['v'] != version) return null;
    final userId = payload['userId'];
    if (userId is! String || userId.isEmpty || userId.length > maxIdLength) {
      return null;
    }
    final sig = payload['sig'];
    if (sig is String && sig.length > maxSigLength) return null;
    final channelId = payload['channelId'];
    if (channelId != null && (channelId is! String || channelId.isEmpty)) {
      return null;
    }
    final sharing = channelId != null && payload['sharing'] == true;
    final about = payload['about'];
    return (
      userId: userId,
      channelId: channelId as String?,
      sharing: sharing,
      about:
          sharing &&
              about is String &&
              about.isNotEmpty &&
              about.length <= maxAboutLength
          ? about
          : null,
      at: payload['t'] is int ? payload['t'] as int : null,
      sig: sig is String ? sig : null,
    );
  }

  /// [current] with [userId]'s screen up or down. Leaving voice takes a
  /// share with it, whatever the message said.
  static Set<String> applySharing(
    Set<String> current, {
    required String userId,
    required String? channelId,
    required bool sharing,
  }) {
    final on = sharing && channelId != null;
    if (on == current.contains(userId)) return current;
    return on ? {...current, userId} : ({...current}..remove(userId));
  }

  /// [current] with [userId]'s sealed share description as a `here` said
  /// it: kept while they share and say one, gone otherwise.
  static Map<String, String> applyAbout(
    Map<String, String> current, {
    required String userId,
    required String? channelId,
    required bool sharing,
    required String? about,
  }) {
    final keep = sharing && channelId != null && about != null;
    if (keep && current[userId] == about) return current;
    if (!keep && !current.containsKey(userId)) return current;
    return keep ? {...current, userId: about} : ({...current}..remove(userId));
  }

  /// Folds the sharers a roster read reported into what we already have,
  /// the way [mergeSnapshot] folds the locations: anyone in [heard] spoke
  /// too recently for the read to know, so [current] decides for them.
  ///
  /// A null [snapshot] is a server from before the roster listed sharers. It
  /// knows nothing either way, so what the broadcasts said stands, for
  /// whoever the merged [locations] still place in a call.
  static Set<String> mergeSharing(
    Set<String>? snapshot, {
    required Set<String> current,
    required Set<String> heard,
    required Map<String, String> locations,
  }) {
    final next = <String>{
      for (final userId in snapshot ?? current)
        if (!heard.contains(userId)) userId,
      for (final userId in heard)
        if (current.contains(userId)) userId,
    };
    return {
      for (final userId in next)
        if (locations.containsKey(userId)) userId,
    };
  }

  /// The roster in a `voice_roster` answer's [data], or null without one.
  ///
  /// An `about` is kept only for someone `sharing` lists, and only as a
  /// string a broadcast's would be kept as ([decode]).
  static VoiceRosterRead? parseRoster(Object? data) {
    if (data is! Map) return null;
    final roster = data['roster'];
    if (roster is! Map) return null;
    final sharingList = data['sharing'];
    final sharing = sharingList is List
        ? sharingList.whereType<String>().toSet()
        : null;
    final about = data['about'];
    return (
      locations: {
        for (final entry in roster.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      },
      sharing: sharing,
      abouts: about is Map
          ? {
              for (final entry in about.entries)
                if (entry.key is String &&
                    (sharing?.contains(entry.key) ?? false) &&
                    entry.value is String &&
                    (entry.value as String).isNotEmpty &&
                    (entry.value as String).length <= maxAboutLength)
                  entry.key as String: entry.value as String,
            }
          : null,
    );
  }

  /// Folds the descriptions a roster read reported into what we already
  /// have, as [mergeSharing] folds the sharers: anyone in [heard] spoke too
  /// recently for the read to know, so [current] decides for them, and a
  /// null [snapshot] (an older server) leaves [current] standing. Only
  /// those still in [sharing] keep one.
  static Map<String, String> mergeAbouts(
    Map<String, String>? snapshot, {
    required Map<String, String> current,
    required Set<String> heard,
    required Set<String> sharing,
  }) {
    final next = <String, String>{
      for (final entry in (snapshot ?? current).entries)
        if (!heard.contains(entry.key)) entry.key: entry.value,
      for (final entry in current.entries)
        if (heard.contains(entry.key)) entry.key: entry.value,
    };
    return {
      for (final entry in next.entries)
        if (sharing.contains(entry.key)) entry.key: entry.value,
    };
  }

  /// [current] with [userId] moved to [channelId], or dropped when it's null.
  static Map<String, String> applyDelta(
    Map<String, String> current, {
    required String userId,
    required String? channelId,
  }) {
    final next = Map<String, String>.of(current);
    if (channelId == null) {
      next.remove(userId);
    } else {
      next[userId] = channelId;
    }
    return next;
  }

  /// How long someone's own word outranks a roster read.
  ///
  /// LiveKit counts a room's people at most every five seconds
  /// (`roomUpdateInterval`, v1.13), and `voice_roster` before console 1.9.0
  /// skipped a room it counted as empty: for up to five seconds after someone
  /// opened an empty channel, every read left them out. Verified Nov 21 2026:
  /// a read asked 0.6 s after the announcement came back without them, and
  /// the watching client drew the channel empty until they moved again.
  /// 1.9.0 asks every visible room; this stays for older servers, and for a
  /// read that was already on its way when someone moved.
  static const heardOutranksRead = Duration(seconds: 10);

  /// Who spoke recently enough that a read [asked] for then may not know it:
  /// [heardAt] holds when each person's last broadcast reached us, on the
  /// same clock as [asked].
  static Set<String> heardSince(
    Map<String, Duration> heardAt, {
    required Duration asked,
  }) => {
    for (final MapEntry(key: userId, value: at) in heardAt.entries)
      if (at >= asked - heardOutranksRead) userId,
  };

  /// Folds a freshly fetched [snapshot] into what we already have.
  ///
  /// [heard] is everyone whose own broadcast reached us while the snapshot was
  /// in flight, or shortly before it ([heardSince]). They win: the snapshot
  /// may not know they spoke, and applying it wholesale would drag them back
  /// to where they used to be. For everyone else the snapshot is the better
  /// answer — it came from LiveKit, which only lags behind a new word.
  static Map<String, String> mergeSnapshot(
    Map<String, String> snapshot, {
    required Map<String, String> current,
    required Set<String> heard,
  }) {
    final next = Map<String, String>.of(snapshot);
    for (final userId in heard) {
      final live = current[userId];
      if (live == null) {
        next.remove(userId);
      } else {
        next[userId] = live;
      }
    }
    return next;
  }

  /// Who left our call without a word: in [before] and gone from [after]
  /// (the people in our room, as user ids), while [locations] still says
  /// they are in [channelId].
  ///
  /// Anyone who announces a move is already elsewhere in [locations] by the
  /// time LiveKit drops them. Someone still placed here left silently: a bot
  /// on an SDK from before bots announced, which a roster read had put here
  /// and nothing would ever take away. Only a fresh roster read can.
  static Set<String> leftSilently({
    required Set<String> before,
    required Set<String> after,
    required Map<String, String> locations,
    required String channelId,
  }) => {
    for (final userId in before.difference(after))
      if (locations[userId] == channelId) userId,
  };

  /// Where to tell everyone we are, with the call in [channelId] (null out
  /// of one) and [connected] or still connecting, having last [said] it.
  ///
  /// A new channel waits for the room. Said as the join began, everyone drew
  /// us in the sidebar a moment before the call drew us in its grid: the
  /// token, the key and the connect were still to come, half a second or so
  /// on a distant server. The channel we are leaving is let go at once, so a
  /// move does not keep us there either (Oct 6 2026), and a join that fails
  /// was never said. The channel we already said stays said while we connect
  /// to it again — a region change, a connection coming back — or everyone
  /// would draw us leaving and coming back.
  static String? placeToSay({
    required String? channelId,
    required bool connected,
    required String? said,
  }) =>
      channelId != null && (connected || channelId == said) ? channelId : null;

  /// The per-channel rosters to draw, as user ids.
  ///
  /// Two filters, both load-bearing. Anyone presence doesn't list as [online]
  /// is dropped — that's how a client that died without saying goodbye leaves
  /// the channel list. And [excluding] takes out the local user, whose own
  /// channel is drawn from live LiveKit participants instead; without it we'd
  /// be listed twice in the call we're actually in.
  static Map<String, List<String>> rosters({
    required Map<String, String> locations,
    required Set<String> online,
    String? excluding,
  }) {
    final result = <String, List<String>>{};
    for (final entry in locations.entries) {
      if (entry.key == excluding || !online.contains(entry.key)) continue;
      result.putIfAbsent(entry.value, () => []).add(entry.key);
    }
    for (final ids in result.values) {
      ids.sort();
    }
    return result;
  }
}
