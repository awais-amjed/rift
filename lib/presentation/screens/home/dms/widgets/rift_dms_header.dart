import 'package:material_ui/material_ui.dart';

import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// What the central column is, in its own words, where a server's name
/// would be.
///
/// It said "Direct messages" over your handle with a pencil beside it, which
/// read as either a setting or a stray label. Server DMs are direct messages
/// too, so the title names the tier, and the line under it says what sets it
/// apart: the same chats whichever server you are on. Your account is on the
/// Friends page (`CentralAccountBanner`): as a bar at the column's foot it sat
/// on the dock, and as this title it crowded out what the column is.
class RiftDmsHeader extends StatelessWidget {
  const RiftDmsHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 1,
        children: [
          Text(
            'Rift DMs',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.panelTitle.copyWith(color: theme.textPrimary),
          ),
          Text(
            'Private chats with friends, across every server',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppText.label.copyWith(
              fontWeight: FontWeight.w400,
              color: theme.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
