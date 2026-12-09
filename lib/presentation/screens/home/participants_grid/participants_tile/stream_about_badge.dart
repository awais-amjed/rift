import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/share_about.dart';
import '../../../../../data/constants.dart';
import '../../../../common/share_about_label.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// "Counter-Strike 2" in the top left of a stream's tile, in the same glass
/// as the badges along its foot (#24): the name alone, as the tile is the
/// share. Draws nothing for a share that said nothing this device could open.
class StreamAboutBadge extends StatelessWidget {
  final ShareAbout? about;

  const StreamAboutBadge({super.key, required this.about});

  @override
  Widget build(BuildContext context) {
    final about = this.about;
    if (about == null) return const SizedBox.shrink();
    final theme = context.theme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(K.radiusRow),
      child: BackdropFilter.grouped(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: theme.bgSecondary.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(K.radiusRow),
            border: Border.all(color: theme.borderElevated),
          ),
          child: ShareAboutLabel(
            about: about,
            style: AppText.chip,
            color: theme.textSecondary,
            iconSize: 15,
            titleOnly: true,
          ),
        ),
      ),
    );
  }
}
