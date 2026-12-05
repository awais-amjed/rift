import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../helper_methods.dart';
import '../linux_desktop_entry.dart';
import '../storage_namespace.dart';
import 'run_key.dart';

/// Starting Rift when the person signs in to their computer, on Windows,
/// Linux and macOS.
///
/// Windows starts what its `Run` key names (`HKCU\…\CurrentVersion\Run`);
/// Linux desktops start what `~/.config/autostart` holds. Either is rewritten
/// at every start ([apply]), so it follows the program if it moves — the
/// AppImage's entry names the AppImage file, and Velopack keeps the Windows
/// program at the same path across updates. Uninstalling removes the Windows
/// value (`windows/runner/velopack_hooks.cpp`); the Linux entry carries
/// `TryExec`, so a deleted copy's entry is skipped rather than failing.
///
/// Each identity keeps its own entry, and only the person's own one starts
/// on by default: a `RIFT_PROFILE` copy is a second identity for testing,
/// which must not take the login over until someone asks it to.
///
/// macOS starts the app itself, registered with `SMAppService` by the runner
/// (`RiftLoginItem.m`, over [macChannel]) and listed in System Settings >
/// General > Login Items. That item is one per app and carries no arguments,
/// so a profile copy cannot have one, and the runner keeps "start minimized"
/// itself and says whether a start stayed hidden ([askRunnerOnMac]). An item
/// the person took out there stays out: at a start the runner leaves one it
/// registered before and finds gone, and Rift's setting follows ([apply]'s
/// answer); driven on a Mac Dec 5 2026, though not a real start at login.
class LoginLaunch {
  const LoginLaunch._();

  /// What the entry passes when Rift should start out of sight. The runners
  /// read it too, and then never show the window — it waits in the tray.
  static const minimizedFlag = '--minimized';

  static bool _startedMinimized = false;

  /// Whether this start was asked to stay out of sight.
  static bool get startedMinimized => _startedMinimized;

  /// Takes [minimizedFlag] from the app's arguments. Call from `main`.
  static void readArguments(List<String> args) {
    _startedMinimized = args.contains(minimizedFlag);
  }

  /// The Mac runner's login item (`RiftLoginItem.m`): `set` with whether it
  /// is on and whether its start stays hidden, and `startedHidden`.
  static const MethodChannel macChannel = MethodChannel('rift/login_item');

  /// Whether this copy may have an entry ([supportedOn]).
  static bool get supported {
    if (kIsWeb) return false;
    final TargetPlatform platform;
    if (Platform.isWindows) {
      platform = TargetPlatform.windows;
    } else if (Platform.isLinux) {
      platform = TargetPlatform.linux;
    } else if (Platform.isMacOS) {
      platform = TargetPlatform.macOS;
    } else {
      return false;
    }
    return supportedOn(
      platform,
      release: kReleaseMode,
      profile: StorageNamespace.explicitProfile,
    );
  }

  /// On Windows and Linux, not for a debug build run as the default
  /// identity: its entry would have the installed copy's name, and replace or
  /// remove that one. On macOS the entry is the app bundle's, and a debug
  /// build is Rift Dev, a bundle of its own; but a profile copy shares its
  /// bundle, and with it the one entry.
  @visibleForTesting
  static bool supportedOn(
    TargetPlatform platform, {
    required bool release,
    String? profile,
  }) => switch (platform) {
    TargetPlatform.windows ||
    TargetPlatform.linux => release || profile != null,
    TargetPlatform.macOS => profile == null,
    _ => false,
  };

  /// Asks the Mac runner whether this start stayed out of sight, which only
  /// it knows for a start at login. Call before reading [startedMinimized].
  static Future<void> askRunnerOnMac() async {
    try {
      final hidden = await macChannel.invokeMethod<bool>('startedHidden');
      if (hidden != null) _startedMinimized = hidden;
    } on MissingPluginException {
      // A runner without it: the command line has said.
    } on PlatformException catch (e) {
      HelperMethods.printDebug('LoginLaunch: $e');
    }
  }

  /// Puts the Mac's login item in line with the settings, and says whether
  /// it is on after. Throws what the runner refused with.
  @visibleForTesting
  static Future<bool?> setOnMac({
    required bool enabled,
    required bool minimized,
    bool atStart = false,
  }) => macChannel.invokeMethod<bool>('set', {
    'enabled': enabled,
    'minimized': minimized,
    'atStart': atStart,
  });

  /// Whether starting at sign-in is on before anyone chooses: for the
  /// person's own installed copy, not a test profile or a debug build.
  static bool get onByDefault =>
      kReleaseMode && StorageNamespace.explicitProfile == null;

  /// Makes the computer start Rift at sign-in, or stop. Never throws: a
  /// failure costs the setting, not the app. [atStart] at the app's start,
  /// when on the Mac an item taken out in System Settings is left out. False
  /// when the entry is off though [enabled] asked for it, so the setting can
  /// follow; null when nothing says.
  static Future<bool?> apply({
    required bool enabled,
    required bool minimized,
    bool atStart = false,
  }) async {
    if (!supported) return null;
    final profile = StorageNamespace.explicitProfile;
    final args = [
      if (profile != null) '--rift-profile=$profile',
      if (minimized) minimizedFlag,
    ];
    try {
      if (Platform.isMacOS) {
        return await setOnMac(
          enabled: enabled,
          minimized: minimized,
          atStart: atStart,
        );
      } else if (Platform.isWindows) {
        final name = profile == null ? 'Rift' : 'Rift.$profile';
        if (enabled) {
          setRunValue(name, runCommand(Platform.resolvedExecutable, args));
        } else {
          deleteRunValue(name);
        }
      } else {
        final file = _autostartFile(profile);
        if (file == null) return null;
        if (enabled) {
          final wanted = autostartEntry(LinuxDesktopEntry.program, args);
          if (file.existsSync() && await file.readAsString() == wanted) {
            return null;
          }
          await file.parent.create(recursive: true);
          await file.writeAsString(wanted);
        } else if (file.existsSync()) {
          await file.delete();
        }
      }
    } catch (e) {
      HelperMethods.printDebug('LoginLaunch: $e');
    }
    return null;
  }

  /// The command the `Run` value holds: the program quoted, then [args].
  @visibleForTesting
  static String runCommand(String executable, List<String> args) =>
      ['"$executable"', ...args].join(' ');

  /// The autostart entry for [executable]. `TryExec` makes a desktop skip
  /// the entry once the program is gone, instead of failing at every login.
  @visibleForTesting
  static String autostartEntry(String executable, List<String> args) =>
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Rift\n'
      'Comment=Voice, video and chat\n'
      'Exec=${[LinuxDesktopEntry.quoteExec(executable), ...args].join(' ')}\n'
      'TryExec=$executable\n'
      'Icon=${LinuxDesktopEntry.appId}\n'
      'Terminal=false\n'
      'X-GNOME-Autostart-enabled=true\n';

  static File? _autostartFile(String? profile) {
    final env = Platform.environment;
    final home = env['HOME'];
    final config =
        env['XDG_CONFIG_HOME'] ??
        (home == null ? null : p.join(home, '.config'));
    if (config == null) return null;
    final id = profile == null
        ? LinuxDesktopEntry.appId
        : '${LinuxDesktopEntry.appId}.$profile';
    return File(p.join(config, 'autostart', '$id.desktop'));
  }
}
