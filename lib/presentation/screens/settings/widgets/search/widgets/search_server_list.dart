import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../../logic/services/search/backfill_progress.dart';
import '../../../../../../logic/services/search/search_overview.dart';
import '../../../../../common/status_chip.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';
import '../../section_title.dart';
import 'search_server_tile.dart';

/// Each server's search state, those needing an update first
/// ([SearchOverview.rows]), with how many need one beside the title.
class SearchServerList extends StatelessWidget {
  final List<SearchServerRow> rows;
  final BackfillProgress progress;

  const SearchServerList({
    super.key,
    required this.rows,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final outdated = SearchOverview.needingUpdate(rows);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const SectionTitle(label: 'Servers'),
            if (outdated > 0)
              StatusChip(
                icon: Icons.warning_amber_rounded,
                label:
                    '$outdated ${outdated == 1 ? 'needs' : 'need'} an update',
                color: CustomColors.warning,
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          Text(
            'No servers yet. Messages from a server you join are kept here.',
            style: AppText.secondary.copyWith(color: theme.textTertiary),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: theme.borderPrimary),
              borderRadius: BorderRadius.circular(K.radiusCard),
            ),
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0) Divider(height: 1, color: theme.borderPrimary),
                  SearchServerTile(row: row, progress: progress),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
