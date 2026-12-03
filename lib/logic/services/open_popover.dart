import 'package:flutter/widgets.dart';

/// Closes an open menu or popover from a press its barrier never sees.
///
/// A context menu, a dropdown or an anchored panel is a route with an unseen
/// barrier over the window, and a press on the barrier closes it. The title
/// bar is painted above the navigator, so a press there went to the bar, not
/// the barrier, and the menu stayed open (owner, Dec 3). The bar calls
/// [close] on every press instead.
///
/// Only a route with no visible barrier: a dialog dims the window and stays
/// open while the window is dragged by its bar, as a desktop's own dialogs do.
class OpenPopover {
  const OpenPopover._();

  static Route<dynamic>? _top;

  /// Whether [route] is a menu or popover: closed by a press outside, and
  /// leaving the window undimmed (as [WindowDimObserver] counts it).
  static bool isPopover(Route<dynamic>? route) =>
      route is ModalRoute &&
      route.barrierDismissible &&
      (route.barrierColor?.a ?? 0) == 0;

  /// Close the root navigator's top route if it is a menu or popover, as a
  /// press on its barrier would.
  static void close() {
    final route = _top;
    if (isPopover(route) && route!.isCurrent) route.navigator?.maybePop();
  }
}

/// Keeps [OpenPopover] told which route is on top of the root navigator.
class OpenPopoverObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      OpenPopover._top = route;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (OpenPopover._top == route) OpenPopover._top = previousRoute;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (OpenPopover._top == route) OpenPopover._top = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (OpenPopover._top == oldRoute) OpenPopover._top = newRoute;
  }
}
