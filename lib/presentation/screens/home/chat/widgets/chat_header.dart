import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/channel.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/channel_chat/channel_chat_cubit.dart';
import '../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../common/context_menu/context_menu_sheet.dart';
import '../../../../common/server_scope.dart';
import '../../../../common/status_chip.dart';
import '../../../../responsive/shell_scope.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/custom_colors.dart';
import '../../../../theme/theme_context.dart';
import '../../channels/channel_list/widgets/channel_context_menu.dart';
import '../../pane_toggles/show_members_button.dart';
import '../../pane_toggles/show_sidebar_button.dart';
import '../../profile/person/verification/show_channel_encryption.dart';
import 'channel_listeners_chip.dart';
import 'chat_header_button.dart';
import 'chat_phone_title.dart';
import 'header_back_button.dart';
import 'message_search_button.dart';

/// Over the widget budget and one job: a channel chat's top bar and the menu on
/// its name.
///
/// The chat panel's top bar: which channel you're in, that it's encrypted, and
/// the controls that change what the panel shows.
///
/// The encryption chip is stated in green rather than left as a lock icon —
/// it's the product's central claim, and a chip you can read beats a glyph
/// you have to hover.
class ChatHeader extends StatelessWidget {
  static const double height = K.paneHeaderHeight;

  /// Open the channel's pinned messages. Null hides the button — before the
  /// channel has opened there is nothing to list.
  final void Function(BuildContext anchor)? onShowPins;

  /// Open the search panel; null hides the magnifier (on the web, which
  /// keeps no index, and before a conversation is open).
  final void Function(BuildContext anchor)? onSearch;

  const ChatHeader({super.key, this.onShowPins, this.onSearch});

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    // Selected, not watched: the chat state changes with every message and
    // every keystroke someone else types, and all this needs is which channel.
    final channelId = context.select((ChannelChatCubit c) => c.state.channelId);
    final serverId = ServerScope.idOf(context);
    final channels =
        context.select(
          (ServerCubit c) => c.state.serverOn(serverId)?.channels,
        ) ??
        const [];
    final channel = channels.where((c) => c.id == channelId).firstOrNull;
    final name = channel?.name;

    // The drawer button takes the place of the leading padding, so the title
    // starts where it always did rather than being pushed along by it.
    final compact = context.layoutMode.isCompact;

    return Container(
      height: context.layoutMode.paneHeaderHeight,
      padding: EdgeInsets.fromLTRB(compact ? 6 : 18, 0, compact ? 6 : 10, 0),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: themeState.borderPrimary)),
      ),
      child: Row(
        spacing: 10,
        children: [
          if (HeaderBackButton.shows(context)) const HeaderBackButton(),
          if (ShowSidebarButton.shows(context)) const ShowSidebarButton(),
          // The identity is one flexible group, so the controls sit hard
          // against the panel edge. A `Flexible` title beside a `Spacer`
          // splits the free space with it instead: the title takes only what
          // it needs and the rest of its share is left stranded *after* the
          // last child, parking the buttons in the middle of the bar.
          // The channel's own actions — settings, delete — hang off its name
          // here as well as off its row in the sidebar. On a desktop that row
          // is always on screen and a right-click reaches it; on a phone the
          // sidebar is a drawer, so the channel you are *in* is the one place
          // its settings have to be reachable from. Long-press and right-click
          // both open it, and a member who cannot manage channels gets no
          // menu rather than a menu of refusals.
          Expanded(
            child: _WithChannelMenu(
              channel: channel,
              child: Row(
                spacing: 10,
                children: [
                  Icon(
                    Icons.tag_rounded,
                    size: K.iconButton,
                    color: themeState.accentBright,
                  ),
                  Flexible(
                    child: compact
                        ? ChatPhoneTitle(
                            channel: channel,
                            name: name ?? 'channel',
                          )
                        : Text(
                            name ?? 'channel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.panelTitle.copyWith(
                              color: themeState.textPrimary,
                            ),
                          ),
                  ),
                  // Dropped on a phone. It is the product's central claim, but
                  // it is a claim about every channel equally, and spending 90px
                  // restating it leaves the one thing that differs between them
                  // — the channel's name — squeezed to nothing.
                  // Not encrypted is the exception, so unlike the claim
                  // above it is true of this channel only, and shown at
                  // every width.
                  if (channel?.isEncrypted == false)
                    const StatusChip(
                      icon: Icons.lock_open_rounded,
                      label: 'Not encrypted',
                      color: CustomColors.warning,
                      tooltip: StatusChip.notEncryptedTooltip,
                    )
                  else if (!compact)
                    StatusChip(
                      icon: Icons.lock_outline,
                      label: 'Encrypted',
                      color: CustomColors.success,
                      tooltip: StatusChip.encryptedVerifyTooltip,
                      // A channel has more than one other person in it, so
                      // the chip opens the list rather than one code.
                      onTap: () => showChannelEncryption(
                        context,
                        channelName: name ?? 'channel',
                      ),
                    ),
                  // Both of these are shown at every width, including the
                  // one where "Encrypted" is dropped for room. That chip
                  // restates something true of every channel; these two are
                  // true of *this* one, and nobody would think to look for
                  // them.
                  // A phone says it in the line under the name instead.
                  if (!compact && (channel?.isPrivate ?? false))
                    const StatusChip(
                      icon: Icons.group_rounded,
                      label: 'Private',
                      color: CustomColors.success,
                      tooltip: StatusChip.privateTooltip,
                    ),
                  ChannelListenersChip(
                    // Selected, not watched: the header would otherwise
                    // rebuild for every message, upload tick and keystroke
                    // somebody else types.
                    listeners: context.select(
                      (ChannelChatCubit c) => c.state.botListeners,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // On a phone each control is a thumb's whole target already, so
          // they sit side by side: a gap between them is only width the
          // channel's name could have had.
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: compact ? 0 : 10,
            children: [
              if (onSearch case final search?)
                MessageSearchButton(onOpen: search),
              // In the channel's menu on a phone instead: four controls
              // left the name a third of the bar, and the pins are opened
              // far less than search or the members.
              if (!compact)
                if (onShowPins case final show?)
                  // A Builder, so the list can hang from this button's own
                  // box.
                  Builder(
                    builder: (button) => ChatHeaderButton(
                      icon: Icons.push_pin_outlined,
                      tooltip: 'Pinned messages',
                      onTap: () => show(button),
                    ),
                  ),
              if (ShowMembersButton.shows(context)) const ShowMembersButton(),
              // On a phone back is the way out, so a close beside it would be
              // a second button for the same thing. The channel's menu takes
              // the slot instead: there is no sidebar row there to
              // long-press.
              if (compact && channel != null)
                ChatHeaderButton(
                  icon: Icons.more_vert_rounded,
                  tooltip: 'Channel options',
                  onTap: () => showContextMenuSheet(
                    context,
                    ChannelContextMenu(
                      channel: channel,
                      // A page on a phone, so it needs no button to hang
                      // from; the header stands in.
                      onShowPins: switch (onShowPins) {
                        final show? => () => show(context),
                        null => null,
                      },
                    ),
                  ),
                )
              else if (!compact)
                ChatHeaderButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close chat',
                  onTap: () => context.read<ChannelChatCubit>().closeChannel(),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Hangs the channel context menu off the header's identity group.
///
/// A separate widget because [ChannelContextMenu.wrap] reads the server's
/// permissions and returns its child untouched when they do not allow
/// anything — so this is either a menu region or nothing at all, decided per
/// build, and a null channel (the header renders before one is resolved) is
/// nothing too.
class _WithChannelMenu extends StatelessWidget {
  final Channel? channel;
  final Widget child;

  const _WithChannelMenu({required this.channel, required this.child});

  @override
  Widget build(BuildContext context) {
    final channel = this.channel;
    if (channel == null) return child;
    return ChannelContextMenu.wrap(
      context: context,
      channel: channel,
      child: child,
    );
  }
}
