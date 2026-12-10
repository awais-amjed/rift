import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/played_game.dart';
import '../../../../../data/classes/screen_share_settings.dart';
import '../../../../../data/classes/server_limits.dart';
import '../../../../../data/classes/shared_window.dart';
import '../../../../../data/enums/server_permission.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../logic/cubits/screenshare/screenshare_cubit.dart';
import '../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../../logic/services/host_platform.dart';
import '../../../../../logic/services/phone_encoders.dart';
import '../../../../../logic/services/phone_screen.dart';
import '../../../../../logic/services/phone_share_publish.dart';
import '../../../../../logic/services/web_share_publish.dart';
import '../../../../../logic/services/window_share_portal.dart';
import '../../../../common/app_modal.dart';
import '../../screenshare/screen_share_settings_dialog.dart';
import '../../screenshare/sdk_share_dialog.dart';
import 'window_sound_step.dart';

/// Starting a share, from whichever control asks: the call bar's Share
/// button, or the share button on the dock's game card (#26).
class ShareStarter {
  const ShareStarter._();

  /// Whether this call's channel lets you share. It can take sharing from a
  /// role (`channel_overrides`), and the token would be refused there. Read
  /// in a build, which it rebuilds when that changes.
  static bool mayShare(BuildContext context) {
    final call = context.select<LiveKitCubit, (String?, String?)>(
      (c) => (c.state.currentServerId, c.state.currentChannelId),
    );
    return context.select<ServerCubit, bool>(
      (c) =>
          c.state
              .permissionsIn(call.$1, call.$2)
              ?.can(ServerPermission.screenShare) ??
          true,
    );
  }

  /// Asks what to share and how, then starts the share: the call bar's
  /// Share button, and with a [game] the dock's game card (#26), whose
  /// dialog shares that game.
  static Future<void> start(BuildContext context, {PlayedGame? game}) async {
    final screenshareCubit = context.read<ScreenshareCubit>();
    final livekitCubit = context.read<LiveKitCubit>();
    final appCubit = context.read<AppCubit>();
    // The control may not outlive the flow: a sidebar peeked open to press
    // it closes while the desktop's own picker is up, and the share was
    // then dropped as if cancelled. Past the first dialog, the window's own
    // navigator carries it.
    final lasting = Navigator.of(context, rootNavigator: true).context;

    final attempt = screenshareCubit.beginAttempt();
    if (attempt == null) return;

    // The call's server's limit, which is what carries the share; another
    // server may be the one on screen.
    final maxShareMbps =
        livekitCubit.callServer?.limits.maxShareMbps ?? ServerLimits.unlimited;

    // The desktop's dialog also picks what to share. Where the SDK captures,
    // the system asks that: a browser shows its own picker, and Android the
    // MediaProjection consent sheet; their dialog asks only how the share
    // goes out. An iPhone's share takes no settings, so it opens no dialog.
    ScreenShareSettings settings;
    if (HostPlatform.isMobile && !HostPlatform.isAndroid) {
      settings = const ScreenShareSettings();
    } else {
      final sdk = kIsWeb || HostPlatform.isAndroid;
      final codecs = sdk ? await PhoneEncoders.codecs() : null;
      final hardwareH264 = kIsWeb && await WebShare.hardwareH264();
      final frameRates = kIsWeb
          ? WebShare.frameRates
          : HostPlatform.isAndroid
          ? PhoneShare.frameRatesFor(await PhoneScreen.topRefreshRate())
          : const <int>[];
      if (!context.mounted) return;
      // Read only on a phone, the one dialog that uses it. On Linux a view
      // can name a display the engine no longer lists once a monitor sleeps
      // and wakes, and `display` then throws: the Share button did nothing
      // until Rift restarted (report 5de4bfed).
      final shortSide = HostPlatform.isAndroid
          ? PhoneShare.shortSideOf(View.of(context).display.size)
          : 0;
      // Told what this server allows, so it can grey out what it will not
      // carry: a control that offers a number and then quietly uses a
      // different one is the wrong control.
      final dialogSettings = await showCustomDialog<ScreenShareSettings>(
        context: context,
        build: (_) => switch (codecs) {
          null => ScreenShareSettingsDialog(
            maxShareMbps: maxShareMbps,
            game: game,
          ),
          _ when kIsWeb => SdkShareDialog(
            codecs: WebShare.codecsOffered(codecs, hardwareH264: hardwareH264),
            autoCodec: WebShare.autoCodec(codecs, hardwareH264: hardwareH264),
            resolutions: WebShare.resolutions,
            frameRates: frameRates,
            opening: WebShare.opening,
            offersSound: true,
            maxShareMbps: maxShareMbps,
          ),
          _ => SdkShareDialog(
            codecs: codecs,
            autoCodec: PhoneShare.autoCodec(codecs),
            resolutions: PhoneShare.resolutionsFor(shortSide),
            frameRates: frameRates,
            opening: (saved) => PhoneShare.opening(
              saved,
              shortSide: shortSide,
              frameRates: frameRates,
            ),
            maxShareMbps: maxShareMbps,
          ),
        },
      );
      if (dialogSettings == null) return;
      settings = dialogSettings;
    }

    String? portalChoice;
    SharedWindow? window;
    final soundPicked = WindowSoundStep.appliesTo(settings);
    if (soundPicked) {
      if (!lasting.mounted) return;
      final share = await WindowSoundStep.run(lasting, settings, attempt);
      if (share == null) return;
      (:settings, :portalChoice, :window) = share;
    }

    if (livekitCubit.state.inCall) {
      await screenshareCubit.startScreenShare(
        settings: settings,
        gpuCapture: appCubit.state.gpuScreenCapture,
        portalChoice: portalChoice,
        window: window,
      );
    }
    // Used by the share, the desktop has deleted it already; one the share
    // never reached is deleted here.
    if (portalChoice != null) unawaited(WindowSharePortal.forget(portalChoice));
  }
}
