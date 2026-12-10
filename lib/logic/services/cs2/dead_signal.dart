import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../../data/participant_identity.dart';

/// What one person's Rift says about them in CS2 (#27): whether it reports
/// at all, whether they are dead, and how far they ask to be lowered while
/// they are. Nothing else from the game leaves their computer.
class DeadReport extends Equatable {
  /// This Rift has CS2 set up and running, so [dead] means something.
  final bool reporting;
  final bool dead;

  /// What the sender asks the living to hear them at, from "When I'm dead":
  /// a percent, 1–99 for Lower and 0 for Mute; null for Normal.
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
    // One this reader does not know is heard at Normal, rather than the
    // whole report dropped: the death still counts.
    final known = lowerTo is int && lowerTo >= 0 && lowerTo <= 99;
    return DeadReport(
      reporting: reporting,
      dead: reporting && dead,
      lowerTo: known ? lowerTo : null,
    );
  }
}

/// [reports] with the report from connection [identity] in it, or without
/// it when [report] is null (that device left) or no longer reporting. Kept
/// by connection, so the report goes with the device that sent it.
Map<String, DeadReport> applyDeadReport(
  Map<String, DeadReport> reports,
  String identity,
  DeadReport? report,
) => {
  for (final entry in reports.entries)
    if (entry.key != identity) entry.key: entry.value,
  if (report != null && report.reporting) identity: report,
};

/// The report that stands for [userId], whichever of their devices sent it:
/// a dead one first, as only the device running CS2 says so.
DeadReport? deadReportOf(Map<String, DeadReport> reports, String userId) {
  DeadReport? found;
  for (final entry in reports.entries) {
    if (ParticipantIdentity.userIdOf(entry.key) != userId) continue;
    if (found == null || entry.value.dead) found = entry.value;
  }
  return found;
}

/// Whether someone joining the call is sent this computer's [self] report.
bool sendsToJoiner(DeadReport self) => self.reporting;

/// Whether a joiner can be sent anything yet: data for a connection that is
/// not yet up is not delivered to it.
bool joinerReady(ParticipantState state) => state == ParticipantState.active;
