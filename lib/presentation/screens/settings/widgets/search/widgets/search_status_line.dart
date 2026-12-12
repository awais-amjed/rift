import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../../logic/services/search/backfill_progress.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';
import '../search_progress_words.dart';

/// What the background download is doing now, under what search holds:
/// downloading, paused and why, retrying a server, or up to date
/// ([SearchProgressWords.status]).
class SearchStatusLine extends StatelessWidget {
  final BackfillProgress progress;
  final String? Function(String serverId) nameOf;

  const SearchStatusLine({
    super.key,
    required this.progress,
    required this.nameOf,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final words = SearchProgressWords.status(progress, nameOf: nameOf);
    final (icon, color) = switch (words.tone) {
      SearchStatusTone.working => (Icons.downloading_rounded, theme.primary),
      SearchStatusTone.paused => (Icons.pause_rounded, theme.textSecondary),
      SearchStatusTone.refused => (Icons.refresh_rounded, CustomColors.warning),
      SearchStatusTone.done => (Icons.check_rounded, CustomColors.success),
      SearchStatusTone.notStarted => (
        Icons.schedule_rounded,
        theme.textTertiary,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.bgTertiary,
        border: Border.all(color: theme.borderPrimary),
        borderRadius: BorderRadius.circular(K.radiusRow),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          spacing: 10,
          children: [
            Icon(icon, size: K.iconRow, color: color),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    words.title,
                    style: AppText.row.copyWith(color: theme.textPrimary),
                  ),
                  Text(
                    words.line,
                    style: AppText.secondary.copyWith(
                      color: theme.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
