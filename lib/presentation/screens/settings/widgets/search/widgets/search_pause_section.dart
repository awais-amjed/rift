import 'package:material_ui/material_ui.dart';

import '../../section_title.dart';
import '../../setting_toggle_row.dart';

/// What search's background download waits out, as the person chooses
/// (`BackfillHolds`): a call (off by default), a game, and on a phone mobile
/// data. A low battery always pauses it and is not offered.
class SearchPauseSection extends StatelessWidget {
  final bool calls;
  final bool games;
  final bool mobileData;

  /// Mobile data is offered only where it is read: a phone.
  final bool isPhone;
  final void Function({bool? calls, bool? games, bool? mobileData}) onChanged;

  const SearchPauseSection({
    super.key,
    required this.calls,
    required this.games,
    required this.mobileData,
    required this.isPhone,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle(label: 'Pause the download'),
        const SizedBox(height: 12),
        SettingToggleRow(
          title: 'During calls',
          description: 'Best for a slow connection.',
          value: calls,
          onChanged: (v) => onChanged(calls: v),
        ),
        const SizedBox(height: 16),
        SettingToggleRow(
          title: 'While a game runs',
          description: 'Best for smooth games.',
          value: games,
          onChanged: (v) => onChanged(games: v),
        ),
        if (isPhone) ...[
          const SizedBox(height: 16),
          SettingToggleRow(
            title: 'On mobile data',
            description: 'Best for saving data.',
            value: mobileData,
            onChanged: (v) => onChanged(mobileData: v),
          ),
        ],
      ],
    );
  }
}
