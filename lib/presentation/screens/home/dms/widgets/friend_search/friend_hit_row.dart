import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/friend.dart';
import '../../../../../../data/constants.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';

/// One friend found by the sidebar's search. The whole row opens the chat,
/// and says so at its end, since the row of a list beside conversations
/// could as well have opened a profile.
class FriendHitRow extends StatelessWidget {
  final Friend friend;
  final VoidCallback onTap;

  const FriendHitRow({super.key, required this.friend, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: radius,
        hoverColor: theme.bgHover,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            spacing: 9,
            children: [
              SquircleAvatar(name: friend.handle, seed: friend.id, size: 26),
              Expanded(
                child: Text(
                  '@${friend.handle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.row.copyWith(color: theme.textPrimary),
                ),
              ),
              Text(
                'Message',
                style: AppText.label.copyWith(color: theme.accentBright),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
