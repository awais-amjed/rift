part of 'channel_chat_cubit.dart';

/// Polls in the open channel: posting one, voting, ending it, and keeping the
/// counts current.
///
/// Over the cubit-part budget and one job: a channel's polls.
///
/// A poll is two halves. Its question and options are sealed in the body
/// like any message (in the clear where the channel's encryption is off); its rules — how many options, one pick or several, when
/// it closes — are on the row in the clear, because the server enforces them.
/// Votes are counted by the server and read back as totals: nothing here, or
/// anywhere a member can reach, learns who voted for what.
mixin _ChannelChatPollsMixin on Cubit<ChannelChatState> {
  MessageCacheSlot? _searchSlot(String channelId);
  Server? get _server;
  ChannelMessagesApi get _channelMessages;
  PinsPollsApi get _pinsPolls;
  VaultCubit get _vaultCubit;
  CryptoRepository get _crypto;
  Map<int, Uint8List> get _keys;
  int get _currentKeyVersion;
  bool get _plainChannel;
  SavedConversation get _saved;

  Future<void> refreshMessage(String messageId);

  /// Polls with a vote on its way — see [vote].
  final Set<String> _voting = {};

  /// Polls whose counts came with the channel's opening (self-host 083), so
  /// the rows' decrypting does not ask about them again. A vote's ring asks
  /// regardless.
  final Set<int> _talliesAnswered = {};

  /// Keep the counts an opening brought, or forget the last channel's when
  /// it brought none.
  void _seedTallies(Map<String, dynamic>? answered) {
    _talliesAnswered.clear();
    if (answered == null || answered.isEmpty) return;
    _talliesAnswered.addAll(answered.keys.map(int.tryParse).nonNulls);
    emit(
      state.copyWith(
        pollTallies: PollOps.mergeTallies(state.pollTallies, answered),
      ),
    );
  }

  /// Post a poll asking [body], open for [duration].
  ///
  /// [notEncrypted] is what the dialog told its author. A poll they were told
  /// only the channel could read is not sent in the clear because encryption
  /// went off while they wrote it: it is refused, and the dialog, which now
  /// says so, can post it again.
  ///
  /// Not drawn until the server has it. A pending row is how an ordinary
  /// message appears at once, and it works because the text is the whole of
  /// it; a poll is also its rules, and the closing time the server settles on
  /// is the one to show.
  Future<bool> sendPoll(
    PollBody body, {
    required bool multiple,
    required Duration duration,
    required bool notEncrypted,
  }) async {
    final channelId = state.channelId;
    final server = _server;
    final user = server?.user;
    // Read before anything is awaited, as a send reads them: a key taken in
    // meanwhile would label this key with the next version.
    final keyVersion = _currentKeyVersion;
    final key = _keys[keyVersion];
    final plain = _plainChannel;
    final messagesApi = _channelMessages;
    if (channelId == null ||
        server == null ||
        user == null ||
        (key == null && !plain) ||
        state.status != ChannelChatStatus.ready) {
      return false;
    }
    if (plain && !notEncrypted) {
      emit(
        state.copyWith(
          notice: Notice.error(
            'Encryption was turned off in this channel. Post again to send '
            'the poll anyway.',
          ),
        ),
      );
      return false;
    }

    try {
      final identity = await _vaultCubit.getIdentityForHost(
        Uri.parse(server.supabaseUrl).host,
        serverId: server.id,
        version: server.keyVersion,
      );
      final sealedBody = MessageBody(poll: body).encode();
      final envelope = plain
          ? await _crypto.signPlaintext(
              plaintext: sealedBody,
              signingKeyPair: identity.keyPair,
              contextId: channelId,
            )
          : await _crypto.sealMessage(
              plaintext: sealedBody,
              messageKey: key!,
              signingKeyPair: identity.keyPair,
              contextId: channelId,
              keyVersion: keyVersion,
            );
      final rules = PollRules(
        options: body.options.length,
        multiple: multiple,
        closesAt: DateTime.now().add(duration),
      );
      final response = await messagesApi.sendChatMessage(
        channelId: channelId,
        envelope: envelope.toJson(),
        poll: rules.toJson(),
      );
      if (!response.success) {
        emit(
          state.copyWith(
            notice: Notice.error(response.error ?? 'Could not post poll'),
          ),
        );
        return false;
      }
      if (state.channelId != channelId) return true;

      final data = response.data as Map<String, dynamic>;
      final posted = ChatMessage(
        id: '${data['id']}',
        authorId: user.id,
        authorName: user.displayName,
        text: '',
        sentAt: DateTime.parse(data['created_at'] as String),
        isMine: true,
        isEncrypted: !plain,
        inPlainChannel: plain,
        poll: PollOps.fromRow(data, body),
      );
      final slot = _searchSlot(channelId);
      if (slot != null) unawaited(SearchFeed.instance.messages(slot, [posted]));
      emit(
        state.copyWith(
          // Claimed already: a poll has no pending bubble, and its empty text
          // would otherwise retire one a file-only send is drawing.
          messages: ChatMessageOps.mergeIncoming(
            current: state.messages,
            incoming: [posted],
            claimed: {posted.id},
          ).merged,
          pollTallies: {
            ...state.pollTallies,
            posted.id: PollTally.empty(body.options.length),
          },
        ),
      );
      _saved.noteSent();
      return true;
    } catch (e) {
      HelperMethods.printDebug('[Chat] poll send failed: $e');
      emit(state.copyWith(notice: Notice.error('Could not post poll')));
      return false;
    }
  }

  /// Tap [option] on the poll in [messageId]: vote for it, move the vote to
  /// it, or take it back — whichever that tap means for this poll (see
  /// [PollOps.ballotAfterTap]).
  ///
  /// The ballot sent replaces the whole of this member's vote, so it is built
  /// from the one the server last reported. Not before that has arrived —
  /// a tap then sent just that option and took back the others held in a
  /// several-choice poll (review, Nov 22) — and one tap at a time per poll,
  /// since a second built from the same report would undo the first.
  Future<void> vote(String messageId, int option) async {
    final channelId = state.channelId;
    final id = int.tryParse(messageId);
    final message = state.messageById(messageId);
    final poll = message?.poll;
    if (channelId == null || id == null || poll == null) return;
    final mine = state.pollTallies[messageId]?.mine;
    if (mine == null) {
      unawaited(refreshTalliesFor([message!], again: true));
      return;
    }
    if (!_voting.add(messageId)) return;

    final ballot = PollOps.ballotAfterTap(
      multiple: poll.multiple,
      mine: mine,
      option: option,
    );
    final APIResponse response;
    try {
      response = await _pinsPolls.votePoll(messageId: id, options: ballot);
    } finally {
      _voting.remove(messageId);
    }
    if (!response.success) {
      emit(
        state.copyWith(
          notice: Notice.error(
            PollOps.errorFor(response.error) ?? 'Could not vote',
          ),
        ),
      );
      // A refusal for being closed means the row is out of date; read it.
      unawaited(refreshMessage(messageId));
      return;
    }
    final tally = PollTally.fromJson(response.data);
    if (tally == null || state.channelId != channelId) return;
    emit(state.copyWith(pollTallies: {...state.pollTallies, messageId: tally}));
  }

  /// End the poll in [messageId] now. Its author only.
  Future<void> closePoll(String messageId) async {
    final id = int.tryParse(messageId);
    if (id == null) return;
    final response = await _pinsPolls.closePoll(messageId: id);
    if (!response.success) {
      emit(
        state.copyWith(
          notice: Notice.error(
            PollOps.errorFor(response.error) ?? 'Could not end the poll',
          ),
        ),
      );
      return;
    }
    await refreshMessage(messageId);
  }

  /// Ask how the polls among [messages] stand, and keep the answer.
  ///
  /// Cubit-internal; public only because [_ChannelChatRowsMixin] calls it
  /// (CODE_STYLE §5). Called with every batch of rows decrypted, so it covers
  /// a page of history, a catch-up and a single re-read alike; those leave
  /// out the polls the opening answered. [again] asks about every one.
  Future<void> refreshTalliesFor(
    List<ChatMessage> messages, {
    bool again = false,
  }) async {
    final channelId = state.channelId;
    final ids = [
      for (final id in PollOps.pollIds(messages))
        if (again || !_talliesAnswered.contains(id)) id,
    ];
    if (channelId == null || ids.isEmpty) return;
    final response = await _pinsPolls.pollTallies(messageIds: ids);
    if (!response.success || isClosed || state.channelId != channelId) return;
    final answered =
        (response.data as Map<String, dynamic>)['tallies']
            as Map<String, dynamic>;
    emit(
      state.copyWith(
        pollTallies: PollOps.mergeTallies(state.pollTallies, answered),
      ),
    );
  }

  /// Somebody voted. The ring carries the poll's id and nothing about who.
  void _onPollDoorbell(Map<String, dynamic> payload) {
    if (isClosed) return;
    final messageId = BroadcastPayload.stringOf(payload, 'message_id');
    final poll = messageId == null ? null : state.messageById(messageId);
    if (poll != null) unawaited(refreshTalliesFor([poll], again: true));
  }
}
