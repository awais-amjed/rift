import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'share_about_describe.dart';

/// A Linux app's name and icon, from its entry in the desktop's app menu
/// (#24): what a shared window says it is, by the id the desktop gave it
/// (`SharedWindow.appId`: a desktop file id on Wayland, `WM_CLASS` on X11).
///
/// Icons are read as PNG only. Many themes ship SVG, which Rift has nothing
/// to turn into a picture; such an app is named without its icon.
class LinuxAppIdentity {
  const LinuxAppIdentity._();

  /// The sizes looked in, best first: a 48 px icon needs no shrinking, and a
  /// larger one shrinks cleanly.
  static const _sizes = [
    '48x48',
    '64x64',
    '96x96',
    '128x128',
    '256x256',
    '512x512',
    '32x32',
  ];

  /// The app whose entry is [appId] (with or without `.desktop`), or whose
  /// `StartupWMClass` is [appId], ignoring case; null when none is found.
  /// [dataDirs] defaults to the XDG data folders and Flatpak's and Snap's
  /// exports, in the order the desktop searches them.
  static Future<AppIdentity?> find(
    String appId, {
    List<String>? dataDirs,
  }) async {
    final id = appId.trim();
    if (id.isEmpty || id.startsWith('window:')) return null;
    final bare = id.toLowerCase().endsWith('.desktop')
        ? id.substring(0, id.length - '.desktop'.length)
        : id;
    final dirs = dataDirs ?? _defaultDataDirs();
    try {
      final entry = await _entryFor(bare, dirs);
      if (entry == null) return null;
      final name = entry['Name']?.trim();
      if (name == null || name.isEmpty) return null;
      final iconName = entry['Icon']?.trim();
      final icon = iconName == null || iconName.isEmpty
          ? null
          : await _icon(iconName, dirs);
      return (name: name, icon: icon);
    } on FileSystemException {
      return null;
    }
  }

  /// The `[Desktop Entry]` group of the entry for [id]: by file name first in
  /// every folder, then by `StartupWMClass`.
  static Future<Map<String, String>?> _entryFor(
    String id,
    List<String> dirs,
  ) async {
    for (final dir in dirs) {
      final file = File(p.join(dir, 'applications', '$id.desktop'));
      if (await file.exists()) return _parse(await file.readAsString());
    }
    final wanted = id.toLowerCase();
    // An entry whose Exec runs a program of that name, kept until no entry
    // matches by its file name or StartupWMClass, which say more.
    Map<String, String>? byProgram;
    for (final dir in dirs) {
      final folder = Directory(p.join(dir, 'applications'));
      if (!await folder.exists()) continue;
      await for (final item in folder.list(followLinks: true)) {
        if (item is! File || !item.path.endsWith('.desktop')) continue;
        final stem = p.basenameWithoutExtension(item.path).toLowerCase();
        final Map<String, String> entry;
        try {
          entry = _parse(await item.readAsString());
        } on FormatException {
          continue;
        }
        if (stem == wanted ||
            entry['StartupWMClass']?.trim().toLowerCase() == wanted) {
          return entry;
        }
        if (byProgram == null && _programOf(entry['Exec']) == wanted) {
          byProgram = entry;
        }
      }
    }
    return byProgram;
  }

  /// Programs that start other apps, so name none of them.
  static const _launchers = {'env', 'flatpak', 'snap', 'sh', 'bash', 'gio'};

  /// The program an entry's [exec] line runs, lower-cased, past any `env`
  /// and its settings: GNOME names a window by it when its class matches no
  /// entry's file name or StartupWMClass (GNOME's Calculator: class
  /// `gnome-calculator`, entry `org.gnome.Calculator`). Null for a launcher.
  static String? _programOf(String? exec) {
    final words = (exec ?? '').trim().split(RegExp(r'\s+'));
    for (final word in words) {
      final bare = word.replaceAll('"', '').replaceAll("'", '');
      if (bare.isEmpty || bare == 'env' || bare.contains('=')) continue;
      final program = p.basename(bare).toLowerCase();
      return _launchers.contains(program) ? null : program;
    }
    return null;
  }

  /// The untranslated keys of the `[Desktop Entry]` group.
  static Map<String, String> _parse(String text) {
    final out = <String, String>{};
    var inEntry = false;
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('[')) {
        inEntry = line == '[Desktop Entry]';
        continue;
      }
      if (!inEntry || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim();
      if (key.contains('[')) continue;
      out.putIfAbsent(key, () => line.substring(eq + 1));
    }
    return out;
  }

  static Future<Uint8List?> _icon(String icon, List<String> dirs) async {
    if (p.isAbsolute(icon)) {
      return icon.toLowerCase().endsWith('.png') ? _read(icon) : null;
    }
    final name = icon.toLowerCase().endsWith('.png')
        ? icon.substring(0, icon.length - 4)
        : icon;
    for (final size in _sizes) {
      for (final dir in dirs) {
        final found = await _read(
          p.join(dir, 'icons', 'hicolor', size, 'apps', '$name.png'),
        );
        if (found != null) return found;
      }
    }
    for (final dir in dirs) {
      final found = await _read(p.join(dir, 'pixmaps', '$name.png'));
      if (found != null) return found;
    }
    return null;
  }

  static Future<Uint8List?> _read(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  static List<String> _defaultDataDirs() {
    final env = Platform.environment;
    final home = env['HOME'] ?? '';
    final dataHome = env['XDG_DATA_HOME']?.isNotEmpty == true
        ? env['XDG_DATA_HOME']!
        : p.join(home, '.local', 'share');
    final system = env['XDG_DATA_DIRS']?.isNotEmpty == true
        ? env['XDG_DATA_DIRS']!.split(':')
        : const ['/usr/local/share', '/usr/share'];
    return [
      dataHome,
      p.join(dataHome, 'flatpak', 'exports', 'share'),
      '/var/lib/flatpak/exports/share',
      '/var/lib/snapd/desktop',
      ...system.where((dir) => dir.isNotEmpty),
    ];
  }
}
