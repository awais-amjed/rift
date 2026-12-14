import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/friend_search/friend_search_cubit.dart';
import 'friends_list.dart';
import 'friends_search_field.dart';
import 'friends_search_results.dart';
import 'friends_tab_bar.dart';

/// The All tab: your friends, and the search over them.
///
/// The search outlives the tab — its cubit is the page's — so the box is
/// drawn whenever a search is held, even once the last friend is gone:
/// a list narrowed by words nobody can see, with no cross to undo them, was
/// the only way it could look otherwise.
class FriendsAllTab extends StatelessWidget {
  /// How many friends there are, from the counts that arrive with the account.
  final int count;

  const FriendsAllTab({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    final searching = context.select<FriendSearchCubit, bool>(
      (c) => c.state.searching,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Nobody to search among until there is somebody.
        if (count > 0 || searching) FriendsSearchField(count: count),
        Expanded(
          child: searching
              ? const FriendsSearchResults()
              : const FriendsList(tab: FriendsTab.friends),
        ),
      ],
    );
  }
}
