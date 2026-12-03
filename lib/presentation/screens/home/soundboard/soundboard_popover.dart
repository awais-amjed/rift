import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/user_permissions.dart';
import '../../../../data/constants.dart';
import '../../../../data/enums/server_permission.dart';
import '../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../logic/cubits/server/server_cubit.dart';
import '../../../../logic/cubits/soundboard/soundboard_cubit.dart';
import '../../../common/popover_surface.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';
import 'widgets/sound_clip_button.dart';
import 'widgets/soundboard_listener_controls.dart';

/// The clips, while in a call.
///
/// Named tiles, three to a row (two on a phone), rather than a grid of
/// glyphs: what a person is looking for here is a name, under time pressure,
/// and a wall of emoji is a puzzle. One long column grew as tall as the
/// window on a server with many clips, so the tiles share rows and the grid
/// scrolls under a fixed height. It stays open after a press — pressing two
/// in a row is the normal case, and a picker that closed each time would make
/// that four taps.
///
/// Two shells, one list. On a pointer platform it is a card anchored to the
/// button, which is the right object there. On a phone it is the body of a
/// bottom sheet: a hand-rolled overlay pinned to a control at the bottom of
/// the screen is a card under the thumb that opened it.
class SoundboardPopover extends StatelessWidget {
  /// The most the whole card may take — on a short window, what there is
  /// between the button and the top of the screen. The clip list gives up
  /// the space, so a cramped window shortens the list instead of pushing
  /// the header off the top, which is what an unclamped `bottom:` did.
  final double? maxHeight;

  /// A sheet rather than a card: bigger rows, no surface of its own.
  final bool compact;

  const SoundboardPopover({super.key, this.maxHeight, this.compact = false});

  static const double width = 440;

  /// The most the clips take on a pointer platform: seven rows and half of
  /// the eighth, so a longer board shows that it scrolls. A short window
  /// takes it lower ([maxHeight]); a tall one no longer lets it grow.
  static const double _listHeight = 7.5 * (_tileHeight + _gap);

  static const double _tileHeight = 38;
  static const double _gap = 4;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: context.theme.textPrimary.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(K.radiusPill),
                ),
              ),
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: _body(context),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: width,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight ?? double.infinity),
        child: PopoverSurface(
          padding: const EdgeInsets.all(12),
          child: _body(context),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final theme = context.theme;

    // Rebuilt when the viewer's own permissions move, not only when the
    // library does: both of these were read once as the picker opened and
    // passed in, so a role granted or revoked mid-call left it wrong in
    // whichever direction it was wrong.
    //
    // On the library's own server — the call's, during one — since that is
    // where a press is played from, whichever server is open.
    final serverId = context.select<SoundboardCubit, String?>(
      (c) => c.state.serverId,
    );
    // In a select rather than a builder's filter, which would hold the id
    // from before the library loaded (AGENTS.md, *ServerScope*).
    final permissions = context.select<ServerCubit, UserPermissions?>(
      (cubit) => cubit.state.permissionsOn(serverId),
    );
    // Playing is the call's channel's to allow (`channel_overrides`), and
    // needs Speak there too (`SoundboardCubit.mayPlay`); managing the library
    // is the server's.
    final callId = context.select<LiveKitCubit, String?>(
      (c) => c.state.currentChannelId,
    );
    final here = context.select<ServerCubit, UserPermissions?>(
      (cubit) => cubit.state.permissionsIn(serverId, callId),
    );
    final canPlay = here != null && SoundboardCubit.mayPlay(here);
    final canManage =
        permissions?.can(ServerPermission.manageSoundboard) ?? false;
    // Say which one took it: the call's channel can deny what the server gives.
    final channelTookIt =
        !canPlay && permissions != null && SoundboardCubit.mayPlay(permissions);

    return BlocBuilder<SoundboardCubit, SoundboardState>(
      builder: (context, state) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'SOUNDBOARD',
              style: AppText.sectionLabel.copyWith(color: theme.textTertiary),
            ),
            SizedBox(height: compact ? 10 : 8),
            if (state.status == SoundboardStatus.loading)
              _note(context, 'Loading…')
            else if (state.status == SoundboardStatus.error)
              _note(context, state.error ?? 'Could not load the clips.')
            else if (state.isEmpty)
              // The button is only shown on an empty board to somebody
              // who can fill it, so telling *them* that somebody who can
              // manage the server does it is the app talking about the
              // reader in the third person.
              _note(
                context,
                canManage
                    ? 'No clips yet. Add one under Manage server → '
                          'Soundboard.'
                    : 'No clips yet. Somebody who can manage the server '
                          'adds them under Manage server → Soundboard.',
              )
            else ...[
              if (!canPlay)
                _note(
                  context,
                  '${channelTookIt ? 'This channel doesn\'t let you play clips' : 'You cannot play clips on this server'}'
                  ' — everything below is somebody else\'s to press.',
                ),
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: compact ? double.infinity : _listHeight,
                  ),
                  child: GridView.builder(
                    shrinkWrap: true,
                    itemCount: state.sounds.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: compact ? 2 : 3,
                      mainAxisExtent: compact ? 56 : _tileHeight,
                      mainAxisSpacing: compact ? 6 : _gap,
                      crossAxisSpacing: compact ? 6 : _gap,
                    ),
                    itemBuilder: (context, i) {
                      final sound = state.sounds[i];
                      return SoundClipButton(
                        key: ValueKey(sound.id),
                        sound: sound,
                        compact: compact,
                        justPressed: state.pressed.contains(sound.id),
                        onTap: canPlay
                            ? () => context.read<SoundboardCubit>().press(sound)
                            : null,
                      );
                    },
                  ),
                ),
              ),
            ],
            SizedBox(height: compact ? 8 : 6),
            Divider(color: theme.borderPrimary, height: compact ? 15 : 13),
            SoundboardListenerControls(compact: compact),
          ],
        );
      },
    );
  }

  Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: AppText.rowQuiet.copyWith(color: context.theme.textTertiary),
    ),
  );
}
