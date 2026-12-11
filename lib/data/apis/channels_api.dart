import '../classes/api_response.dart';
import '../classes/server.dart';
import '../enums/error_code.dart';
import '../repositories/server_repository.dart';
import '../repositories/server_session.dart';
import '../repositories/session_repository.dart';

/// Channel create / update / delete / reorder on one server.
///
/// Every one of them changes the channel list, and so ends by bringing
/// *everyone's* sidebar back in line: our own by re-reading the server
/// ([SessionRepository.refreshDetails], landed before the call answers), and
/// every other member's through `channels_announce` on the row itself, which
/// reaches members who were offline and members nobody could ring.
///
/// Who may read a channel is `ChannelAccessApi`'s.
///
/// Holds nothing, so a widget builds one from the session.
class ChannelsApi {
  final ServerSession _target;

  ChannelsApi(this._target);

  SessionRepository get _session => _target.session;

  ServerRepository get _repository => _session.repository;

  /// Create a new channel.
  ///
  /// [memberIds] is only read when [isPrivate], and never has to include the
  /// creator: `create_channel` seats them itself.
  Future<({bool success, String? error})> createChannel({
    required String name,
    required String channelType,
    bool isPrivate = false,
    List<String> memberIds = const [],
  }) async {
    final server = _target.server;
    if (server == null) return (success: false, error: ServerSession.gone);

    final response = await _session.callFor(
      server,
      (token) => _repository.createChannel(
        server.supabaseUrl,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
        name: name,
        channelType: channelType,
        isPrivate: isPrivate,
        memberIds: isPrivate ? memberIds : const [],
      ),
    );
    if (!response.success) {
      return (
        success: false,
        error: channelRefusal(response, 'Failed to create channel'),
      );
    }

    final reason = (response.data as Map<String, dynamic>?)?['reason'];
    if (reason != 'ok') {
      return (success: false, error: _createFailure(reason as String?));
    }

    await _session.refreshDetails(server);
    return (success: true, error: null);
  }

  /// Change a channel's name, its retention overrides, or which LiveKit its
  /// calls are held on (channel manager only).
  ///
  /// An override omitted leaves that column alone; the matching `clear…` flag
  /// puts the channel back to inheriting the server's number — or, for
  /// [livekitNodeId], back to picking a node automatically.
  Future<({bool success, String? error})> updateChannel({
    required String channelId,
    String? name,
    int? retentionDays,
    bool clearRetentionDays = false,
    int? historyCap,
    bool clearHistoryCap = false,
    String? livekitNodeId,
    bool clearLivekitNodeId = false,
    bool? devicesFollowRetention,
    bool clearDevicesFollowRetention = false,
  }) => changeChannel(
    _target,
    (server, token) => _repository.updateChannel(
      server.supabaseUrl,
      channelId,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      name: name,
      retentionDays: retentionDays,
      clearRetentionDays: clearRetentionDays,
      historyCap: historyCap,
      clearHistoryCap: clearHistoryCap,
      livekitNodeId: livekitNodeId,
      clearLivekitNodeId: clearLivekitNodeId,
      devicesFollowRetention: devicesFollowRetention,
      clearDevicesFollowRetention: clearDevicesFollowRetention,
    ),
    failure: 'Failed to update channel',
  );

  /// Delete a channel (channel manager only). Anyone in a voice channel's
  /// call is dropped — see [ServerRepository.deleteChannel]; a text channel
  /// has no call, and its row is deleted directly.
  Future<({bool success, String? error})> deleteChannel(
    String channelId, {
    required bool isVoice,
  }) => changeChannel(
    _target,
    (server, token) => isVoice
        ? _repository.deleteChannel(
            server.supabaseUrl,
            channelId,
            bearerToken: token,
          )
        : _repository.deleteChannelRow(
            server.supabaseUrl,
            channelId,
            anonKey: server.supabaseKey ?? '',
            bearerToken: token,
          ),
    failure: 'Failed to delete channel',
  );

  /// Put one section's channels in the order given (`MANAGE_CHANNELS`).
  ///
  /// Everyone else's sidebar follows from the single `channels` ring the
  /// function sends; ours is re-read here, so the caller can stop showing the
  /// order it dropped the moment this returns.
  Future<({bool success, String? error})> reorderChannels(
    List<String> channelIds,
  ) async {
    final server = _target.server;
    if (server == null) return (success: false, error: ServerSession.gone);

    final response = await _session.callFor(
      server,
      (token) => _repository.reorderChannels(
        server.supabaseUrl,
        channelIds,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
      ),
    );
    // Re-read on a refusal too: it usually means the list we dragged was
    // already out of date.
    await _session.refreshDetails(server);
    if (!response.success) {
      return (success: false, error: _reorderFailure(response.errorCode));
    }
    return (success: true, error: null);
  }

  static String _reorderFailure(String? code) => switch (code) {
    'not_authorized' => "You can't reorder channels here",
    'channel_not_found' => 'The channels changed. Try again.',
    // PostgREST's "no such function": a server from before 010.
    'PGRST202' => 'This server needs an update to reorder channels',
    _ => "Couldn't reorder the channels",
  };

  static String _createFailure(String? reason) => switch (reason) {
    'name_taken' => 'A channel already has that name',
    _ => 'Failed to create channel',
  };
}

/// What to tell the person about a channel write the server refused.
///
/// An RPC raises a bare token (`not_authorized`, `bad_name`), and a direct
/// table write fails with Postgres' own text: a rename onto a taken name read
/// `duplicate key value violates unique constraint …`. Those are put into
/// words here; what an edge function or the connection said is already a
/// sentence and is passed on; anything else is [failure].
String channelRefusal(APIResponse response, String failure) =>
    switch (response.errorCode) {
      // `channels_server_id_name_key`, the only unique key a write here can
      // hit.
      '23505' => 'A channel already has that name',
      'not_authorized' ||
      '42501' ||
      ErrorCode.permissionDenied => "You don't have permission to do that here",
      ErrorCode.channelNotFound => 'That channel is gone',
      'bad_name' => 'Give it a name',
      'bad_type' => 'A channel is either text or voice',
      ErrorCode.serverUnreachable ||
      ErrorCode.serverTimeout ||
      ErrorCode.functionMissing => response.error ?? failure,
      _ => failure,
    };

/// Run a channel write on [target], then re-read the server so our
/// own channel list holds the change before this answers. Shared with
/// `ChannelAccessApi`, whose writes end the same way.
Future<({bool success, String? error})> changeChannel(
  ServerSession target,
  Future<APIResponse> Function(Server server, String token) call, {
  required String failure,
}) async {
  final session = target.session;
  final server = target.server;
  if (server == null) return (success: false, error: ServerSession.gone);

  final response = await session.callFor(
    server,
    (token) => call(server, token),
  );
  if (!response.success) {
    return (success: false, error: channelRefusal(response, failure));
  }

  await session.refreshDetails(server);
  return (success: true, error: null);
}
