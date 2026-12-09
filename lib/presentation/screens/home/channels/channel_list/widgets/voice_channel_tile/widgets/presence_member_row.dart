import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../../../data/classes/participant_setting.dart';
import '../../../../../../../../data/constants.dart';
import '../../../../../../../../logic/cubits/channel_presence/channel_presence_cubit.dart';
import '../../../../../../../../logic/cubits/server_members/server_members_cubit.dart';
import '../../../../../../../../logic/services/voice_status_icons.dart';
import '../../../../../../../common/context_menu_region.dart';
import '../../../../../../../common/hover_builder.dart';
import '../../../../../../../common/member_avatar.dart';
import '../../../../../../../theme/app_motion.dart';
import '../../../../../../../theme/custom_colors.dart';
import '../../../../../../../theme/theme_context.dart';
import '../../../../../sidebar/widgets/participant_context_menu.dart';
import '../../../../../sidebar/widgets/voice_status_row_icons.dart';
import 'roster_row_metrics.dart';

/// A member of a voice channel you're not in — rendered from Realtime
/// presence, so we only have their name (no live mic/speaking state).
///
/// Right-clicking still opens the participant menu: local mute and volume are
/// stored per user id and applied the next time you share a voice channel, so
/// they can be set before ever meeting them in a call. The menu keys off the
/// user id since there is no LiveKit identity for someone we aren't connected
/// with. [setting] shows any stored preference so the row reflects it.
class PresenceMemberRow extends StatelessWidget {
  final PresenceUser user;
  final ParticipantSetting? setting;

  /// A bot with no listening grant for this channel.
  final bool cannotHear;

  /// Whether you hide your voice from them.
  final bool voiceHidden;

  const PresenceMemberRow({
    super.key,
    required this.user,
    this.setting,
    this.cannotHear = false,
    this.voiceHidden = false,
  });

  @override
  Widget build(BuildContext context) {
    // The presence payload's name was captured when they tracked themselves;
    // the roster is the live one. Their own copy only stands in for someone we
    // haven't loaded yet.
    final name = context.watch<ServerMembersCubit>().state.nameFor(
      user.userId,
      user.displayName,
    );
    final menu = ParticipantContextMenu(identity: user.userId, name: name);
    // What their presence says they play (#25), as the call's rows mark it.
    final playing = context.select<ChannelPresenceCubit, String?>(
      (cubit) => cubit.state.playing[user.userId],
    );
    return ContextMenuRegion(
      contextMenu: menu,
      child: HoverBuilder(
        builder: (context, hovered) =>
            _buildRow(context, name, menu, hovered, playing),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    String name,
    Widget menu,
    bool hovered,
    String? playing,
  ) {
    final themeState = context.theme;
    final isMuted = setting?.muted ?? false;

    // A tint, not an ink well: a click opens the person's card, which the
    // roster wraps the row in (`MemberCardAnchor`), and their profile is in
    // the menu.
    return AnimatedContainer(
      duration: AppMotion.react,
      curve: AppMotion.settle,
      decoration: BoxDecoration(
        color: hovered
            ? themeState.bgHover
            : themeState.bgHover.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(K.radiusRow),
      ),
      child: Padding(
        padding: RosterRowMetrics.of(context).padding,
        child: Row(
          spacing: 8,
          children: [
            MemberAvatar(
              userId: user.userId,
              name: name,
              size: RosterRowMetrics.of(context).avatarSize,
            ),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RosterRowMetrics.of(context).nameStyle.copyWith(
                  fontWeight: FontWeight.w500,
                  color: themeState.textSecondary,
                ),
              ),
            ),
            // The accent, as in a call you are in, because it is something
            // you might go and look at. What it shows is on their card and
            // the tile; a name here crowded the row.
            if (user.isSharingScreen)
              Tooltip(
                message: 'Sharing their screen',
                child: Icon(
                  Icons.monitor_outlined,
                  size: RosterRowMetrics.of(context).iconSize,
                  color: themeState.accentBright,
                ),
              ),
            if (playing != null)
              Tooltip(
                message: 'Playing $playing',
                child: VoiceStatusRowIcons.markOf(
                  VoiceStatusIcon.playing,
                  size: RosterRowMetrics.of(context).iconSize,
                  color: VoiceStatusRowIcons.colorOf(
                    VoiceStatusIcon.playing,
                    themeState,
                  ),
                ),
              ),
            if (cannotHear)
              Tooltip(
                message: VoiceStatusRowIcons.cannotHearTooltip,
                child: Icon(
                  Icons.headset_off,
                  size: RosterRowMetrics.of(context).iconSize,
                  color: themeState.textTertiary,
                ),
              ),
            // Locally muted, even though they're in another channel —
            // otherwise the mute is invisible until you next join them.
            if (isMuted)
              Icon(
                Icons.volume_off_rounded,
                size: RosterRowMetrics.of(context).iconSize + 2,
                color: CustomColors.error,
              ),
            // Like the mute: it holds in every call, so it shows before you
            // meet them in one.
            if (voiceHidden)
              Tooltip(
                message: VoiceStatusRowIcons.hiddenFromThemTooltip,
                child: Icon(
                  VoiceStatusRowIcons.iconOf(VoiceStatusIcon.hiddenFromThem),
                  size: RosterRowMetrics.of(context).iconSize,
                  color: VoiceStatusRowIcons.colorOf(
                    VoiceStatusIcon.hiddenFromThem,
                    themeState,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
