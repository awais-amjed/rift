import 'dart:convert';

import 'package:equatable/equatable.dart';

/// What one person's Rift says about them in CS2 (#27): whether it reports
/// at all, whether they are dead, and how far they ask to be lowered while
/// they are. Nothing else from the game leaves their computer.
class DeadReport extends Equatable {
  /// This Rift has CS2 set up and running, so [dead] means something. A
  /// mark beside the person shows who is covered.
  final bool reporting;
  final bool dead;

  /// The sender's own "Lower my voice to" percent, 1–99; null for Normal.
  final int? lowerTo;

  const DeadReport({this.reporting = false, this.dead = false, this.lowerTo});

  @override
  List<Object?> get props => [reporting, dead, lowerTo];
}

/// A [DeadReport] on the call's data channel, sealed like everything on it.
///
/// Sent reliably whenever it changes, and to each person who joins, since a
/// data packet reaches only who is there to hear it.
class DeadSignal {
  const DeadSignal._();

  static const String topic = 'rift.cs2';
  static const int version = 1;

  static List<int> encode(DeadReport report) => utf8.encode(
    jsonEncode({
      'v': version,
      'r': report.reporting,
      'd': report.dead,
      'l': report.lowerTo,
    }),
  );

  /// The report in [data], or null when it is not one to act on. Any
  /// participant can write to the channel, so a malformed packet is an
  /// ordinary event, and every refusal is a null rather than a throw.
  static DeadReport? read({
    required List<int> data,
    required String? topic,
    required bool fromParticipant,
  }) {
    if (!fromParticipant || topic != DeadSignal.topic) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(data));
    } catch (_) {
      return null;
    }
    if (decoded is! Map || decoded['v'] != version) return null;
    final reporting = decoded['r'];
    final dead = decoded['d'];
    final lowerTo = decoded['l'];
    if (reporting is! bool || dead is! bool) return null;
    if (lowerTo != null && (lowerTo is! int || lowerTo < 1 || lowerTo > 99)) {
      return null;
    }
    return DeadReport(
      reporting: reporting,
      dead: reporting && dead,
      lowerTo: lowerTo as int?,
    );
  }
}

/// [reports] with [userId]'s [report] in it, or without them when [report]
/// is null (they left) or no longer reporting.
Map<String, DeadReport> applyDeadReport(
  Map<String, DeadReport> reports,
  String userId,
  DeadReport? report,
) => {
  for (final entry in reports.entries)
    if (entry.key != userId) entry.key: entry.value,
  if (report != null && report.reporting) userId: report,
};

/// Whether someone joining the call is sent this computer's [self] report.
bool sendsToJoiner(DeadReport self) => self.reporting;
