import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
import '../../../../logic/cubits/message_search/message_search_cubit.dart';
import '../../../../logic/services/search/search_query.dart';
import '../../empty_state.dart';
import '../../loading_block.dart';
import '../../scroll_lane.dart';
import 'search_result_row.dart';

/// The search panel's results: nothing until something is typed, then the
/// hits newest first, the next page asked for as the list nears its end.
class SearchResults extends StatelessWidget {
  /// The conversation the panel was opened in: an old server's "needs an
  /// update" is the reason for nothing found there, and not wider.
  final SearchScope firstScope;
  final String? Function(SearchHit hit) whereOf;
  final void Function(SearchHit hit) onOpen;
  final bool needsUpdate;

  const SearchResults({
    super.key,
    required this.firstScope,
    required this.whereOf,
    required this.onOpen,
    this.needsUpdate = false,
  });

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<MessageSearchCubit, MessageSearchState>(builder: _list);

  Widget _list(BuildContext context, MessageSearchState state) {
    // Nothing typed: the field and the chips are the whole panel.
    if (!state.searching) return const SizedBox.shrink();
    if (state.hits.isEmpty) {
      if (state.loading) return const LoadingBlock(height: 120);
      // A set height: left to fill, it stretched the panel to the foot of
      // the window to say one line.
      return SizedBox(
        height: 200,
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: 'Nothing found',
          message: needsUpdate && state.scope == firstScope
              ? 'This server needs an update for search.'
              : 'Search looks through the messages this device keeps. '
                    'Settings › General can keep more.',
        ),
      );
    }
    // Inside one conversation every result is in it, and saying so on each
    // row is noise; any wider and each row needs its place, the first scope
    // included when search began over a whole server (the quick switcher).
    final wide = state.scope is! ConversationScope;
    final cubit = context.read<MessageSearchCubit>();
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 400) cubit.loadMore();
        return false;
      },
      child: ScrollLane(
        builder: (_, scroll, lane) => ListView.separated(
          controller: scroll,
          shrinkWrap: true,
          padding: ScrollLane.pad(const EdgeInsets.all(6), lane),
          itemCount: state.hits.length + (state.loading ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(height: 2),
          itemBuilder: (context, i) {
            if (i == state.hits.length) {
              return const LoadingBlock(height: 48);
            }
            final hit = state.hits[i];
            return SearchResultRow(
              key: ValueKey((hit.slot, hit.messageId)),
              hit: hit,
              where: wide ? whereOf(hit) : null,
              names: state.mentionNames[hit.slot] ?? const {},
              onOpen: () => onOpen(hit),
            );
          },
        ),
      ),
    );
  }
}
