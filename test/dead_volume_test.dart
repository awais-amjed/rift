import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/services/cs2/dead_volume.dart';

void main() {
  const normal = DeadPlayerSettings();
  const lower30 = DeadPlayerSettings(
    hearing: DeadHearing.lower,
    hearingPercent: 30,
  );
  const lower50 = DeadPlayerSettings(hearing: DeadHearing.lower);
  const mute = DeadPlayerSettings(hearing: DeadHearing.mute);

  double volume(
    DeadPlayerSettings listener, {
    int? sender,
    bool senderDead = true,
    bool listenerDead = false,
  }) => deadVolume(
    listener: listener,
    senderLowerTo: sender,
    senderDead: senderDead,
    listenerDead: listenerDead,
  );

  test('an alive player is unchanged', () {
    expect(volume(mute, sender: 50, senderDead: false), 1.0);
  });

  test('a dead listener hears dead players as usual', () {
    expect(volume(mute, sender: 50, listenerDead: true), 1.0);
  });

  test('Mute mutes', () => expect(volume(mute), 0.0));

  test('the quieter of the two wins', () {
    expect(volume(lower30, sender: 50), 0.3);
    expect(volume(lower50, sender: 20), 0.2);
  });

  test('a listener on Normal gets the sender\'s own lowering', () {
    expect(volume(normal, sender: 50), 0.5);
  });

  test('a listener\'s lowering with nothing from the sender', () {
    expect(volume(lower50), 0.5);
  });

  test('Mute beats the sender\'s lowering', () {
    expect(volume(mute, sender: 50), 0.0);
  });

  test('Normal both ways is unchanged', () {
    expect(volume(normal), 1.0);
  });
}
