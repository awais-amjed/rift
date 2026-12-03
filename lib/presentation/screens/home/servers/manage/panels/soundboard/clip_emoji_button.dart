import 'package:material_ui/material_ui.dart';

import '../../../../../../../data/constants.dart';
import '../../../../../../common/chat/composer/emoji_picker_popup.dart';
import '../../../../../../common/emoji_text.dart';
import '../../../../../../theme/app_text.dart';
import '../../../../../../theme/theme_context.dart';

/// A clip's glyph, chosen from the emoji picker rather than typed.
///
/// It was a text box, which took any eight characters: a word saved as the
/// "emoji" and stood in front of the name on every button. The picker can only
/// answer with an emoji. The box is the field's size and fill, so it sits in a
/// row of fields as one of them; ♪ stands in it while there is none, as it
/// does on the soundboard. A small cross beside it takes the glyph away again.
class ClipEmojiButton extends StatelessWidget {
  final String? emoji;
  final ValueChanged<String?> onChanged;
  final String? label;
  final bool enabled;

  const ClipEmojiButton({
    super.key,
    required this.emoji,
    required this.onChanged,
    this.label,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final chosen = emoji;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label case final label?) ...[
          Text(
            label.toUpperCase(),
            style: AppText.sectionLabel.copyWith(color: theme.textTertiary),
          ),
          const SizedBox(height: 7),
        ],
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: 'Choose an emoji',
              child: Container(
                width: K.fieldHeight,
                height: K.fieldHeight,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: enabled
                        ? theme.borderElevated
                        : theme.borderElevated.withValues(alpha: 0.5),
                  ),
                  borderRadius: BorderRadius.circular(K.radiusRow),
                ),
                // Inside the border, so the well's ink shows on the fill.
                child: Material(
                  color: theme.bgTertiary,
                  borderRadius: BorderRadius.circular(K.radiusRow - 1),
                  clipBehavior: Clip.antiAlias,
                  child: Builder(
                    // The box itself, so the picker hangs from it.
                    builder: (box) => InkWell(
                      mouseCursor: WidgetStateMouseCursor.clickable,
                      onTap: enabled ? () => _choose(box) : null,
                      child: Center(
                        child: EmojiText(
                          chosen ?? '♪',
                          style: AppText.input.copyWith(
                            color: chosen == null
                                ? theme.textTertiary
                                : theme.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (chosen != null)
              IconButton(
                tooltip: 'No emoji',
                icon: const Icon(Icons.close_rounded, size: K.iconRow),
                color: theme.textTertiary,
                visualDensity: VisualDensity.compact,
                onPressed: enabled ? () => onChanged(null) : null,
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _choose(BuildContext box) async {
    final picked = await pickOneEmoji(box);
    if (picked != null) onChanged(picked);
  }
}
