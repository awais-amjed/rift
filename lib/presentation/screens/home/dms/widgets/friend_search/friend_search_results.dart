import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/friend.dart';
import '../../../../../../logic/cubits/friend_search/friend_search_cubit.dart';
import '../../../../../common/list_loading_footer.dart';
import '../../../../../common/load_more_retry.dart';
import '../../../../../common/loading_block.dart';
import '../../../../../common/scroll_lane.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../../../channels/channel_list/widgets/section_header.dart';

/// The friends that match what is typed into the nearest [FriendSearchCubit]'s
/// field, drawn by [rows], paging as they are scrolled.
///
/// Each place that searches draws its own row — a compact one in the
/// sidebar, a full one on the friends page — and both say the same thing
/// when nobody matches, since the next step is the same: a friend you do
/// not have yet is added by handle.
class FriendSearchResults extends StatelessWidget {
  static const String noMatch =
      'None of your friends is called that. To add someone new, use '
      'Add friend.';

  /// The lines for the friends found so far, one to a friend.
  final List<Widget> Function(BuildContext context, List<Friend> friends) rows;

  /// A heading over the rows, for a list that sits among others.
  final String? heading;

  /// Drawn above the friends, for what the same words find elsewhere.
  final List<Widget> leading;

  final EdgeInsets padding;

  const FriendSearchResults({
    super.key,
    required this.rows,
    this.heading,
    this.padding = EdgeInsets.zero,
    this.leading = const [],
  });

  /// About three rows from the end.
  static const double _loadMoreSlack = 180;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<FriendSearchCubit>().state;
    final results = state.results;

    if (results == null) {
      if (state.status == FriendSearchStatus.failure) {
        return _line(context, 'Could not search your friends just now.');
      }
      return const LoadingBlock(padding: EdgeInsets.only(top: 16));
    }

    final lines = <Widget>[
      ...leading,
      if (heading != null) SectionHeader(label: heading!),
      if (results.isEmpty) _line(context, noMatch),
      ...rows(context, results.items),
      if (results.hasMore && state.moreFailed)
        LoadMoreRetry(
          onRetry: () => unawaited(
            context.read<FriendSearchCubit>().loadMore(retry: true),
          ),
        )
      else if (results.hasMore)
        ListLoadingFooter(
          onShown: () =>
              unawaited(context.read<FriendSearchCubit>().loadMore()),
        ),
    ];
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < _loadMoreSlack) {
          unawaited(context.read<FriendSearchCubit>().loadMore());
        }
        return false;
      },
      child: ScrollLane(
        builder: (_, scroll, lane) => ListView.builder(
          controller: scroll,
          padding: ScrollLane.pad(padding, lane),
          itemCount: lines.length,
          itemBuilder: (_, index) => lines[index],
        ),
      ),
    );
  }

  Widget _line(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
    child: Text(
      text,
      style: AppText.secondary.copyWith(color: context.theme.textTertiary),
    ),
  );
}
