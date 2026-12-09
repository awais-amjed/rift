import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/enums/home_surface.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../dms/widgets/central_dm_list_panel.dart';
import '../../profile/user_dock/user_dock.dart';
import '../../profile/user_dock/widgets/dock_game_card.dart';
import '../../servers/server_rail/server_rail.dart';
import 'floating_dock.dart';
import 'server_nav_column.dart';

/// The main content of the sidebar.
///
/// The column beside the rail is a list of *whatever tier the rail has
/// selected*: a server's channels, or — with Home picked — your central
/// conversations. The rail and the user dock frame both, because those two
/// belong to you rather than to either tier.
class SidebarContent extends StatelessWidget {
  final double topPadding;

  const SidebarContent({super.key, this.topPadding = 0});

  @override
  Widget build(BuildContext context) {
    // The panel's background, border and rounding belong to [AppPanel], which
    // wraps this in both modes — this widget is only the contents.
    return Row(
      children: [
        ServerRail(topPadding: topPadding),
        Expanded(
          child: BlocBuilder<AppCubit, AppState>(
            buildWhen: (a, b) => a.surface != b.surface,
            builder: (context, appState) {
              return Column(
                children: [
                  SizedBox(height: topPadding),
                  Expanded(
                    // Floating over the list's foot rather than in a strip of
                    // its own, which cut the last row off above it. The call,
                    // whichever kind, rides on top of the dock, and the game
                    // being played on a card above that (#26).
                    child: FloatingDock(
                      body: appState.surface == HomeSurface.centralDms
                          ? const CentralDmListPanel()
                          : const ServerNavColumn(),
                      dock: const Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [DockGameCard(), UserDock(showCall: true)],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
