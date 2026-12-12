import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/search_level.dart';
import '../../../../../../data/constants.dart';
import '../../../../../../logic/services/search/search_index.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../search_estimate.dart';

/// The line under [SearchKeepControl]: the space [level] would take
/// ([SearchEstimate]), for the number as it is typed.
class SearchKeepEstimate extends StatelessWidget {
  final SearchLevel level;
  final SearchStats stats;

  const SearchKeepEstimate({
    super.key,
    required this.level,
    required this.stats,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            Icons.storage_rounded,
            size: K.iconInline,
            color: theme.textTertiary,
          ),
        ),
        Expanded(
          child: Text(
            _text,
            style: AppText.secondary.copyWith(color: theme.textTertiary),
          ),
        ),
      ],
    );
  }

  String get _text {
    if (level.isEverything) {
      return 'Depends on how long each history is. It downloads in the '
          'background, the oldest last.';
    }
    final about = SearchEstimate.label(level, stats);
    final conversations = stats.conversations;
    if (about == null) return 'An estimate shows once search holds anything.';
    return '$about for $conversations '
        '${conversations == 1 ? 'channel or DM' : 'channels or DMs'}, less '
        'when one is shorter.';
  }
}
