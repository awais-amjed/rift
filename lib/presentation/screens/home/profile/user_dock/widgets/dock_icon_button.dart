import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../responsive/shell_scope.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';

/// One of the small square controls on the right of the user dock.
///
/// [isError] is for states you are *in* rather than actions — muted, deafened.
/// They keep a standing tint instead of only colouring the glyph, so the state
/// is visible at a glance in a row of otherwise identical buttons.
class DockIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool isError;

  /// Null while it can't be pressed: dimmed, and no ink or hand.
  final VoidCallback? onTap;

  const DockIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);
    // A thumb's target on a phone, where mute and deafen are the controls
    // pressed most often and the dock is the only place they live; a
    // pointer's on a desktop, where the dock is a strip of chrome.
    final size = context.layoutMode.isCompact
        ? K.touchTargetMin
        : K.iconButtonSmall;

    return Tooltip(
      message: tooltip,
      waitDuration: K.tooltipDelay,
      child: Material(
        color: isError
            ? CustomColors.error.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: radius,
          hoverColor: themeState.bgActive,
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: size == K.touchTargetMin ? K.iconButton : K.iconRow,
              color: isError
                  ? CustomColors.error
                  : onTap == null
                  ? themeState.textTertiary
                  : themeState.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
