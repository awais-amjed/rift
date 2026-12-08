import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/played_game.dart';
import '../../../../../data/constants.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// The game the share dialog's game form shares (#26), in place of the
/// Entire screen and A window cards. Not a button: the page's Share is the
/// action, so that one press never starts a share by itself.
class ShareGameCard extends StatelessWidget {
  final PlayedGame game;

  /// The game's icon, from `RunningGameCubit`; null for one with none.
  final Uint8List? icon;

  /// A picture of its window, where Rift can take one (Windows, X11).
  final Uint8List? thumbnail;

  /// Its window was looked for and is not open yet, as while a game loads.
  final bool windowMissing;

  const ShareGameCard({
    super.key,
    required this.game,
    this.icon,
    this.thumbnail,
    this.windowMissing = false,
  });

  /// The kind cards' height, so the page does not jump between forms.
  static const _height = 188.0;
  static const _iconSize = 44.0;
  static const _smallIconSize = 20.0;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final picture = thumbnail;
    final name = Text(
      game.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppText.panelTitle.copyWith(color: theme.textPrimary),
    );
    return Container(
      height: _height,
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.bgTertiary,
        borderRadius: BorderRadius.circular(K.radiusCard),
        border: Border.all(color: theme.borderPrimary),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 10,
        children: [
          if (picture != null)
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(K.radiusRow),
                child: Image.memory(picture, fit: BoxFit.contain),
              ),
            )
          else
            _GameIcon(icon: icon, size: _iconSize),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (picture != null) _GameIcon(icon: icon, size: _smallIconSize),
              Flexible(child: name),
            ],
          ),
          if (windowMissing)
            Text(
              'Its window isn\'t open yet',
              style: AppText.secondary.copyWith(color: theme.textTertiary),
            ),
        ],
      ),
    );
  }
}

/// A game's own icon, or a controller where it has none.
class _GameIcon extends StatelessWidget {
  final Uint8List? icon;
  final double size;

  const _GameIcon({required this.icon, required this.size});

  @override
  Widget build(BuildContext context) => switch (icon) {
    final bytes? => Image.memory(
      bytes,
      width: size,
      height: size,
      // A broken icon is no reason to lose the card.
      errorBuilder: (_, _, _) => _fallback(context),
    ),
    null => _fallback(context),
  };

  Widget _fallback(BuildContext context) => Icon(
    Icons.sports_esports_outlined,
    size: size,
    color: context.theme.accentBright,
  );
}
