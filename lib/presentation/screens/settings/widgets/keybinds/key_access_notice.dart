import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../logic/helper_methods.dart';
import '../../../../../logic/ptt/key_hook.dart';
import '../../../../../logic/services/app_restart.dart';
import '../../../../../logic/services/tray_service/tray_service.dart';
import '../../../../common/app_button.dart';
import '../../../../common/button_footer.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// What the Keybinds tab says on a Mac while Input Monitoring is off for
/// Rift ([HostPlatform.hookNeedsPermission]): the keys work only in Rift's
/// window until it is allowed, and the button opens the pane where it is.
/// macOS asks once by itself; after a no, this is the only way back.
///
/// The button asks macOS first, since the pane lists only an app that has
/// asked. Rift asks by itself only when it starts wanting a hook, so a Mac
/// whose keys were already set when the permission was reset never asked,
/// and Rift was missing from the pane it opened (Dec 4 2026).
///
/// A running Rift never learns the switch was turned on: macOS answers as it
/// did when Rift started (Dec 2 2026). So Restart Rift is beside it, and
/// brings Rift back into the call it was in.
class KeyAccessNotice extends StatefulWidget {
  final String message;

  const KeyAccessNotice({super.key, required this.message});

  @override
  State<KeyAccessNotice> createState() => _KeyAccessNoticeState();
}

class _KeyAccessNoticeState extends State<KeyAccessNotice> {
  bool _restarting = false;

  Future<void> _openSettings() async {
    try {
      await KeyHook.askAccess();
    } catch (e) {
      HelperMethods.printDebug('KeyAccessNotice: access not asked – $e');
    }
    await KeyHook.openAccessSettings();
  }

  Future<void> _restart() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    final app = context.read<AppCubit>();
    final call = context.read<LiveKitCubit>().state.toResume(DateTime.now());
    if (!await AppRestart.relaunch()) {
      if (mounted) setState(() => _restarting = false);
      HelperMethods.showError(
        error: 'Rift could not restart itself. Quit Rift and open it again.',
      );
      return;
    }
    // Only once the new copy is on its way, as an update does.
    if (call != null) app.rememberCallToResume(call);
    await TrayService.instance.quit();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.message,
          style: AppText.secondary.copyWith(color: context.theme.textTertiary),
        ),
        const SizedBox(height: 10),
        ButtonFooter(
          alignment: MainAxisAlignment.start,
          buttons: [
            AppButton(
              label: 'Open Settings',
              onPressed: () => unawaited(_openSettings()),
              variant: AppButtonVariant.secondary,
            ),
            AppButton(
              label: 'Restart Rift',
              onPressed: () => unawaited(_restart()),
              isLoading: _restarting,
              variant: AppButtonVariant.secondary,
            ),
          ],
        ),
      ],
    );
  }
}
