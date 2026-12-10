import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../../logic/cubits/server_members/server_members_cubit.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../common/context_menu/context_menu_item.dart';
import '../../../../common/context_menu/context_menu_submenu_item.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import 'participant_move_menu.dart';
import 'participant_removal_items.dart';
import 'participant_roles_menu.dart';

/// The part of a participant's context menu that only staff see.
///
/// Two different permissions, with two different reaches:
///
/// * **Moderation** (mute, deafen) is for moderators, and only for someone in
///   a call with us — its current state arrives through LiveKit participant
///   metadata, so for anyone else the menu would be showing a guess. Each is
///   red only while it is on, like the items above it: the heading already
///   says what they are, and only moderators see them.
/// * **Move to** is for moderators as well, and reaches further: it needs the
///   target to be in *a* call, not in ours, because pulling someone out of
///   another channel is most of the point.
/// * **Roles** is for server admins, and works whether or not they're in a
///   call, because the roster carries permissions either way.
/// * **Disconnect, Kick and Ban** come last, in that order, because they are
///   the biggest things on here and the list should not start with them. Their
///   own reaches differ again — see [ParticipantRemovalItems].
class ParticipantAdminSection extends StatelessWidget {
  /// A live LiveKit identity, or a bare user id — moderation resolves the user
  /// out of it either way.
  final String target;
  final String targetUserId;

  final bool isModerator;
  final bool isServerAdmin;

  /// Holds `KICK_MEMBERS`.
  final bool canKick;

  /// Holds `BAN_MEMBERS`, which admins hold by implication and a role may
  /// give a moderator.
  final bool canBan;

  /// The kick's confirmation says what a bot loses and how it comes back.
  final bool targetIsBot;

  /// Whether they're in a voice channel with us, which is the only place their
  /// live moderation state can be read from.
  final bool isLive;

  /// The voice channel they're in — ours or another one — or null if they're
  /// not in a call, in which case there is nothing to move.
  final String? voiceChannelId;

  /// Shown beside the removal items, which name the person they act on.
  final String name;

  /// Whether the target is a server admin, in which case neither removal is
  /// offered — the server refuses both.
  final bool targetIsAdmin;

  final bool isServerMuted;
  final bool isServerDeafened;

  const ParticipantAdminSection({
    super.key,
    required this.target,
    required this.targetUserId,
    required this.isModerator,
    required this.isServerAdmin,
    required this.canKick,
    required this.canBan,
    this.targetIsBot = false,
    required this.isLive,
    required this.voiceChannelId,
    required this.name,
    required this.targetIsAdmin,
    required this.isServerMuted,
    required this.isServerDeafened,
  });

  bool get _canMove => isModerator && voiceChannelId != null;

  /// Same reach as a move: staff, and only into a call that exists — but not
  /// against an admin, who `kick_user` refuses.
  bool get _canDisconnect => _canMove && !targetIsAdmin;

  /// Not against an admin, whom `moderate_user` refuses.
  bool get _canModerate => isModerator && isLive && !targetIsAdmin;

  bool get _showsAnything =>
      _canModerate || _canMove || isServerAdmin || _canKick || _canBan;

  /// Not against an admin, whom `kick_member` refuses.
  bool get _canKick => canKick && !targetIsAdmin;

  /// Not against an admin, whom `moderate_user` refuses.
  bool get _canBan => canBan && !targetIsAdmin;

  @override
  Widget build(BuildContext context) {
    if (!_showsAnything) return const SizedBox.shrink();

    final themeState = context.theme;
    // Read here, not in the submenu builders: in a sheet this menu is gone
    // by the time a submenu is built in its place.
    final servers = context.read<ServerCubit>();
    final theme = context.read<ThemeCubit>();
    final members = isServerAdmin ? context.read<ServerMembersCubit>() : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Named, so the staff half of a long menu reads as a group of its
        // own rather than more of the same list — on a phone this menu is
        // a sheet most of a screen tall.
        Divider(height: 9, color: themeState.borderPrimary),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Text(
            'MODERATION',
            style: AppText.sectionLabel.copyWith(
              color: themeState.textTertiary,
            ),
          ),
        ),
        if (_canModerate) ...[
          ContextMenuItem(
            icon: isServerMuted ? Icons.mic_off : Icons.mic,
            label: 'Server mute',
            isOn: isServerMuted,
            onTap: () => context.read<LiveKitCubit>().moderateParticipant(
              participantIdentity: target,
              muted: !isServerMuted,
            ),
          ),
          ContextMenuItem(
            icon: isServerDeafened ? Icons.headset_off : Icons.headset,
            label: 'Server deafen',
            isOn: isServerDeafened,
            onTap: () => context.read<LiveKitCubit>().moderateParticipant(
              participantIdentity: target,
              deafened: !isServerDeafened,
            ),
          ),
        ],
        if (_canMove)
          ContextMenuSubmenuItem(
            icon: Icons.moving_rounded,
            label: 'Move to',
            submenuBuilder: (_) => MultiBlocProvider(
              providers: [
                BlocProvider.value(value: servers),
                BlocProvider.value(value: theme),
              ],
              child: ParticipantMoveMenu(
                userId: targetUserId,
                fromChannelId: voiceChannelId,
              ),
            ),
          ),
        if (isServerAdmin)
          ContextMenuSubmenuItem(
            icon: Icons.badge_outlined,
            label: 'Roles',
            submenuBuilder: (_) => MultiBlocProvider(
              // A submenu is its own overlay entry, so it starts outside
              // this tree and has to be handed the cubits it reads.
              providers: [
                BlocProvider.value(value: servers),
                BlocProvider.value(value: members!),
                BlocProvider.value(value: theme),
              ],
              child: ParticipantRolesMenu(userId: targetUserId),
            ),
          ),
        ParticipantRemovalItems(
          targetUserId: targetUserId,
          name: name,
          canDisconnect: _canDisconnect,
          canKick: _canKick,
          targetIsBot: targetIsBot,
          // `BAN_MEMBERS`, as `moderate_user` asks, and never against an
          // admin, which it refuses.
          canBan: _canBan,
        ),
        Divider(height: 9, color: themeState.borderPrimary),
      ],
    );
  }
}
