import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// Where [SearchKeepControl]'s parts go. On a wide tab, a settings row with
/// Newest or Everything at its trailing edge, and under it a panel across
/// the width: the number on the left, the quick picks on the right of the
/// same line, the estimate below (design D, `SETTINGS_TAB.md`). Stacked at
/// the edge, the controls were cramped. On a phone (the canvas's phone A),
/// the segments across the width over the same panel, "Keep the newest" on
/// a line of its own over a box that fills the row, and the picks split
/// evenly.
class SearchKeepLayout extends StatelessWidget {
  /// Newest or Everything.
  final Widget mode;

  /// The number box; none for Everything. The layout puts its words round
  /// it and gives it its width.
  final Widget? box;

  /// The quick picks, split evenly or not; none for Everything.
  final Widget Function({required bool even})? picks;

  /// Under the rest: the panel's last line.
  final Widget estimate;

  const SearchKeepLayout({
    super.key,
    required this.mode,
    required this.box,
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
    final words = AppText.body.copyWith(color: theme.textSecondary);
    final box = this.box;
    final picks = this.picks;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < wideFrom) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text('For each channel or DM, newest first.', style: quiet),
              mode,
              _Panel(
                estimate: estimate,
                children: [
                  if (box != null)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Text('Keep the newest', style: words),
                        Row(
                          spacing: 10,
                          children: [
                            Expanded(child: box),
                            Text('messages', style: words),
                          ],
                        ),
                      ],
                    ),
                  ?picks?.call(even: true),
                ],
              ),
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
            _Panel(
              estimate: estimate,
              children: [
                if (box != null || picks != null)
                  // Side by side where they fit; the picks go under the
                  // number where they do not.
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 10,
                    children: [
                      if (box != null)
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('Keep the newest', style: words),
                            SizedBox(width: 112, child: box),
                            Text('messages', style: words),
                          ],
                        ),
                      ?picks?.call(even: false),
                    ],
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The bordered panel under the segments: what [children] there are, a
/// hairline, then the estimate.
class _Panel extends StatelessWidget {
  final List<Widget> children;
  final Widget estimate;

  const _Panel({required this.children, required this.estimate});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        border: Border.all(color: theme.borderPrimary),
        borderRadius: BorderRadius.circular(K.radiusCard),
      ),
      // Stretched, so the line holding the number and the picks is the
      // panel's width and has room to put them apart.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          ...children,
          if (children.isNotEmpty)
            Divider(height: 1, color: theme.borderPrimary),
          estimate,
        ],
      ),
    );
  }
}
