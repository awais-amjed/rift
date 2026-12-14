import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/games/dpdfnet_step_up.dart';

void main() {
  late int drops;
  late Duration? downFor;
  late int stepUps;

  /// The model goes over to DPDFNet-2, [ago] before the scan looks.
  void drop([Duration ago = Duration.zero]) {
    drops++;
    downFor = ago;
  }

  DpdfnetStepUp stepUp() => DpdfnetStepUp(
    drops: () => (count: drops, downFor: downFor),
    stepUp: () {
      stepUps++;
      downFor = null;
    },
  );

  setUp(() {
    drops = 0;
    downFor = null;
    stepUps = 0;
  });

  test('a drop during a game steps back up 30 s after it closes', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      it.gameStarted();
      drop();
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
      drop();
      it.gameStopped();
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 1);
      it.dispose();
    });
  });

  test('a drop from well before the game stays down', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      drop(const Duration(seconds: 20));
      it.gameStarted();
      it.gameStopped();
      async.elapse(const Duration(minutes: 2));
      expect(stepUps, 0);
      it.dispose();
    });
  });

  test('a drop as the game launched, before the scan saw it, is its', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      drop(const Duration(seconds: 4));
      it.gameStarted();
      it.gameStopped();
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 1);
      it.dispose();
    });
  });

  test(
    'a drop still standing from the last call is not from before the game',
    () {
      fakeAsync((async) {
        drop(const Duration(minutes: 5));
        final it = stepUp()..callStarted();
        it.gameStarted();
        it.gameStopped();
        async.elapse(DpdfnetStepUp.grace);
        expect(stepUps, 1);
        it.dispose();
      });
    },
  );

  test('a new room starts afresh, with the game still open', () {
    fakeAsync((async) {
      final it = stepUp()..callStarted();
      drop(const Duration(seconds: 20));
      it.gameStarted();
      // Another channel: the model has another go there, and the game,
      // still open, drops it.
      downFor = null;
      it.callStarted();
      drop();
      it.gameStopped();
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 1);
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
      drop();
      it.gameStopped();
      async.elapse(const Duration(seconds: 20));
      downFor = const Duration(seconds: 20);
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
      drop();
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
      drop();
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
      drop();
      it.gameStopped();
      downFor = null;
      async.elapse(DpdfnetStepUp.grace);
      expect(stepUps, 0);
      it.dispose();
    });
  });
}
