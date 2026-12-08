import 'package:equatable/equatable.dart';

import '../enums/dead_hearing.dart';

export '../enums/dead_hearing.dart';

/// What to do about CS2 deaths in a call (#27), kept in `AppState`.
///
/// [report] and [token] are this computer's part: whether Rift wrote its file
/// into CS2's `cfg` folder, and the token in it. [hearing] is what you do
/// with others while they are dead; [lowerMine] is what you ask others to do
/// with you, sent along with your death. Your mic is never turned down:
/// dead players still hear each other at full volume.
class DeadPlayerSettings extends Equatable {
  final bool report;
  final String? token;
  final DeadHearing hearing;
  final int hearingPercent;
  final bool lowerMine;
  final int lowerMinePercent;

  const DeadPlayerSettings({
    this.report = false,
    this.token,
    this.hearing = DeadHearing.normal,
    this.hearingPercent = 50,
    this.lowerMine = false,
    this.lowerMinePercent = 50,
  });

  /// A percent a "Lower to" can be: not 0, which is Mute, nor 100, which is
  /// Normal.
  static int clampPercent(int percent) => percent.clamp(1, 99);

  DeadPlayerSettings copyWith({
    bool? report,
    String? token,
    bool clearToken = false,
    DeadHearing? hearing,
    int? hearingPercent,
    bool? lowerMine,
    int? lowerMinePercent,
  }) => DeadPlayerSettings(
    report: report ?? this.report,
    token: clearToken ? null : (token ?? this.token),
    hearing: hearing ?? this.hearing,
    hearingPercent: clampPercent(hearingPercent ?? this.hearingPercent),
    lowerMine: lowerMine ?? this.lowerMine,
    lowerMinePercent: clampPercent(lowerMinePercent ?? this.lowerMinePercent),
  );

  factory DeadPlayerSettings.fromJson(Map<String, dynamic> json) {
    int percent(Object? value) =>
        value is num ? clampPercent(value.round()) : 50;
    final token = json['token'];
    return DeadPlayerSettings(
      report: json['report'] == true,
      token: token is String && token.isNotEmpty ? token : null,
      hearing: DeadHearing.fromString(json['hearing'] as String?),
      hearingPercent: percent(json['hearing_percent']),
      lowerMine: json['lower_mine'] == true,
      lowerMinePercent: percent(json['lower_mine_percent']),
    );
  }

  Map<String, dynamic> toJson() => {
    'report': report,
    'token': token,
    'hearing': hearing.toJson(),
    'hearing_percent': hearingPercent,
    'lower_mine': lowerMine,
    'lower_mine_percent': lowerMinePercent,
  };

  @override
  List<Object?> get props => [
    report,
    token,
    hearing,
    hearingPercent,
    lowerMine,
    lowerMinePercent,
  ];
}
