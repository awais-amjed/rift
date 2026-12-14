import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/friend.dart';
import '../../../../../../data/classes/friend_buckets.dart';
import '../../../../../../data/classes/paged.dart';
import '../../../../../../data/enums/friendship_state.dart';
import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../common/empty_state.dart';
import '../../../../../common/list_loading_footer.dart';
import '../../../../../common/loading_block.dart';
import '../../../../../common/scroll_lane.dart';
import '../../../channels/channel_list/widgets/section_header.dart';
import '../../../profile/person/show_person_profile.dart';
import '../../open_central_conversation.dart';
import 'friend_actions.dart';
import 'friend_row.dart';
import 'friends_tab_bar.dart';

/// The rows behind one tab of the friends page.
///
/// Pending is the only tab with two halves, and they are labelled rather than
/// merged: "wants to reach you" and "waiting for them" are opposite jobs, and
/// a single list of both would put an action you must take next to one you
/// can only wait on. They are two buckets on the wire for the same reason.
///
/// **The rows arrive when the tab is opened**, and
/// page as it is scrolled. Nothing outside a tab reads its rows any more — the
/// badge and the tab labels come from `friend_counts`, and a conversation's
/// state rides on the conversation row — so there is nothing left that needed
/// them eagerly.
///
/// Built lazily too. It used to be `ListView(children: […])`, which builds
/// every row whether or not it is on screen; a paged list that did that would
/// be paging rows in only to construct them all over again.
class FriendsList extends StatelessWidget {
  final FriendsTab tab;

  const FriendsList({super.key, required this.tab});

  /// How close to the bottom counts as "nearly there" — about three rows.
  static const double _loadMoreSlack = 180;

  List<FriendBucket> get _buckets => tab.buckets;

  @override
  Widget build(BuildContext context) {
    final cubit = context.watch<CentralDmCubit>();
    final buckets = cubit.state.friends;
    final pages = [for (final bucket in _buckets) buckets.pageOf(bucket)];

    // Null is "not fetched yet", which is not the same as "nobody is here" —
    // saying the latter while the first page is in flight tells somebody
    // something untrue about their own account.
    if (pages.any((page) => page == null)) {
      return const LoadingBlock();
    }
    if (pages.every((page) => page!.isEmpty)) return _empty();

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter >= _loadMoreSlack) return false;
        _loadMore(context);
        return false;
      },
      child: _list(context, pages.cast<Paged<Friend>>()),
    );
  }

  /// One heading per non-empty bucket, then its rows. A single-bucket tab
  /// carries no heading: a label over the only list on screen names nothing.
  /// A wide page lays friends out two to a line, as there is little on each.
  Widget _list(BuildContext context, List<Paged<Friend>> pages) {
    final counts = context.read<CentralDmCubit>().state.friends;
    return LayoutBuilder(
      builder: (context, constraints) {
        final rows = <Widget>[];
        for (var i = 0; i < pages.length; i++) {
          if (pages[i].isEmpty) continue;
          if (pages.length > 1) {
            // The count from `friend_counts`, as the tab's is, since the
            // page holds only what has been scrolled to. Left off until it
            // has been read rather than saying nobody is there.
            final bucket = _buckets[i];
            final count = counts.countOf(bucket);
            rows.add(
              SectionHeader(
                label: count > 0
                    ? '${_headingFor(bucket)} · $count'
                    : _headingFor(bucket),
              ),
            );
          }
          final friends = [
            for (final friend in pages[i].items) rowFor(context, friend),
          ];
          rows.addAll(
            tab == FriendsTab.friends
                ? pairUp(friends, constraints.maxWidth)
                : friends,
          );
        }
        if (pages.any((page) => page.hasMore)) {
          rows.add(ListLoadingFooter(onShown: () => _loadMore(context)));
        }

        return ScrollLane(
          builder: (_, scroll, lane) => ListView.builder(
            controller: scroll,
            padding: ScrollLane.pad(
              const EdgeInsets.only(top: 6, bottom: 24),
              lane,
            ),
            itemCount: rows.length,
            itemBuilder: (context, index) => rows[index],
          ),
        );
      },
    );
  }

  /// Wider than this, friends go two to a line.
  static const double pairsFrom = 640;

  /// [rows] two to a line once [width] allows it.
  static List<Widget> pairUp(List<Widget> rows, double width) {
    if (width < pairsFrom) return rows;
    return [
      for (var i = 0; i < rows.length; i += 2)
        Row(
          spacing: 10,
          children: [
            Expanded(child: rows[i]),
            Expanded(
              child: i + 1 < rows.length ? rows[i + 1] : const SizedBox(),
            ),
          ],
        ),
    ];
  }

  /// The next page of every list on this tab that has one.
  void _loadMore(BuildContext context) {
    final cubit = context.read<CentralDmCubit>();
    for (final bucket in _buckets) {
      if (cubit.state.friends.pageOf(bucket)?.hasMore ?? false) {
        unawaited(cubit.loadMoreFriends(bucket));
      }
    }
  }

  String _headingFor(FriendBucket bucket) => switch (bucket) {
    FriendBucket.incoming => 'Waiting for you',
    FriendBucket.outgoing => 'Sent by you',
    FriendBucket.friends => 'Friends',
    FriendBucket.blocked => 'Blocked',
  };

  /// One person's row, the same on the tab and in the search over it.
  static Widget rowFor(BuildContext context, Friend friend) {
    // Somebody you have blocked leads nowhere. Everyone else does, an
    // unanswered request included: there is nothing new to read there, but
    // an older conversation with the same person might be worth re-reading
    // before deciding.
    final open = friend.state == FriendshipState.blocked
        ? null
        : () => openCentralConversation(context, friend.toConversation());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: FriendRow(
        friend: friend,
        note: FriendActions.noteFor(friend.state),
        actions: FriendActions.forFriend(context, friend),
        onTap: open,
        onMessage: friend.state == FriendshipState.friends ? open : null,
        onOpenProfile: () =>
            unawaited(showCentralProfile(context, friend: friend)),
      ),
    );
  }

  /// Each tab is empty for a different reason, so each says its own thing.
  /// The friends one is the only one that asks for something, because it is
  /// the only tab you can put a row in directly — pending and blocked fill up
  /// as a side effect of what happens elsewhere.
  Widget _empty() => switch (tab) {
    FriendsTab.friends => const EmptyState(
      icon: Icons.person_add_alt_1_rounded,
      title: 'No friends yet',
      message:
          'Press Add friend and type their full handle. They have to accept '
          'before either of you can send anything.',
    ),
    FriendsTab.pending => const EmptyState(
      icon: Icons.hourglass_empty_rounded,
      title: 'No requests',
      message:
          'Requests waiting on you, and the ones you are waiting on, both '
          'show up here.',
    ),
    FriendsTab.blocked => const EmptyState(
      icon: Icons.block_rounded,
      title: 'Nobody blocked',
      message:
          'Block someone and they land here. They cannot reach you or find '
          'you by handle until you undo it.',
    ),
  };
}
