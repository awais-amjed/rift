import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/apis/members_api.dart';
import '../../../data/apis/message_changes_api.dart';
import '../../../data/changes_unavailable.dart';
import '../../../data/classes/chat_message.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/message_changes.dart';
import '../../../data/classes/server.dart';
import '../../../data/repositories/central_dm_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../supabase_config.dart';
import '../../cubits/vault/vault_cubit.dart';
import '../channel_keyring.dart';
import '../channel_rows.dart';
import '../dm_rows.dart';
import 'search_catch_up.dart';

/// The real servers and central, for [SearchCatchUp]: their change calls,
/// and rows opened the way the chat opens them ([ChannelRows], [DmRows]),
/// with keys fetched here since no chat need be open.
class AppCatchUpSources implements CatchUpSources {
  final SessionRepository _session;
  final VaultCubit _vault;
  final CentralDmRepository _central;
  final String? Function() _myHandle;
  final CryptoRepository _crypto;

  AppCatchUpSources({
    required SessionRepository session,
    required VaultCubit vault,
    required CentralDmRepository central,
    required String? Function() myHandle,
    CryptoRepository? crypto,
  }) : _session = session,
       _vault = vault,
       _central = central,
       _myHandle = myHandle,
       _crypto = crypto ?? CryptoRepository();

  @override
  CatchUpSource? serverSource(String serverId) {
    final server = _session.serverById(serverId);
    if (server == null || server.user == null) return null;
    return _ServerSource(server, _session, _vault, _crypto);
  }

  @override
  CatchUpSource? centralSource() {
    final me = _central.currentUser?.id;
    if (me == null || _myHandle() == null) return null;
    return _CentralSource(me, _myHandle()!, _central, _vault, _crypto);
  }
}

/// A DM key from the other person's published chat key, or null when they
/// have none (their messages are then locked, as in the chat).
Future<Uint8List?> _dmKey(
  CryptoRepository crypto,
  VaultCubit vault,
  String host,
  String? theirKeyB64,
) async {
  final theirKey = CryptoRepository.chatPublicKeyOrNull(theirKeyB64);
  if (theirKey == null || vault.state.masterSeed == null) return null;
  final identity = await vault.getChatIdentityForHost(host);
  return crypto.deriveDmKey(
    myKeyPair: identity.keyPair,
    theirPublicKey: theirKey,
  );
}

class _ServerSource implements CatchUpSource {
  final Server _server;
  final SessionRepository _session;
  final VaultCubit _vault;
  final CryptoRepository _crypto;
  final MessageChangesApi _api;

  /// Keys fetched once a run: a channel's ring, a peer's DM key.
  final Map<String, ChannelKeyring> _rings = {};
  final Map<String, Uint8List?> _dmKeys = {};

  _ServerSource(this._server, this._session, this._vault, this._crypto)
    : _api = MessageChangesApi(_session.on(_server.id));

  String get _host => Uri.parse(_server.supabaseUrl).host;

  @override
  List<String> get scopes =>
      MessageCacheSlot.scopesOfServer(_server.supabaseUrl, _server.id);

  @override
  Future<MessageChanges?> since(DateTime? since) => _api.since(since);

  @override
  Future<List<EditedRow>> editedSince(DateTime since) =>
      _api.editedSince(since);

  @override
  Future<Set<int>> idsPresent(MessageCacheSlot slot, List<int> ids) =>
      _api.idsPresent(slot, ids);

  @override
  bool followsRetention(MessageCacheSlot slot) {
    final limits = _server.limits;
    if (slot.scope != scopes.first) return limits.devicesFollowRetention;
    final channelId = slot.conversation.substring('channel:'.length);
    final channel = _server.channels.where((c) => c.id == channelId);
    return channel.firstOrNull?.devicesFollowRetention ??
        limits.devicesFollowRetention;
  }

  @override
  Future<List<ChatMessage>> decryptPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) => slot.scope == scopes.first
      ? _channelPage(slot, rows)
      : _dmPage(slot, rows);

  Future<List<ChatMessage>> _channelPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) async {
    final channelId = slot.conversation.substring('channel:'.length);
    var ring = _rings[channelId];
    if (ring == null) {
      // Read-only, as a reviewer's report opener does: what this device
      // holds for the channel, fetched once a run.
      ring = _rings[channelId] = ChannelKeyring(
        session: _session,
        vaultCubit: _vault,
        crypto: _crypto,
      );
      await ring.absorbNewVersions(channelId, serverId: _server.id);
    }
    final channel = _server.channels.where((c) => c.id == channelId);
    return ChannelRows.open(
      _crypto,
      channelId,
      rows,
      ring.keys,
      localUserId: _server.user?.id,
      plainChannel: channel.firstOrNull?.isEncrypted == false,
    );
  }

  Future<List<ChatMessage>> _dmPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) async {
    final me = _server.user?.id;
    if (me == null) return const [];
    final peerId = slot.conversation.substring('dm:'.length);
    if (!_dmKeys.containsKey(peerId)) {
      final found = await MembersApi(
        _session.on(_server.id),
      ).membersByIdsOrNull([peerId]);
      // A failed read is not "they have no key": that would lock rows that
      // open.
      if (found == null) throw const ChangesUnavailable('member read failed');
      _dmKeys[peerId] = await _dmKey(
        _crypto,
        _vault,
        _host,
        found.firstOrNull?.chatPublicKey,
      );
    }
    final context = MessageEnvelope.conversationContext(me, peerId);
    final opened = <ChatMessage>[];
    for (final row in rows) {
      final isMine = row['sender_id'] == me;
      final message = await DmRows.open(
        _crypto,
        row,
        key: _dmKeys[peerId],
        senderKey: () async {
          final b64 = row['sender_public_key'] as String?;
          if (b64 != null) return CryptoRepository.fromBase64(b64);
          if (!isMine) return null;
          final identity = await _vault.getIdentityForHost(
            _host,
            serverId: _server.id,
            version: _server.keyVersion,
          );
          return identity.publicKeyBytes;
        },
        contextId: context,
        isMine: isMine,
        authorName: isMine
            ? (_server.user?.displayName ?? 'Me')
            : (row['sender_name'] as String? ?? 'Unknown'),
        keptTo: context.replaceAll(':', '_'),
      );
      if (message != null) opened.add(message);
    }
    return opened;
  }
}

class _CentralSource implements CatchUpSource {
  final String _me;
  final String _myHandle;
  final CentralDmRepository _repo;
  final VaultCubit _vault;
  final CryptoRepository _crypto;

  /// A peer's keys and handle, read once a run.
  final Map<String, ({Uint8List? dmKey, String? signingKey, String handle})>
  _peers = {};

  _CentralSource(
    this._me,
    this._myHandle,
    this._repo,
    this._vault,
    this._crypto,
  );

  static const _editPage = 500;

  String get _host => Uri.parse(SupabaseConfig.supabaseUrl).host;

  @override
  List<String> get scopes => const [MessageCacheSlot.centralScope];

  /// Central's DMs are kept on devices past its 30 days (decided Dec 11).
  @override
  bool followsRetention(MessageCacheSlot slot) => false;

  @override
  Future<MessageChanges?> since(DateTime? since) =>
      MessageChanges.collect((after) async {
        final response = await _repo.dmChangesSince(since: since, after: after);
        if (response.errorCode == 'PGRST202') return null;
        if (!response.success) throw ChangesUnavailable(response.errorCode);
        return MessageChanges.fromCentralJson(
          response.data as Map<String, dynamic>,
        );
      });

  @override
  Future<List<EditedRow>> editedSince(DateTime since) async {
    final rows = await MessageChanges.collectEdits(since, (
      from,
      afterId,
    ) async {
      final response = await _repo.dmEditedSince(
        since: from,
        afterId: afterId,
        limit: _editPage,
      );
      if (!response.success) throw ChangesUnavailable(response.errorCode);
      final data = response.data as Map<String, dynamic>;
      return (data['messages'] as List).cast<Map<String, dynamic>>();
    }, limit: _editPage);
    return [
      for (final row in rows)
        (
          slot: MessageCacheSlot.centralDm(
            peerId: row['sender_id'] == _me
                ? row['recipient_id'] as String
                : row['sender_id'] as String,
          ),
          row: row,
        ),
    ];
  }

  @override
  Future<Set<int>> idsPresent(MessageCacheSlot slot, List<int> ids) async {
    final response = await _repo.dmIdsPresent(
      peerId: slot.conversation.substring('dm:'.length),
      ids: ids,
    );
    if (!response.success) throw ChangesUnavailable(response.errorCode);
    return {
      for (final v in response.data as List? ?? const []) (v as num).toInt(),
    };
  }

  @override
  Future<List<ChatMessage>> decryptPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  ) async {
    final peerId = slot.conversation.substring('dm:'.length);
    final peer = _peers[peerId] ??= await _readPeer(peerId);
    final opened = <ChatMessage>[];
    for (final row in rows) {
      final isMine = row['sender_id'] == _me;
      final message = await DmRows.open(
        _crypto,
        row,
        key: peer.dmKey,
        senderKey: () async {
          if (isMine) {
            return (await _vault.getIdentityForHost(_host)).publicKeyBytes;
          }
          final b64 = peer.signingKey;
          return b64 == null ? null : CryptoRepository.fromBase64(b64);
        },
        contextId: MessageEnvelope.conversationContext(_me, peerId),
        isMine: isMine,
        authorName: isMine ? _myHandle : peer.handle,
        reactions: false,
        logTag: '[CentralDM]',
      );
      if (message != null) opened.add(message);
    }
    return opened;
  }

  /// The peer's published keys and handle, from their conversation row (the
  /// list's own source, `dm_conversations`).
  Future<({Uint8List? dmKey, String? signingKey, String handle})> _readPeer(
    String peerId,
  ) async {
    final response = await _repo.listConversations(limit: 1, peer: peerId);
    if (!response.success) throw ChangesUnavailable(response.errorCode);
    final data = response.data as Map<String, dynamic>;
    final row = (data['conversations'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .where((r) => r['peer_id'] == peerId)
        .firstOrNull;
    return (
      dmKey: await _dmKey(
        _crypto,
        _vault,
        _host,
        row?['chat_public_key'] as String?,
      ),
      signingKey: row?['signing_public_key'] as String?,
      handle: row?['handle'] as String? ?? 'unknown',
    );
  }
}
