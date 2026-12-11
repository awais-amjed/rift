import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/apis/attachments_api.dart';
import '../../../data/apis/bot_keys_api.dart';
import '../../../data/apis/channel_keys_api.dart';
import '../../../data/apis/channel_messages_api.dart';
import '../../../data/apis/members_api.dart';
import '../../../data/apis/pins_polls_api.dart';
import '../../../data/apis/reactions_api.dart';
import '../../../data/apis/voice_bots_api.dart';
import '../../../data/classes/api_response.dart';
import '../../../data/classes/attachment.dart';
import '../../../data/classes/channel.dart';
import '../../../data/classes/chat_message.dart';
import '../../../data/classes/message_body.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/notice.dart';
import '../../../data/classes/pending_attachment.dart';
import '../../../data/classes/poll.dart';
import '../../../data/classes/sealed_keys.dart';
import '../../../data/classes/server.dart';
import '../../../data/classes/server_member.dart';
import '../../../data/enums/error_code.dart';
import '../../../data/enums/message_origin.dart';
import '../../../data/enums/notification_level.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/blob/blob_reader.dart';
import '../../../data/repositories/blob/blob_sink.dart';
import '../../../data/repositories/server_session.dart';
import '../../../data/repositories/session_repository.dart';
import '../../helper_methods.dart';
import '../../services/attachment_cleanup.dart';
import '../../services/attachment_loader.dart';
import '../../services/before_quit.dart';
import '../../services/bot_command.dart';
import '../../services/broadcast_payload.dart';
import '../../services/channel_keyring.dart';
import '../../services/channel_rows.dart';
import '../../services/chat_attachment_uploader.dart';
import '../../services/chat_failure.dart';
import '../../services/chat_message_ops.dart';
import '../../services/chat_notice.dart';
import '../../services/edit_refusal.dart';
import '../../services/key_sweep_doorbell.dart';
import '../../services/link_preview_fetcher.dart';
import '../../services/live_items.dart';
import '../../services/mention_name_cache.dart';
import '../../services/mentions.dart';
import '../../services/message_around.dart';
import '../../services/message_cache.dart';
import '../../services/notification_ids.dart';
import '../../services/notification_service.dart';
import '../../services/outbox.dart';
import '../../services/pin_ops.dart';
import '../../services/poll_ops.dart';
import '../../services/quote_lookup.dart';
import '../../services/reaction_echoes.dart';
import '../../services/reaction_ops.dart';
import '../../services/saved_conversation.dart';
import '../../services/saved_copy_refresh.dart';
import '../../services/search/search_feed.dart';
import '../../services/search/search_index.dart';
import '../../services/server_realtime.dart';
import '../../services/server_topics.dart';
import '../../services/window_focus_service.dart';
import '../vault/vault_cubit.dart';

part 'channel_chat_edit.dart';
part 'channel_chat_history.dart';
part 'channel_chat_live.dart';
part 'channel_chat_notify.dart';
part 'channel_chat_panels.dart';
part 'channel_chat_pins.dart';
part 'channel_chat_polls.dart';
part 'channel_chat_reactions.dart';
part 'channel_chat_ready.dart';
part 'channel_chat_realtime.dart';
part 'channel_chat_rows.dart';
part 'channel_chat_saved.dart';
part 'channel_chat_send.dart';
part 'channel_chat_state.dart';
part 'channel_chat_sweep.dart';

/// Over the cubit-hub budget and one job: the open channel. What stays here is
/// opening it and what its parts share.
///
/// E2E chat in a server's text channels (ARCHITECTURE.md §4, Design 2). One
/// channel is open at a time, on the server [openChannel] names, and every
/// call about it goes there whatever is selected meanwhile:
///
/// - Keys: on open, the keyring is fetched and unwrapped with the local chat
///   identity; a channel with no key yet is bootstrapped (v1 generated and
///   sealed to every keyed member — first writer wins on races), and members
///   missing current-version entries are healed opportunistically.
/// - Messages: fetched as envelopes and decrypted + signature-verified
///   client-side; anything that fails verification is dropped, never shown.
/// - Live delivery: the server rings a Realtime Broadcast topic when a
///   message is stored; receivers then fetch rows after their newest id — the
///   database is the single source of truth, the ring is just a doorbell
///   (so a forged broadcast can at worst cause a fetch).
class ChannelChatCubit extends Cubit<ChannelChatState>
    with
        _ChannelChatRowsMixin,
        _ChannelChatSavedMixin,
        _ChannelChatHistoryMixin,
        _ChannelChatSendMixin,
        _ChannelChatPanelsMixin,
        _ChannelChatEditMixin,
        _ChannelChatReactionsMixin,
        _ChannelChatPinsMixin,
        _ChannelChatPollsMixin,
        _ChannelChatLiveMixin,
        _ChannelChatRealtimeMixin,
        _ChatSweepMixin,
        _ChatReadyMixin,
        _ChatNotifyMixin {
  @override
  final SessionRepository _session;

  /// The open channel's server, which every call about the channel is made
  /// to. With no channel open there is none, and a call made then answers
  /// [ServerSession.gone].
  ServerSession get _openServer => _session.on(_openServerId ?? '');

  /// Summoning a bot into a call, and sending it away, from a command.
  @override
  VoiceBotsApi get _voiceBots => VoiceBotsApi(_openServer);

  /// Which bots hold this channel's key, for the header's standing marker.
  BotKeysApi get _botKeys => BotKeysApi(_openServer);

  /// The roster, for turning an `@name` into the user id the server rings.
  ///
  /// Resolution happens on the way out rather than on the way in because only
  /// the sender's client can do it at all: the server cannot read the message
  /// to find the names, and the recipients cannot be told which of them was
  /// meant without being told first.
  @override
  MembersApi get _members => MembersApi(_openServer);

  @override
  PinsPollsApi get _pinsPolls => PinsPollsApi(_openServer);

  @override
  ReactionsApi get _reactions => ReactionsApi(_openServer);

  @override
  ChannelMessagesApi get _channelMessages => ChannelMessagesApi(_openServer);

  @override
  AttachmentsApi get _attachments => AttachmentsApi(_openServer);

  /// What `@names` in the open channel resolve to, and which have been asked.
  ///
  /// Cleared with the channel by [_resetTo]. Both halves live in one object so
  /// that a reset cannot drop the answers and keep the questions — see
  /// [MentionNameCache].
  @override
  final MentionNameCache _mentionCache = MentionNameCache();

  @override
  final VaultCubit _vaultCubit;
  @override
  final CryptoRepository _crypto;

  /// See [_ChannelChatSavedMixin].
  @override
  final MessageCache _messageCache;

  /// The open channel's saved copy. On the class because the history mixin
  /// feeds it, the edit mixin takes deleted rows out of it, and the saved
  /// mixin draws it (CODE_STYLE §5).
  @override
  late final SavedConversation _saved = SavedConversation(
    cache: _messageCache,
    extras: _savedExtras,
    canSave: _canSaveChannel,
  );

  StreamSubscription<void>? _serverSub;

  /// Sends that failed on the way out, waiting to be retried.
  ///
  /// On the class because two mixins need it: the send mixin holds and takes,
  /// the history mixin restores and drops (CODE_STYLE §5). Not persisted — it
  /// lives as long as the app is open. The saved copy of a channel holds what
  /// the server stored, never what failed to reach it.
  @override
  final Outbox _outbox = Outbox();

  /// See [KeySweepDoorbell]. One per selected server, not per channel.
  @override
  final KeySweepDoorbell _sweepDoorbell = KeySweepDoorbell();

  /// The open channel's keys.
  ///
  /// A service rather than a mixin since voice needs the same bootstrap for the
  /// same channels — LiveKit's frame cryptor wants the very bytes this holds.
  /// Two copies of key bootstrap would be two things that can disagree about
  /// which version is current, and that disagreement presents as a room where
  /// some people can read each other and some cannot.
  @override
  late final ChannelKeyring _keyring = ChannelKeyring(
    session: _session,
    vaultCubit: _vaultCubit,
    crypto: _crypto,
    onHealed: (channelId) => _ringKeySweepDoorbell(channels: [channelId]),
  );

  /// Unwrapped channel keys for the open channel, by key version.
  @override
  Map<int, Uint8List> get _keys => _keyring.keys;

  /// The open channel's newest key version (0 = none yet).
  @override
  int get _currentKeyVersion => _keyring.currentVersion;

  /// Whether the open channel had its encryption turned off, so what is sent
  /// there goes in the clear. Read from the server's channel list every time
  /// rather than held, so a switch made while the channel is open applies to
  /// the very next message.
  @override
  bool get _plainChannel =>
      _server?.channels
          .where((c) => c.id == state.channelId)
          .firstOrNull
          ?.isEncrypted ==
      false;

  /// Whether the open channel is one every member can read, the only kind a
  /// file may go up unencrypted in (`AttachmentsApi.uploadStaged`).
  @override
  bool get _publicChannel =>
      _server?.channels
          .where((c) => c.id == state.channelId)
          .firstOrNull
          ?.isPrivate ==
      false;

  @override
  Future<ChatIdentity?> _chatIdentity(Server server) =>
      _keyring.chatIdentity(server);

  /// How long to let a keyring heal happen before calling it a wait.
  ///
  /// Long enough for the round trip the doorbell starts — ring, another
  /// member's client wraps the key, our retry picks it up — and short enough
  /// that somebody genuinely without access is not left watching a spinner
  /// wondering whether anything is happening.
  @visibleForTesting
  static const keyHealGrace = Duration(seconds: 3);

  /// How long after a failed read of the channel's bot readers to ask again.
  static const botListenerRetryGap = Duration(seconds: 5);

  /// Guards against a stale async continuation writing into a newer channel.
  int _openGeneration = 0;

  /// How much the open channel may interrupt, asked of whoever keeps that.
  ///
  /// [ServerNotificationsCubit] holds every server's levels and sets this on
  /// construction. Null before it has, and until then the default answers —
  /// which is the right way round: a chat that started before the levels
  /// arrived should behave like an unconfigured one, not a silent one.
  @override
  NotificationLevel Function(String channelId)? _notificationLevelFor;

  /// Called by [ServerNotificationsCubit]. See [_notificationLevelFor].
  void setNotificationLevelSource(
    NotificationLevel Function(String channelId) source,
  ) => _notificationLevelFor = source;

  StreamSubscription<VaultState>? _vaultSub;

  ChannelChatCubit({
    required SessionRepository session,
    required VaultCubit vaultCubit,
    CryptoRepository? crypto,
    MessageCache? messageCache,
  }) : _session = session,
       _vaultCubit = vaultCubit,
       _crypto = crypto ?? CryptoRepository(),
       _messageCache = messageCache ?? MessageCache.instance,
       super(const ChannelChatState()) {
    _serverSub = session.changes.listen((_) => _onServerChanged());
    // The vault unlocks asynchronously at startup — chat readiness (key
    // publish + sweep) waits for the master seed.
    _vaultSub = vaultCubit.stream.listen((_) => _ensureServerChatReady());
    _ensureServerChatReady();
    BeforeQuit.instance.add(saveAsLeft);
  }

  // ── Open / close ──────────────────────────────────────────

  /// [again] opens the channel that is already on screen — a retry over its
  /// saved copy — without clearing it first, so the list and the composer
  /// under it, with whatever was typed, stay where they are.
  @override
  Future<void> openChannel(
    String serverId,
    String channelId, {
    bool again = false,
  }) async {
    if (state.channelId == channelId && _openServerId == serverId && !again) {
      return;
    }
    // Before anything is awaited: the flush reads the channel being left
    // synchronously, and the next line begins replacing it.
    unawaited(_saved.flush(leaving: true));
    final generation = ++_openGeneration;
    // The same channel's feeds are joined again below, and a join must not
    // cross the leave of the one it replaces.
    final lastLeave = _lastLeave;
    _lastLeave = null;
    final rejoining = _rtChannelId == channelId;
    // The old channel's handlers are detached the moment this is called. The
    // server's goodbye is waited on only by a channel joining the same feeds
    // again: on a connection that has stalled, it is exactly what never comes
    // back.
    final released = _teardownRealtime();
    // Before the state below is emitted: whoever hears the channel open asks
    // which server it is on.
    _openServerId = serverId;

    if (again) {
      emit(
        state.copyWith(status: ChannelChatStatus.loading, clearFailure: true),
      );
    } else {
      _resetTo(
        ChannelChatState(
          status: ChannelChatStatus.loading,
          channelId: channelId,
        ),
      );
    }

    final server = _server;
    if (server == null || server.user == null) {
      unawaited(released);
      emit(
        state.copyWith(
          status: ChannelChatStatus.error,
          failure: const ChatFailure.noServer(),
        ),
      );
      return;
    }

    if (rejoining) {
      await released;
      if (_isStale(generation)) return;
    } else {
      unawaited(released);
    }
    if (lastLeave != null && lastLeave.channelId == channelId) {
      await lastLeave.released;
      if (_isStale(generation)) return;
    }
    // The feeds first, so a message sent while the page below is on its way
    // is heard; what they ring is held until the page is on screen.
    _setupRealtime(server, channelId, hold: true);

    // Everything the channel needs from the server is asked for at once:
    // asked one after another — the key, the bots reading it, the bots a `/`
    // reaches, the page — the newest message showed a ping for each after the
    // click. Only the key has anything to wait on, and the page needs the key
    // to be opened, not to be asked for.
    //
    // Who is listening: a member is entitled to know a bot holds this
    // channel's key *while reading it*, not a moment after, so it is drawn
    // before the messages are. Which bots a `/` command here can reach:
    // before there is a composer to type one into, and asked with the
    // channel, so a private one answers with the bots seated in it rather
    // than with the server's. And the page, fetched either way, including
    // when no key is found: without one most of it comes back as locked rows
    // and any webhook message readable, which is the difference between a
    // channel that looks empty and one that looks like what it is.
    //
    // One request where the server has `channel_open` (self-host 066), which
    // answers all of them and the bar too; the reads apart where it has not.
    final opening = _channelMessages.openChannel(
      channelId: channelId,
      limit: ChatMessageOps.pageSize,
    );
    final listenersRead = opening.then<List<String>?>(
      (o) => o == null ? _botKeys.channelListeners(channelId) : o.listeners,
    );
    final botsRead = opening.then<List<ServerMember>>(
      (o) => o?.bots ?? _members.listBots(channelId: channelId),
    );
    final pageRead = opening.then<APIResponse>(
      (o) => o?.page ?? _readLatest(channelId),
    );

    // What this device saved last time, drawn before anything is back. It is
    // replaced the moment the server's page is.
    await _drawSaved(server, channelId);
    if (_isStale(generation)) return;

    final newlyKeyed = await _keyring.ensureChatKeyPublished(server);
    if (_isStale(generation)) return;

    // The keys the opening read brought, unless this member's chat key was
    // published only now: asked before it landed, they could name everybody
    // to seal a first key to but this member.
    final keyring = await _keyring.loadOrBootstrap(
      channelId,
      serverId: server.id,
      answered: newlyKeyed ? null : (await opening)?.key,
    );
    if (_isStale(generation)) return;

    if (keyring.failure != null) {
      unawaited(_teardownRealtime());
      emit(
        state.copyWith(
          status: ChannelChatStatus.error,
          failure: keyring.failure ?? const ChatFailure.unknown(),
        ),
      );
      _retryWhenBack(server);
      return;
    }

    final listeners = await listenersRead;
    if (_isStale(generation)) return;
    if (listeners != null) {
      emit(state.copyWith(botListeners: listeners));
    } else {
      unawaited(_retryBotListeners(channelId));
    }

    final bots = await botsRead;
    if (_isStale(generation)) return;
    emit(state.copyWith(bots: bots));

    // The polls' counts, when the opening brought them, before the rows
    // that would otherwise ask.
    _seedTallies((await opening)?.tallies);
    await _showLatest(channelId, await pageRead);
    if (_isStale(generation)) return;
    _ringHeldDoorbells();
    // What the bar holds, which the page may not. Not awaited: the bar can
    // fill a moment after the history does.
    unawaited(refreshLive(answered: (await opening)?.live));

    if (keyring.isWaiting && _plainChannel) {
      // Nothing new here is sealed, so there is nothing to wait for: open
      // now, with whatever came from before the switch drawn locked until a
      // key for it arrives. The ring still asks for that key.
      _ringKeySweepDoorbell();
      emit(state.copyWith(status: ChannelChatStatus.ready));
      return;
    }

    if (keyring.isWaiting) {
      // No entry sealed to us yet — another member's client will heal us.
      // Ring the sweep doorbell so online members re-check right away, even
      // if the original "newly published" ring was lost.
      _ringKeySweepDoorbell();

      // Hold a loading state through the heal window, whatever came back.
      //
      // Almost always this is somebody opening a channel for the first time,
      // and the doorbell just rung is answered in well under a second. Drawing
      // the honest answer for that moment — a wall of "you do not have the key
      // for this yet" over rows that are about to decrypt — tells a new member
      // they are locked out of a room they are already in, and then takes it
      // back. Locked rows are worth showing for a wait; they are not worth
      // showing for a round trip.
      emit(state.copyWith(status: ChannelChatStatus.healingKey));
      await Future.delayed(keyHealGrace);

      // A heal that landed reopened the channel, which bumps the generation
      // and makes this emit stale — so anything below is only ever reached by
      // a wait that really did go unanswered.
      if (_isStale(generation)) return;

      // Now it is a wait rather than a round trip, so say so: locked rows and
      // any readable webhook message if there are any, and the panel that
      // explains why if the channel came back empty.
      emit(
        state.copyWith(
          status: state.messages.isEmpty
              ? ChannelChatStatus.waitingForKey
              : ChannelChatStatus.readOnly,
        ),
      );
      return;
    }

    emit(state.copyWith(status: ChannelChatStatus.ready));
  }

  /// Emit a fresh chat state, dropping the caches that only described the old
  /// one.
  ///
  /// The mention cache describes the channel that was open, so it goes with
  /// it — see [MentionNameCache] for what leaving half of it behind cost.
  void _resetTo(ChannelChatState next) {
    _mentionCache.reset();
    _clearLive();
    emit(next);
  }

  /// Every emit keeps the bar's rows in step with the page — see
  /// [_ChannelChatLiveMixin].
  @override
  void emit(ChannelChatState state) => super.emit(_withLive(state));

  /// The state goes at once, and only the server's goodbye is waited on.
  ///
  /// Reset after the wait, a back out of one channel and a tap on the next
  /// (the phone, where back closes the channel) had the late reset wipe the
  /// channel just opened, which took its page with it; and a tap on the same
  /// channel in that moment saw it still open and did nothing.
  Future<void> closeChannel() async {
    unawaited(_saved.flush(leaving: true));
    _openGeneration++;
    _openServerId = null;
    final leaving = _rtChannelId;
    final released = _teardownRealtime();
    _keyring.clear();
    if (!isClosed) _resetTo(const ChannelChatState());
    _lastLeave = (channelId: leaving, released: released);
    await released;
  }

  /// The last channel closed and its goodbye: opening it again straight away
  /// joins its feeds once the leave is answered, as switching back to it does.
  ({String? channelId, Future<void> released})? _lastLeave;

  /// Retry entry point for the waiting/error states (UI button + doorbell).
  @override
  Future<void> retry() async {
    final channelId = state.channelId;
    final serverId = _openServerId;
    if (channelId == null || serverId == null) return;
    if (state.showingSaved) {
      return openChannel(serverId, channelId, again: true);
    }
    _resetTo(const ChannelChatState());
    await openChannel(serverId, channelId);
  }

  bool _isStale(int generation) => isClosed || generation != _openGeneration;

  /// The server the open channel belongs to.
  ///
  /// Not `_rtServerId`, which this used to compare against: that is realtime
  /// bookkeeping, and it is null for the whole of [openChannel] between the
  /// teardown at the top and the subscribe at the bottom — two network round
  /// trips later. Any change to the server list in that window read as "the
  /// server changed" and closed the channel that was still opening, so the
  /// click did nothing and nothing was logged. Rare until something started
  /// refreshing server details more often, and then it was every time.
  String? _openServerId;

  /// The server the open channel is on, or null with none open.
  @override
  String? get openServerId => _openServerId;

  /// The open channel as the search index names it, for searching it.
  MessageCacheSlot? get openSlot => switch (state.channelId) {
    final id? => _searchSlot(id),
    null => null,
  };

  /// The open channel's server, or null with none open.
  @override
  Server? get _server =>
      _openServerId == null ? null : _session.serverById(_openServerId!);

  /// Be ready for chat on [serverId] — our key published there, its key
  /// sweep heard — and close a channel open on any other. `ServerHub` calls
  /// this with the selected server whenever that moves: the channel on screen
  /// is always one of the selected server's.
  void showServer(String? serverId) {
    _shownServerId = serverId;
    if (state.channelId != null && _openServerId != serverId) {
      unawaited(closeChannel());
    }
    _onServerChanged();
  }

  void _onServerChanged() {
    _pruneSavedIfListChanged(_shownServer);
    _outbox.dropOutside({for (final server in _session.servers) server.id});
    // Losing the open channel's server closes it.
    if (state.channelId != null && _openServerId != null && _server == null) {
      unawaited(closeChannel());
    }
    _restampPlainRows();
    _ensureServerChatReady();
  }

  Server? get _shownServer =>
      _shownServerId == null ? null : _session.serverById(_shownServerId!);

  /// Encryption switched while the channel is open: what is already drawn in
  /// the clear is badged again, or stops being, to match. The header and the
  /// composer follow the channel by themselves; the rows were built before.
  void _restampPlainRows() {
    if (state.channelId == null) return;
    final plain = _plainChannel;
    if (!state.messages.any(
      (m) => !m.isEncrypted && m.inPlainChannel != plain,
    )) {
      return;
    }
    emit(
      state.copyWith(
        messages: [
          for (final m in state.messages)
            m.isEncrypted ? m : m.copyWith(inPlainChannel: plain),
        ],
      ),
    );
  }

  @override
  void _ringKeySweepDoorbell({Iterable<String>? channels}) {
    try {
      _sweepDoorbell.ring(channels: channels);
    } catch (_) {}
  }

  // ── Doorbell senders ──────────────────────────────────────
  // Implemented here rather than in the realtime mixin because the mixins that
  // ring them declare them abstractly; the topic they write to is the mixin's.

  @override
  void _onFreshIncoming(List<ChatMessage> incoming) {
    for (final m in incoming) {
      _removeTyping(m.authorId);
    }
    // Every system message a channel carries is the server saying a bot was
    // handed this channel's key or had it taken away, so one arriving is the
    // signal that the header chip is stale. The dialog refreshes it for
    // whoever granted; this is what tells the room, which is told nothing
    // else — and the room is who the chip is for.
    if (incoming.any((m) => m.origin == MessageOrigin.system)) {
      unawaited(refreshBotListeners());
    }
    // A locked row has no text, so a notification for one would be an empty
    // quote under somebody's name. Being unable to read it is exactly the
    // reason not to speak for it.
    _notify(incoming.where((m) => !m.isLocked).toList());
  }

  // ── Lifecycle ─────────────────────────────────────────────

  /// Save what is open as *left*, without closing it: the app quitting
  /// ([BeforeQuit]), or another surface taking the screen while it stays
  /// open behind. Leaving is when this device's own sends reach the copy.
  Future<void> saveAsLeft() => _saved.flush(leaving: true);

  @override
  Future<void> close() async {
    BeforeQuit.instance.remove(saveAsLeft);
    await _saved.flush(leaving: true);
    _saved.dispose();
    await _offPage.close();
    jumpRequests.dispose();
    await _serverSub?.cancel();
    await _vaultSub?.cancel();
    await _teardownRealtime();
    await _teardownSweepRealtime();
    return super.close();
  }

  /// Re-read who holds this channel's key.
  ///
  /// The header chip is the standing marker BOTS.md §6 rule 4 asks for, and a
  /// marker that is only correct at the moment a channel was opened is not a
  /// standing one. Granting or revoking from the dialog calls this, so the
  /// header stops saying a bot is reading a room it was just shut out of.
  ///
  /// A read that fails keeps the chip as it is.
  Future<void> refreshBotListeners() async {
    final channelId = state.channelId;
    if (channelId == null) return;
    final listeners = await _botKeys.channelListeners(channelId);
    if (isClosed || state.channelId != channelId || listeners == null) return;
    emit(state.copyWith(botListeners: listeners));
  }

  /// The read made as the channel opened failed, so there is nothing to
  /// keep: try again a few times rather than leave the chip off until the
  /// next grant or revoke, however long the channel stays open.
  Future<void> _retryBotListeners(String channelId, {int left = 3}) async {
    await Future<void>.delayed(botListenerRetryGap);
    if (isClosed || state.channelId != channelId) return;
    final listeners = await _botKeys.channelListeners(channelId);
    if (isClosed || state.channelId != channelId) return;
    if (listeners != null) {
      emit(state.copyWith(botListeners: listeners));
    } else if (left > 1) {
      unawaited(_retryBotListeners(channelId, left: left - 1));
    }
  }
}
