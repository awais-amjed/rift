part of 'search_sources.dart';

class _CentralSource implements CatchUpSource, BackfillSource {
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

  /// Conversation rows the list read this run: what [_readPeer] would ask
  /// for again.
  final Map<String, Map<String, dynamic>> _listed = {};

  static const _editPage = 500;

  /// The most `dm_conversations` gives at once.
  static const _listPage = 100;

  String get _host => Uri.parse(SupabaseConfig.supabaseUrl).host;

  @override
  List<String> get scopes => const [MessageCacheSlot.centralScope];

  @override
  String? get listedScope => null;

  /// Central's DMs are kept on devices past its 30 days (decided Dec 11).
  @override
  bool get shutOut => false;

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

  // ── The background download ───────────────────────────────

  @override
  Future<List<BackfillConversation>> conversations() async {
    final listed = <BackfillConversation>[];
    int? before;
    while (true) {
      final response = await _repo.listConversations(
        limit: _listPage,
        before: before,
      );
      if (!response.success) throw ChangesUnavailable(response.errorCode);
      final data = response.data as Map<String, dynamic>;
      final rows = (data['conversations'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      for (final row in rows) {
        final peerId = row['peer_id'] as String;
        _listed[peerId] = row;
        listed.add((
          slot: MessageCacheSlot.centralDm(peerId: peerId),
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
  }) async => _pageOf(
    await _repo.listDms(
      peerId: slot.conversation.substring('dm:'.length),
      beforeId: beforeId,
      afterId: afterId,
      limit: limit,
    ),
  );

  @override
  Future<List<Map<String, dynamic>>> rowsByIds(
    MessageCacheSlot slot,
    List<int> ids,
  ) async => _rowsOf(await _repo.getDms(messageIds: ids));

  /// The peer's published keys and handle, from their conversation row (the
  /// list's own source, `dm_conversations`).
  Future<({Uint8List? dmKey, String? signingKey, String handle})> _readPeer(
    String peerId,
  ) async {
    var row = _listed[peerId];
    if (row == null) {
      final response = await _repo.listConversations(limit: 1, peer: peerId);
      if (!response.success) throw ChangesUnavailable(response.errorCode);
      final data = response.data as Map<String, dynamic>;
      row = (data['conversations'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .where((r) => r['peer_id'] == peerId)
          .firstOrNull;
    }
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
