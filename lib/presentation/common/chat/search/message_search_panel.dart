import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
import '../../../../logic/cubits/message_search/message_search_cubit.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';
import '../../app_modal.dart';
import '../../popover_surface.dart';
import 'message_search_field.dart';
import 'search_results.dart';
import 'search_scope_chips.dart';

/// Search through the messages this device keeps, from a conversation.
///
/// What is searched and what came back live in [MessageSearchCubit], not
/// here: pressing a result closes the panel to show the message, and opening
/// it again finds the same words and results.
///
/// Two frames round one list, as the pinned list has: a panel hanging from
/// the header's magnifier on a desktop, and a page on a phone.
class MessageSearchPanel extends StatelessWidget {
  /// Wide enough for a result to read as a message, narrower than the chat.
  static const double width = 480;

  /// The panel's own cap. Below the anchor it gets less if the window has
  /// less.
  static const double maxHeight = 600;

  /// Where it can look; the first is the conversation it was opened in.
  final List<SearchScopeChoice> choices;

  /// The conversation a result is in, shown once the search looks wider.
  final String? Function(SearchHit hit) whereOf;

  /// Go to [hit]. The panel closes first.
  final void Function(SearchHit hit) onOpen;

  /// The conversation's server cannot be searched until it is updated.
  final bool needsUpdate;

  final bool asPage;

  const MessageSearchPanel({
    super.key,
    required this.choices,
    required this.whereOf,
    required this.onOpen,
    this.needsUpdate = false,
    this.asPage = false,
  });

  void _open(BuildContext context, SearchHit hit) {
    Navigator.of(context).pop();
    onOpen(hit);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<MessageSearchCubit>();
    final top = Padding(
      // A page gives its body no padding of its own; 16 lines the field up
      // with the results' rows (6 round the list, 10 in each row), and 12
      // keeps it off the bar above.
      padding: asPage
          ? const EdgeInsets.fromLTRB(16, 12, 16, 10)
          : const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: Column(
        spacing: 10,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MessageSearchField(
            initial: cubit.state.query,
            onChanged: cubit.setQuery,
          ),
          BlocBuilder<MessageSearchCubit, MessageSearchState>(
            buildWhen: (a, b) =>
                a.scope != b.scope ||
                a.hits.length != b.hits.length ||
                a.hasMore != b.hasMore ||
                a.searching != b.searching,
            builder: (context, state) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Expanded(
                  child: SearchScopeChips(
                    choices: choices,
                    selected: state.scope,
                    onSelect: cubit.setScope,
                  ),
                ),
                if (state.searching && state.hits.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${state.hits.length}${state.hasMore ? '+' : ''} '
                      '${state.hits.length == 1 ? 'result' : 'results'}',
                      style: AppText.meta.copyWith(
                        color: context.theme.textTertiary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    final results = SearchResults(
      firstScope: choices.first.scope,
      whereOf: whereOf,
      onOpen: (hit) => _open(context, hit),
      needsUpdate: needsUpdate,
    );

    if (asPage) {
      return AppModal(
        title: 'Search',
        pageOnPhone: true,
        titleBesideBack: true,
        maxWidth: width,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            top,
            Flexible(child: results),
          ],
        ),
      );
    }
    final theme = context.theme;
    return PopoverSurface(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(PopoverSurface.radius - 1),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              top,
              BlocSelector<MessageSearchCubit, MessageSearchState, bool>(
                selector: (s) => s.searching,
                builder: (context, searching) => searching
                    ? Divider(
                        height: 1,
                        thickness: 1,
                        color: theme.borderElevated,
                      )
                    : const SizedBox.shrink(),
              ),
              Flexible(child: results),
            ],
          ),
        ),
      ),
    );
  }
}
