part of 'server_repository.dart';

/// What a device's search index asks a server to keep it true: the deletes
/// since it last asked, the rows edited since, and which of the ids it holds
/// still exist (self-host 089, `docs/message-search/DESIGN.md`). A server
/// from before 089 answers `PGRST202`, and the caller indexes nothing of it.
mixin _SearchChangesApiMixin {
  ServerDb get _db;

  /// One page of `message_changes_since`, as the server answers it.
  Future<APIResponse> messageChangesSince(
    String supabaseUrl, {
    required String anonKey,
    String? bearerToken,
    required DateTime? since,
    int after = 0,
  }) => ServerDb.run(
    () => _db
        .client(supabaseUrl, anonKey, bearerToken)
        .rpc(
          'message_changes_since',
          params: {
            'p_since': since?.toUtc().toIso8601String(),
            'p_after': after,
          },
        ),
  );

  /// One page of rows edited since [since], channels' or DMs', in the shape
  /// every message read answers (`{messages}`, each row flattened as
  /// [_ChatReadApiMixin._flatten] does). The next page starts after the last
  /// row's `edited_at` and id, passed back as [since] (the server's own text,
  /// so no precision is lost) and [afterId].
  Future<APIResponse> editedSince(
    String supabaseUrl, {
    required String anonKey,
    required String userId,
    String? bearerToken,
    required bool dms,
    required String since,
    int afterId = 0,
    int limit = 500,
  }) => _ChatReadApiMixin._readRows((columns) async {
    final rows = await _db
        .client(supabaseUrl, anonKey, bearerToken)
        .rpc(
          dms ? 'edited_dm_messages_since' : 'edited_messages_since',
          params: {'p_since': since, 'p_after_id': afterId, 'p_limit': limit},
        )
        .select(dms ? columns.dms : columns.messages);
    return {
      'messages': [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          _ChatReadApiMixin._flatten(r, userId: userId, dm: dms),
      ],
    };
  });

  /// Which of [ids] (at most 5000) still exist in the channel or the DM.
  Future<APIResponse> messageIdsPresent(
    String supabaseUrl, {
    required String anonKey,
    String? bearerToken,
    String? channelId,
    String? peerId,
    required List<int> ids,
  }) => ServerDb.run(
    () => _db
        .client(supabaseUrl, anonKey, bearerToken)
        .rpc(
          'message_ids_present',
          params: {'p_channel': channelId, 'p_peer': peerId, 'p_ids': ids},
        ),
  );
}
