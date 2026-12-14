import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/services/call_volume.dart';
import 'package:rift/logic/services/cs2/dead_volume.dart';

void main() {
  // Only a listener playing CS2 beside the call hears anyone lowered.
  const normal = DeadPlayerSettings(report: true);
  const lower30 = DeadPlayerSettings(
    report: true,
    hearing: DeadHearing.lower,
    hearingPercent: 30,
  );
  const lower50 = DeadPlayerSettings(report: true, hearing: DeadHearing.lower);
  const mute = DeadPlayerSettings(report: true, hearing: DeadHearing.mute);

  double volume(
    DeadPlayerSettings listener, {
    int? sender,
    bool senderDead = true,
    bool listenerDead = false,
    bool listenerPlaying = true,
    String senderId = 'ana',
  }) => deadVolume(
    listener: listener,
    senderId: senderId,
    senderLowerTo: sender,
    senderDead: senderDead,
    listenerDead: listenerDead,
    listenerPlaying: listenerPlaying,
  );

  test('an alive player is unchanged', () {
    expect(volume(mute, sender: 50, senderDead: false), 1.0);
  });

  test('a dead listener hears dead players as usual', () {
    expect(volume(mute, sender: 50, listenerDead: true), 1.0);
  });

  test('Mute mutes', () => expect(volume(mute), 0.0));

  test('the quieter of the two wins', () {
    expect(volume(lower30, sender: 50), closeTo(0.027, 1e-9));
    expect(volume(lower50, sender: 20), closeTo(0.008, 1e-9));
  });

  test('a listener on Normal gets the sender\'s own lowering', () {
    expect(volume(normal, sender: 50), closeTo(0.125, 1e-9));
  });

  test('a listener\'s lowering with nothing from the sender', () {
    expect(volume(lower50), closeTo(0.125, 1e-9));
  });

  test('Mute beats the sender\'s lowering', () {
    expect(volume(mute, sender: 50), 0.0);
  });

  test('a percent sounds as the volume sliders do: 50% is 18 dB down', () {
    expect(volume(lower50), closeTo(CallVolume.personGain(0.5), 1e-9));
  });

  test('a sender on Mute is muted for everyone alive', () {
    expect(volume(normal, sender: 0), 0.0);
    expect(volume(lower50, sender: 0), 0.0);
    expect(volume(const DeadPlayerSettings(), sender: 0), 0.0);
  });

  test('a sender on Mute is still heard by a dead listener', () {
    expect(volume(normal, sender: 0, listenerDead: true), 1.0);
  });

  test('Normal both ways is unchanged', () {
    expect(volume(normal), 1.0);
  });

  group('the speaking ring', () {
    test('lights for a voice you hear, lowered or not', () {
      expect(showsSpeaking(speaking: true, dead: 1.0), isTrue);
      expect(showsSpeaking(speaking: true, dead: 0.125), isTrue);
    });

    test('stays dark for a dead player muted for you', () {
      expect(showsSpeaking(speaking: true, dead: 0.0), isFalse);
    });

    test('stays dark for somebody not talking', () {
      expect(showsSpeaking(speaking: false, dead: 1.0), isFalse);
    });
  });

  group('a choice for one person', () {
    test('Mute for them while everyone else is Normal', () {
      final listener = normal.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.mute),
      );
      expect(volume(listener), 0.0);
      expect(volume(listener, senderId: 'ben'), 1.0);
    });

    test('Normal for them while everyone else is muted', () {
      final listener = mute.forPerson('ana', const PersonDeadHearing());
      expect(volume(listener), 1.0);
      expect(volume(listener, senderId: 'ben'), 0.0);
    });

    test('beats their own lowering or mute', () {
      final listener = mute.forPerson('ana', const PersonDeadHearing());
      expect(volume(listener, sender: 50), 1.0);
      expect(volume(listener, sender: 0), 1.0);
    });

    test('Lower for them is heard at that percent, whatever they ask', () {
      final listener = normal.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.lower, percent: 50),
      );
      expect(volume(listener, sender: 20), closeTo(0.125, 1e-9));
      expect(volume(listener, sender: 0), closeTo(0.125, 1e-9));
    });

    test('Mute for them mutes, whatever they ask', () {
      final listener = normal.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.mute),
      );
      expect(volume(listener, sender: 50), 0.0);
    });

    test('everyone else still gets the quieter of the two', () {
      final listener = lower50.forPerson('ana', const PersonDeadHearing());
      expect(
        volume(listener, senderId: 'ben', sender: 20),
        closeTo(0.008, 1e-9),
      );
    });

    test('Lower to their own percent', () {
      final listener = lower50.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.lower, percent: 30),
      );
      expect(volume(listener), closeTo(0.027, 1e-9));
    });

    test('a dead listener still hears them', () {
      final listener = normal.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.mute),
      );
      expect(volume(listener, listenerDead: true), 1.0);
    });
  });

  group('a listener who does not tell the call', () {
    const silentMute = DeadPlayerSettings(hearing: DeadHearing.mute);

    test('cannot mute or lower the dead', () {
      expect(volume(silentMute, listenerPlaying: false), 1.0);
      final one = silentMute.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.lower, percent: 10),
      );
      expect(volume(one, listenerPlaying: false), 1.0);
    });

    test('hears a sender on Lower or Mute as usual', () {
      expect(volume(silentMute, sender: 50, listenerPlaying: false), 1.0);
      expect(volume(silentMute, sender: 0, listenerPlaying: false), 1.0);
    });
  });

  group('a listener set up for CS2 but not playing it', () {
    test('cannot mute or lower the dead', () {
      expect(volume(mute, listenerPlaying: false), 1.0);
      expect(volume(lower50, listenerPlaying: false), 1.0);
      final one = normal.forPerson(
        'ana',
        const PersonDeadHearing(hearing: DeadHearing.lower, percent: 10),
      );
      expect(volume(one, listenerPlaying: false), 1.0);
    });

    test('hears a sender on Lower or Mute as usual', () {
      expect(volume(mute, sender: 50, listenerPlaying: false), 1.0);
      expect(volume(normal, sender: 0, listenerPlaying: false), 1.0);
    });
  });
}
