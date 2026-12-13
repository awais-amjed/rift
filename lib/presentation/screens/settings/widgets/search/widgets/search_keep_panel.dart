import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../theme/theme_context.dart';

/// The bordered panel under [SearchKeepLayout]'s segments, on a wide tab and
/// a phone alike: what [children] there are, a hairline, then the estimate.
/// With Everything there are none, and no hairline.
class SearchKeepPanel extends StatelessWidget {
  final List<Widget> children;
  final Widget estimate;

  const SearchKeepPanel({
    super.key,
    required this.children,
    required this.estimate,
  });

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
