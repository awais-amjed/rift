import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/search/backfill_holds.dart';

BackfillHold? _hold({
  bool inCall = false,
  bool pauseInCalls = true,
  bool pauseInGames = true,
  bool pauseOnMobileData = true,
  bool gameRunning = false,
  bool isPhone = false,
  bool unmetered = true,
  int? batteryPercent = 100,
  bool charging = false,
}) => BackfillHolds.holdFor(
  inCall: inCall,
  pauseInCalls: pauseInCalls,
  pauseInGames: pauseInGames,
  pauseOnMobileData: pauseOnMobileData,
  gameRunning: gameRunning,
  isPhone: isPhone,
  unmetered: unmetered,
  batteryPercent: batteryPercent,
  charging: charging,
);

void main() {
  test('nothing in the way: it runs', () {
    expect(_hold(), isNull);
    expect(_hold(isPhone: true), isNull);
  });

  // Each is the person's choice. A call is off by default (Rift is mostly
  // open during one, and someone who only opens it then would otherwise
  // never get their history); a game and mobile data are on.
  test('a call holds it only when the person chose that', () {
    expect(_hold(inCall: true, pauseInCalls: false), isNull);
    expect(_hold(inCall: true, isPhone: true, pauseInCalls: false), isNull);
    expect(
      _hold(inCall: true, gameRunning: true, pauseInCalls: false),
      BackfillHold.game,
    );
  });

  test('a game holds it only when the person chose that', () {
    expect(_hold(gameRunning: true, pauseInGames: false), isNull);
    expect(
      _hold(gameRunning: true, inCall: true, pauseInGames: false),
      BackfillHold.call,
    );
  });

  test('mobile data holds it only when the person chose that', () {
    expect(
      _hold(isPhone: true, unmetered: false, pauseOnMobileData: false),
      isNull,
    );
    expect(
      _hold(
        isPhone: true,
        unmetered: false,
        pauseOnMobileData: false,
        batteryPercent: 5,
      ),
      BackfillHold.lowBattery,
    );
  });

  // A call it is not told to wait out must not skip the phone's own checks.
  test(
    'a phone in a call it carries on through still waits for Wi-Fi',
    () async {
      final holds = BackfillHolds(
        inCall: () => true,
        gameRunning: () => false,
        choices: () => (calls: false, games: true, mobileData: true),
        isPhone: true,
        battery: _FullBattery(),
        connectivity: _OnMobileData(),
      );
      expect(await holds.now(), BackfillHold.meteredData);
    },
  );

  test('a call holds it, on a computer and on a phone', () {
    expect(_hold(inCall: true), BackfillHold.call);
    expect(_hold(inCall: true, isPhone: true), BackfillHold.call);
  });

  test('a running game holds it', () {
    expect(_hold(gameRunning: true), BackfillHold.game);
  });

  test('a metered connection holds it on a phone only', () {
    expect(_hold(isPhone: true, unmetered: false), BackfillHold.meteredData);
    expect(_hold(unmetered: false), isNull);
  });

  test('a low battery holds it on a phone unless it is charging', () {
    expect(_hold(isPhone: true, batteryPercent: 19), BackfillHold.lowBattery);
    expect(_hold(isPhone: true, batteryPercent: 20), isNull);
    expect(_hold(isPhone: true, batteryPercent: 5, charging: true), isNull);
    expect(_hold(batteryPercent: 5), isNull);
  });

  test('an unknown battery level does not hold it', () {
    expect(_hold(isPhone: true, batteryPercent: null), isNull);
  });

  test(
    'conditions together: the call, then the game, then data, then battery',
    () {
      expect(
        _hold(isPhone: true, unmetered: false, charging: true),
        BackfillHold.meteredData,
      );
      expect(
        _hold(isPhone: true, batteryPercent: 10, charging: true, inCall: true),
        BackfillHold.call,
      );
      expect(_hold(inCall: true, gameRunning: true), BackfillHold.call);
      expect(
        _hold(isPhone: true, gameRunning: true, unmetered: false),
        BackfillHold.game,
      );
      expect(
        _hold(isPhone: true, unmetered: false, batteryPercent: 5),
        BackfillHold.meteredData,
      );
      expect(_hold(isPhone: true, batteryPercent: 50, charging: true), isNull);
    },
  );
}

class _OnMobileData implements Connectivity {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.mobile,
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FullBattery implements Battery {
  @override
  Future<int> get batteryLevel async => 90;

  @override
  Future<BatteryState> get batteryState async => BatteryState.discharging;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
