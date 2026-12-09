import 'package:material_ui/material_ui.dart';

import '../../data/classes/share_about.dart';
import '../theme/theme_context.dart';
import 'rounded_picture.dart';

/// What somebody's share shows (#24): the app's or game's icon, "Google
/// Chrome", "Playing Counter-Strike 2" or "Entire Screen", and a speaker when
/// it carries sound. One line, cut short with an ellipsis wherever it sits.
///
/// Drawn only for a share whose description this device could open; without
/// one, each place draws what it drew before.
class ShareAboutLabel extends StatelessWidget {
  final ShareAbout about;

  /// The text's style, without a colour: [color] is put on it.
  final TextStyle style;

  /// The text's colour; the theme's secondary text when null.
  final Color? color;

  /// The icon's side and the speaker's.
  final double iconSize;

  /// Says [ShareAbout.title] rather than [ShareAbout.words]: the game's name
  /// alone, without "Playing", as a stream's tile does.
  final bool titleOnly;

  const ShareAboutLabel({
    super.key,
    required this.about,
    required this.style,
    this.color,
    this.iconSize = 14,
    this.titleOnly = false,
  });

  static const soundIcon = Icons.volume_up_rounded;

  /// The words for [about], as every place says them.
  static String textOf(ShareAbout about) => about.words;

  static IconData _kindIcon(ShareAboutKind kind) => switch (kind) {
    ShareAboutKind.screen => Icons.monitor_outlined,
    ShareAboutKind.game => Icons.sports_esports_outlined,
    ShareAboutKind.window => Icons.web_asset_rounded,
    ShareAboutKind.tab => Icons.tab_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.theme.textSecondary;
    final kindIcon = Icon(_kindIcon(about.kind), size: iconSize, color: ink);
    final icon = about.icon;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        if (icon == null)
          kindIcon
        else
          RoundedPicture(
            image: MemoryImage(icon),
            size: iconSize,
            radius: iconSize / 4,
            fallback: kindIcon,
          ),
        Flexible(
          child: Text(
            titleOnly ? about.title : textOf(about),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: ink),
          ),
        ),
        if (about.sound)
          Tooltip(
            message: 'With sound',
            child: Icon(soundIcon, size: iconSize, color: ink),
          ),
      ],
    );
  }
}
