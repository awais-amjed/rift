part of 'channel_chat_cubit.dart';

/// Getting a server ready for chat, once per server per run: publish our chat
/// key, subscribe the key-sweep topic, run the first sweep.
///
/// Split out of the cubit hub because it answers a different question from the
/// rest of it. Everything else here is about *the open channel*; this is about
/// the server behind it, and it runs on construction, on a server change and on
/// a vault unlock — none of which involve a channel at all.
///
/// [_ringKeySweepDoorbell] deliberately stays on the class: two mixins declare
/// it abstractly, and CODE_STYLE §5 has the class be the meeting point for
/// those rather than a sibling mixin.
mixin _ChatReadyMixin on Cubit<ChannelChatState>, _ChatSweepMixin {
  ChannelKeyring get _keyring;
  VaultCubit get _vaultCubit;

  /// Implemented by the cubit class.
  Future<void> retry();
  String? get openServerId;
  MessageCacheSlot? _searchSlot(String channelId);
  Future<void> openChannel(
    String serverId,
    String channelId, {
    bool again = false,
  });

  /// The server to be ready on: the selected one, which `ServerHub` names
  /// through `showServer`.
  String? _shownServerId;

  /// The server we've completed chat setup for this run (published our chat
  /// key, subscribed the key-sweep topic, ran the initial sweep).
  String? _readyServerId;

  @override
  Server? get _readyServer =>
      _readyServerId == null ? null : _session.serverById(_readyServerId!);

  /// Held for as long as a server is shown — this is how a member learns
  /// somebody needs a key wrapped, and how they learn one rotated.
  KeySweepDoorbell get _sweepDoorbell;

  /// Idempotent: brings chat readiness in line with [_shownServerId].
  /// Requires a logged-in server user and an unlocked vault; called on
  /// construction, server change, and vault unlock.
  Future<void> _ensureServerChatReady() async {
    final shown = _shownServerId;
    final server = shown == null ? null : _session.serverById(shown);
    // A ban counts as having no server here. Without this the setup still ran
    // — publishing a key, sweeping, subscribing — and every call quietly
    // failed against RLS, but `_readyServerId` was set all the same. Lifting
    // the ban then changed nothing, because readiness was already "done": the
    // channel list came back and opening a channel did nothing at all. Being
    // unready is the honest state, and it is what makes the unban re-run this.
    //
    // Cleared before the teardown is awaited, not after. Joining a server sets
    // off two of these back to back — this cubit's own, still showing no
    // server, then the hub's for the new one — and the first, clearing once
    // its teardown finished, wiped the second's claim halfway through the
    // second's own. That one then stood down as if replaced, so a new member
    // published no chat key until the app was started again: nobody could seal
    // them a key, and a call they went straight to never got one.
    if (server == null || server.user == null || server.user!.isBanned) {
      _readyServerId = null;
      await _teardownSweepRealtime();
      return;
    }
    if (_vaultCubit.state.masterSeed == null) return;
    if (server.id == _readyServerId) return;
    _readyServerId = server.id;

    await _teardownSweepRealtime();
    // Shown another server while the last one's doorbell was let go: that
    // setup runs instead, and this one finishing behind it would leave the
    // doorbell on this server.
    if (_readyServerId != server.id) return;
    _setupSweepRealtime(server);

    final newlyPublished = await _keyring.ensureChatKeyPublished(server);
    if (_readyServerId != server.id) return;
    // A newly keyed member: tell online members to wrap for us right away.
    if (newlyPublished) _ringKeySweepDoorbell();
    // If the publish didn't stick (locked vault, network/auth failure), leave
    // readiness unset so the next server/vault event retries the whole setup.
    if (!_keyring.publishedChatKey.contains(server.id)) _readyServerId = null;
    unawaited(_runKeySweep());
    // Housekeeping, not chat: removes attachment blobs whose messages are
    // gone, on a server older than self-host 064, whose console does not do
    // it itself (`server_start` says `sweeps_itself`, and then this asks
    // nothing). It rides along here because this is the app's
    // once-per-server-ready hook — the pg_cron job trims message rows but
    // cannot touch storage.
    unawaited(AttachmentsApi(_session.on(server.id)).sweepAttachments());
  }

  void _setupSweepRealtime(Server server) =>
      _sweepDoorbell.listen(_session.realtime, server, _onKeySweepDoorbell);

  Future<void> _teardownSweepRealtime() => _sweepDoorbell.stop();

  void _onKeySweepDoorbell(Set<String>? channels) {
    if (isClosed) return;
    // A ring naming channels announces keys already sealed there, by the
    // client that sealed them, which did all there was: only a channel
    // named is worth a read here, and there is no sweep to share.
    if (channels != null) {
      if (channels.contains(state.channelId)) _followNewKeys();
      return;
    }
    // Someone published a key, or asks for one: do our share of wrapping,
    // and if we're the one waiting for access, refetch our keyring.
    unawaited(_runKeySweep());
    _followNewKeys();
  }

  /// Keys were sealed or minted, by another client or by this one's own
  /// sweep: pick up what reached the open channel.
  @override
  void _followNewKeys() {
    if (isClosed) return;
    // healingKey is here for the case this doorbell exists to serve: a member
    // who has just opened the channel, has no key, and is inside the grace
    // period. Leaving it out meant the one ring that could end the wait early
    // was ignored, and the wait always ran its full length.
    if (state.status == ChannelChatStatus.waitingForKey ||
        state.status == ChannelChatStatus.healingKey ||
        state.status == ChannelChatStatus.readOnly) {
      unawaited(retry());
      return;
    }
    // Already reading this channel: the doorbell may be announcing a rotation
    // rather than a heal, and the new version has to be picked up or this
    // client keeps sealing with a key the others have moved off.
    final channelId = state.channelId;
    if (channelId != null) unawaited(_absorbKeys(channelId));
  }

  /// Take in whatever keys have been sealed to us, and when one of them opens
  /// rows on screen that are locked, read the channel again under it. An
  /// older version is what a member who joined after a rotation is waiting
  /// for, and without the reread its rows stayed locked until the channel was
  /// next opened.
  Future<void> _absorbKeys(String channelId) async {
    final serverId = openServerId;
    if (serverId == null) return;
    final gained = await _keyring.absorbNewVersions(channelId);
    // The search index may hold this channel's older rows locked, far past
    // what is on screen; the background download reads them again.
    final slot = gained ? _searchSlot(channelId) : null;
    if (slot != null) SearchFeed.instance.keysArrived(slot);
    if (!gained || isClosed || state.channelId != channelId) return;
    if (state.messages.any((m) => m.isLocked)) {
      await openChannel(serverId, channelId, again: true);
    }
  }
}
