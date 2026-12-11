part of 'channel_chat_cubit.dart';

/// Editing and deleting messages already in a channel.
///
/// An edit re-seals the whole body — the new text plus the message's existing
/// attachments — at the *current* key version, because a rotation may have
/// happened since the original send. The server overwrites the envelope in
/// place and stamps `edited_at`; it still never sees plaintext. A message sent
/// in the clear is edited in the clear, and signed again: an edit never
/// changes whether a message was encrypted, in either direction.
mixin _ChannelChatEditMixin on Cubit<ChannelChatState> {
  MessageCacheSlot? _searchSlot(String channelId);
  Server? get _server;
  AttachmentsApi get _attachments;
  ChannelMessagesApi get _channelMessages;
  VaultCubit get _vaultCubit;
  CryptoRepository get _crypto;
  Map<int, Uint8List> get _keys;
  int get _currentKeyVersion;
  SavedConversation get _saved;

  /// Implemented by [_ChannelChatRowsMixin]. An edit applied here never goes
  /// back through `_decryptRows`, so a name the new text adds would draw as
  /// plain text until the channel was reopened.
  Future<void> _resolveMentionNames(List<ChatMessage> messages);

  /// Re-seal [messageId] with [newText]. Attachments are carried over
  /// unchanged. No-ops when the text is unchanged or empty.
  Future<void> editMessage(String messageId, String newText) async {
    final channelId = state.channelId;
    final server = _server;
    final user = server?.user;
    // Read before anything is awaited, as a send reads them.
    final keyVersion = _currentKeyVersion;
    final key = _keys[keyVersion];
    final messagesApi = _channelMessages;
    final id = int.tryParse(messageId);
    if (channelId == null || server == null || user == null) return;
    if (id == null) return; // a pending message has no server id yet

    final trimmed = newText.trim();
    final existing = state.messages.where((m) => m.id == messageId).firstOrNull;
    if (existing == null) return;
    final plain = !existing.isEncrypted;
    if (key == null && !plain) return;
    if (trimmed.isEmpty || trimmed == existing.text) return;

    try {
      final host = Uri.parse(server.supabaseUrl).host;
      final identity = await _vaultCubit.getIdentityForHost(
        host,
        serverId: server.id,
        version: server.keyVersion,
      );
      final body = MessageBody.edited(existing, trimmed);
      final envelope = plain
          ? await _crypto.signPlaintext(
              plaintext: body.encodeInClear(),
              signingKeyPair: identity.keyPair,
              contextId: channelId,
            )
          : await _crypto.sealMessage(
              plaintext: body.encode(),
              messageKey: key!,
              signingKeyPair: identity.keyPair,
              contextId: channelId,
              keyVersion: keyVersion,
            );

      final response = await messagesApi.editChatMessage(
        messageId: id,
        envelope: envelope.toJson(),
      );
      if (state.channelId != channelId) return;

      if (!response.success) {
        emit(
          state.copyWith(
            notice: Notice.error(
              EditRefusal.describe(
                    response.errorCode,
                    timedOut: user.isTimedOut,
                  ) ??
                  response.error ??
                  'Failed to edit message',
            ),
          ),
        );
        return;
      }

      final data = response.data as Map<String, dynamic>;
      final edited = ChatMessageOps.applyEdit(
        state.messages,
        messageId: messageId,
        text: trimmed,
        editedAt: DateTime.tryParse('${data['edited_at']}') ?? DateTime.now(),
      );
      emit(state.copyWith(messages: edited));
      final mine = [
        for (final message in edited)
          if (message.id == messageId) message,
      ];
      unawaited(_resolveMentionNames(mine));
      final slot = _searchSlot(channelId);
      if (slot != null) unawaited(SearchFeed.instance.messages(slot, mine));
    } catch (e) {
      HelperMethods.printDebug('[Chat] edit failed: $e');
      if (state.channelId == channelId) {
        emit(state.copyWith(notice: Notice.error('Failed to edit message')));
      }
    }
  }

  /// Hard-delete [messageId]. The row is removed locally straight away; the
  /// server enforces who may do it.
  Future<void> deleteMessage(String messageId) async {
    final channelId = state.channelId;
    final id = int.tryParse(messageId);
    if (channelId == null || id == null) return;

    // Captured before the row goes: once it leaves the list, nothing else in
    // the app knows which blobs were its.
    final doomed = state.messages.where((m) => m.id == messageId).firstOrNull;
    // And the server it is on, before the await.
    final attachments = _attachments;
    final slot = _searchSlot(channelId);

    try {
      final response = await _channelMessages.deleteChatMessage(messageId: id);
      // Gone from search even if the channel was left meanwhile.
      if (response.success && slot != null) {
        unawaited(SearchFeed.instance.removed(slot, [messageId]));
      }
      if (state.channelId != channelId) return;

      if (!response.success) {
        emit(
          state.copyWith(
            notice: Notice.error(response.error ?? 'Failed to delete message'),
          ),
        );
        return;
      }

      _saved.remove(messageId);
      emit(
        state.copyWith(
          messages: ChatMessageOps.removeMessage(state.messages, messageId),
        ),
      );
      unawaited(
        AttachmentCleanup.forMessage(
          doomed,
          origin: attachments.origin,
          delete: attachments.deleteAttachments,
        ),
      );
    } catch (e) {
      HelperMethods.printDebug('[Chat] delete failed: $e');
      if (state.channelId == channelId) {
        emit(state.copyWith(notice: Notice.error('Failed to delete message')));
      }
    }
  }
}
