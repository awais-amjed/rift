import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/cs2/dead_report_pacer.dart';
import 'package:rift/logic/services/cs2/dead_signal.dart';

/// Any member can write on the call's data channel, and each CS2 report
/// re-applied every track and rebuilt the roster at every listener: one
/// member sending them as fast as the channel carries could load everyone.
void main() {
  const alive = DeadReport(reporting: true);
  const dead = DeadReport(reporting: true, dead: true);
  final t0 = DateTime(2026, 12, 10);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('the first report, and one after the gap, go through at once', () {
    final pacer = DeadReportPacer();
    expect(pacer.admit('a', dead, at(0)), isNull);
    expect(pacer.admit('a', alive, at(250)), isNull);
  });

  test('one sooner waits out the rest of the gap; later ones replace it', () {
    final pacer = DeadReportPacer();
    pacer.admit('a', dead, at(0));
    expect(pacer.admit('a', alive, at(100)), const Duration(milliseconds: 150));
    expect(pacer.admit('a', dead, at(120)), Duration.zero);
    expect(pacer.release('a', at(250)), dead);
    expect(pacer.release('a', at(250)), isNull);
  });

  test('each connection has its own gap', () {
    final pacer = DeadReportPacer();
    pacer.admit('a', dead, at(0));
    expect(pacer.admit('b', dead, at(10)), isNull);
  });

  test('a connection forgotten while one waits lets nothing through', () {
    final pacer = DeadReportPacer();
    pacer.admit('a', dead, at(0));
    pacer.admit('a', alive, at(100));
    pacer.forget('a');
    expect(pacer.release('a', at(250)), isNull);
    pacer.admit('b', dead, at(0));
    pacer.admit('b', alive, at(100));
    pacer.clear();
    expect(pacer.release('b', at(250)), isNull);
  });
}
