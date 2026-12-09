import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/server.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../common/app_switch.dart';
import '../../../../common/server_icon.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// Under "Show what I'm playing": a switch for each server, so a person can
/// leave some out (#25). A server joined later is shown it until left out
/// here ([AppState.playingHiddenOn]).
class PlayingServers extends StatelessWidget {
  const PlayingServers({super.key});

  @override
  Widget build(BuildContext context) {
    final servers = context.select<ServerCubit, List<Server>>(
      (c) => c.state.servers,
    );
    if (servers.isEmpty) return const SizedBox.shrink();
    final theme = context.theme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: theme.bgTertiary,
        borderRadius: BorderRadius.circular(K.radiusCard),
      ),
      child: Column(
        children: [for (final server in servers) _ServerRow(server: server)],
      ),
    );
  }
}

class _ServerRow extends StatelessWidget {
  final Server server;

  const _ServerRow({required this.server});

  @override
  Widget build(BuildContext context) {
    final shown = context.select<AppCubit, bool>(
      (c) => !c.state.playingHiddenOn.contains(server.id),
    );
    return Padding(
      key: ValueKey('playing-on-${server.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        spacing: 10,
        children: [
          ServerIcon(
            supabaseUrl: server.supabaseUrl,
            serverId: server.id,
            name: server.name,
            iconPath: server.iconPath,
            size: K.serverIconSetting,
          ),
          Expanded(
            child: Text(
              server.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.row.copyWith(color: context.theme.textPrimary),
            ),
          ),
          AppSwitch(
            value: shown,
            onChanged: (on) =>
                context.read<AppCubit>().setPlayingOn(server.id, on),
          ),
        ],
      ),
    );
  }
}
