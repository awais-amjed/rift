import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/message_banner.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';
import 'search_keep_layout.dart';

/// Under [SearchKeepControl] while its choice differs from what is kept:
/// Cancel and Save, and when the choice keeps fewer, that saving deletes
/// the older messages. On a wide tab the words sit to the left of the
/// buttons. On a phone the warning is a banner above them, and the two
/// buttons share the width.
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
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < SearchKeepLayout.wideFrom) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (lowering)
                const MessageBanner(
                  message: warning,
                  kind: MessageBannerKind.caution,
                  selectable: false,
                ),
              // Halves, unlike ButtonFooter's buttons sized to their
              // words: the canvas's phone option A, picked Dec 13 2026, as
              // a phone's full-width targets.
              Row(
                spacing: 8,
                children: [
                  Expanded(child: _cancel),
                  Expanded(child: _save),
                ],
              ),
            ],
          );
        }
        return Row(
          spacing: 24,
          children: [
            Expanded(
              child: lowering ? const _Warning() : const SizedBox.shrink(),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [_cancel, _save],
            ),
          ],
        );
      },
    );
  }

  Widget get _cancel => AppButton(
    label: 'Cancel',
    variant: AppButtonVariant.secondary,
    onPressed: onCancel,
  );

  Widget get _save => AppButton(label: 'Save', onPressed: onSave);
}

/// The warning on a wide tab: an amber mark and the sentence, beside the
/// buttons.
class _Warning extends StatelessWidget {
  const _Warning();

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Row(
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
            SearchKeepSaveBar.warning,
            style: AppText.secondary.copyWith(
              height: 1.4,
              color: theme.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
