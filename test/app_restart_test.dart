import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/app_restart.dart';

/// Rift quits for a restart only when the runner says the new copy is on its
/// way; any other answer leaves it running.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('rift/relaunch');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('yes when the runner started the helper', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'relaunch');
      return true;
    });
    expect(await AppRestart.relaunch(), isTrue);
  });

  test('no when it could not', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await AppRestart.relaunch(), isFalse);
  });

  test('no when it failed', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'spawn'),
    );
    expect(await AppRestart.relaunch(), isFalse);
  });

  test('no with no runner to ask (Linux, Windows, the web)', () async {
    expect(await AppRestart.relaunch(), isFalse);
  });
}
