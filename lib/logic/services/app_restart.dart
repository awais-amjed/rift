import 'package:flutter/services.dart';

/// Rift quitting and starting itself again, on a Mac.
///
/// A Mac tells a running app about some permissions only when it starts:
/// Input Monitoring switched on for a running Rift left its keys deaf
/// outside the window until Rift was quit and opened again (Dec 2 2026). The
/// runner starts a helper that opens Rift once this copy has quit
/// (`RiftRelaunch.h`); the caller then quits, keeping the call to rejoin as
/// an update does.
class AppRestart {
  const AppRestart._();

  static const MethodChannel _channel = MethodChannel('rift/relaunch');

  /// Starts the helper. False when it did not start, or there is no runner
  /// to ask: then nothing will open Rift again, so nothing may quit it.
  static Future<bool> relaunch() async {
    try {
      return await _channel.invokeMethod<bool>('relaunch') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
