import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart'
    show DragToMoveArea, WindowEvent, WindowMaximizedEvent, WindowRestoredEvent;

import '../../../data/constants.dart';
import '../../../logic/cubits/app/app_cubit.dart';
import '../../../logic/cubits/network/network_cubit.dart';
import '../../../logic/cubits/server_reach/server_reach_cubit.dart';
import '../../../logic/services/app_window.dart';
import '../../../logic/services/host_platform.dart';
import '../../../logic/services/window_dim.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_text.dart';
import '../../theme/custom_colors.dart';
import '../../theme/media_colors.dart';
import '../../theme/theme_context.dart';
import '../app_mark.dart';
import '../status_chip.dart';
import 'ducking_chip.dart';
import 'model_download_chip.dart';
import 'update_chip.dart';
import 'window_button.dart';

/// Over the widget budget and one job: the window's own chrome and its
/// connection chip.
///
/// The window's own chrome: brand mark on the left, window controls on the
/// right, everything between draggable. On a Mac the window controls are the
/// system's, at the left, and the brand starts past them.
///
/// It paints no background of its own when pinned — the canvas shows through,
/// so the bar reads as part of the workspace rather than a bar bolted to the
/// top of it. In overlay mode it takes a translucent fill, because there it is
/// floating over content and needs an edge.
///
/// So pinned, its ink sits on whatever is under it, and when a dialog or a
/// drawer dims the window that is the dim ([WindowDim]): the ink turns to
/// [MediaColors] for as long as it lasts, as anything on the scrim does.
class AppTitleBar extends StatefulWidget {
  final double height;

  /// Whether the bar is permanently pinned (vs. shown as a hover overlay).
  final bool pinned;

  /// Called when the user hides / unpins the bar.
  final VoidCallback? onHide;

  /// Called when the user pins the bar while in overlay mode.
  final VoidCallback? onShow;

  const AppTitleBar({
    super.key,
    this.height = K.titleBarHeight,
    this.pinned = true,
    this.onHide,
    this.onShow,
  });

  @override
  State<AppTitleBar> createState() => _AppTitleBarState();
}

class _AppTitleBarState extends State<AppTitleBar> {
  bool _isMaximized = AppWindow.isMaximized;

  StreamSubscription<WindowEvent>? _windowEvents;

  @override
  void initState() {
    super.initState();
    // Asked again rather than tracked: one `restored` event answers both
    // leaving maximised and leaving minimised.
    _windowEvents = AppWindow.events
        .where((e) => e is WindowMaximizedEvent || e is WindowRestoredEvent)
        .listen((_) => _syncMaximized());
  }

  @override
  void dispose() {
    unawaited(_windowEvents?.cancel());
    super.dispose();
  }

  void _syncMaximized() {
    final maximized = AppWindow.isMaximized;
    if (mounted && maximized != _isMaximized) {
      setState(() => _isMaximized = maximized);
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    // The bar is mounted in the root Overlay, above the Navigator, so
    // nothing here inherits a Scaffold's Material. Without one there is no
    // `DefaultTextStyle` but the framework's error style, which is what
    // strikes the wordmark through with a double yellow underline. Painting
    // no surface of its own, so the fill below still shows through.
    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.pinned
              ? Colors.transparent
              : themeState.bgSecondary.withValues(alpha: 0.72),
        ),
        child: SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              // Draggable region covering the full bar, under the controls.
              // Never const: its nullable `Window` is FFI-`Finalizable`, and
              // as a constant it broke every incremental compile with "A
              // const constructor can't have a body" (dart-lang/sdk#64487),
              // so `flutter test` failed after any edit until its cache went.
              // ignore: prefer_const_constructors
              Positioned.fill(
                child: DragToMoveArea(child: SizedBox.expand()),
              ),
              ListenableBuilder(
                listenable: WindowDim.changes,
                builder: (context, _) => TweenAnimationBuilder<Color?>(
                  duration: AppMotion.state,
                  tween: ColorTween(
                    end: widget.pinned && WindowDim.isOn
                        ? MediaColors.onMediaSecondary
                        : themeState.textTertiary,
                  ),
                  builder: (context, ink, _) => Stack(
                    children: [
                      Positioned(
                        left: HostPlatform.drawsSystemWindowButtons
                            ? K.titleBarSystemButtonsInset
                            : 16,
                        top: 0,
                        bottom: 0,
                        child: _buildBrand(ink!),
                      ),
                      Positioned(
                        right: 8,
                        top: 0,
                        bottom: 0,
                        child: _buildControls(ink),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBrand(Color ink) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AppMark(),
        const SizedBox(width: 8),
        Text(
          'Rift',
          style: AppText.row.copyWith(letterSpacing: 0.2, color: ink),
        ),
      ],
    );
  }

  Widget _buildControls(Color ink) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        const DuckingChip(),
        const ModelDownloadChip(),
        const UpdateChip(),
        const _ConnectionChip(),
        WindowButton(
          icon: widget.pinned
              ? Icons.expand_less_rounded
              : Icons.push_pin_outlined,
          tooltip: widget.pinned ? 'Hide title bar' : 'Pin title bar',
          ink: ink,
          onTap: () =>
              widget.pinned ? widget.onHide?.call() : widget.onShow?.call(),
        ),
        if (!HostPlatform.drawsSystemWindowButtons) ..._windowButtons(ink),
      ],
    );
  }

  /// Minimise, maximise and close, where the system draws none of its own.
  List<Widget> _windowButtons(Color ink) {
    return [
      WindowButton(
        icon: Icons.remove_rounded,
        tooltip: 'Minimize',
        ink: ink,
        onTap: AppWindow.minimize,
      ),
      WindowButton(
        icon: _isMaximized
            ? Icons.filter_none_rounded
            : Icons.crop_square_rounded,
        tooltip: _isMaximized ? 'Restore' : 'Maximize',
        ink: ink,
        onTap: _isMaximized ? AppWindow.unmaximize : AppWindow.maximize,
      ),
      WindowButton(
        icon: Icons.close_rounded,
        tooltip: 'Minimize to tray',
        ink: ink,
        onTap: AppWindow.hide,

        isClose: true,
      ),
    ];
  }
}

/// One line about the connection beside the window controls, or nothing.
///
/// "No internet" first: with no network every server is out of reach, and
/// naming one of them would point at the wrong thing. Otherwise the selected
/// server, if it can't be reached. Never both — two chips saying one problem
/// twice reads as two problems.
class _ConnectionChip extends StatelessWidget {
  const _ConnectionChip();

  @override
  Widget build(BuildContext context) {
    final networkDown = context.select<NetworkCubit, bool>(
      (c) => c.state.offline,
    );
    final showOffline = context.select<AppCubit, bool>(
      (c) => c.state.showOfflineChip,
    );
    final offline = networkDown && showOffline;
    final server = context.select<ServerReachCubit, String?>(
      (c) => c.state.unreachableName,
    );
    final chip = offline
        ? const StatusChip(
            icon: Icons.wifi_off_rounded,
            label: 'No internet',
            color: CustomColors.warning,
            tooltip:
                'This device is not connected to the internet. A server on '
                'your own network can still work; everything else waits until '
                'you are back online.',
          )
        : server != null
        ? StatusChip(
            icon: Icons.cloud_off_rounded,
            label: "Can't reach $server",
            color: CustomColors.error,
            tooltip:
                'Rift has lost its connection to this server and keeps '
                "trying. New messages and calls won't arrive until it is "
                'back.',
          )
        : null;
    if (chip == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      // A long server name ends in an ellipsis rather than pushing the window
      // controls off the bar.
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: K.titleBarChipMaxWidth),
        child: chip,
      ),
    );
  }
}
