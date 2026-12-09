import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/played_game.dart';
import '../../../../../../data/constants.dart';
import '../../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../../logic/cubits/running_game/running_game_cubit.dart';
import '../../../../../../logic/cubits/screenshare/screenshare_cubit.dart';
import '../../../../../theme/app_motion.dart';
import '../../../../../theme/app_shadows.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../../../controls/screen_share/share_starter.dart';
import 'dock_icon_button.dart';

/// What [DockGameCard] shows.
enum DockGameShows { nothing, offer, sharing }

/// The game you are playing, on a card above the call in the sidebar's dock
/// (#26), with a button to share it. Above the call rather than in the call
/// bar, where the game was one more chip in a row of controls about the call.
///
/// The button opens the share dialog on that game and never starts a share by
/// itself: one started by accident is the worst mistake sharing can make.
/// While the game is what is shared, the card says so and offers Stop.
class DockGameCard extends StatelessWidget {
  const DockGameCard({super.key});

  /// Shown in a call while a [game] runs: the offer while nothing is shared
  /// or on its way and the channel lets you share, "Sharing" while the share
  /// is the game's window ([sharedPid], which a Wayland portal never tells),
  /// and nothing while something else is shared.
  static DockGameShows showsFor({
    required PlayedGame? game,
    required bool inCall,
    required ScreenshareStatus share,
    required bool mayShare,
    required int? sharedPid,
  }) {
    if (game == null || !inCall) return DockGameShows.nothing;
    if (share == ScreenshareStatus.sharing) {
      return sharedPid != null && game.pids.contains(sharedPid)
          ? DockGameShows.sharing
          : DockGameShows.nothing;
    }
    final idle =
        share == ScreenshareStatus.idle || share == ScreenshareStatus.error;
    return idle && mayShare ? DockGameShows.offer : DockGameShows.nothing;
  }

  @override
  Widget build(BuildContext context) {
    final game = context.select<RunningGameCubit, PlayedGame?>(
      (c) => c.state.game,
    );
    final inCall = context.select<LiveKitCubit, bool>(
      (c) => c.state.connectionState == LiveKitConnectionState.connected,
    );
    final share = context.select<ScreenshareCubit, (ScreenshareStatus, int?)>(
      (c) => (c.state.status, c.state.settings?.selectedVideoSourcePid),
    );
    final shows = showsFor(
      game: game,
      inCall: inCall,
      share: share.$1,
      mayShare: ShareStarter.mayShare(context),
      sharedPid: share.$2,
    );
    return AnimatedSwitcher(
      duration: AppMotion.enter,
      switchInCurve: AppMotion.arrive,
      switchOutCurve: AppMotion.arrive,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SizeTransition(
          sizeFactor: animation,
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      ),
      // One key while there is a card, so starting a share changes its
      // words in place rather than folding it and opening it again.
      child: game == null || shows == DockGameShows.nothing
          ? const SizedBox(width: double.infinity)
          : _Card(
              key: const ValueKey('game'),
              game: game,
              sharing: shows == DockGameShows.sharing,
            ),
    );
  }
}

class _Card extends StatelessWidget {
  final PlayedGame game;
  final bool sharing;

  const _Card({super.key, required this.game, required this.sharing});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final icon = context.select<RunningGameCubit, Uint8List?>(
      (c) => c.state.icon,
    );
    return Container(
      // The dock below brings its own 10 all round, so this leaves the same
      // gap between the two cards as round them.
      margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      padding: const EdgeInsets.all(8),
      decoration: ShapeDecoration(
        color: theme.bgHover,
        shadows: AppShadows.floatingBar,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(K.radiusCard),
          side: BorderSide(color: theme.borderElevated),
        ),
      ),
      child: Row(
        spacing: 9,
        children: [
          SizedBox.square(
            dimension: K.avatarDock,
            child: _Icon(bytes: icon),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  game.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.strong.copyWith(color: theme.textPrimary),
                ),
                Text(
                  sharing ? 'Sharing' : 'Not sharing',
                  maxLines: 1,
                  style: AppText.meta.copyWith(color: theme.textTertiary),
                ),
              ],
            ),
          ),
          if (sharing)
            DockIconButton(
              icon: Icons.stop_screen_share_outlined,
              tooltip: 'Stop sharing',
              isError: true,
              onTap: () =>
                  unawaited(context.read<ScreenshareCubit>().stopScreenShare()),
            )
          else
            DockIconButton(
              icon: Icons.screen_share_outlined,
              tooltip: 'Share ${game.name}',
              onTap: () => ShareStarter.start(context, game: game),
            ),
        ],
      ),
    );
  }
}

/// The game's own icon, or a controller where it has none.
class _Icon extends StatelessWidget {
  final Uint8List? bytes;

  const _Icon({required this.bytes});

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.sports_esports_outlined,
      size: K.iconLarge,
      color: context.theme.textSecondary,
    );
    return switch (bytes) {
      final bytes? => Image.memory(bytes, errorBuilder: (_, _, _) => fallback),
      null => Center(child: fallback),
    };
  }
}
