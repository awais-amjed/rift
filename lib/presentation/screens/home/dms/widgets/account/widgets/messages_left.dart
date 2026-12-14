import 'package:material_ui/material_ui.dart';

import '../../../../../../../data/constants.dart';
import '../../../../../../theme/app_text.dart';
import '../../../../../../theme/custom_colors.dart';
import '../../../../../../theme/theme_context.dart';

/// The day's Rift DMs left, as a figure and a bar. Always shown on your
/// account, unlike the composer's `QuotaMeter`, which only speaks up once
/// the day is nearly spent: here somebody came to look.
class MessagesLeft extends StatelessWidget {
  final int remaining;
  final int quota;

  const MessagesLeft({super.key, required this.remaining, required this.quota});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final fraction = quota <= 0 ? 0.0 : (remaining / quota).clamp(0.0, 1.0);
    final color = remaining <= 0
        ? CustomColors.error
        : (fraction < 0.1 ? CustomColors.warning : theme.primary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Messages left today',
                style: AppText.secondary.copyWith(color: theme.textSecondary),
              ),
            ),
            Text(
              '$remaining of $quota',
              style: AppText.figure.copyWith(color: theme.textSecondary),
            ),
          ],
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(K.radiusPill),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 4,
            backgroundColor: theme.borderPrimary,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }
}
