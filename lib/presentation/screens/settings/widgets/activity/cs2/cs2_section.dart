import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/dead_player_settings.dart';
import '../../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../../section_title.dart';
import 'cs2_report_toggle.dart';
import 'dead_choice.dart';

/// CS2's dead players (#27): whether your Rift tells the call when you die,
/// how dead players sound to you, and what you ask of others while you are
/// dead. Windows and Linux, where CS2 runs.
///
/// The two choices come only with telling the call yourself: you mute or
/// lower others for dying only if they can do the same to you, which
/// `deadVolume` holds to as well.
class Cs2Section extends StatelessWidget {
  const Cs2Section({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.select<AppCubit, DeadPlayerSettings>(
      (app) => app.state.deadPlayers,
    );
    final app = context.read<AppCubit>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionTitle(label: 'Counter-Strike 2'),
        const SizedBox(height: 12),
        const Cs2ReportToggle(),
        if (settings.report) ...[
          const SizedBox(height: 14),
          DeadChoice(
            title: 'When a player is dead',
            // Whether you are dead too only your own report can say: without
            // it the dead stay lowered for you after you die (`deadVolume`).
            description:
                'Only for players who have this on too. Dead players still '
                'hear each other.',
            choices: DeadHearing.values,
            value: settings.hearing,
            percent: settings.hearingPercent,
            onChanged: (hearing) =>
                app.setDeadPlayers(settings.copyWith(hearing: hearing)),
            onPercent: (percent) =>
                app.setDeadPlayers(settings.copyWith(hearingPercent: percent)),
          ),
          // Its own line, as it is about somewhere else: the menu offers it
          // only for a player whose Rift tells the call (`reportsCs2`).
          const SizedBox(height: 12),
          Divider(height: 1, color: context.theme.borderPrimary),
          const SizedBox(height: 10),
          Text(
            'To set it for one person, right-click them in a call.',
            style: AppText.secondary.copyWith(
              height: 1.4,
              color: context.theme.textTertiary,
            ),
          ),
          const SizedBox(height: 14),
          DeadChoice(
            title: "When I'm dead",
            description: 'How players still alive hear me.',
            choices: DeadHearing.values,
            value: settings.mine,
            percent: settings.lowerMinePercent,
            onChanged: (mine) =>
                app.setDeadPlayers(settings.copyWith(mine: mine)),
            onPercent: (percent) => app.setDeadPlayers(
              settings.copyWith(lowerMinePercent: percent),
            ),
          ),
        ],
      ],
    );
  }
}
