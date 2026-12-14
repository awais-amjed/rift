import 'package:material_ui/material_ui.dart';

import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'friends_list.dart';
import 'friends_tab_bar.dart';

/// The Blocked tab: the people you blocked, under a line on what that does.
class FriendsBlockedTab extends StatelessWidget {
  const FriendsBlockedTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'People you block can\'t send you requests or messages. They '
          'aren\'t told.',
          style: AppText.secondary.copyWith(color: context.theme.textTertiary),
        ),
        const Expanded(child: FriendsList(tab: FriendsTab.blocked)),
      ],
    );
  }
}
