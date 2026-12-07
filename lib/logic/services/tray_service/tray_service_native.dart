import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:nativeapi/nativeapi.dart' as na show Size;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart'
    show WindowCloseRequestedEvent, WindowEvent;

import '../app_window.dart';
import '../before_quit.dart';
import '../host_platform.dart';
import 'windows_tray.dart';

/// The system tray icon — the way back to a window the user has closed.
///
/// One owner rather than a mixin. tray_manager 0.5 handed every click to
/// every registered `TrayListener`, so both the app shell and the title bar
/// implemented the same two menu items: one closed the window on Quit and the
/// other destroyed it, and whichever ran first decided what Quit meant. 0.7
/// puts the listener on the `TrayIcon` itself, which makes a single owner the
/// natural shape as well as the correct one.
///
/// Desktop only, and quiet when it cannot run: a Linux session with no status
/// area hands back no icon, and the app has to keep working without one — the
/// tray is a convenience, never the only route to anything.
///
/// On Windows the icon is the runner's ([WindowsTray]): tray_manager's, made
/// from Dart while Dart had a thread of its own, never heard a click. This
/// also owns quitting
/// there, where the icon goes first, so that none is left behind by the exit.
///
/// On a Mac the icon sits in the menu bar, drawn in the bar's own colour (a
/// template image), and any click opens its menu, as the Mac's own do. Closing
/// the window keeps Rift running there, so quitting is Quit here or the
/// system's (Cmd+Q, the Dock's Quit, logging out), and the runner asks first,
/// so it goes through the same work ([HostPlatform.keepsRunningWithWindowClosed];
/// driven on a Mac Dec 1 2026).
class TrayService {
  TrayService._();

  static final TrayService instance = TrayService._();

  TrayIcon? _icon;
  WindowsTray? _windowsTray;

  /// The runner's single copy (`single_instance.h` in the Linux and Windows
  /// runners), told when a quit begins: a launch from then on waits for this
  /// copy to exit and starts afresh, where it was handed to a window about to
  /// close.
  static const _launches = MethodChannel('rift/single_instance');

  /// The desktop's close requests, heard once there is an icon to hide to.
  StreamSubscription<WindowEvent>? _closeRequests;

  /// Everything the icon refers to by native handle.
  ///
  /// `Image`, `Menu` and `MenuItem` each free their handle when the Dart
  /// object is collected, and the tray holds only the handle — so an item
  /// built and dropped inside a local is a menu row whose native half is
  /// freed at the next GC, while the tray still points at it. These live as
  /// long as the icon does.
  final List<Object> _retained = [];

  /// The work before quitting, once begun: a second Quit, or the system's
  /// quit arriving during Rift's own, waits on the same one.
  Future<void>? _leaving;

  /// The system's quit, which the Mac runner holds until this answers
  /// (`RiftQuit.h`). Not Flutter's own exit request, which refuses the quit
  /// first and so stopped a logout.
  static const _quits = MethodChannel('rift/quit');

  /// Whether a tray icon actually exists. False on a desktop without one.
  bool get isShowing => _icon != null || _windowsTray != null;

  Future<void> init() async {
    if (isShowing) return;
    if (HostPlatform.keepsRunningWithWindowClosed) {
      _quits.setMethodCallHandler(_onQuitRequested);
      // A Mac's red light hides the window rather than closing it, icon or
      // not: the Dock brings it back either way. Closed by AppKit, it came
      // back to nativeapi as a new window, and Rift heard none of its events
      // again: no focus (every message in the open chat stayed unread), no
      // size or place saved, no second close (Dec 7 2026).
      _hideOnClose();
    }

    if (Platform.isWindows) {
      final tray = WindowsTray(onShow: _show, onQuit: quit);
      if (!await tray.add()) return;
      _windowsTray = tray;
    } else {
      final icon = _createIcon();
      if (icon == null) return;
      _icon = icon;
    }

    // Closing the window any other way — Alt+F4, GNOME's Super+Q, the
    // taskbar's Close — does what the title bar's close button does: hide to
    // the tray, where Quit is. Left to the desktop it would end the process
    // with the icon still alive (Windows) and without [BeforeQuit] (both).
    // Only here, after an icon exists: without one a hidden window could
    // never come back, so the desktop's close stays a close.
    if (Platform.isWindows || Platform.isLinux) _hideOnClose();
  }

  void _hideOnClose() {
    if (_closeRequests != null) return;
    AppWindow.keepOpenOnClose = true;
    _closeRequests = AppWindow.events
        .where((e) => e is WindowCloseRequestedEvent)
        .listen((_) => _onCloseRequested());
  }

  TrayIcon? _createIcon() {
    final icon = TrayIcon.create();
    if (icon == null) return null;

    final mac = Platform.isMacOS;
    final image = ImageAsset.fromAsset(
      mac
          ? 'assets/images/tray_icon_template.png'
          : 'assets/images/tray_icon.png',
    );
    if (image != null) {
      _retained.add(image);
      // A menu bar icon is the bar's height in points, and a template image
      // takes the bar's own colour, light or dark.
      if (mac) {
        icon.isIconTemplate = true;
        icon.iconSize = const na.Size(width: 18, height: 18);
      }
      icon.icon = image;
    }
    icon.setTooltip('Rift');

    final menu = Menu.create();
    if (menu != null) {
      _retained.add(menu);
      _addItem(menu, 'Show Rift', _show);
      menu.addSeparator();
      _addItem(menu, 'Quit', quit);
      icon.setContextMenu(menu);
      // The trigger defaults to none, which leaves the menu — and Quit —
      // unreachable. Linux has to say "clicked": only then does the
      // StatusNotifierItem advertise its menu (`ItemIsMenu`, and `Menu`
      // pointing at it rather than at `/`), and the panel opens it on any
      // click. Under none, GNOME's AppIndicator panel found no menu and the
      // icon did nothing at all.
      // A Mac's menu bar icons open their menu on a click too.
      if (Platform.isLinux || mac) {
        icon.setContextMenuTrigger(ContextMenuTrigger.clicked);
      }
    }

    // A left click reopens the window, which is the only thing anyone wants
    // from this icon. Linux reports neither click — the item answers
    // `Activate` without telling anyone — so there it is the menu's Show Rift.
    // On a Mac the click opens the menu instead; a listener is still added,
    // since it is what has the icon hear clicks at all.
    icon.addListener((event) {
      if (event is TrayIconClickedEvent && !mac) _show();
    });

    icon.setVisible(true);
    return icon;
  }

  /// Leaves the app: out of sight at once, then [BeforeQuit]'s work, then the
  /// icon, then the window.
  ///
  /// A close, never a bare quit: on Windows that ended the message loop with
  /// the Flutter window still open, so the engine was torn down after
  /// `wWinMain` had returned and faulted in flutter_windows.dll. A close goes
  /// through WM_DESTROY, which shuts the engine down while the loop still
  /// runs ([AppWindow.close]).
  Future<void> quit() async {
    if (_leaving != null) return;
    await (_leaving = _leave());
    AppWindow.close();
  }

  /// Everything [quit] does before the window goes.
  Future<void> _leave() async {
    unawaited(_launches.invokeMethod<void>('quitting').catchError((_) {}));
    AppWindow.hide();
    await BeforeQuit.instance.run();
    final tray = _windowsTray;
    _windowsTray = null;
    await tray?.remove();
    unawaited(_closeRequests?.cancel());
  }

  /// The system asked the app to quit (Cmd+Q, the Dock's Quit, logging out),
  /// or [quit] ended it: the same work first, and the answer lets it go.
  Future<void> _onQuitRequested(MethodCall call) async {
    if (call.method != 'quit') throw MissingPluginException();
    await (_leaving ??= _leave());
  }

  /// The desktop asked the window to close, and [AppWindow] kept it open.
  /// Hidden like the title bar's close button, while there is an icon to
  /// come back from.
  void _onCloseRequested() {
    if (!isShowing && !HostPlatform.keepsRunningWithWindowClosed) {
      unawaited(quit());
      return;
    }
    AppWindow.hide();
  }

  /// Adds one clickable row, carrying its own action.
  ///
  /// The 0.5 API identified a clicked item by a string key matched in a
  /// switch somewhere else, so a typo in either was a row that silently did
  /// nothing. Here the row and what it does are the same expression.
  void _addItem(Menu menu, String label, void Function() onClick) {
    final item = MenuItem.createWithLabelAndType(label, MenuItemType.normal);
    if (item == null) return;
    _retained.add(item);
    item.addListener((event) {
      if (event is MenuItemClickedEvent) onClick();
    });
    menu.addItem(item);
  }

  void _show() => AppWindow.showAndFocus();
}
