part of 'channel_chat_cubit.dart';

/// Over the cubit-part budget and one job: which rows to ask for. Each fetch is
/// short; there are five of them.
///
/// Fetching a channel's history: the first page, the catch-up after a
/// doorbell, one row a change named, and the page above when the reader scrolls
/// up.
///
/// What a row *becomes* is `_ChannelChatRowsMixin`'s job — opened, locked or
/// dropped. Everything here only decides which rows to ask for.
mixin _ChannelChatHistoryMixin
    on Cubit<ChannelChatState>, _ChannelChatRowsMixin, _ChannelChatSavedMixin {
  /// Called with messages that just arrived live (not the initial backlog and
  /// not our own sends) so the hub can clear typing state and notify.
  void _onFreshIncoming(List<ChatMessage> incoming);

  /// See the send mixin. Read here to put failed sends back under a freshly
  /// fetched page, and to forget one the server turns out to have stored.
  @override
  Outbox get _outbox;

  /// A re-read row reaching the bar's copy — see [_ChannelChatLiveMixin].
  void _updateLive(String messageId, ChatMessage? message);

  /// Messages a doorbell named that are not on the page, for a quote of one
  /// to be fetched again ([OffPageChanges]).
  final OffPageChanges _offPage = OffPageChanges();

  /// See [OffPageChanges].
  Stream<String> get quoteChanges => _offPage.stream;

  /// The quotes a frame asks about, read at once per channel.
  late final QuoteBatcher<String> _quotes = QuoteBatcher(_readQuoted);

  Future<void> _fetchLatest(String channelId) async =>
      _showLatest(channelId, await _readLatest(channelId));

  /// Ask for [channelId]'s newest page. Apart from [_showLatest] so a channel
  /// being opened can ask while its key is still on the way: the page needs
  /// the key to be opened, not to be asked for.
  Future<APIResponse> _readLatest(String channelId) => _channelMessages
      .listChatMessages(channelId: channelId, limit: ChatMessageOps.pageSize);

  /// Draw the page [_readLatest] brought, opened with the keys held now.
  Future<void> _showLatest(String channelId, APIResponse response) async {
    if (!response.success || state.channelId != channelId) return;

    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    _saved.replace(rows);
    // Rows arrive newest-first; decrypt then restore oldest→newest order.
    final decrypted = await _decryptRows(channelId, rows);
    if (state.channelId != channelId) return;
    // A held send this page shows was stored after all is not put back
    // beside itself.
    _outbox.retireStored(channelId, rows);
    emit(
      state.copyWith(
        // Anything that failed to send in this channel goes back on the end.
        // Without this a "Not sent" row lasts exactly until the first click
        // elsewhere, which is the loss the outbox exists to stop.
        // And so does anything still sending, with how far it has got.
        messages: _outbox.restoreInto(
          decrypted.reversed.toList(),
          channelId,
          fresh: true,
        ),
        hasMoreHistory: data['has_more'] as bool? ?? false,
        // What the server just said replaces the saved copy outright, so a
        // message deleted since it was saved is gone rather than merged back.
        showingSaved: false,
      ),
    );
  }

  /// Catch up on rows newer than what we hold (doorbell / reconnect path).
  Future<void> _fetchAfterLatest() async {
    final channelId = state.channelId;
    if (channelId == null) return;
    // Not while the list is a window into history. "Newer than the newest
    // one held" is the whole conversation from that point on, and appending
    // it would stitch the live end onto a stretch it does not follow.
    if (state.hasNewerHistory) return;

    final response = await _channelMessages.listChatMessages(
      channelId: channelId,
      afterId: ChatMessageOps.latestId(state.messages),
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.channelId != channelId) return;

    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return;
    _saved.merge(rows);

    final incoming = await _decryptRows(channelId, rows); // oldest-first
    // Switched away while they were opened: they are not the open channel's.
    if (incoming.isEmpty || state.channelId != channelId) return;

    // A held send that is among them was stored after all: its row goes,
    // and the stored one takes its place.
    final stored = _outbox.retireStored(channelId, rows);
    var current = state.messages;
    for (final pendingId in stored.pendingIds) {
      current = ChatMessageOps.removePending(current, pendingId);
    }
    final result = ChatMessageOps.mergeIncoming(
      current: current,
      incoming: incoming,
      claimed: stored.rowIds,
    );
    if (result.fresh.isEmpty) {
      if (stored.pendingIds.isNotEmpty) emit(state.copyWith(messages: current));
      return;
    }

    _outbox.dropRetired(result.retired);
    emit(state.copyWith(messages: result.merged));

    final freshIncoming = result.fresh.where((m) => !m.isMine).toList();
    if (freshIncoming.isNotEmpty) _onFreshIncoming(freshIncoming);
  }

  /// The feed is back after a dropped connection: read the newest page again
  /// and fold it into what is loaded ([ChatMessageOps.reconcileNewest]), so
  /// what was edited, deleted, reacted to or pinned meanwhile shows — not
  /// only what was sent.
  Future<void> _rereadNewest() async {
    final channelId = state.channelId;
    if (channelId == null || state.hasNewerHistory) return;

    final response = await _readLatest(channelId);
    if (!response.success || state.channelId != channelId) return;
    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    final hasMore = data['has_more'] as bool? ?? false;
    _saved.replace(rows);
    final page = await _decryptRows(channelId, rows);
    if (state.channelId != channelId || state.hasNewerHistory) return;

    final stored = _outbox.retireStored(channelId, rows);
    var current = state.messages;
    for (final pendingId in stored.pendingIds) {
      current = ChatMessageOps.removePending(current, pendingId);
    }
    final result = ChatMessageOps.reconcileNewest(
      current: current,
      page: page.reversed.toList(),
      floor: hasMore ? ChatMessageOps.floorOf(rows) : null,
      claimed: stored.rowIds,
    );
    _outbox.dropRetired(result.retired);
    emit(
      state.copyWith(
        messages: result.merged,
        hasMoreHistory: result.replaced ? hasMore : null,
      ),
    );

    final freshIncoming = result.fresh.where((m) => !m.isMine).toList();
    if (freshIncoming.isNotEmpty) _onFreshIncoming(freshIncoming);
  }

  /// Fetch one message by id, when a doorbell named it and the catch-up read
  /// did not bring it back.
  ///
  /// [_fetchAfterLatest] asks for rows newer than the newest one held, so a
  /// message missed once is unreachable the moment a later one arrives: the
  /// only thing that would show it again is reopening the channel. This asks
  /// for that row alone.
  Future<void> fetchMissingMessage(String messageId) async {
    final channelId = state.channelId;
    final id = int.tryParse(messageId);
    if (channelId == null || id == null) return;
    if (state.messages.any((message) => message.id == messageId)) return;
    // A row that arrived while the reader is back in history belongs after
    // messages that are not loaded, not at the end of what is.
    if (state.hasNewerHistory) return;

    final response = await _channelMessages.getChatMessage(
      channelId: channelId,
      messageId: id,
    );
    if (!response.success || state.channelId != channelId) return;

    final row = (response.data as Map<String, dynamic>)['message'];
    if (row == null) return; // deleted in the meantime
    final fetched = (row as Map).cast<String, dynamic>();
    _saved.merge([fetched]);
    final decrypted = await _decryptRows(channelId, [fetched]);
    if (decrypted.isEmpty || state.channelId != channelId) return;

    final result = ChatMessageOps.mergeIncoming(
      current: state.messages,
      incoming: decrypted,
    );
    if (result.fresh.isEmpty) return;
    emit(state.copyWith(messages: result.merged));
    final freshIncoming = result.fresh.where((m) => !m.isMine).toList();
    if (freshIncoming.isNotEmpty) _onFreshIncoming(freshIncoming);
  }

  /// Look up one message a reply names, without putting it in the list.
  ///
  /// Deliberately not [fetchMissingMessage]: that merges the row into the
  /// conversation, and a message from five hundred back sitting directly
  /// above a recent one is a hole in the history drawn as if it were not
  /// there. This answers the quote and nothing else.
  ///
  /// The three outcomes are the point — see [QuotedMessage]. A row that
  /// comes back and fails verification is `unknown`, not `deleted`: it is
  /// dropped like any other forgery, and saying "deleted" would be claiming
  /// something about a message this client refuses to believe in.
  ///
  /// Asked together with the other quotes the same frame asks about
  /// ([QuoteBatcher]): a page of replies is one read, not one each.
  Future<QuotedMessage> fetchQuoted(String messageId) async {
    final channelId = state.channelId;
    if (channelId == null || int.tryParse(messageId) == null) {
      return const QuotedMessage.unknown();
    }
    return _quotes.lookUp(channelId, messageId);
  }

  Future<Map<String, QuotedMessage>> _readQuoted(
    String channelId,
    List<String> ids,
  ) async {
    final response = await _channelMessages.getChatMessages(
      channelId: channelId,
      messageIds: [for (final id in ids) int.parse(id)],
    );
    return QuotedMessage.settleMany(
      response,
      ids: ids,
      stillOpen: () => state.channelId == channelId,
      open: (rows) => _decryptRows(channelId, rows),
    );
  }

  /// Put [messageId] in the list by loading a **window** around it, and
  /// answer whether it worked.
  ///
  /// This used to page backwards one screen at a time until the message
  /// turned up, which is the obvious thing and the wrong one. Answering a
  /// message a thousand back meant twenty-odd round trips in a row, twenty-odd
  /// rebuilds of a list growing by fifty each time, and a thousand messages
  /// left in memory to show one — about a second of locked UI, and the
  /// history of the entire channel as a side effect.
  ///
  /// So: two requests, one emit, fifty rows. The reader lands on a stretch of
  /// history rather than at the end of a long crawl through it, and
  /// [ChannelChatState.hasNewerHistory] is what says the list is no longer
  /// the live tail.
  Future<bool> showAround(String messageId) async =>
      await _around(messageId) == AroundOutcome.shown;

  /// Asks the open list to go to a message from outside it: the pinned list,
  /// or [openAt]. The list takes a request and sets it back to null, and one
  /// made before the list was built waits for it.
  final ValueNotifier<String?> jumpRequests = ValueNotifier(null);

  /// Go to [messageId] in the open conversation — a search result — and say
  /// what was found. A message already loaded is gone to at once; one further
  /// back is loaded with the history round it first, as [showAround] does.
  /// The conversation is opened first, the usual way, and this follows.
  Future<AroundOutcome> openAt(String messageId) async {
    final outcome = await _around(messageId);
    if (outcome == AroundOutcome.shown && !isClosed) {
      jumpRequests.value = messageId;
    }
    return outcome;
  }

  /// [showAround], saying what it found. A message the server no longer has
  /// is put right in the search index on the way ([SearchFeed.gone]).
  Future<AroundOutcome> _around(String messageId) async {
    final channelId = state.channelId;
    final id = int.tryParse(messageId);
    if (channelId == null || id == null) return AroundOutcome.failed;
    if (state.messages.any((m) => m.id == messageId)) {
      return AroundOutcome.shown;
    }

    emit(state.copyWith(isLoadingMore: true));

    // The message itself comes with the older half: `beforeId` is exclusive,
    // so it is asked for by its own id plus one rather than fetched a third
    // time.
    // Together: the reader is waiting on the two halves, not one then the other.
    final (older, newer) = await (
      _channelMessages.listChatMessages(
        channelId: channelId,
        beforeId: id + 1,
        limit: ChatMessageOps.windowHalf,
      ),
      _channelMessages.listChatMessages(
        channelId: channelId,
        afterId: id,
        limit: ChatMessageOps.windowHalf,
      ),
    ).wait;
    if (state.channelId != channelId) return AroundOutcome.failed;
    if (!older.success || !newer.success) {
      emit(state.copyWith(isLoadingMore: false));
      return AroundOutcome.failed;
    }

    final olderData = older.data as Map<String, dynamic>;
    final newerData = newer.data as Map<String, dynamic>;
    final olderRows = (olderData['messages'] as List)
        .cast<Map<String, dynamic>>();
    final newerRows = (newerData['messages'] as List)
        .cast<Map<String, dynamic>>();

    final before = await _decryptRows(channelId, olderRows); // newest-first
    final after = await _decryptRows(channelId, newerRows);
    if (state.channelId != channelId) return AroundOutcome.failed;

    final window = ChatMessageOps.windowAround(
      messageId,
      older: before,
      newer: after,
      newerRowCount: newerRows.length,
    );
    if (window == null) {
      emit(state.copyWith(isLoadingMore: false));
      final outcome = AroundOutcome.judge(
        id,
        landed: false,
        olderRows: olderRows,
      );
      _noteGone(channelId, id, outcome);
      return outcome;
    }

    emit(
      state.copyWith(
        messages: window.messages,
        hasMoreHistory: olderData['has_more'] as bool? ?? false,
        hasNewerHistory: window.hasNewer,
        isLoadingMore: false,
      ),
    );
    return AroundOutcome.shown;
  }

  void _noteGone(String channelId, int id, AroundOutcome outcome) {
    final slot = _searchSlot(channelId);
    if (slot == null) return;
    final follow = _server?.devicesFollow(channelId: channelId) ?? false;
    unawaited(SearchFeed.instance.gone(slot, id, outcome, follow: follow));
  }

  /// Scroll-down pagination, the mirror of [loadMoreHistory]. Only ever runs
  /// while the list is a window into history; at the live tail there is
  /// nothing newer to fetch and [ChannelChatState.hasNewerHistory] is false.
  Future<void> loadNewerHistory() async {
    final channelId = state.channelId;
    if (channelId == null ||
        !state.hasNewerHistory ||
        state.isLoadingMore ||
        state.messages.isEmpty) {
      return;
    }
    emit(state.copyWith(isLoadingMore: true));

    final response = await _channelMessages.listChatMessages(
      channelId: channelId,
      afterId: ChatMessageOps.latestId(state.messages),
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.channelId != channelId) {
      emit(state.copyWith(isLoadingMore: false));
      return;
    }

    final rows = (response.data as Map<String, dynamic>)['messages'] as List;
    final newer = await _decryptRows(
      channelId,
      rows.cast<Map<String, dynamic>>(),
    );
    if (state.channelId != channelId) return;
    emit(
      state.copyWith(
        messages: [...state.messages, ...newer],
        // Short page: there was nothing more to come, so this is the present
        // again and the way back can go away.
        hasNewerHistory: rows.length >= ChatMessageOps.pageSize,
        isLoadingMore: false,
      ),
    );
  }

  /// Leave a history window and go back to the live end of the channel.
  Future<void> returnToPresent() async {
    final channelId = state.channelId;
    if (channelId == null || !state.hasNewerHistory) return;
    emit(state.copyWith(isLoadingMore: true, hasNewerHistory: false));
    await _fetchLatest(channelId);
    if (state.channelId == channelId) {
      emit(state.copyWith(isLoadingMore: false));
    }
  }

  /// Re-read one message a change doorbell named, and apply whatever happened
  /// to it: an edit swaps the row in place, a delete takes it off the list.
  ///
  /// Both used to be invisible to anyone already in the channel. The doorbell
  /// they rang sent everyone to [_fetchAfterLatest], which asks for rows
  /// *newer* than the newest one held — and an edited message is not a new one,
  /// so the answer was always empty. The change showed up when the channel was
  /// next opened, and not before.
  ///
  /// A message outside the loaded window is only passed on to any quote of
  /// it ([quoteChanges]), and a row that fails
  /// verification is kept rather than dropped: the ping is best-effort, and
  /// reopening the channel re-reads everything properly.
  Future<void> refreshMessage(String messageId) async {
    final channelId = state.channelId;
    final id = int.tryParse(messageId);
    if (channelId == null || id == null) return;
    // The bar's rows too: a poll it holds may be older than the page.
    if (state.messageById(messageId) == null) {
      _offPage.ring(messageId);
      return;
    }

    final response = await _channelMessages.getChatMessage(
      channelId: channelId,
      messageId: id,
    );
    if (!response.success || state.channelId != channelId) return;

    final row = (response.data as Map<String, dynamic>)['message'];
    if (row == null) {
      _saved.remove(messageId);
      final slot = _searchSlot(channelId);
      if (slot != null) {
        unawaited(SearchFeed.instance.removed(slot, [messageId]));
      }
      _updateLive(messageId, null);
      emit(
        state.copyWith(
          messages: ChatMessageOps.removeMessage(state.messages, messageId),
        ),
      );
      return;
    }

    final changed = (row as Map).cast<String, dynamic>();
    _saved.update(changed);
    final decrypted = await _decryptRows(channelId, [changed]);
    if (decrypted.isEmpty || state.channelId != channelId) return;
    _updateLive(messageId, decrypted.single);
    emit(
      state.copyWith(
        messages: ChatMessageOps.replaceMessage(
          state.messages,
          decrypted.single,
        ),
      ),
    );
  }

  /// Scroll-up pagination: prepend the page before the oldest loaded row.
  Future<void> loadMoreHistory() async {
    final channelId = state.channelId;
    if (channelId == null ||
        !state.hasMoreHistory ||
        state.isLoadingMore ||
        state.messages.isEmpty) {
      return;
    }
    emit(state.copyWith(isLoadingMore: true));

    final response = await _channelMessages.listChatMessages(
      channelId: channelId,
      beforeId: ChatMessageOps.oldestId(state.messages),
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.channelId != channelId) {
      emit(state.copyWith(isLoadingMore: false));
      return;
    }

    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    final older = await _decryptRows(channelId, rows); // newest-first page
    if (state.channelId != channelId) return;
    emit(
      state.copyWith(
        messages: [...older.reversed, ...state.messages],
        hasMoreHistory: data['has_more'] as bool? ?? false,
        isLoadingMore: false,
      ),
    );
  }
}
