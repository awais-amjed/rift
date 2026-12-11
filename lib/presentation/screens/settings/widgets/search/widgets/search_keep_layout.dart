import 'package:material_ui/material_ui.dart';

import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// Where [SearchKeepControl]'s parts go. On a wide tab it is a settings
/// row: what the setting is on the left, and the controls stacked at the
/// trailing edge, as every other setting has them. On a phone there is no
/// room beside the words, so it is one column.
class SearchKeepLayout extends StatelessWidget {
  /// Newest or Everything.
  final Widget mode;

  /// The number box and the quick picks; none for Everything.
  final List<Widget> count;

  /// Spans the whole width under the rest.
  final Widget estimate;

  const SearchKeepLayout({
    super.key,
    required this.mode,
    required this.count,
    required this.estimate,
  });

  /// From here the words and the controls fit side by side.
  static const double wideFrom = 560;

  /// The segments' width beside the words; as wide as a phone's they would
  /// crowd them.
  static const double modeWidth = 240;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final quiet = AppText.secondary.copyWith(
      height: 1.4,
      color: theme.textTertiary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < wideFrom) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(
                'For each conversation, newest first. Older ones are dropped.',
                style: quiet,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: mode,
              ),
              ...count,
              estimate,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 24,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          'Per conversation',
                          style: AppText.row.copyWith(color: theme.textPrimary),
                        ),
                        Text(
                          'Newest first. Older messages are dropped past this.',
                          style: quiet,
                        ),
                      ],
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 10,
                  children: [
                    SizedBox(width: modeWidth, child: mode),
                    ...count,
                  ],
                ),
              ],
            ),
            estimate,
          ],
        );
      },
    );
  }
}
