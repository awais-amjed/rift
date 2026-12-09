import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../theme/app_text.dart';
import '../theme/faded.dart';
import '../theme/theme_context.dart';

/// A short word in a tinted pill: a role beside a name, a Bot tag, a Banned
/// mark. One recipe for all of them, so a tag reads as a tag wherever it is.
///
/// Uncoloured pills use the neutral fill; a coloured one washes its colour
/// behind the word at 16% and writes the word in it.
///
/// Always uppercase, whoever passes the word. Role chips uppercased
/// themselves and the rest did not, so one member row read "Bot" beside
/// "OWNER · ADMIN", and a profile listed roles in a case the sidebar never
/// showed them in.
class LabelPill extends StatelessWidget {
  final String label;
  final Color? color;

  /// How strongly it is drawn, 1 for full strength: its colours fade rather
  /// than the pill going into a layer of its own.
  final double opacity;

  /// In [AppText.roleChipSmall], for a long list where a pill on every row
  /// must not outweigh the names: the sidebar's member list.
  final bool small;

  const LabelPill({
    super.key,
    required this.label,
    this.color,
    this.opacity = 1,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final colour = color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color:
            (colour == null
                    ? themeState.bgHover
                    : colour.withValues(alpha: 0.16))
                .faded(opacity),
        borderRadius: BorderRadius.circular(K.radiusPill),
      ),
      child: Text(
        label.toUpperCase(),
        style: (small ? AppText.roleChipSmall : AppText.roleChip).copyWith(
          color: (colour ?? themeState.textTertiary).faded(opacity),
        ),
      ),
    );
  }
}
