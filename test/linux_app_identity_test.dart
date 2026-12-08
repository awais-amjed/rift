import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rift/logic/services/linux_app_identity.dart';

/// A shared window's app named from the desktop's app entries (#24).
void main() {
  late Directory root;
  late String data;
  final png48 = Uint8List.fromList([137, 80, 78, 71, 48]);
  final png256 = Uint8List.fromList([137, 80, 78, 71, 2, 5, 6]);

  void write(String path, List<int> bytes) {
    final file = File(p.join(data, path))..createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  void entry(String id, String body) =>
      write('applications/$id.desktop', '[Desktop Entry]\n$body'.codeUnits);

  setUp(() {
    root = Directory.systemTemp.createTempSync('rift_app_identity');
    data = root.path;
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('finds by app id, with or without .desktop', () async {
    entry('org.mozilla.firefox', 'Name=Firefox\nIcon=firefox\n');
    write('icons/hicolor/48x48/apps/firefox.png', png48);
    for (final id in ['org.mozilla.firefox', 'org.mozilla.firefox.desktop']) {
      final found = await LinuxAppIdentity.find(id, dataDirs: [data]);
      expect(found?.name, 'Firefox', reason: id);
      expect(found?.icon, png48, reason: id);
    }
  });

  test('finds by StartupWMClass, ignoring case', () async {
    entry(
      'google-chrome',
      'Name=Google Chrome\nStartupWMClass=Google-chrome\n',
    );
    final found = await LinuxAppIdentity.find(
      'google-chrome-beta',
      dataDirs: [data],
    );
    expect(found, isNull);
    final byClass = await LinuxAppIdentity.find(
      'GOOGLE-CHROME',
      dataDirs: [data],
    );
    expect(byClass?.name, 'Google Chrome');
  });

  test('finds by the program its Exec runs, the way GNOME does', () async {
    // GNOME's Calculator: the window's class is `gnome-calculator`, its
    // entry is org.gnome.Calculator.desktop and names no StartupWMClass
    // (found driving #24, Dec 8 2026).
    entry(
      'org.gnome.Calculator',
      'Name=Calculator\nExec=gnome-calculator\nIcon=org.gnome.Calculator\n',
    );
    entry(
      'org.example.Viewer',
      'Name=Viewer\nExec=env GDK_BACKEND=x11 /usr/bin/viewer %U\n',
    );
    entry(
      'org.example.Flat',
      'Name=Flat\nExec=/usr/bin/flatpak run org.example.Flat\n',
    );

    final calc = await LinuxAppIdentity.find(
      'gnome-calculator',
      dataDirs: [data],
    );
    expect(calc?.name, 'Calculator');
    final viewer = await LinuxAppIdentity.find('viewer', dataDirs: [data]);
    expect(viewer?.name, 'Viewer');
    // flatpak runs every Flatpak app: it names none of them.
    final flatpak = await LinuxAppIdentity.find('flatpak', dataDirs: [data]);
    expect(flatpak, isNull);
  });

  test(
    'reads Name from the Desktop Entry group only, not a translation',
    () async {
      write(
        'applications/kitty.desktop',
        '[Desktop Entry]\nName[de]=Katze\nName=kitty\n[Desktop Action new]\nName=New window\n'
            .codeUnits,
      );
      final found = await LinuxAppIdentity.find('kitty', dataDirs: [data]);
      expect(found?.name, 'kitty');
    },
  );

  test('prefers 48x48 over larger sizes', () async {
    entry('app', 'Name=App\nIcon=app\n');
    write('icons/hicolor/256x256/apps/app.png', png256);
    write('icons/hicolor/48x48/apps/app.png', png48);
    final found = await LinuxAppIdentity.find('app', dataDirs: [data]);
    expect(found?.icon, png48);
  });

  test('falls back to a larger size, then pixmaps', () async {
    entry('big', 'Name=Big\nIcon=big\n');
    write('icons/hicolor/256x256/apps/big.png', png256);
    entry('old', 'Name=Old\nIcon=old\n');
    write('pixmaps/old.png', png48);
    expect(
      (await LinuxAppIdentity.find('big', dataDirs: [data]))?.icon,
      png256,
    );
    expect((await LinuxAppIdentity.find('old', dataDirs: [data]))?.icon, png48);
  });

  test('an absolute png icon path is read', () async {
    write('elsewhere/thing.png', png48);
    entry('thing', 'Name=Thing\nIcon=${p.join(data, 'elsewhere/thing.png')}\n');
    final found = await LinuxAppIdentity.find('thing', dataDirs: [data]);
    expect(found?.icon, png48);
  });

  test('skips an svg icon but keeps the name', () async {
    entry('vec', 'Name=Vector\nIcon=vec\n');
    write('icons/hicolor/scalable/apps/vec.svg', '<svg/>'.codeUnits);
    final found = await LinuxAppIdentity.find('vec', dataDirs: [data]);
    expect(found?.name, 'Vector');
    expect(found?.icon, isNull);
  });

  test('the first data dir wins', () async {
    final second = Directory(p.join(root.path, 'second'))..createSync();
    File(p.join(second.path, 'applications/dup.desktop'))
      ..createSync(recursive: true)
      ..writeAsStringSync('[Desktop Entry]\nName=Second\n');
    entry('dup', 'Name=First\n');
    final found = await LinuxAppIdentity.find(
      'dup',
      dataDirs: [data, second.path],
    );
    expect(found?.name, 'First');
  });

  test('no match, an empty id or a GNOME window id is null', () async {
    entry('app', 'Name=App\n');
    for (final id in ['nothing', '', 'window:12']) {
      expect(
        await LinuxAppIdentity.find(id, dataDirs: [data]),
        isNull,
        reason: id,
      );
    }
  });
}
