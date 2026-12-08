import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/played_game.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/running_game/running_game_cubit.dart';
import '../../../../../logic/cubits/screenshare/screenshare_cubit.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import 'share_starter.dart';

/// "Share Counter-Strike 2" in the call bar while a game runs (#26). It opens
/// the share dialog on that game and never starts a share by itself: one
/// started by accident is the worst mistake sharing can make.
///
/// Brings its own gap after it, since it is there only some of the time.
class ShareGameButton extends StatelessWidget {
  /// The bar has room for words ([showsWords]).
  final bool showLabel;

  const ShareGameButton({super.key, required this.showLabel});

  /// A long name stops here rather than widening the bar.
  static const _maxLabelWidth = 180.0;

  /// Whether the bar has room for the words: see [K.callBarGameLabelWidth].
  static bool showsWords({required bool compact, required double width}) =>
      !compact && width >= K.callBarGameLabelWidth;

  /// Offered while a [game] runs, nothing is shared or on its way, and the
  /// channel lets you share.
  static bool offers({
    required PlayedGame? game,
    required ScreenshareStatus share,
    required bool mayShare,
  }) =>
      game != null &&
      mayShare &&
      (share == ScreenshareStatus.idle || share == ScreenshareStatus.error);

  @override
  Widget build(BuildContext context) {
    final game = context.select<RunningGameCubit, PlayedGame?>(
      (c) => c.state.game,
    );
    final share = context.select<ScreenshareCubit, ScreenshareStatus>(
      (c) => c.state.status,
    );
    final mayShare = ShareStarter.mayShare(context);
    if (game == null || !offers(game: game, share: share, mayShare: mayShare)) {
      return const SizedBox.shrink();
    }
    final icon = context.select<RunningGameCubit, Uint8List?>(
      (c) => c.state.icon,
    );
    final theme = context.theme;
    final words = 'Share ${game.name}';
    final radius = BorderRadius.circular(K.radiusRow);
    final chip = Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: radius,
        hoverColor: theme.bgHover,
        onTap: () => ShareStarter.start(context, game: game),
        child: SizedBox(
          height: K.controlHeight,
          width: showLabel ? null : K.controlHeight,
          child: showLabel
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      _Icon(bytes: icon, size: K.iconButton),
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: _maxLabelWidth,
                        ),
                        child: Text(
                          words,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.label.copyWith(
                            color: theme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Center(
                  child: _Icon(bytes: icon, size: K.iconLarge),
                ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      // Without its words the chip says them on hover.
      child: showLabel ? chip : Tooltip(message: words, child: chip),
    );
  }
}

/// The game's own icon, or a controller where it has none.
class _Icon extends StatelessWidget {
  final Uint8List? bytes;
  final double size;

  const _Icon({required this.bytes, required this.size});

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.sports_esports_outlined,
      size: size,
      color: context.theme.textSecondary,
    );
    return switch (bytes) {
      final bytes? => Image.memory(
        bytes,
        width: size,
        height: size,
        errorBuilder: (_, _, _) => fallback,
      ),
      null => fallback,
    };
  }
}
