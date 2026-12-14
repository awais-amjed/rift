import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/dm_conversation.dart';
import '../../../../../../data/classes/friend.dart';
import '../../../../../../data/enums/friendship_state.dart';
import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../../logic/cubits/friend_search/friend_search_cubit.dart';
import '../../../channels/channel_list/widgets/section_header.dart';
import '../../open_central_conversation.dart';
import 'friend_hit_row.dart';
import 'friend_search_results.dart';

/// What "Find a friend or chat" finds, in the Rift DMs column: your friends
/// that match, under the chats it finds with people who are not friends any
/// more, which the friends search cannot.
class RiftDmsSearchResults extends StatelessWidget {
  /// After a result is opened, so the column goes back to how it was, with
  /// that conversation in it.
  final VoidCallback onOpened;

  const RiftDmsSearchResults({super.key, required this.onOpened});

  @override
  Widget build(BuildContext context) {
    final query = context.select<FriendSearchCubit, String>(
      (c) => c.state.query,
    );
    final chats = chatsMatching(context.watch<CentralDmCubit>().state, query);
    void open(DmConversation conversation) {
      unawaited(openCentralConversation(context, conversation));
      onOpened();
    }

    return FriendSearchResults(
      heading: 'Friends',
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      leading: [
        if (chats.isNotEmpty) const SectionHeader(label: 'Chats'),
        for (final chat in chats)
          FriendHitRow(
            friend: Friend.fromConversation(chat, FriendshipState.none),
            onTap: () => open(chat),
          ),
      ],
      rows: (context, friends) => [
        for (final friend in friends)
          FriendHitRow(
            friend: friend,
            onTap: () => open(friend.toConversation()),
          ),
      ],
    );
  }

  /// The loaded conversations whose handle holds [query], matched as
  /// central's `search_friends` matches it, less those with a friend: the
  /// friends search finds them, and once is enough.
  static List<DmConversation> chatsMatching(
    CentralDmState state,
    String query,
  ) {
    final q = query.trim().replaceFirst(RegExp('^@'), '').toLowerCase();
    if (q.isEmpty) return const [];
    return [
      for (final chat in state.conversations)
        if (chat.peerName.toLowerCase().contains(q) &&
            (chat.state ?? state.stateFor(chat.peerId)) !=
                FriendshipState.friends)
          chat,
    ];
  }
}
