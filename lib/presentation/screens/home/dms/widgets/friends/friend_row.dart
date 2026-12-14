import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/friend.dart';
import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'friend_action_button.dart';
import 'friend_more_button.dart';
import 'friend_row_action.dart';

/// One person in the friends page: who they are, where things stand, and what
/// can be done about it.
///
/// The same row for all four lists. What differs between a friend, a request
/// and a block is [note] and [actions], and passing those in is what keeps
/// this from becoming a switch over the state with four layouts inside it.
class FriendRow extends StatelessWidget {
  final Friend friend;

  /// The quiet second line — "Sent you a message request", "Waiting for them".
  /// Null for a friend, where the handle says everything there is to say.
  final String? note;

  final List<FriendRowAction> actions;

  /// Opens the conversation. Null for rows that do not lead anywhere: you
  /// cannot type at somebody you have blocked.
  final VoidCallback? onTap;

  /// A Message button on the row, for a friend: the row opens the chat too,
  /// but a row of words with no button read as a list to look at.
  final VoidCallback? onMessage;

  /// Opens their profile — from the picture, not the row.
  ///
  /// The row already means "talk to them", which is the thing people came to
  /// this page to do; taking that over would cost a press to gain one. The
  /// avatar is where Discord puts it and the only part of the row that is
  /// about the person rather than the conversation. It is also the only way
  /// in on a blocked or pending row, where [onTap] is null.
  final VoidCallback? onOpenProfile;

  const FriendRow({
    super.key,
    required this.friend,
    this.note,
    this.actions = const [],
    this.onTap,
    this.onMessage,
    this.onOpenProfile,
  });

  Widget _avatar() {
    final avatar = SquircleAvatar(
      name: friend.handle,
      seed: friend.id,
      size: 34,
    );
    final open = onOpenProfile;
    if (open == null) return avatar;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: open, child: avatar),
    );
  }

  /// Message first, then each action in words where it has some, an icon
  /// where it has not, and the ⋯ for the rest.
  List<Widget> _trailing(BuildContext context) {
    final onMessage = this.onMessage;
    final more = [
      for (final a in actions)
        if (a.inMore) a,
    ];
    Widget button(String label, VoidCallback onTap, {bool primary = false}) =>
        AppButton(
          label: label,
          height: K.compactControlHeight,
          variant: primary
              ? AppButtonVariant.primary
              : AppButtonVariant.secondary,
          onPressed: onTap,
        );
    return [
      if (onMessage != null) button('Message', onMessage),
      for (final action in actions)
        if (!action.inMore)
          action.label == null
              ? FriendActionButton(action: action)
              : button(action.label!, action.onTap, primary: action.isPrimary),
      if (more.isNotEmpty) FriendMoreButton(actions: more),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);

    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: radius,
        hoverColor: themeState.bgHover,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            spacing: 8,
            children: [
              _avatar(),
              const SizedBox(width: 3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '@${friend.handle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.row.copyWith(
                        color: themeState.textPrimary,
                      ),
                    ),
                    if (note != null)
                      Text(
                        note!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.secondary.copyWith(
                          color: themeState.textTertiary,
                        ),
                      ),
                  ],
                ),
              ),
              ..._trailing(context),
            ],
          ),
        ),
      ),
    );
  }
}
