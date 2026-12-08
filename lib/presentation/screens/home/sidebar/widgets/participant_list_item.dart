import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/participant_info.dart';
import '../../../../../data/classes/participant_setting.dart';
import '../../../../../data/classes/share_about.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/server_members/server_members_cubit.dart';
import '../../../../../logic/services/participant_roster.dart';
import '../../../../common/context_menu_region.dart';
import '../../../../common/hover_builder.dart';
import '../../../../common/member_avatar.dart';
import '../../../../common/speaking_ring.dart';
import '../../../../theme/app_motion.dart';
import '../../../../theme/theme_context.dart';
import '../../channels/channel_list/widgets/voice_channel_tile/widgets/roster_row_metrics.dart';
import '../../channels/channel_list/widgets/voice_channel_tile/widgets/roster_share_about.dart';
import 'voice_status_row_icons.dart';

/// A single participant row inside an active voice channel.
class ParticipantListItem extends StatelessWidget {
  final ParticipantInfo participant;
  final ParticipantSetting? setting;
  final Widget? contextMenu;

  /// A bot with no listening grant for this channel.
  final bool cannotHear;

  /// Whether you hide your voice from them.
  final bool voiceHidden;

  const ParticipantListItem({
    super.key,
    required this.participant,
    this.setting,
    this.contextMenu,
    this.cannotHear = false,
    this.voiceHidden = false,
  });

  @override
  Widget build(BuildContext context) {
    final about = RosterShareAbout.of(
      context,
      userId: participant.userId,
      sharing: participant.isSharingScreen,
    );
    return HoverBuilder(
      builder: (context, hovered) => _build(context, hovered, about),
    );
  }

  Widget _build(BuildContext context, bool hovered, ShareAbout? about) {
    final themeState = context.theme;
    final metrics = RosterRowMetrics.of(context);
    final isMuted = setting?.muted ?? false;

    // The roster, not `participant.name` — that one is a copy of the
    // display name frozen into the LiveKit token when it was minted, so a
    // rename mid-call would leave the old name on screen until the token
    // expired an hour later.
    final name = context.watch<ServerMembersCubit>().state.nameFor(
      participant.userId,
      participant.name,
    );

    final textSecondary = themeState.textSecondary;
    final textQuaternary = themeState.textQuaternary;
    final hoverColor = themeState.bgHover;

    // A tint rather than an ink well: a click opens the person's card,
    // which the roster wraps the row in (`MemberCardAnchor`), and their
    // profile and everything else is in the menu.
    //
    // Speaking is the ring's alone. The row used to take a tint and the name
    // a heavier, brighter weight as well, so a busy call was a column of
    // rows flashing on and off — and the weight change reflowed the name
    // with every breath.
    // Eased like every other row's hover, rather than switched.
    Widget content = AnimatedContainer(
      duration: AppMotion.react,
      curve: AppMotion.settle,
      decoration: BoxDecoration(
        color: hovered ? hoverColor : hoverColor.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(K.radiusRow),
      ),
      child: Padding(
        padding: metrics.padding,
        child: Row(
          children: [
            // The avatar itself carries the speaking state — the same
            // pulsing ring the voice tiles use, at roster scale. Read here
            // from the live roster, not off [participant]: the card above
            // hands this row on unchanged while only speaking differs
            // (`VoiceChannelTile`), so the ring is all a breath redraws.
            BlocSelector<AppCubit, AppState, bool>(
              selector: (app) =>
                  !isMuted &&
                  ParticipantRoster.isSpeaking(
                    app.participants,
                    participant.identity,
                    fallback: participant.isSpeaking,
                  ),
              builder: (context, isSpeaking) => SpeakingRing(
                isSpeaking: isSpeaking,
                // The hard ring only. Any blur rounds the corners past the
                // avatar's own, so the glow read as a rounder shape than the
                // picture it was drawn round.
                bloom: 0,
                // Held off the picture like the rail's selected server, so the
                // ring reads as round the avatar rather than part of it. Ring
                // and gap together stay inside the row's 5px padding.
                gap: 2,
                borderRadius: BorderRadius.circular(
                  metrics.avatarSize * K.avatarRadiusRatio,
                ),
                child: MemberAvatar(
                  userId: participant.userId,
                  name: name,
                  size: metrics.avatarSize,
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Name
            // Muted for you is dimmed, not struck through: the red icon at
            // the end already says why, and a line through somebody's name
            // read as their having been removed.
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: name,
                  children: [
                    if (participant.isLocal)
                      TextSpan(
                        text: ' (you)',
                        style: TextStyle(
                          color: textQuaternary,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RosterRowMetrics.of(context).nameStyle.copyWith(
                  fontWeight: FontWeight.w500,
                  color: isMuted ? textQuaternary : textSecondary,
                ),
              ),
            ),
            if (about != null) ...[
              RosterShareAbout(about: about),
              const SizedBox(width: 4),
            ],
            // What they are doing: sharing, deafened, muted — and whether
            // they hear you.
            VoiceStatusRowIcons(
              participant: participant,
              shareShown: about != null,
              mutedForYou: isMuted,
              cannotHear: cannotHear,
              hiddenFromThem: voiceHidden,
            ),
          ],
        ),
      ),
    );

    if (contextMenu != null) {
      return ContextMenuRegion(contextMenu: contextMenu!, child: content);
    }

    return content;
  }
}
