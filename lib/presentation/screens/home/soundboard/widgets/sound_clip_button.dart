import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/soundboard_sound.dart';
import '../../../../../data/constants.dart';
import '../../../../theme/app_motion.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import 'clip_glyph.dart';

/// One clip, as something to press.
///
/// Deliberately a wide row rather than an icon: a soundboard is read by name
/// under pressure, and an emoji alone is a rebus. The glyph leads in a small
/// box of its own, the name follows, and the clip's length sits at the end.
/// A row at rest is flat, so a long board reads as one list rather than a
/// stack of boxes; the pointer lights the one it is over.
class SoundClipButton extends StatelessWidget {
  final SoundboardSound sound;

  /// Whether this one was pressed a moment ago. It says the press landed —
  /// there is nothing else to say so, since the clip may be playing out of
  /// four other people's speakers and none of this window's.
  final bool justPressed;

  final VoidCallback? onTap;

  /// A thumb's row rather than a pointer's: taller, and with a glyph beside
  /// the pressed one, since a 200ms tint is easy to miss on a phone where the
  /// finger is over the row that changed.
  final bool compact;

  const SoundClipButton({
    super.key,
    required this.sound,
    required this.justPressed,
    this.onTap,
    this.compact = false,
  });

  /// The glyph's box, and its corner: a step inside the row's.
  static const double _glyphBox = 26;
  static const double _glyphRadius = 6;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);
    final enabled = onTap != null;
    final length = _length(sound.duration);

    return AnimatedContainer(
      duration: AppMotion.react,
      decoration: BoxDecoration(
        color: justPressed ? theme.channelActiveBg : Colors.transparent,
        borderRadius: radius,
        border: Border.all(
          color: justPressed ? theme.channelActiveBorder : Colors.transparent,
        ),
      ),
      // Inside the fill, or the hover is painted and then covered — the rule
      // `PopoverSurface` documents, which applies again here because this
      // row paints a background of its own while pressed.
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: radius,
          hoverColor: theme.bgHover,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: compact ? 52 : 36),
            padding: EdgeInsets.only(left: 5, right: compact ? 12 : 10),
            child: Row(
              spacing: 10,
              children: [
                Container(
                  width: _glyphBox,
                  height: _glyphBox,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.bgHover,
                    borderRadius: BorderRadius.circular(_glyphRadius),
                  ),
                  child: ClipGlyph(
                    sound.emoji,
                    style: AppText.input.copyWith(
                      color: sound.emoji == null
                          ? theme.textQuaternary
                          : theme.textPrimary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    sound.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: (compact ? AppText.input : AppText.row).copyWith(
                      color: enabled ? theme.textPrimary : theme.textQuaternary,
                    ),
                  ),
                ),
                if (compact && justPressed)
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: K.iconButton,
                    color: theme.accentBright,
                  )
                else if (length != null)
                  Text(
                    length,
                    style: AppText.figure.copyWith(color: theme.textQuaternary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// m:ss, or nothing for a clip whose length was never recorded.
  static String? _length(Duration d) {
    if (d <= Duration.zero) return null;
    // A clip under a second still reads as one, not as 0:00.
    final seconds = (d.inMilliseconds / 1000).ceil();
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}
