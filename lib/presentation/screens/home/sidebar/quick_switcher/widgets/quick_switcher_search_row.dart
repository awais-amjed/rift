import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// The quick switcher's last row: search the messages for what was typed.
///
/// Drawn as a [QuickSwitcherRow] is, highlight and all, so the keys reach it
/// the same way; only the icon and the words differ.
class QuickSwitcherSearchRow extends StatelessWidget {
  final String words;
  final bool isHighlighted;
  final VoidCallback onTap;

  const QuickSwitcherSearchRow({
    super.key,
    required this.words,
    required this.isHighlighted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Material(
      color: isHighlighted ? theme.channelActiveBg : Colors.transparent,
      borderRadius: BorderRadius.circular(K.radiusRow),
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: BorderRadius.circular(K.radiusRow),
        hoverColor: theme.bgHover,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            spacing: 10,
            children: [
              Icon(
                Icons.search_rounded,
                size: K.iconRow,
                color: isHighlighted
                    ? theme.accentBright
                    : theme.textQuaternary,
              ),
              Expanded(
                child: Text(
                  'Search messages for "$words"',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.row.copyWith(
                    color: isHighlighted
                        ? theme.channelActiveText
                        : theme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
