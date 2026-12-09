import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/server.dart';
import '../../../../../../data/constants.dart';
import '../../../../../../data/enums/playing_reach.dart';
import '../../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../../common/app_dropdown.dart';
import '../../../../../common/search_dropdown_field.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'playing_server_chip.dart';
import 'playing_server_result.dart';

/// Under "Show what I'm playing": which servers see it (#25). All of them,
/// all but the ones picked, or only those; the picks are chips, and a server
/// is added from a search, so a long server list never becomes a long page.
class PlayingServers extends StatelessWidget {
  const PlayingServers({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppCubit>();
    final reach = context.select<AppCubit, PlayingReach>(
      (c) => c.state.playingReach,
    );
    final picked = context.select<AppCubit, List<String>>(
      (c) => c.state.playingPicked,
    );
    final servers = context.select<ServerCubit, List<Server>>(
      (c) => c.state.servers,
    );
    final pickedServers = [
      for (final server in servers)
        if (picked.contains(server.id)) server,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Show on',
                style: AppText.row.copyWith(color: context.theme.textSecondary),
              ),
            ),
            SizedBox(
              width: K.playingReachWidth,
              child: AppDropdown<PlayingReach>(
                value: reach,
                options: [
                  for (final option in PlayingReach.values)
                    AppDropdownOption(value: option, label: option.label),
                ],
                onChanged: app.setPlayingReach,
              ),
            ),
          ],
        ),
        if (reach != PlayingReach.all) ...[
          if (pickedServers.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final server in pickedServers)
                  PlayingServerChip(
                    server: server,
                    onRemove: () =>
                        app.pickPlayingServer(server.id, picked: false),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          SearchDropdownField<Server>(
            hintText: 'Add a server',
            emptyMessage: 'No servers left to add.',
            openOnFocus: true,
            onSearch: (query) async {
              final words = query.trim().toLowerCase();
              final now = context.read<AppCubit>().state.playingPicked;
              return [
                for (final server in context.read<ServerCubit>().state.servers)
                  if (!now.contains(server.id) &&
                      server.name.toLowerCase().contains(words))
                    server,
              ];
            },
            itemBuilder: (context, server, dismiss) => PlayingServerResult(
              server: server,
              onTap: () {
                app.pickPlayingServer(server.id, picked: true);
                dismiss();
              },
            ),
          ),
        ],
      ],
    );
  }
}
