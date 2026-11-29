import 'dart:async';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/call_notification_content.dart';
import 'package:rift/logic/services/call_service_keeper.dart';

/// Android's side of the call's service, as the keeper sees it.
class _FakeAndroid implements CallServiceBackend {
  bool running = false;
  List<ForegroundServiceTypes>? types;
  int starts = 0;
  int stops = 0;
  final List<String> shown = [];

  /// What a start answers: Android refusing it.
  Object? refuse;

  /// Holds a start until completed, as the plugin waits for the service.
  Completer<void>? startGate;

  @override
  Future<bool> get isRunning async => running;

  bool micGrant = true;

  @override
  Future<bool> get micGranted async => micGrant;

  @override
  Future<bool> get cameraGranted async => false;

  @override
  Future<Object?> start(
    List<ForegroundServiceTypes> types,
    CallNotificationContent content,
  ) async {
    starts++;
    await startGate?.future;
    if (refuse != null) return refuse;
    running = true;
    this.types = types;
    shown.add(content.title);
    return null;
  }

  @override
  Future<Object?> update(CallNotificationContent content) async {
    shown.add(content.title);
    return null;
  }

  @override
  Future<Object?> stop() async {
    stops++;
    running = false;
    types = null;
    return null;
  }
}

void main() {
  late _FakeAndroid android;
  late bool inFront;
  late List<String> logged;
  late CallServiceKeeper keeper;

  setUp(() {
    android = _FakeAndroid();
    inFront = true;
    logged = [];
    keeper = CallServiceKeeper(
      backend: android,
      inFront: () => inFront,
      log: logged.add,
    );
  });

  Future<void> join(String channel) =>
      keeper.callStarted(channelName: channel, micEnabled: true);

  test('a rejoin keeps the service, and it names the new call', () async {
    await join('General');
    inFront = false;
    await join('Raid');

    expect(android.starts, 1);
    expect(android.stops, 0);
    expect(android.running, isTrue);
    expect(android.shown.last, contains('Raid'));
  });

  test('a share ending out of sight keeps the service until Rift is seen', () async {
    await join('General');
    expect(await keeper.screenShareStarting(), isTrue);
    expect(android.types, contains(ForegroundServiceTypes.mediaProjection));

    final stopsWhileSharing = android.stops;
    inFront = false;
    await keeper.screenShareStopped();
    expect(android.running, isTrue);
    expect(android.stops, stopsWhileSharing);
    expect(android.shown.last, isNot(contains('Sharing')));

    inFront = true;
    await keeper.cameIntoView();
    expect(android.running, isTrue);
    expect(android.types, [ForegroundServiceTypes.microphone]);
  });

  test('a share start is tried even before Rift reports itself in front', () async {
    await join('General');
    inFront = false;
    expect(await keeper.screenShareStarting(), isTrue);
    expect(android.types, contains(ForegroundServiceTypes.mediaProjection));
  });

  test('a refused start is logged, and tried again once Rift is seen', () async {
    inFront = false;
    android.refuse = 'ForegroundServiceStartNotAllowedException';
    await join('General');
    expect(android.running, isFalse);
    expect(logged.single, contains('could not start'));

    android.refuse = null;
    inFront = true;
    await keeper.cameIntoView();
    expect(android.running, isTrue);
  });

  test('a refused share start says so, and the capture is not tried', () async {
    await join('General');
    android.refuse = 'SecurityException';
    expect(await keeper.screenShareStarting(), isFalse);
    expect(keeper.sharing, isFalse);
  });

  test('a call ended while its start waits leaves no service', () async {
    android.startGate = Completer();
    final started = join('General');
    final ended = keeper.callEnded();
    android.startGate!.complete();
    await Future.wait([started, ended]);

    expect(android.running, isFalse);
  });

  test('a call only listened to is held up without the microphone type', () async {
    android.micGrant = false;
    await join('General');
    expect(android.types, [ForegroundServiceTypes.mediaPlayback]);

    // Unmuted, and the permission granted at that moment.
    android.micGrant = true;
    await keeper.micChanged(true);
    expect(android.types, [ForegroundServiceTypes.microphone]);
    expect(android.running, isTrue);
  });

  test('a mute keeps the service as it is', () async {
    await join('General');
    await keeper.micChanged(false);
    expect(android.starts, 1);
    expect(android.stops, 0);
  });

  test('nothing comes back into view after the call is over', () async {
    await join('General');
    await keeper.callEnded();
    await keeper.cameIntoView();

    expect(android.running, isFalse);
    expect(android.starts, 1);
  });
}
