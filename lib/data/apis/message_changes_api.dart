import '../changes_unavailable.dart';
import '../classes/api_response.dart';
import '../classes/message_cache_slot.dart';
import '../classes/message_changes.dart';
import '../classes/server.dart';
import '../repositories/server_repository.dart';
import '../repositories/server_session.dart';

/// What one server tells a device's search index to keep it true: the
/// deletes since it last asked, the rows edited since, and which ids it holds
/// still exist (`SearchCatchUp`). Each answer that fails throws
/// [ChangesUnavailable], so the catch-up asks again from the same time.
class MessageChangesApi {
  final ServerSession _target;

  MessageChangesApi(this._target);

  ServerRepository get _repository => _target.session.repository;

  /// The most rows one page of edits asks for.
  static const editPage = 500;

  /// Every page of `message_changes_since` from [since] (null: never asked).
  /// Null from a server from before self-host 089.
  Future<MessageChanges?> since(DateTime? since) =>
      MessageChanges.collect((after) async {
        final response = await _target.call(
          (server, token) => _repository.messageChangesSince(
            server.supabaseUrl,
            anonKey: server.supabaseKey ?? '',
            bearerToken: token,
            since: since,
            after: after,
          ),
        );
        if (response.errorCode == 'PGRST202') return null;
        final server = _answered(response);
        return MessageChanges.fromJson(
          response.data as Map<String, dynamic>,
          supabaseUrl: server.supabaseUrl,
          serverId: server.id,
        );
      });

  /// Every row edited since [since], channels' and DMs', each with the
  /// conversation it is in.
  Future<List<EditedRow>> editedSince(DateTime since) async {
    final edited = <EditedRow>[];
    for (final dms in [false, true]) {
      final rows = await MessageChanges.collectEdits(since, (
        from,
        afterId,
      ) async {
        final response = await _target.call(
          (server, token) => _repository.editedSince(
            server.supabaseUrl,
            anonKey: server.supabaseKey ?? '',
            userId: server.user?.id ?? '',
            bearerToken: token,
            dms: dms,
            since: from,
            afterId: afterId,
            limit: editPage,
          ),
        );
        _answered(response);
        final data = response.data as Map<String, dynamic>;
        return (data['messages'] as List).cast<Map<String, dynamic>>();
      }, limit: editPage);
      final server = _target.server;
      if (server == null) throw const ChangesUnavailable(ServerSession.gone);
      final me = server.user?.id;
      for (final row in rows) {
        final slot = dms
            ? MessageCacheSlot.serverDm(
                supabaseUrl: server.supabaseUrl,
                serverId: server.id,
                peerId: row['sender_id'] == me
                    ? row['recipient_id'] as String
                    : row['sender_id'] as String,
              )
            : MessageCacheSlot.channel(
                supabaseUrl: server.supabaseUrl,
                serverId: server.id,
                channelId: row['channel_id'] as String,
              );
        edited.add((slot: slot, row: row));
      }
    }
    return edited;
  }

  /// Which of [ids] (at most 5000) still exist in [slot], a channel or a DM
  /// on this server.
  Future<Set<int>> idsPresent(MessageCacheSlot slot, List<int> ids) async {
    final (kind, id) = _split(slot);
    final response = await _target.call(
      (server, token) => _repository.messageIdsPresent(
        server.supabaseUrl,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
        channelId: kind == 'channel' ? id : null,
        peerId: kind == 'dm' ? id : null,
        ids: ids,
      ),
    );
    _answered(response);
    return {
      for (final v in response.data as List? ?? const []) (v as num).toInt(),
    };
  }

  /// The server, when [response] is an answer; throws when it is not.
  Server _answered(APIResponse response) {
    final server = _target.server;
    if (!response.success || server == null) {
      throw ChangesUnavailable(response.errorCode ?? response.error);
    }
    return server;
  }

  /// `channel:<id>` or `dm:<peer>`.
  static (String, String) _split(MessageCacheSlot slot) {
    final at = slot.conversation.indexOf(':');
    return (
      slot.conversation.substring(0, at),
      slot.conversation.substring(at + 1),
    );
  }
}
