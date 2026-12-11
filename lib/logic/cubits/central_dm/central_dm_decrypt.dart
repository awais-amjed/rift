part of 'central_dm_cubit.dart';

/// Turning central-DM envelope rows into rendered messages.
///
/// Sender verification keys come from the directory (TOFU): the peer's
/// `signing_public_key` for their rows, ours for ours. A row that fails to
/// verify is dropped, never rendered; one that verifies but does not open
/// under this device's DM key is locked — see [openSealed].
mixin _CentralDmDecryptMixin on Cubit<CentralDmState> {
  CryptoRepository get _crypto;
  String? get _myUserId;
  Map<String, String> get _peerSigningKeys;
  Map<String, String> get _peerChatKeys;
  Future<Uint8List?> _dmKeyFor(String peerId, String? peerChatKey);
  Future<ServerIdentity> _signingIdentity();

  /// The DM context both sides derive independently. The rule is
  /// [MessageEnvelope.conversationContext]'s — server DMs and the push isolate
  /// derive the same string, and a second spelling of it would be a
  /// conversation that silently fails to verify.
  static String _context(String a, String b) =>
      MessageEnvelope.conversationContext(a, b);

  /// Rows fetched from central, opened, and fed to search.
  Future<List<ChatMessage>> _decryptRows(
    String peerId,
    List<Map<String, dynamic>> rows,
  ) async {
    final result = await _openRows(peerId, rows);
    // What opened, and what is locked; never a row that failed to verify.
    unawaited(
      SearchFeed.instance.messages(
        MessageCacheSlot.centralDm(peerId: peerId),
        result,
      ),
    );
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
      final message = await _decryptRow(
        row,
        peerId: peerId,
        peerHandle: state.openPeerHandle ?? 'unknown',
      );
      if (message != null) result.add(message);
    }
    return result;
  }

  /// Decrypt + verify one row. Null for a message that doesn't verify — never
  /// rendered — and a locked row for one this device holds no working key for.
  Future<ChatMessage?> _decryptRow(
    Map<String, dynamic> row, {
    required String peerId,
    required String peerHandle,
  }) async {
    final myId = _myUserId;
    if (myId == null) return null;

    final senderId = row['sender_id'] as String;
    final isMine = senderId == myId;

    // No DM key at all: the message waits, like a channel's without one.
    return DmRows.open(
      _crypto,
      row,
      key: await _dmKeyFor(peerId, _peerChatKeys[peerId]),
      senderKey: () async {
        if (isMine) return (await _signingIdentity()).publicKeyBytes;
        final signingKeyB64 = _peerSigningKeys[peerId];
        return signingKeyB64 == null
            ? null
            : CryptoRepository.fromBase64(signingKeyB64);
      },
      contextId: _context(myId, peerId),
      isMine: isMine,
      authorName: isMine ? (state.myHandle ?? 'me') : peerHandle,
      reactions: false,
      logTag: '[CentralDM]',
    );
  }
}
