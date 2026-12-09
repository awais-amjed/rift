import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/server_user.dart';
import '../../../../../../data/constants.dart';
import '../../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../../common/user_avatar.dart';
import '../../../../../theme/app_motion.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';

/// Your avatar in the dock, and the way into the profile editor.
///
/// It has no way of saying it is a control: a picture of a person is a picture
/// of a person, and an ink highlight can't help here the way it can elsewhere
/// — the avatar it would sit behind is opaque, so the ripple is drawn and then
/// painted over. It lifts itself instead, and says what the click does while
/// it's at it: the picture dims under the pointer and a pencil comes up over
/// it. A highlight would only have raised the question this answers.
///
/// With no server there is no profile to edit — one is a server's — so a null
/// [onTap] leaves the avatar a plain picture, with no pencil and no tooltip.
/// The editor it opened had nowhere to save, and its Save threw.
class DockAvatarButton extends StatefulWidget {
  final ServerUser? user;
  final VoidCallback? onTap;

  const DockAvatarButton({super.key, required this.user, required this.onTap});

  @override
  State<DockAvatarButton> createState() => _DockAvatarButtonState();
}

class _DockAvatarButtonState extends State<DockAvatarButton> {
  static const double _size = K.avatarDock;

  bool _hovering = false;
  final GlobalKey _avatarKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    // The avatar's own corner, from the same ratio it uses, rather than a
    // literal that drifts the first time an avatar changes size.
    final radius = BorderRadius.circular(_size * K.avatarRadiusRatio);

    final button = Material(
      type: MaterialType.transparency,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: radius,
        onTap: widget.onTap,
        onHover: widget.onTap == null
            ? null
            : (value) => setState(() => _hovering = value),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            _dimmed(
              themeState,
              UserAvatar(
                avatarPath: widget.user?.avatarPath,
                name: widget.user?.displayName ?? 'Guest',
                // By id, as everywhere else: seeded by name, you were one
                // colour here and another to everybody else.
                seed: widget.user?.id,
                size: _size,
              ),
            ),
            Positioned.fill(child: _pencil(themeState)),
            Positioned(right: -2, bottom: -2, child: _statusDot(themeState)),
          ],
        ),
      ),
    );
    if (widget.onTap == null) return button;
    return Tooltip(
      message: 'Edit profile',
      waitDuration: K.tooltipDelay,
      child: button,
    );
  }

  /// Dims the picture rather than tinting it: an avatar can be a dark gradient
  /// or a bright photograph, and only darkening reads the same on both.
  ///
  /// Darkens the avatar's own pixels rather than laying a box over them. A
  /// box has an edge of its own, and the avatar's bright edge showed round it
  /// as a coloured rim along the bottom.
  ///
  /// Only while there is something to darken: a filter draws what it holds
  /// into a layer of its own every frame, and the dock is on screen all the
  /// time. The key carries the avatar in and out of the filter without
  /// building it again, which would flash its initial on every hover.
  Widget _dimmed(ThemeState themeState, Widget avatar) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _hovering ? 1 : 0),
      duration: AppMotion.react,
      child: KeyedSubtree(key: _avatarKey, child: avatar),
      builder: (context, t, child) => t == 0
          ? child!
          : ColorFiltered(
              colorFilter: ColorFilter.mode(
                themeState.bgPrimary.withValues(alpha: 0.62 * t),
                BlendMode.srcATop,
              ),
              child: child,
            ),
    );
  }

  Widget _pencil(ThemeState themeState) {
    return AnimatedOpacity(
      opacity: _hovering ? 1 : 0,
      duration: AppMotion.react,
      child: Center(
        child: Icon(
          Icons.edit_rounded,
          size: K.iconInline,
          color: themeState.textPrimary,
        ),
      ),
    );
  }

  /// Ringed in the panel colour, not the dock's, so the dot reads as punched
  /// through the avatar rather than stuck on it.
  Widget _statusDot(ThemeState themeState) {
    return Container(
      width: 11,
      height: 11,
      decoration: BoxDecoration(
        color: widget.user != null
            ? CustomColors.userStatusOnline
            : themeState.textQuaternary,
        shape: BoxShape.circle,
        border: Border.all(color: themeState.bgSecondary, width: 2.5),
      ),
    );
  }
}
