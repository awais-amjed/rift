import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';

/// A result's piece of text, the words that matched marked.
///
/// The index puts [SearchHit.markStart] and [SearchHit.markEnd] round each
/// match; every second piece between them is a match.
class SearchSnippet extends StatelessWidget {
  final String snippet;

  const SearchSnippet({super.key, required this.snippet});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final parts = snippet.split(
      RegExp('[${SearchHit.markStart}${SearchHit.markEnd}]'),
    );
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < parts.length; i++)
            TextSpan(
              text: parts[i],
              style: i.isOdd
                  ? TextStyle(
                      color: theme.textPrimary,
                      fontWeight: FontWeight.w600,
                      backgroundColor: theme.primary.withValues(alpha: 0.28),
                    )
                  : null,
            ),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: AppText.body.copyWith(color: theme.textSecondary),
    );
  }
}
