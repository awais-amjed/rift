import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/context_menu/context_menu_overlay.dart';
import '../../../../../common/context_menu/context_menu_panel.dart';
import '../../../../../theme/theme_context.dart';
import 'friend_menu_item.dart';
import 'friend_row_action.dart';

/// The ⋯ at the end of a friend's row, holding what is kept off it: removing
/// the friend, blocking them. A menu at the button on a desktop, a sheet on
/// a phone (`ContextMenuOverlay`).
class FriendMoreButton extends StatefulWidget {
  final List<FriendRowAction> actions;

  const FriendMoreButton({super.key, required this.actions});

  @override
  State<FriendMoreButton> createState() => _FriendMoreButtonState();
}

class _FriendMoreButtonState extends State<FriendMoreButton> {
  final ContextMenuOverlay _menu = ContextMenuOverlay();

  @override
  void dispose() {
    _menu.dismiss();
    super.dispose();
  }

  void _open() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    _menu.show(
      context,
      ContextMenuPanel(
        children: [
          for (final action in widget.actions) FriendMenuItem(action: action),
        ],
      ),
      box.localToGlobal(box.size.bottomLeft(Offset.zero)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return SizedBox.square(
      dimension: K.compactControlHeight,
      child: IconButton(
        tooltip: 'More',
        padding: EdgeInsets.zero,
        onPressed: _open,
        icon: Icon(
          Icons.more_horiz_rounded,
          size: K.iconInline,
          color: theme.textSecondary,
        ),
      ),
    );
  }
}
