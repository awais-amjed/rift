import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/search/backfill_holds.dart';

bool _hold({
  bool inCall = false,
  bool gameRunning = false,
  bool isPhone = false,
  bool unmetered = true,
  int? batteryPercent = 100,
  bool charging = false,
}) => BackfillHolds.shouldHold(
  inCall: inCall,
  gameRunning: gameRunning,
  isPhone: isPhone,
  unmetered: unmetered,
  batteryPercent: batteryPercent,
  charging: charging,
);

void main() {
  test('nothing in the way: it runs', () {
    expect(_hold(), isFalse);
    expect(_hold(isPhone: true), isFalse);
  });

  test('a call holds it, on a computer and on a phone', () {
    expect(_hold(inCall: true), isTrue);
    expect(_hold(inCall: true, isPhone: true), isTrue);
  });

  test('a running game holds it', () {
    expect(_hold(gameRunning: true), isTrue);
  });

  test('a metered connection holds it on a phone only', () {
    expect(_hold(isPhone: true, unmetered: false), isTrue);
    expect(_hold(unmetered: false), isFalse);
  });

  test('a low battery holds it on a phone unless it is charging', () {
    expect(_hold(isPhone: true, batteryPercent: 19), isTrue);
    expect(_hold(isPhone: true, batteryPercent: 20), isFalse);
    expect(_hold(isPhone: true, batteryPercent: 5, charging: true), isFalse);
    expect(_hold(batteryPercent: 5), isFalse);
  });

  test('an unknown battery level does not hold it', () {
    expect(_hold(isPhone: true, batteryPercent: null), isFalse);
  });

  test('conditions together', () {
    expect(_hold(isPhone: true, unmetered: false, charging: true), isTrue);
    expect(
      _hold(isPhone: true, batteryPercent: 10, charging: true, inCall: true),
      isTrue,
    );
    expect(_hold(isPhone: true, batteryPercent: 50, charging: true), isFalse);
  });
}
