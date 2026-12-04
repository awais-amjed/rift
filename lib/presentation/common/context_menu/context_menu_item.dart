import 'package:material_ui/material_ui.dart';

import '../../../data/constants.dart';
import '../../theme/app_text.dart';
import '../../theme/custom_colors.dart';
import '../../theme/theme_context.dart';
import 'context_menu_sheet.dart';

/// One row in a context menu.
///
/// Destructive items carry a standing red wash rather than only red text —
/// in a list of otherwise identical rows, colour alone on a 14px label is too
/// easy to miss on the way to clicking it.
///
/// Something you switch on keeps the same label either way and carries the
/// red wash while it is on ([isOn]). An amber "on" was tried and did not
/// read better (Dec 3).
class ContextMenuItem extends StatelessWidget {
  /// Null for a row that is only a choice among words — a bot's menu
  /// options — where an icon per row would be made up.
  final IconData? icon;
  final String label;
  final bool isDangerous;

  /// Whether the setting this row switches is on.
  final bool isOn;

  /// Null greys the row out: a choice that does not apply right now, kept in
  /// its place so a menu reads the same each time it opens — a text field's
  /// Cut with nothing selected.
  final VoidCallback? onTap;

  /// Trailing widget — an unread count on "Mark as read", a shortcut hint.
  final Widget? trailing;

  const ContextMenuItem({
    super.key,
    this.icon,
    required this.label,
    required this.onTap,
    this.isDangerous = false,
    this.isOn = false,
    this.trailing,
  }) : assert(!(isDangerous && isOn));

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final wash = isDangerous || isOn ? CustomColors.error : null;
    final color = onTap == null
        ? themeState.textQuaternary
        : wash != null
        ? themeState.statusInk(wash)
        : themeState.textSecondary;
    final radius = BorderRadius.circular(K.radiusRow);
    // A thumb's row in a sheet: past the 44px floor by padding, with the
    // label at row size rather than a pointer menu's quieter one.
    final inSheet = ContextMenuPresentation.isSheet(context);

    return Material(
      color: wash?.withValues(alpha: 0.07) ?? Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: radius,
        hoverColor: wash?.withValues(alpha: 0.14) ?? themeState.bgHover,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: inSheet ? 14 : 8,
          ),
          child: Row(
            spacing: inSheet ? 14 : 10,
            children: [
              if (icon != null)
                Icon(icon, size: inSheet ? 19 : 15, color: color),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (inSheet ? AppText.row : AppText.rowQuiet).copyWith(
                    color: color,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
