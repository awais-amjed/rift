import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// Where [SearchKeepControl]'s parts go. On a wide tab, a settings row with
/// Newest or Everything at its trailing edge, and under it a panel across
/// the width: the number on the left, the quick picks on the right of the
/// same line, the estimate below (design D, `SETTINGS_TAB.md`). Stacked at
/// the edge, the controls were cramped. On a phone it is one column.
class SearchKeepLayout extends StatelessWidget {
  /// Newest or Everything.
  final Widget mode;

  /// The number box with its words; none for Everything.
  final Widget? number;

  /// The quick picks; none for Everything.
  final Widget? picks;

  /// Under the rest: the panel's last line.
  final Widget estimate;

  const SearchKeepLayout({
    super.key,
    required this.mode,
    required this.number,
    required this.picks,
    required this.estimate,
  });

  /// From here the words and the segments fit side by side.
  static const double wideFrom = 560;

  /// The segments' width beside the words.
  static const double modeWidth = 280;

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
                'For each channel or DM, newest first. Older ones are dropped.',
                style: quiet,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: mode,
              ),
              ?number,
              ?picks,
              estimate,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            Row(
              spacing: 24,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        'Per channel or DM',
                        style: AppText.row.copyWith(color: theme.textPrimary),
                      ),
                      Text(
                        'Newest first. Older messages are dropped past this.',
                        style: quiet,
                      ),
                    ],
                  ),
                ),
                SizedBox(width: modeWidth, child: mode),
              ],
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: BoxDecoration(
                border: Border.all(color: theme.borderPrimary),
                borderRadius: BorderRadius.circular(K.radiusCard),
              ),
              // Stretched, so the line holding the number and the picks
              // is the panel's width and has room to put them apart.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  if (number != null || picks != null) ...[
                    // Side by side where they fit; the picks go under the
                    // number where they do not.
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 16,
                      runSpacing: 10,
                      children: [?number, ?picks],
                    ),
                    Divider(height: 1, color: theme.borderPrimary),
                  ],
                  estimate,
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
