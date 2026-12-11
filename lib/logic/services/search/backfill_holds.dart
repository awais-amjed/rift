import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// When the background download for search waits: while it would get in the
/// way of a call or a game, or, on a phone, cost data or battery
/// (`docs/message-search/DESIGN.md`, *The background download*).
class BackfillHolds {
  final bool Function() _inCall;
  final bool Function() _gameRunning;
  final Battery _battery;
  final Connectivity _connectivity;

  BackfillHolds({
    required bool Function() inCall,
    required bool Function() gameRunning,
    Battery? battery,
    Connectivity? connectivity,
  }) : _inCall = inCall,
       _gameRunning = gameRunning,
       _battery = battery ?? Battery(),
       _connectivity = connectivity ?? Connectivity();

  /// Under this, and not charging, a phone's battery is low.
  static const lowBattery = 20;

  static bool shouldHold({
    required bool inCall,
    required bool gameRunning,
    required bool isPhone,
    required bool unmetered,
    required int? batteryPercent,
    required bool charging,
  }) {
    if (inCall || gameRunning) return true;
    if (!isPhone) return false;
    if (!unmetered) return true;
    return batteryPercent != null && batteryPercent < lowBattery && !charging;
  }

  static bool get _isPhone => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Whether to wait now. A phone's battery and network are read only on a
  /// phone, and one that cannot be read does not hold it.
  Future<bool> now() async {
    final phone = _isPhone;
    var unmetered = true;
    int? percent;
    var charging = false;
    if (phone && !_inCall() && !_gameRunning()) {
      try {
        final links = await _connectivity.checkConnectivity();
        unmetered =
            links.contains(ConnectivityResult.wifi) ||
            links.contains(ConnectivityResult.ethernet);
      } catch (_) {}
      try {
        percent = await _battery.batteryLevel;
        final state = await _battery.batteryState;
        charging = state == BatteryState.charging || state == BatteryState.full;
      } catch (_) {}
    }
    return shouldHold(
      inCall: _inCall(),
      gameRunning: _gameRunning(),
      isPhone: phone,
      unmetered: unmetered,
      batteryPercent: percent,
      charging: charging,
    );
  }
}
