import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/dead_player_settings.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../common/chip_selector.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../../../settings/widgets/activity/cs2/dead_choice.dart';
import '../../../settings/widgets/voice_audio/volume_row.dart';

/// What to do with one person while they are dead in CS2 (#27), apart from
/// Settings' choice for everyone: Default (that choice), Normal, Lower or
/// Mute. In their profile; the right-click menu has it as a submenu
/// (`PersonDeadHearingMenu`).
///
/// Shown only while this computer tells the call when you die: you mute
/// others for dying only if they can do the same to you.
class PersonDeadHearingControl extends StatelessWidget {
  final String userId;

  const PersonDeadHearingControl({super.key, required this.userId});

  static const _choices = DeadHearing.values;

  /// Keeps [hearing] for [userId], or forgets them for Default (null),
  /// carrying over the percent they had.
  static void pick(AppCubit app, String userId, DeadHearing? hearing) {
    final settings = app.state.deadPlayers;
    final percent = settings.hearingFor(userId).percent;
    app.setDeadHearingFor(
      userId,
      hearing == null
          ? null
          : PersonDeadHearing(hearing: hearing, percent: percent),
    );
  }

  /// Lower, to [volume] (0–1) as the slider reads.
  static void lowerTo(AppCubit app, String userId, double volume) =>
      app.setDeadHearingFor(
        userId,
        PersonDeadHearing(
          hearing: DeadHearing.lower,
          percent: DeadPlayerSettings.clampPercent((volume * 100).round()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final settings = context.select<AppCubit, DeadPlayerSettings>(
      (app) => app.state.deadPlayers,
    );
    if (!settings.report) return const SizedBox.shrink();
    final theme = context.theme;
    final app = context.read<AppCubit>();
    final choice = settings.choiceFor(userId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'When dead in CS2',
          style: AppText.row.copyWith(color: theme.textSecondary),
        ),
        Text(
          'Only while you play CS2, and only if they have "Know when '
          'players die" on too. '
          'Default follows Settings.',
          style: AppText.secondary.copyWith(color: theme.textTertiary),
        ),
        const SizedBox(height: 8),
        ChipSelector(
          options: [
            'Default',
            for (final hearing in _choices) DeadChoice.labelOf(hearing),
          ],
          selectedIndex: choice == null
              ? 0
              : _choices.indexOf(choice.hearing) + 1,
          onSelected: (index) =>
              pick(app, userId, index == 0 ? null : _choices[index - 1]),
        ),
        if (choice?.hearing == DeadHearing.lower) ...[
          const SizedBox(height: 8),
          VolumeRow(
            value: choice!.percent / 100,
            max: 1.0,
            onChanged: (volume) => lowerTo(app, userId, volume),
          ),
        ],
      ],
    );
  }
}
