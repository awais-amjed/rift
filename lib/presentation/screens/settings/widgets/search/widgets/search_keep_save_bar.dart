import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';
import 'search_keep_layout.dart';

/// Under [SearchKeepControl] while its choice differs from what is kept:
/// Cancel and Save, and when the choice keeps fewer, that saving deletes
/// the older messages. On a wide tab the words sit to the left of the
/// buttons; where they do not fit, above them.
class SearchKeepSaveBar extends StatelessWidget {
  /// Whether the choice keeps fewer than now.
  final bool lowering;

  /// Null while the box holds no number.
  final VoidCallback? onSave;
  final VoidCallback onCancel;

  const SearchKeepSaveBar({
    super.key,
    required this.lowering,
    required this.onSave,
    required this.onCancel,
  });

  static const warning =
      'Saving deletes the older ones from this device. Keeping more later '
      'downloads them again.';

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        AppButton(
          label: 'Cancel',
          variant: AppButtonVariant.secondary,
          onPressed: onCancel,
        ),
        AppButton(label: 'Save', onPressed: onSave),
      ],
    );
    final words = lowering
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: K.iconInline,
                  color: CustomColors.warning,
                ),
              ),
              Expanded(
                child: Text(
                  warning,
                  style: AppText.secondary.copyWith(
                    height: 1.4,
                    color: theme.textSecondary,
                  ),
                ),
              ),
            ],
          )
        : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < SearchKeepLayout.wideFrom) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 12,
            children: [?words, buttons],
          );
        }
        return Row(
          spacing: 24,
          children: [
            Expanded(child: words ?? const SizedBox.shrink()),
            buttons,
          ],
        );
      },
    );
  }
}
