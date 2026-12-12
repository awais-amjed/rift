import 'dart:async';
import 'dart:ui' show Offset, Size;

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:json_annotation/json_annotation.dart';

import '../../../data/classes/audio_app_heard.dart';
import '../../../data/classes/call_shortcuts.dart';
import '../../../data/classes/call_to_resume.dart';
import '../../../data/classes/dead_player_settings.dart';
import '../../../data/classes/key_shortcut.dart';
import '../../../data/classes/participant_info.dart';
import '../../../data/classes/participant_setting.dart';
import '../../../data/classes/screen_share_settings.dart';
import '../../../data/classes/search_level.dart';
import '../../../data/classes/seen_key.dart';
import '../../../data/classes/sound_outputs.dart';
import '../../../data/constants.dart';
import '../../../data/enums/app_sound.dart';
import '../../../data/enums/home_surface.dart';
import '../../../data/enums/noise_filter_work.dart';
import '../../../data/enums/noise_suppression.dart';
import '../../../data/enums/playing_reach.dart';
import '../../../data/enums/sensitive_content_mode.dart';
import '../../../data/enums/stream_pip_corner.dart';
import '../../../data/participant_identity.dart';
import '../../helper_methods.dart';
import '../../ptt/global_shortcuts_portal.dart';
import '../../services/call_volume.dart';
import '../../services/hydrated_keys.dart';
import '../../services/login_launch/login_launch.dart';
import '../../services/mic_volume.dart';
import '../../services/noise_filter.dart';

part 'app_cubit.g.dart';
part 'app_state.dart';

/// Over the cubit-hub budget and one job: this device's preferences, each
/// setter a few lines, and there are many.
///
/// This device's layout and preferences: which pane is open, which channel is
/// selected, audio and share settings, per-person volumes. Persisted, and never
/// sent anywhere.
class AppCubit extends HydratedCubit<AppState> {
  AppCubit() : super(const AppState()) {
    // The filter lives in the native audio pipeline, which starts with none.
    NoiseFilter.useSmallDpdfnet(state.dpdfnetSmall);
    MicVolume.apply(state.inputVolume);
    _noiseFilterChanges = NoiseFilter.changes.listen((_) => _noteNoiseFilter());
    unawaited(NoiseFilter.use(state.noiseSuppression));
    _noteNoiseFilter();
  }

  /// [NoiseFilter.changes], for [AppState.noiseFilterWork] and
  /// [AppState.noiseInEffect].
  late final StreamSubscription<void> _noiseFilterChanges;

  /// Whether the noise in effect has been written to the log yet.
  bool _noiseInEffectLogged = false;

  @override
  Future<void> close() async {
    await _noiseFilterChanges.cancel();
    return super.close();
  }

  /// A fixed name, not the class's: see [HydratedKeys].
  @override
  String get storagePrefix => HydratedKeys.app;

  // ── Persisted: sidebar ───────────────────────────────────

  void toggleSidebar() {
    emit(state.copyWith(sidebarOpen: !state.sidebarOpen));
  }

  /// The half of the selected server last on screen — its channels or its
  /// DMs. Home is a detour from a server, not a way out of it, so coming back
  /// finds the server as it was left; going straight to its channels lost a
  /// DM the person was in the middle of.
  HomeSurface _serverSurface = HomeSurface.server;

  /// Switch the centre pane. Mutually exclusive by construction — there is
  /// no state where two surfaces are open.
  void setSurface(HomeSurface surface) {
    if (surface != HomeSurface.centralDms) _serverSurface = surface;
    emit(state.copyWith(surface: surface));
  }

  /// Back to the selected server from wherever the centre pane is, on the
  /// half of it that was open last.
  void backToServer() => setSurface(_serverSurface);

  // ── Persisted: title bar ─────────────────────────────────

  void setTitleBarVisible(bool visible) {
    emit(state.copyWith(titleBarVisible: visible));
  }

  // ── Persisted: media ─────────────────────────────────────

  void setAudioEnabled(bool enabled) {
    emit(state.copyWith(audioEnabled: enabled));
  }

  void setVideoEnabled(bool enabled) {
    emit(state.copyWith(videoEnabled: enabled));
  }

  /// Push-to-talk's key is its own while it is on: a call shortcut on it
  /// gives it up ([CallShortcuts.withoutKey]).
  void setPushToTalkEnabled(bool enabled) {
    final keyId = state.pushToTalkKeyId;
    emit(
      state.copyWith(
        pushToTalkEnabled: enabled,
        callShortcuts: enabled && keyId != null
            ? state.callShortcuts.withoutKey(keyId)
            : null,
      ),
    );
  }

  // ── Clipping ───────────────────────────────────────────────

  /// The lengths a clip can be, in seconds.
  static const List<int> clipLengths = [30, 60, 120];

  void setClippingEnabled(bool enabled) {
    emit(state.copyWith(clippingEnabled: enabled));
  }

  /// One of [clipLengths]; anything else is taken as the nearest of them.
  void setClipSeconds(int seconds) {
    final nearest = clipLengths.reduce(
      (a, b) => (a - seconds).abs() <= (b - seconds).abs() ? a : b,
    );
    emit(state.copyWith(clipSeconds: nearest));
  }

  void setClipIncludeMic(bool include) {
    emit(state.copyWith(clipIncludeMic: include));
  }

  /// See [setPushToTalkEnabled]: the newest pick wins, as between call
  /// shortcuts.
  ///
  /// A key the person said no to in the desktop's dialog is asked about
  /// again once they pick it again, as Settings says it will be.
  void setPushToTalkKeybind({required int keyId, required String label}) {
    emit(
      state.copyWith(
        pushToTalkKeyId: keyId,
        pushToTalkKeyLabel: label,
        desktopShortcutsRefused: _withoutPushToTalkRefusal(),
        callShortcuts: state.pushToTalkEnabled
            ? state.callShortcuts.withoutKey(keyId)
            : null,
      ),
    );
  }

  void clearPushToTalkKeybind() {
    emit(
      state.copyWith(
        clearPushToTalkKeybind: true,
        desktopShortcutsRefused: _withoutPushToTalkRefusal(),
      ),
    );
  }

  List<String> _withoutPushToTalkRefusal() => [
    for (final key in state.desktopShortcutsRefused)
      if (!key.startsWith('${GlobalShortcutsPortal.pushToTalkId}=')) key,
  ];

  /// Binds [action] to [keys], or unbinds it with null.
  void setCallShortcut(CallShortcut action, KeyShortcut? keys) {
    emit(
      state.copyWith(callShortcuts: state.callShortcuts.withKeys(action, keys)),
    );
  }

  /// What the desktop says the push-to-talk key is, or null once no desktop
  /// shortcut is bound.
  void setDesktopPushToTalkPending(bool pending) {
    if (pending == state.desktopPushToTalkPending) return;
    emit(state.copyWith(desktopPushToTalkPending: pending));
  }

  /// All the call shortcuts at once: the keys the desktop reports, taken in
  /// one change so nothing sees them half applied.
  void setCallShortcuts(CallShortcuts shortcuts) {
    if (shortcuts == state.callShortcuts) return;
    emit(state.copyWith(callShortcuts: shortcuts));
  }

  /// What the desktop granted and what the person refused, kept between runs
  /// — see [AppState.desktopShortcutsGranted].
  void setDesktopShortcutAnswers({
    List<String>? granted,
    List<String>? refused,
  }) {
    final next = state.copyWith(
      desktopShortcutsGranted: granted,
      desktopShortcutsRefused: refused,
    );
    if (next == state) return;
    emit(next);
  }

  void setDesktopCallShortcuts(Map<CallShortcut, String> keys) {
    if (mapEquals(keys, state.desktopCallShortcuts)) return;
    emit(state.copyWith(desktopCallShortcuts: Map.unmodifiable(keys)));
  }

  void setKeyHookAllowed(bool allowed) {
    if (allowed == state.keyHookAllowed) return;
    emit(state.copyWith(keyHookAllowed: allowed));
  }

  void setDesktopPushToTalkKey(String? key) {
    emit(
      key == null
          ? state.copyWith(clearDesktopPushToTalkKey: true)
          : state.copyWith(desktopPushToTalkKey: key),
    );
  }

  void setScreenShareSettings(ScreenShareSettings settings) {
    emit(state.copyWith(screenShareSettings: settings));
  }

  void setSensitiveContentMode(SensitiveContentMode mode) =>
      emit(state.copyWith(sensitiveContentMode: mode));

  void setLinkPreviewsEnabled(bool value) =>
      emit(state.copyWith(linkPreviewsEnabled: value));

  void setSearchLevel(SearchLevel level) =>
      emit(state.copyWith(searchLevel: level));

  /// What search's background download waits out (`BackfillHolds`).
  void setSearchPauses({bool? calls, bool? games, bool? mobileData}) => emit(
    state.copyWith(
      searchPausesInCalls: calls,
      searchPausesInGames: games,
      searchPausesOnMobileData: mobileData,
    ),
  );

  void setShowOfflineChip(bool value) =>
      emit(state.copyWith(showOfflineChip: value));

  void setGpuScreenCapture(bool value) =>
      emit(state.copyWith(gpuScreenCapture: value));

  void setBetaUpdates(bool value) => emit(state.copyWith(betaUpdates: value));

  void setAddToAppMenu(bool value) => emit(state.copyWith(addToAppMenu: value));

  // ── Persisted: starting at sign-in ───────────────────────

  bool get launchesAtLogin => state.launchAtLogin ?? LoginLaunch.onByDefault;

  void setLaunchAtLogin(bool value) {
    emit(state.copyWith(launchAtLogin: value));
    unawaited(applyLoginLaunch());
  }

  void setStartMinimized(bool value) {
    emit(state.copyWith(startMinimized: value));
    unawaited(applyLoginLaunch());
  }

  /// Puts the computer's sign-in entry in line with these settings. Also run
  /// at every start ([atStart]), so the entry follows the program if it
  /// moves; on the Mac one the person took out in System Settings turns the
  /// setting off instead of coming back.
  Future<void> applyLoginLaunch({bool atStart = false}) async {
    final on = await LoginLaunch.apply(
      enabled: launchesAtLogin,
      minimized: state.startMinimized,
      atStart: atStart,
    );
    if (on == false && launchesAtLogin && !isClosed) {
      emit(state.copyWith(launchAtLogin: false));
    }
  }

  // ── Persisted: switching voice channels ──────────────────

  void setAskBeforeVoiceSwitch(bool value) =>
      emit(state.copyWith(askBeforeVoiceSwitch: value));

  // ── Persisted: activity status ───────────────────────────

  void setShowPlaying(bool value) => emit(state.copyWith(showPlaying: value));

  void setPlayingReach(PlayingReach reach) =>
      emit(state.copyWith(playingReach: reach));

  /// Picks [serverId] for the mode chosen, or takes it off — see
  /// [AppState.playingReach].
  void pickPlayingServer(String serverId, {required bool picked}) {
    List<String> next(List<String> ids) => [
      ...ids.where((id) => id != serverId),
      if (picked) serverId,
    ];
    switch (state.playingReach) {
      case PlayingReach.all:
        return;
      case PlayingReach.except:
        emit(state.copyWith(playingHiddenOn: next(state.playingHiddenOn)));
      case PlayingReach.only:
        emit(state.copyWith(playingOnlyOn: next(state.playingOnlyOn)));
    }
  }

  /// [serverIds] left the server list: taken off both lists, so a server
  /// joined again, or another answering with the same id, is not reached
  /// without being picked again.
  void forgetPlayingServers(Set<String> serverIds) {
    bool kept(String id) => !serverIds.contains(id);
    final hidden = state.playingHiddenOn.where(kept).toList();
    final only = state.playingOnlyOn.where(kept).toList();
    if (hidden.length == state.playingHiddenOn.length &&
        only.length == state.playingOnlyOn.length) {
      return;
    }
    emit(state.copyWith(playingHiddenOn: hidden, playingOnlyOn: only));
  }

  /// Whether [serverId] is shown what you play, each time that changes from
  /// what it is now: what its presence entry follows. Every other change to
  /// the settings (a call's roster moves at speech rate) stops here.
  Stream<bool> showsPlayingOnChanges(String serverId) {
    var last = state.showsPlayingOn(serverId);
    return stream.map((s) => s.showsPlayingOn(serverId)).where((shows) {
      if (shows == last) return false;
      last = shows;
      return true;
    });
  }

  // ── Persisted: Windows ducking ───────────────────────────

  void setShowDuckingHint(bool value) =>
      emit(state.copyWith(showDuckingHint: value));

  // ── Audio processing (mic capture) ───────────────────────
  // The LiveKitCubit watches AppState and re-publishes the mic track when any
  // of these change, so a toggle takes effect mid-call.

  void setNoiseSuppression(NoiseSuppression value) {
    emit(state.copyWith(noiseSuppression: value));
    unawaited(NoiseFilter.use(value));
    _noteNoiseFilter();
  }

  /// What the noise filter is busy with and what the microphone gets
  /// meanwhile, as it says now: settings show the one, and a call and the
  /// mic test follow the other.
  void _noteNoiseFilter() {
    if (isClosed) return;
    final inEffect = NoiseFilter.inEffect(state.noiseSuppression);
    // The first too: the state starts at Standard, so a stand-in Standard
    // was never written down, and a log showed only the load's brief Off.
    if (!_noiseInEffectLogged || inEffect != state.noiseInEffect) {
      _noiseInEffectLogged = true;
      HelperMethods.printDebug(
        'Noise suppression in effect: ${inEffect.label}',
      );
    }
    emit(
      state.copyWith(
        noiseFilterWork: NoiseFilter.work,
        noiseInEffect: inEffect,
      ),
    );
  }

  void setDpdfnetSmall(bool value) {
    NoiseFilter.useSmallDpdfnet(value);
    emit(state.copyWith(dpdfnetSmall: value));
  }

  void setEchoCancellation(bool value) {
    emit(state.copyWith(echoCancellation: value));
  }

  void setAutoGainControl(bool value) {
    emit(state.copyWith(autoGainControl: value));
  }

  /// How many emoji the picker's "frequently used" row remembers. One row of
  /// eight, which is what the design shows.
  static const int maxRecentEmojis = 8;

  /// Moves [emoji] to the front of the recents, dropping the oldest past the
  /// cap. Re-picking something already there promotes it rather than adding a
  /// duplicate.
  void noteEmojiUsed(String emoji) {
    final next = [emoji, ...state.recentEmojis.where((e) => e != emoji)];
    emit(
      state.copyWith(
        recentEmojis: next.take(maxRecentEmojis).toList(growable: false),
      ),
    );
  }

  /// The programs heard playing, newest first
  /// (`ScreenShareSources.noteHeard`).
  void setAudioAppsHeard(List<AudioAppHeard> apps) =>
      emit(state.copyWith(audioAppsHeard: apps));

  void setShowStreamStats(bool value) =>
      emit(state.copyWith(showStreamStats: value));

  void setStatsOverlayPinned(bool pinned) {
    emit(state.copyWith(statsOverlayPinned: pinned));
  }

  void setStreamPipCorner(StreamPipCorner corner) =>
      emit(state.copyWith(streamPipCorner: corner));

  void setStreamPipHidden(bool hidden) =>
      emit(state.copyWith(streamPipHidden: hidden));

  void setStreamPipScale(double scale) =>
      emit(state.copyWith(streamPipScale: scale));

  void setCallPipCorner(StreamPipCorner corner) =>
      emit(state.copyWith(callPipCorner: corner));

  void setCallPipWidth(double width) =>
      emit(state.copyWith(callPipWidth: width));

  /// How many call stages are mounted. Counted rather than set, so one going
  /// as another comes (a DM call moving between panes) cannot leave it off.
  int _callStages = 0;

  /// A call's stage came on screen, or went.
  void noteCallStage({required bool shown}) {
    if (isClosed) return;
    _callStages = (_callStages + (shown ? 1 : -1)).clamp(0, 1 << 20);
    final now = _callStages > 0;
    if (now != state.callStageShown) {
      emit(state.copyWith(callStageShown: now));
    }
  }

  /// Stores the dragged sidebar width. Deliberately unclamped here: the bounds
  /// depend on the window, and [SidebarSizing.clamp] applies them on the way
  /// out. Storing a clamped value would make a width chosen on a small window
  /// permanent once the window grew again.
  void setSidebarWidth(double width) {
    if (!width.isFinite || width == state.sidebarWidth) return;
    emit(state.copyWith(sidebarWidth: width));
  }

  /// The member list's width, unclamped for the same reason as
  /// [setSidebarWidth]; `MembersSidebarSizing.clamp` applies the bounds on
  /// the way out.
  void setMembersSidebarWidth(double width) {
    if (!width.isFinite || width == state.membersSidebarWidth) return;
    emit(state.copyWith(membersSidebarWidth: width));
  }

  /// Flips what the user sees. While focus has the list out of the way,
  /// that is always "show it", and the choice is kept after focus ends.
  void toggleMembersSidebar() {
    emit(
      state.copyWith(
        membersSidebarOpen: !state.membersSidebarShown,
        membersHiddenForFocus: false,
      ),
    );
  }

  /// A call tile entered or left focus. Hides the member list for the
  /// duration without touching the saved choice.
  void setStageFocused(bool focused) {
    if (focused == state.membersHiddenForFocus) return;
    emit(state.copyWith(membersHiddenForFocus: focused));
  }

  /// [identity]'s stream was opened full size on the call's stage.
  void lookedAtStream(String identity) {
    if (identity == state.streamLookedAt) return;
    emit(state.copyWith(streamLookedAt: identity));
  }

  /// Where the user left the line between a DM call and its messages.
  void setDmCallStageShare(double share) {
    if (!share.isFinite || share == state.dmCallStageShare) return;
    emit(state.copyWith(dmCallStageShare: share));
  }

  /// Give a DM call the whole conversation pane, or put the split back.
  /// [chatOpen] says whether its messages come along beside it — yes when
  /// somebody asked for more room, no when a stream asked for it.
  void setDmCallExpanded(bool expanded, {bool chatOpen = true}) {
    if (expanded == state.dmCallExpanded &&
        (!expanded || chatOpen == state.dmCallChatOpen)) {
      return;
    }
    emit(state.copyWith(dmCallExpanded: expanded, dmCallChatOpen: chatOpen));
  }

  void toggleDmCallChat() =>
      emit(state.copyWith(dmCallChatOpen: !state.dmCallChatOpen));

  /// A focused call's controls faded out, or came back.
  void setStageChromeHidden(bool hidden) {
    if (hidden == state.stageChromeHidden) return;
    emit(state.copyWith(stageChromeHidden: hidden));
  }

  void setOutputDeviceId(String? deviceId) {
    emit(
      state.copyWith(
        outputDeviceId: deviceId,
        clearOutputDeviceId: deviceId == null,
      ),
    );
  }

  /// Gives [kind] a device of its own ([SoundOutputs.choiceFor]), or with
  /// null puts it back on the main output.
  void setSoundOutput(SoundKind kind, String? choice) => emit(
    state.copyWith(soundOutputs: state.soundOutputs.withChoice(kind, choice)),
  );

  /// See [AppState.outputVolume]. The LiveKitCubit puts it on every track.
  void setOutputVolume(double volume) =>
      emit(state.copyWith(outputVolume: volume.clamp(0.0, CallVolume.max)));

  /// See [AppState.inputVolume]. Applied at once, mid-call and mid-test.
  void setInputVolume(double volume) {
    final clamped = volume.clamp(0.0, MicVolume.max);
    MicVolume.apply(clamped);
    emit(state.copyWith(inputVolume: clamped));
  }

  void setInputDeviceId(String? deviceId) {
    emit(
      state.copyWith(
        inputDeviceId: deviceId,
        clearInputDeviceId: deviceId == null,
      ),
    );
  }

  // ── Persisted: per-participant volume/mute ───────────────
  // Keyed by user id (not the raw LiveKit identity, which carries a per-device
  // segment) so a user's local mute/volume follows them across devices and
  // sessions.

  void setParticipantSetting(String userId, {bool? muted, double? volume}) {
    final existing = state.settingFor(userId);
    final updated = Map<String, ParticipantSetting>.from(
      state.participantSettings,
    )..[userId] = existing.copyWith(muted: muted, volume: volume);
    emit(state.copyWith(participantSettings: updated));
  }

  // ── Persisted: people your voice is hidden from ─────────

  /// Hides your voice from [userId] in every call, or lets them hear you
  /// again — see [AppState.voiceHiddenFrom].
  void setVoiceHiddenFrom(String userId, bool hidden) {
    final rest = state.voiceHiddenFrom.where((id) => id != userId);
    emit(state.copyWith(voiceHiddenFrom: [...rest, if (hidden) userId]));
  }

  // ── Persisted: the soundboard, as this device hears it ───
  // Neither of these asks a server anything. Everybody in a call plays a
  // clip out of their own speakers, so how loud it is here is settled here.

  void setSoundboardMuted(bool muted) =>
      emit(state.copyWith(soundboardMuted: muted));

  /// One person's soundboard, off or back on — their **voice untouched**.
  ///
  /// Three settings per person share [participantSettings] under three keys,
  /// and this is the one that is easy to write by mistake: somebody whose
  /// airhorn is too loud has not said anything wrong, and muting them for
  /// it would be the wrong answer to the only complaint anybody has. Named
  /// rather than left to callers spelling the key themselves, which is how
  /// two of them came to write the voice one instead.
  void setSoundboardMutedFor(String userId, bool muted) =>
      setParticipantSetting(
        ParticipantIdentity.soundboardSettingsKey(userId),
        muted: muted,
      );

  /// How loud one person's soundboard is here — see [setSoundboardMutedFor].
  /// Turning it up or down unmutes it, as a person's own volume does.
  void setSoundboardVolumeFor(String userId, double volume) =>
      setParticipantSetting(
        ParticipantIdentity.soundboardSettingsKey(userId),
        muted: false,
        volume: volume.clamp(0.0, 1.0),
      );

  void setSoundboardVolume(double volume) =>
      emit(state.copyWith(soundboardVolume: volume.clamp(0.0, 1.0)));

  // ── Persisted: CS2 dead players ───────────────────────────

  /// What to do about CS2 deaths in a call (#27).
  void setDeadPlayers(DeadPlayerSettings settings) =>
      emit(state.copyWith(deadPlayers: settings));

  /// What to do with [userId] alone while they are dead; null goes back to
  /// the choice for everyone.
  void setDeadHearingFor(String userId, PersonDeadHearing? choice) => emit(
    state.copyWith(deadPlayers: state.deadPlayers.forPerson(userId, choice)),
  );

  // ── Persisted: chat videos ────────────────────────────────

  /// Turning it up unmutes, as in every player.
  void setChatVideoVolume(double volume) => emit(
    state.copyWith(
      chatVideoVolume: volume.clamp(0.0, 1.0),
      chatVideoMuted: false,
    ),
  );

  void setChatVideoMuted(bool muted) =>
      emit(state.copyWith(chatVideoMuted: muted));

  // ── Persisted: Rift's own sounds ─────────────────────────

  void setSoundMuted(AppSound sound, bool muted) =>
      _setSound(sound, muted: muted);

  void setSoundVolume(AppSound sound, double volume) =>
      _setSound(sound, volume: volume.clamp(0.0, 1.0));

  void _setSound(AppSound sound, {bool? muted, double? volume}) {
    final updated = Map<String, ParticipantSetting>.from(state.appSounds)
      ..[sound.name] = sound
          .settingIn(state.appSounds)
          .copyWith(muted: muted, volume: volume);
    emit(state.copyWith(appSounds: updated));
  }

  // ── Persisted: people whose keys you have checked ────────

  /// Remember that [code] is what you saw when you checked [person] — see
  /// [AppState.verifiedCodes].
  ///
  /// Comparing the codes is also looking at the change, if there was one.
  void setVerified(String person, String code) => emit(
    state.copyWith(
      verifiedCodes: {...state.verifiedCodes, person: code},
      seenKeys: _acknowledged(person),
    ),
  );

  /// Take that back, whether because it was a mistake or because their key
  /// changed and the old answer is worse than none.
  void clearVerified(String person) => emit(
    state.copyWith(
      verifiedCodes: {...state.verifiedCodes}..remove(person),
      seenKeys: _acknowledged(person),
    ),
  );

  /// Record [key] as [person]'s current chat key — see [SeenKey]. Called by
  /// whatever surface is about to seal to it or show it; the same key again
  /// emits nothing.
  void noteChatKey(String person, String key) {
    final before = state.seenKeys[person];
    final after = SeenKey.noting(before, key, DateTime.now());
    if (identical(before, after)) return;
    emit(state.copyWith(seenKeys: {...state.seenKeys, person: after}));
  }

  /// The person has looked at their changed key — the header stops saying so.
  /// The lines in the conversation stay: they are history.
  void acknowledgeKeyChange(String person) {
    if (!(state.seenKeys[person]?.unacknowledgedChange ?? false)) return;
    emit(state.copyWith(seenKeys: _acknowledged(person)));
  }

  Map<String, SeenKey>? _acknowledged(String person) {
    final seen = state.seenKeys[person];
    if (seen == null || !seen.unacknowledgedChange) return null;
    return {...state.seenKeys, person: seen.acknowledge()};
  }

  // ── Persisted: the call to rejoin after a restart ───────

  /// Saved just before Rift quits to restart itself: for an update, or after
  /// a GPU reset.
  void rememberCallToResume(CallToResume call) {
    emit(state.copyWith(callToResume: call));
  }

  /// The call to rejoin at this start, if Rift restarted out of one moments
  /// ago. Cleared whatever the answer, so it is rejoined once at most.
  CallToResume? takeCallToResume(DateTime now) {
    final call = state.callToResume;
    if (call == null) return null;
    emit(state.copyWith(clearCallToResume: true));
    return call.isFreshAt(now) ? call : null;
  }

  // ── Transient: sidebar hover ─────────────────────────────

  void setIsHovered(bool isHovered) {
    emit(state.copyWith(isHovered: isHovered));
  }

  // ── Transient: channel selection ─────────────────────────

  void setSelectedChannelId(String? channelId) {
    emit(
      state.copyWith(
        selectedChannelId: channelId,
        clearSelectedChannelId: channelId == null,
        participants: const [],
      ),
    );
  }

  // ── Transient: live participants ─────────────────────────

  void setParticipants(List<ParticipantInfo> participants) {
    emit(state.copyWith(participants: participants));
  }

  // ── Persisted: window bounds ─────────────────────────────

  void saveWindowSize(Size size) {
    emit(state.copyWith(windowWidth: size.width, windowHeight: size.height));
  }

  void saveWindowPosition(Offset position) {
    emit(state.copyWith(windowX: position.dx, windowY: position.dy));
  }

  // ── Hydration ────────────────────────────────────────────

  @override
  AppState? fromJson(Map<String, dynamic> json) => AppState.fromJson(json);

  @override
  Map<String, dynamic>? toJson(AppState state) => state.toJson();
}
