import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/friend_buckets.dart';
import '../../../../data/constants.dart';
import '../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../logic/cubits/friend_search/friend_search_cubit.dart';
import '../../../common/app_button.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';
import '../pane_toggles/show_sidebar_button.dart';
import 'widgets/account/central_account_banner.dart';
import 'widgets/change_handle_dialog.dart';
import 'widgets/friend_search/friend_search_scope.dart';
import 'widgets/friends/add_friend_box.dart';
import 'widgets/friends/friends_list.dart';
import 'widgets/friends/friends_search_field.dart';
import 'widgets/friends/friends_search_results.dart';
import 'widgets/friends/friends_tab_bar.dart';

/// The friends page — what Home shows when no conversation is open.
///
/// The title, the tabs and Add friend share one line, so the people are what
/// fills the page: the tabs beside the title rather than a row of their own,
/// and the box to add somebody shut until Add friend opens it. Adding is
/// here and nowhere else, and only by a handle typed in full: a field that
/// answered three letters with a list of strangers was a browsable index of
/// everybody who had ever signed up. Finding a friend you already have is
/// the search over the All tab (and the sidebar's), which reads your own
/// friends and nobody else.
///
/// Your account sits over it all ([CentralAccountBanner]): your handle is
/// how anybody adds you, so it is kept beside where adding happens. On a
/// phone it goes under the title line, which holds the way back.
///
/// Reached by the Friends button at the top of the column, which is selected
/// exactly when nothing else is.
class CentralFriendsView extends StatefulWidget {
  /// Narrower than this, the tabs go under the title.
  static const double oneLineFrom = 560;

  /// What leads the title line: a phone's back arrow, where the page is one
  /// of its own.
  final Widget? leading;

  const CentralFriendsView({super.key, this.leading});

  @override
  State<CentralFriendsView> createState() => _CentralFriendsViewState();
}

class _CentralFriendsViewState extends State<CentralFriendsView> {
  FriendsTab _tab = FriendsTab.friends;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _open(_tab);
  }

  /// Ask for the rows behind a tab as it is shown. The counts are already in
  /// hand — they arrive with the account — so the tab
  /// bar is drawn correctly before any of this lands.
  void _open(FriendsTab tab) =>
      unawaited(context.read<CentralDmCubit>().openBuckets(tab.buckets));

  @override
  Widget build(BuildContext context) {
    final counts = context.select<CentralDmCubit, FriendBuckets>(
      (c) => c.state.friends,
    );
    final tabs = FriendsTabBar(
      current: _tab,
      onChanged: (tab) {
        setState(() => _tab = tab);
        _open(tab);
      },
      // From `friend_counts`, not from the length of a list — the lists
      // are not loaded until their tab is opened, and a label that
      // counted what it had would read zero until you clicked it.
      counts: {
        FriendsTab.friends: counts.countOf(FriendBucket.friends),
        // Incoming only. An outgoing request is not something waiting
        // for you, and counting it here would make the number disagree
        // with the badge on the row that opened this page.
        FriendsTab.pending: counts.countOf(FriendBucket.incoming),
        FriendsTab.blocked: counts.countOf(FriendBucket.blocked),
      },
    );

    return FriendSearchScope(
      child: Padding(
        // A phone's back arrow carries its own padding, so the line starts
        // nearer the edge there.
        padding: widget.leading == null
            ? const EdgeInsets.fromLTRB(20, 18, 20, 0)
            : const EdgeInsets.fromLTRB(8, 8, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.leading == null) ..._account(context, below: false),
            LayoutBuilder(
              builder: (context, constraints) {
                final oneLine =
                    constraints.maxWidth >= CentralFriendsView.oneLineFrom;
                final head = Row(
                  children: [
                    // Home's conversation list is the sidebar, so with it
                    // hidden this is the way back to your conversations.
                    if (widget.leading case final leading?) ...[
                      leading,
                      const SizedBox(width: 6),
                    ] else if (ShowSidebarButton.shows(context)) ...[
                      const ShowSidebarButton(),
                      const SizedBox(width: 10),
                    ],
                    _title(context),
                    if (oneLine) ...[const SizedBox(width: 18), tabs],
                    const Spacer(),
                    _addButton(context),
                  ],
                );
                if (oneLine) return head;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    head,
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: tabs,
                    ),
                  ],
                );
              },
            ),
            if (widget.leading != null) ..._account(context, below: true),
            if (_adding) ...[const SizedBox(height: 14), const AddFriendBox()],
            const SizedBox(height: 14),
            Expanded(child: _body(counts)),
          ],
        ),
      ),
    );
  }

  /// Your account, with the gap on the side that faces the title line.
  List<Widget> _account(BuildContext context, {required bool below}) {
    final me = context
        .select<
          CentralDmCubit,
          ({
            String? handle,
            String? id,
            DateTime? since,
            int? remaining,
            int? quota,
          })
        >(
          (c) => (
            handle: c.state.myHandle,
            id: c.state.myId,
            since: c.state.mySince,
            remaining: c.state.remaining,
            quota: c.state.quota,
          ),
        );
    final handle = me.handle;
    if (handle == null) return const [];
    return [
      if (below) const SizedBox(height: 14),
      CentralAccountBanner(
        handle: handle,
        accountId: me.id,
        since: me.since,
        remaining: me.remaining,
        quota: me.quota,
        onChangeHandle: () => showChangeHandle(context, handle),
      ),
      if (!below) const SizedBox(height: 18),
    ];
  }

  Widget _title(BuildContext context) => Text(
    'Friends',
    style: AppText.sectionTitle.copyWith(color: context.theme.textPrimary),
  );

  Widget _addButton(BuildContext context) => AppButton(
    label: 'Add friend',
    height: K.compactControlHeight,
    variant: _adding ? AppButtonVariant.secondary : AppButtonVariant.primary,
    icon: Icon(
      Icons.person_add_alt_1_outlined,
      size: K.iconInline,
      color: _adding ? context.theme.textSecondary : context.theme.onPrimary,
    ),
    onPressed: () => setState(() => _adding = !_adding),
  );

  Widget _body(FriendBuckets counts) => switch (_tab) {
    FriendsTab.friends => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Nobody to search among until there is somebody.
        if (counts.countOf(FriendBucket.friends) > 0)
          FriendsSearchField(count: counts.countOf(FriendBucket.friends)),
        Expanded(
          child: BlocSelector<FriendSearchCubit, FriendSearchState, bool>(
            selector: (s) => s.searching,
            builder: (_, searching) => searching
                ? const FriendsSearchResults()
                : const FriendsList(tab: FriendsTab.friends),
          ),
        ),
      ],
    ),
    FriendsTab.blocked => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'People you block can\'t send you requests or messages. They '
          'aren\'t told.',
          style: AppText.secondary.copyWith(color: context.theme.textTertiary),
        ),
        const Expanded(child: FriendsList(tab: FriendsTab.blocked)),
      ],
    ),
    FriendsTab.pending => const FriendsList(tab: FriendsTab.pending),
  };
}
