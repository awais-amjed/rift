import 'package:material_ui/material_ui.dart';

import '../../../../../logic/ptt/key_hook.dart';
import '../../../../common/app_button.dart';
import '../../../../common/button_footer.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// What the Keybinds tab says on a Mac while Input Monitoring is off for
/// Rift ([HostPlatform.hookNeedsPermission]): the keys work only in Rift's
/// window until it is allowed, and the button opens the pane where it is.
/// macOS asks once by itself; after a no, this is the only way back.
class KeyAccessNotice extends StatelessWidget {
  final String message;

  const KeyAccessNotice({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          style: AppText.secondary.copyWith(color: context.theme.textTertiary),
        ),
        const SizedBox(height: 10),
        const ButtonFooter(
          alignment: MainAxisAlignment.start,
          buttons: [
            AppButton(
              label: 'Open Settings',
              onPressed: KeyHook.openAccessSettings,
              variant: AppButtonVariant.secondary,
            ),
          ],
        ),
      ],
    );
  }
}
