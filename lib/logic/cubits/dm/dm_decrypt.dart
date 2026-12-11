part of 'dm_cubit.dart';

/// Turning server-DM envelope rows into rendered messages.
///
/// Verification is the point: the sender's attested key checks the signature,
/// and a row that fails it is dropped rather than shown. A row that verifies
/// but does not open under this device's DM key is *locked* — see
/// [openSealed] — which is what a conversation looks like the moment the
/// other person's key changes.
/// A conversation preview goes through the same path as the open conversation
/// ([_DmConversationsMixin] calls [_decryptDmRow] directly), so there is no
/// second, laxer way for a row to reach the screen.
mixin _DmDecryptMixin on Cubit<DmState> {
  Server? get _server;
  CryptoRepository get _crypto;
  Future<Uint8List?> _dmKeyFor(String peerId, String? peerChatKey);
  Future<ServerIdentity> _vaultIdentityFor(Server server);
  String? get _localUserId;

  /// The open conversation as the search index names it, for searching it.
  MessageCacheSlot? get openSlot => switch (state.openPeerId) {
    final peer? => _searchSlot(peer),
    null => null,
  };

  /// Where the conversation with [peerId] sits in the search index: on the
  /// server this cubit is on now, so name it before any wait.
  MessageCacheSlot? _searchSlot(String peerId) {
    final server = _server;
    if (server == null) return null;
    return MessageCacheSlot.serverDm(
      supabaseUrl: server.supabaseUrl,
      serverId: server.id,
      peerId: peerId,
    );
  }

  /// Rows fetched from the server, opened, and fed to search.
  Future<List<ChatMessage>> _decryptRows(
    String peerId,
    List<Map<String, dynamic>> rows,
  ) async {
    final slot = _searchSlot(peerId);
    final result = await _openRows(peerId, rows);
    // What opened, and what is locked; never a row that failed to verify.
    if (slot != null) unawaited(SearchFeed.instance.messages(slot, result));
    return result;
  }

  /// Rows opened without feeding search: a saved copy's, which can still
  /// hold a message deleted since it was saved.
  Future<List<ChatMessage>> _openRows(
    String peerId,
    List<Map<String, dynamic>> rows,
  ) async {
    final result = <ChatMessage>[];
    for (final row in rows) {
      final message = await _decryptDmRow(
        row,
        peerId: peerId,
        peerName: state.openPeerName ?? 'Unknown',
        peerChatKey: null, // key is already cached from openConversation
        peerSigningKey: null, // per-row attested key is used instead
      );
      if (message != null) result.add(message);
    }
    return result;
  }

  /// Decrypt + verify one DM row. Verification uses the row's server-attested
  /// sender key when present, else [peerSigningKey]. Null for a row that
  /// fails verification — never rendered — and a locked row for one this
  /// device holds no working key for.
  Future<ChatMessage?> _decryptDmRow(
    Map<String, dynamic> row, {
    required String peerId,
    required String peerName,
    required String? peerChatKey,
    required String? peerSigningKey,
  }) async {
    final localUserId = _localUserId;
    if (localUserId == null) return null;

    final senderId = row['sender_id'] as String;
    final isMine = senderId == localUserId;
    final authorName = isMine
        ? (_server?.user?.displayName ?? 'Me')
        : (row['sender_name'] as String? ?? peerName);
    final context = DmCubit.conversationContext(localUserId, peerId);

    // No DM key at all — their key is not published, or not yet fetched.
    // Nothing is wrong with the message; it waits, like a channel's.
    return DmRows.open(
      _crypto,
      row,
      key: await _dmKeyFor(peerId, peerChatKey),
      senderKey: () async {
        final senderKeyB64 =
            row['sender_public_key'] as String? ??
            (isMine ? null : peerSigningKey);
        if (senderKeyB64 != null) {
          return CryptoRepository.fromBase64(senderKeyB64);
        }
        if (!isMine) return null;
        // For rows lacking an attested sender key (conversation previews of
        // our own messages), fall back to our own signing key.
        return (await _vaultIdentityFor(_server!)).publicKeyBytes;
      },
      contextId: context,
      isMine: isMine,
      authorName: authorName,
      keptTo: context.replaceAll(':', '_'),
    );
  }
}
