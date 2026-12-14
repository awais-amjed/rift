import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/enums/home_surface.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/notifications/server_notifications_cubit.dart';
import '../../../../common/nav_button.dart';
import '../../../../common/server_scope.dart';
import '../../../../common/unread_badge.dart';
import 'server_dms_context_menu.dart';

/// The way into this server's DMs, above its channels: its Inbox.
///
/// It sits in the server column rather than on the rail because that is what
/// scopes it: these conversations belong to this server and change when you
/// switch. The rail's Home entry is the other tier — your account's DMs,
/// which follow you everywhere, titled "Direct messages" — so this one is
/// called Inbox, not the same name twice.
///
/// A [NavButton], as Rift DMs' Friends is.
class ServerDmsRow extends StatelessWidget {
  const ServerDmsRow({super.key});

  @override
  Widget build(BuildContext context) {
    // Unread DMs, not a tally of open conversations: the badge used to show how
    // many people you'd ever talked to, which never changed when a message
    // arrived. It counts `notifications` rows now, exactly like a channel tile.
    final serverId = ServerScope.idOf(context);
    final unread = serverId == null
        ? 0
        : context.select<ServerNotificationsCubit, int>(
            (c) => c.state.dmUnreadForServer(serverId),
          );

    return BlocBuilder<AppCubit, AppState>(
      buildWhen: (a, b) => a.surface != b.surface,
      builder: (context, appState) {
        final selected = appState.surface == HomeSurface.serverDms;
        return Padding(
          // No top gap: the jump field above carries the separation in its
          // own bottom padding, and the channel list below sets its
          // distance through the section header's 16px lead-in.
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
          child: ServerDmsContextMenu.wrap(
            context: context,
            child: NavButton(
              icon: Icons.inbox_outlined,
              label: 'Inbox',
              subtitle: 'Direct messages on this server',
              selected: selected,
              onTap: () =>
                  context.read<AppCubit>().setSurface(HomeSurface.serverDms),
              trailing: unread > 0 ? UnreadBadge(count: unread) : null,
            ),
          ),
        );
      },
    );
  }
}
