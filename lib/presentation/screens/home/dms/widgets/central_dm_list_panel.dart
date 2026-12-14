import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../logic/cubits/friend_search/friend_search_cubit.dart';
import '../../../../common/app_button.dart';
import '../../../../common/hint_card.dart';
import '../../../../common/search_field/search_pill.dart';
import '../../../../responsive/shell_scope.dart';
import '../../../../routing/app_routes.dart';
import '../../../settings/widgets/settings_tab.dart';
import '../open_central_conversation.dart';
import 'account/central_account_bar.dart';
import 'central_conversation_list.dart';
import 'central_handle_panel.dart';
import 'friend_search/friend_hit_row.dart';
import 'friend_search/friend_search_results.dart';
import 'friend_search/friend_search_scope.dart';
import 'friends_nav_row.dart';
import 'rift_dms_header.dart';

/// The central-DM column, in the sidebar where a server's channels would be.
///
/// Home is a *tier*, not a screen inside one: picking it swaps what the
/// sidebar column is a list of, and the conversation fills the content panel
/// exactly as a channel's chat does. Nesting a second list-and-detail pair
/// inside the content panel made central DMs look like a tool the app had
/// opened rather than one of the two places you can be.
///
/// From the top: what the tier is ([RiftDmsHeader]), a search over your own
/// friends, the Friends row, your conversations, and your account at the
/// foot ([CentralAccountBar]). While the search holds a question, its answer
/// takes the place of the Friends row and the conversations. A phone draws
/// the same column without the header and the bar: its switcher header
/// names the tier and carries an account button.
class CentralDmListPanel extends StatefulWidget {
  const CentralDmListPanel({super.key});

  @override
  State<CentralDmListPanel> createState() => _CentralDmListPanelState();
}

class _CentralDmListPanelState extends State<CentralDmListPanel> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<CentralDmCubit>().state;
    final ready = state.status == CentralDmStatus.ready;
    final compact = context.layoutMode.isCompact;

    return FriendSearchScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact) const RiftDmsHeader(),
          if (state.status == CentralDmStatus.needsHandle || state.claiming)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 2, 12, 10),
              child: CentralHandlePanel(),
            ),
          if (ready)
            Padding(
              padding: EdgeInsets.fromLTRB(8, compact ? 10 : 0, 8, 6),
              child: Builder(
                builder: (context) => SearchPill(
                  controller: _search,
                  focusNode: _searchFocus,
                  hint: 'Find a friend or chat',
                  onChanged: context.read<FriendSearchCubit>().search,
                  onClear: () => _clearSearch(context),
                ),
              ),
            ),
          Expanded(
            child: BlocSelector<FriendSearchCubit, FriendSearchState, bool>(
              selector: (s) => s.searching,
              builder: (context, searching) => ready && searching
                  ? _results(context)
                  : _browse(state, ready),
            ),
          ),
          if (ready && !compact) const CentralAccountBar(),
        ],
      ),
    );
  }

  void _clearSearch(BuildContext context) {
    _search.clear();
    context.read<FriendSearchCubit>().search('');
  }

  /// Friends matching the search. Opening one puts the column back as it
  /// was, with that conversation in it.
  Widget _results(BuildContext context) => FriendSearchResults(
    heading: 'Friends',
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
    rows: (context, friends) => [
      for (final friend in friends)
        FriendHitRow(
          friend: friend,
          onTap: () {
            unawaited(
              openCentralConversation(context, friend.toConversation()),
            );
            _clearSearch(context);
          },
        ),
    ],
  );

  Widget _browse(CentralDmState state, bool ready) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (ready)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: FriendsNavRow(),
        ),
      Expanded(child: _buildList(state, ready)),
    ],
  );

  Widget _buildList(CentralDmState state, bool ready) {
    if (state.status == CentralDmStatus.signedOut) {
      // Top-aligned: in the column's Expanded slot a bare card is handed the
      // whole height and stretches into a tall empty box.
      // The way there is a button on the card, not a path spelled out in
      // brackets for the reader to go and follow.
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: HintCard(
            icon: Icons.cloud_off_outlined,
            text:
                'Sign in to your Rift account to message people across '
                'servers.',
            action: Builder(
              builder: (context) => AppButton(
                label: 'Sign in',
                variant: AppButtonVariant.secondary,
                onPressed: () => context.push(
                  AppRoutes.settings,
                  extra: const SettingsTarget(SettingsTab.backup),
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (!ready) return const SizedBox.shrink();
    // The + beside Conversations: a new message is to a friend, and the
    // search is where you find one.
    return CentralConversationList(onNewMessage: _searchFocus.requestFocus);
  }
}
