import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/dead_player_settings.dart';
import '../../../../../common/app_dropdown.dart';
import '../../../../../common/setting_row.dart';
import '../../voice_audio/volume_row.dart';

/// Normal, Lower or Mute for a CS2 death (#27), with how far to lower under
/// it while Lower is picked.
class DeadChoice extends StatelessWidget {
  final String title;
  final String description;
  final List<DeadHearing> choices;
  final DeadHearing value;
  final int percent;
  final ValueChanged<DeadHearing> onChanged;
  final ValueChanged<int> onPercent;

  const DeadChoice({
    super.key,
    required this.title,
    required this.description,
    required this.choices,
    required this.value,
    required this.percent,
    required this.onChanged,
    required this.onPercent,
  });

  static String labelOf(DeadHearing hearing) => switch (hearing) {
    DeadHearing.normal => 'Normal',
    DeadHearing.lower => 'Lower',
    DeadHearing.mute => 'Mute',
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingRow(
          title: title,
          description: description,
          control: SizedBox(
            width: 150,
            child: AppDropdown<DeadHearing>(
              value: value,
              options: [
                for (final choice in choices)
                  AppDropdownOption(value: choice, label: labelOf(choice)),
              ],
              onChanged: onChanged,
            ),
          ),
        ),
        if (value == DeadHearing.lower) ...[
          const SizedBox(height: 8),
          VolumeRow(
            value: percent / 100,
            max: 1.0,
            onChanged: (volume) => onPercent(
              DeadPlayerSettings.clampPercent((volume * 100).round()),
            ),
          ),
        ],
      ],
    );
  }
}
