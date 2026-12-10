part of 'livekit_cubit.dart';

/// Where the call connection stands. The call grid picks its view from this.
enum LiveKitConnectionState { disconnected, connecting, connected, error }

/// The current call: the room, who is in it, and this device's own toggles.
/// Emitted often while a call runs, so a builder that shows only some of it
/// filters with `buildWhen`. Not on a speaking change alone: that reaches the
/// UI in `AppState.participants`.
class LiveKitState extends Equatable {
  final LiveKitConnectionState connectionState;
  final Room? room;
  final String? currentChannelId;

  /// The server [currentChannelId] is on, set and cleared with it.
  ///
  /// Kept because the call is not where the person is looking. They read
  /// another server while it runs, and everything the call asks a server for
  /// afterwards — a rejoin's token, a share's, a rotated key — has to go to
  /// this one, not to the selection.
  final String? currentServerId;

  /// The DM call this device is in, when the call is one. Never set together
  /// with [currentChannelId]: a call is in a channel or between two people.
  final DmCallPlace? dmCall;

  final ConnectionFailure? failure;
  final List<Participant> participants;

  /// The grid's cells for [participants] (`roomTileKey`), taken when they were
  /// set.
  ///
  /// LiveKit changes its participants in place. A phone shares on the
  /// connection it talks on, so its stream starting left [participants]
  /// holding the same objects as before: the state compared equal, the emit
  /// was dropped as no change, and the stream had no tile for anyone until
  /// watching it changed something else. These are strings taken at the time,
  /// so the state differs when the cells do — and only then, since a tile
  /// follows its own participant for everything else.
  final List<String> cells;

  /// Each connection's sealed `about` (#24), by identity, taken when
  /// [participants] were set, as [cells] are and for the same reason: a
  /// desktop share sets it a moment after joining, on the same participant
  /// object, and a state that did not hold it compared equal and was dropped.
  /// The call's tiles and the sharer's `here` broadcast read it here.
  ///
  /// Only a connection that is sharing counts, as on the server
  /// (`voice_roster`): a desktop's share connection, or a voice connection
  /// with a screen published. A browser's or phone's share ended by the
  /// browser or by Android can leave the attribute on the voice connection.
  final Map<String, String> shareAbouts;

  /// **The user's own mic toggle, and nothing else.** Not whether the mic is
  /// actually live — deafening yourself and being muted by a moderator both
  /// stop transmission without touching this, so that lifting either one
  /// returns the mic to the state its owner last chose. Read [isMicOn] to draw
  /// a button; read this only to answer "did they mute themselves".
  final bool isMicEnabled;

  final bool isCameraEnabled;
  final bool isScreenSharing;

  /// The user's own deafen toggle. See [isDeafenedEffective] for "deafened for
  /// any reason".
  final bool isDeafened;

  /// The settings mic test is running. It plays the microphone back to you,
  /// so for its length you are muted and deafened in every call — nobody hears
  /// you testing, and the call does not talk over your own voice. Neither of
  /// your own toggles is touched, so stopping the test hands back exactly
  /// what you had.
  final bool isMicTesting;

  final bool isPushToTalkPressed;
  final Set<String> subscribedScreenshares;

  /// The watched shares whose picture comes through the Rust watch connection
  /// rather than this room, by identity: a tile draws these as the runner's
  /// texture, and the room's track for them is not subscribed. Every other
  /// watched share is drawn from its track, as before (`_RustWatchMixin`).
  final Map<String, WatchedPicture> watchedPictures;

  /// Moderation imposed on *us*, read off our own participant metadata — the
  /// same channel every other client learns it from.
  final bool isServerMuted;
  final bool isServerDeafened;

  /// The call's channel does not let us speak (`SPEAK`, which a channel can
  /// take away from a role): our connection may not publish a microphone,
  /// though no moderator muted us. Read off the connection's own permissions,
  /// so it follows a change that reaches the call.
  final bool isSpeakDenied;

  /// When this call reached [LiveKitConnectionState.connected], so every
  /// timer drawn for it — the call's own header and the bar that stands in
  /// for it elsewhere — counts from the same moment rather than from whenever
  /// each happened to be built. On [SteadyClock], which is what the timers
  /// read. Null whenever the state is anything else.
  final DateTime? connectedAt;

  /// Which LiveKit this call is actually on, as the mint named it.
  ///
  /// The address rather than the region's name, because the address is what
  /// the token carried and the name is something a client looks up — and an
  /// operator may rename a region while somebody is in a call on it.
  final String? connectedLivekitUrl;

  /// A stream the stage should open full size, by identity: one asked for
  /// from the sidebar ([LiveKitCubit.watchStreamOf]), which has no stage of
  /// its own to tell. Held until the stage says it has (`streamOpened`),
  /// since it may not be built yet when the stream arrives. Dropped with the
  /// call.
  final String? streamToOpen;

  /// How many times this device has landed in a call's room: each connect,
  /// and each time the connection came back after giving out.
  ///
  /// While it was out, the call server did not list us, and anyone who
  /// read the roster then took us out of their sidebar. Only we can put
  /// ourselves back, so presence says where we are again whenever this
  /// moves, even though the channel has not.
  final int arrivals;

  /// "Mute all except {name}": the people, by user id, this device still
  /// hears in the call — the one it was chosen on, and each one unmuted since
  /// ([holdsVoiceOf]). Everyone else's voice and shares are held
  /// ([hearsRemoteAudio]), and so are their soundboard clips. Their own
  /// mutes and volumes are untouched, so turning this off puts back exactly
  /// what each had.
  ///
  /// For this call only, like [voiceOnlyFor]: dropped when the call ends or
  /// moves to another channel, and kept through a rejoin of the same one.
  final Set<String>? listeningOnlyTo;

  /// "Talk only to {name}": the people, by user id, who still receive
  /// your microphone — the one it was chosen on, and each one shown it since
  /// ([withholdsVoiceFrom]). The call server enforces it, as it does
  /// [AppCubit]'s per-person list — see `VoicePrivacy`.
  final Set<String>? voiceOnlyFor;

  /// Something the call has to tell the person, shown once by
  /// `NoticeListeners`: so far, that the microphone could not be opened.
  final Notice? notice;

  /// Clips taken with the shortcut and not yet opened in the trim view,
  /// oldest first (`ClipRecorder.maxQueued` at most). Kept through a rejoin
  /// of the same call, dropped with the call.
  final List<CallClipAudio> pendingClips;

  /// What each person in the call reports about themselves in CS2 (#27),
  /// by the connection that sent it ([deadReportOf] finds a person's): only
  /// those reporting. Dropped with the call, and on joining it again.
  final Map<String, DeadReport> deadReports;

  /// What this computer reports about you in CS2, sent to the call. Not
  /// the call's: the game goes on across a move to another channel, and
  /// `Cs2DeadListener` sets it.
  final DeadReport cs2Self;

  const LiveKitState({
    this.connectionState = LiveKitConnectionState.disconnected,
    this.room,
    this.currentChannelId,
    this.currentServerId,
    this.dmCall,
    this.failure,
    this.participants = const [],
    this.cells = const [],
    this.shareAbouts = const {},
    this.isMicEnabled = true,
    this.isCameraEnabled = false,
    this.isScreenSharing = false,
    this.isDeafened = false,
    this.isMicTesting = false,
    this.isPushToTalkPressed = false,
    this.subscribedScreenshares = const {},
    this.watchedPictures = const {},
    this.isServerMuted = false,
    this.isServerDeafened = false,
    this.isSpeakDenied = false,
    this.connectedAt,
    this.connectedLivekitUrl,
    this.streamToOpen,
    this.arrivals = 0,
    this.listeningOnlyTo,
    this.voiceOnlyFor,
    this.notice,
    this.pendingClips = const [],
    this.deadReports = const {},
    this.cs2Self = const DeadReport(),
  });

  /// In a call of either kind, connected or on the way.
  bool get inCall => currentChannelId != null || dmCall != null;

  /// The call to rejoin if Rift restarts itself at [now]: a channel's,
  /// never a direct call, which rang somebody and has nothing to go back to.
  CallToResume? toResume(DateTime now) => currentChannelId == null
      ? null
      : CallToResume(
          channelId: currentChannelId!,
          deafened: isDeafened,
          savedAt: now,
        );

  /// One name for the call this device is in, whichever kind: the channel's
  /// id, or `dm:<callId>`. What a share records as the call it belongs to.
  String? get callKey =>
      currentChannelId ?? (dmCall == null ? null : 'dm:${dmCall!.callId}');

  /// Whether there is no call here: never joined, left, or a join that
  /// failed.
  bool get isCallOver =>
      connectionState == LiveKitConnectionState.error ||
      connectionState == LiveKitConnectionState.disconnected;

  /// Whether this is no longer the call [previous] was: another one, none,
  /// or a join that failed. What a share, which is part of being in the
  /// call, has to follow.
  bool leftCall(LiveKitState previous) =>
      callKey != previous.callKey || (isCallOver && !previous.isCallOver);

  /// Whether the microphone is live: the user wants it on, hasn't deafened
  /// themselves, isn't testing it, and no moderator has taken it away.
  bool get isMicOn =>
      isMicEnabled &&
      !isSelfDeafened &&
      !isServerMuted &&
      !isServerDeafened &&
      !isSpeakDenied;

  /// Whether the microphone should be open: transmitting, or under
  /// push-to-talk waiting for the key.
  ///
  /// Push-to-talk keeps the device running between presses and only mutes
  /// the track. Stopping it on every release meant every press opened the
  /// device again, and the first part of what was said went nowhere while it
  /// started. Muting by hand, deafening or being muted by a moderator still
  /// let go of the device.
  ///
  /// `micEnabled` overrides only the user's own toggle, for the connect path
  /// where the stored preference is passed in before it reaches state. Their
  /// own deafen and any moderation always come from state.
  bool capturesMic({
    required bool pushToTalk,
    required bool hasPushToTalkKey,
    bool? micEnabled,
  }) {
    if (!(micEnabled ?? isMicEnabled)) return false;
    if (isDeafenedEffective || isServerMuted || isSpeakDenied) return false;
    return !pushToTalk || hasPushToTalkKey;
  }

  /// Whether the call hears the microphone: open, and under push-to-talk
  /// with the key down. The one rule for it — the mic badge on the taskbar
  /// asks this too, so it cannot say "live" while nobody hears you.
  bool transmitsMic({
    required bool pushToTalk,
    required bool hasPushToTalkKey,
    bool? micEnabled,
  }) {
    if (!capturesMic(
      pushToTalk: pushToTalk,
      hasPushToTalkKey: hasPushToTalkKey,
      micEnabled: micEnabled,
    )) {
      return false;
    }
    return !pushToTalk || isPushToTalkPressed;
  }

  /// Whether people in a call can hear you right now: [transmitsMic] in a
  /// call that is connected. What the taskbar's mic badge shows.
  bool micLive({required bool pushToTalk, required bool hasPushToTalkKey}) =>
      connectionState == LiveKitConnectionState.connected &&
      transmitsMic(pushToTalk: pushToTalk, hasPushToTalkKey: hasPushToTalkKey);

  /// Deafened by this device — their own choice, or the mic test. What the
  /// rest of the call is told.
  bool get isSelfDeafened => isDeafened || isMicTesting;

  /// The server the call is on, whichever kind of call, or null outside one.
  String? get callServerId => dmCall?.serverId ?? currentServerId;

  /// Deafened for any reason — their own choice, the mic test, or a
  /// moderator's.
  bool get isDeafenedEffective => isSelfDeafened || isServerDeafened;

  /// Whether a moderator is holding the mic or the ears, which is what makes
  /// the local controls unusable rather than merely off.
  bool get isModerated => isServerMuted || isServerDeafened;

  /// Whether the mic button won't move: a moderator holds it, or the channel
  /// does not let us speak.
  bool get isMicHeld => isModerated || isSpeakDenied;

  /// What the mic button says while [isMicHeld].
  String get micHeldLabel =>
      isModerated ? 'Muted by a moderator' : 'You can\'t speak here';

  /// Why the mic won't move, for a tap: [moderationNotice], or the channel's
  /// rule. Deafen is not held by the channel, so this is the mic's alone.
  String? get micHeldNotice =>
      moderationNotice ??
      (isSpeakDenied
          ? 'This channel doesn\'t let you speak. You can still listen.'
          : null);

  /// Whether "Mute all except {name}" holds [userId]'s voice. Menus show
  /// such a person as muted, so their Unmute is there to let them through.
  bool holdsVoiceOf(String userId) =>
      listeningOnlyTo != null && !listeningOnlyTo!.contains(userId);

  /// Whether "Talk only to {name}" keeps your microphone from
  /// [userId]. Menus show such a person as hidden from, so "Stop hiding my
  /// voice" is there to let them hear you.
  bool withholdsVoiceFrom(String userId) =>
      voiceOnlyFor != null && !voiceOnlyFor!.contains(userId);

  /// Whether [userId]'s Rift tells this call when they die in CS2: CS2
  /// running beside it with "Know when players die" on. A choice of how you
  /// hear them dead is offered only then; for anyone else it does nothing,
  /// and showing it made people think it did.
  bool reportsCs2(String userId) =>
      deadReportOf(deadReports, userId)?.reporting ?? false;

  /// Why the voice controls won't move, or null when nothing is holding them.
  ///
  /// The button already carries this as a tooltip, which is no use at all on a
  /// phone: there is no hover, so a moderated user taps mute, watches nothing
  /// happen, and has been given no reason to think anything other than that
  /// the app is broken. The control bar shows this on tap instead.
  ///
  /// Deafen is reported ahead of mute because it is the stronger of the two
  /// and it takes the mic with it — saying "muted" to someone who also can't
  /// hear anything answers the smaller half of their question.
  String? get moderationNotice {
    if (isServerDeafened) {
      return 'A moderator has deafened you on this server. You can\'t turn '
          'your mic or sound back on until they undo it.';
    }
    if (isServerMuted) {
      return 'A moderator has muted you on this server. You can\'t unmute '
          'yourself until they undo it.';
    }
    return null;
  }

  LiveKitState copyWith({
    LiveKitConnectionState? connectionState,
    Room? room,
    String? currentChannelId,
    String? currentServerId,
    DmCallPlace? dmCall,
    ConnectionFailure? failure,
    List<Participant>? participants,
    bool? isMicEnabled,
    bool? isCameraEnabled,
    bool? isScreenSharing,
    bool? isDeafened,
    bool? isMicTesting,
    bool? isPushToTalkPressed,
    Set<String>? subscribedScreenshares,
    Map<String, WatchedPicture>? watchedPictures,
    bool? isServerMuted,
    bool? isServerDeafened,
    bool? isSpeakDenied,
    DateTime? connectedAt,
    String? connectedLivekitUrl,
    String? streamToOpen,
    int? arrivals,
    Set<String>? listeningOnlyTo,
    bool clearListeningOnlyTo = false,
    Set<String>? voiceOnlyFor,
    bool clearVoiceOnlyFor = false,
    Notice? notice,
    List<CallClipAudio>? pendingClips,
    Map<String, DeadReport>? deadReports,
    DeadReport? cs2Self,
    bool clearStreamToOpen = false,
    bool clearRoom = false,
    bool clearChannelId = false,
    bool clearServerId = false,
    bool clearDmCall = false,
    bool clearFailure = false,
  }) {
    final nextConnection = connectionState ?? this.connectionState;
    final nextChannelId = clearChannelId
        ? null
        : (currentChannelId ?? this.currentChannelId);
    final nextDmCall = clearDmCall ? null : (dmCall ?? this.dmCall);
    // Tied to the call rather than cleared at each way out of one: a leave,
    // a move to another channel or a DM call all change the call's key, and
    // a rejoin of the same call keeps it.
    final sameCall =
        (nextChannelId ??
            (nextDmCall == null ? null : 'dm:${nextDmCall.callId}')) ==
        callKey;
    return LiveKitState(
      connectionState: nextConnection,
      room: clearRoom ? null : (room ?? this.room),
      currentChannelId: nextChannelId,
      currentServerId: clearChannelId || clearServerId
          ? null
          : (currentServerId ?? this.currentServerId),
      dmCall: nextDmCall,
      failure: clearFailure ? null : (failure ?? this.failure),
      participants: participants ?? this.participants,
      cells: participants == null
          ? cells
          : [
              for (final tile in roomVoiceTiles(participants))
                roomTileKey(tile),
            ],
      shareAbouts: participants == null
          ? shareAbouts
          : {
              for (final p in participants)
                if (p.attributes[VoiceAttributes.aboutKey] case final about?
                    when about.isNotEmpty && _sharesAScreen(p))
                  p.identity: about,
            },
      isMicEnabled: isMicEnabled ?? this.isMicEnabled,
      isCameraEnabled: isCameraEnabled ?? this.isCameraEnabled,
      isScreenSharing: isScreenSharing ?? this.isScreenSharing,
      isDeafened: isDeafened ?? this.isDeafened,
      isMicTesting: isMicTesting ?? this.isMicTesting,
      isPushToTalkPressed: isPushToTalkPressed ?? this.isPushToTalkPressed,
      subscribedScreenshares:
          subscribedScreenshares ?? this.subscribedScreenshares,
      watchedPictures: watchedPictures ?? this.watchedPictures,
      // A moderator's hold and a channel without Speak are the call's, and
      // the next call's room says its own once it connects. Kept after a
      // leave, they held the dock's buttons with no call to lift them in.
      isServerMuted: sameCall && (isServerMuted ?? this.isServerMuted),
      isServerDeafened: sameCall && (isServerDeafened ?? this.isServerDeafened),
      isSpeakDenied: sameCall && (isSpeakDenied ?? this.isSpeakDenied),
      // Tied to the connection rather than cleared by hand at each of the
      // places a call can end, so no path out of a call can leave a stale one.
      connectedAt: nextConnection == LiveKitConnectionState.connected
          ? (connectedAt ?? this.connectedAt)
          : null,
      // Tied to the connection for the same reason: an address kept after a
      // call ended would name a region the next one may not be on.
      connectedLivekitUrl: nextConnection == LiveKitConnectionState.connected
          ? (connectedLivekitUrl ?? this.connectedLivekitUrl)
          : null,
      streamToOpen:
          nextConnection == LiveKitConnectionState.connected &&
              !clearStreamToOpen
          ? (streamToOpen ?? this.streamToOpen)
          : null,
      arrivals: arrivals ?? this.arrivals,
      listeningOnlyTo: sameCall && !clearListeningOnlyTo
          ? (listeningOnlyTo ?? this.listeningOnlyTo)
          : null,
      voiceOnlyFor: sameCall && !clearVoiceOnlyFor
          ? (voiceOnlyFor ?? this.voiceOnlyFor)
          : null,
      notice: notice ?? this.notice,
      pendingClips: sameCall ? (pendingClips ?? this.pendingClips) : const [],
      deadReports: sameCall ? (deadReports ?? this.deadReports) : const {},
      cs2Self: cs2Self ?? this.cs2Self,
    );
  }

  static bool _sharesAScreen(Participant p) =>
      ParticipantIdentity.isScreenshare(p.identity) ||
      p.videoTrackPublications.any(
        (t) => t.source == TrackSource.screenShareVideo,
      );

  @override
  List<Object?> get props => [
    connectionState,
    room,
    currentChannelId,
    currentServerId,
    dmCall,
    failure,
    participants,
    cells,
    shareAbouts,
    isMicEnabled,
    isCameraEnabled,
    isScreenSharing,
    isDeafened,
    isMicTesting,
    isPushToTalkPressed,
    SetProp(subscribedScreenshares),
    watchedPictures,
    isServerMuted,
    isServerDeafened,
    isSpeakDenied,
    connectedAt,
    connectedLivekitUrl,
    streamToOpen,
    arrivals,
    listeningOnlyTo,
    voiceOnlyFor,
    notice,
    pendingClips,
    deadReports,
    cs2Self,
  ];
}
