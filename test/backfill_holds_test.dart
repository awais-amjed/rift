import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/search/backfill_holds.dart';

BackfillHold? _hold({
  bool inCall = false,
  bool gameRunning = false,
  bool isPhone = false,
  bool unmetered = true,
  int? batteryPercent = 100,
  bool charging = false,
}) => BackfillHolds.holdFor(
  inCall: inCall,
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
