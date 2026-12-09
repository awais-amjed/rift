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
///
/// [people] holds a choice made for one person (their right-click menu or
/// profile), by user id; anyone not in it gets [hearing].
class DeadPlayerSettings extends Equatable {
  final bool report;
  final String? token;
  final DeadHearing hearing;
  final int hearingPercent;
  final bool lowerMine;
  final int lowerMinePercent;
  final Map<String, PersonDeadHearing> people;

  const DeadPlayerSettings({
    this.report = false,
    this.token,
    this.hearing = DeadHearing.normal,
    this.hearingPercent = 50,
    this.lowerMine = false,
    this.lowerMinePercent = 50,
    this.people = const {},
  });

  /// What you do with [userId] while they are dead: their own choice, or
  /// the one for everyone.
  PersonDeadHearing hearingFor(String userId) =>
      people[userId] ??
      PersonDeadHearing(hearing: hearing, percent: hearingPercent);

  /// The choice made for [userId] alone, or null for "use my setting".
  PersonDeadHearing? choiceFor(String userId) => people[userId];

  /// Sets [userId]'s own choice; null goes back to the one for everyone.
  DeadPlayerSettings forPerson(String userId, PersonDeadHearing? choice) {
    final next = Map<String, PersonDeadHearing>.from(people);
    if (choice == null) {
      next.remove(userId);
    } else {
      next[userId] = choice;
    }
    return DeadPlayerSettings(
      report: report,
      token: token,
      hearing: hearing,
      hearingPercent: hearingPercent,
      lowerMine: lowerMine,
      lowerMinePercent: lowerMinePercent,
      people: next,
    );
  }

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
    people: people,
  );

  factory DeadPlayerSettings.fromJson(Map<String, dynamic> json) {
    int percent(Object? value) =>
        value is num ? clampPercent(value.round()) : 50;
    final token = json['token'];
    final people = json['people'];
    return DeadPlayerSettings(
      report: json['report'] == true,
      token: token is String && token.isNotEmpty ? token : null,
      hearing: DeadHearing.fromString(json['hearing'] as String?),
      hearingPercent: percent(json['hearing_percent']),
      lowerMine: json['lower_mine'] == true,
      lowerMinePercent: percent(json['lower_mine_percent']),
      people: {
        if (people is Map)
          for (final entry in people.entries)
            if (entry.key is String && entry.value is Map)
              entry.key as String: PersonDeadHearing.fromJson(
                Map<String, dynamic>.from(entry.value as Map),
              ),
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'report': report,
    'token': token,
    'hearing': hearing.toJson(),
    'hearing_percent': hearingPercent,
    'lower_mine': lowerMine,
    'lower_mine_percent': lowerMinePercent,
    'people': {
      for (final entry in people.entries) entry.key: entry.value.toJson(),
    },
  };

  @override
  List<Object?> get props => [
    report,
    token,
    hearing,
    hearingPercent,
    lowerMine,
    lowerMinePercent,
    people,
  ];
}

/// Normal, Lower to [percent], or Mute, for a dead player.
class PersonDeadHearing extends Equatable {
  final DeadHearing hearing;
  final int percent;

  const PersonDeadHearing({
    this.hearing = DeadHearing.normal,
    this.percent = 50,
  });

  factory PersonDeadHearing.fromJson(Map<String, dynamic> json) {
    final percent = json['percent'];
    return PersonDeadHearing(
      hearing: DeadHearing.fromString(json['hearing'] as String?),
      percent: percent is num
          ? DeadPlayerSettings.clampPercent(percent.round())
          : 50,
    );
  }

  Map<String, dynamic> toJson() => {
    'hearing': hearing.toJson(),
    'percent': percent,
  };

  @override
  List<Object?> get props => [hearing, percent];
}
