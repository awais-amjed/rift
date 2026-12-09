import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/cs2/dead_signal.dart';

void main() {
  List<int> raw(Map<String, Object?> json) => utf8.encode(jsonEncode(json));

  DeadReport? read(
    List<int> data, {
    String? topic = DeadSignal.topic,
    bool fromParticipant = true,
  }) => DeadSignal.read(
    data: data,
    topic: topic,
    fromParticipant: fromParticipant,
  );

  test('a report goes there and back', () {
    for (final report in const [
      DeadReport(reporting: true, dead: true, lowerTo: 40),
      DeadReport(reporting: true, dead: true, lowerTo: 0),
      DeadReport(reporting: true, dead: false),
      DeadReport(),
    ]) {
      expect(read(DeadSignal.encode(report)), report);
    }
  });

  test('another topic is not a report', () {
    final data = DeadSignal.encode(const DeadReport(reporting: true));
    expect(read(data, topic: 'rift.sound'), isNull);
    expect(read(data, topic: null), isNull);
  });

  test('a packet with no sender is dropped', () {
    final data = DeadSignal.encode(const DeadReport(reporting: true));
    expect(read(data, fromParticipant: false), isNull);
  });

  test('an unknown version is dropped', () {
    expect(read(raw({'v': 2, 'r': true, 'd': true})), isNull);
  });

  test('a lower-to outside 0–99 is dropped', () {
    expect(read(raw({'v': 1, 'r': true, 'd': true, 'l': -1})), isNull);
    expect(read(raw({'v': 1, 'r': true, 'd': true, 'l': 100})), isNull);
    expect(read(raw({'v': 1, 'r': true, 'd': true, 'l': '50'})), isNull);
  });

  test('garbage is dropped', () {
    expect(read(utf8.encode('nope')), isNull);
    expect(read(raw({'v': 1, 'r': 'yes', 'd': true})), isNull);
  });

  test('dead while not reporting is read as not dead', () {
    expect(read(raw({'v': 1, 'r': false, 'd': true}))?.dead, isFalse);
  });
}
