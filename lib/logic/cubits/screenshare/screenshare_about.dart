part of 'screenshare_cubit.dart';

/// Telling the call what the share shows (#24): an app, a game or the whole
/// screen, and whether it has sound, sealed under the channel's key so the
/// channel's members can read it and the server and LiveKit cannot
/// (CALLS.md, *What a share says it shows*).
///
/// Described when the share starts and when it switches, and sealed again
/// whenever the call's key moves. A desktop share carries it on its own
/// connection (`set_screenshare_about`); a phone's or a browser's on the
/// voice connection that carries its share.
mixin _ScreenshareAboutMixin on Cubit<ScreenshareState> {
  LiveKitCubit? get _livekitCubit;

  static final _crypto = CryptoRepository();

  /// What the running share shows, as last described.
  ShareAbout? _about;

  /// The sealed text the share's connection carries now; null for none.
  String? _aboutSent;

  /// Bumped by every describe and every forget, so one that finishes after
  /// a newer one, or after the share stopped, says nothing.
  int _aboutEpoch = 0;

  /// Works out what the share now running shows, then tells the call.
  /// [window] is the desktop's word on a picked window (GNOME and KDE under
  /// Wayland); without one, the picked source in [settings] says (Windows
  /// and X11).
  Future<void> _describeShare(
    ScreenShareSettings settings, {
    SharedWindow? window,
    required bool sound,
  }) async {
    final epoch = ++_aboutEpoch;
    ShareAbout about;
    try {
      about = kIsWeb
          ? _browserShare()
          : await _ShareDescriber.describe(
              settings,
              window: window,
              sound: sound,
            );
    } catch (e) {
      HelperMethods.printDebug('ShareAbout: describing – $e');
      about = ShareAbout(
        kind: settings.captureFullScreen
            ? ShareAboutKind.screen
            : ShareAboutKind.window,
        sound: sound,
      );
    }
    if (epoch != _aboutEpoch || !state.isSharing) return;
    _about = about;
    await _tellAbout(epoch);
  }

  /// A browser's share as it went out: what the browser's own picker chose,
  /// and whether a tab's or the system's sound came with it. Neither is the
  /// dialog's to say: the picker can pick otherwise, and untick the sound.
  ShareAbout _browserShare() {
    final local = _livekitCubit?.state.room?.localParticipant;
    final screen = local?.videoTrackPublications
        .where((t) => t.source == TrackSource.screenShareVideo)
        .firstOrNull
        ?.track
        ?.mediaStreamTrack;
    final sound =
        local?.audioTrackPublications.any(
          (t) => t.source == TrackSource.screenShareAudio,
        ) ??
        false;
    return ShareAboutDescribe.ofBrowser(
      screen == null ? null : displaySurfaceOf(screen),
      sound: sound,
    );
  }

  /// "Show what I share" flipped in Settings while sharing: the running share
  /// says what it shows, or stops saying it, now rather than at the next.
  Future<void> setShowWhatIShare(bool show) async {
    final settings = state.settings;
    if (settings == null || settings.showWhatIShare == show) return;
    emit(state.copyWith(settings: settings.copyWith(showWhatIShare: show)));
    if (state.isSharing && _about != null) await _tellAbout(_aboutEpoch);
  }

  /// The call's key moved: what the share shows is sealed again under the
  /// new version. Called by `LiveKitCubit` after a rotation.
  Future<void> retellAbout() async {
    if (!state.isSharing || _about == null) return;
    await _tellAbout(_aboutEpoch);
  }

  Future<void> _tellAbout(int epoch) async {
    final livekit = _livekitCubit;
    final local = livekit?.localIdentity;
    final sdk = ScreenshareCubit._sdkCapturesScreen;
    final sealed = await ShareAboutSend.sealFor(
      _crypto,
      show: state.settings?.showWhatIShare ?? true,
      about: _about,
      shareIdentity: local == null
          ? null
          : sdk
          ? local
          : '$local${ParticipantIdentity.screenshareSuffix}',
      key: livekit?.callShareAboutKey,
    );
    if (epoch != _aboutEpoch || !state.isSharing) return;
    if (sealed == _aboutSent) return;
    try {
      await _sendAbout(sealed ?? '');
      _aboutSent = sealed;
    } catch (e) {
      HelperMethods.printDebug('ShareAbout: telling the call – $e');
    }
  }

  Future<void> _sendAbout(String sealed) async {
    if (ScreenshareCubit._sdkCapturesScreen) {
      await _livekitCubit?.state.room?.localParticipant?.setAttributes({
        VoiceAttributes.aboutKey: sealed,
      });
    } else {
      await setScreenshareAbout(about: sealed);
    }
  }

  /// The running share's sound was turned on or off.
  void _aboutSoundIs(bool sound) {
    final about = _about;
    if (about == null || about.sound == sound || !state.isSharing) return;
    _about = ShareAbout(
      kind: about.kind,
      name: about.name,
      icon: about.icon,
      sound: sound,
    );
    unawaited(_tellAbout(_aboutEpoch));
  }

  /// The share has stopped. A desktop share's connection takes its `about`
  /// with it; a phone's or a browser's rides the voice connection, which
  /// stays, so it is cleared there.
  void _forgetAbout() {
    _aboutEpoch++;
    final had = _aboutSent != null;
    _about = null;
    _aboutSent = null;
    if (had && ScreenshareCubit._sdkCapturesScreen) {
      unawaited(
        _sendAbout('').catchError(
          (Object e) => HelperMethods.printDebug('ShareAbout: clearing – $e'),
        ),
      );
    }
  }
}

/// Finds out what a share on this computer shows: the game or app behind a
/// window, with its icon.
class _ShareDescriber {
  const _ShareDescriber._();

  static Future<ShareAbout> describe(
    ScreenShareSettings settings, {
    SharedWindow? window,
    required bool sound,
  }) async {
    // A phone shares its whole screen, and no sound.
    if (HostPlatform.isMobile) {
      return ShareAbout(kind: ShareAboutKind.screen, sound: sound);
    }
    if (settings.captureFullScreen) {
      return ShareAbout(kind: ShareAboutKind.screen, sound: sound);
    }
    final (:appId, :pid, :title) = ShareAboutDescribe.pickedWindow(
      settings: settings,
      window: window,
      picksInApp: HostPlatform.picksShareSourceInApp,
    );

    final games = await RunningGames.scan();
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      windowPid: pid,
      localTitle: title,
      app: await _appOf(pid: pid, appId: appId),
      games: [
        for (final game in games)
          (key: game.key, name: game.name, pids: game.pids),
      ],
      sound: sound,
    );
    if (about.kind != ShareAboutKind.game) return about;
    final game = games.where((game) => game.name == about.name).firstOrNull;
    final icon = game == null ? null : await RunningGames.icon(game.key);
    return ShareAbout(
      kind: about.kind,
      name: about.name,
      icon: icon == null ? null : await ShareIcon.fit(icon),
      sound: about.sound,
    );
  }

  static Future<AppIdentity?> _appOf({int? pid, required String appId}) async {
    AppIdentity? found;
    if (Platform.isWindows && pid != null) {
      final app = await windowApp(pid: pid);
      if (app != null) found = (name: app.name, icon: app.iconPng);
    } else if (Platform.isLinux && appId.isNotEmpty) {
      found = await LinuxAppIdentity.find(appId);
    }
    if (found == null) return null;
    final icon = found.icon;
    return (
      name: found.name,
      icon: icon == null ? null : await ShareIcon.fit(icon),
    );
  }
}
