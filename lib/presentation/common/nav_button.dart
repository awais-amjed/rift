import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../theme/app_text.dart';
import '../theme/theme_context.dart';
import 'selectable_surface.dart';

/// A way into a place of its own, at the top of a sidebar column: an icon, a
/// name and a line saying what is there, on a box of its own. A server's
/// Inbox and Rift DMs' Friends.
///
/// A button rather than one more row: as a row the size of a channel's, the
/// way into a server's DMs read as part of the list and was easy to miss
/// (owner, Dec 3), and Friends as a [NavRow] looked out of place beside the
/// Inbox (owner, Dec 14).
class NavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  /// At the end of the box: an unread count.
  final Widget? trailing;

  const NavButton({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return SelectableSurface(
      selected: selected,
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.radiusRow),
      padding: const EdgeInsets.fromLTRB(11, 8, 10, 8),
      child: Row(
        spacing: 10,
        children: [
          Icon(icon, size: K.iconButton),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // Bright at rest, where a row's label is quiet: it is a
                  // button, and the count says the rest.
                  style: AppText.row.copyWith(
                    color: selected
                        ? theme.channelActiveText
                        : theme.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.meta.copyWith(color: theme.textTertiary),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
