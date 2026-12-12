part of 'app_cubit.dart';

/// See [AppCubit]. Grouped by what each field belongs to; everything here is
/// this device's choice alone.
@JsonSerializable(explicitToJson: true)
class AppState extends Equatable {
  // ── Persisted ──────────────────────────────────────────────
  /// Whether the left sidebar is shown. Hidden it takes no width at all and a
  /// button at the start of the pane's header brings it back — the member
  /// list has the same at the other end.
  /// It used to be `isPinned`, when hiding it meant swapping the panel for an
  /// overlay that slid out on hover.
  final bool sidebarOpen;
  final bool audioEnabled;
  final bool videoEnabled;
  final bool pushToTalkEnabled;
  final int? pushToTalkKeyId;
  final String? pushToTalkKeyLabel;

  /// Keys for mute, deafen and leave call, heard from anywhere.
  final CallShortcuts callShortcuts;

  /// Keeping the last stretch of every call for the clip shortcut, on
  /// Windows, Linux and the Mac. The call is told (CALLS.md, *Clipping a
  /// call*).
  final bool clippingEnabled;

  /// How much a clip holds: 30, 60 or 120 seconds.
  final int clipSeconds;

  /// Whether a clip holds this person's own microphone beside the call.
  final bool clipIncludeMic;

  /// The desktop's shortcut ids (Linux portal) it answered for last, so a
  /// refused dialog can fall back on them even straight after a launch: the
  /// desktop keeps its grants between runs, and one Cancel used to drop
  /// every key until the next change.
  final List<String> desktopShortcutsGranted;

  /// Push-to-talk said no to in the desktop's dialog, as
  /// `<id>=<suggested key>` (`refusalKey`), one per id. Not asked for again until that key
  /// changes — without it the dialog came back every launch. A call shortcut
  /// said no to loses its keys instead (`afterDecline`).
  final List<String> desktopShortcutsRefused;
  final bool titleBarVisible;
  final ScreenShareSettings screenShareSettings;
  final Map<String, ParticipantSetting> participantSettings;
  final double? windowWidth;
  final double? windowHeight;
  final double? windowX;
  final double? windowY;

  /// Whether clicking another voice channel while in a call asks first. On
  /// by default: one click used to drop the call and join the next room, and
  /// the people left behind hear you leave whether or not you meant to.
  final bool askBeforeVoiceSwitch;

  /// Whether Rift says so when Windows turns other apps down for a call
  /// (`DuckingChip`). On until the person turns it off in Settings.
  final bool showDuckingHint;

  /// Whether the game being played goes in our presence entry, for each
  /// server's members to see (#25). Off until turned on in Settings:
  /// presence is not sealed, so the servers read it too. Where it goes is
  /// [showsPlayingOn].
  final bool showPlaying;

  /// Which servers [showPlaying] reaches: all, all but [playingHiddenOn], or
  /// only [playingOnlyOn].
  @JsonKey(fromJson: PlayingReach.fromJson)
  final PlayingReach playingReach;

  /// Server ids picked under [PlayingReach.except], and under
  /// [PlayingReach.only]. Two lists, so changing the mode loses no picks.
  final List<String> playingHiddenOn;
  final List<String> playingOnlyOn;
  final bool statsOverlayPinned;

  /// Whether a watched stream shows the full stats card. Off by default: the
  /// quality badge beside the sharer's name covers what most people check.
  final bool showStreamStats;

  /// Where a watched stream's sharer's camera floats (`StreamCameraPip`),
  /// and whether it is put away. Kept between streams: someone who moved it
  /// off a game's minimap wants it there on the next one too.
  final StreamPipCorner streamPipCorner;
  final bool streamPipHidden;

  /// The camera's width as a share of the stream's, so it keeps its
  /// proportion between the stage and edge to edge.
  final double streamPipScale;

  /// Which corner of the centre pane a watched stream floats in while the
  /// call is not on screen (`CallStreamPip`).
  final StreamPipCorner callPipCorner;

  /// Its width, as last resized: a pane only ever narrows it for a while.
  final double callPipWidth;

  /// What to do with an image the on-device classifier flags. Per device,
  /// because the verdict is: the model runs on bytes only this device holds.
  final SensitiveContentMode sensitiveContentMode;

  /// Whether this device builds a preview for a link as it is typed. The
  /// fetch is made from here, by the sender, and nowhere else — so this is
  /// a choice about what this device reaches out to.
  final bool linkPreviewsEnabled;

  /// How much of each conversation message search keeps on this device.
  @JsonKey(fromJson: SearchLevel.fromJson)
  final SearchLevel searchLevel;

  /// Whether search's background download waits out a call. Off: Rift is
  /// mostly open during calls, and someone who only opens it then would
  /// otherwise find no history when they come to search.
  final bool searchPausesInCalls;

  /// Whether it waits while a game runs; with it off, the download never
  /// turns the game watcher on either.
  final bool searchPausesInGames;

  /// Whether a phone's download waits for Wi-Fi.
  final bool searchPausesOnMobileData;

  /// Whether the title bar says "No internet". On by default; a machine whose
  /// platform keeps doubting a connection that works can turn it off. A
  /// server that can't be reached is still shown — that one is about Rift.
  final bool showOfflineChip;

  /// Whether a share under Wayland is captured on the GPU. On by default; a
  /// machine where a share looks wrong can go back to the old capture, from
  /// the next share.
  final bool gpuScreenCapture;

  /// Whether updates include pre-releases (betas). Unset until the person
  /// chooses, and then it follows the installed version: someone who
  /// installed a beta gets the next beta. A beta saves it as on when it
  /// starts ([UpdateCubit]), so the stable it updates to keeps betas coming.
  /// See [wantsBetaUpdates].
  final bool? betaUpdates;

  /// A Linux folder copy (the `.tar.gz`)'s answer to "Add Rift to your app
  /// menu?": null until asked, then whether it was added. Asked once; Settings
  /// has the button for a later change of mind.
  final bool? addToAppMenu;

  /// Whether the computer starts Rift when the person signs in. Unset until
  /// they choose, and then [LoginLaunch.onByDefault] decides: on for their own
  /// installed copy. See [AppCubit.launchesAtLogin].
  final bool? launchAtLogin;

  /// Whether a start at sign-in stays in the tray rather than opening the
  /// window. Starting Rift by hand always opens it.
  final bool startMinimized;

  /// [betaUpdates], or when unset, whether [installedVersion] is itself a
  /// pre-release (it has a `-`, as in 1.4.0-beta.1).
  bool wantsBetaUpdates(String? installedVersion) =>
      betaUpdates ?? (installedVersion?.contains('-') ?? false);

  /// Whether the right-hand member sidebar is expanded. Persisted so the
  /// layout survives a restart.
  final bool membersSidebarOpen;

  /// Whether the docked member list is actually showing: the saved choice,
  /// unless a focused call tile has it out of the way.
  bool get membersSidebarShown => membersSidebarOpen && !membersHiddenForFocus;

  /// How wide the user has dragged the left sidebar. Stored raw and clamped
  /// on read by [SidebarSizing], because the window it was chosen in is not
  /// necessarily the window it will next be shown in.
  final double sidebarWidth;

  /// The member list's dragged width, stored raw for the same reason.
  final double membersSidebarWidth;

  /// How much of a DM conversation's height its call takes, as the user last
  /// dragged it. Stored raw and clamped on read (`DmCallStage`), like the
  /// widths above.
  final double dmCallStageShare;

  /// The main output: everything plays here unless [soundOutputs] gives a
  /// kind of sound its own. Read [callOutputId], [streamOutputId] or
  /// [dingOutputId] to know where something actually plays.
  final String? outputDeviceId;
  final String? inputDeviceId;

  /// The devices calls, streams and dings play on when split off the main
  /// output (Voice & audio → Advanced, Windows and Linux).
  final SoundOutputs soundOutputs;

  /// What to do about CS2 deaths in a call (#27): whether this computer
  /// reports yours, and how loud dead players are.
  final DeadPlayerSettings deadPlayers;

  /// Where the call plays: voices, sound shares and the soundboard. Null is
  /// the system default.
  String? get callOutputId =>
      soundOutputs.deviceFor(SoundKind.calls, outputDeviceId);

  /// Where a share Rift plays itself plays (`RustWatch.playsSound`).
  String? get streamOutputId =>
      soundOutputs.deviceFor(SoundKind.streams, outputDeviceId);

  /// Where Rift's own cues play (`SoundService`).
  String? get dingOutputId =>
      soundOutputs.deviceFor(SoundKind.dings, outputDeviceId);

  /// How loud every call is here, on top of each person's own volume: 1 is
  /// as sent, and up to [CallVolume.max].
  final double outputVolume;

  /// How loud the microphone is sent, as its slider reads: 1 as it is, and up
  /// to [MicVolume.max]. Applied where [MicVolume.adjustable].
  final double inputVolume;

  // ── Audio processing (applied to the mic capture track) ────
  /// Saved as a bool before it was a choice; [NoiseSuppression.fromJson]
  /// reads both.
  @JsonKey(fromJson: NoiseSuppression.fromJson)
  final NoiseSuppression noiseSuppression;

  /// DPDFNet-2 alone, when [noiseSuppression] is DPDFNet. Otherwise it runs
  /// DPDFNet-8, as it starts, and goes over to DPDFNet-2 by itself for the
  /// rest of a call on a computer too slow.
  final bool dpdfnetSmall;
  final bool echoCancellation;
  final bool autoGainControl;

  // ── The soundboard, as this device hears it ───────────────
  // Both of these are the *listener's*, and neither asks a server anything.
  // A clip is played locally by everyone who receives the press, so what it
  // sounds like here is decided here — and per-person volume for a single
  // sound goes in [participantSettings] under
  // `ParticipantIdentity.soundboardSettingsKey`, beside the one for a voice
  // and the one for a shared track.

  /// Whether this device plays **other people's** clips at all. Never your
  /// own — see [SoundboardVolume] for why the two differ.
  final bool soundboardMuted;

  /// How loud, 0–1, when it does. Starts below the room: a clip is a
  /// punctuation mark and should not be louder than the person talking.
  final double soundboardVolume;

  // ── Chat videos, as this device plays them ────────────────
  /// How loud a video in a chat plays, 0–1, and whether it is muted: one
  /// setting for every video, so the next one starts where the last was
  /// left, as a browser's player does.
  final double chatVideoVolume;
  final bool chatVideoMuted;

  // ── Rift's own sounds, as this device hears them ──────────
  /// Mute and volume for each [AppSound], keyed by its name. Absent
  /// until somebody moves one, so [AppSound.settingIn] supplies the default.
  final Map<String, ParticipantSetting> appSounds;

  // ── People your voice is hidden from ──────────────────────
  /// User ids of the people who must not hear you, in any call — see
  /// `VoicePrivacy`. The call server enforces it, not their app.
  ///
  /// Kept here rather than on [ParticipantSetting]: those are how *you* hear
  /// somebody, and this is the other direction. Like them it stays on this
  /// device; another device of yours does not know about it.
  final List<String> voiceHiddenFrom;

  // ── People whose keys you have checked ────────────────────
  /// The safety code you saw when you marked somebody verified, under
  /// `<tier>:<their id>` — see `SafetyCode`. Kept rather than a bare flag, so
  /// a key that changes afterwards no longer matches and the profile can say
  /// so instead of going on claiming they are verified.
  ///
  /// This device's belief and nobody else's: it is not uploaded, and another
  /// device of yours has to check for itself.
  final Map<String, String> verifiedCodes;

  /// The chat key last seen for each person, under the same
  /// `<tier>:<their id>` — see [SeenKey]. What says a key changed for
  /// somebody nobody verified, which is almost everybody.
  final Map<String, SeenKey> seenKeys;

  /// Emoji the user reaches for, most recent first, capped at
  /// [AppCubit.maxRecentEmojis]. Kept here rather than in the emoji package's
  /// own store: its writer needs a handle to the widget it ships, which the
  /// app's own picker doesn't use.
  final List<String> recentEmojis;

  /// Linux: programs heard playing sound, newest first, so a share can pick
  /// one while it plays nothing (`ScreenShareSources.listAudio`).
  final List<AudioAppHeard> audioAppsHeard;

  /// The call Restart to update left, for the next start to rejoin — see
  /// [CallToResume]. Taken, and cleared, by the first start after it.
  final CallToResume? callToResume;

  // ── Transient (not stored in JSON) ─────────────────────────
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool isHovered;
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? selectedChannelId;
  @JsonKey(includeFromJson: false, includeToJson: false)
  final List<ParticipantInfo> participants;

  /// Which surface the centre pane is showing.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final HomeSurface surface;

  /// Whether the docked member list is out of the way for a focused call
  /// tile. Kept apart from [membersSidebarOpen] so leaving focus puts back
  /// whatever the user had, without anything remembering it.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool membersHiddenForFocus;

  /// A focused call has gone idle: one tile fills the stage and its controls
  /// have faded. With both side panels hidden too, the shell drops the
  /// gutter and the panel's corners so the stream runs to the window's edge.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool stageChromeHidden;

  /// Whether the call's stage is on screen (`RoomView` is mounted). While it
  /// is not, a watched stream floats over whatever is (`CallStreamPip`).
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool callStageShown;

  /// Whose stream was last opened full size on the call's stage — the one
  /// `CallStreamPip` floats while it is still watched (`callPipStream`).
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? streamLookedAt;

  /// A DM call has been given the whole conversation pane: the conversation
  /// list folds away and the messages move to a side panel. For one call
  /// only — hanging up puts the split back.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool dmCallExpanded;

  /// Whether an expanded DM call has its messages open beside it.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool dmCallChatOpen;

  /// The push-to-talk key as the desktop reports it ("Press F9"), while a
  /// desktop shortcut is bound — null otherwise. On Linux the desktop owns
  /// the key once it has asked the user, and re-binding with a different
  /// suggestion gets the old key back, so this, not [pushToTalkKeyLabel], is
  /// the key that actually works.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? desktopPushToTalkKey;

  /// Rift is waiting on the desktop for the push-to-talk key — binding, or
  /// the user looking at the desktop's dialog. Settings holds its controls
  /// until the answer arrives, because a key picked meanwhile is replaced by
  /// whatever the desktop says.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool desktopPushToTalkPending;

  /// The call shortcuts the Linux desktop delivers from anywhere, with the
  /// key as it describes it (`Press <Shift><Control>m`). The window's own
  /// handler leaves these alone, since the desktop takes their keys from the
  /// window too, and Settings says the key is the desktop's to change.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final Map<CallShortcut, String> desktopCallShortcuts;

  /// Whether the runner's key hook may hear other apps. Only macOS asks
  /// (Input Monitoring, `HostPlatform.hookNeedsPermission`); true elsewhere.
  /// While it is false, push-to-talk and the call shortcuts work only in
  /// Rift's window, and Settings says how to allow it.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final bool keyHookAllowed;

  /// What the noise filter is busy with while a choice takes effect, for
  /// settings to say so ([NoiseFilter.work]).
  @JsonKey(includeFromJson: false, includeToJson: false)
  final NoiseFilterWork noiseFilterWork;

  /// What the microphone gets now under [noiseSuppression]: the model chosen
  /// once it runs, and until then what stands in for it, Standard while its
  /// files download ([NoiseFilter.inEffect]). A call sets its microphone up
  /// again when this moves to or from Standard.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final NoiseSuppression noiseInEffect;

  const AppState({
    this.sidebarOpen = true,
    this.audioEnabled = true,
    this.videoEnabled = false,
    this.pushToTalkEnabled = false,
    this.pushToTalkKeyId,
    this.pushToTalkKeyLabel,
    this.callShortcuts = const CallShortcuts(),
    this.clippingEnabled = false,
    this.clipSeconds = 60,
    this.clipIncludeMic = false,
    this.desktopShortcutsGranted = const [],
    this.desktopShortcutsRefused = const [],
    this.titleBarVisible = true,
    this.screenShareSettings = const ScreenShareSettings(),
    this.participantSettings = const {},
    this.voiceHiddenFrom = const [],
    this.windowWidth,
    this.windowHeight,
    this.windowX,
    this.windowY,
    this.askBeforeVoiceSwitch = true,
    this.showDuckingHint = true,
    this.showPlaying = false,
    this.playingReach = PlayingReach.all,
    this.playingHiddenOn = const [],
    this.playingOnlyOn = const [],
    this.verifiedCodes = const {},
    this.seenKeys = const {},
    this.statsOverlayPinned = false,
    this.showStreamStats = false,
    this.streamPipCorner = StreamPipCorner.bottomRight,
    this.streamPipHidden = false,
    this.streamPipScale = 0.2,
    this.callPipCorner = StreamPipCorner.bottomRight,
    this.callPipWidth = 320,
    this.sensitiveContentMode = SensitiveContentMode.blur,
    this.linkPreviewsEnabled = true,
    this.searchLevel = SearchLevel.fifty,
    this.searchPausesInCalls = false,
    this.searchPausesInGames = true,
    this.searchPausesOnMobileData = true,
    this.showOfflineChip = true,
    this.gpuScreenCapture = true,
    this.betaUpdates,
    this.addToAppMenu,
    this.launchAtLogin,
    this.startMinimized = false,
    this.outputDeviceId,
    this.inputDeviceId,
    this.soundOutputs = const SoundOutputs(),
    this.deadPlayers = const DeadPlayerSettings(),
    this.outputVolume = 1.0,
    this.inputVolume = 1.0,
    this.noiseSuppression = NoiseSuppression.dpdfnet,
    this.dpdfnetSmall = false,
    this.echoCancellation = true,
    this.autoGainControl = true,
    this.recentEmojis = const [],
    this.audioAppsHeard = const [],
    this.callToResume,
    this.soundboardMuted = false,
    this.soundboardVolume = 0.6,
    this.chatVideoVolume = 1.0,
    this.chatVideoMuted = false,
    this.appSounds = const {},
    this.membersSidebarOpen = true,
    this.sidebarWidth = K.sidebarWidth,
    this.membersSidebarWidth = K.membersSidebarWidth,
    this.dmCallStageShare = K.dmCallStageShare,
    this.isHovered = false,
    this.selectedChannelId,
    this.participants = const [],
    this.surface = HomeSurface.server,
    this.membersHiddenForFocus = false,
    this.stageChromeHidden = false,
    this.callStageShown = false,
    this.streamLookedAt,
    this.dmCallExpanded = false,
    this.dmCallChatOpen = true,
    this.desktopPushToTalkKey,
    this.desktopPushToTalkPending = false,
    this.desktopCallShortcuts = const {},
    this.keyHookAllowed = true,
    this.noiseFilterWork = NoiseFilterWork.none,
    this.noiseInEffect = NoiseSuppression.standard,
  });

  /// Somebody you verified now has a key you have not checked. Sending is
  /// held until you do: you said this key was theirs, and a server that
  /// swapped it would be reading whatever you send next. Comparing the new
  /// code or forgetting the old one both clear it, as both acknowledge.
  bool keyChangedSinceVerified(String person) =>
      verifiedCodes.containsKey(person) &&
      (seenKeys[person]?.unacknowledgedChange ?? false);

  /// Everybody [keyChangedSinceVerified] holds.
  /// Whether our presence entry on [serverId] says what we are playing.
  bool showsPlayingOn(String serverId) =>
      showPlaying &&
      switch (playingReach) {
        PlayingReach.all => true,
        PlayingReach.except => !playingHiddenOn.contains(serverId),
        PlayingReach.only => playingOnlyOn.contains(serverId),
      };

  /// Whether what you play reaches any of [serverIds].
  bool showsPlayingOnAny(Iterable<String> serverIds) =>
      serverIds.any(showsPlayingOn);

  /// The servers picked for the mode chosen: none under [PlayingReach.all].
  List<String> get playingPicked => switch (playingReach) {
    PlayingReach.all => const [],
    PlayingReach.except => playingHiddenOn,
    PlayingReach.only => playingOnlyOn,
  };

  Set<String> get keysToCheck => {
    for (final person in verifiedCodes.keys)
      if (keyChangedSinceVerified(person)) person,
  };

  /// This device's mute and volume for what is stored under [key], or the
  /// default for that kind of key: your own stream's sound starts muted
  /// ([ParticipantIdentity.ownStreamSettingsKey]), everything else on.
  ParticipantSetting settingFor(String key) =>
      participantSettings[key] ??
      ParticipantSetting(muted: ParticipantIdentity.isOwnStreamKey(key));

  AppState copyWith({
    bool? sidebarOpen,
    bool? audioEnabled,
    bool? videoEnabled,
    bool? pushToTalkEnabled,
    int? pushToTalkKeyId,
    String? pushToTalkKeyLabel,
    bool clearPushToTalkKeybind = false,
    CallShortcuts? callShortcuts,
    bool? clippingEnabled,
    int? clipSeconds,
    bool? clipIncludeMic,
    List<String>? desktopShortcutsGranted,
    List<String>? desktopShortcutsRefused,
    bool? titleBarVisible,
    ScreenShareSettings? screenShareSettings,
    Map<String, ParticipantSetting>? participantSettings,
    List<String>? voiceHiddenFrom,
    double? windowWidth,
    double? windowHeight,
    double? windowX,
    double? windowY,
    bool? askBeforeVoiceSwitch,
    bool? showDuckingHint,
    bool? showPlaying,
    PlayingReach? playingReach,
    List<String>? playingHiddenOn,
    List<String>? playingOnlyOn,
    Map<String, String>? verifiedCodes,
    Map<String, SeenKey>? seenKeys,
    bool? statsOverlayPinned,
    bool? showStreamStats,
    StreamPipCorner? streamPipCorner,
    bool? streamPipHidden,
    double? streamPipScale,
    StreamPipCorner? callPipCorner,
    double? callPipWidth,
    SensitiveContentMode? sensitiveContentMode,
    bool? linkPreviewsEnabled,
    SearchLevel? searchLevel,
    bool? searchPausesInCalls,
    bool? searchPausesInGames,
    bool? searchPausesOnMobileData,
    bool? showOfflineChip,
    bool? gpuScreenCapture,
    bool? betaUpdates,
    bool? addToAppMenu,
    bool? launchAtLogin,
    bool? startMinimized,
    String? outputDeviceId,
    bool clearOutputDeviceId = false,
    String? inputDeviceId,
    SoundOutputs? soundOutputs,
    DeadPlayerSettings? deadPlayers,
    double? outputVolume,
    double? inputVolume,
    bool clearInputDeviceId = false,
    NoiseSuppression? noiseSuppression,
    bool? dpdfnetSmall,
    bool? echoCancellation,
    bool? autoGainControl,
    List<String>? recentEmojis,
    List<AudioAppHeard>? audioAppsHeard,
    CallToResume? callToResume,
    bool clearCallToResume = false,
    bool? soundboardMuted,
    double? soundboardVolume,
    double? chatVideoVolume,
    bool? chatVideoMuted,
    Map<String, ParticipantSetting>? appSounds,
    bool? membersSidebarOpen,
    double? sidebarWidth,
    double? membersSidebarWidth,
    double? dmCallStageShare,
    bool? isHovered,
    String? selectedChannelId,
    bool clearSelectedChannelId = false,
    List<ParticipantInfo>? participants,
    HomeSurface? surface,
    bool? membersHiddenForFocus,
    bool? stageChromeHidden,
    bool? callStageShown,
    String? streamLookedAt,
    bool? dmCallExpanded,
    bool? dmCallChatOpen,
    String? desktopPushToTalkKey,
    bool clearDesktopPushToTalkKey = false,
    bool? desktopPushToTalkPending,
    Map<CallShortcut, String>? desktopCallShortcuts,
    bool? keyHookAllowed,
    NoiseFilterWork? noiseFilterWork,
    NoiseSuppression? noiseInEffect,
  }) {
    return AppState(
      sidebarOpen: sidebarOpen ?? this.sidebarOpen,
      audioEnabled: audioEnabled ?? this.audioEnabled,
      videoEnabled: videoEnabled ?? this.videoEnabled,
      pushToTalkEnabled: pushToTalkEnabled ?? this.pushToTalkEnabled,
      pushToTalkKeyId: clearPushToTalkKeybind
          ? null
          : (pushToTalkKeyId ?? this.pushToTalkKeyId),
      pushToTalkKeyLabel: clearPushToTalkKeybind
          ? null
          : (pushToTalkKeyLabel ?? this.pushToTalkKeyLabel),
      callShortcuts: callShortcuts ?? this.callShortcuts,
      clippingEnabled: clippingEnabled ?? this.clippingEnabled,
      clipSeconds: clipSeconds ?? this.clipSeconds,
      clipIncludeMic: clipIncludeMic ?? this.clipIncludeMic,
      desktopShortcutsGranted:
          desktopShortcutsGranted ?? this.desktopShortcutsGranted,
      desktopShortcutsRefused:
          desktopShortcutsRefused ?? this.desktopShortcutsRefused,
      titleBarVisible: titleBarVisible ?? this.titleBarVisible,
      screenShareSettings: screenShareSettings ?? this.screenShareSettings,
      participantSettings: participantSettings ?? this.participantSettings,
      voiceHiddenFrom: voiceHiddenFrom ?? this.voiceHiddenFrom,
      windowWidth: windowWidth ?? this.windowWidth,
      windowHeight: windowHeight ?? this.windowHeight,
      windowX: windowX ?? this.windowX,
      windowY: windowY ?? this.windowY,
      askBeforeVoiceSwitch: askBeforeVoiceSwitch ?? this.askBeforeVoiceSwitch,
      showDuckingHint: showDuckingHint ?? this.showDuckingHint,
      showPlaying: showPlaying ?? this.showPlaying,
      playingReach: playingReach ?? this.playingReach,
      playingHiddenOn: playingHiddenOn ?? this.playingHiddenOn,
      playingOnlyOn: playingOnlyOn ?? this.playingOnlyOn,
      verifiedCodes: verifiedCodes ?? this.verifiedCodes,
      seenKeys: seenKeys ?? this.seenKeys,
      statsOverlayPinned: statsOverlayPinned ?? this.statsOverlayPinned,
      showStreamStats: showStreamStats ?? this.showStreamStats,
      streamPipCorner: streamPipCorner ?? this.streamPipCorner,
      streamPipHidden: streamPipHidden ?? this.streamPipHidden,
      streamPipScale: streamPipScale ?? this.streamPipScale,
      callPipCorner: callPipCorner ?? this.callPipCorner,
      callPipWidth: callPipWidth ?? this.callPipWidth,
      sensitiveContentMode: sensitiveContentMode ?? this.sensitiveContentMode,
      linkPreviewsEnabled: linkPreviewsEnabled ?? this.linkPreviewsEnabled,
      searchLevel: searchLevel ?? this.searchLevel,
      searchPausesInCalls: searchPausesInCalls ?? this.searchPausesInCalls,
      searchPausesInGames: searchPausesInGames ?? this.searchPausesInGames,
      searchPausesOnMobileData:
          searchPausesOnMobileData ?? this.searchPausesOnMobileData,
      showOfflineChip: showOfflineChip ?? this.showOfflineChip,
      gpuScreenCapture: gpuScreenCapture ?? this.gpuScreenCapture,
      betaUpdates: betaUpdates ?? this.betaUpdates,
      addToAppMenu: addToAppMenu ?? this.addToAppMenu,
      launchAtLogin: launchAtLogin ?? this.launchAtLogin,
      startMinimized: startMinimized ?? this.startMinimized,
      outputDeviceId: clearOutputDeviceId
          ? null
          : (outputDeviceId ?? this.outputDeviceId),
      inputDeviceId: clearInputDeviceId
          ? null
          : (inputDeviceId ?? this.inputDeviceId),
      soundOutputs: soundOutputs ?? this.soundOutputs,
      deadPlayers: deadPlayers ?? this.deadPlayers,
      outputVolume: outputVolume ?? this.outputVolume,
      inputVolume: inputVolume ?? this.inputVolume,
      noiseSuppression: noiseSuppression ?? this.noiseSuppression,
      dpdfnetSmall: dpdfnetSmall ?? this.dpdfnetSmall,
      echoCancellation: echoCancellation ?? this.echoCancellation,
      autoGainControl: autoGainControl ?? this.autoGainControl,
      recentEmojis: recentEmojis ?? this.recentEmojis,
      audioAppsHeard: audioAppsHeard ?? this.audioAppsHeard,
      callToResume: clearCallToResume
          ? null
          : (callToResume ?? this.callToResume),
      soundboardMuted: soundboardMuted ?? this.soundboardMuted,
      soundboardVolume: soundboardVolume ?? this.soundboardVolume,
      chatVideoVolume: chatVideoVolume ?? this.chatVideoVolume,
      chatVideoMuted: chatVideoMuted ?? this.chatVideoMuted,
      appSounds: appSounds ?? this.appSounds,
      membersSidebarOpen: membersSidebarOpen ?? this.membersSidebarOpen,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      membersSidebarWidth: membersSidebarWidth ?? this.membersSidebarWidth,
      dmCallStageShare: dmCallStageShare ?? this.dmCallStageShare,
      isHovered: isHovered ?? this.isHovered,
      selectedChannelId: clearSelectedChannelId
          ? null
          : (selectedChannelId ?? this.selectedChannelId),
      participants: participants ?? this.participants,
      surface: surface ?? this.surface,
      membersHiddenForFocus:
          membersHiddenForFocus ?? this.membersHiddenForFocus,
      stageChromeHidden: stageChromeHidden ?? this.stageChromeHidden,
      callStageShown: callStageShown ?? this.callStageShown,
      streamLookedAt: streamLookedAt ?? this.streamLookedAt,
      dmCallExpanded: dmCallExpanded ?? this.dmCallExpanded,
      dmCallChatOpen: dmCallChatOpen ?? this.dmCallChatOpen,
      desktopPushToTalkKey: clearDesktopPushToTalkKey
          ? null
          : (desktopPushToTalkKey ?? this.desktopPushToTalkKey),
      desktopPushToTalkPending:
          desktopPushToTalkPending ?? this.desktopPushToTalkPending,
      desktopCallShortcuts: desktopCallShortcuts ?? this.desktopCallShortcuts,
      keyHookAllowed: keyHookAllowed ?? this.keyHookAllowed,
      noiseFilterWork: noiseFilterWork ?? this.noiseFilterWork,
      noiseInEffect: noiseInEffect ?? this.noiseInEffect,
    );
  }

  /// Written with every save. Settings saved without it are from when
  /// RNNoise was the default, which nearly everyone kept, so their RNNoise is
  /// moved to DPDFNet once: RNNoise made voices sound robotic. Nothing tells
  /// a kept default from a choice, so a few who picked RNNoise are moved too;
  /// picking it again sticks.
  static const _movedToDpdfnet = 'movedToDpdfnet';

  /// Written with every save too. Settings saved without it are from when
  /// DPDFNet-8 was first the default, so they move to DPDFNet-2 once, as the
  /// RNNoise move did: it takes about a third of the time, and two testers'
  /// games stuttered beside a call (Oct 24). Picking DPDFNet-8 again sticks.
  /// New installs start on DPDFNet-8 again since Nov 6, and with this written
  /// they stay there; whoever has settings already keeps what they hold.
  static const _movedToDpdfnet2 = 'movedToDpdfnet2';

  factory AppState.fromJson(Map<String, dynamic> json) {
    var state = _$AppStateFromJson(json);
    if (json[_movedToDpdfnet] != true &&
        state.noiseSuppression == NoiseSuppression.rnnoise) {
      state = state.copyWith(noiseSuppression: NoiseSuppression.dpdfnet);
    }
    if (json[_movedToDpdfnet2] != true) {
      state = state.copyWith(dpdfnetSmall: true);
    }
    return state;
  }

  Map<String, dynamic> toJson() => {
    ..._$AppStateToJson(this),
    _movedToDpdfnet: true,
    _movedToDpdfnet2: true,
  };

  @override
  List<Object?> get props => [
    sidebarOpen,
    audioEnabled,
    videoEnabled,
    pushToTalkEnabled,
    pushToTalkKeyId,
    pushToTalkKeyLabel,
    callShortcuts,
    clippingEnabled,
    clipSeconds,
    clipIncludeMic,
    desktopShortcutsGranted,
    desktopShortcutsRefused,
    titleBarVisible,
    screenShareSettings,
    participantSettings,
    voiceHiddenFrom,
    windowWidth,
    windowHeight,
    windowX,
    windowY,
    askBeforeVoiceSwitch,
    showDuckingHint,
    showPlaying,
    playingReach,
    playingHiddenOn,
    playingOnlyOn,
    statsOverlayPinned,
    showStreamStats,
    streamPipCorner,
    streamPipHidden,
    streamPipScale,
    callPipCorner,
    callPipWidth,
    sensitiveContentMode,
    linkPreviewsEnabled,
    searchLevel,
    searchPausesInCalls,
    searchPausesInGames,
    searchPausesOnMobileData,
    showOfflineChip,
    gpuScreenCapture,
    betaUpdates,
    addToAppMenu,
    launchAtLogin,
    startMinimized,
    membersSidebarOpen,
    sidebarWidth,
    membersSidebarWidth,
    dmCallStageShare,
    outputDeviceId,
    inputDeviceId,
    soundOutputs,
    deadPlayers,
    outputVolume,
    inputVolume,
    noiseSuppression,
    dpdfnetSmall,
    echoCancellation,
    autoGainControl,
    soundboardMuted,
    soundboardVolume,
    chatVideoVolume,
    chatVideoMuted,
    appSounds,
    verifiedCodes,
    seenKeys,
    recentEmojis,
    audioAppsHeard,
    callToResume,
    isHovered,
    selectedChannelId,
    participants,
    surface,
    membersHiddenForFocus,
    stageChromeHidden,
    callStageShown,
    streamLookedAt,
    dmCallExpanded,
    dmCallChatOpen,
    desktopPushToTalkKey,
    desktopPushToTalkPending,
    desktopCallShortcuts,
    keyHookAllowed,
    noiseFilterWork,
    noiseInEffect,
  ];
}
