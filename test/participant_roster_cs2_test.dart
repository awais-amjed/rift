import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/participant_info.dart';
import 'package:rift/logic/services/participant_roster.dart';

void main() {
  const roster = [
    ParticipantInfo(
      identity: 'sam~dev1',
      userId: 'sam',
      name: 'Sam',
      cs2Dead: true,
      cs2DeadVolume: 0,
    ),
    ParticipantInfo(identity: 'ali~dev1', userId: 'ali', name: 'Ali'),
    ParticipantInfo(identity: 'jo~dev1', userId: 'jo', name: 'Jo'),
  ];

  test(
    'how loud whoever has the identity is while dead in CS2: null alive',
    () {
      expect(ParticipantRoster.cs2DeadVolume(roster, 'sam~dev1'), 0);
      expect(ParticipantRoster.cs2DeadVolume(roster, 'ali~dev1'), isNull);
      expect(ParticipantRoster.cs2DeadVolume(roster, 'jo~dev1'), isNull);
    },
  );

  test('another device of the same person is heard the same', () {
    expect(ParticipantRoster.cs2DeadVolume(roster, 'sam~dev2'), 0);
  });

  test('a share never has one', () {
    expect(
      ParticipantRoster.cs2DeadVolume(roster, 'sam~dev1_screenshare'),
      isNull,
    );
    expect(ParticipantRoster.cs2DeadVolume(roster, 'nobody~dev1'), isNull);
  });

  test('a muted dead player\'s other device does not light either', () {
    expect(
      ParticipantRoster.isSpeaking(roster, 'sam~dev2', fallback: true),
      isFalse,
    );
    expect(
      ParticipantRoster.isSpeaking(roster, 'jo~dev2', fallback: true),
      isTrue,
    );
  });
}
