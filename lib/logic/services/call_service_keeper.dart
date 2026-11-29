import 'dart:async';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'call_notification_content.dart';

/// What [CallServiceKeeper] asks of Android: the plugin's calls, behind this so
/// its rules can be tested without a phone. Each call that can fail answers
/// with the failure, or null: the plugin returns one rather than throwing.
abstract interface class CallServiceBackend {
  Future<bool> get isRunning;
  Future<bool> get micGranted;
  Future<bool> get cameraGranted;
  Future<Object?> start(
    List<ForegroundServiceTypes> types,
    CallNotificationContent content,
  );
  Future<Object?> update(CallNotificationContent content);
  Future<Object?> stop();
}

/// The rules behind the call's foreground service ([CallForegroundService]).
///
/// Android lets an app start a foreground service only while it can be seen
/// (Android 12), and a `microphone` one not even then from the background
/// (Android 14). A service already running is not touched by either rule. So
/// the service is started once, when the call connects, and kept until the
/// call is over: across a rejoin, a region change or a move, which used to
/// stop it and start it again in the new room, and a phone in a pocket then
/// got no service back. Android silences the mic of a background app without
/// one, and is free to end it.
///
/// Its types are fixed when it starts, so a change of types is a restart. Out
/// of sight that restart waits ([_behind]) for Rift to be seen again: a
/// share ending in the background keeps `mediaProjection` on a service that
/// says the share is over, rather than lose the service.
///
/// Every step runs in turn ([_inTurn]). Each waits on the plugin several
/// times, and a call ended while its start was still waiting used to find no
/// service to stop, and the start then went up for a call that was over.
class CallServiceKeeper {
  final CallServiceBackend backend;

  /// Whether Rift can be seen, which is when Android allows a start.
  final bool Function() inFront;

  final void Function(String line) log;

  CallServiceKeeper({
    required this.backend,
    required this.inFront,
    required this.log,
  });

  // ── What the notification says ──────────────────────────

  String? channelName;
  String? serverName;
  bool micEnabled = true;

  /// Whether a share is running: it needs `mediaProjection`.
  bool sharing = false;

  /// Whether viewers cannot see the running share (`PhoneEncoderWatch`).
  bool shareNotSeen = false;

  CallNotificationContent get content => callNotificationContent(
    channelName: channelName,
    serverName: serverName,
    micEnabled: micEnabled,
    sharing: sharing,
    shareNotSeen: shareNotSeen,
  );

  // ── The service ─────────────────────────────────────────

  bool _callOn = false;

  /// The types the running service was started with.
  List<ForegroundServiceTypes>? _applied;

  /// A start or a change of types is waiting for Rift to be seen.
  bool _behind = false;

  Future<void> _tail = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _tail.then((_) => step());
    _tail = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// What the service may claim right now. Android checks each type's
  /// permission when the service starts, and refuses the whole start for one
  /// it lacks.
  ///
  /// `microphone` once RECORD_AUDIO is granted. Without it a call is listened
  /// to, and `mediaPlayback` holds it up instead: claimed regardless, the
  /// start was refused, and someone who only listens lost the call whenever
  /// Rift was put away. `camera` once CAMERA is granted, not only while the
  /// camera is on.
  Future<List<ForegroundServiceTypes>> _types() async => [
    if (await backend.micGranted)
      ForegroundServiceTypes.microphone
    else
      ForegroundServiceTypes.mediaPlayback,
    if (await backend.cameraGranted) ForegroundServiceTypes.camera,
    if (sharing) ForegroundServiceTypes.mediaProjection,
  ];

  static bool _same(
    List<ForegroundServiceTypes>? a,
    List<ForegroundServiceTypes> b,
  ) => a != null && a.length == b.length && a.toSet().containsAll(b);

  /// Brings the service in line with what the call needs. Returns whether it
  /// now runs with those types.
  ///
  /// [evenBehind] for a share starting: it is always pressed in Rift, and the
  /// answer to Android's consent sheet can arrive before Rift reports itself
  /// in front again.
  Future<bool> _apply({bool evenBehind = false}) async {
    final types = await _types();
    final running = await backend.isRunning;
    if (running && _same(_applied, types)) {
      _behind = false;
      return true;
    }
    if (running && !evenBehind && !inFront()) {
      // A restart here would be refused, leaving none at all. What runs
      // stays, saying what is true, until Rift is seen again.
      _behind = true;
      await _refresh();
      return false;
    }
    if (running) {
      final error = await backend.stop();
      if (error != null) log('CallForegroundService: could not stop – $error');
    }
    final error = await backend.start(types, content);
    if (error != null) {
      _applied = null;
      _behind = true;
      log('CallForegroundService: could not start $types – $error');
      return false;
    }
    _applied = types;
    _behind = false;
    return true;
  }

  /// Rewrites the notification in place, which keeps the service's types: a
  /// restart takes `mediaProjection` away and ends a running capture.
  Future<void> _refresh() async {
    if (!await backend.isRunning) return;
    final error = await backend.update(content);
    if (error != null) {
      log('CallForegroundService: could not update – $error');
    }
  }

  // ── What happens to the call ────────────────────────────

  /// A call has connected: the first of a call, or the same call again in a
  /// new room, whose service is kept and told the call's name.
  Future<void> callStarted({
    required String channelName,
    String? serverName,
    required bool micEnabled,
  }) => _inTurn(() async {
    _callOn = true;
    sharing = false;
    this.channelName = channelName;
    this.serverName = serverName;
    this.micEnabled = micEnabled;
    if (await _apply()) await _refresh();
  });

  /// Whether `mediaProjection` is now in force, which a capture needs before
  /// it starts: false means Android would refuse the capture.
  Future<bool> screenShareStarting() => _inTurn(() async {
    sharing = true;
    if (await _apply(evenBehind: true)) return true;
    sharing = false;
    return false;
  });

  Future<void> screenShareStopped() => _inTurn(() async {
    if (!sharing) return;
    sharing = false;
    await _apply();
  });

  /// CAMERA may just have been granted, which lets the service claim it. Not
  /// while sharing: the restart would end the capture.
  Future<void> cameraChanged() => _inTurn(() async {
    if (!_callOn || sharing || !await backend.isRunning) return;
    await _apply();
  });

  /// The mic was muted or unmuted. The first unmute may also be when
  /// RECORD_AUDIO was granted, which is a change of types: a call that was
  /// only listened to now sends the mic, which Android cuts off in the
  /// background without `microphone`.
  Future<void> micChanged(bool enabled) => _inTurn(() async {
    micEnabled = enabled;
    if (!_callOn || sharing || !await backend.isRunning) return _refresh();
    if (await _apply()) await _refresh();
  });

  /// The notification changed: a share nobody can see, or the
  /// person swiped it away (Android 14 lets them), which brings it back.
  Future<void> refresh() => _inTurn(_refresh);

  /// Rift can be seen again: a start or a change of types that waited, or a
  /// service Android ended, is made now.
  Future<void> cameIntoView() => _inTurn(() async {
    if (!_callOn) return;
    if (_behind || !await backend.isRunning) await _apply();
  });

  /// The call is over. Also the service a finished activity left behind,
  /// found when Rift starts again with no call.
  Future<void> callEnded() => _inTurn(() async {
    _callOn = false;
    _behind = false;
    _applied = null;
    sharing = false;
    channelName = null;
    serverName = null;
    if (!await backend.isRunning) return;
    final error = await backend.stop();
    if (error != null) log('CallForegroundService: could not stop – $error');
  });
}
