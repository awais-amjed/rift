import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/friend.dart';
import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'friend_action_button.dart';
import 'friend_row_action.dart';

/// One person in the friends page: who they are, where things stand, and what
/// can be done about it.
///
/// The same row for all four lists. What differs between a friend, a request
/// and a block is [note] and [actions], and passing those in is what keeps
/// this from becoming a switch over the state with four layouts inside it.
class FriendRow extends StatelessWidget {
  /// Narrower than this, buttons with words go under the handle. Beside it,
  /// Accept and Decline left a phone's row a few letters of the handle, and
  /// the handle is all there is to decide a request by.
  static const double buttonsBesideFrom = 420;

  /// Where the text starts: the avatar and the gaps after it, so the
  /// buttons under the handle line up with it.
  static const double _textInset = 34 + 3 + 8 * 2;

  final Friend friend;

  /// The quiet second line — "Sent you a message request", "Waiting for them".
  /// Null for a friend, where the handle says everything there is to say.
  final String? note;

  final List<FriendRowAction> actions;

  /// Opens the conversation. Null for rows that do not lead anywhere: you
  /// cannot type at somebody you have blocked.
  final VoidCallback? onTap;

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

  /// An action without words, as an icon. A friend's Remove friend and Block
  /// are icons on the row itself: the row opens the chat, and both ask
  /// before they do anything.
  static bool _isIcon(FriendRowAction action) => action.label == null;

  Widget _button(FriendRowAction action) => _isIcon(action)
      ? FriendActionButton(action: action)
      : AppButton(
          label: action.label!,
          height: K.compactControlHeight,
          variant: action.isPrimary
              ? AppButtonVariant.primary
              : AppButtonVariant.secondary,
          onPressed: action.onTap,
        );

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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final under =
                  constraints.maxWidth < buttonsBesideFrom &&
                  actions.any((a) => !_isIcon(a));
              final line = Row(
                spacing: 8,
                children: [
                  _avatar(),
                  const SizedBox(width: 3),
                  Expanded(
                    child: _Who(handle: friend.handle, note: note),
                  ),
                  for (final action in actions)
                    if (!under || _isIcon(action)) _button(action),
                ],
              );
              if (!under) return line;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  line,
                  Padding(
                    padding: const EdgeInsets.only(left: _textInset),
                    child: Row(
                      spacing: 8,
                      children: [
                        for (final action in actions)
                          if (!_isIcon(action)) _button(action),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The handle, and the note under it.
class _Who extends StatelessWidget {
  final String handle;
  final String? note;

  const _Who({required this.handle, required this.note});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '@$handle',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.row.copyWith(color: theme.textPrimary),
        ),
        if (note case final note?)
          Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.secondary.copyWith(color: theme.textTertiary),
          ),
      ],
    );
  }
}
