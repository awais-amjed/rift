import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';

import '../helper_methods.dart';
import 'call_notification_content.dart';
import 'call_notification_task.dart';
import 'call_service_keeper.dart';
import 'host_platform.dart';
import 'notification_service.dart';

/// Over the helper budget and one job: Android's foreground service for a call
/// — starting it, keeping its notification current, and ending it.
///
/// The Android foreground service that keeps a call alive, and the one that
/// lets a screen be captured.
///
/// **LiveKit does not do this.** Its Android plugin manages audio focus and
/// routing and nothing else — there is no foreground service anywhere in the
/// SDK. What that buys is a call that survives being backgrounded for a
/// while: the process is holding audio focus and an open recorder, so the
/// system is in no hurry. It is not a promise. Left long enough, or on a
/// device in Doze, the process is killed and the call goes with it.
///
/// A capture is stricter. From Android 14 MediaProjection is refused outright
/// unless a foreground service declaring `mediaProjection` is *already*
/// running, which is why sharing and calling cannot share one declaration:
///
/// - a call can satisfy `microphone` once RECORD_AUDIO is granted, and
///   `mediaPlayback` while it is only listened to;
/// - `camera` only once CAMERA has been granted, which does not happen until
///   the camera is first switched on;
/// - `mediaProjection` only after the user has answered the consent sheet.
///
/// Declare all three at once and every plain call would be starting a service
/// with two unmet prerequisites. So the manifest lists them as what this
/// service *may* be, and each start says which of them it actually is — see
/// `CallServiceKeeper._types`. The service is restarted rather than amended
/// when that set changes, because the type is fixed at `startForeground`, and
/// only while Rift can be seen, since Android refuses a start from the
/// background: [CallServiceKeeper] holds those rules.
///
/// A type left out is not cosmetic: Android cuts off the hardware it names
/// once the app is in the background. Without `camera` a backgrounded video
/// call keeps its audio and loses its picture.
///
/// The notification it posts is not only the price of admission: once the app
/// is put away it is the whole of the call's user interface, so it names the
/// channel and carries the two controls worth having there — see
/// [callNotificationTask] for how a press gets back here.
///
/// A no-op off Android. Desktops do not evict a running app, and iOS wants a
/// different mechanism entirely.
class CallForegroundService {
  const CallForegroundService._();

  static bool _initialised = false;

  static final CallServiceKeeper _keeper = CallServiceKeeper(
    backend: const _PluginBackend(),
    inFront: _inFront,
    log: HelperMethods.printDebug,
  );

  /// Rift's window can be seen: resumed, or under Android's own sheet (the
  /// share's consent), which reports it inactive. Not yet known counts as
  /// seen, as nothing asks before the first frame.
  static bool _inFront() => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  // ignore: unused_field
  static AppLifecycleListener? _lifecycle;

  /// What its buttons do. Held here rather than passed through the service
  /// because a press arrives long after the call was joined, from an isolate
  /// that knows nothing but a button id.
  static VoidCallback? _onToggleMute;
  static VoidCallback? _onLeave;

  static void _ensureInitialised() {
    if (_initialised) return;
    // The port a button press comes back on. Opened here rather than in main
    // because nothing can send on it until a service exists, and this runs
    // before the first one does.
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'rift_call',
        channelName: 'Ongoing call',
        channelDescription:
            'Shown while a call is connected, so Android keeps it running.',
        // Low: the notification is the price of staying alive, not news. It
        // must exist and must not buzz.
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        // The one notification the app posts more than once. Re-announcing it
        // on every mute would make a control feel like an alert.
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        // Nothing to run on a timer. The service exists to hold the process
        // up, and the call itself is driven from the main isolate.
        eventAction: ForegroundTaskEventAction.nothing(),
        // Not started at boot: there is no call to hold up then.
        autoRunOnBoot: false,
        allowWakeLock: true,
      ),
    );
    // What waited for Rift to be seen is done when it is.
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_keeper.cameIntoView()),
    );
    _initialised = true;
  }

  /// A message from the handler isolate: a button pressed in the shade, or
  /// the notification swiped away.
  ///
  /// Anything else on the port is not ours and is ignored rather than guessed
  /// at — the port is shared by whatever else the app might one day run.
  static void _onTaskData(Object data) {
    switch (data) {
      case kCallMuteButtonId:
        _onToggleMute?.call();
      case kCallLeaveButtonId:
        _onLeave?.call();
      case kCallNotificationDismissed:
        unawaited(_keeper.refresh());
    }
  }

  /// Holds the process up for the duration of a call, and says in the shade
  /// which call it is. A rejoin of the same call lands here too, and keeps
  /// the service it has.
  static Future<void> callStarted({
    required String channelName,
    String? serverName,
    required bool micEnabled,
    required VoidCallback onToggleMute,
    required VoidCallback onLeave,
  }) async {
    if (!HostPlatform.isAndroid) return;
    _ensureInitialised();
    _onToggleMute = onToggleMute;
    _onLeave = onLeave;
    try {
      await _keeper.callStarted(
        channelName: channelName,
        serverName: serverName,
        micEnabled: micEnabled,
      );
    } catch (e) {
      // A call that runs without the service is still a call — it is only
      // less likely to survive the app being put away. Not worth refusing to
      // connect over.
      HelperMethods.printDebug('CallForegroundService: could not start – $e');
    }
  }

  /// Adds `mediaProjection`, which has to be running *before* the capture
  /// starts. Returns whether it is now in force: false means the capture
  /// should not be attempted, because Android will refuse it.
  static Future<bool> screenShareStarting() async {
    if (!HostPlatform.isAndroid) return true;
    _ensureInitialised();
    _shareProblemOver();
    try {
      return await _keeper.screenShareStarting();
    } catch (e) {
      HelperMethods.printDebug(
        'CallForegroundService: could not add mediaProjection – $e',
      );
      return false;
    }
  }

  /// Drops back to the call's own service once sharing ends.
  static Future<void> screenShareStopped() async {
    if (!HostPlatform.isAndroid) return;
    _shareProblemOver();
    try {
      await _keeper.screenShareStopped();
    } catch (e) {
      HelperMethods.printDebug(
        'CallForegroundService: could not drop back – $e',
      );
    }
  }

  /// Viewers cannot see the running share. The notification says so until the
  /// share ends; a new one starts clean ([screenShareStarting]).
  ///
  /// [alert] is for someone not looking at Rift. This notification changes
  /// without a sound or a pop-up, so only a person opening the shade would
  /// ever read it.
  static Future<void> shareNotSeen({required bool alert}) async {
    if (!HostPlatform.isAndroid || !_keeper.sharing) return;
    _keeper.shareNotSeen = true;
    final content = _keeper.content;
    if (alert) {
      unawaited(
        NotificationService.instance.showShareProblem(
          title: content.title,
          body: content.text,
        ),
      );
    }
    try {
      await _keeper.refresh();
    } catch (e) {
      HelperMethods.printDebug(
        'CallForegroundService: could not report the share – $e',
      );
    }
  }

  /// Nothing is left to warn about once that share has ended.
  static void _shareProblemOver() {
    if (!_keeper.shareNotSeen) return;
    _keeper.shareNotSeen = false;
    unawaited(NotificationService.instance.cancelShareProblem());
  }

  /// The mic has been muted or unmuted, from anywhere — the app, the shade,
  /// or a moderator. The notification says so and its button flips to the
  /// other verb.
  static Future<void> micChanged(bool enabled) async {
    if (!HostPlatform.isAndroid || _keeper.micEnabled == enabled) return;
    try {
      await _keeper.micChanged(enabled);
    } catch (e) {
      HelperMethods.printDebug(
        'CallForegroundService: could not follow the mic – $e',
      );
    }
  }

  /// The camera has been switched on or off.
  ///
  /// Only the first switch-on usually matters: that is when CAMERA is granted
  /// and the service can start claiming the type. Skipped entirely while
  /// sharing — restarting the service would take `mediaProjection` away for
  /// an instant, and Android ends a capture whose service has gone. Losing
  /// the camera in the background for the rest of a share is much the smaller
  /// problem, and the share ending re-applies the set anyway.
  static Future<void> cameraChanged() async {
    if (!HostPlatform.isAndroid) return;
    try {
      await _keeper.cameraChanged();
    } catch (e) {
      HelperMethods.printDebug(
        'CallForegroundService: could not follow the camera – $e',
      );
    }
  }

  /// The call is over; nothing is holding the process up any more. Only a
  /// real end: a rejoin keeps the service ([CallServiceKeeper]).
  static Future<void> callEnded() async {
    if (!HostPlatform.isAndroid) return;
    _shareProblemOver();
    // Dropped so a press that raced the hang-up cannot reach a call that has
    // already gone.
    _onToggleMute = null;
    _onLeave = null;
    try {
      await _keeper.callEnded();
    } catch (e) {
      HelperMethods.printDebug('CallForegroundService: could not stop – $e');
    }
  }
}

/// [CallServiceBackend] on flutter_foreground_task.
class _PluginBackend implements CallServiceBackend {
  const _PluginBackend();

  /// The status-bar icon, named in the manifest's meta-data — the only way the
  /// plugin takes one. Without it the plugin uses the launcher icon, and
  /// Android, which draws a notification icon from its alpha alone, showed an
  /// empty circle. Given on every update too: one that leaves it out falls
  /// back to the launcher icon again.
  static const _icon = NotificationIcon(
    metaDataName: 'com.codingfries.rift.NOTIFICATION_ICON',
  );

  /// Mute and leave: the two things you do to a call you are not looking at.
  static List<NotificationButton> _buttons(CallNotificationContent content) => [
    NotificationButton(
      id: CallNotificationContent.muteId,
      text: content.muteLabel,
    ),
    const NotificationButton(
      id: CallNotificationContent.leaveId,
      text: CallNotificationContent.leaveLabel,
    ),
  ];

  static Object? _failure(ServiceRequestResult result) => switch (result) {
    ServiceRequestFailure(:final error) => error,
    ServiceRequestSuccess() => null,
  };

  @override
  Future<bool> get isRunning => FlutterForegroundTask.isRunningService;

  @override
  Future<bool> get micGranted => Permission.microphone.isGranted;

  @override
  Future<bool> get cameraGranted => Permission.camera.isGranted;

  @override
  Future<Object?> start(
    List<ForegroundServiceTypes> types,
    CallNotificationContent content,
  ) async => _failure(
    await FlutterForegroundTask.startService(
      serviceTypes: types,
      notificationTitle: content.title,
      notificationText: content.text,
      notificationIcon: _icon,
      notificationButtons: _buttons(content),
      callback: callNotificationTask,
    ),
  );

  @override
  Future<Object?> update(CallNotificationContent content) async => _failure(
    await FlutterForegroundTask.updateService(
      notificationTitle: content.title,
      notificationText: content.text,
      notificationIcon: _icon,
      notificationButtons: _buttons(content),
    ),
  );

  @override
  Future<Object?> stop() async =>
      _failure(await FlutterForegroundTask.stopService());
}
