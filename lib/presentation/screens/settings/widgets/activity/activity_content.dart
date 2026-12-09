import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/services/cs2/cs2_config.dart';
import '../../../../../logic/services/running_games.dart';
import '../section_divider.dart';
import '../section_title.dart';
import '../setting_toggle_row.dart';
import 'cs2/cs2_section.dart';

/// Settings' Activity tab: what others see of what you do — the game you
/// play (#25), what your share shows (#24) — and CS2's dead players (#27).
///
/// CS2 stands apart from "Show what I'm playing": somebody can tell the call
/// when they die without showing their games to every server.
class ActivityContent extends StatelessWidget {
  const ActivityContent({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppCubit>();
    final showWhatIShare = context.select<AppCubit, bool>(
      (c) => c.state.screenShareSettings.showWhatIShare,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle(label: 'What others see'),
        const SizedBox(height: 12),
        // Only where Rift can tell a game is running (#23).
        if (RunningGames.supported) ...[
          SettingToggleRow(
            title: "Show what I'm playing",
            description:
                'Shown to members of your servers. The servers can see it too.',
            value: context.select<AppCubit, bool>((c) => c.state.showPlaying),
            onChanged: app.setShowPlaying,
          ),
          const SizedBox(height: 14),
        ],
        SettingToggleRow(
          title: 'Show what I share',
          description:
              'The app or game you stream, shown to people in the channel.',
          value: showWhatIShare,
          onChanged: (on) => app.setScreenShareSettings(
            app.state.screenShareSettings.copyWith(showWhatIShare: on),
          ),
        ),
        if (Cs2Config.supported) ...[
          const SectionDivider(),
          const Cs2Section(),
        ],
      ],
    );
  }
}
