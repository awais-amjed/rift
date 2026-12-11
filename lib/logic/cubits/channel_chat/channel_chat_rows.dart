part of 'channel_chat_cubit.dart';

/// Turning envelope rows into renderable messages, and what follows them: the
/// search index fed, the mentions resolved, the polls' tallies read.
///
/// What a row *is* — opened, locked or dropped — is [ChannelRows], which
/// search's catch-up shares. See ARCHITECTURE.md §4, *Three things a client
/// can do with a row*.
mixin _ChannelChatRowsMixin on Cubit<ChannelChatState> {
  Server? get _server;
  ChannelMessagesApi get _channelMessages;
  MembersApi get _members;
  CryptoRepository get _crypto;
  Map<int, Uint8List> get _keys;
  bool get _plainChannel;

  /// Names already asked about, so scrolling does not re-ask on every page.
  ///
  /// Holds names that resolved to nobody as well as names that resolved, which
  /// is the point: `@nobody` is exactly the token that would otherwise be
  /// looked up again on every scroll for as long as the message is on screen.
  MentionNameCache get _mentionCache;

  /// Implemented by [_ChannelChatPollsMixin]; public for the reason in
  /// CODE_STYLE §5.
  Future<void> refreshTalliesFor(List<ChatMessage> messages, {bool again});

  /// Where [channelId]'s messages sit in the search index: on the server
  /// open now, so name it before any wait.
  MessageCacheSlot? _searchSlot(String channelId) {
    final server = _server;
    if (server == null) return null;
    return MessageCacheSlot.channel(
      supabaseUrl: server.supabaseUrl,
      serverId: server.id,
      channelId: channelId,
    );
  }

  Future<List<ChatMessage>> _decryptRows(
    String channelId,
    List<Map<String, dynamic>> rows,
  ) async {
    // Named before the wait: the channel belongs to the server open now.
    final slot = _searchSlot(channelId);
    final result = await _openRows(channelId, rows, _keys);
    // What opened, and what is locked, goes to search; what failed its
    // signature never got this far.
    if (slot != null) unawaited(SearchFeed.instance.messages(slot, result));
    // The names these rows say, resolved in the background — see
    // [_resolveMentionNames]. Not awaited: a message must render now, and a
    // mention nobody has resolved yet draws as the text somebody typed.
    unawaited(_resolveMentionNames(result));
    // And how the polls among them stand, the same way: a poll draws with no
    // counts for the moment it takes, rather than holding up the page.
    unawaited(refreshTalliesFor(result));
    return result;
  }

  /// The three outcomes ([ChannelRows]), under [keys] — the open channel's,
  /// or the ones a saved copy was sealed with.
  Future<List<ChatMessage>> _openRows(
    String channelId,
    List<Map<String, dynamic>> rows,
    Map<int, Uint8List> keys,
  ) => ChannelRows.open(
    _crypto,
    channelId,
    rows,
    keys,
    localUserId: _server?.user?.id,
    plainChannel: _plainChannel,
  );

  /// Resolve the `@names` [messages] contain to the display names they draw as.
  ///
  /// Fire-and-forget, and deliberately after the rows are built rather than
  /// before: a message renders the moment it is decrypted, and an unresolved
  /// mention draws as the plain text somebody typed until this lands — which is
  /// also exactly how it draws for a name belonging to nobody.
  ///
  /// Scoped to the channel, so a name belonging to somebody outside a private
  /// one resolves to nothing and is drawn as plain text. That is the same set
  /// `validate_message_mentions` keeps, so what lights up is what was
  /// delivered.
  Future<void> _resolveMentionNames(List<ChatMessage> messages) async {
    final channelId = state.channelId;
    if (channelId == null) return;

    final wanted = _mentionCache.unasked(
      messages.expand((message) => Mentions.namesIn(message.text)),
    );
    if (wanted.isEmpty) return;

    final found = await _members.membersByUsernames(
      wanted,
      channelId: channelId,
    );

    // The channel moved under us, so these answers are about the wrong room.
    if (isClosed || state.channelId != channelId) return;

    if (found.isEmpty) {
      // Nothing came back. That is either "nobody answers to these names" or a
      // lookup that failed, and the two are indistinguishable here — so let
      // them be asked again rather than leaving a name unresolvable for the
      // life of the channel because one request happened to fail.
      _mentionCache.forget(wanted);
      return;
    }

    _mentionCache.remember({
      for (final member in Mentions.among(found))
        member.username: member.displayName,
    });
    emit(state.copyWith(mentionNames: _mentionCache.names));
  }
}
