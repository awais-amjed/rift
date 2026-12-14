import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../theme/theme_context.dart';

/// Add friend, on the Friends page's title line. It opens the box to type a
/// handle into, and while that is open it steps back to secondary, since
/// pressing it again only closes the box.
class AddFriendButton extends StatelessWidget {
  final bool open;
  final VoidCallback onPressed;

  const AddFriendButton({
    super.key,
    required this.open,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return AppButton(
      label: 'Add friend',
      height: K.compactControlHeight,
      variant: open ? AppButtonVariant.secondary : AppButtonVariant.primary,
      icon: Icon(
        Icons.person_add_alt_1_outlined,
        size: K.iconInline,
        color: open ? theme.textSecondary : theme.onPrimary,
      ),
      onPressed: onPressed,
    );
  }
}
