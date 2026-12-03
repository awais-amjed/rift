import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../theme/app_text.dart';
import '../theme/theme_context.dart';

/// How many a card holds, beside its name: the soundboard's clips, the
/// clips this device keeps.
class CountPill extends StatelessWidget {
  final int count;

  const CountPill(this.count, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: theme.bgHover,
        borderRadius: BorderRadius.circular(K.radiusPill),
      ),
      child: Text(
        '$count',
        style: AppText.figure.copyWith(color: theme.textTertiary),
      ),
    );
  }
}
