part of 'central_dm_repository.dart';

/// What a device's search index asks central to keep its DMs true: the
/// deletes since it last asked, the rows edited since, and which ids it holds
/// still exist (central 031, `docs/message-search/DESIGN.md`). Central from
/// before 031 answers `PGRST202`, which comes back as that error code.
mixin _CentralDmChangesMixin {
  SupabaseClient get _client;

  /// One page of `dm_changes_since`, as central answers it.
  Future<APIResponse> dmChangesSince({
    required DateTime? since,
    int after = 0,
  }) => _changesCall(
    () => _client.rpc(
      'dm_changes_since',
      params: {'p_since': since?.toUtc().toIso8601String(), 'p_after': after},
    ),
  );

  /// One page of rows edited since [since] (`edited_at` as central wrote
  /// it) and after [afterId], as `{messages}` in the shape [listDms]
  /// answers.
  Future<APIResponse> dmEditedSince({
    required String since,
    int afterId = 0,
    required int limit,
  }) => _changesCall(() async {
    final rows = await _client
        .rpc(
          'dm_edited_since',
          params: {'p_since': since, 'p_after_id': afterId, 'p_limit': limit},
        )
        .select('*, ${_CentralDmPinsMixin.pinEmbed}');
    return {
      'messages': (rows as List)
          .cast<Map<String, dynamic>>()
          .map(_CentralDmPinsMixin.liftPin)
          .toList(),
    };
  });

  /// Which of [ids] (at most 5000) still exist in the DM with [peerId].
  Future<APIResponse> dmIdsPresent({
    required String peerId,
    required List<int> ids,
  }) => _changesCall(
    () =>
        _client.rpc('dm_ids_present', params: {'p_peer': peerId, 'p_ids': ids}),
  );

  Future<APIResponse> _changesCall(Future<dynamic> Function() call) async {
    try {
      return APIResponse.success(await call());
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') {
        return APIResponse(success: false, error: e.message, errorCode: e.code);
      }
      return CentralFailure.response(e);
    } catch (e) {
      return CentralFailure.response(e);
    }
  }
}
