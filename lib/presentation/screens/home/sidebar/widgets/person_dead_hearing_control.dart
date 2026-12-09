import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/dead_player_settings.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../common/chip_selector.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../../../settings/widgets/voice_audio/cs2/dead_choice.dart';
import '../../../settings/widgets/voice_audio/volume_row.dart';

/// What to do with one person while they are dead in CS2 (#27), apart from
/// Settings' choice for everyone: Default (that choice), Normal, Lower or
/// Mute. In their right-click menu ([compact]) and their profile.
///
/// Shown only once CS2 is set up on this computer: anyone who does not play
/// it has no use for it, and the menu stays as short as it was.
class PersonDeadHearingControl extends StatelessWidget {
  final String userId;
  final bool compact;

  const PersonDeadHearingControl({
    super.key,
    required this.userId,
    this.compact = true,
  });

  static const _choices = DeadHearing.values;

  @override
  Widget build(BuildContext context) {
    final settings = context.select<AppCubit, DeadPlayerSettings>(
      (app) => app.state.deadPlayers,
    );
    if (!settings.report) return const SizedBox.shrink();
    final theme = context.theme;
    final app = context.read<AppCubit>();
    final choice = settings.choiceFor(userId);
    final percent = (choice ?? settings.hearingFor(userId)).percent;

    final control = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        // Pills sized to their words: four equal segments do not fit the
        // menu's width, and one to a row made it twice as tall.
        ChipSelector(
          options: [
            'Default',
            for (final hearing in _choices) DeadChoice.labelOf(hearing),
          ],
          selectedIndex: choice == null
              ? 0
              : _choices.indexOf(choice.hearing) + 1,
          onSelected: (index) => app.setDeadHearingFor(
            userId,
            index == 0
                ? null
                : PersonDeadHearing(
                    hearing: _choices[index - 1],
                    percent: percent,
                  ),
          ),
        ),
        if (choice?.hearing == DeadHearing.lower)
          VolumeRow(
            value: choice!.percent / 100,
            max: 1.0,
            onChanged: (volume) => app.setDeadHearingFor(
              userId,
              PersonDeadHearing(
                hearing: DeadHearing.lower,
                percent: DeadPlayerSettings.clampPercent(
                  (volume * 100).round(),
                ),
              ),
            ),
          ),
      ],
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Text(
              'WHEN DEAD IN CS2',
              style: AppText.sectionLabel.copyWith(color: theme.textTertiary),
            ),
            control,
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'When dead in CS2',
          style: AppText.row.copyWith(color: theme.textSecondary),
        ),
        Text(
          'Default follows Settings.',
          style: AppText.secondary.copyWith(color: theme.textTertiary),
        ),
        const SizedBox(height: 8),
        control,
      ],
    );
  }
}
