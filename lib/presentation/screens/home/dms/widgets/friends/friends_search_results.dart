import 'package:material_ui/material_ui.dart';

import '../friend_search/friend_search_results.dart';
import 'friends_list.dart';

/// The All tab while its search holds a question: the same rows as the tab,
/// for the friends that match.
class FriendsSearchResults extends StatelessWidget {
  const FriendsSearchResults({super.key});

  @override
  Widget build(BuildContext context) {
    return FriendSearchResults(
      padding: const EdgeInsets.only(top: 6, bottom: 24),
      rows: (context, friends) => [
        for (final friend in friends) FriendsList.rowFor(context, friend),
      ],
    );
  }
}
