import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../theme/app_text.dart';
import '../theme/custom_colors.dart';
import '../theme/theme_context.dart';
import 'app_button_height.dart';
import 'loading_dots.dart';

/// How much weight an [AppButton] carries. See its comment for how each looks.
enum AppButtonVariant { primary, secondary, danger }

/// Themed button used throughout the app.
///
/// The three variants differ only in how they carry weight: primary is the
/// flat accent, danger is a flat red, and secondary is a hairline ring over
/// a barely-there fill so it recedes beside either of them. No gradient and
/// no glow on the primary — the accent is the ornament.
class AppButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final bool isLoading;
  final Widget? icon;
  final bool expanded;

  /// At the far end, the label then reading from the start: the shortcut
  /// that does the same, on a button that is also a key (`ClipsCard`).
  final Widget? trailing;

  /// Defaults to what an enclosing [AppButtonHeight] asks for — a compact
  /// group of them — and otherwise to [K.controlHeight], which fields share, so a
  /// button lines up beside them without being told to.
  final double? height;

  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = AppButtonVariant.primary,
    this.isLoading = false,
    this.icon,
    this.expanded = false,
    this.height,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final height =
        this.height ?? AppButtonHeight.of(context) ?? K.controlHeight;
    final isPrimary = variant == AppButtonVariant.primary;
    final enabled = !isLoading && onPressed != null;
    final trailing = this.trailing;

    final fgColor = switch (variant) {
      AppButtonVariant.primary => themeState.onPrimary,
      AppButtonVariant.secondary => themeState.textSecondary,
      AppButtonVariant.danger => CustomColors.onError,
    };

    Widget child = isLoading
        ? LoadingDots(color: fgColor, dotSize: 4)
        : Row(
            mainAxisSize: trailing == null
                ? MainAxisSize.min
                : MainAxisSize.max,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 7)],
              // Flexible, so a label longer than the width it was given
              // ellipsises instead of overflowing. Callers hand these buttons
              // a hard width all the time — a dialog's action row divides its
              // width evenly — and a button has no say in that, so it must not
              // be able to break the layout it's put in.
              Flexible(
                fit: trailing == null ? FlexFit.loose : FlexFit.tight,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: trailing == null
                      ? TextAlign.center
                      : TextAlign.start,
                  style: AppText.row.copyWith(
                    // Secondary is the quiet option, and carrying less weight
                    // is most of what makes it read that way.
                    fontWeight: variant == AppButtonVariant.secondary
                        ? FontWeight.w600
                        : FontWeight.w700,
                    color: fgColor,
                  ),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing],
            ],
          );

    Widget button = FilledButton(
      onPressed: isLoading ? null : onPressed,
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (isPrimary) {
            return states.contains(WidgetState.hovered)
                ? themeState.primaryHover
                : themeState.primary;
          }
          if (variant == AppButtonVariant.danger) {
            return states.contains(WidgetState.hovered)
                ? CustomColors.errorDark
                : CustomColors.error;
          }
          return states.contains(WidgetState.hovered)
              ? themeState.bgActive
              : themeState.bgHover;
        }),
        foregroundColor: WidgetStatePropertyAll(fgColor),
        // The variants already carry their own hover fill above; Material's
        // extra wash on top would only mud them.
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        // The end the trailing chip sits at closes in on it, as a field's
        // end does on its clear button.
        padding: WidgetStatePropertyAll(
          EdgeInsets.only(left: 18, right: trailing == null ? 18 : 8),
        ),
        // Pinned top and bottom rather than via `fixedSize`, which would also
        // stretch the width to infinity.
        minimumSize: WidgetStatePropertyAll(Size(0, height)),
        maximumSize: WidgetStatePropertyAll(Size(double.infinity, height)),
        // Material otherwise pads every button out to a 48px tap target,
        // which would quietly undo the height above.
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // And density is a *second*, separate subtraction that shrinkWrap
        // does not cover: Material applies the theme's visual density to a
        // button's constraints and to nothing else around it. On a desktop
        // the adaptive default is `VisualDensity.compact` — −2 vertical,
        // which is −8px — so every button in the app was eight pixels
        // shorter than the height it was handed, while the plain containers
        // it lines up with were not. A `QuietDangerButton` at
        // [K.controlHeight] under an `AppButton` at the same number came out
        // 44 against 36. Standard means the height above is the height that
        // gets drawn; `test/app_button_height_test.dart` measures it.
        visualDensity: VisualDensity.standard,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(K.radiusRow),
          ),
        ),
        // A keyboard user has to see where Tab went; the hover fills above
        // are pointer-only and the overlay is off.
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return BorderSide(
              color: themeState.textPrimary,
              width: K.focusRingWidth,
            );
          }
          return variant == AppButtonVariant.secondary
              ? BorderSide(color: themeState.borderElevated)
              : null;
        }),
      ),
      child: child,
    );

    // Dimmed as a whole rather than by swapping the fill, so a disabled button
    // keeps its shape instead of turning into a different-looking control.
    if (!enabled) button = Opacity(opacity: 0.45, child: button);

    return expanded ? SizedBox(width: double.infinity, child: button) : button;
  }
}
