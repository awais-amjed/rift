import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/login_launch/login_launch.dart';

/// What the computer is told to run at sign-in. The runners look for the
/// minimized flag on their own, before any Dart runs, so it has to reach them
/// as a separate argument and not inside a quoted path.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('Windows Run value', () {
    test('quotes the program and keeps the flags apart', () {
      expect(
        LoginLaunch.runCommand(
          r'C:\Users\a b\AppData\Local\Rift\current\rift.exe',
          ['--rift-profile=lana', LoginLaunch.minimizedFlag],
        ),
        r'"C:\Users\a b\AppData\Local\Rift\current\rift.exe" '
        '--rift-profile=lana --minimized',
      );
    });
  });

  group('Linux autostart entry', () {
    test('runs the program with its flags, and only while it exists', () {
      final entry = LoginLaunch.autostartEntry('/home/a b/Rift.AppImage', [
        LoginLaunch.minimizedFlag,
      ]);
      final lines = entry.split('\n');

      expect(lines, contains(r'Exec="/home/a b/Rift.AppImage" --minimized'));
      expect(lines, contains('TryExec=/home/a b/Rift.AppImage'));
      expect(lines, contains('X-GNOME-Autostart-enabled=true'));
    });

    test('a plain start passes nothing', () {
      final entry = LoginLaunch.autostartEntry('/opt/rift/rift', const []);

      expect(entry.split('\n'), contains('Exec=/opt/rift/rift'));
    });
  });

  test('reads the flag the runners act on', () {
    LoginLaunch.readArguments(['--rift-profile=lana', '--minimized']);
    expect(LoginLaunch.startedMinimized, isTrue);

    LoginLaunch.readArguments(const []);
    expect(LoginLaunch.startedMinimized, isFalse);
  });

  group('where it is offered', () {
    test('Windows and Linux: a release, or any build on a test profile', () {
      for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
        expect(LoginLaunch.supportedOn(platform, release: true), isTrue);
        expect(LoginLaunch.supportedOn(platform, release: false), isFalse);
        expect(
          LoginLaunch.supportedOn(platform, release: false, profile: 'lana'),
          isTrue,
        );
      }
    });

    // One login item per app, which takes no arguments: a profile copy shares
    // the bundle, and Rift Dev is a bundle of its own.
    test('a Mac: the default identity, in any build', () {
      expect(
        LoginLaunch.supportedOn(TargetPlatform.macOS, release: true),
        isTrue,
      );
      expect(
        LoginLaunch.supportedOn(TargetPlatform.macOS, release: false),
        isTrue,
      );
      expect(
        LoginLaunch.supportedOn(
          TargetPlatform.macOS,
          release: true,
          profile: 'lana',
        ),
        isFalse,
      );
    });

    test('nowhere else', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        expect(LoginLaunch.supportedOn(platform, release: true), isFalse);
      }
    });
  });

  group('the Mac runner', () {
    List<MethodCall> runnerAnswers(Object? Function(MethodCall call) answer) {
      final asked = <MethodCall>[];
      messenger.setMockMethodCallHandler(LoginLaunch.macChannel, (call) async {
        asked.add(call);
        return answer(call);
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(LoginLaunch.macChannel, null),
      );
      return asked;
    }

    test('is told the setting and whether the start stays hidden', () async {
      final asked = runnerAnswers((_) => true);
      final on = await LoginLaunch.setOnMac(enabled: true, minimized: false);

      expect(asked.single.method, 'set');
      expect(asked.single.arguments, {
        'enabled': true,
        'minimized': false,
        'atStart': false,
      });
      expect(on, isTrue);
    });

    test('at a start, says the item the person took out is off', () async {
      final asked = runnerAnswers((_) => false);
      final on = await LoginLaunch.setOnMac(
        enabled: true,
        minimized: false,
        atStart: true,
      );

      expect((asked.single.arguments as Map)['atStart'], isTrue);
      expect(on, isFalse);
    });

    test('says whether a start at login stayed hidden', () async {
      LoginLaunch.readArguments(const []);
      runnerAnswers((call) => call.method == 'startedHidden');
      await LoginLaunch.askRunnerOnMac();
      expect(LoginLaunch.startedMinimized, isTrue);

      runnerAnswers((_) => false);
      await LoginLaunch.askRunnerOnMac();
      expect(LoginLaunch.startedMinimized, isFalse);
    });

    test(
      'a runner without the channel leaves the command line to say',
      () async {
        LoginLaunch.readArguments(const [LoginLaunch.minimizedFlag]);
        await LoginLaunch.askRunnerOnMac();
        expect(LoginLaunch.startedMinimized, isTrue);
      },
    );
  });
}
