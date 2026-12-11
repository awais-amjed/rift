import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/search_level.dart';
import '../../../../../../logic/services/search/search_index.dart';
import '../../../../../common/app_dropdown.dart';
import '../../../../../common/setting_row.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../search_estimate.dart';

/// How much of each conversation search keeps, each choice with the space
/// it would take ([SearchEstimate]).
class SearchLevelRow extends StatelessWidget {
  final SearchLevel level;
  final SearchStats stats;
  final ValueChanged<SearchLevel> onChanged;

  const SearchLevelRow({
    super.key,
    required this.level,
    required this.stats,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return SettingRow(
      title: 'Messages kept',
      description: 'Per conversation, newest first.',
      control: SizedBox(
        width: 280,
        child: AppDropdown<SearchLevel>(
          value: level,
          options: [
            for (final choice in [
              SearchLevel.fifty,
              SearchLevel.newest(1000),
              SearchLevel.newest(2000),
              const SearchLevel.everything(),
            ])
              AppDropdownOption(
                value: choice,
                label: choice.label,
                trailing: switch (SearchEstimate.label(choice, stats)) {
                  final note? => Text(
                    note,
                    style: AppText.secondary.copyWith(
                      color: theme.textQuaternary,
                    ),
                  ),
                  null => null,
                },
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
