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
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../../../controls/screen_share/share_starter.dart';
import 'dock_icon_button.dart';

/// What [DockGameCard] shows: [starting] and [stopping] keep the card, its
/// button off, so a share starting or stopping does not fold it away and
/// open it again.
enum DockGameShows { nothing, offer, starting, sharing, stopping }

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
  /// and the channel lets you share, "Sharing" while the share is the game's
  /// window ([sharedPid], which a Wayland portal and the Mac never tell), and
  /// nothing while something else is shared. While a share starts the card
  /// stays unless it is plainly another window's; while one stops it stays
  /// only if it was the game's.
  static DockGameShows showsFor({
    required PlayedGame? game,
    required bool inCall,
    required ScreenshareStatus share,
    required bool mayShare,
    required int? sharedPid,
  }) {
    if (game == null || !inCall) return DockGameShows.nothing;
    final isGame = sharedPid != null && game.pids.contains(sharedPid);
    return switch (share) {
      ScreenshareStatus.idle || ScreenshareStatus.error =>
        mayShare ? DockGameShows.offer : DockGameShows.nothing,
      ScreenshareStatus.connecting =>
        mayShare && (sharedPid == null || isGame)
            ? DockGameShows.starting
            : DockGameShows.nothing,
      ScreenshareStatus.sharing =>
        isGame ? DockGameShows.sharing : DockGameShows.nothing,
      ScreenshareStatus.stopping =>
        isGame ? DockGameShows.stopping : DockGameShows.nothing,
    };
  }

  @override
  Widget build(BuildContext context) {
    final game = context.select<RunningGameCubit, PlayedGame?>(
      (c) => c.state.game,
    );
    // Read here and handed down, so a card fading out after the game quits
    // keeps its icon rather than the fallback.
    final icon = context.select<RunningGameCubit, Uint8List?>(
      (c) => c.state.icon,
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
              icon: icon,
              shows: shows,
            ),
    );
  }
}

class _Card extends StatelessWidget {
  final PlayedGame game;
  final Uint8List? icon;
  final DockGameShows shows;

  const _Card({
    super.key,
    required this.game,
    required this.icon,
    required this.shows,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final sharing =
        shows == DockGameShows.sharing || shows == DockGameShows.stopping;
    final words = switch (shows) {
      DockGameShows.starting => 'Starting a share…',
      DockGameShows.sharing => 'Sharing',
      DockGameShows.stopping => 'Stopping…',
      _ => 'Not sharing',
    };
    final busy =
        shows == DockGameShows.starting || shows == DockGameShows.stopping;
    return Container(
      // None above, like the dock's: the list above ends at its edge. Flat,
      // as the dock is since it stopped floating.
      margin: const EdgeInsets.fromLTRB(
        K.dockInset,
        0,
        K.dockInset,
        K.dockPadding,
      ),
      padding: const EdgeInsets.all(K.dockPadding),
      decoration: ShapeDecoration(
        color: theme.bgHover,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(K.radiusCard),
          side: BorderSide(color: theme.borderElevated),
        ),
      ),
      child: Row(
        spacing: K.dockRowSpacing,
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
                  words,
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
              onTap: busy
                  ? null
                  : () => unawaited(
                      context.read<ScreenshareCubit>().stopScreenShare(),
                    ),
            )
          else
            DockIconButton(
              icon: Icons.screen_share_outlined,
              tooltip: 'Share ${game.name}',
              onTap: busy
                  ? null
                  : () => ShareStarter.start(context, game: game),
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
