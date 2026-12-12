import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/silent_voice_watch.dart';

void main() {
  final start = DateTime(2026, 12, 12, 20);
  DateTime at(int seconds) => start.add(Duration(seconds: seconds));

  /// Feeds [watch] one reading a second from [from], all at [energy], and
  /// says which of them tripped it.
  List<bool> feed(
    SilentVoiceWatch watch,
    int from,
    int count, {
    double? energy = 0,
    double gain = 1,
    String sid = 'TR_a',
  }) => [
    for (var i = 0; i < count; i++)
      watch.speaking(sid, now: at(from + i), energy: energy, gain: gain),
  ];

  group('SilentVoiceWatch', () {
    test('trips once a voice the server hears plays nothing four times', () {
      final watch = SilentVoiceWatch();
      // The first reading is where its energy starts, and inside the grace.
      expect(feed(watch, 0, 1), [false]);
      expect(feed(watch, 6, 4), [false, false, false, true]);
    });

    test('a sound played between readings starts the count again', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1, energy: 0);
      feed(watch, 6, 3, energy: 0);
      // Heard: the energy rose well past comfort noise.
      expect(feed(watch, 9, 1, energy: 0.01), [false]);
      expect(feed(watch, 10, 3, energy: 0.01), [false, false, false]);
      expect(feed(watch, 13, 1, energy: 0.01), [true]);
    });

    test('comfort noise does not count as hearing them', () {
      final watch = SilentVoiceWatch();
      var energy = 0.0;
      final tripped = <bool>[];
      for (var i = 0; i < 10; i++) {
        energy += 2e-6;
        tripped.add(
          watch.speaking('TR_a', now: at(i * 2), energy: energy, gain: 1),
        );
      }
      expect(tripped, contains(true));
    });

    test('a voice turned down is judged by what it would play at full', () {
      final watch = SilentVoiceWatch();
      // Speech at about -30 dBFS for a second, at 20% gain: 1e-3 * 0.04.
      var energy = 0.0;
      final tripped = <bool>[];
      for (var i = 0; i < 8; i++) {
        energy += 1e-3 * 0.2 * 0.2;
        tripped.add(
          watch.speaking('TR_a', now: at(6 + i), energy: energy, gain: 0.2),
        );
      }
      expect(tripped, everyElement(false));
    });

    test('readings in the first five seconds of a track do not count', () {
      final watch = SilentVoiceWatch();
      expect(feed(watch, 0, 5), everyElement(false));
      expect(feed(watch, 5, 3), [false, false, false]);
      expect(feed(watch, 8, 1), [true]);
    });

    test('no report from the receiver counts as nothing played', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1, energy: null);
      expect(feed(watch, 6, 4, energy: null), [false, false, false, true]);
    });

    test('trips once per track', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1);
      expect(feed(watch, 6, 8).where((t) => t), hasLength(1));
    });

    test('rearm lets a track that tripped trip again', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1);
      expect(feed(watch, 6, 4), [false, false, false, true]);
      watch.rearm('TR_a');
      expect(feed(watch, 10, 4), [false, false, false, true]);
    });

    test('a total that went down is a new receiver, with its own grace', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1, energy: 5);
      feed(watch, 6, 3, energy: 5);
      // Subscribed again under the same publication: its total starts over.
      expect(feed(watch, 9, 5, energy: 0), everyElement(false));
      expect(feed(watch, 14, 4, energy: 0), [false, false, false, true]);
    });

    test('each track counts on its own', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1, sid: 'TR_a');
      feed(watch, 0, 1, sid: 'TR_b');
      feed(watch, 6, 3, sid: 'TR_a');
      expect(feed(watch, 9, 1, sid: 'TR_b'), [false]);
      expect(feed(watch, 9, 1, sid: 'TR_a'), [true]);
    });

    test('keepOnly forgets a track that went, so it starts over', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1);
      feed(watch, 6, 3);
      watch.keepOnly(const {});
      expect(feed(watch, 9, 1), [false]);
      expect(feed(watch, 15, 4), [false, false, false, true]);
    });

    test('clear starts every track over', () {
      final watch = SilentVoiceWatch();
      feed(watch, 0, 1);
      feed(watch, 6, 3);
      watch.clear();
      expect(feed(watch, 9, 1), [false]);
    });
  });

  group('SilentVoiceRejoins', () {
    test('rejoins, then waits out the gap, then rejoins again', () {
      final rejoins = SilentVoiceRejoins();
      expect(rejoins.decide(at(0)), SilentVoiceRejoin.rejoin);
      rejoins.rejoined(at(0));
      expect(rejoins.decide(at(119)), SilentVoiceRejoin.wait);
      expect(rejoins.decide(at(120)), SilentVoiceRejoin.rejoin);
    });

    test('gives up after two rejoins inside fifteen minutes', () {
      final rejoins = SilentVoiceRejoins();
      rejoins.rejoined(at(0));
      rejoins.rejoined(at(120));
      expect(rejoins.decide(at(300)), SilentVoiceRejoin.giveUp);
      expect(rejoins.decide(at(899)), SilentVoiceRejoin.giveUp);
      // The first has aged out: one rejoin left in the window.
      expect(rejoins.decide(at(900)), SilentVoiceRejoin.rejoin);
    });
  });
}
