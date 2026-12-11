part of 'channel_chat_cubit.dart';

/// Over the cubit-part budget and one job: sending into a channel. Most of it
/// is one send's path — seal, upload each attachment, post, and the four ways
/// that can fail — which reads best in order.
///
/// Sending into a channel, and fetching attachment bytes back for rendering.
mixin _ChannelChatSendMixin on Cubit<ChannelChatState> {
  MessageCacheSlot? _searchSlot(String channelId);
  Server? get _server;
  AttachmentsApi get _attachments;
  ChannelMessagesApi get _channelMessages;
  VoiceBotsApi get _voiceBots;
  MembersApi get _members;
  SavedConversation get _saved;
  VaultCubit get _vaultCubit;
  CryptoRepository get _crypto;
  Map<int, Uint8List> get _keys;
  int get _currentKeyVersion;
  bool get _plainChannel;
  bool get _publicChannel;

  /// Implemented by the cubit class, like [_ChatSweepMixin]'s copy — see the
  /// note in `channel_chat_ready.dart` for why it lives there rather than in a
  /// mixin of its own.
  void _ringKeySweepDoorbell({Iterable<String>? channels});

  /// Sends that did not get out. On the class rather than here because the
  /// history mixin restores from it too (CODE_STYLE §5).
  Outbox get _outbox;

  /// Implemented by [_ChannelChatRowsMixin]. A message built here never went
  /// through `_decryptRows`, so the names it says have to be resolved from
  /// here or they never are — which made the sender the one person who could
  /// not see their own mention light up.
  Future<void> _resolveMentionNames(List<ChatMessage> messages);

  /// Implemented by [_ChannelChatHistoryMixin]: what a retry reads first, in
  /// case the server stored the message after all.
  Future<void> _fetchAfterLatest();

  int _pendingCounter = 0;

  /// Seal, sign, and send a message ([text] and/or [attachments]); shows an
  /// optimistic pending message until the server acknowledges. Attachments are
  /// encrypted + uploaded first.
  ///
  /// Leaving the channel does not stop it. It once did, right after the
  /// files went up: the message was never posted, and its files were left
  /// in storage with nothing pointing at them. Now the send finishes
  /// wherever the reader went, and coming back draws its row with its bar
  /// from the outbox until it lands.
  ///
  /// A failure takes one of two paths, and which one is the whole of
  /// [_failSend]: a server that answered "no" removes the row and says why, a
  /// server that did not answer at all keeps it for a retry.
  ///
  /// [inVoiceChannel] is the call the sender is sitting in, or null. Passed in
  /// rather than read from a cubit here: "I am in this call while I ask" is a
  /// fact about the person sending, and the alternative is this cubit knowing
  /// about LiveKit so it can ask on their behalf.
  ///
  /// [toBotId] is the bot a command was picked for in the `/` menu, which
  /// the line alone cannot name when two bots declare its verb
  /// ([BotCommands.parse]).
  ///
  /// [replyToId] is the message being answered. It is sealed into the body,
  /// never sent as a column, and the author it names is added to the
  /// mentions below so the reply rings — which is the only thing the server
  /// learns about it, and the same thing it learns from an `@`.
  ///
  /// Completes with true when the server refused the message and its row was
  /// taken away, so the composer can give the words back
  /// (`ChatComposer.onSend`).
  Future<bool> sendMessage(
    String text, {
    List<PendingAttachment> attachments = const [],
    Future<PendingLinkPreview?>? preview,
    String? toBotId,
    String? inVoiceChannel,
    String? replyToId,
    bool pingReplyTo = true,
  }) => _sendAndSettle(
    text,
    attachments: attachments,
    preview: preview,
    toBotId: toBotId,
    inVoiceChannel: inVoiceChannel,
    replyToId: replyToId,
    pingReplyTo: pingReplyTo,
  );

  /// [sendMessage], or a retry of [earlier], with its files settled once it
  /// is over.
  Future<bool> _sendAndSettle(
    String text, {
    List<PendingAttachment> attachments = const [],
    Future<PendingLinkPreview?>? preview,
    String? toBotId,
    String? inVoiceChannel,
    String? replyToId,
    bool pingReplyTo = true,
    OutboxEntry? earlier,
  }) async {
    final refused = await _sendMessage(
      text,
      attachments: attachments,
      preview: preview,
      toBotId: toBotId,
      inVoiceChannel: inVoiceChannel,
      replyToId: replyToId,
      pingReplyTo: pingReplyTo,
      earlier: earlier,
    );
    _outbox.settle(attachments, refused: refused);
    return refused;
  }

  /// Whether a message can go out in the open channel now.
  bool get _sendable =>
      state.channelId != null &&
      _server?.user != null &&
      (_keys[_currentKeyVersion] != null || _plainChannel) &&
      state.status == ChannelChatStatus.ready;

  /// [sendMessage] itself; the wrapper settles the files once it is over.
  Future<bool> _sendMessage(
    String text, {
    List<PendingAttachment> attachments = const [],
    Future<PendingLinkPreview?>? preview,
    String? toBotId,
    String? inVoiceChannel,
    String? replyToId,
    bool pingReplyTo = true,
    OutboxEntry? earlier,
  }) async {
    final channelId = state.channelId;
    final server = _server;
    final user = server?.user;
    // Everything about the channel is read now, before anything is awaited:
    // the send goes on if the reader walks away mid-upload, and these all
    // follow whatever is open. Read later, a message sent from one channel
    // was sealed under another's key version, or posted to another server.
    final keyVersion = _currentKeyVersion;
    final key = _keys[keyVersion];
    // Decided once: a switch landing halfway through a send must not leave
    // the text sealed and its files in the clear, or the other way round.
    final plain = _plainChannel;
    final mayGoPlain = _publicChannel;
    final attachmentsApi = _attachments;
    final messagesApi = _channelMessages;
    final membersApi = _members;
    final voiceBots = _voiceBots;
    if (!_sendable || channelId == null || server == null || user == null) {
      return false;
    }
    final searchSlot = _searchSlot(channelId);
    // Where the conversation stood when this message was first sent, for
    // telling it apart from an earlier one should its answer be lost.
    final storedAfter =
        earlier?.storedAfter ?? ChatMessageOps.latestId(state.messages);
    // Each attempt that reached the server and heard nothing back.
    final signatures = {...?earlier?.signatures};
    // What an earlier attempt already uploaded, named again rather than
    // uploaded twice — unless the channel's encryption changed since.
    var uploadedFiles = earlier?.uploaded;
    if (uploadedFiles != null && uploadedFiles.plain != plain) {
      uploadedFiles = null;
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty && attachments.isEmpty) return false;

    // Resolved before the send, against rows already decrypted and verified:
    // a reference to something this client cannot see is one it has no
    // business asserting, so it goes out as an ordinary message instead.
    final answering = replyToId == null
        ? null
        : state.messages.where((m) => m.id == replyToId).firstOrNull;
    final replyId = answering?.id;

    // Decided once, here, before anything is sealed — because it decides
    // *whether* anything is sealed. Unrecognised slashes are not commands and
    // fall through to the ordinary encrypted path (see [BotCommands.parse]).
    final command = attachments.isEmpty
        ? BotCommands.parse(
            trimmed,
            // Only the bots this channel can reach — resolved when the channel
            // opened, with the channel, so a private one offers the bots seated
            // in it. One that cannot read the command must not turn the line
            // plaintext to say so: unparsed, it goes out sealed like any other
            // message.
            state.bots,
            preferBotId: toBotId,
          )
        : null;

    final pendingId = 'pending-${_pendingCounter++}';
    // Held in a local as well as emitted: if this send fails it becomes the
    // row the outbox keeps, and by then the reader may have walked away from
    // the channel — so it cannot be read back out of state.
    final pending = ChatMessage(
      id: pendingId,
      authorId: user.id,
      authorName: user.displayName,
      text: trimmed,
      sentAt: DateTime.now(),
      isMine: true,
      isPending: true,
      // The badge has to be on the row from the moment it appears. This is the
      // one message whose *sender* chose to send it in the clear, and the send
      // is exactly when they want to see that confirmed — waiting for a reload
      // to admit it would be the worst timing available.
      isEncrypted: command == null && !plain,
      inPlainChannel: plain,
      isCommand: command != null,
      replyToId: replyId,
    );
    // Show the text immediately; attachments appear once uploaded. Kept in
    // the outbox while it goes, so leaving the channel and coming back finds
    // the row, and how far its files have got.
    emit(state.copyWith(messages: [...state.messages, pending]));
    _outbox.sending(channelId, pending);
    bool open() => state.channelId == channelId;
    // And resolve the names it says, the same way an arriving row does. Not
    // awaited, for the same reason: the message renders now, and a mention
    // nobody has resolved yet draws as the text that was typed.
    unawaited(_resolveMentionNames([pending]));

    // How a failure here is held for a retry.
    OutboxEntry heldAs(ChatMessage row) => OutboxEntry(
      destination: channelId,
      scope: server.id,
      row: row,
      attachments: attachments,
      toBotId: command?.bot.id,
      pingReplyTo: pingReplyTo,
      preview: preview,
      signatures: signatures,
      storedAfter: storedAfter,
      uploaded: uploadedFiles,
    );

    try {
      Future<APIResponse> uploadOne(
        PendingAttachment file, {
        TransferProgress? onProgress,
      }) => attachmentsApi.uploadStaged(
        file,
        scopePrefix: channelId,
        onProgress: onProgress,
        // A file sealed beside a message anybody can read would protect
        // nothing the message does not already give away.
        plain: plain,
        mayGoPlain: mayGoPlain,
      );
      final again = uploadedFiles;
      final uploaded = again != null
          ? again.attachments
          : await ChatAttachmentUploader.uploadAll(
              pending: attachments,
              uploadOne: uploadOne,
              origin: attachmentsApi.origin,
              onProgress: (progress) {
                _outbox.progress(pendingId, progress);
                if (!open()) return;
                emit(
                  state.copyWith(
                    messages: ChatMessageOps.setUploadProgress(
                      state.messages,
                      pendingId,
                      progress,
                    ),
                  ),
                );
              },
            );
      final sentPreview = again != null
          ? again.preview
          : await ChatAttachmentUploader.uploadPreview(
              preview: preview,
              uploadOne: uploadOne,
              origin: attachmentsApi.origin,
            );
      uploadedFiles = UploadedFiles(
        attachments: uploaded,
        preview: sentPreview,
        plain: plain,
      );

      final host = Uri.parse(server.supabaseUrl).host;
      final identity = await _vaultCubit.getIdentityForHost(
        host,
        serverId: server.id,
        version: server.keyVersion,
      );
      // A command is stored in the clear: the bot holds no channel key, so a
      // sealed one would be a message it could never open (BOTS.md §4). It is
      // still signed — the signature is over the same canonical payload, and
      // being readable is not a reason to be unattributable.
      final body = MessageBody(
        text: trimmed,
        attachments: uploaded,
        preview: sentPreview,
        replyToId: replyId,
      );
      // In a channel whose encryption is off, the whole body goes in the
      // clear, in the same shape it would have been sealed in, and signed the
      // way a command is.
      final envelope = command != null || plain
          ? await _crypto.signPlaintext(
              plaintext: command != null ? trimmed : body.encodeInClear(),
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

      // The one part of a message that travels in the clear. See
      // `ServerRepository.sendMessage` for what that costs and buys.
      //
      // Resolved by asking about the names this message says, rather than by
      // looking them up in a roster held in memory: past a thousand members
      // that roster was a truncation, so a mention of somebody far down the
      // alphabet silently pinged nobody. Scoped to the channel, because the
      // trigger strips an outsider anyway and not sending their id means it
      // never sits in the clear on a row at all. A failed lookup costs the
      // message its pings rather than its delivery — the right way round.
      final spoken = Mentions.namesIn(trimmed);
      final named = Mentions.resolve(
        trimmed,
        idsByUsername: Mentions.rosterOf(
          spoken.isEmpty
              ? const []
              : await membersApi.membersByUsernames(
                  spoken,
                  channelId: channelId,
                ),
        ),
        excludeUserId: user.id,
      );
      // The author of what is being answered, added to the same array an `@`
      // writes to. A reply is a message aimed at somebody, and this is the
      // column that exists for saying so without saying what was said. Their
      // own reply to themselves never rings, and the toggle is the reader's
      // choice to answer quietly.
      final mentioned = {
        ...named.userIds,
        if (pingReplyTo &&
            answering != null &&
            answering.authorId.isNotEmpty &&
            answering.authorId != user.id)
          answering.authorId,
      }.toList();

      // Before the message, not after: the bot polls for what it is addressed,
      // and a summon that lands second is a bot arriving to a call it was told
      // about a poll ago. Failure is ignored on purpose — an unsummoned bot
      // does not turn up, which somebody can see and ask again, and is not a
      // reason to lose the message that carried it.
      if (command != null && command.summonsBot && inVoiceChannel != null) {
        final summoned = await voiceBots.summonBot(
          channelId: inVoiceChannel,
          botId: command.bot.id,
        );
        // Then tell whoever is in that call to seal it a media key. A summon is
        // the one thing that puts a bot on `bots_missing` while the call is
        // already running, and every other path that seals runs on somebody
        // joining — so without this the bot waits for a member to rejoin a call
        // they are already sitting in. Only when it is owed one: the ring
        // reaches every app on the server, and a queue of `/play`s rang it
        // once a song.
        // The doorbell is the open server's, so only while still here.
        if (summoned.success && summoned.needsKey && open()) {
          _ringKeySweepDoorbell(channels: [inVoiceChannel]);
        }
      }

      // Noted before it goes: an answer that never comes may still mean the
      // message was stored.
      signatures.add(envelope.signature);
      final response = await messagesApi.sendChatMessage(
        channelId: channelId,
        envelope: envelope.toJson(),
        mentions: mentioned,
        mentionsAll: named.all,
        toBot: command?.bot.id,
        attachmentPaths: uploadedFiles.paths,
      );

      // After the message, not before: the bot is being told to stop, and it
      // should get the chance to say so — edit its panel, post a last line —
      // before the connection is taken away. Dropping the summon does that
      // taking away, which is the point: leaving does not depend on the bot
      // acting on a verb it advertised.
      if (command != null && command.dismissesBot && inVoiceChannel != null) {
        await voiceBots.dismissBot(
          channelId: inVoiceChannel,
          botId: command.bot.id,
        );
      }

      if (!response.success) {
        // Refused: nothing will ever name these files. Not when an attempt
        // before this one went unanswered, which may have stored them.
        if (!Outbox.canRetry(response.errorCode) &&
            (earlier?.signatures.isEmpty ?? true)) {
          unawaited(attachmentsApi.deleteAttachments(uploadedFiles.paths));
        }
        return _failSend(
          pending: pending,
          channelId: channelId,
          heldAs: heldAs,
          errorCode: response.errorCode,
          error:
              UploadedFiles.refusal(response.errorCode) ??
              response.error ??
              'Failed to send message',
        );
      }

      final data = response.data as Map<String, dynamic>;
      final acked = ChatMessage(
        id: '${data['id']}',
        authorId: user.id,
        authorName: user.displayName,
        text: trimmed,
        attachments: uploaded,
        preview: sentPreview,
        replyToId: replyId,
        sentAt: DateTime.parse(data['created_at'] as String),
        isMine: true,
        isEncrypted: command == null && !plain,
        inPlainChannel: plain,
        isCommand: command != null,
        // The server's answer, not [named]: a channel that does not
        // give this sender `@all` drops it on the way in.
        mentionsAll: data['mentions_all'] == true,
      );
      // Searchable from the moment it is stored, here or not.
      if (searchSlot != null) {
        unawaited(SearchFeed.instance.messages(searchSlot, [acked]));
      }
      // Away, there is nothing to swap: the next open's page has it.
      if (!open()) return false;
      emit(
        state.copyWith(
          messages: ChatMessageOps.replacePending(
            state.messages,
            pendingId: pendingId,
            acked: acked,
          ),
        ),
      );
      // Back, but with the page still on its way, which may have been asked
      // for before the server stored this.
      if (state.status == ChannelChatStatus.loading) {
        _outbox.landed(channelId, acked);
      }
      _saved.noteSent();
      return false;
    } on AttachmentUploadException catch (e) {
      HelperMethods.printDebug('[Chat] attachment upload failed: $e');
      return _failSend(
        pending: pending,
        channelId: channelId,
        heldAs: heldAs,
        errorCode: e.errorCode,
        error: 'Failed to upload attachment',
      );
    } catch (e) {
      HelperMethods.printDebug('[Chat] send failed: $e');
      // No code to read, so no claim that a retry would help. An exception
      // that got this far is a bug in the send path rather than a network
      // that dropped, and those are the same next time.
      return _failSend(
        pending: pending,
        channelId: channelId,
        heldAs: heldAs,
        errorCode: null,
        error: 'Failed to send message',
      );
    } finally {
      _outbox.finished(pendingId);
    }
  }

  /// What happens to a pending row when the send did not land.
  ///
  /// Two outcomes, decided entirely by whether anything answered. A refusal —
  /// a quota, a policy, a channel you are no longer in — takes the row away
  /// and says why, because the same message sent again would be refused again
  /// and a retry button would be a lie. A connection that dropped keeps the
  /// row, marks it, and holds what a second attempt would need.
  ///
  /// Nothing is shown for the retryable case: the row itself now says "Not
  /// sent", right where the reader is already looking, and a toast on top of it
  /// is the same news twice.
  ///
  /// Touches the list only while this is still the open channel, but holds
  /// either way — somebody who clicked elsewhere while a send was failing
  /// should still find it waiting when they come back (`Outbox.restoreInto`).
  /// A refusal is said wherever they are: it is the only news of a message
  /// that will not arrive.
  ///
  /// Returns whether it was a refusal seen with the channel still open, which
  /// is when the words go back to the composer.
  bool _failSend({
    required ChatMessage pending,
    required String channelId,
    required OutboxEntry Function(ChatMessage row) heldAs,
    required String? errorCode,
    required String error,
  }) {
    final open = state.channelId == channelId;
    if (!Outbox.canRetry(errorCode)) {
      if (open) _removePending(pending.id);
      emit(state.copyWith(notice: Notice.error(error)));
      return open;
    }
    _outbox.hold(heldAs(pending.copyWith(sendFailed: true)));
    if (open) {
      emit(
        state.copyWith(
          messages: ChatMessageOps.markFailed(state.messages, pending.id),
        ),
      );
    }
    return false;
  }

  /// Try one held send again — what tapping a "Not sent" row does.
  ///
  /// The row is taken out and re-sent from the bottom rather than resurrected
  /// in place: it is being sent *now*, so now is where it belongs in the
  /// conversation. [Outbox.take] is what makes a double-tap harmless.
  ///
  /// An attempt that reached the server and heard nothing back may have been
  /// stored, so the newest rows are read first: one of them being this
  /// message retires the row instead (`Outbox.retireStored`). Sent again
  /// unread, it went into the channel twice.
  ///
  /// A channel that cannot take a message just now — its newest key not yet
  /// sealed to this member — keeps the row and says so. Taken out first,
  /// the send gave up without a word and the message was gone.
  ///
  /// [inVoiceChannel] is the call the sender is in now, as for a send.
  Future<void> retrySend(String pendingId, {String? inVoiceChannel}) async {
    final held = _outbox.held(pendingId);
    if (held == null) return;
    if (!_sendable) {
      emit(
        state.copyWith(
          notice: Notice.error(
            "This channel can't take messages right now. Your message is "
            'kept.',
          ),
        ),
      );
      return;
    }
    if (held.signatures.isNotEmpty) {
      await _fetchAfterLatest();
      if (!_outbox.holds(pendingId)) return;
    }
    final entry = _outbox.take(pendingId);
    if (entry == null) return;
    emit(
      state.copyWith(
        messages: ChatMessageOps.removePending(state.messages, pendingId),
      ),
    );
    await _sendAndSettle(
      entry.text,
      attachments: entry.attachments,
      preview: entry.preview,
      toBotId: entry.toBotId,
      inVoiceChannel: inVoiceChannel,
      replyToId: entry.row.replyToId,
      pingReplyTo: entry.pingReplyTo,
      earlier: entry,
    );
  }

  /// Throw a held send away unsent — Delete on a "Not sent" row. Nobody else
  /// ever had it, so it goes from this device only, with its staged files.
  void discardSend(String pendingId) {
    if (!_outbox.holds(pendingId)) return;
    _outbox.drop(pendingId);
    _removePending(pendingId);
  }

  void _removePending(String pendingId) {
    emit(
      state.copyWith(
        messages: ChatMessageOps.removePending(state.messages, pendingId),
      ),
    );
  }

  /// Fetch + decrypt an attachment's bytes (cache-first) for rendering.
  Future<Uint8List?> loadAttachment(Attachment attachment) =>
      ChatAttachmentUploader.load(
        attachment: attachment,
        origin: _attachments.origin,
        download: () => _attachments.downloadAttachment(
          path: attachment.storagePath,
          keyB64: attachment.keyB64,
          nonceB64: attachment.nonceB64,
          sha256B64: attachment.sha256B64,
          chunkSize: attachment.chunkSize,
          size: attachment.size,
        ),
      );

  /// Fetch an attachment into [sink] as it is opened, for saving it.
  Future<APIResponse> saveAttachment(
    Attachment attachment,
    BlobSink sink, {
    TransferProgress? onProgress,
  }) => _attachments.saveAttachment(
    attachment: attachment,
    sink: sink,
    onProgress: onProgress,
  );

  /// An attachment read as it plays, for a video.
  BlobReader? readAttachment(Attachment attachment) =>
      _attachments.readerFor(attachment);

  /// What the message list draws, saves and plays attachments with.
  AttachmentLoader get attachmentLoader => AttachmentLoader(
    origin: _attachments.origin,
    load: loadAttachment,
    save: saveAttachment,
    read: readAttachment,
  );
}
