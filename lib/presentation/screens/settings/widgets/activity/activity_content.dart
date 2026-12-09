import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/services/cs2/cs2_config.dart';
import '../../../../../logic/services/running_games.dart';
import '../section_divider.dart';
import '../section_title.dart';
import '../setting_toggle_row.dart';
import 'cs2/cs2_section.dart';
import 'playing_servers/playing_servers.dart';

/// Settings' Activity tab: whether others see the game you play, and on
/// which servers (#25), and CS2's dead players (#27). What a share shows
/// (#24) is always told to the call, which sees the share itself anyway.
///
/// CS2 stands apart from "Show what I'm playing": somebody can tell the call
/// when they die without showing their games to every server.
class ActivityContent extends StatelessWidget {
  const ActivityContent({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppCubit>();
    final showPlaying = context.select<AppCubit, bool>(
      (c) => c.state.showPlaying,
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
            description: "People in your servers see the game you're playing.",
            value: showPlaying,
            onChanged: app.setShowPlaying,
          ),
          if (showPlaying) ...[
            const SizedBox(height: 10),
            const PlayingServers(),
          ],
        ],
        if (Cs2Config.supported) ...[
          const SectionDivider(),
          const Cs2Section(),
        ],
      ],
    );
  }
}
