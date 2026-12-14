import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/games/dpdfnet_step_up.dart';

void main() {
  late bool down;
  late int stepUps;

  DpdfnetStepUp stepUp() => DpdfnetStepUp(
    steppedDown: () => down,
    stepUp: () {
      stepUps++;
      down = false;
    },
  );

  setUp(() {
    down = false;
    stepUps = 0;
  });

  test('a drop during a game steps back up 30 s after it closes', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      it.gameStarted();
      down = true;
      it.gameStopped();
      async.elapse(const Duration(seconds: 29));
      expect(stepUps, 0);
      async.elapse(const Duration(seconds: 1));
      expect(stepUps, 1);
      it.dispose();
    });
  });

  test('a game already running when the call began counts', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      down = true;
      it.gameStopped();
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 1);
      it.dispose();
    });
  });

  test('a drop from before the game stays down', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      down = true;
      it.gameStarted();
      it.gameStopped();
      async.elapse(const Duration(minutes: 2));
      expect(stepUps, 0);
      it.dispose();
    });
  });

  test('no drop, nothing to do', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      it.gameStopped();
      async.elapse(const Duration(minutes: 2));
      expect(stepUps, 0);
      it.dispose();
    });
  });

  test('a game starting within the grace keeps it down', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      down = true;
      it.gameStopped();
      async.elapse(const Duration(seconds: 20));
      it.gameStarted();
      async.elapse(const Duration(minutes: 2));
      expect(stepUps, 0);
      // That game closing starts the grace again.
      it.gameStopped();
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 1);
      it.dispose();
    });
  });

  test('the call ending first leaves it to the next call', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      down = true;
      it.gameStopped();
      async.elapse(const Duration(seconds: 10));
      it.callEnded();
      async.elapse(const Duration(minutes: 2));
      expect(stepUps, 0);
      it.dispose();
    });
  });

  test('a game closing outside a call does nothing', () {
    fakeAsync((async) {
      final it = stepUp();
      down = true;
      it.gameStarted();
      it.gameStopped();
      async.elapse(const Duration(minutes: 2));
      expect(stepUps, 0);
      it.dispose();
    });
  });

  test('stepped up already by the time the grace ends', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      down = true;
      it.gameStopped();
      down = false;
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 0);
      it.dispose();
    });
  });
}
