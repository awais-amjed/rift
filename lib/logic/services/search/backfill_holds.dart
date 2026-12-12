import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import '../host_platform.dart';

/// Why the background download is waiting, as settings says it.
enum BackfillHold { call, game, meteredData, lowBattery }

/// What the person chose to have the download wait out (Settings → Search):
/// a call off by default, a game and mobile data on.
typedef BackfillChoices = ({bool calls, bool games, bool mobileData});

/// When the background download for search waits: while it would get in the
/// way of a call or a game, or, on a phone, cost data or battery
/// (`docs/message-search/DESIGN.md`, *The background download*).
class BackfillHolds {
  final bool Function() _inCall;
  final bool Function() _gameRunning;
  final BackfillChoices Function() _choices;

  /// Whether this is a phone, whose data and battery are read; the
  /// platform's answer unless a test says.
  final bool _phone;
  final Battery _battery;
  final Connectivity _connectivity;

  BackfillHolds({
    required bool Function() inCall,
    required bool Function() gameRunning,
    required BackfillChoices Function() choices,
    bool? isPhone,
    Battery? battery,
    Connectivity? connectivity,
  }) : _inCall = inCall,
       _gameRunning = gameRunning,
       _choices = choices,
       _phone = isPhone ?? HostPlatform.isMobile,
       _battery = battery ?? Battery(),
       _connectivity = connectivity ?? Connectivity();

  /// Under this, and not charging, a phone's battery is low.
  static const lowBattery = 20;

  /// What holds it, if anything; a call or a game before a phone's data
  /// or battery, since those pass by themselves. A call, a game and mobile
  /// data hold it only as the person chose; a low battery always does.
  static BackfillHold? holdFor({
    required bool inCall,
    required bool pauseInCalls,
    required bool gameRunning,
    required bool pauseInGames,
    required bool isPhone,
    required bool unmetered,
    required bool pauseOnMobileData,
    required int? batteryPercent,
    required bool charging,
  }) {
    if (inCall && pauseInCalls) return BackfillHold.call;
    if (gameRunning && pauseInGames) return BackfillHold.game;
    if (!isPhone) return null;
    if (!unmetered && pauseOnMobileData) return BackfillHold.meteredData;
    final low =
        batteryPercent != null && batteryPercent < lowBattery && !charging;
    return low ? BackfillHold.lowBattery : null;
  }

  /// What holds it now, or null to go on. A phone's battery and network are read only on a
  /// phone, and one that cannot be read does not hold it.
  Future<BackfillHold?> now() async {
    final phone = _phone;
    final choices = _choices();
    final inCall = _inCall();
    final gameRunning = _gameRunning();
    // A call or game it is not told to wait out must not skip the phone's
    // own checks: in a call on mobile data it still waits for Wi-Fi.
    final heldAlready =
        (inCall && choices.calls) || (gameRunning && choices.games);
    var unmetered = true;
    int? percent;
    var charging = false;
    if (phone && !heldAlready) {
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
    return holdFor(
      inCall: inCall,
      pauseInCalls: choices.calls,
      gameRunning: gameRunning,
      pauseInGames: choices.games,
      isPhone: phone,
      unmetered: unmetered,
      pauseOnMobileData: choices.mobileData,
      batteryPercent: percent,
      charging: charging,
    );
  }
}
