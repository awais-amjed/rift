import 'dart:async';
import 'dart:io' show Platform;

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:livekit_client/livekit_client.dart' show Room, TrackSource;
import 'package:rift_crypto/rift_crypto.dart' show CryptoRepository;

import '../../../data/classes/notice.dart';
import '../../../data/classes/screen_share_settings.dart';
import '../../../data/classes/server_limits.dart';
import '../../../data/classes/share_about.dart';
import '../../../data/classes/share_ladder.dart';
import '../../../data/classes/shared_window.dart';
import '../../../data/participant_identity.dart';
import '../../../src/rust/api/screenshare.dart';
import '../../../src/rust/api/screenshare/types.dart';
import '../../helper_methods.dart';
import '../../services/call_foreground_service.dart';
import '../../services/gpu_codecs.dart';
import '../../services/host_platform.dart';
import '../../services/linux_app_identity.dart';
import '../../services/phone_encoder_watch.dart';
import '../../services/phone_encoders.dart';
import '../../services/phone_share_publish.dart';
import '../../services/running_games.dart';
import '../../services/share_about_describe.dart';
import '../../services/share_about_send.dart';
import '../../services/share_icon.dart';
import '../../services/share_rung_follow.dart';
import '../../services/share_surface.dart';
import '../../services/voice_attributes.dart';
import '../../services/web_share_publish.dart';
import '../livekit/livekit_cubit.dart';
import 'share_attempt.dart';
import 'stream_change_notice.dart';

part 'screenshare_about.dart';
part 'screenshare_follow.dart';
part 'screenshare_ladder.dart';
part 'screenshare_state.dart';
part 'screenshare_switch.dart';

/// Cubit managing screen sharing.
///
/// Over the hub budget and one job: starting, changing and stopping a share,
/// on both implementations. Keeping it with its call is its own part.
///
/// Two implementations behind one state. On a desktop the capture, encoding
/// and publishing all happen in Rust, against libwebrtc's desktop capturer.
/// On web and on a phone the SDK does it: the browser has its own picker, and
/// Android has MediaProjection, which libwebrtc does not expose a desktop
/// capturer for at all — [_sdkCapturesScreen] is which of the two applies.
class ScreenshareCubit extends Cubit<ScreenshareState>
    with
        _ScreenshareFollowMixin,
        _ScreenshareLadderMixin,
        _ScreenshareSwitchMixin,
        _ScreenshareAboutMixin {
  /// Whether the LiveKit SDK captures the screen here, rather than Rust.
  static bool get _sdkCapturesScreen => kIsWeb || HostPlatform.isMobile;

  @override
  final LiveKitCubit? _livekitCubit;

  StreamSubscription<ScreenshareEvent>? _eventSub;

  /// The last press of Share.
  ShareAttempt? _attempt;

  /// Looks out for a phone's share that viewers cannot see.
  PhoneEncoderWatch? _encoderWatch;

  /// Whether anybody can see Rift, as `AppSeenListener` says ([setAppSeen]).
  bool _appSeen = true;

  /// The exclusive-full-screen notice, held while Rift cannot be seen. It is
  /// found only while the game covers the screen, so shown at once it came
  /// and went behind the game.
  Notice? _heldNotice;

  ScreenshareCubit({LiveKitCubit? livekitCubit})
    : _livekitCubit = livekitCubit,
      super(const ScreenshareState()) {
    // Desktop screen sharing runs in Rust; listen for its lifecycle events
    // (e.g. the shared window being closed) so we can stop and update the UI.
    // Nothing to listen to where the SDK is doing the capturing.
    if (!_sdkCapturesScreen) {
      _eventSub = screenshareEventStream().listen(_onRustScreenshareEvent);
    }
  }

  /// Record a failure *and* say it out loud.
  ///
  /// Every refusal here used to be emitted into [ScreenshareState.error] and
  /// nothing ever read it — no listener, no widget, not even `hasError`. So
  /// pressing Start sharing and having it fail showed nothing at all: the
  /// control went back to not-sharing and the reason, which is usually
  /// actionable ("this call's encryption key is not ready", "no frames
  /// arrived from the selected source in 10 seconds"), stayed in a field.
  /// The notice beside it is what says it: `NoticeListeners` shows it.
  void _fail(String message) {
    emit(
      state.copyWith(
        status: ScreenshareStatus.error,
        error: message,
        notice: Notice.error(message, duration: Notice.long),
      ),
    );
  }

  void _onRustScreenshareEvent(ScreenshareEvent event) {
    switch (event) {
      case ScreenshareEvent.sourceClosed:
        if (state.status == ScreenshareStatus.sharing) {
          // The captured window was closed — tear the session down and
          // reset UI.
          stopScreenShare();
        } else if (state.status == ScreenshareStatus.connecting) {
          _closedWhileStarting = true;
        }
      case ScreenshareEvent.encoderFellBack:
        _fellBackTo(
          VideoCodec.vp9,
          'Your graphics card could not encode H264 this time.',
        );
      case ScreenshareEvent.h265FellBack:
        _fellBackTo(VideoCodec.h264, 'H265 could not go out this time.');
      case ScreenshareEvent.exclusiveFullScreen:
        _heldNotice = Notice.info(
          'Viewers see a still picture',
          'The game is in exclusive full screen. Set it to borderless '
              'or windowed full screen, or share your screen instead.',
          duration: Notice.long,
        );
        _showHeldNotice();
    }
  }

  /// Told by `AppSeenListener` whenever it changes.
  void setAppSeen(bool seen) {
    _appSeen = seen;
    _showHeldNotice();
  }

  void _showHeldNotice() {
    final notice = _heldNotice;
    if (notice == null || !_appSeen) return;
    _heldNotice = null;
    // Nothing to say about a share that has ended meanwhile.
    if (state.isSharing) emit(state.copyWith(notice: notice));
  }

  /// A codec that failed partway through a share, or while it was starting,
  /// when it is not known to be running yet. Nothing above this goes out for
  /// the rest of the share, unless a codec is picked by hand.
  void _fellBackTo(VideoCodec codec, String why) {
    // The share is still up; only how it is encoded changed.
    if (state.isSharing) {
      emit(state.copyWith(codec: codec, topCodec: codec));
    } else {
      _fellBackWhileStarting = codec;
    }
    emit(
      state.copyWith(
        notice: Notice.info(
          'Sharing as ${ScreenShareSettings.nameOf(codec)}',
          why,
        ),
      ),
    );
  }

  /// See [_fellBackTo]. Read when the share comes up.
  VideoCodec? _fellBackWhileStarting;

  /// A window closed after its first picture, while Rust was still
  /// publishing it. The start still succeeds, and the share would have shown
  /// as running with nothing captured. Read when the share comes up.
  bool _closedWhileStarting = false;

  /// A press of Share. Null while a share is starting, running or stopping,
  /// when there is nothing a press could start. Otherwise the press takes over
  /// from any attempt still waiting ([ShareAttempt]).
  ShareAttempt? beginAttempt() {
    if (!state.canStart) return null;
    _attempt?.abandon();
    return _attempt = ShareAttempt();
  }

  /// Starts screen sharing with the given settings. [portalChoice] is a
  /// window already picked in the desktop's own picker
  /// (`ScreenShareConfig.portalChoice`). [gpuCapture] is the person's
  /// setting (`ScreenShareConfig.gpuCapture`).
  Future<void> startScreenShare({
    required ScreenShareSettings settings,
    required bool gpuCapture,
    String? portalChoice,
    SharedWindow? window,
  }) async {
    // Not a failure: marked as one, the running share lost its stop button
    // while Rust went on sending it.
    if (!state.canStart) return;

    _startingFor = _livekitCubit?.state.callKey;
    emit(state.copyWith(status: ScreenshareStatus.connecting));

    try {
      // Hand to the SDK wherever it can do the job itself. On web the browser
      // owns the picker; on a phone LiveKit drives MediaProjection, which is
      // the only way in — the Rust pipeline below captures a *desktop*, and
      // libwebrtc does not build its capturer for Android at all.
      if (_sdkCapturesScreen) return await _startSdkShare(settings);
      await _startRustShare(settings, portalChoice, gpuCapture, window);
    } catch (e) {
      HelperMethods.printDebug('✗ Screen share error: $e');
      if (e == _alreadySharing) return _keepRunningShare();
      if (e == pickerClosed || e == _startStopped) {
        return emit(state.copyWith(status: ScreenshareStatus.idle));
      }
      _fail('Failed to start screen share: $e');
    }
  }

  /// Rust's refusal of a second share (`session::start`).
  static const _alreadySharing = 'Already sharing screen';

  /// Rust's word that a stop came while the share was starting
  /// (`session::bring_up`): the call it was for was left
  /// ([_ScreenshareFollowMixin.followCall]). Nothing to say about it.
  static const _startStopped = 'The share was stopped';

  /// Rust's word that the desktop's picker was closed without a choice
  /// (`picker::PICKER_CLOSED`): the Wayland portal's, or Apple's picker on a
  /// Mac. The person chose nothing and knows it, so it is no failure and
  /// nothing is said, at a start or a switch.
  static const pickerClosed =
      "The desktop's picker was closed without a choice";

  /// Rust has a share the app had lost track of, a failed stop for one. It is
  /// still going out, so it is shown as running: Stop is the way to end it.
  void _keepRunningShare() {
    emit(
      state.copyWith(
        status: ScreenshareStatus.sharing,
        channelId: _livekitCubit?.state.callKey,
        notice: Notice.info(
          'You are already sharing',
          'Stop this stream to start another.',
        ),
      ),
    );
  }

  /// Where the SDK captures: a browser's picker, or MediaProjection on a
  /// phone.
  Future<void> _startSdkShare(ScreenShareSettings settings) async {
    if (_livekitCubit == null) {
      _fail('LiveKit cubit not available');
      return;
    }

    final channelId = _livekitCubit.state.callKey;
    if (channelId == null) {
      _fail('Not in a call');
      return;
    }

    // Android wants consent, and then a foreground service declaring
    // mediaProjection running *before* the capture starts. A refusal at
    // the consent sheet is the user saying no, which needs no error of
    // ours on top of it.
    if (HostPlatform.isMobile) {
      if (!await Helper.requestCapturePermission() ||
          !await CallForegroundService.screenShareStarting()) {
        emit(state.copyWith(status: ScreenshareStatus.idle));
        return;
      }
    }

    final limits = _livekitCubit.callServer?.limits ?? const ServerLimits();
    final started = await _livekitCubit.toggleScreenShare(
      share: kIsWeb
          ? WebShare.request(
              settings,
              codecs: await PhoneEncoders.codecs(),
              hardwareH264: await WebShare.hardwareH264(),
              limits: limits,
            )
          : HostPlatform.isAndroid
          ? PhoneShare.request(
              settings,
              codecs: await PhoneEncoders.codecs(),
              limits: limits,
            )
          : null,
    );
    // Cancelled in the browser's picker, or refused on the way out (logged
    // there): nothing is going out. Marked as sharing anyway, the button
    // stayed lit, and pressing it again opened the picker.
    if (!started) {
      if (HostPlatform.isMobile) {
        await CallForegroundService.screenShareStopped();
      }
      emit(state.copyWith(status: ScreenshareStatus.idle));
      return;
    }

    emit(
      state.copyWith(
        status: ScreenshareStatus.sharing,
        channelId: channelId,
        settings: settings,
      ),
    );
    if (HostPlatform.isAndroid) _watchPhoneEncoder(_livekitCubit);
    // A phone's share carries no sound; a browser's says for itself.
    unawaited(_describeShare(settings, sound: false));
    await _endIfCallGone(channelId);
  }

  void _watchPhoneEncoder(LiveKitCubit livekit) {
    bool inFront() =>
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _encoderWatch?.stop();
    _encoderWatch = PhoneEncoderWatch(
      leftItsCodec: livekit.phoneShareLeftItsCodec,
      stillSharing: () => state.isSharing,
      inFront: inFront,
      onFailed: () =>
          unawaited(CallForegroundService.shareNotSeen(alert: !inFront())),
      onSeen: () => emit(
        state.copyWith(
          notice: Notice.error(
            'People watching your stream see black, because your phone could '
            'not start its video encoder. Stop and share again.',
            duration: Notice.long,
          ),
        ),
      ),
    )..start();
  }

  /// On a desktop: Rust captures, encodes and publishes, over a second
  /// connection into the call's room.
  Future<void> _startRustShare(
    ScreenShareSettings settings,
    String? portalChoice,
    bool gpuCapture,
    SharedWindow? window,
  ) async {
    // The call's server, not the selected one: the person may be reading
    // another while the call runs.
    final server = _livekitCubit?.callServer;
    if (server == null) {
      _fail('Not in a call');
      return;
    }

    final user = server.user;
    if (user == null) {
      _fail('No user info available');
      return;
    }

    final livekit = _livekitCubit;
    final channelId = livekit?.state.callKey;
    if (livekit == null || channelId == null) {
      _fail('Not in a call');
      return;
    }
    _startedInRoom = livekit.state.room;

    // On desktop, delegate to the Rust LiveKit implementation, with a
    // screenshare-specific token from whichever mint the call came from —
    // a channel's, or a DM call's.
    final response = await livekit.shareToken(screenShare: true);

    if (!response.success) {
      _fail(response.error ?? 'Failed to get channel token');
      return;
    }

    // The token carries the identity, including the per-device segment
    // that keeps the base and screenshare connections paired.
    final livekitToken = response.data['token'] as String;

    // And where to take it. A share is a second connection into the call's
    // own room, so it has to land on the same LiveKit the call did — which
    // is the mint's answer, not the server row, once a channel can sit on a
    // node of its own.
    final livekitUrl =
        response.data['livekit_url'] as String? ?? server.livekitUrl;
    if (livekitUrl == null) {
      _fail('No LiveKit URL configured');
      return;
    }

    // And the operator's budget for a share, which rides along with the
    // token so a change takes effect on the next share rather than the
    // next sync. A share goes out at full rate to every
    // watcher with nothing downscaling in between, so this is the only
    // thing standing between one person's quality setting and the
    // server's uplink.
    //
    // Kept here rather than enforced at the server because there is
    // nowhere to enforce it: a LiveKit join token has no bitrate field,
    // and nothing server-side throttles a publisher afterwards. So this
    // clamp is the whole of it, deliberately — the case it exists for is
    // somebody left on the 10 Mbps default, not somebody patching the app.
    final allowed = ServerLimits.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
    final codec = settings.codecToSend(
      gpuOnlyH264: HostPlatform.encodesH264OnGpuOnly,
      gpu: await GpuCodecs.supported,
    );
    final bitrate = settings.bitrateToSend(
      codec: codec,
      limits: allowed,
      h264High: HostPlatform.encodesH264OnGpuOnly,
    );
    // The running share holds the rate it actually goes out at, so its menu
    // ticks that; the dialog's saved choice keeps a 120 the picture is too
    // big for, for when it is not.
    final fps = settings.fpsToSend;

    // The call's key, for the second connection this is about to open into
    // the same encrypted room.
    final encryption = _livekitCubit?.callEncryption;
    if (encryption == null) {
      _fail(
        'Cannot share yet — this call’s encryption key is not ready. '
        'Rejoining the channel usually clears it.',
      );
      return;
    }

    final config = ScreenShareConfig(
      livekitUrl: livekitUrl,
      livekitToken: livekitToken,
      resolution: settings.resolution,
      fps: fps,
      bitrate: bitrate,
      // A hidden toggle keeps whatever it was last set to, so the platform
      // decides here rather than in the settings.
      shareAudio: settings.shareAudio && HostPlatform.capturesSystemAudio,
      captureFullScreen: settings.captureFullScreen,
      selectedVideoSourceIndex: settings.listedSourceIndex(
        picksInApp: HostPlatform.picksShareSourceInApp,
      ),
      portalChoice: portalChoice,
      gpuCapture: gpuCapture,
      codec: codec,
      priority: settings.priority,
      cursor: settings.cursor,
      selectedAudioSource: settings.selectedAudioSource,
      selectedAudioSourcePid: settings.selectedVideoSourcePid,
      // The same key the call itself uses. Without it the Rust side refuses
      // to connect, which is the right way round: a screen share that fails
      // is a bug report, a screen share the server can watch is not.
      e2EeKey: encryption.key,
      e2EeKeyIndex: encryption.index,
    );

    // Left while the token and the key were fetched: nothing has gone out
    // yet, and nothing should.
    if (_callGone(channelId)) {
      emit(state.copyWith(status: ScreenshareStatus.idle));
      return;
    }
    _fellBackWhileStarting = null;
    _closedWhileStarting = false;
    final result = await startScreenshare(config: config);
    HelperMethods.printDebug('✓ Rust connection result: $result');

    final sent = _fellBackWhileStarting ?? codec;
    emit(
      state.copyWith(
        status: ScreenshareStatus.sharing,
        channelId: channelId,
        settings: settings.copyWith(fps: fps),
        codec: sent,
        topCodec: sent,
        limits: allowed,
      ),
    );
    if (_closedWhileStarting) return stopScreenShare();
    unawaited(
      _describeShare(settings, window: window, sound: config.shareAudio),
    );
    _followRung();
    await _endIfCallGone(channelId);
  }

  /// Whether a running share's quality can be changed without stopping it:
  /// on a desktop, where Rust captures. The SDK's capture has no such knob.
  static bool get changesQualityLive => !_sdkCapturesScreen;

  /// Changes the running share's frame rate, height, codec or sound in
  /// place, and returns the settings now in effect — null if nothing changed.
  ///
  /// Sound is reported as it came out, not as it was asked for: an
  /// application that stopped playing has nothing to capture, and a menu
  /// ticked for sound nobody hears is the wrong menu. So is the codec: an
  /// H264 the GPU would not open goes out as VP9, and the fall back says so
  /// itself. The sharer is told the change went through
  /// ([streamChangeNotice]): the viewers' picture blinking is the only other
  /// sign of it.
  Future<ScreenShareSettings?> changeQuality({
    int? fps,
    int? resolution,
    VideoCodec? codec,
    bool? shareAudio,
  }) async {
    final now = await _oneChangeAtATime(
      () => _changeQualityNow(
        fps: fps,
        resolution: resolution,
        codec: codec,
        shareAudio: shareAudio,
      ),
    );
    // Watchers who came or went while it changed.
    _followRung();
    if (now != null) _aboutSoundIs(now.shareAudio);
    return now;
  }

  Future<ScreenShareSettings?> _changeQualityNow({
    int? fps,
    int? resolution,
    VideoCodec? codec,
    bool? shareAudio,
  }) async {
    final current = state.settings;
    if (!state.isSharing || current == null || !changesQualityLive) {
      return null;
    }
    final asked = current.copyWith(
      fps: fps,
      resolution: resolution,
      shareAudio: shareAudio,
    );
    // A picture too big for 120 fps takes 60 with it.
    final wanted = asked.copyWith(fps: asked.fpsToSend);
    // A codec picked by hand is the new top, and those watching may still
    // hold the share below it. Anything else leaves it where it stands.
    final wantedCodec = codec != null
        ? ShareLadder.rungFor(top: codec, watchers: _watchers)
        : state.codec ?? wanted.videoCodec;
    try {
      final applied = await updateScreenshare(
        quality: ShareQuality(
          resolution: wanted.resolution,
          fps: wanted.fps,
          // Auto's bitrate follows the picture and the codec, so a bigger or
          // faster one is given more.
          bitrate: wanted.bitrateToSend(
            codec: wantedCodec,
            limits: state.limits,
            h264High: HostPlatform.encodesH264OnGpuOnly,
          ),
          codec: wantedCodec,
          shareAudio: wanted.shareAudio && HostPlatform.capturesSystemAudio,
        ),
      );
      if (!state.isSharing) return null;
      final now = wanted.copyWith(
        shareAudio: applied.shareAudio,
        codec: codec == null ? null : ScreenShareSettings.nameOf(codec),
        codecChosen: codec == null ? null : true,
      );
      emit(
        state.copyWith(
          settings: now,
          codec: applied.codec,
          topCodec: codec == wantedCodec ? applied.codec : codec,
        ),
      );
      if (wanted.shareAudio && !applied.shareAudio) {
        emit(
          state.copyWith(
            notice: Notice.error(
              'Could not share this stream’s sound.',
              duration: Notice.long,
            ),
          ),
        );
      } else if (codec != null && applied.codec == wantedCodec) {
        if (wantedCodec != codec) {
          emit(state.copyWith(notice: _steppedDownNotice(wantedCodec)));
        } else {
          _noteChange(now, current, fps, shareAudio, codecChanged: true);
        }
      } else if (applied.codec == wantedCodec) {
        _noteChange(now, current, fps, shareAudio, codecChanged: false);
      }
      return now;
    } catch (e) {
      HelperMethods.printDebug('✗ Screen share change error: $e');
      // Stopped while it changed: nothing to say.
      if (e == _startStopped) return null;
      emit(
        state.copyWith(
          notice: Notice.error(
            'Could not change the stream: $e',
            duration: Notice.long,
          ),
        ),
      );
      return null;
    }
  }

  void _noteChange(
    ScreenShareSettings now,
    ScreenShareSettings before,
    int? fps,
    bool? shareAudio, {
    required bool codecChanged,
  }) {
    final notice = streamChangeNotice(
      now: now,
      fpsChanged: fps != null,
      fpsLowered: fps == null && now.fps < before.fps,
      codecChanged: codecChanged,
      soundChanged: shareAudio != null,
    );
    emit(
      state.copyWith(notice: Notice.success(notice.title, notice.description)),
    );
  }

  /// Stops screen sharing.
  @override
  Future<void> stopScreenShare() async {
    if (state.status != ScreenshareStatus.sharing) return;

    _rungFollow.cancel();
    _forgetAbout();
    emit(state.copyWith(status: ScreenshareStatus.stopping));

    try {
      // Hand to the SDK wherever it can do the job itself. On web the browser
      // owns the picker; on a phone LiveKit drives MediaProjection, which is
      // the only way in — the Rust pipeline below captures a *desktop*, and
      // libwebrtc does not build its capturer for Android at all.
      if (_sdkCapturesScreen) {
        if (_livekitCubit != null &&
            !await _livekitCubit.stopSdkScreenShare()) {
          // Still going out, maybe: the button stays a way to stop it.
          emit(
            state.copyWith(
              status: ScreenshareStatus.sharing,
              notice: Notice.error(
                'Could not stop your stream. Try again.',
                duration: Notice.long,
              ),
            ),
          );
          return;
        }
        // The capture has stopped, so the service drops back to the plain
        // call type — the call is still running and still needs holding up.
        await CallForegroundService.screenShareStopped();

        emit(
          state.copyWith(
            status: ScreenshareStatus.idle,
            clearChannelId: true,
            clearSettings: true,
            clearError: true,
          ),
        );
        return;
      }

      // On desktop, use the Rust implementation.
      HelperMethods.printDebug('Stopping screenshare...');
      final result = await stopScreenshare();
      HelperMethods.printDebug('✓ Rust disconnect result: $result');

      emit(
        state.copyWith(
          status: ScreenshareStatus.idle,
          clearChannelId: true,
          clearSettings: true,
          clearError: true,
        ),
      );
    } catch (e) {
      HelperMethods.printDebug('✗ Stop screenshare error: $e');
      _fail('Failed to stop screen share: $e');
    }
  }

  void clearError() {
    emit(state.copyWith(clearError: true));
  }

  @override
  Future<void> close() async {
    await _eventSub?.cancel();
    _encoderWatch?.stop();
    _rungFollow.cancel();
    return super.close();
  }
}
