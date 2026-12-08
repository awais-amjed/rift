import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:rift/logic/services/cs2/dead_signal.dart';

void main() {
  const dead = DeadReport(reporting: true, dead: true, lowerTo: 50);
  const alive = DeadReport(reporting: true);

  test('a report is added, and the next one replaces it', () {
    final first = applyDeadReport(const {}, 'sam', alive);
    expect(first, {'sam': alive});
    expect(applyDeadReport(first, 'sam', dead), {'sam': dead});
  });

  test('somebody who stops reporting is dropped', () {
    final reports = applyDeadReport(
      const {'sam': dead},
      'sam',
      const DeadReport(),
    );
    expect(reports, isEmpty);
  });

  test('somebody who leaves is dropped', () {
    final reports = applyDeadReport(
      const {'sam': dead, 'ali': alive},
      'sam',
      null,
    );
    expect(reports, {'ali': alive});
  });

  test('the input is never changed', () {
    final before = {'sam': dead};
    applyDeadReport(before, 'sam', null);
    expect(before, {'sam': dead});
  });

  test('a joiner is told only while this computer reports', () {
    expect(sendsToJoiner(alive), isTrue);
    expect(sendsToJoiner(dead), isTrue);
    expect(sendsToJoiner(const DeadReport()), isFalse);
  });

  test('a person is heard by the report of whichever device sent it', () {
    final reports = applyDeadReport(const {}, 'sam~pc', dead);
    expect(deadReportOf(reports, 'sam'), dead);
    expect(deadReportOf(reports, 'ali'), isNull);
  });

  test('a report goes when the device that sent it leaves, not before', () {
    final reports = applyDeadReport(const {'sam~pc': dead}, 'sam~phone', null);
    expect(deadReportOf(reports, 'sam'), dead);
    expect(deadReportOf(applyDeadReport(reports, 'sam~pc', null), 'sam'), isNull);
  });

  test('with two of their devices reporting, the dead one counts', () {
    const reports = {'sam~a': alive, 'sam~b': dead};
    expect(deadReportOf(reports, 'sam'), dead);
  });

  test('a joiner is sent the report once their connection is up', () {
    expect(joinerReady(ParticipantState.active), isTrue);
    expect(joinerReady(ParticipantState.joining), isFalse);
    expect(joinerReady(ParticipantState.joined), isFalse);
  });
}
