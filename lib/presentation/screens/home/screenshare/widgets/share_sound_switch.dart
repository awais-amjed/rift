import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../common/app_switch.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// A share's on/off choice, pressed anywhere on the row: whether it carries
/// sound.
class ShareSoundSwitch extends StatelessWidget {
  final bool on;
  final VoidCallback onTap;
  final String label;

  const ShareSoundSwitch({
    super.key,
    required this.on,
    required this.onTap,
    this.label = 'Share sound',
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.radiusRow),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 11, 10, 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            AppSwitch(value: on, onChanged: (_) => onTap()),
            Flexible(
              child: Text(
                label,
                style: AppText.body.copyWith(color: context.theme.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
