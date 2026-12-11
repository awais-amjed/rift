part of 'search_sources.dart';

class _ServerSource implements CatchUpSource, BackfillSource {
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
  String get listedScope => scopes.first;

  @override
  Future<MessageChanges?> since(DateTime? since) => _api.since(since);

  @override
  Future<List<EditedRow>> editedSince(DateTime since) =>
      _api.editedSince(since);

  @override
  Future<Set<int>> idsPresent(MessageCacheSlot slot, List<int> ids) =>
      _api.idsPresent(slot, ids);

  // ── The background download ───────────────────────────────

  bool _isChannel(MessageCacheSlot slot) => slot.scope == scopes.first;

  /// Its text channels, which [Server.channels] lists only where this member
  /// can read, and every DM conversation, read a page at a time.
  @override
  Future<List<BackfillConversation>> conversations() async {
    final listed = <BackfillConversation>[
      for (final channel in _server.channels)
        if (channel.channelType == ChannelType.text)
          (
            slot: MessageCacheSlot.channel(
              supabaseUrl: _server.supabaseUrl,
              serverId: _server.id,
              channelId: channel.id,
            ),
            newest: null,
          ),
    ];
    final dms = DmsApi(_session.on(_server.id));
    int? before;
    while (true) {
      final response = await dms.listDmConversations(before: before);
      if (!response.success) throw ChangesUnavailable(response.errorCode);
      final data = response.data as Map<String, dynamic>;
      final rows = (data['conversations'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      for (final row in rows) {
        listed.add((
          slot: MessageCacheSlot.serverDm(
            supabaseUrl: _server.supabaseUrl,
            serverId: _server.id,
            peerId: row['peer_id'] as String,
          ),
          newest: _lastIdOf(row),
        ));
      }
      final next = rows.isEmpty ? null : _lastIdOf(rows.last);
      if (data['has_more'] != true || next == null || next == before) break;
      before = next;
    }
    return listed;
  }

  @override
  Future<BackfillPage> page(
    MessageCacheSlot slot, {
    int? beforeId,
    int? afterId,
    required int limit,
  }) async {
    final target = _session.on(_server.id);
    if (_isChannel(slot)) {
      return _pageOf(
        await ChannelMessagesApi(target).listChatMessages(
          channelId: slot.conversation.substring('channel:'.length),
          beforeId: beforeId,
          afterId: afterId,
          limit: limit,
        ),
      );
    }
    return _pageOf(
      await DmsApi(target).listDms(
        peerId: slot.conversation.substring('dm:'.length),
        beforeId: beforeId,
        afterId: afterId,
        limit: limit,
      ),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> rowsByIds(
    MessageCacheSlot slot,
    List<int> ids,
  ) async {
    final target = _session.on(_server.id);
    return _rowsOf(
      _isChannel(slot)
          ? await ChannelMessagesApi(target).getChatMessages(
              channelId: slot.conversation.substring('channel:'.length),
              messageIds: ids,
            )
          : await DmsApi(target).getDmMessages(messageIds: ids),
    );
  }

  // ── Retention and rows ────────────────────────────────────

  @override
  bool get shutOut => !_server.admitsUs;

  @override
  bool followsRetention(MessageCacheSlot slot) => _server.devicesFollow(
    channelId: slot.scope == scopes.first
        ? slot.conversation.substring('channel:'.length)
        : null,
  );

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
      if (!ring.lastAskAnswered) {
        // Not "no key": opened without one, every row would be stored
        // locked. Asked again on the next try.
        _rings.remove(channelId);
        throw const ChangesUnavailable('key read failed');
      }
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
