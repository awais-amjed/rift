import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/server.dart';
import '../../../../../../data/constants.dart';
import '../../../../../common/server_icon.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// A server in "Add a server"'s results.
class PlayingServerResult extends StatelessWidget {
  final Server server;
  final VoidCallback onTap;

  const PlayingServerResult({
    super.key,
    required this.server,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);
    // The results' panel paints its own fill above the overlay's Material,
    // so the ink needs one of its own, as SearchResultRow has.
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        onTap: onTap,
        borderRadius: radius,
        hoverColor: theme.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            spacing: 10,
            children: [
              ServerIcon(
                supabaseUrl: server.supabaseUrl,
                serverId: server.id,
                name: server.name,
                iconPath: server.iconPath,
                size: K.serverIconResult,
              ),
              Expanded(
                child: Text(
                  server.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.row.copyWith(color: theme.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
