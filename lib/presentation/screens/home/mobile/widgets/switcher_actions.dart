import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../responsive/shell_scope.dart';
import '../../../../theme/theme_context.dart';
import '../../sidebar/widgets/sidebar_header.dart';
import 'home_account_button.dart';

/// The buttons at the end of a phone list's top bar: the jump box, and on a
/// server its members.
///
/// The members used to be a chat away: the button lived only in a channel's
/// header, so seeing who is on a server meant opening some channel first.
/// Side by side, as in a chat's header: each is a thumb's whole target
/// already.
class SwitcherActions extends StatelessWidget {
  /// Home is picked: your central conversations, with no members to list.
  final bool onHome;

  /// A server is on screen.
  final bool onServer;

  const SwitcherActions({
    super.key,
    required this.onHome,
    required this.onServer,
  });

  @override
  Widget build(BuildContext context) {
    // With no server and Home not picked there is nothing to jump to, and a
    // search over nothing is a button that only disappoints.
    if (!onHome && !onServer) return const SizedBox.shrink();
    final theme = context.theme;
    Widget button(String tooltip, IconData icon, VoidCallback onPressed) =>
        SizedBox.square(
          dimension: K.touchTargetMin,
          child: IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: Icon(icon, size: K.iconLarge, color: theme.textSecondary),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(
          'Jump to a channel or search',
          Icons.search_rounded,
          () => openQuickSwitcher(context),
        ),
        if (onServer && !onHome)
          button(
            'Show members',
            Icons.people_alt_rounded,
            ShellScope.of(context).toggleMembers,
          ),
        if (onHome) const HomeAccountButton(),
      ],
    );
  }
}
