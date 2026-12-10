import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/server.dart';
import '../../../../../../data/constants.dart';
import '../../../../../common/server_icon.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// A server picked under "Show on", with an × to take it off.
class PlayingServerChip extends StatelessWidget {
  final Server server;
  final VoidCallback onRemove;

  const PlayingServerChip({
    super.key,
    required this.server,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
      decoration: BoxDecoration(
        color: theme.bgTertiary,
        borderRadius: BorderRadius.circular(K.radiusPill),
        border: Border.all(color: theme.borderPrimary),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          ServerIcon(
            supabaseUrl: server.supabaseUrl,
            serverId: server.id,
            name: server.name,
            iconPath: server.iconPath,
            size: K.serverIconChip,
          ),
          Flexible(
            child: Text(
              server.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.secondary.copyWith(color: theme.textSecondary),
            ),
          ),
          Tooltip(
            message: 'Remove ${server.name}',
            // Inside the chip's fill, or the ink is drawn under it.
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(K.radiusPill),
              child: InkWell(
                mouseCursor: WidgetStateMouseCursor.clickable,
                onTap: onRemove,
                borderRadius: BorderRadius.circular(K.radiusPill),
                hoverColor: theme.bgHover,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close_rounded,
                    size: K.iconTiny,
                    color: theme.textTertiary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
