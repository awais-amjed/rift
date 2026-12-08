import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import '../../../../../data/classes/screen_share_settings.dart';
import '../../../../../data/classes/shared_window.dart';
import '../../../../../logic/cubits/screenshare/screenshare_cubit.dart';
import '../../../../../logic/cubits/screenshare/share_attempt.dart';
import '../../../../../logic/helper_methods.dart';
import '../../../../../logic/services/window_share_portal.dart';
import '../../../../common/app_modal.dart';
import '../../../../common/context_menu/context_menu_overlay.dart';
import '../../screenshare/screen_share_settings_dialog.dart';
import '../widgets/control_button.dart';
import 'share_starter.dart';
import 'widgets/screen_share_menu.dart';
import 'widgets/sharing_button.dart';
import 'window_sound_step.dart';

/// Screen share's place in the call's control bar: a button that starts a
/// share, and while one runs, a button that stops it with a menu beside it
/// for changing the stream without stopping it.
class ScreenShareControl extends StatefulWidget {
  /// Drawn for the user dock: see [ControlButton.dense].
  final bool dense;

  const ScreenShareControl({super.key, this.dense = false});

  @override
  State<ScreenShareControl> createState() => _ScreenShareControlState();
}

class _ScreenShareControlState extends State<ScreenShareControl> {
  final ContextMenuOverlay _menu = ContextMenuOverlay();
  final GlobalKey _buttonKey = GlobalKey();

  @override
  void dispose() {
    _menu.dismiss();
    super.dispose();
  }

  /// Picks another screen or window for the running share, which goes on
  /// over the same connection, so those watching keep watching. A Linux
  /// window with sound asks its sound as a new share does.
  Future<void> _switchSource() async {
    final screenshareCubit = context.read<ScreenshareCubit>();
    final picked = await showCustomDialog<ScreenShareSettings>(
      context: context,
      build: (_) => const ScreenShareSettingsDialog(switching: true),
    );
    if (picked == null || !mounted) return;
    // Whether the sound is asked is the running share's: the dialog's draft
    // holds the saved settings, and its sound switch was not shown.
    var settings = picked.copyWith(
      shareAudio: screenshareCubit.state.settings?.shareAudio ?? false,
    );
    String? portalChoice;
    SharedWindow? window;
    final soundPicked = WindowSoundStep.appliesTo(settings);
    if (soundPicked) {
      final share = await WindowSoundStep.run(
        context,
        settings,
        ShareAttempt(),
      );
      if (share == null) return;
      (:settings, :portalChoice, :window) = share;
    }
    await screenshareCubit.switchSource(
      settings: settings,
      portalChoice: portalChoice,
      soundPicked: soundPicked,
      window: window,
    );
    if (portalChoice != null) unawaited(WindowSharePortal.forget(portalChoice));
  }

  /// Opens the menu above the button, its left edge on the button's.
  void _openMenu() {
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final topLeft = box.localToGlobal(Offset.zero);
    _menu.show(
      context,
      ScreenShareMenu(
        onStop: () => context.read<ScreenshareCubit>().stopScreenShare(),
        onSwitch: ScreenshareCubit.changesQualityLive ? _switchSource : null,
      ),
      topLeft - const Offset(0, _menuGap),
    );
  }

  /// Between the top of the bar's button and the bottom of its menu.
  static const double _menuGap = 8;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ScreenshareCubit, ScreenshareState>(
      listenWhen: (prev, curr) => prev.isSharing != curr.isSharing,
      // A share that ends with its menu open — the window closed, the
      // call left — takes the menu with it.
      listener: (_, state) {
        if (!state.isSharing) _menu.dismiss();
      },
      buildWhen: (prev, curr) => prev.isSharing != curr.isSharing,
      builder: (context, state) {
        if (!state.isSharing) {
          final mayShare = ShareStarter.mayShare(context);
          return ControlButton(
            icon: Icons.present_to_all,
            tooltip: mayShare ? 'Share screen' : 'You can\'t share here',
            onTap: mayShare
                ? () => ShareStarter.start(context)
                : () => HelperMethods.showToast(
                    title: 'Sharing is off here',
                    description:
                        'This channel doesn\'t let you share your screen.',
                    type: ToastificationType.info,
                  ),
            dense: widget.dense,
          );
        }
        final stop = context.read<ScreenshareCubit>().stopScreenShare;
        // Where the SDK captures, there is nothing to change mid-share: the
        // stop button alone.
        if (!ScreenshareCubit.changesQualityLive) {
          return ControlButton(
            icon: Icons.stop_screen_share_outlined,
            isActive: true,
            tooltip: 'Stop sharing',
            onTap: stop,
            dense: widget.dense,
          );
        }
        return SharingButton(
          key: _buttonKey,
          onStop: stop,
          onMenu: _openMenu,
          dense: widget.dense,
        );
      },
    );
  }
}
