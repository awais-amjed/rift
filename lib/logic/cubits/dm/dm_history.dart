part of 'dm_cubit.dart';

/// Over the cubit-part budget and one job: opening a conversation and paging
/// it.
///
/// The open conversation: opening it, and paging its history. Turning the rows
/// into messages is [_DmDecryptMixin].
mixin _DmHistoryMixin on Cubit<DmState>, _DmDecryptMixin {
  DmsApi get _dms;

  /// Messages a doorbell named that are not on the page, for a quote of one
  /// to be fetched again ([OffPageChanges]).
  final OffPageChanges _offPage = OffPageChanges();

  /// See [OffPageChanges].
  Stream<String> get quoteChanges => _offPage.stream;

  /// The quotes a frame asks about, read at once per conversation.
  late final QuoteBatcher<String> _quotes = QuoteBatcher(_readQuoted);

  /// See the send mixin. Read here to put failed sends back under a freshly
  /// fetched page, and to forget one the server turns out to have stored.
  Outbox get _outbox;

  /// The open peer just sent a message — used to clear their typing indicator.
  void _onOpenPeerMessage();

  void _joinPeerTopic(String peerId);
  void _leavePeerTopic();

  /// Implemented by the requests mixin: where the two stand, read alone or
  /// taken from `dm_open`.
  Future<void> refreshOpenLinkState();
  Future<void> _applyLinkState(String peerId, APIResponse response);

  /// Implemented by the call log mixin.
  void _takeOpenedCalls(String peerId, List<dynamic>? calls, String? sinceId);

  /// Implemented by the set-aside mixin: a conversation opened or closed on
  /// purpose replaces the one set aside.
  void _forgetSetAside();

  /// The open conversation's saved copy — see [SavedConversation].
  SavedConversation get _saved;

  /// A message rang while the conversation was opening. The page being
  /// fetched may have been read before it was stored, and the bell is not
  /// rung twice, so the open reads after its page once it is ready.
  bool _rangWhileOpening = false;
  Server? get _savedServer;
  String? get _seed;

  /// Opens (or starts) the conversation with [peerId]. [peerChatKey] comes
  /// from the conversation row or the member picker.
  Future<void> openConversation({
    required String peerId,
    required String peerName,
    required String? peerChatKey,
    bool again = false,
  }) async {
    if (state.openPeerId == peerId && state.chatStatus == DmChatStatus.ready) {
      return;
    }
    _forgetSetAside();
    // Before the state moves on: the flush reads the conversation being left.
    unawaited(_saved.flush(leaving: true));
    _rangWhileOpening = false;
    final samePeer = state.openPeerId == peerId;

    // [again] is a retry over the saved copy: it stays on screen, and so does
    // the composer under it with whatever was typed.
    //
    // Nothing of the last conversation is carried into this one: its typing
    // line, its calls, where it stood with its peer, a history window or a
    // page still loading. Kept, they were drawn under the new person until
    // something happened to replace each, and a page left loading stopped
    // paging in every conversation after.
    emit(
      state.copyWith(
        openPeerId: peerId,
        openPeerName: peerName,
        chatStatus: DmChatStatus.loading,
        messages: again ? null : const [],
        hasMoreHistory: again ? null : false,
        clearError: true,
        loadFailed: false,
        showingSaved: again ? null : false,
        hasNewerHistory: again ? null : false,
        isLoadingMore: false,
        clearTyping: !samePeer,
        calls: samePeer ? null : const [],
        openLinkState: samePeer ? null : DmLinkState.open,
        clearOpenPeerPolicy: !samePeer,
      ),
    );

    final key = await _dmKeyFor(peerId, peerChatKey);
    if (state.openPeerId != peerId) return;
    if (key == null) {
      emit(
        state.copyWith(
          chatStatus: DmChatStatus.error,
          error:
              '$peerName has not enabled encrypted chat yet — they need to '
              'open the app once.',
        ),
      );
      return;
    }

    // The key is worked out on this device, so the saved copy can be opened
    // before anything is asked of the server.
    await _drawSaved(peerId);
    if (state.openPeerId != peerId) return;

    _joinPeerTopic(peerId);
    // Where the two stand, the page and the calls beside it, in one request
    // (self-host 086); a server before it is asked the three.
    final opening = await _dms.openDm(
      peerId: peerId,
      limit: ChatMessageOps.pageSize,
    );
    if (state.openPeerId != peerId) return;
    final bool fetched;
    if (opening == null) {
      unawaited(refreshOpenLinkState());
      fetched = await _fetchLatest(peerId);
    } else {
      final linkState = opening.linkState;
      unawaited(
        linkState == null
            ? refreshOpenLinkState()
            : _applyLinkState(peerId, linkState),
      );
      fetched = await _showLatest(peerId, opening.page);
      if (fetched) {
        _takeOpenedCalls(peerId, opening.calls, opening.callsSinceId);
      }
    }
    if (state.openPeerId != peerId) return;
    // A saved copy is kept on screen when the page could not be fetched,
    // saying so in the composer's place. Without one there is nothing to
    // show, and the conversation says it could not be loaded.
    emit(
      state.copyWith(
        chatStatus: fetched ? DmChatStatus.ready : DmChatStatus.error,
        loadFailed: !fetched && !state.showingSaved,
      ),
    );
    if (fetched && _rangWhileOpening) {
      _rangWhileOpening = false;
      unawaited(_fetchAfterLatest());
    }
  }

  /// A message rang for the open conversation — see [_rangWhileOpening].
  void _catchUpOpen() {
    switch (state.chatStatus) {
      case DmChatStatus.ready:
        unawaited(_fetchAfterLatest());
      case DmChatStatus.loading:
        _rangWhileOpening = true;
      case DmChatStatus.error || DmChatStatus.closed:
    }
  }

  /// Open the conversation again after it failed to load — the saved copy's
  /// "Try again".
  Future<void> retryOpen() async {
    final peerId = state.openPeerId;
    if (peerId == null) return;
    await openConversation(
      peerId: peerId,
      peerName: state.openPeerName ?? '',
      // Already worked out when it was first opened.
      peerChatKey: null,
      again: state.showingSaved,
    );
  }

  void closeConversation() {
    _forgetSetAside();
    unawaited(_saved.flush(leaving: true));
    _leavePeerTopic();
    emit(state.copyWith(closeConversation: true));
  }

  Future<void> _drawSaved(String peerId) async {
    final server = _savedServer;
    if (server == null) return;
    final saved = await _saved.open(
      _seed,
      MessageCacheSlot.serverDm(
        supabaseUrl: server.supabaseUrl,
        serverId: server.id,
        peerId: peerId,
      ),
      latestPage: () async {
        // Only while this cubit is still on that server: the read goes to the
        // one it is on now, and an empty answer from another would be saved
        // as this conversation having been emptied.
        final current = _server;
        if (current?.id != server.id ||
            current?.supabaseUrl != server.supabaseUrl) {
          return null;
        }
        final response = await _dms.listDms(
          peerId: peerId,
          limit: ChatMessageOps.pageSize,
        );
        if (!response.success) return null;
        final data = response.data as Map<String, dynamic>;
        return (data['messages'] as List).cast<Map<String, dynamic>>();
      },
    );
    if (saved == null || state.openPeerId != peerId) return;
    // Not fed to search: the copy may hold what was deleted since.
    final messages = await _openRows(peerId, SavedConversation.rowsOf(saved));
    if (state.openPeerId != peerId ||
        state.chatStatus != DmChatStatus.loading) {
      return;
    }
    emit(
      state.copyWith(
        // With what is still sending, or failed to, on the end.
        messages: _outbox.restoreInto(messages.reversed.toList(), peerId),
        showingSaved: true,
      ),
    );
  }

  /// Whether the newest page arrived. False leaves whatever was drawn.
  Future<bool> _fetchLatest(String peerId) async => _showLatest(
    peerId,
    await _dms.listDms(peerId: peerId, limit: ChatMessageOps.pageSize),
  );

  /// Draws [response], the newest page of [peerId]'s conversation, over
  /// whatever is on screen. False when it failed or another conversation
  /// opened meanwhile.
  Future<bool> _showLatest(String peerId, APIResponse response) async {
    if (!response.success || state.openPeerId != peerId) return false;

    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    _saved.replace(rows);
    final decrypted = await _decryptRows(peerId, rows);
    // Opened while these were being read: they are not that conversation's.
    if (state.openPeerId != peerId) return false;
    // A held send this page shows was stored after all is not put back
    // beside itself.
    _outbox.retireStored(peerId, rows);
    emit(
      state.copyWith(
        // Anything that failed to send to this peer goes back on the end.
        // And anything still sending, with how far it has got.
        messages: _outbox.restoreInto(
          decrypted.reversed.toList(),
          peerId,
          fresh: true,
        ),
        hasMoreHistory: data['has_more'] as bool? ?? false,
        // Replaced outright, so what was deleted since the copy was saved is
        // gone rather than merged back.
        showingSaved: false,
      ),
    );
    return true;
  }

  Future<void> _fetchAfterLatest() async {
    final peerId = state.openPeerId;
    if (peerId == null) return;
    // Not while the list is a window into history: "newer than the newest
    // one held" is everything from that point on, and appending it would
    // stitch the live end onto a stretch it does not follow.
    if (state.hasNewerHistory) return;

    final response = await _dms.listDms(
      peerId: peerId,
      afterId: ChatMessageOps.latestId(state.messages),
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.openPeerId != peerId) return;

    final rows = ((response.data as Map<String, dynamic>)['messages'] as List)
        .cast<Map<String, dynamic>>();
    if (rows.isEmpty) return;
    _saved.merge(rows);

    final incoming = await _decryptRows(peerId, rows);
    // Another conversation was opened while they were read.
    if (incoming.isEmpty || state.openPeerId != peerId) return;

    // A held send that is among them was stored after all: its row goes,
    // and the stored one takes its place.
    final stored = _outbox.retireStored(peerId, rows);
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

    if (result.fresh.any((m) => !m.isMine)) _onOpenPeerMessage();
  }

  /// The connection is back after dropping: read the newest page again and
  /// fold it into what is loaded ([ChatMessageOps.reconcileNewest]), so what
  /// was edited, deleted, reacted to or pinned meanwhile shows — not only
  /// what was sent. A conversation still opening reads it once it has.
  void _rereadOpen() {
    switch (state.chatStatus) {
      case DmChatStatus.ready:
        unawaited(_rereadNewest());
      case DmChatStatus.loading:
        _rangWhileOpening = true;
      case DmChatStatus.error || DmChatStatus.closed:
    }
  }

  Future<void> _rereadNewest() async {
    final peerId = state.openPeerId;
    if (peerId == null || state.hasNewerHistory) return;

    final response = await _dms.listDms(
      peerId: peerId,
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.openPeerId != peerId) return;
    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    final hasMore = data['has_more'] as bool? ?? false;
    _saved.replace(rows);
    final page = await _decryptRows(peerId, rows);
    if (state.openPeerId != peerId || state.hasNewerHistory) return;

    final stored = _outbox.retireStored(peerId, rows);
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

    if (result.fresh.any((m) => !m.isMine)) _onOpenPeerMessage();
  }

  /// Look up one message a reply names, without putting it in the list.
  ///
  /// Three outcomes, kept apart on purpose — see [QuotedMessage]. A row that
  /// comes back and fails verification answers `unknown` rather than
  /// `deleted`: it is dropped like any other forgery, and "deleted" would be
  /// a claim about a message this client refuses to believe in.
  ///
  /// Asked together with the other quotes the same frame asks about
  /// ([QuoteBatcher]): a page of replies is one read, not one each.
  Future<QuotedMessage> fetchQuoted(String messageId) async {
    final peerId = state.openPeerId;
    if (peerId == null || int.tryParse(messageId) == null) {
      return const QuotedMessage.unknown();
    }
    return _quotes.lookUp(peerId, messageId);
  }

  Future<Map<String, QuotedMessage>> _readQuoted(
    String peerId,
    List<String> ids,
  ) async {
    final response = await _dms.getDmMessages(
      messageIds: [for (final id in ids) int.parse(id)],
    );
    return QuotedMessage.settleMany(
      response,
      ids: ids,
      stillOpen: () => state.openPeerId == peerId,
      open: (rows) => _decryptRows(peerId, rows),
    );
  }

  /// Put [messageId] in the list by loading a **window** around it, and
  /// answer whether it worked.
  ///
  /// Two requests and one emit, rather than paging backwards a screen at a
  /// time until it turns up — see `ChannelChatCubit.showAround` for what
  /// that cost. The reader lands on a stretch of history, and
  /// `hasNewerHistory` is what says the list is no longer the live tail.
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
    final peerId = state.openPeerId;
    final id = int.tryParse(messageId);
    if (peerId == null || id == null) return AroundOutcome.failed;
    if (state.messages.any((m) => m.id == messageId)) {
      return AroundOutcome.shown;
    }

    emit(state.copyWith(isLoadingMore: true));

    // `beforeId` is exclusive, so the target rides in with the older half
    // rather than being fetched a third time.
    // Together: the reader is waiting on the two halves, not one then the other.
    final (older, newer) = await (
      _dms.listDms(
        peerId: peerId,
        beforeId: id + 1,
        limit: ChatMessageOps.windowHalf,
      ),
      _dms.listDms(
        peerId: peerId,
        afterId: id,
        limit: ChatMessageOps.windowHalf,
      ),
    ).wait;
    if (state.openPeerId != peerId) return AroundOutcome.failed;
    if (!older.success || !newer.success) {
      emit(state.copyWith(isLoadingMore: false));
      return AroundOutcome.failed;
    }

    final olderData = older.data as Map<String, dynamic>;
    final newerData = newer.data as Map<String, dynamic>;
    final newerRows = (newerData['messages'] as List)
        .cast<Map<String, dynamic>>();

    final olderRows = (olderData['messages'] as List)
        .cast<Map<String, dynamic>>();
    final before = await _decryptRows(peerId, olderRows);
    final after = await _decryptRows(peerId, newerRows);
    if (state.openPeerId != peerId) return AroundOutcome.failed;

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
      _noteGone(peerId, id, outcome);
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

  void _noteGone(String peerId, int id, AroundOutcome outcome) {
    final slot = _searchSlot(peerId);
    if (slot == null) return;
    final follow = _server?.devicesFollow() ?? false;
    unawaited(SearchFeed.instance.gone(slot, id, outcome, follow: follow));
  }

  /// Scroll-down pagination, the mirror of [loadMoreHistory]. Only runs
  /// while the list is a window into history.
  Future<void> loadNewerHistory() async {
    final peerId = state.openPeerId;
    if (peerId == null ||
        !state.hasNewerHistory ||
        state.isLoadingMore ||
        state.messages.isEmpty) {
      return;
    }
    emit(state.copyWith(isLoadingMore: true));

    final response = await _dms.listDms(
      peerId: peerId,
      afterId: ChatMessageOps.latestId(state.messages),
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.openPeerId != peerId) {
      emit(state.copyWith(isLoadingMore: false));
      return;
    }

    final rows = (response.data as Map<String, dynamic>)['messages'] as List;
    final newer = await _decryptRows(peerId, rows.cast<Map<String, dynamic>>());
    if (state.openPeerId != peerId) return;
    emit(
      state.copyWith(
        messages: [...state.messages, ...newer],
        hasNewerHistory: rows.length >= ChatMessageOps.pageSize,
        isLoadingMore: false,
      ),
    );
  }

  /// Leave a history window and go back to the live end of the conversation.
  Future<void> returnToPresent() async {
    final peerId = state.openPeerId;
    if (peerId == null || !state.hasNewerHistory) return;
    emit(state.copyWith(isLoadingMore: true, hasNewerHistory: false));
    final fetched = await _fetchLatest(peerId);
    // Not fetched, the list is still the window it was, and says so: called
    // live, arrivals were added to its end and paging on skipped the gap.
    if (state.openPeerId == peerId) {
      emit(
        state.copyWith(
          isLoadingMore: false,
          hasNewerHistory: fetched ? null : true,
        ),
      );
    }
  }

  /// Re-read one message the peer said changed, and apply what happened: an
  /// edit swaps it in place, a delete takes it off the list.
  ///
  /// Neither reached an open conversation before — the DM edit path rang no
  /// doorbell at all, so the peer saw the old text until they reopened.
  ///
  /// A message outside the loaded window is only passed on to any quote of
  /// it ([quoteChanges]), and a row that fails verification is kept rather
  /// than dropped.
  Future<void> refreshMessage(String messageId) async {
    final peerId = state.openPeerId;
    final id = int.tryParse(messageId);
    if (peerId == null || id == null) return;
    if (!state.messages.any((m) => m.id == messageId)) {
      _offPage.ring(messageId);
      return;
    }

    final response = await _dms.getDmMessage(messageId: id);
    if (!response.success || state.openPeerId != peerId) return;

    final row = (response.data as Map<String, dynamic>)['message'];
    if (row == null) {
      _saved.remove(messageId);
      final slot = _searchSlot(peerId);
      if (slot != null) {
        unawaited(SearchFeed.instance.removed(slot, [messageId]));
      }
      emit(
        state.copyWith(
          messages: ChatMessageOps.removeMessage(state.messages, messageId),
        ),
      );
      return;
    }

    final changed = (row as Map).cast<String, dynamic>();
    _saved.update(changed);
    final decrypted = await _decryptRows(peerId, [changed]);
    if (decrypted.isEmpty || state.openPeerId != peerId) return;
    emit(
      state.copyWith(
        messages: ChatMessageOps.replaceMessage(
          state.messages,
          decrypted.single,
        ),
      ),
    );
  }

  Future<void> loadMoreHistory() async {
    final peerId = state.openPeerId;
    if (peerId == null ||
        !state.hasMoreHistory ||
        state.isLoadingMore ||
        state.messages.isEmpty) {
      return;
    }
    emit(state.copyWith(isLoadingMore: true));

    final response = await _dms.listDms(
      peerId: peerId,
      beforeId: ChatMessageOps.oldestId(state.messages),
      limit: ChatMessageOps.pageSize,
    );
    if (!response.success || state.openPeerId != peerId) {
      emit(state.copyWith(isLoadingMore: false));
      return;
    }

    final data = response.data as Map<String, dynamic>;
    final rows = (data['messages'] as List).cast<Map<String, dynamic>>();
    final older = await _decryptRows(peerId, rows);
    if (state.openPeerId != peerId) return;
    emit(
      state.copyWith(
        messages: [...older.reversed, ...state.messages],
        hasMoreHistory: data['has_more'] as bool? ?? false,
        isLoadingMore: false,
      ),
    );
  }
}
