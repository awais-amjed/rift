part of 'central_dm_repository.dart';

/// The central friends graph: who you are friends with, who is waiting on an
/// answer, and who you have shut out.
///
/// Every one of these is an RPC rather than a table write, and that is the
/// design rather than a convenience. There is no
/// INSERT, UPDATE or DELETE grant on `friendships` or `blocks` at all, because
/// each change carries a rule with it — a request may not be accepted by the
/// person who sent it, a block has to tear the friendship down with it — and a
/// rule spelled in a policy has to be re-derived by every policy that reads the
/// table afterwards.
mixin _CentralDmFriendsMixin {
  SupabaseClient get _client;

  /// Errors these RPCs raise by name, so a caller can tell "you blocked them"
  /// from "the network is down" without matching on prose.
  static const _codes = [
    'blocked',
    'cannot_friend_self',
    'cannot_block_self',
    'no_pending_request',
    'no_such_user',
    'not_your_request',
    'recipient_has_no_profile',
    'sender_has_no_profile',
  ];

  /// How many people are in each part of the graph.
  ///
  /// Small enough to be eager, which is the whole reason the rows are not: this
  /// feeds the rail badge and the three tab labels, and those are on screen
  /// before anybody has clicked a tab.
  Future<APIResponse> friendCounts() async {
    try {
      final row = (await _client.rpc('friend_counts') as Map)
          .cast<String, dynamic>();
      int at(String key) => (row[key] as num?)?.toInt() ?? 0;
      return APIResponse.success((
        friends: at('friends'),
        incoming: at('incoming'),
        outgoing: at('outgoing'),
        blocked: at('blocked'),
      ));
    } catch (e) {
      return CentralFailure.response(e);
    }
  }

  /// Where the caller stands with one person, asked of the server.
  ///
  /// The buckets answer this for everybody in a loaded tab, and that is the
  /// right answer almost everywhere. It is the wrong one directly after an
  /// action: every change drops the loaded pages (see [FriendBuckets]), so
  /// the moment somebody accepts a request the only page that mentioned them
  /// is gone and the graph can no longer say what happened. One row, asked by
  /// id, is what a profile needs to redraw itself.
  ///
  /// Null when central could not be asked. A profile reads that as
  /// [FriendshipState.none]: it decides which buttons a dialog offers, and
  /// the server refuses everything the standing does not allow anyway. The
  /// open conversation keeps its last answer instead, since "not friends"
  /// takes its composer away.
  Future<FriendshipState?> friendshipState(String peerId) async {
    try {
      final raw = await _client.rpc(
        'friendship_state',
        params: {'p_other': peerId},
      );
      return FriendshipState.parse(raw);
    } catch (_) {
      return null;
    }
  }

  /// One page of one tab, fetched when that tab is opened.
  ///
  /// [after] is the previous page's last handle. Keyset on the handle alone,
  /// because a handle is unique and so is a total order by itself — unlike the
  /// member roster's display name, whose cursor needs an id alongside it.
  Future<APIResponse> friendBucket(
    FriendBucket bucket, {
    String? after,
    int limit = 30,
  }) async {
    try {
      final result =
          (await _client.rpc(
                    'friend_bucket',
                    params: {
                      'p_bucket': bucket.wire,
                      'p_after': after,
                      'p_limit': limit,
                    },
                  )
                  as Map)
              .cast<String, dynamic>();

      final state = switch (bucket) {
        FriendBucket.friends => FriendshipState.friends,
        FriendBucket.incoming => FriendshipState.incoming,
        FriendBucket.outgoing => FriendshipState.outgoing,
        FriendBucket.blocked => FriendshipState.blocked,
      };
      return APIResponse.success(
        Paged<Friend>(
          items: [
            for (final row in (result['rows'] as List? ?? const []))
              Friend.fromJson(
                (row as Map).cast<String, dynamic>(),
                state: state,
              ),
          ],
          hasMore: result['has_more'] == true,
        ),
      );
    } catch (e) {
      return CentralFailure.response(e);
    }
  }

  /// Your own friends whose handle contains [query], one page at a time —
  /// the way to start a conversation with somebody among hundreds without
  /// scrolling the whole tab for them.
  ///
  /// Only ever friends: central's `search_friends` reads accepted friendships
  /// of the caller and nothing else, so it cannot be used to learn whether
  /// anybody else has an account. The match is literal (`_` and `%` are
  /// letters), case-free, and ignores a leading `@`. Paged on the handle like
  /// [friendBucket], [after] being the last one shown.
  Future<APIResponse> searchFriends(
    String query, {
    String? after,
    int limit = 30,
  }) async {
    try {
      final result =
          (await _client.rpc(
                    'search_friends',
                    params: {
                      'p_query': query,
                      'p_after': after,
                      'p_limit': limit,
                    },
                  )
                  as Map)
              .cast<String, dynamic>();
      return APIResponse.success(
        Paged<Friend>(
          items: [
            for (final row in (result['rows'] as List? ?? const []))
              Friend.fromJson(
                (row as Map).cast<String, dynamic>(),
                state: FriendshipState.friends,
              ),
          ],
          hasMore: result['has_more'] == true,
        ),
      );
    } catch (e) {
      return CentralFailure.response(e);
    }
  }

  /// Ask somebody to be friends. Idempotent, and it collapses the crossing
  /// case: asking somebody who has already asked you accepts instead. Answers
  /// the resulting state.
  ///
  /// By id, so its callers are the places one is already to hand — a
  /// conversation you used to have, somebody you unfriended. A handle goes
  /// through [requestFriendByHandle] instead.
  Future<APIResponse> requestFriend(String userId) =>
      _call('friend_request', {'p_user': userId});

  /// The only way a handle becomes a person on central.
  ///
  /// It resolves and asks in one statement, and that is the design rather than
  /// a shortcut. A `find_user(handle)` that merely answered with an id would be
  /// a cheap, silent, repeatable oracle over the whole membership — the
  /// enumeration the directory policy removed, minus the typing. Here the answer *is*
  /// the request: every successful lookup lands in somebody's Pending list,
  /// under the caller's handle, where it can be declined or blocked.
  ///
  /// Answers `(handle:, state:)` — the handle as the server spells it, and
  /// where the pair now stands, which is `outgoing` normally and `friends` when
  /// the request crossed one of theirs.
  ///
  /// The two refusals are different on purpose. `no_such_user` covers a handle
  /// nobody owns, a handle that could never be valid, **and** one whose owner
  /// has blocked the caller — the third has to be indistinguishable from the
  /// first. `blocked` means the caller blocked *them*, which is their own
  /// decision and one they can undo, so it is said plainly.
  Future<APIResponse> requestFriendByHandle(String handle) async {
    try {
      final result = await _client.rpc(
        'friend_request_by_handle',
        params: {'p_handle': handle},
      );
      final row = (result as Map).cast<String, dynamic>();
      return APIResponse.success((
        handle: row['handle'] as String? ?? handle,
        state: FriendshipState.parse(row['state']),
      ));
    } on PostgrestException catch (e) {
      return _rpcFailure(e, _codes);
    } catch (e) {
      return CentralFailure.response(e);
    }
  }

  /// Accept or decline something *they* asked for.
  ///
  /// Declining removes the request and nothing else. A request arrives empty,
  /// so there is nothing of theirs to throw away, and any conversation the two
  /// already had is older than the request and not its to erase.
  Future<APIResponse> respondToRequest({
    required String userId,
    required bool accept,
  }) => _call('respond_friend_request', {'p_user': userId, 'p_accept': accept});

  /// Ends the relationship in either state — unfriending a friend, or
  /// withdrawing a request. The conversation survives: it is not something one
  /// of two people gets to erase from the other.
  Future<APIResponse> unfriend(String userId) =>
      _call('unfriend', {'p_user': userId});

  Future<APIResponse> blockUser(String userId) =>
      _call('block_user', {'p_user': userId});

  Future<APIResponse> unblockUser(String userId) =>
      _call('unblock_user', {'p_user': userId});

  /// Every one of these answers a state string; this is the one place that
  /// turns it into a [FriendshipState].
  Future<APIResponse> _call(String rpc, Map<String, dynamic> params) async {
    try {
      final result = await _client.rpc(rpc, params: params);
      return APIResponse.success(FriendshipState.parse(result));
    } on PostgrestException catch (e) {
      return _rpcFailure(e, _codes);
    } catch (e) {
      return CentralFailure.response(e);
    }
  }
}
