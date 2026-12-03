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
import 'widgets/soundboard_clip_list.dart';
import 'widgets/soundboard_listener_controls.dart';
import 'widgets/soundboard_search_field.dart';

/// The clips, while in a call.
///
/// A list rather than a grid of glyphs: what a person is looking for here is
/// a name, under time pressure, and a wall of emoji is a puzzle. A field at
/// the top finds one by name, and the list stops at a fixed height and
/// scrolls. It stays open after a press — pressing two in a row is the
/// normal case, and a picker that closed each time would make that four
/// taps.
///
/// Two shells, one list. On a pointer platform it is a card anchored to the
/// button, which is the right object there. On a phone it is the body of a
/// bottom sheet: a hand-rolled overlay pinned to a control at the bottom of
/// the screen is a card under the thumb that opened it.
class SoundboardPopover extends StatefulWidget {
  /// The most the whole card may take — on a short window, what there is
  /// between the button and the top of the screen. The clip list gives up
  /// the space, so a cramped window shortens the list instead of pushing
  /// the header off the top, which is what an unclamped `bottom:` did.
  final double? maxHeight;

  /// A sheet rather than a card: bigger rows, no surface of its own.
  final bool compact;

  const SoundboardPopover({super.key, this.maxHeight, this.compact = false});

  static const double width = 320;

  /// The most the clips take on a pointer platform: eight rows and a bit of
  /// the ninth, so a longer board shows that it scrolls. Before, the card
  /// always passed down the room above its button, so this never applied and
  /// a full board grew as tall as the window.
  static const double _listHeight = 320;

  /// The card's side inset. The list's is smaller on the right: its
  /// scrollbar has a lane there of its own (`SoundboardClipList`).
  static const double _inset = 14;

  @override
  State<SoundboardPopover> createState() => _SoundboardPopoverState();
}

class _SoundboardPopoverState extends State<SoundboardPopover> {
  /// What the find field holds: which clips the list shows. The card's own
  /// business, gone when it closes.
  String _query = '';

  bool get compact => widget.compact;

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
      width: SoundboardPopover.width,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: widget.maxHeight ?? double.infinity,
        ),
        child: PopoverSurface(child: _body(context)),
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

    // The phone's sheet pads its body already; the card insets each part.
    final inset = compact ? 0.0 : SoundboardPopover._inset;

    return BlocBuilder<SoundboardCubit, SoundboardState>(
      builder: (context, state) {
        final ready =
            state.status != SoundboardStatus.loading &&
            state.status != SoundboardStatus.error &&
            !state.isEmpty;
        final query = _query.trim().toLowerCase();
        final shown = query.isEmpty
            ? state.sounds
            : [
                for (final sound in state.sounds)
                  if (sound.name.toLowerCase().contains(query)) sound,
              ];

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(inset, inset, inset, 10),
              child: Row(
                spacing: 8,
                children: [
                  Text(
                    'SOUNDBOARD',
                    style: AppText.sectionLabel.copyWith(
                      color: theme.textTertiary,
                    ),
                  ),
                  if (ready) _count(context, state.sounds.length),
                ],
              ),
            ),
            if (state.status == SoundboardStatus.loading)
              _note(context, 'Loading…', inset)
            else if (state.status == SoundboardStatus.error)
              _note(context, state.error ?? 'Could not load the clips.', inset)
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
                inset,
              )
            else ...[
              Padding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
                child: SoundboardSearchField(
                  compact: compact,
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              if (!canPlay)
                _note(
                  context,
                  '${channelTookIt ? 'This channel doesn\'t let you play clips' : 'You cannot play clips on this server'}'
                  ' — everything below is somebody else\'s to press.',
                  inset,
                ),
              if (shown.isEmpty)
                _note(context, 'No clip called “${_query.trim()}”.', inset)
              else
                Flexible(
                  child: Padding(
                    // Less on the right: the list's scrollbar lane is there.
                    padding: EdgeInsets.only(
                      left: compact ? 0 : 9,
                      right: compact ? 0 : 3,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: compact
                            ? double.infinity
                            : SoundboardPopover._listHeight,
                      ),
                      child: SoundboardClipList(
                        sounds: shown,
                        pressed: state.pressed,
                        compact: compact,
                        onPress: canPlay
                            ? context.read<SoundboardCubit>().press
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 8),
            Divider(color: theme.borderPrimary, height: 1),
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 10, inset, compact ? 0 : 12),
              child: SoundboardListenerControls(compact: compact),
            ),
          ],
        );
      },
    );
  }

  /// How many clips the board holds, beside its name.
  Widget _count(BuildContext context, int count) {
    final theme = context.theme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: theme.bgHover,
        borderRadius: BorderRadius.circular(K.radiusPill),
      ),
      child: Text(
        '$count',
        style: AppText.figure.copyWith(color: theme.textTertiary),
      ),
    );
  }

  Widget _note(BuildContext context, String text, double inset) => Padding(
    padding: EdgeInsets.fromLTRB(inset, 0, inset, 6),
    child: Text(
      text,
      style: AppText.rowQuiet.copyWith(color: context.theme.textTertiary),
    ),
  );
}
