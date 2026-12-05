import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../../logic/cubits/app/app_cubit.dart';
import '../../logic/services/app_window.dart';
import '../../logic/services/host_platform.dart';
import '../../logic/services/open_popover.dart';
import '../../logic/services/window_fullscreen.dart';
import '../theme/app_motion.dart';
import 'title_bar/app_title_bar.dart';

/// Wraps the entire app (above the Navigator) so the title bar always renders
/// on top of dialogs, sheets, and any other Navigator overlay.
///
/// An [Overlay] is used as the root so that [AppTitleBar]'s [Tooltip] widgets
/// can resolve [Overlay.of(context)] without error. Both [child] (the
/// Navigator) and [AppTitleBar] live inside the same [OverlayEntry] Stack, so
/// the title bar is painted last — above everything the Navigator renders.
class TitleBarOverlay extends StatefulWidget {
  final Widget child;

  const TitleBarOverlay({super.key, required this.child});

  @override
  State<TitleBarOverlay> createState() => _TitleBarOverlayState();
}

class _TitleBarOverlayState extends State<TitleBarOverlay> {
  // ValueNotifier instead of setState so the OverlayEntry rebuilds
  // independently without rebuilding the Overlay itself.
  final _hovering = ValueNotifier<bool>(false);

  static const double _height = K.titleBarHeight;
  static const double _hotZone = K.titleBarHotZoneHeight;

  late final OverlayEntry _entry = OverlayEntry(
    opaque: true,
    maintainState: true,
    builder: _buildEntry,
  );

  /// What a Mac's traffic lights were last set to, and what moves them.
  bool? _systemButtons;
  StreamSubscription<bool>? _appChanges;
  late final Listenable _barChanges = Listenable.merge([
    _hovering,
    WindowFullscreen.active,
    WindowFullscreen.edgeToEdge,
  ]);

  @override
  void initState() {
    super.initState();
    if (HostPlatform.drawsSystemWindowButtons) {
      _barChanges.addListener(_syncSystemButtons);
      // Only the bar's own setting: the app's state changes with every
      // speaking flip in a call.
      _appChanges = context
          .read<AppCubit>()
          .stream
          .map((s) => s.titleBarVisible)
          .distinct()
          .listen((_) => _syncSystemButtons());
      _syncSystemButtons();
    }
  }

  /// A Mac's traffic lights come and go with the bar: left on a hidden bar,
  /// they float over whatever is at the window's top left. Set a turn later,
  /// never inside a frame: a window call answers at once (AGENTS.md).
  void _syncSystemButtons() {
    unawaited(
      Future<void>.delayed(Duration.zero, () {
        if (!mounted) return;
        final shown =
            !WindowFullscreen.isOn &&
            (_pinned(context.read<AppCubit>().state) || _hovering.value);
        if (shown == _systemButtons) return;
        _systemButtons = shown;
        AppWindow.systemButtonsVisible = shown;
      }),
    );
  }

  @override
  void didUpdateWidget(TitleBarOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    // If the child subtree changes, ask the entry to rebuild.
    if (oldWidget.child != widget.child) _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    if (HostPlatform.drawsSystemWindowButtons) {
      _barChanges.removeListener(_syncSystemButtons);
      unawaited(_appChanges?.cancel());
    }
    _hovering.dispose();
    super.dispose();
  }

  Widget _buildEntry(BuildContext ctx) {
    return BlocBuilder<AppCubit, AppState>(
      buildWhen: (p, c) => p.titleBarVisible != c.titleBarVisible,
      builder: (context, appState) {
        return ListenableBuilder(
          listenable: Listenable.merge([
            _hovering,
            WindowFullscreen.active,
            WindowFullscreen.edgeToEdge,
          ]),
          builder: (_, _) => Stack(
            clipBehavior: Clip.none,
            children: [
              // Navigator (routes + its own dialog overlay) sits below.
              widget.child,
              // A stream watched full screen has the whole window; the bar
              // would be the one thing left over it.
              if (!WindowFullscreen.isOn) _bar(context, _pinned(appState)),
            ],
          ),
        );
      },
    );
  }

  /// Shown all the time, rather than only while the pointer is at the top.
  /// A stream edge to edge has the window to itself, so the bar waits up
  /// there whatever the setting says.
  bool _pinned(AppState appState) =>
      appState.titleBarVisible && !WindowFullscreen.edgeToEdge.value;

  Widget _bar(BuildContext context, bool visible) {
    final hovering = _hovering.value;
    return AnimatedPositioned(
      duration: AppMotion.state,
      curve: Curves.easeOut,
      top: (visible || hovering) ? 0 : -_height,
      left: 0,
      right: 0,
      height: _height,
      // A press on the bar closes an open menu, as one anywhere else does:
      // the menu's barrier is under the bar ([OpenPopover]).
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => OpenPopover.close(),
        child: AppTitleBar(
          height: _height,
          pinned: visible,
          onHide: () {
            context.read<AppCubit>().setTitleBarVisible(false);
            _hovering.value = false;
          },
          onShow: () {
            context.read<AppCubit>().setTitleBarVisible(true);
            _hovering.value = false;
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Not just web: a phone has its own status bar and no window to drag.
    if (!HostPlatform.drawsOwnWindowChrome) return widget.child;

    return MouseRegion(
      onHover: (e) {
        // Read current state directly — no rebuild needed here.
        if (_pinned(context.read<AppCubit>().state)) return;
        final nearTop = e.localPosition.dy <= _hotZone;
        if (nearTop != _hovering.value) _hovering.value = nearTop;
      },
      onExit: (_) => _hovering.value = false,
      child: Overlay(
        // Clip.none so title-bar tooltips can paint below the 40 px zone.
        clipBehavior: Clip.none,
        initialEntries: [_entry],
      ),
    );
  }
}

/// How much of the top of the window the app's own title bar is sitting on.
///
/// [TitleBarOverlay] paints the bar above the Navigator deliberately, so that
/// it stays reachable over dialogs. A desktop dialog is inset from the top and
/// never reaches it. A *compact* one fills the window, so its first
/// [K.titleBarHeight] pixels — which is exactly where a page puts its way back
/// — are drawn underneath a bar that takes the click as well, leaving the page
/// with no exit at all.
///
/// Reserved whether the bar is showing or not. It comes back on a hover at the
/// top edge, so a surface that only cleared it while it was pinned would be
/// covered again by the very gesture used to reach it.
///
/// Zero on a phone and on the web, which have their own chrome and never draw
/// ours — [MediaQuery]'s own padding is what matters there, and this adds to
/// it rather than replacing it.
double titleBarInset() =>
    HostPlatform.drawsOwnWindowChrome ? K.titleBarHeight : 0;
