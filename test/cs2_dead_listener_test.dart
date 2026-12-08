import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/games/cs2_dead_listener.dart';

void main() {
  bool runs({
    bool supported = true,
    bool inCall = true,
    bool report = true,
    String? token = 'abc',
    String? gameKey = 'steam:730',
  }) => Cs2DeadListener.runs(
    supported: supported,
    inCall: inCall,
    report: report,
    token: token,
    gameKey: gameKey,
  );

  test('runs with CS2 open in a call, set up', () => expect(runs(), isTrue));

  test('not where CS2 cannot run, as on the Mac', () {
    expect(runs(supported: false), isFalse);
  });

  test('not outside a call', () => expect(runs(inCall: false), isFalse));

  test('not while switched off, or with no token', () {
    expect(runs(report: false), isFalse);
    expect(runs(token: null), isFalse);
  });

  test('not while another game, or none, is running', () {
    expect(runs(gameKey: 'steam:570'), isFalse);
    expect(runs(gameKey: null), isFalse);
  });
}
