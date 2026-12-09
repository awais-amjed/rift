import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/participant_info.dart';
import 'package:rift/logic/services/participant_roster.dart';
import 'package:rift/logic/services/voice_status_icons.dart';

void main() {
  const roster = [
    ParticipantInfo(
      identity: 'sam~dev1',
      userId: 'sam',
      name: 'Sam',
      reportsCs2: true,
      cs2Dead: true,
    ),
    ParticipantInfo(
      identity: 'ali~dev1',
      userId: 'ali',
      name: 'Ali',
      reportsCs2: true,
    ),
    ParticipantInfo(identity: 'jo~dev1', userId: 'jo', name: 'Jo'),
  ];

  test('the CS2 mark of whoever has the identity: only while dead', () {
    expect(
      ParticipantRoster.cs2Mark(roster, 'sam~dev1'),
      VoiceStatusIcon.cs2Dead,
    );
    expect(ParticipantRoster.cs2Mark(roster, 'ali~dev1'), isNull);
    expect(ParticipantRoster.cs2Mark(roster, 'jo~dev1'), isNull);
  });

  test('another device of the same person has their mark', () {
    expect(
      ParticipantRoster.cs2Mark(roster, 'sam~dev2'),
      VoiceStatusIcon.cs2Dead,
    );
  });

  test('a share never has one', () {
    expect(ParticipantRoster.cs2Mark(roster, 'sam~dev1_screenshare'), isNull);
    expect(ParticipantRoster.cs2Mark(roster, 'nobody~dev1'), isNull);
  });
}
