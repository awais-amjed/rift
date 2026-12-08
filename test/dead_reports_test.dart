import 'package:flutter_test/flutter_test.dart';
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
}
