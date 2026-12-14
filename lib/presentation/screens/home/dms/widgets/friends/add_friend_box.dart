import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'add_friend_field.dart';

/// The box Add friend opens over the list: a heading and the handle field.
/// Shut by default, since adding somebody new is rarer than reaching
/// somebody you have.
class AddFriendBox extends StatelessWidget {
  const AddFriendBox({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.bgTertiary,
        borderRadius: BorderRadius.circular(K.radiusCard),
        border: Border.all(color: theme.borderPrimary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          Text(
            'Add a friend',
            style: AppText.strong.copyWith(color: theme.textPrimary),
          ),
          const AddFriendField(autofocus: true),
        ],
      ),
    );
  }
}
